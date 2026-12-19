defmodule Monty.Frameworks.EnvironmentUtils.Transforms.DepthTo3DMontyTest do
  @moduledoc """
  The port's depth-to-3D transform answers Monty's own recorded results.

  `scripts/record_monty_depth_to_3d.py` runs Monty's `DepthTo3DLocations` on
  views of the shapes experiments use — a clipped finger view, a distant
  agent's patch and view finder, and a semantic sensor's surface points — and
  records the observations Monty writes back. The port has to produce the same
  points, mask, depth image and camera-to-world frame for both the native
  kernel and the reference implementation.

  The floats are compared to `1.0e-9`: the fixture was recorded with the
  oracle's newer NumPy, whose linear-algebra last digits differ from the pinned
  Monty environment's while the arithmetic and the points are the same.

  `async: false`, because one test switches the native-kernels setting.
  """

  use ExUnit.Case, async: false

  alias Monty.Frameworks.EnvironmentUtils.Transforms.{DepthTo3DLocations, TransformContext}
  alias Monty.Frameworks.Models.MotorSystemState.{AgentState, SensorState}
  alias Monty.Geometry.Rotation

  @fixture Path.expand("../../../../fixtures/monty_depth_to_3d.json", __DIR__)

  setup do
    on_exit(fn -> Application.delete_env(:ex_tbp_monty, :native_kernels?) end)
    :ok
  end

  test "the native and reference transforms produce Monty's observations" do
    %{"agent_id" => agent_id, "cases" => cases} =
      @fixture |> File.read!() |> Jason.decode!()

    for %{"name" => name, "expected" => expected} = c <- cases do
      assert_case(c, agent_id, expected, name, true)
    end
  end

  test "the reference kernels produce Monty's observations too" do
    %{"agent_id" => agent_id, "cases" => cases} =
      @fixture |> File.read!() |> Jason.decode!()

    for %{"name" => name, "expected" => expected} = c <- cases do
      assert_case(c, agent_id, expected, name, false)
    end
  end

  defp assert_case(case, agent_id, expected, name, native?) do
    Application.put_env(:ex_tbp_monty, :native_kernels?, native?)
    transform = DepthTo3DLocations.from_config(case["transform"])
    ctx = %TransformContext{state: state(case["state"])}

    actual = DepthTo3DLocations.call(case["observations"], transform, ctx) |> Map.fetch!(agent_id)

    for {sensor_id, expected_observation} <- expected do
      assert_observation(
        actual[sensor_id],
        expected_observation,
        "#{name} / #{sensor_id}"
      )
    end
  end

  defp state(state) do
    Map.new(state, fn {agent_id, agent} ->
      {
        agent_id,
        %AgentState{
          position: agent["position"],
          rotation: rotation(agent["rotation_wxyz"]),
          sensors:
            Map.new(agent["sensors"], fn {sensor_id, sensor} ->
              {
                sensor_id,
                %SensorState{
                  position: sensor["position"],
                  rotation: rotation(sensor["rotation_wxyz"])
                }
              }
            end)
        }
      }
    end)
  end

  defp rotation([w, x, y, z]) do
    {:ok, rotation} = Rotation.from_quaternion({w, x, y, z})
    rotation
  end

  defp assert_observation(actual, expected, path) do
    assert Map.keys(actual) |> Enum.sort() == Map.keys(expected) |> Enum.sort(),
           "#{path}: the fields differ"

    for {field, expected_value} <- expected do
      assert_close(actual[field], expected_value, "#{path} / #{field}")
    end
  end

  defp assert_close(actual, expected, path) when is_list(actual) and is_list(expected) do
    assert length(actual) == length(expected),
           "#{path}: #{length(actual)} rows, expected #{length(expected)}"

    Enum.zip_with(actual, expected, fn a, e -> assert_close(a, e, path) end)
  end

  defp assert_close(actual, expected, path) when is_number(actual) and is_number(expected) do
    assert_in_delta actual, expected, 1.0e-9, "#{path}: #{actual} is not Monty's #{expected}"
  end

  defp assert_close(actual, expected, path) do
    assert actual == expected, "#{path}: #{inspect(actual)} is not Monty's #{inspect(expected)}"
  end
end
