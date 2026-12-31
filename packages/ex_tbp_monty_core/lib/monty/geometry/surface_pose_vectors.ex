defmodule Monty.Geometry.SurfacePoseVectors do
  @moduledoc """
  Surface normal and the two principal curvature directions.

  Mirrors `tbp/monty/geometry.py::SurfacePoseVectors`.

  `value` is a 3×3 matrix in row-major order, in `[z (surface normal),
  x (principal curvature 1), y (principal curvature 2)]` order. It is a proper
  rotation: orthonormal rows within `Monty.Math.default_tolerance/0`, and a
  right-handed frame. A frame that is neither raises, as Monty's does since
  0.64 — the frame is what a hypothesis is turned by, and a left-handed one
  matches an object to its mirror image without any number looking wrong.

  A struct written by hand (`%SurfacePoseVectors{value: ...}`) skips this;
  build one through `new/1` or `new/3`.
  """

  alias Monty.Geometry
  alias Monty.Math

  @enforce_keys [:value]
  defstruct [:value]

  @type vector :: [float()]
  @type t :: %__MODULE__{value: [vector()]}

  # numpy's `isclose` against the 1.0 a determinant is compared to: an absolute
  # slack of 1e-8 and a relative one of 1e-5.
  @determinant_tolerance 1.0e-8 + 1.0e-5

  @doc """
  Pose vectors from a 3×3 matrix, refusing a frame that is not a proper
  rotation.

  Monty's constructor: the matrix is taken as the frame it claims to be, or
  the reason it cannot be is the error.
  """
  @spec new([vector()]) :: t()
  def new(value) do
    shape = shape_of(value)

    cond do
      shape != {3, 3} ->
        raise ArgumentError, "Pose vectors must have shape (3, 3) but have #{shape_text(shape)}"

      not orthonormal?(value) ->
        raise ArgumentError, "Pose vectors must be orthonormal but are #{inspect(value)}"

      not right_handed?(value) ->
        raise ArgumentError, "Pose vectors must be right-handed but are #{inspect(value)}"

      true ->
        %__MODULE__{value: value}
    end
  end

  @doc "Builds pose vectors from three row vectors."
  @spec new(vector(), vector(), vector()) :: t()
  def new(surface_normal, principal_curvature_1, principal_curvature_2),
    do: new([surface_normal, principal_curvature_1, principal_curvature_2])

  @spec surface_normal(t()) :: vector()
  def surface_normal(%__MODULE__{value: [normal, _, _]}), do: normal

  @spec principal_curvature_1(t()) :: vector()
  def principal_curvature_1(%__MODULE__{value: [_, pc1, _]}), do: pc1

  @spec principal_curvature_2(t()) :: vector()
  def principal_curvature_2(%__MODULE__{value: [_, _, pc2]}), do: pc2

  # Monty's `value @ value.T` against the identity: the rows are orthonormal
  # exactly when that product is I. An entry that is not a number — `nil`, the
  # port's NaN, since the BEAM has no NaN float — is not orthonormal to
  # anything, and is refused before a dot product can raise on it.
  defp orthonormal?([first, second, third] = value) do
    tolerance = Math.default_tolerance()

    Enum.all?(value, fn row -> Enum.all?(row, &is_number/1) end) and
      Enum.all?(
        [
          {1.0, Geometry.dot(first, first)},
          {0.0, Geometry.dot(first, second)},
          {0.0, Geometry.dot(first, third)},
          {0.0, Geometry.dot(second, first)},
          {1.0, Geometry.dot(second, second)},
          {0.0, Geometry.dot(second, third)},
          {0.0, Geometry.dot(third, first)},
          {0.0, Geometry.dot(third, second)},
          {1.0, Geometry.dot(third, third)}
        ],
        fn {expected, entry} -> abs(entry - expected) <= tolerance end
      )
  end

  # The scalar triple product, which is the determinant of the three rows.
  defp right_handed?([[a1, a2, a3], [b1, b2, b3], [c1, c2, c3]]) do
    determinant =
      a1 * (b2 * c3 - b3 * c2) - a2 * (b1 * c3 - b3 * c1) + a3 * (b1 * c2 - b2 * c1)

    abs(determinant - 1.0) <= @determinant_tolerance
  end

  # numpy's shape, as the message names it.
  defp shape_of([first | _rest] = value) when is_list(first), do: {length(value), length(first)}
  defp shape_of(value), do: {length(value)}

  defp shape_text({rows, columns}), do: "(#{rows}, #{columns})"
  defp shape_text({rows}), do: "(#{rows},)"
end
