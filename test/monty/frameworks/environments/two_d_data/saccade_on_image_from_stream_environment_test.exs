defmodule Monty.Frameworks.Environments.TwoDData.SaccadeOnImageFromStreamEnvironmentTest do
  # Monty's integration case for this world
  # (`tests/integration/frameworks/environments/embodied_data_test.py::test_saccade_on_image_stream_env_interface`)
  # drives it through the interface; what is asked here is the one thing that
  # world does differently from the scene-per-directory one: a frame is a file
  # among files, numbered, and a frame that is still being written is waited for.

  use ExUnit.Case, async: true

  alias ExTbpMonty.Core.Png
  alias Monty.Frameworks.Environments.TwoDData.SaccadeOnImageFromStreamEnvironment

  @patch_size 8
  @image_size 32

  setup do
    stream = Path.join(System.tmp_dir!(), "stream_#{System.unique_integer([:positive])}")
    File.mkdir_p!(stream)
    on_exit(fn -> File.rm_rf(stream) end)

    write_frame(stream, 0, 0.2)
    write_frame(stream, 1, 0.3)

    {:ok, stream: stream}
  end

  test "the frames in a stream are its scenes, in their own order", %{stream: stream} do
    environment =
      SaccadeOnImageFromStreamEnvironment.new(data_path: stream, patch_size: @patch_size)

    assert environment.scenes == ["0", "1"]
    assert environment.scene == "0"
    assert environment.layout == :stream
  end

  test "a frame is a whole observation, as a scene directory's capture is", %{stream: stream} do
    environment =
      SaccadeOnImageFromStreamEnvironment.new(data_path: stream, patch_size: @patch_size)

    patch = SaccadeOnImageFromStreamEnvironment.observations(environment)["agent_id_0"]["patch"]

    assert length(patch["depth"]) == @patch_size
    assert length(hd(patch["depth"])) == @patch_size
    assert patch["pixel_loc"] == [div(@image_size, 2), div(@image_size, 2)]
  end

  test "switching the frame loads the next one", %{stream: stream} do
    environment =
      SaccadeOnImageFromStreamEnvironment.new(data_path: stream, patch_size: @patch_size)

    next = SaccadeOnImageFromStreamEnvironment.switch_to_scene(environment, 1)

    assert next.scene == "1"
    # Frame 1 was written with a depth of 0.3 m, so its middle pixel is further.
    middle = next.depth |> Enum.at(div(@image_size, 2)) |> Enum.at(div(@image_size, 2))
    assert_in_delta middle, 0.3, 1.0e-6
  end

  test "a frame that never arrives is refused rather than waited for ever", %{stream: stream} do
    # Half a frame: a depth file, no colour image, and nothing writing either.
    File.write!(
      Path.join(stream, "depth_2.data"),
      for(_pixel <- 1..(@image_size * @image_size), into: <<>>, do: <<0.2::float-little-32>>)
    )

    assert_raise ArgumentError, ~r/did not arrive/, fn ->
      SaccadeOnImageFromStreamEnvironment.new(
        data_path: stream,
        patch_size: @patch_size,
        stream_wait_seconds: 0
      )
      |> SaccadeOnImageFromStreamEnvironment.switch_to_scene(2)
    end
  end

  defp write_frame(stream, index, depth) do
    colour =
      for row <- 0..(@image_size - 1), into: <<>> do
        for column <- 0..(@image_size - 1), into: <<>> do
          <<row * 8, column * 8, 128>>
        end
      end

    File.write!(
      Path.join(stream, "rgb_#{index}.png"),
      Png.rgb_bytes(colour, @image_size, @image_size)
    )

    File.write!(
      Path.join(stream, "depth_#{index}.data"),
      for(_pixel <- 1..(@image_size * @image_size), into: <<>>, do: <<depth::float-little-32>>)
    )
  end
end
