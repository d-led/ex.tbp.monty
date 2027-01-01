defmodule Monty.Attention.Filter.HardFilter do
  @moduledoc """
  Keep only the entries that fall within a positively weighted voxel: Monty's
  `attention/filter.py::HardFilter`.

  The rules, in Monty's order:

    - an empty grid or an empty list filters nothing — the grid has no opinion
      yet;
    - an entry that lands outside the grid is dropped, unless *every* voxel is
      inhibited, in which case the grid means "not here" everywhere and an entry
      elsewhere is as good as any;
    - an entry in an inhibited voxel is dropped;
    - an entry in a positively weighted voxel is kept.

  An entry that carries no location is never filtered: it is not a place, so
  there is nothing to look up, and the filter's job is about places. Such entries
  come back after the ones that were looked up, in Monty's order.
  """

  @behaviour Monty.Attention.Filter

  alias Monty.Attention.VoxelGrid

  @impl Monty.Attention.Filter
  def filter(%VoxelGrid{} = grid, entries) do
    if VoxelGrid.size(grid) == 0 or entries == [] do
      entries
    else
      {located, unlocated} = Enum.split_with(entries, &(&1.location != nil))
      weights = VoxelGrid.weights_at_points(grid, Enum.map(located, & &1.location))
      inhibited? = grid |> VoxelGrid.weights() |> Enum.all?(&(&1 < 0))

      located
      |> Enum.zip(weights)
      |> Enum.filter(fn {_entry, weight} -> keep?(weight, inhibited?) end)
      |> Enum.map(fn {entry, _weight} -> entry end)
      |> Kernel.++(unlocated)
    end
  end

  # An entry outside the grid has no weight at all. Every voxel being inhibited is
  # the grid saying "not here" everywhere, so "elsewhere" is not refused.
  defp keep?(nil, inhibited?), do: inhibited?

  defp keep?(weight, _inhibited?), do: weight > 0
end
