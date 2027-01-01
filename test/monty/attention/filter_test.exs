defmodule Monty.Attention.FilterTest do
  @moduledoc """
  Translations of `tests/unit/attention/filter_test.py` (twelve cases: two for
  `NoopFilter`, ten for `HardFilter`).

  Both filters take anything that knows where it is (`HasOptionalLocation`), so
  every rule is drawn twice — once for goals and once for messages. Monty's
  fixture `voxel_grid_and_entries` builds a grid and three sets of entries —
  inside positively weighted voxels, inside negatively weighted voxels, and
  outside the grid — and each case hands one set to the filter.
  `grid_and_entries/2` below is that fixture, with the weight mix the case needs
  drawn explicitly because Monty's three weight strategies (`all_negative`,
  `with_positive`, `with_negative`) are what select the rule under test.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Monty.Attention.Filter.{HardFilter, NoopFilter}
  alias Monty.Attention.VoxelGrid
  alias Monty.Cmp.{Goal, Message}

  defp voxel do
    tuple({integer(-100..100), integer(-100..100), integer(-100..100)})
  end

  defp centre({x, y, z}, voxel_size) do
    [(x + 0.5) * voxel_size, (y + 0.5) * voxel_size, (z + 0.5) * voxel_size]
  end

  defp goal_anywhere do
    {:ok, goal} = Goal.new(%{sender_id: "attention-test", sender_type: :gsg})
    goal
  end

  defp goal_at(location) do
    {:ok, goal} = Goal.new(%{sender_id: "attention-test", sender_type: :gsg, location: location})
    goal
  end

  defp message_anywhere, do: message(nil)

  defp message_at(location), do: message(location)

  defp message(location) do
    %Message{
      location: location,
      morphological_features: %{},
      non_morphological_features: %{},
      confidence: 1.0,
      pass_message: true,
      process_features_in_lm: false,
      sender_id: "attention-test",
      sender_type: :sm
    }
  end

  # Monty's `goals_at` and `messages_at`: one entry per place, each carrying its
  # own fields.
  defp entries_at(:goal, locations), do: Enum.map(locations, &goal_at/1)
  defp entries_at(:message, locations), do: Enum.map(locations, &message_at/1)

  # Monty's `voxel_grid_and_entries`, with the weight mix the case needs: `:any`
  # (some voxel is negative, so the grid is not "inhibited everywhere"),
  # `:all_negative` (no voxel says "look here") or `:with_positive` (at least one
  # voxel does).
  defp grid_and_entries(mix, kind) do
    gen all(
          voxel_size <- float(min: 0.001, max: 1.0),
          candidates <- uniq_list_of(voxel(), min_length: 2, max_length: 6),
          occupied_count <- integer(1..(length(candidates) - 1)),
          drawn <- list_of(float(min: -1.0, max: 1.0), length: occupied_count)
        ) do
      {occupied, outside} = Enum.split(candidates, occupied_count)
      weighted = weights(drawn, mix)

      {positive, negative} =
        occupied |> Enum.zip(weighted) |> Enum.split_with(fn {_, w} -> w > 0 end)

      places = fn voxels -> Enum.map(voxels, fn {v, _} -> centre(v, voxel_size) end) end

      %{
        grid: VoxelGrid.new(voxel_size, occupied, weighted),
        in_positive: entries_at(kind, places.(positive)),
        in_negative: entries_at(kind, places.(negative)),
        out_of_grid: entries_at(kind, Enum.map(outside, &centre(&1, voxel_size)))
      }
    end
  end

  defp weights(drawn, :any), do: drawn
  defp weights(drawn, :all_negative), do: Enum.map(drawn, &(-abs(&1) - 0.5))
  defp weights([first | rest], :with_positive), do: [abs(first) + 0.5 | rest]
  defp weights([], :with_positive), do: []

  describe "NoopFilter.filter/2 (NoopFilterTest)" do
    # test_noop_filter_returns_all_goals
    property "returns every goal" do
      check all(goals <- list_of(member_of([goal_anywhere(), goal_at([0.0, 0.0, 0.0])]))) do
        assert NoopFilter.filter(VoxelGrid.empty(1.0), goals) == goals
      end
    end

    # test_noop_filter_returns_all_messages
    property "returns every message" do
      check all(
              messages <-
                list_of(member_of([message_anywhere(), message_at([0.0, 0.0, 0.0])]))
            ) do
        assert NoopFilter.filter(VoxelGrid.empty(1.0), messages) == messages
      end
    end
  end

  describe "HardFilter.filter/2 (HardFilterTest)" do
    # test_out_of_grid_goals_pass_when_grid_is_empty
    test "goals outside the grid pass when the grid is empty" do
      goals = [goal_anywhere(), goal_at([1000.0, 1000.0, 1000.0])]

      assert HardFilter.filter(VoxelGrid.empty(1.0), goals) == goals
    end

    # test_out_of_grid_messages_pass_when_grid_is_empty
    test "messages outside the grid pass when the grid is empty" do
      messages = [message_anywhere(), message_at([1000.0, 1000.0, 1000.0])]

      assert HardFilter.filter(VoxelGrid.empty(1.0), messages) == messages
    end

    # test_out_of_grid_goals_pass_when_all_voxel_weights_are_negative
    property "goals outside the grid pass when all voxel weights are negative" do
      check all(%{grid: grid, out_of_grid: goals} <- grid_and_entries(:all_negative, :goal)) do
        assert HardFilter.filter(grid, goals) == goals
      end
    end

    # test_out_of_grid_messages_pass_when_all_voxel_weights_are_negative
    property "messages outside the grid pass when all voxel weights are negative" do
      check all(%{grid: grid, out_of_grid: messages} <- grid_and_entries(:all_negative, :message)) do
        assert HardFilter.filter(grid, messages) == messages
      end
    end

    # test_out_of_grid_goals_filtered_out_when_there_are_voxels_with_positive_weights
    property "goals outside the grid are filtered out when some voxel has a positive weight" do
      check all(%{grid: grid, out_of_grid: goals} <- grid_and_entries(:with_positive, :goal)) do
        assert HardFilter.filter(grid, goals) == []
      end
    end

    # test_out_of_grid_messages_filtered_out_when_there_are_voxels_with_positive_weights
    property "messages outside the grid are filtered out when some voxel has a positive weight" do
      check all(
              %{grid: grid, out_of_grid: messages} <-
                grid_and_entries(:with_positive, :message)
            ) do
        assert HardFilter.filter(grid, messages) == []
      end
    end

    # test_goals_in_voxels_with_negative_weights_filtered
    property "goals in voxels with negative weights are filtered out" do
      check all(%{grid: grid, in_negative: goals} <- grid_and_entries(:any, :goal)) do
        assert HardFilter.filter(grid, goals) == []
      end
    end

    # test_messages_in_voxels_with_negative_weights_filtered
    property "messages in voxels with negative weights are filtered out" do
      check all(%{grid: grid, in_negative: messages} <- grid_and_entries(:any, :message)) do
        assert HardFilter.filter(grid, messages) == []
      end
    end

    # test_goals_in_voxels_with_positive_weights_pass
    property "goals in voxels with positive weights pass" do
      check all(%{grid: grid, in_positive: goals} <- grid_and_entries(:with_positive, :goal)) do
        assert HardFilter.filter(grid, goals) == goals
      end
    end

    # test_messages_in_voxels_with_positive_weights_pass
    property "messages in voxels with positive weights pass" do
      check all(
              %{grid: grid, in_positive: messages} <-
                grid_and_entries(:with_positive, :message)
            ) do
        assert HardFilter.filter(grid, messages) == messages
      end
    end
  end

  # The rule Monty's docstring states but no generated case reaches: an entry that
  # is not a place cannot be looked up, so it is never filtered, and it comes
  # back after the entries that were.
  describe "HardFilter.filter/2 (the rules stated in Monty's docstring)" do
    test "an entry that carries no location is never filtered, and comes back last" do
      grid = VoxelGrid.new(1.0, [{0, 0, 0}, {1, 0, 0}], [0.5, -0.5])
      located = goal_at([0.5, 0.5, 0.5])
      unlocated = goal_anywhere()

      assert HardFilter.filter(grid, [located, unlocated]) == [located, unlocated]
      assert HardFilter.filter(grid, [unlocated]) == [unlocated]
    end
  end
end
