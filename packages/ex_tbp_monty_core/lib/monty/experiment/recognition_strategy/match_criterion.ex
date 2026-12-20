defmodule Monty.Experiment.RecognitionStrategy.MatchCriterion do
  @moduledoc """
  Done when the modules satisfy the criterion this policy carries.

  Mirrors `tbp/monty/experiment/recognition_strategy.py::MatchCriterion` (named
  `MatchCriteria` before Monty v0.61, with the criterion in a field of the same
  name). The criterion is the policy's own configuration — it used to read the
  model's, and Monty's TODO to move it here has been taken — so the modules'
  terminal states go to it and its answer is the decision, with the modules that
  have not concluded taking the ending as theirs.

  So this is the policy for an experiment that wants the system's usual notion
  of recognition rather than a step count.
  """

  alias Monty.Experiment.RecognitionStrategy
  alias Monty.Experiment.RecognitionStrategy.RecognitionResult

  @doc """
  The policy with a match criterion, built by `Monty.Experiment.MatchCriteria`.

  Monty's constructor takes the criterion as `criterion` (v0.61's rename, from
  `match_criterion`); one that is missing is refused rather than defaulted.
  """
  @spec new(keyword()) :: {:ok, {module(), map()}} | {:error, String.t()}
  def new(options) do
    case Keyword.fetch(options, :criterion) do
      {:ok, criterion} -> {:ok, {__MODULE__, %{criterion: criterion}}}
      :error -> {:error, "a match-criterion policy needs criterion"}
    end
  end

  @doc """
  Done — and timing out the laggards — when the criterion is met.

  Monty answers `time_out_lms: is_done` here: a satisfied criterion ends the
  episode, and a module that has not concluded takes that ending as its answer.
  """
  @spec call(
          RecognitionStrategy.RecognitionContext.t(),
          [RecognitionStrategy.learning_module()],
          RecognitionStrategy.StepType.t(),
          map()
        ) :: RecognitionResult.t()
  def call(_counter, learning_modules, _step_type, state) do
    {criterion, argument} = state.criterion
    matched? = criterion.matched?(RecognitionStrategy.terminal_states(learning_modules), argument)

    %RecognitionResult{is_done: matched?, time_out_lms: matched?}
  end
end
