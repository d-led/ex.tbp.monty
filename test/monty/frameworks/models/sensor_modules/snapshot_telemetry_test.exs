defmodule Monty.Frameworks.Models.SensorModules.SnapshotTelemetryTest do
  use ExUnit.Case, async: true

  alias Monty.Frameworks.Models.SensorModules.SnapshotTelemetry
  alias Monty.Geometry.Rotation

  @rotation %Rotation{wxyz: {0.5, 0.5, 0.5, 0.5}}

  defp frame do
    :rand.seed(:exsss, {1, 2, 3})

    %{
      "depth" => for(_row <- 1..64, do: for(_pixel <- 1..64, do: :rand.uniform())),
      "cam_to_world" => for(_row <- 1..4, do: for(_column <- 1..4, do: :rand.uniform()))
    }
  end

  test "a raw observation comes back exactly as it was measured" do
    observation = frame()

    telemetry =
      SnapshotTelemetry.new()
      |> SnapshotTelemetry.raw_observation(observation, @rotation, [0.1, 0.2, 0.3])

    assert SnapshotTelemetry.state_dict(telemetry).raw_observations == [observation]

    assert SnapshotTelemetry.state_dict(telemetry).sm_properties == [
             %{sm_rotation: [0.5, 0.5, 0.5, 0.5], sm_location: [0.1, 0.2, 0.3]}
           ]
  end

  test "the observation is kept encoded rather than as a frame term" do
    observation = frame()

    telemetry =
      SnapshotTelemetry.raw_observation(
        SnapshotTelemetry.new(),
        observation,
        @rotation,
        [0.0, 0.0, 0.0]
      )

    [kept] = telemetry.raw_observations
    heap_bytes = :erts_debug.size(observation) * :erlang.system_info(:wordsize)

    assert is_binary(kept)
    assert byte_size(kept) * 3 < heap_bytes
  end
end
