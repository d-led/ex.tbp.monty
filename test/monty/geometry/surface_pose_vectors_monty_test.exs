defmodule Monty.Geometry.SurfacePoseVectorsMontyTest do
  @moduledoc """
  Translations of `SurfacePoseVectorsTest` in `tests/unit/geometry_test.py`,
  which Monty 0.64 added with the constructor's check that a frame is a proper
  rotation.

  The rotations come from `Monty.Test.SensorPatches.rotation/0`, the port of
  `tests/strategies/geometry.py::rotation`.
  """

  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Monty.Geometry
  alias Monty.Geometry.Rotation
  alias Monty.Geometry.SurfacePoseVectors
  alias Monty.Test.SensorPatches

  # test_right_handed_orthonormal_vectors_are_accepted
  property "a right-handed orthonormal frame is accepted as it stands" do
    check all(rotation <- SensorPatches.rotation(), max_runs: 20) do
      matrix = Rotation.to_matrix(rotation)

      assert SurfacePoseVectors.new(matrix).value == matrix
    end
  end

  # test_left_handed_vectors_raise
  property "a frame whose rows are left-handed is refused" do
    check all(
            rotation <- SensorPatches.rotation(),
            row <- StreamData.integer(0..2),
            max_runs: 20
          ) do
      vectors =
        rotation
        |> Rotation.to_matrix()
        |> List.update_at(row, fn vector -> Enum.map(vector, &(-&1)) end)

      assert_raise ArgumentError,
                   "Pose vectors must be right-handed but are #{inspect(vectors)}",
                   fn -> SurfacePoseVectors.new(vectors) end
    end
  end

  # test_vectors_without_unit_length_raise
  property "a row that is not of unit length is refused" do
    check all(
            rotation <- SensorPatches.rotation(),
            row <- StreamData.integer(0..2),
            scale <-
              StreamData.one_of([
                StreamData.float(min: 0.0, max: 0.99),
                StreamData.float(min: 1.01, max: 2.0)
              ]),
            max_runs: 20
          ) do
      vectors =
        rotation
        |> Rotation.to_matrix()
        |> List.update_at(row, fn vector -> Enum.map(vector, &(&1 * scale)) end)

      assert_raise ArgumentError,
                   "Pose vectors must be orthonormal but are #{inspect(vectors)}",
                   fn -> SurfacePoseVectors.new(vectors) end
    end
  end

  # test_vectors_that_are_not_orthogonal_raise
  property "rows that are not square to each other are refused" do
    check all(
            rotation <- SensorPatches.rotation(),
            angle <- StreamData.float(min: 0.01, max: 1.0),
            max_runs: 20
          ) do
      [first, second, third] = Rotation.to_matrix(rotation)

      turned =
        Enum.zip_with([third, second], fn [across, down] ->
          :math.cos(angle) * across + :math.sin(angle) * down
        end)

      vectors = [first, second, turned]

      assert_raise ArgumentError,
                   "Pose vectors must be orthonormal but are #{inspect(vectors)}",
                   fn -> SurfacePoseVectors.new(vectors) end
    end
  end

  # test_nan_raises. The BEAM has no NaN float; the port's NaN is `nil`, which is
  # what a kernel's NaN reads back as.
  test "a frame holding a value that is not a number is refused" do
    vectors = List.duplicate(List.duplicate(nil, 3), 3)

    assert_raise ArgumentError,
                 "Pose vectors must be orthonormal but are #{inspect(vectors)}",
                 fn -> SurfacePoseVectors.new(vectors) end
  end

  # test_wrong_shape_raises
  test "a matrix that is not three by three is refused" do
    assert_raise ArgumentError, "Pose vectors must have shape (3, 3) but have (9,)", fn ->
      SurfacePoseVectors.new(List.flatten(Geometry.identity()))
    end
  end
end
