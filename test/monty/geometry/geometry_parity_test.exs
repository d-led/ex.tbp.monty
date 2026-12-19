defmodule Monty.Geometry.GeometryParityTest do
  @moduledoc """
  Geometry and rotation answers match the numbers Monty recorded.

  `scripts/record_monty_geometry.py` records `to_scalar_first/1`,
  `to_scalar_last/1`, and `Rotation` conversions and operations: Euler angles to
  matrix, wxyz quaternion and Euler angles back, quaternions and matrices to a
  rotation, applying a rotation to one or several vectors, inversion,
  composition, magnitude, the weighted mean, vector alignment and approximate
  equality.

  `mean` and `align_vectors` are compared by their rotation matrix: a
  quaternion and its negative are the same rotation, so the recorded answer
  leaves the sign out. Numbers compare to `1.0e-9`; the `approx_equal` verdicts
  are exact.

  `async: true`: the fixture is read-only and no application setting is touched.
  """

  use ExUnit.Case, async: true

  alias Monty.Geometry
  alias Monty.Geometry.Rotation

  @fixture Path.expand("../../fixtures/monty_geometry.json", __DIR__)
  @tolerance 1.0e-9

  test "the port answers Monty's geometry and rotation" do
    %{"cases" => cases} = @fixture |> File.read!() |> Jason.decode!()

    for %{"operation" => operation, "args" => args, "expected" => expected} <- cases do
      actual = call(operation, args)
      assert_close(actual, expected, "#{operation}#{inspect(args)}")
    end
  end

  defp call("to_scalar_first", [quaternion]), do: Geometry.to_scalar_first(quaternion)
  defp call("to_scalar_last", [quaternion]), do: Geometry.to_scalar_last(quaternion)
  defp call("identity", []), do: rotation_answers(Rotation.identity())

  defp call("from_euler_xyz_degrees", [angles]) do
    {:ok, rotation} = Rotation.from_euler_degrees(angles)
    rotation_answers(rotation)
  end

  defp call("from_euler_matrix", [angles]) do
    {:ok, rotation} = Rotation.from_euler_degrees(angles)
    matrix_answer(rotation)
  end

  defp call("magnitude", [angles]) do
    {:ok, rotation} = Rotation.from_euler_degrees(angles)
    Rotation.magnitude(rotation)
  end

  defp call("invert", [angles]) do
    {:ok, rotation} = Rotation.from_euler_degrees(angles)
    rotation_answers(Rotation.invert(rotation))
  end

  defp call("apply_vector", [angles, vector]) do
    {:ok, rotation} = Rotation.from_euler_degrees(angles)
    Rotation.apply(rotation, vector)
  end

  defp call("apply_vectors", [angles, vectors]) do
    {:ok, rotation} = Rotation.from_euler_degrees(angles)
    Rotation.apply(rotation, vectors)
  end

  defp call("apply_inverse", [angles, vector]) do
    {:ok, rotation} = Rotation.from_euler_degrees(angles)
    rotation |> Rotation.invert() |> Rotation.apply(vector)
  end

  defp call("from_matrix", [matrix]) do
    {:ok, rotation} = Rotation.from_matrix(matrix)
    rotation_answers(rotation)
  end

  defp call("from_quaternion", [[w, x, y, z]]) do
    {:ok, rotation} = Rotation.from_quaternion({w, x, y, z})
    rotation_answers(rotation)
  end

  defp call("multiply", [left_angles, right_angles]) do
    {:ok, left} = Rotation.from_euler_degrees(left_angles)
    {:ok, right} = Rotation.from_euler_degrees(right_angles)
    rotation_answers(Rotation.multiply(left, right))
  end

  defp call("approx_equal", [left_angles, right_angles, tolerance]) do
    {:ok, left} = Rotation.from_euler_degrees(left_angles)
    {:ok, right} = Rotation.from_euler_degrees(right_angles)
    Geometry.rotations_approx_equal?(left, right, tolerance)
  end

  defp call("approx_equal_same", [left_angles, right_angles, tolerance]) do
    call("approx_equal", [left_angles, right_angles, tolerance])
  end

  defp call("mean", [angles_list, weights]) do
    rotations = Enum.map(angles_list, &euler!/1)
    matrix_answer(Rotation.mean(rotations, weights))
  end

  defp call("align_vectors", [a_vectors, b_vectors, weights]) do
    {rotation, rssd} = Rotation.align_vectors(a_vectors, b_vectors, weights)
    %{"matrix" => Rotation.to_matrix(rotation), "rssd" => rssd}
  end

  defp euler!(angles) do
    {:ok, rotation} = Rotation.from_euler_degrees(angles)
    rotation
  end

  defp matrix_answer(rotation), do: %{"matrix" => Rotation.to_matrix(rotation)}

  defp rotation_answers(rotation) do
    %{
      "quaternion" => rotation |> Rotation.to_quaternion() |> Tuple.to_list(),
      "matrix" => Rotation.to_matrix(rotation),
      "euler_degrees" => Rotation.to_euler_degrees(rotation, nil)
    }
  end

  defp assert_close(actual, expected, path) when is_map(actual) and is_map(expected) do
    assert Enum.sort(Map.keys(actual)) == Enum.sort(Map.keys(expected)),
           "#{path}: keys #{inspect(Map.keys(actual))} vs #{inspect(Map.keys(expected))}"

    for key <- Map.keys(expected) do
      assert_close(Map.fetch!(actual, key), Map.fetch!(expected, key), "#{path}.#{key}")
    end
  end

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
