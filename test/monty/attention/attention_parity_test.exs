defmodule Monty.Attention.AttentionParityTest do
  @moduledoc """
  The attention primitives answer the numbers Monty recorded.

  `scripts/record_monty_attention.py` records Monty's own attention answers for
  fixed grids, points, decay rates, merges, goals and weight lists — voxelizing,
  binning points, looking up missing weights, encoding a grid, both decays,
  `Union` merging, both goal filters and `negative_priority_max_pool`.

  A recorded grid is written in the port's stable order: voxels sorted, weights
  aligned. Missing weights are Monty's NaN, spelled `null`, which is the port's
  `nil`. Numbers are compared to `1.0e-12`; voxel coordinates, goal order and
  `nil` answers are exact.

  `async: true`: the fixture is read-only and no application setting is touched.
  """

  use ExUnit.Case, async: true

  alias Monty.Attention.Decay.{LinearWeightDecay, NoopDecay}
  alias Monty.Attention.GoalFilter.{HardGoalFilter, NoopGoalFilter}
  alias Monty.Attention.Merge.Union
  alias Monty.Attention.{VoxelGrid, WeightPooler}
  alias Monty.Cmp.Goal

  @fixture Path.expand("../../fixtures/monty_attention.json", __DIR__)
  @tolerance 1.0e-12

  test "the port answers Monty's attention primitives" do
    %{"cases" => cases} = @fixture |> File.read!() |> Jason.decode!()

    for %{"operation" => operation, "args" => args, "expected" => expected} <- cases do
      actual = call(operation, args)
      assert_close(actual, expected, "#{operation}#{inspect(args)}")
    end
  end

  defp call("voxelize_points", [voxel_size, points]) do
    voxel_size
    |> VoxelGrid.voxelize_points(points)
    |> Enum.map(&Tuple.to_list/1)
  end

  defp call("voxelize_and_bin_points", [voxel_size, points, weights]) do
    voxel_size
    |> VoxelGrid.voxelize_and_bin_points(points, weights)
    |> Enum.map(fn {voxel, weight} -> [Tuple.to_list(voxel), weight] end)
  end

  defp call("weights_at_points_default", [spec, points]) do
    VoxelGrid.weights_at_points(grid(spec), points)
  end

  defp call("weights_at_points_fill", [spec, points, fill]) do
    VoxelGrid.weights_at_points(grid(spec), points, fill: fill)
  end

  defp call("encode_grid", [spec]), do: spec |> grid() |> VoxelGrid.encode()

  defp call("empty_grid", [voxel_size]),
    do: voxel_size |> VoxelGrid.empty() |> VoxelGrid.encode()

  defp call("linear_weight_decay", [rate, spec]) do
    rate
    |> LinearWeightDecay.new()
    |> LinearWeightDecay.decay(grid(spec))
    |> VoxelGrid.encode()
  end

  defp call("noop_decay", [spec]) do
    NoopDecay.decay(%NoopDecay{}, grid(spec)) |> VoxelGrid.encode()
  end

  defp call("union_merge", [spec_a, spec_b]) do
    Union.merge(grid(spec_a), grid(spec_b)) |> VoxelGrid.encode()
  end

  defp call("hard_goal_filter", [spec, goal_specs]) do
    HardGoalFilter.filter(grid(spec), goals(goal_specs))
    |> Enum.map(& &1.sender_id)
  end

  defp call("noop_goal_filter", [spec, goal_specs]) do
    NoopGoalFilter.filter(grid(spec), goals(goal_specs))
    |> Enum.map(& &1.sender_id)
  end

  defp call("negative_priority_max_pool", [values]),
    do: WeightPooler.negative_priority_max_pool(values)

  defp grid([voxel_size, voxels, weights]) do
    VoxelGrid.new(voxel_size, Enum.map(voxels, &List.to_tuple/1), weights)
  end

  defp goals(goal_specs) do
    Enum.map(goal_specs, fn %{"id" => id, "location" => location} ->
      attributes = %{sender_id: id, sender_type: :gsg}

      attributes =
        if location == nil, do: attributes, else: Map.put(attributes, :location, location)

      {:ok, goal} = Goal.new(attributes)
      goal
    end)
  end

  defp assert_close(actual, expected, path) when is_map(actual) and is_map(expected) do
    assert Enum.sort(Map.keys(actual)) == Enum.sort(Map.keys(expected)),
           "#{path}: keys #{inspect(Map.keys(actual))} vs #{inspect(Map.keys(expected))}"

    for key <- Map.keys(expected) do
      assert_close(Map.fetch!(actual, key), Map.fetch!(expected, key), "#{path}.#{key}")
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
