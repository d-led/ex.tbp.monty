defmodule Monty.Test.SensorPatches do
  @moduledoc """
  The patches `tests/strategies/sensor_patches.py` generates.

  A sensor patch whose true plane, or whose true quadric, is known exactly: a
  test that uses one knows the answer before the sensor is asked, so what it
  checks is the estimator and not a fixture's numbers.

  Both are a square grid in the plane `z = 0` — or on the quadric
  `z = (pc1·x² + pc2·y²)/2` — turned by a rotation, so a patch is not always
  axis-aligned and its normal is not always `z`. Rows are `[x, y, z, 1.0]`:
  where the pixel is, and that it is on the object.
  """

  use ExUnitProperties

  alias Monty.Frameworks.Utils.SpatialArithmetics
  alias Monty.Geometry
  alias Monty.Geometry.Rotation
  alias Monty.Math

  defmodule FlatPatch do
    @moduledoc "A patch on a known plane, and the plane it lies in."
    defstruct [:center_index, :depth_noise, :patch, :patch_width, :pixel_spacing, :surface_normal]
  end

  defmodule CurvedPatch do
    @moduledoc "A patch on a quadric of known principal curvatures."
    defstruct [
      :center_index,
      :length_scale,
      :patch,
      :patch_width,
      :pc1_curvature,
      :pc1_direction,
      :pc2_curvature,
      :pc2_direction,
      :surface_normal,
      :tilted_normal
    ]
  end

  @doc """
  A rotation, as `tests/strategies/geometry.py::rotation` draws one: a
  quaternion with no component near zero, normalised.
  """
  def rotation do
    gen all(
          quaternion <- StreamData.list_of(component(), length: 4),
          {:ok, rotation} = Rotation.from_quaternion(List.to_tuple(quaternion))
        ) do
      rotation
    end
  end

  defp component do
    StreamData.one_of([
      StreamData.float(min: -1.0, max: -1.0e-6),
      StreamData.float(min: 1.0e-6, max: 1.0)
    ])
  end

  @doc """
  A patch whose points all lie on one plane: a grid on `z = 0`, turned by a
  rotation, so its normal is the turned z axis.
  """
  def flat_patch do
    gen all(
          rotation <- rotation(),
          patch_width <- StreamData.integer(16..64),
          pixel_spacing <- StreamData.float(min: 1.0e-5, max: 1.0e-2),
          depth_noise_factor <- StreamData.float(min: 0.01, max: 0.05)
        ) do
      centre = div(patch_width, 2)
      offsets = grid_offsets(patch_width, pixel_spacing)
      locations = for y <- offsets, x <- offsets, do: [x, y, 0.0]

      %FlatPatch{
        center_index: patch_width * centre + centre,
        depth_noise: depth_noise_factor * pixel_spacing,
        patch: point_cloud(locations, rotation),
        patch_width: patch_width,
        pixel_spacing: pixel_spacing,
        surface_normal: turn([0.0, 0.0, 1.0], rotation)
      }
    end
  end

  @doc """
  A patch on the quadric `z = (pc1·x² + pc2·y²)/2`, turned by a rotation.

  The true values are known at the middle of the grid: the curvatures are `pc1`
  and `pc2`, the directions are the x and y axes, the normal is z, all turned
  with the patch. The curvatures are drawn relative to the patch's own size, so
  a patch of any size bends by a similar amount; `:min_curvature_gap` and
  `:max_curvature_gap` bound how far apart they are, and a gap of zero is an
  umbilical patch, which bends the same way in every direction.
  """
  def curved_patch(options \\ []) do
    min_gap = Keyword.get(options, :min_curvature_gap, 0.02)
    max_gap = Keyword.get(options, :max_curvature_gap, 0.1)

    gen all(
          rotation <- rotation(),
          patch_width <- StreamData.integer(16..64),
          length_scale <- StreamData.float(min: 1.0e-5, max: 1.0e-1),
          base_curvature <- StreamData.float(min: -0.1, max: 0.05),
          gap <- StreamData.float(min: min_gap, max: max_gap),
          tilt_degrees <- StreamData.float(min: 10.0, max: 20.0),
          tilt_direction <- StreamData.float(min: 0.0, max: 2.0 * :math.pi())
        ) do
      pc2_curvature = base_curvature / length_scale
      pc1_curvature = (base_curvature + gap) / length_scale
      centre = div(patch_width, 2)
      offsets = grid_offsets(patch_width, length_scale / centre)

      locations =
        for y <- offsets, x <- offsets do
          [x, y, (pc1_curvature * x * x + pc2_curvature * y * y) / 2.0]
        end

      tilt = Math.degrees(tilt_degrees)

      %CurvedPatch{
        center_index: patch_width * centre + centre,
        length_scale: length_scale,
        patch: point_cloud(locations, rotation),
        patch_width: patch_width,
        pc1_curvature: pc1_curvature,
        pc1_direction: turn([1.0, 0.0, 0.0], rotation),
        pc2_curvature: pc2_curvature,
        pc2_direction: turn([0.0, 1.0, 0.0], rotation),
        surface_normal: turn([0.0, 0.0, 1.0], rotation),
        tilted_normal:
          turn(
            [
              :math.sin(tilt) * :math.cos(tilt_direction),
              :math.sin(tilt) * :math.sin(tilt_direction),
              :math.cos(tilt)
            ],
            rotation
          )
      }
    end
  end

  @doc "The same patch with only the named pixels left on the object."
  def keep_on_object(patch, indices) do
    patch
    |> Enum.with_index()
    |> Enum.map(fn {[x, y, z, _mask], index} ->
      [x, y, z, if(index in indices, do: 1.0, else: 0.0)]
    end)
  end

  @doc """
  The angle between two directions, ignoring their signs.

  A surface bends the same way along a direction and its opposite, so a
  principal direction may come out with either sign; the angle between the axes
  is the smaller of the two.
  """
  @spec angle_between_axes([float()], [float()]) :: float()
  def angle_between_axes(axis_1, axis_2) do
    angle = SpatialArithmetics.get_angle_between(axis_1, axis_2)
    min(angle, :math.pi() - angle)
  end

  defp grid_offsets(patch_width, spacing) do
    centre = div(patch_width, 2)
    for index <- 0..(patch_width - 1), do: (index - centre) * spacing
  end

  defp point_cloud(locations, rotation) do
    matrix = Rotation.to_matrix(rotation)

    Enum.map(locations, fn point ->
      Geometry.apply(matrix, point) ++ [1.0]
    end)
  end

  defp turn(vector, rotation), do: Geometry.apply(Rotation.to_matrix(rotation), vector)
end
