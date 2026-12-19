defmodule Monty.Frameworks.Utils.SpatialArithmeticsParityTest do
  @moduledoc """
  The spatial arithmetic answers the numbers Monty recorded.

  `scripts/record_monty_spatial_arithmetics.py` records Monty's own
  `spatial_arithmetics` answers for fixed vectors, frames and rotations —
  normalization, projection, the angle forms, orthonormality, alignment, the
  right-hand angle, singularity, planar directions and frame multiplication.
  The port is fed the same inputs and compared with those answers.

  Monty returns `np.inf` where the port returns `:infinity`; the fixture spells
  that answer as `"infinity"`. Numbers are compared to `1.0e-12`; the boolean
  answers and the infinity answer are exact.

  `async: true`: the fixture is read-only and no application setting is touched.
  """

  use ExUnit.Case, async: true

  alias Monty.Frameworks.Utils.SpatialArithmetics

  @fixture Path.expand("../../../fixtures/monty_spatial_arithmetics.json", __DIR__)
  @tolerance 1.0e-12

  test "the port answers Monty's spatial arithmetic" do
    %{"cases" => cases} = @fixture |> File.read!() |> Jason.decode!()

    for %{"operation" => operation, "args" => args, "expected" => expected} <- cases do
      actual = call(operation, args)
      assert_close(actual, expected, operation)
    end
  end

  defp call("normalize", [vector]), do: SpatialArithmetics.normalize(vector)

  defp call("project_onto_tangent_plane", [vector, normal]),
    do: SpatialArithmetics.project_onto_tangent_plane(vector, normal)

  defp call("is_parallel", [first, second]),
    do: SpatialArithmetics.parallel?(first, second)

  defp call("get_angle", [first, second]),
    do: SpatialArithmetics.get_angle(first, second)

  defp call("get_angle_beefed_up", [first, second]),
    do: SpatialArithmetics.get_angle_beefed_up(first, second)

  defp call("get_angles_for_all_hypotheses", [hypotheses, queries]),
    do: SpatialArithmetics.get_angles_for_all_hypotheses(hypotheses, queries)

  defp call("get_angle_between", [first, second]),
    do: SpatialArithmetics.get_angle_between(first, second)

  defp call("check_orthonormal", [matrix]),
    do: SpatialArithmetics.check_orthonormal(matrix)

  defp call("align_orthonormal_vectors_as_matrix", [first, second]),
    do: SpatialArithmetics.align_orthonormal_vectors_as_matrix(first, second)

  defp call("align_multiple_orthonormal_vectors_as_matrices", [frames, target]),
    do: SpatialArithmetics.align_multiple_orthonormal_vectors_as_matrices(frames, target)

  defp call("get_right_hand_angle", [first, second, normal]),
    do: SpatialArithmetics.get_right_hand_angle(first, second, normal)

  defp call("non_singular_mat", [matrix]),
    do: SpatialArithmetics.non_singular_mat(matrix)

  defp call("get_more_directions_in_plane", [frame, count]),
    do: SpatialArithmetics.get_more_directions_in_plane(frame, count)

  defp assert_close(:infinity, "infinity", _path), do: :ok

  defp assert_close(actual, expected, path) when is_list(actual) and is_list(expected) do
    assert length(actual) == length(expected),
           "#{path}: length #{length(actual)} vs #{length(expected)}"

    Enum.zip_with(actual, expected, fn a, e -> assert_close(a, e, path) end)
  end

  defp assert_close(actual, expected, path) when is_number(actual) and is_number(expected) do
    assert_in_delta actual, expected, @tolerance, "#{path}: #{actual} vs #{expected}"
  end

  defp assert_close(actual, expected, path) do
    assert actual == expected, "#{path}: #{inspect(actual)} vs #{inspect(expected)}"
  end
end
