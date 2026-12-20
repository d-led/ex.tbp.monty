defmodule Monty.TrainingReplayTest do
  @moduledoc """
  A training epoch Monty ran, trained again through this port's runtime.

  `test/fixtures/monty_evidence_train_eval.jsonl` records `test/evidence_lm/evidence`:
  one training epoch over two objects, then one evaluation epoch over one. The
  port starts with the experiment's own empty memory, trains on the recorded
  percepts, and evaluates against the memory the training episodes wrote.

  This is the referee `docs/training.md` asked for: it says not merely that a
  training episode runs, but that the memory it learns produces Monty's evidence
  on the evaluation, including the step where the best hypothesis leaves the
  graph and its evidence drops.
  """

  use ExUnit.Case, async: true

  alias Monty.Frameworks.Models.GraphMatching.GraphMemory
  alias Monty.Runtime.{Episode, LearningModuleServer, Model, Registry}
  alias Monty.Simulators.Recording
  alias Monty.Studio.Setup
  alias Monty.Test.MontyRecording
  alias Monty.Validation.StepDiff

  @recording "test/fixtures/monty_evidence_train_eval.jsonl"
  @experiment "test/evidence_lm/evidence"
  @channel "patch"
  @agent "agent_id_0"

  setup_all do
    {:ok, opened} = Monty.Studio.open(@experiment)
    %{setup: opened.setup, module_id: hd(opened.setup.learning_modules).id}
  end

  test "a training epoch learns what Monty learned, and the evaluation follows his evidence", %{
    setup: setup,
    module_id: module_id
  } do
    episodes = MontyRecording.episodes!(@recording, learning_module: module_id)
    recorded = MontyRecording.episode_states!(@recording, learning_module: module_id)

    {first_result, first_final, first_memory} =
      play_episode(setup, module_id, :train, Enum.at(episodes, 0), nil)

    assert first_result.steps == length(hd(recorded))
    assert first_final.detected_object == "new_object0"
    assert GraphMemory.get_memory_ids(first_memory) == ["new_object0"]

    {second_result, second_final, second_memory} =
      play_episode(setup, module_id, :train, Enum.at(episodes, 1), first_memory)

    assert second_result.steps == length(Enum.at(recorded, 1))
    assert second_result.done?
    assert second_final.detected_object == "new_object0"
    assert_graphs_match(second_final, Enum.at(recorded, 1) |> List.last())

    evaluation = evaluate(setup, module_id, Enum.at(episodes, 2), second_memory)

    assert length(evaluation) == length(Enum.at(recorded, 2))

    Enum.zip(evaluation, Enum.at(recorded, 2))
    |> Enum.each(fn {{_info, final}, monty} -> assert_graphs_match(final, monty) end)

    {last_info, last_final} = List.last(evaluation)
    assert last_info.done?
    assert last_final.terminal_state == :match
    assert last_final.detected_object == "new_object0"
  end

  defp play_episode(setup, module_id, mode, percepts, memory) do
    {id, server} = start_model(setup, module_id, percepts, memory)

    result =
      Episode.run(id, fn _actions -> {%{@agent => %{}}, %{}} end, mode: mode, max_steps: 60)

    final = LearningModuleServer.state(server)
    memory = LearningModuleServer.graph_memory(server)
    {result, final, memory}
  end

  # The evaluation is stepped by hand so each step's hypothesis space can be
  # compared with the one Monty recorded for that step; the last step is also
  # the one Monty's evidence drops on.
  defp evaluate(setup, module_id, percepts, memory) do
    {id, server} = start_model(setup, module_id, percepts, memory)
    :ok = Model.set_experiment_mode(id, :eval)
    :ok = Model.reset_episode(id)

    Enum.map(1..length(percepts)//1, fn _step ->
      {:ok, _actions, info} = Model.step(id, %{@agent => %{}}, %{}, Monty.Context.new(0))
      {info, LearningModuleServer.state(server)}
    end)
  end

  defp start_model(setup, module_id, percepts, memory) do
    id = "training-replay-#{System.unique_integer([:positive])}"
    opts = if memory, do: [memory: %{module_id => memory}], else: []

    spec =
      setup
      |> Setup.model_spec(id, opts)
      |> Map.put(:sensor_modules, [
        %{
          id: @channel,
          agent_id: @agent,
          module: Recording.SensorModule,
          state:
            Recording.SensorModule.new(
              @channel,
              Enum.map(percepts, fn
                [] -> nil
                [percept | _rest] -> percept
              end)
            )
        }
      ])
      |> Map.put(:sm_to_lm, %{module_id => [@channel]})
      |> Map.drop([:motor])

    start_supervised!(Supervisor.child_spec({Model, spec}, id: id))
    server = Registry.via({:learning_module, id, module_id})
    {id, server}
  end

  defp assert_graphs_match(port, monty) do
    port_graphs = StepDiff.snapshot(port)["graphs"]
    monty_graphs = monty["graphs"]

    assert StepDiff.first_difference(%{"graphs" => port_graphs}, %{"graphs" => monty_graphs}) ==
             nil,
           "the port's graphs #{inspect(port_graphs)} do not match Monty's #{inspect(monty_graphs)}"
  end
end
