defmodule Monty.Frameworks.Utils.GraphMatchingUtilsParityTest do
  @moduledoc """
  The port answers Monty's recorded graph-matching utility values.

  `scripts/record_monty_graph_matching_utils.py` records Monty's answers for
  neighbour counts, path de-duplication, circular ranges, curvature extraction,
  evidence scaling, point distances, exponential and k-step evidence-drop tests,
  and off-target step detection. The port receives the same inputs and is
  compared with those values.
  """

  use ExUnit.Case, async: true

  alias Monty.Frameworks.Utils.GraphMatchingUtils

  @fixture Path.expand("../../../fixtures/monty_graph_matching_utils.json", __DIR__)
  @tolerance 1.0e-12

  test "the port answers Monty's graph-matching utilities" do
    %{"cases" => cases} = @fixture |> File.read!() |> Jason.decode!()

    for %{"operation" => operation, "args" => args, "expected" => expected} <- cases do
      assert_close(call(operation, args), expected, operation)
    end
  end

  defp call("correct_k_n", [k_n, datapoints]) do
    case GraphMatchingUtils.correct_k_n(k_n, datapoints) do
      {:ok, adjusted} -> adjusted
      {:error, _reason} -> nil
    end
  end

  defp call("unique_paths", [paths, threshold]),
    do: GraphMatchingUtils.unique_paths(paths, threshold)

  defp call("in_ranges", [values, ranges]) do
    ranges = Enum.map(ranges, fn [low, high] -> {low, high} end)
    GraphMatchingUtils.in_ranges?(values, ranges)
  end

  defp call("relevant_curvature", [features]),
    do: GraphMatchingUtils.relevant_curvature(features)

  defp call("scaled_evidences", [evidences, per_object?]),
    do: GraphMatchingUtils.scaled_evidences(evidences, per_object: per_object?)

  defp call("euclidean_distances", [predicted, nearest]),
    do: GraphMatchingUtils.euclidean_distances(predicted, nearest)

  defp call("custom_distances", [predicted, nearest, normals, curvature]),
    do: GraphMatchingUtils.custom_distances(nearest, predicted, normals, curvature)

  defp call("exponential_kernel", [size, decay_rate]),
    do: GraphMatchingUtils.exponential_kernel(size, decay_rate)

  defp call("detect_new_object_exponential", [history, threshold, decay_rate]) do
    GraphMatchingUtils.detect_new_object_exponential(history,
      detection_threshold: threshold,
      decay_rate: decay_rate
    )
  end

  defp call("detect_new_object_k_steps", [history, threshold, k, reset?]) do
    GraphMatchingUtils.detect_new_object_k_steps(history,
      detection_threshold: threshold,
      k: k,
      reset_at_positive_jump: reset?
    )
  end

  defp call("delta_evidence_values", [history]) do
    {changes, positive_jump} = GraphMatchingUtils.delta_evidence_values(history)
    [changes, positive_jump]
  end

  defp call("find_step_on_new_object", [targets, primary, count]),
    do: GraphMatchingUtils.find_step_on_new_object(targets, primary, count)

  defp assert_close(actual, expected, path) when is_map(actual) and is_map(expected) do
    assert Map.keys(actual) |> Enum.sort() == Map.keys(expected) |> Enum.sort(),
           "#{path}: keys #{inspect(Map.keys(actual))} vs #{inspect(Map.keys(expected))}"

    for {key, expected_value} <- expected do
      assert_close(actual[key], expected_value, "#{path}.#{key}")
    end
  end

  defp assert_close(actual, expected, path) when is_list(actual) and is_list(expected) do
    assert length(actual) == length(expected),
           "#{path}: length #{length(actual)} vs #{length(expected)}"

    Enum.zip_with(actual, expected, fn a, e -> assert_close(a, e, path) end)
  end

  defp assert_close(actual, expected, path) when is_number(actual) and is_number(expected) do
    assert_in_delta actual, expected, @tolerance, "#{path}: #{actual} vs #{expected}"
  end

  defp assert_close(actual, expected, path) do
    assert actual == expected, "#{path}: #{inspect(actual)} vs #{inspect(expected)}"
  end
end
