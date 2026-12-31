defmodule Monty.Frameworks.Utils.SensorProcessing.PrincipalCurvatures do
  @moduledoc """
  The principal curvatures of a surface at a point, and their directions.

  Mirrors `tbp/monty/frameworks/utils/sensor_processing.py::PrincipalCurvatures`.

  Curvature is negative where the surface bends away from the surface normal.
  The normal points out of the object, so a convex surface has negative
  curvatures and a concave one positive, and `pc1` is the larger signed value:
  on a convex cylinder it is the zero curvature along the axis.
  """

  @enforce_keys [:pc1_curvature, :pc2_curvature, :pc1_direction, :pc2_direction]
  defstruct [:pc1_curvature, :pc2_curvature, :pc1_direction, :pc2_direction]

  @type vector :: [float()]
  @type t :: %__MODULE__{
          pc1_curvature: float(),
          pc2_curvature: float(),
          pc1_direction: vector(),
          pc2_direction: vector()
        }

  @doc "The larger of the two signed curvatures, in 1/metres."
  @spec pc1_curvature(t()) :: float()
  def pc1_curvature(%__MODULE__{pc1_curvature: curvature}), do: curvature

  @doc "The smaller of the two signed curvatures, in 1/metres."
  @spec pc2_curvature(t()) :: float()
  def pc2_curvature(%__MODULE__{pc2_curvature: curvature}), do: curvature

  @doc "The direction the surface bends by `pc1_curvature` in."
  @spec pc1_direction(t()) :: vector()
  def pc1_direction(%__MODULE__{pc1_direction: direction}), do: direction

  @doc "The direction the surface bends by `pc2_curvature` in."
  @spec pc2_direction(t()) :: vector()
  def pc2_direction(%__MODULE__{pc2_direction: direction}), do: direction
end
