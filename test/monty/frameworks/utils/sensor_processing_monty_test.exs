defmodule Monty.Frameworks.Utils.SensorProcessingMontyTest do
  @moduledoc """
  Translations of the cases Monty 0.64 added to
  `tests/unit/frameworks/utils/sensor_processing_test.py`: the surface normal
  and the principal curvatures of a patch whose true plane or quadric is known.

  The patches come from `Monty.Test.SensorPatches`, which ports
  `tests/strategies/sensor_patches.py`. Each case names the Monty case it
  translates.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Monty.Frameworks.Utils.SensorProcessing
  alias Monty.Frameworks.Utils.SpatialArithmetics
  alias Monty.Geometry
  alias Monty.Math
  alias Monty.Test.SensorPatches

  # Monty's `NORMAL_TOLERANCE`: a normal fitted from a noisy patch may lean this
  # far from the plane the patch was drawn on.
  @normal_tolerance 1.0 * :math.pi() / 180.0

  # Monty's `PRINCIPAL_DIRECTION_TOLERANCE`: an exact patch's directions.
  @principal_direction_tolerance 0.01 * :math.pi() / 180.0

  # Monty's `TILTED_CURVATURE_TOLERANCE`, as a fraction of the larger curvature.
  @tilted_curvature_tolerance 0.01

  # Monty's `NOISY_CURVATURE_TOLERANCE`, as a fraction of 1 / length_scale.
  @noisy_curvature_tolerance 0.01

  @tolerance Math.default_tolerance()

  describe "the surface normal of a patch" do
    # test_noisy_flat_patch_returns_plane_normal_facing_the_sensor
    property "a noisy flat patch answers its plane's normal, facing the sensor" do
      check all(
              generated <- SensorPatches.flat_patch(),
              sensor_side <- StreamData.member_of([1.0, -1.0]),
              noise_seed <- StreamData.integer(0..4_294_967_295),
              max_runs: 20
            ) do
        patch = with_noise(generated.patch, generated.depth_noise, noise_seed)
        direction_to_sensor = along(generated.surface_normal, sensor_side)

        normal =
          SensorProcessing.surface_normal_total_least_squares(
            patch,
            generated.center_index,
            direction_to_sensor
          )

        assert normal != nil

        assert SpatialArithmetics.get_angle_between(normal, direction_to_sensor) <
                 @normal_tolerance
      end
    end

    # test_noise_free_flat_patch_returns_plane_normal
    property "a patch on a plane answers the plane's normal" do
      check all(generated <- SensorPatches.flat_patch(), max_runs: 20) do
        normal =
          SensorProcessing.surface_normal_total_least_squares(
            generated.patch,
            generated.center_index,
            generated.surface_normal
          )

        assert_close(normal, generated.surface_normal, @tolerance)
      end
    end

    # test_patch_center_off_object_has_no_valid_surface_normal
    property "a patch whose middle pixel is off the object has no normal" do
      check all(generated <- SensorPatches.flat_patch(), max_runs: 20) do
        patch =
          SensorPatches.keep_on_object(
            generated.patch,
            Enum.to_list(0..(generated.patch_width * generated.patch_width - 1)) --
              [generated.center_index]
          )

        assert SensorProcessing.surface_normal_total_least_squares(
                 patch,
                 generated.center_index,
                 generated.surface_normal
               ) == nil
      end
    end

    # test_single_on_object_point_has_no_valid_surface_normal
    property "one point on the object does not determine a normal" do
      check all(generated <- SensorPatches.flat_patch(), max_runs: 20) do
        patch = SensorPatches.keep_on_object(generated.patch, [generated.center_index])

        assert SensorProcessing.surface_normal_total_least_squares(
                 patch,
                 generated.center_index,
                 generated.surface_normal
               ) == nil
      end
    end

    # test_two_on_object_points_have_no_valid_surface_normal
    property "two points on the object do not determine a normal" do
      check all(generated <- SensorPatches.flat_patch(), max_runs: 20) do
        patch =
          SensorPatches.keep_on_object(generated.patch, [
            generated.center_index,
            generated.center_index + 1
          ])

        assert SensorProcessing.surface_normal_total_least_squares(
                 patch,
                 generated.center_index,
                 generated.surface_normal
               ) == nil
      end
    end

    # test_collinear_on_object_points_have_no_valid_surface_normal
    property "points on one line do not determine a normal" do
      check all(generated <- SensorPatches.flat_patch(), max_runs: 20) do
        row = Enum.map(-4..4, &(generated.center_index + &1))
        patch = SensorPatches.keep_on_object(generated.patch, row)

        assert SensorProcessing.surface_normal_total_least_squares(
                 patch,
                 generated.center_index,
                 generated.surface_normal
               ) == nil
      end
    end

    # test_noisy_center_pixel_at_object_edge_does_not_tilt_normal
    property "a noisy middle pixel at the object's edge does not tilt the normal" do
      check all(generated <- SensorPatches.flat_patch(), max_runs: 20) do
        width = generated.patch_width
        left_half = Enum.filter(0..(width * width - 1), &(rem(&1, width) <= div(width, 2)))

        patch =
          generated.patch
          |> SensorPatches.keep_on_object(left_half)
          |> add_to_point(
            generated.center_index,
            along(generated.surface_normal, generated.pixel_spacing * 0.5)
          )

        normal =
          SensorProcessing.surface_normal_total_least_squares(
            patch,
            generated.center_index,
            generated.surface_normal
          )

        assert normal != nil

        assert SpatialArithmetics.get_angle_between(normal, generated.surface_normal) <
                 @normal_tolerance
      end
    end
  end

  describe "the principal curvatures of a patch" do
    # test_true_normal_returns_curvatures_and_directions
    property "a patch on a known quadric answers its curvatures and directions" do
      check all(generated <- SensorPatches.curved_patch(), max_runs: 20) do
        curvatures =
          SensorProcessing.principal_curvatures(
            generated.patch,
            generated.center_index,
            generated.surface_normal
          )

        assert curvatures != nil
        assert_close(curvatures.pc1_curvature, generated.pc1_curvature, @tolerance)

        assert SensorPatches.angle_between_axes(
                 curvatures.pc1_direction,
                 generated.pc1_direction
               ) < @principal_direction_tolerance

        assert SensorPatches.angle_between_axes(
                 curvatures.pc2_direction,
                 generated.pc2_direction
               ) < @principal_direction_tolerance
      end
    end

    # test_tilted_normal_and_directions_form_right_handed_orthonormal_frame
    property "a tilted normal and the two directions form a right-handed frame" do
      check all(
              generated <- SensorPatches.curved_patch(),
              weighted <- StreamData.boolean(),
              max_runs: 20
            ) do
        curvatures =
          SensorProcessing.principal_curvatures(
            generated.patch,
            generated.center_index,
            generated.tilted_normal,
            weighted: weighted
          )

        assert curvatures != nil

        frame = [
          generated.tilted_normal,
          curvatures.pc1_direction,
          curvatures.pc2_direction
        ]

        assert_orthonormal(frame, @tolerance)
        assert_in_delta determinant(frame), 1.0, @tolerance
      end
    end

    # test_tilted_normal_does_not_change_curvatures
    property "a tilted normal does not change the curvatures" do
      check all(generated <- SensorPatches.curved_patch(), max_runs: 20) do
        curvatures =
          SensorProcessing.principal_curvatures(
            generated.patch,
            generated.center_index,
            generated.tilted_normal
          )

        assert curvatures != nil

        largest = max(abs(generated.pc1_curvature), abs(generated.pc2_curvature))
        tolerance = @tilted_curvature_tolerance * largest

        assert_close(curvatures.pc1_curvature, generated.pc1_curvature, tolerance)
        assert_close(curvatures.pc2_curvature, generated.pc2_curvature, tolerance)
      end
    end

    # test_umbilical_patch_has_equal_curvatures_and_orthonormal_frame
    property "a patch that bends the same way everywhere answers one curvature twice" do
      check all(
              generated <-
                SensorPatches.curved_patch(min_curvature_gap: 0.0, max_curvature_gap: 0.0),
              max_runs: 20
            ) do
        curvatures =
          SensorProcessing.principal_curvatures(
            generated.patch,
            generated.center_index,
            generated.surface_normal
          )

        assert curvatures != nil
        assert_close(curvatures.pc1_curvature, generated.pc1_curvature, @tolerance)
        assert_close(curvatures.pc2_curvature, generated.pc2_curvature, @tolerance)

        frame = [
          generated.surface_normal,
          curvatures.pc1_direction,
          curvatures.pc2_direction
        ]

        assert_orthonormal(frame, @tolerance)
      end
    end

    # test_patch_center_off_object_has_no_valid_principal_curvatures
    property "a patch whose middle pixel is off the object has no curvatures" do
      check all(generated <- SensorPatches.curved_patch(), max_runs: 20) do
        patch =
          generated.patch
          |> Enum.with_index()
          |> Enum.map(fn {row, index} ->
            if index == generated.center_index, do: List.replace_at(row, 3, 0.0), else: row
          end)

        assert SensorProcessing.principal_curvatures(
                 patch,
                 generated.center_index,
                 generated.surface_normal
               ) == nil
      end
    end

    # test_single_on_object_point_has_no_valid_principal_curvatures
    property "one point on the object does not determine curvatures" do
      check all(generated <- SensorPatches.curved_patch(), max_runs: 20) do
        patch = SensorPatches.keep_on_object(generated.patch, [generated.center_index])

        assert SensorProcessing.principal_curvatures(
                 patch,
                 generated.center_index,
                 generated.surface_normal
               ) == nil
      end
    end

    # test_five_on_object_points_have_no_valid_principal_curvatures
    property "five points on the object do not determine a quadric" do
      check all(generated <- SensorPatches.curved_patch(), max_runs: 20) do
        center = generated.center_index
        width = generated.patch_width

        patch =
          SensorPatches.keep_on_object(generated.patch, [
            center,
            center - 1,
            center + 1,
            center - width,
            center + width
          ])

        assert SensorProcessing.principal_curvatures(
                 patch,
                 center,
                 generated.surface_normal
               ) == nil
      end
    end

    # test_points_on_one_or_two_lines_have_no_valid_principal_curvatures
    property "points on one or two lines do not determine a quadric" do
      check all(
              generated <- SensorPatches.curved_patch(),
              n_lines <- StreamData.integer(1..2),
              is_row <- StreamData.boolean(),
              max_runs: 20
            ) do
        width = generated.patch_width
        lines = div(width, 2)..(div(width, 2) + n_lines - 1)

        indices =
          if is_row,
            do: Enum.map(lines, fn line -> line |> then(&(div(width, 2) * width + &1)) end),
            else: Enum.map(lines, fn column -> div(width, 2) * width + column end)

        patch = SensorPatches.keep_on_object(generated.patch, indices)

        assert SensorProcessing.principal_curvatures(
                 patch,
                 generated.center_index,
                 generated.surface_normal
               ) == nil
      end
    end

    # test_depth_noise_barely_changes_curvatures_and_keeps_frame_orthonormal
    property "depth noise barely changes the curvatures and keeps the frame orthonormal" do
      check all(
              generated <- SensorPatches.curved_patch(),
              noise_factor <- StreamData.float(min: 0.01, max: 0.05),
              noise_seed <- StreamData.integer(0..4_294_967_295),
              max_runs: 20
            ) do
        spacing = generated.length_scale / div(generated.patch_width, 2)

        patch =
          with_depth_noise(
            generated.patch,
            noise_factor * spacing,
            noise_seed,
            generated.surface_normal
          )

        curvatures =
          SensorProcessing.principal_curvatures(
            patch,
            generated.center_index,
            generated.surface_normal
          )

        assert curvatures != nil

        tolerance = @noisy_curvature_tolerance / generated.length_scale
        assert_close(curvatures.pc1_curvature, generated.pc1_curvature, tolerance)
        assert_close(curvatures.pc2_curvature, generated.pc2_curvature, tolerance)

        frame = [
          generated.surface_normal,
          curvatures.pc1_direction,
          curvatures.pc2_direction
        ]

        assert_orthonormal(frame, @tolerance)
      end
    end

    # test_noisy_center_pixel_barely_changes_curvatures
    property "a noisy middle pixel barely changes the curvatures" do
      check all(
              generated <- SensorPatches.curved_patch(),
              lift_factor <- StreamData.float(min: 0.25, max: 1.0),
              max_runs: 20
            ) do
        spacing = generated.length_scale / div(generated.patch_width, 2)

        patch =
          add_to_point(
            generated.patch,
            generated.center_index,
            along(generated.surface_normal, lift_factor * spacing)
          )

        curvatures =
          SensorProcessing.principal_curvatures(
            patch,
            generated.center_index,
            generated.surface_normal
          )

        assert curvatures != nil

        tolerance = @noisy_curvature_tolerance / generated.length_scale
        assert_close(curvatures.pc1_curvature, generated.pc1_curvature, tolerance)
        assert_close(curvatures.pc2_curvature, generated.pc2_curvature, tolerance)
      end
    end
  end

  # -- helpers ---------------------------------------------------------------

  defp with_noise(patch, scale, seed) do
    seed(seed)

    Enum.map(patch, fn [x, y, z, mask] ->
      [x + :rand.normal() * scale, y + :rand.normal() * scale, z + :rand.normal() * scale, mask]
    end)
  end

  defp with_depth_noise(patch, scale, seed, normal) do
    seed(seed)

    Enum.map(patch, fn [x, y, z, mask] ->
      [dx, dy, dz] = along(normal, :rand.normal() * scale)
      [x + dx, y + dy, z + dz, mask]
    end)
  end

  defp seed(seed), do: :rand.seed(:exsss, {seed, seed + 1, seed + 2})

  defp add_to_point(patch, index, offset) do
    patch
    |> Enum.with_index()
    |> Enum.map(fn {[x, y, z, mask], at} ->
      if at == index,
        do: [x + hd(offset), y + Enum.at(offset, 1), z + Enum.at(offset, 2), mask],
        else: [x, y, z, mask]
    end)
  end

  defp along(vector, factor), do: Enum.map(vector, &(&1 * factor))

  defp assert_close(actual, expected, tolerance) when is_number(actual) do
    assert_in_delta actual, expected, tolerance
  end

  defp assert_close(actual, expected, tolerance) do
    Enum.zip([actual, expected])
    |> Enum.each(fn {value, wanted} -> assert_in_delta value, wanted, tolerance end)
  end

  defp assert_orthonormal(frame, tolerance) do
    product = Geometry.mul(frame, Geometry.transpose(frame))

    Enum.zip([product, Geometry.identity()])
    |> Enum.each(fn {row, wanted} -> assert_close(row, wanted, tolerance) end)
  end

  defp determinant([[a, b, c], [d, e, f], [g, h, i]]) do
    a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g)
  end
end
