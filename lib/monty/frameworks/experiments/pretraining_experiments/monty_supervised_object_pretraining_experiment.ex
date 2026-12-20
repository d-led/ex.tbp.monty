defmodule Monty.Frameworks.Experiments.PretrainingExperiments.MontySupervisedObjectPretrainingExperiment do
  @moduledoc """
  `tbp/monty/frameworks/experiments/pretraining_experiments.py::MontySupervisedObjectPretrainingExperiment`.

  Run exploratory steps and tell the model the object and the pose.

  A pretraining episode does not recognise anything, so there is nothing to
  match: the experiment knows which object it put in front of the agent and
  where, runs the episode as exploration, and states that answer to the modules
  at the end — which is the moment the observations become a graph. Monty's own
  comment calls it "not really an experiment … more a pretraining step to
  generate models that can then be loaded at the beginning of an experiment",
  and that is what this is here too.

  ## The two hooks it adds

  `pre_episode/4` gives the episode its target and, when every module is
  supervised, switches the model to exploring: a step that will be told the
  answer does not have to look for it.

  `post_episode/4` states the answer (`Monty.Studio.Run.supervise/1`) *after*
  the steps have written their own statistics and *before* the memory is
  written, which is the order Monty's `post_episode` has — a supervised
  conclusion written earlier would be overwritten by the next matching step, and
  one written later would arrive after the graph it was meant to build.

  ## What it does not do

  Monty's `evaluate/1` warns and does nothing, so a run of this class has no
  evaluation phase; `do_eval: false` in the config says the same thing before a
  run starts, and the phase plan is built from it. Its `__init__` also appends
  `pretrained` to the output directory, so a pretrained model is filed away from
  the logs; here a run's own memory is filed under its own directory and the
  release it belongs to (`Monty.Studio.Jobs.Run.keep_memory/4`), which is that
  decision made where the writing happens.
  """

  require Logger

  alias Monty.Frameworks.Environments.PositioningProcedures.ObjectNotVisible
  alias Monty.Frameworks.Experiments.MontyExperiment
  alias Monty.Frameworks.Experiments.MontyExperiment.PreEpisodeResult
  alias Monty.Studio.{Run, Setup}

  @doc """
  Monty's `train()`/`evaluate()`: every epoch, through this class's `pre_episode`.

  In Python the loops are inherited and the hooks are overridden; here the loops
  are `MontyExperiment`'s and the overrides are named in the callbacks they are
  given.
  """
  @spec run_epochs(state, MontyExperiment.callbacks(state, info)) ::
          {MontyExperiment.outcome(), [MontyExperiment.episode_result()], state}
        when state: term(), info: term()
  def run_epochs(state, callbacks) do
    MontyExperiment.run_epochs(state, Map.put(callbacks, :experiment, __MODULE__))
  end

  @doc "One epoch, through this class's `pre_episode/4`."
  @spec run_epoch(state, MontyExperiment.callbacks(state, info)) ::
          {MontyExperiment.outcome(), [MontyExperiment.episode_result()], state}
        when state: term(), info: term()
  def run_epoch(state, callbacks) do
    MontyExperiment.run_epoch(state, Map.put(callbacks, :experiment, __MODULE__))
  end

  @doc """
  Monty's `pre_episode`: the episode's target, then exploring.

  The target is stated with no semantic labels, which is what Monty's
  pretraining does (`self.model.fixme_set_ground_truth(self.env_interface.
  primary_target)` takes one argument): the object under the patch is not being
  named this episode, and a stepwise target would be a recognition experiment's
  question.
  """
  @spec pre_episode(
          map(),
          non_neg_integer(),
          String.t() | nil,
          MontyExperiment.callbacks(term(), term())
        ) ::
          {PreEpisodeResult.t(), term()} | {:error, term()}
  def pre_episode(state, index, object, callbacks) do
    result =
      try do
        MontyExperiment.pre_episode(state, index, object, callbacks)
      rescue
        error in ObjectNotVisible -> {:error, error}
      end

    case result do
      {:error, reason} ->
        skip_or_error(reason, object, state, callbacks)

      {%PreEpisodeResult{} = result, state} ->
        {result, state |> state_the_target() |> explore_when_all_supervised()}
    end
  end

  # Monty's `skip_on_object_not_visible`: a training pose whose target the world
  # cannot show is skipped, while an evaluation one is still an error.
  defp skip_or_error(reason, object, state, callbacks) do
    if object_not_visible?(reason) and skip_training_pose?(state, callbacks) do
      Logger.warning(
        "Skipping training pose: object=#{inspect(object)} reason=#{inspect(reason)}"
      )

      {%PreEpisodeResult{proceed: false}, state}
    else
      {:error, reason}
    end
  end

  defp object_not_visible?(%ObjectNotVisible{}), do: true
  defp object_not_visible?({:target_not_visible, _id}), do: true
  defp object_not_visible?(_reason), do: false

  defp skip_training_pose?(%{mode: :train}, callbacks),
    do: Map.get(callbacks, :skip_on_object_not_visible, false)

  defp skip_training_pose?(_state, _callbacks), do: false

  @doc """
  Monty's `post_episode`: the answer the experiment states, then the episode ends.

  The order is the whole of it — see the module docstring. The memory is written
  by whatever the callbacks do next (`Run.next_memories/3`), so the answer has
  to be in place before this returns.

  An episode that **crashed** is not told an answer: its model is gone, asking it
  would replace the reason the run ended with "a process the run was waiting on
  exited", and a graph built from an episode that did not happen is worse than
  none. Monty has no equivalent — a crash leaves its epoch as an exception, so
  nothing is stated either.
  """
  @spec post_episode(
          map(),
          MontyExperiment.outcome(),
          non_neg_integer(),
          MontyExperiment.callbacks(term(), term())
        ) ::
          term()
  def post_episode(state, {:crashed, _step, _reason} = outcome, steps, callbacks),
    do: MontyExperiment.post_episode(state, outcome, steps, callbacks)

  def post_episode(%{run: run} = state, outcome, steps, callbacks) do
    {:ok, supervised} = Run.supervise(run)

    MontyExperiment.post_episode(%{state | run: supervised}, outcome, steps, callbacks)
  end

  defp state_the_target(%{run: run} = state) do
    :ok = Run.set_ground_truth(run, semantic_id_to_label: %{})
    state
  end

  # Monty's `switch_to_exploratory_step`, taken when every module is told the
  # answer: no step needs to match, so the episode explores and saves the work.
  # A module left unsupervised still has to match, so the episode stays as it is.
  defp explore_when_all_supervised(%{run: run} = state) do
    if every_module_supervised?(run.setup) do
      :ok = run.model.switch_to_exploratory_step(run.model_id)
    end

    state
  end

  defp every_module_supervised?(setup) do
    supervised = setup |> Setup.supervised_ids() |> MapSet.new()
    wired = setup.learning_modules |> Enum.map(& &1.id) |> MapSet.new()

    supervised == wired
  end
end
