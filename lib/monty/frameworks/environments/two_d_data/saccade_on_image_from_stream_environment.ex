defmodule Monty.Frameworks.Environments.TwoDData.SaccadeOnImageFromStreamEnvironment do
  @moduledoc """
  Monty's `SaccadeOnImageFromStreamEnvironment`: the same image world, over frames
  another process writes.

  Monty writes this class as a subclass of `SaccadeOnImageEnvironment` and says
  in its own comment that it duplicates the parent's lines only because it does
  not call `super().__init__`. The one thing that actually differs is where a
  frame comes from: instead of `rgb_<version>.png` inside a scene directory, a
  streamed capture is `rgb_<n>.png` and `depth_<n>.data` in one directory, a
  frame per scene, and the files may be half written when the world looks for
  them. So this module opens the same world with `layout: :stream` and answers
  with it — the reading, the waiting, the unprojection and the saccades are one
  implementation, `Monty.Frameworks.Environments.TwoDData.SaccadeOnImageEnvironment`.

  A stream that stops writing is not a slower stream: a frame that has not
  arrived in a minute raises, saying which file it was waiting for.
  """

  @behaviour Monty.Simulators.Environment

  alias Monty.Frameworks.Environments.TwoDData.SaccadeOnImageEnvironment

  @doc """
  The world over the streamed frames in `:data_path`, started on frame 0.

  Options: `:data_path` (one directory of `rgb_<n>.png` and `depth_<n>.data`),
  `:patch_size`, `:depth_clip_value` and `:hfov`.
  """
  @impl true
  @spec new(keyword() | Path.t()) :: SaccadeOnImageEnvironment.t()
  def new(data_path) when is_binary(data_path), do: new(data_path: data_path)

  def new(options) do
    options
    |> Keyword.put(:layout, :stream)
    |> SaccadeOnImageEnvironment.new()
  end

  @impl true
  defdelegate step(environment, actions), to: SaccadeOnImageEnvironment

  @impl true
  defdelegate reset(environment), to: SaccadeOnImageEnvironment

  @impl true
  defdelegate stop(environment), to: SaccadeOnImageEnvironment

  @impl true
  defdelegate positions_itself?(), to: SaccadeOnImageEnvironment

  @doc "The scene a streamed world jumps to, by its number."
  @spec switch_to_scene(SaccadeOnImageEnvironment.t(), non_neg_integer()) ::
          SaccadeOnImageEnvironment.t()
  def switch_to_scene(environment, scene_id),
    do: SaccadeOnImageEnvironment.switch_to_object(environment, scene_id, 0)

  @doc "What the sensors see where the window is, as this world answers it."
  defdelegate observations(environment), to: SaccadeOnImageEnvironment

  @doc "Where the sensors are, as this world answers it."
  defdelegate state(environment), to: SaccadeOnImageEnvironment
end
