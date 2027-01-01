defmodule Monty.Attention.Filter do
  @moduledoc """
  Which entries attention leaves alone — Monty's `attention/filter.py`.

  Attention can *propose* to look somewhere and a filter can refuse it: an entry
  that lands in a place the attention system has learned to avoid is not worth
  keeping this step, however well-specified it is. The same filter is applied to
  what the goal generator proposes and to the percepts the sensor modules
  produced.

  Monty declares the filter as a `Protocol` over `__call__(voxel_grid, entries)`
  for anything with an optional location. Here it is a behaviour whose
  `filter/2` is the same call, and the entry is this port's
  `Monty.Cmp.HasOptionalLocation` — a goal or a percept — whose `location` is
  `nil` when the entry does not say where it is.
  """

  alias Monty.Attention.VoxelGrid
  alias Monty.Cmp.HasOptionalLocation

  @doc "The entries to keep, given what attention knows."
  @callback filter(VoxelGrid.t(), [HasOptionalLocation.t()]) :: [HasOptionalLocation.t()]
end
