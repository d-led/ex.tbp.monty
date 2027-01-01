defmodule Monty.Frameworks.Utils.SensorProcessingMontyFixtureTest do
  @moduledoc """
  The curvature fit and the surface normal answer what Monty answered.

  `test/fixtures/monty_sensor_processing.json` is recorded by
  `scripts/record_monty_sensor_processing.py`, which puts a set of patches —
  exact bowls, a saddle, a flat patch, an umbilical one, a tilted one, a noisy
  one with holes, a coarse 5×5 grid, random ones, and two that have no fit at
  all — to Monty's own `principal_curvatures` and
  `surface_normal_total_least_squares`. This test asks both paths of the port,
  the matcher's kernel and the Elixir reference, about the same patches and
  holds them to the record:

    * the two curvatures, to `1.0e-9` of the larger;
    * the directions' axes, to `1.0e-4` degrees;
    * the directions' sign where the patch decides it, which is what
      `sign_check` in the fixture records: an umbilical patch has no principal
      directions, and a quadric aligned with the tangent frame has a zero cross
      term whose sign is rounding noise in either implementation;
    * a fit, or nothing, exactly as Monty answered.

  The tolerances are far below Monty's own — a degree for a normal, `0.01`
  degrees for a direction — because the same patch is asked of both, so what is
  compared is the arithmetic and not only the geometry.

  `async: false`: the reference path is switched on by application configuration.
  """

  use ExUnit.Case, async: false

  alias Monty.Frameworks.Utils.SensorProcessing
  alias Monty.Frameworks.Utils.SensorProcessing.PrincipalCurvatures
  alias Monty.Frameworks.Utils.SpatialArithmetics

  @fixture Path.expand("../../../fixtures/monty_sensor_processing.json", __DIR__)

  # Of the larger curvature, as `max(1.0, abs(expected))`.
  @curvature_tolerance 1.0e-9

  # Degrees, for a direction and for the normal.
  @direction_tolerance 1.0e-6
  @normal_tolerance 1.0e-4

  @paths [:kernel, :reference]

  test "both paths answer Monty's curvatures, directions and normals" do
    %{"cases" => cases} = @fixture |> File.read!() |> Jason.decode!()

    for spec <- cases do
      check_normal(spec)
      for path <- @paths, do: check_curvatures(spec, path)
    end
  end

  defp check_curvatures(spec, path) do
    label = "#{spec["name"]} (#{path})"
    patch = spec["patch"]
    normal = spec["normal"]
    options = options(spec["options"])

    answer =
      through(path, fn ->
        SensorProcessing.principal_curvatures(patch, spec["centre"], normal, options)
      end)

    case spec["curvatures"] do
      nil ->
        assert answer == nil, "#{label}: Monty has no fit here"

      %{"pc1" => pc1, "pc2" => pc2} = recorded ->
        assert %PrincipalCurvatures{} = answer, "#{label}: Monty has a fit here"
        assert_curvature(answer.pc1_curvature, pc1, label, "pc1")
        assert_curvature(answer.pc2_curvature, pc2, label, "pc2")

        for {ours, theirs, name} <- [
              {answer.pc1_direction, recorded["pc1_direction"], "pc1_direction"},
              {answer.pc2_direction, recorded["pc2_direction"], "pc2_direction"}
            ] do
          assert_direction(ours, theirs, spec["sign_check"], label, name)
        end
    end
  end

  defp check_normal(spec) do
    label = "#{spec["name"]} (normal)"

    answer =
      SensorProcessing.surface_normal_total_least_squares(
        spec["patch"],
        spec["centre"],
        spec["normal"]
      )

    case spec["surface_normal"] do
      nil ->
        assert answer == nil, "#{label}: Monty has no normal here"

      recorded ->
        assert answer != nil, "#{label}: Monty has a normal here"

        assert degrees(angle(answer, recorded)) <= @normal_tolerance,
               "#{label}: #{degrees(angle(answer, recorded))} degrees from Monty's"
    end
  end

  defp assert_curvature(ours, theirs, label, name) do
    tolerance = @curvature_tolerance * max(1.0, abs(theirs))

    assert_in_delta ours,
                    theirs,
                    tolerance,
                    "#{label}: #{name} is #{ours} where Monty answered #{theirs}"
  end

  # A direction is a line through the surface, so an axis against an axis is the
  # question Monty's own tests ask. Where the patch decides which end of the line
  # is which, the direction itself has to agree — that is where the two
  # implementations could differ without the surface disagreeing.
  defp assert_direction(ours, theirs, sign_check, label, name) do
    separation = degrees(angle(ours, theirs))

    case sign_check do
      "sign" ->
        assert separation <= @direction_tolerance,
               "#{label}: #{name} is #{separation} degrees from Monty's, sign included"

      "axis" ->
        off = axis(separation)

        assert off <= @direction_tolerance,
               "#{label}: #{name} is #{off} degrees off Monty's axis"

      "none" ->
        # No principal directions to compare: the two curvatures are one number
        # answered twice, and which way the fit points is the arithmetic's own.
        :ok
    end
  end

  defp through(:kernel, fun), do: fun.()

  defp through(:reference, fun) do
    Application.put_env(:ex_tbp_monty, :native_kernels?, false)
    answer = fun.()
    Application.delete_env(:ex_tbp_monty, :native_kernels?)
    answer
  end

  # Only the option the recording changes; Monty's defaults are the port's.
  defp options(%{"weighted" => weighted}), do: [weighted: weighted]
  defp options(_defaults), do: []

  # The angle between two vectors, as a line: a direction and its negative are
  # the same axis.
  defp axis(angle), do: min(angle, 180.0 - angle)

  defp angle(one, other), do: SpatialArithmetics.get_angle_between(one, other)

  defp degrees(radians), do: radians * 180.0 / :math.pi()
end
