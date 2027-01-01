defmodule Monty.Attention.Filter.NoopFilter do
  @moduledoc """
  Pass every entry through unchanged: Monty's `attention/filter.py::NoopFilter`.

  The default for percepts, because a filter that drops a percept changes what
  the learning modules see and that should be asked for rather than assumed.
  """

  @behaviour Monty.Attention.Filter

  @impl Monty.Attention.Filter
  def filter(_voxel_grid, entries), do: entries
end
