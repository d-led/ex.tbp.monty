defmodule Monty.Geometry.SurfaceNormal do
  @moduledoc """
  A surface normal vector, as a goal or a percept carries it.

  Mirrors `tbp/monty/geometry.py::SurfaceNormal` (the type that replaced
  `GazeDirection` in v0.62). It is a direction without a frame around it, so it
  cannot be rotated: `Monty.Cmp.Message.transform_morphological_features/3`
  refuses it, as Monty does, and a buffer refuses it as a stored feature
  (`TypeError` there, `{:error, :surface_normal_not_a_feature}` here).
  """

  @enforce_keys [:value]
  defstruct [:value]

  @type vector :: [float()]
  @type t :: %__MODULE__{value: vector()}

  @doc """
  The normal as a flat three-number row, which is how a feature row stores it.

  Mirrors `SurfaceNormal`'s use of `value.flatten()` in Monty's buffer.
  """
  @spec flatten(t()) :: vector()
  def flatten(%__MODULE__{value: value}), do: List.flatten(value)
end
