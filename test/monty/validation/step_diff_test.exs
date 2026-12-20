defmodule Monty.Validation.StepDiffTest do
  use ExUnit.Case, async: true

  alias Monty.Frameworks.Models.Buffer.FeatureAtLocationBuffer
  alias Monty.Frameworks.Models.EvidenceMatching.GraphMemory.EvidenceGraphMemory
  alias Monty.Frameworks.Models.EvidenceMatching.Hypotheses
  alias Monty.Frameworks.Models.EvidenceMatching.LearningModule.EvidenceGraphLM
  alias Monty.Geometry.Rotation
  alias Monty.Validation.StepDiff

  defp state(overrides \\ %{}) do
    Map.merge(
      %{
        "terminal_state" => nil,
        "possible_matches" => ["mug"],
        "detected_object" => nil,
        "mlh" => %{
          "graph_id" => "mug",
          "mlh_id" => 0,
          "location" => [0.0, 0.0, 0.0],
          "rotation_quaternion" => [1.0, 0.0, 0.0, 0.0],
          "evidence" => 1.0
        },
        "graphs" => %{
          "mug" => %{
            "hypotheses" => 3,
            "max_evidence" => 1.0,
            "within_x_percent" => 2,
            "top_evidence" => [1.0, 0.99, 0.5]
          }
        },
        "symmetry_evidence" => 0,
        "unique_poses" => nil
      },
      overrides
    )
  end

  describe "first_difference/2" do
    test "answers nil when the port and Monty agree" do
      assert StepDiff.first_difference(state(), state()) == nil
    end

    test "names the graph and field whose evidence differs" do
      monty = put_in(state(), ["graphs", "mug", "max_evidence"], 1.25)

      assert %{field: "graphs.mug.max_evidence", port: 1.0, monty: 1.25} =
               StepDiff.first_difference(state(), monty)
    end

    test "checks the fields in the recorder's order" do
      monty =
        state(%{
          "terminal_state" => "match",
          "possible_matches" => ["bowl"]
        })

      assert %{field: "terminal_state", port: nil, monty: "match"} =
               StepDiff.first_difference(state(), monty)
    end

    test "reports a field one side does not have" do
      port = Map.delete(state(), "symmetry_evidence")

      assert %{field: "symmetry_evidence", port: :missing, monty: 0} =
               StepDiff.first_difference(port, state())
    end

    test "ignores a full-evidence field neither recording carries" do
      port = put_in(state(), ["graphs", "mug", "max_evidence"], 1.25)
      monty = put_in(state(), ["graphs", "mug", "max_evidence"], 1.5)

      assert %{field: "graphs.mug.max_evidence"} = StepDiff.first_difference(port, monty)
    end

    test "compares the possible objects rather than the order memory lists them in" do
      monty = state(%{"possible_matches" => ["spoon", "mug"]})
      port = state(%{"possible_matches" => ["mug", "spoon"]})

      assert StepDiff.first_difference(port, monty) == nil
    end

    test "does not stop on a float that agrees to the last bit of a float32 computation" do
      monty = put_in(state(), ["mlh", "evidence"], 1.0 + 1.0e-15)

      assert StepDiff.first_difference(state(), monty) == nil
    end
  end

  describe "snapshot/2" do
    defp learning_module do
      {:ok, lm} =
        EvidenceGraphLM.new(EvidenceGraphMemory.new(),
          max_match_distance: 0.01,
          object_evidence_threshold: 0.0
        )

      hypotheses =
        Hypotheses.new(
          evidence: [1.0, 0.99, 0.5],
          locations: [[0.0, 0.0, 0.0], [0.01, 0.0, 0.0], [0.0, 0.05, 0.0]],
          poses: [
            Rotation.to_matrix(Rotation.identity()),
            Rotation.to_matrix(Rotation.identity()),
            Rotation.to_matrix(Rotation.identity())
          ],
          possible: [true, true, true]
        )

      %{
        lm
        | hypotheses: %{"mug" => hypotheses},
          possible_matches: ["mug"],
          terminal_state: :match,
          detected_object: "mug",
          symmetry_evidence: 2,
          current_mlh: %{
            graph_id: "mug",
            mlh_id: 0,
            location: [0.0, 0.0, 0.0],
            rotation: Rotation.identity(),
            scale: 1,
            evidence: 1.0
          },
          buffer: %{FeatureAtLocationBuffer.new() | on_object: [true]}
      }
    end

    test "writes the module's state in the recorder's field names" do
      snapshot = StepDiff.snapshot(learning_module())

      assert snapshot["terminal_state"] == "match"
      assert snapshot["possible_matches"] == ["mug"]
      assert snapshot["detected_object"] == "mug"
      assert snapshot["symmetry_evidence"] == 2

      assert snapshot["mlh"] == %{
               "graph_id" => "mug",
               "mlh_id" => 0,
               "location" => [0.0, 0.0, 0.0],
               "rotation_quaternion" => [1.0, 0.0, 0.0, 0.0],
               "evidence" => 1.0
             }
    end

    test "summarises each graph's evidence space" do
      graph = StepDiff.snapshot(learning_module())["graphs"]["mug"]

      assert graph["hypotheses"] == 3
      assert graph["max_evidence"] == 1.0
      assert graph["within_x_percent"] == 2
      assert graph["top_evidence"] == [1.0, 0.99, 0.5]
    end

    test "carries the unique-pose test's two maxima when one object is left" do
      unique = StepDiff.snapshot(learning_module())["unique_poses"]

      assert unique["poses"] == 2
      assert unique["ids"] == [0, 1]
      assert unique["unique"] == true
      assert_in_delta unique["spread"], 0.005, 1.0e-12
      assert_in_delta unique["turn"], 0.0, 1.0e-12
    end

    test "includes every hypothesis when the recording has the full evidence" do
      graph = StepDiff.snapshot(learning_module(), full: true)["graphs"]["mug"]

      assert graph["evidence_all"] == [1.0, 0.99, 0.5]
      assert graph["locations_all"] == [[0.0, 0.0, 0.0], [0.01, 0.0, 0.0], [0.0, 0.05, 0.0]]
      assert length(graph["poses_all"]) == 3
    end
  end
end
