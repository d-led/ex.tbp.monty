defmodule Monty.Validation.StepSnapshotTest do
  use ExUnit.Case, async: true

  alias Monty.Frameworks.Models.Buffer.FeatureAtLocationBuffer
  alias Monty.Frameworks.Models.EvidenceMatching.BurstSampling.BurstSamplingHypothesesUpdater
  alias Monty.Frameworks.Models.EvidenceMatching.GraphMemory.EvidenceGraphMemory
  alias Monty.Frameworks.Models.EvidenceMatching.Hypotheses
  alias Monty.Frameworks.Models.EvidenceMatching.LearningModule.EvidenceGraphLM
  alias Monty.Frameworks.Models.ObjectModel.GraphObjectModel
  alias Monty.Geometry.Rotation
  alias Monty.Validation.StepSnapshot

  defp learning_module do
    {:ok, lm} =
      EvidenceGraphLM.new(EvidenceGraphMemory.new(),
        max_match_distance: 0.01,
        hypotheses_updater: BurstSamplingHypothesesUpdater
      )

    mem = %GraphObjectModel{
      object_id: "mug",
      graph: %{pos: [[0.0, 0.0, 0.0]]},
      location_tree: {:nif, make_ref()}
    }

    lm
    |> Map.put(:graph_memory, %{lm.graph_memory | models_in_memory: %{"mug" => %{"patch" => mem}}})
    |> Map.put(:possible_matches, ["mug"])
    |> Map.put(:symmetry_evidence, 4)
    |> Map.put(:terminal_state, :match)
    |> Map.put(:detected_object, "mug")
    |> Map.put(:buffer, %{FeatureAtLocationBuffer.new() | on_object: [true]})
    |> Map.put(:hypotheses, %{
      "mug" =>
        Hypotheses.new(
          evidence: [1.0],
          locations: [[0.0, 0.0, 0.0]],
          poses: [Rotation.to_matrix(Rotation.identity())],
          possible: [true]
        )
    })
    |> Map.update!(:hypotheses_updater, fn {module, updater} ->
      {module,
       %{
         updater
         | sampling_burst_steps: 3,
           evidence_slope_trackers: %{"mug" => :tracker},
           max_slope: 0.25
       }}
    end)
  end

  test "takes the episode state the next step reads" do
    lm = learning_module()
    snapshot = StepSnapshot.take(lm)

    assert snapshot.fields.possible_matches == ["mug"]
    assert snapshot.fields.symmetry_evidence == 4
    assert snapshot.fields.terminal_state == :match
    assert snapshot.updater |> elem(1) |> Map.get(:sampling_burst_steps) == 3
    refute Map.has_key?(elem(snapshot.updater, 1), :graph_memory)
    refute references?(snapshot)
  end

  test "restores the taken state onto a freshly built module" do
    lm = learning_module()
    fresh = learning_module()
    restored = StepSnapshot.restore(fresh, StepSnapshot.take(lm))

    assert restored.possible_matches == ["mug"]
    assert restored.symmetry_evidence == 4
    assert restored.detected_object == "mug"
    assert restored.buffer == lm.buffer
    assert restored.hypotheses == lm.hypotheses

    {BurstSamplingHypothesesUpdater, updater} = restored.hypotheses_updater
    assert updater.sampling_burst_steps == 3
    assert updater.evidence_slope_trackers == %{"mug" => :tracker}
    # The structural pieces still belong to the module the replay started with.
    {_, fresh_updater} = fresh.hypotheses_updater
    assert updater.graph_memory == fresh_updater.graph_memory
  end

  defp references?(term) when is_reference(term), do: true
  defp references?(term) when is_map(term), do: term |> Map.values() |> Enum.any?(&references?/1)

  defp references?(term) when is_tuple(term),
    do: term |> Tuple.to_list() |> Enum.any?(&references?/1)

  defp references?(term) when is_list(term), do: Enum.any?(term, &references?/1)
  defp references?(_term), do: false
end
