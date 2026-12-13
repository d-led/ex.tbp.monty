defmodule Monty.Experiment.Environment.SaccadeOnImageFromStreamInterfaceTest do
  # Monty's integration case for this interface
  # (`tests/integration/frameworks/environments/embodied_data_test.py::test_saccade_on_image_stream_env_interface`)
  # ends by asserting that a finished episode cycles the world to the next frame;
  # that cycle is what this asks, and the target every frame gets.

  use ExUnit.Case, async: true

  alias ExTbpMonty.Core.Png
  alias Monty.Experiment.Environment.SaccadeOnImageFromStreamInterface
  alias Monty.Frameworks.Environments.TwoDData.SaccadeOnImageFromStreamEnvironment

  @image_size 32
  @patch_size 8

  setup do
    stream =
      Path.join(System.tmp_dir!(), "stream_interface_#{System.unique_integer([:positive])}")

    File.mkdir_p!(stream)
    on_exit(fn -> File.rm_rf(stream) end)

    for index <- 0..2, do: write_frame(stream, index)

    world =
      SaccadeOnImageFromStreamEnvironment.new(data_path: stream, patch_size: @patch_size)

    {:ok,
     world: world, interface: SaccadeOnImageFromStreamInterface.new(frames: length(world.scenes))}
  end

  test "an epoch starts at the first frame", %{world: world, interface: interface} do
    {:ok, interface, world} =
      SaccadeOnImageFromStreamInterface.pre_epoch(
        %{interface | current_scene: 2},
        SaccadeOnImageFromStreamEnvironment.switch_to_scene(world, 2)
      )

    assert interface.current_scene == 0
    assert world.scene == "0"
  end

  test "a finished episode cycles to the next frame, and the last one wraps", %{
    world: world,
    interface: interface
  } do
    {:ok, first, world} = SaccadeOnImageFromStreamInterface.post_episode(interface, world)
    assert first.current_scene == 1
    assert world.scene == "1"
    assert first.episodes == 1

    {:ok, last, _world} =
      SaccadeOnImageFromStreamInterface.post_episode(%{first | current_scene: 2}, world)

    assert last.current_scene == 0
  end

  test "every frame's target is the same unnamed point at the origin", %{
    world: world,
    interface: interface
  } do
    {:ok, interface, _world} =
      SaccadeOnImageFromStreamInterface.change_scene_by_idx(interface, 1, world)

    assert interface.primary_target["object_name"] == "no_label"
    assert interface.primary_target["position"] == [0.0, 0.0, 0.0]
    assert interface.primary_target["rotation"] == [1.0, 0.0, 0.0, 0.0]
  end

  defp write_frame(stream, index) do
    colour =
      for row <- 0..(@image_size - 1), into: <<>> do
        for column <- 0..(@image_size - 1), into: <<>>, do: <<row * 8, column * 8, 128>>
      end

    File.write!(
      Path.join(stream, "rgb_#{index}.png"),
      Png.rgb_bytes(colour, @image_size, @image_size)
    )

    File.write!(
      Path.join(stream, "depth_#{index}.data"),
      for(_pixel <- 1..(@image_size * @image_size), into: <<>>, do: <<0.2::float-little-32>>)
    )
  end
end
