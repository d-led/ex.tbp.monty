defmodule Monty.Frameworks.Actions.ActionJSONParityTest do
  @moduledoc """
  Action JSON encoding matches the objects Monty recorded.

  `scripts/record_monty_action_json.py` encodes one fixed instance of every
  Monty action with `ActionJSONEncoder` and records its JSON object. The port
  builds the same action and compares `ActionJSONEncoder.encode/1` with it:
  the `"action"` name, every parameter, and a pose action's quaternion order.

  Numbers compare to `1.0e-12`; names, keys and container shapes are exact.

  `async: true`: the fixture is read-only and no application setting is touched.
  """

  use ExUnit.Case, async: true

  alias Monty.Frameworks.Actions.{
    ActionJSONEncoder,
    LookDown,
    LookUp,
    MoveForward,
    MoveTangentially,
    OrientHorizontal,
    OrientVertical,
    SetAgentPitch,
    SetAgentPose,
    SetSensorPitch,
    SetSensorPose,
    SetSensorRotation,
    SetYaw,
    TurnLeft,
    TurnRight
  }

  @fixture Path.expand("../../../fixtures/monty_action_json.json", __DIR__)
  @tolerance 1.0e-12

  @modules %{
    "look_down" => LookDown,
    "look_up" => LookUp,
    "move_forward" => MoveForward,
    "move_tangentially" => MoveTangentially,
    "orient_horizontal" => OrientHorizontal,
    "orient_vertical" => OrientVertical,
    "set_agent_pitch" => SetAgentPitch,
    "set_agent_pose" => SetAgentPose,
    "set_sensor_pitch" => SetSensorPitch,
    "set_sensor_pose" => SetSensorPose,
    "set_sensor_rotation" => SetSensorRotation,
    "set_yaw" => SetYaw,
    "turn_left" => TurnLeft,
    "turn_right" => TurnRight
  }

  test "the port encodes Monty's action objects" do
    %{"cases" => cases} = @fixture |> File.read!() |> Jason.decode!()

    for %{"action" => name, "fields" => fields, "expected" => expected} <- cases do
      module = Map.fetch!(@modules, name)
      {:module, ^module} = Code.ensure_loaded(module)
      action = struct(module, fields(fields))
      assert_close(ActionJSONEncoder.encode(action), expected, name)
    end
  end

  defp fields(fields) do
    Map.new(fields, fn
      {"rotation_quat", quaternion} -> {:rotation_quat, List.to_tuple(quaternion)}
      {key, value} -> {String.to_existing_atom(key), value}
    end)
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
