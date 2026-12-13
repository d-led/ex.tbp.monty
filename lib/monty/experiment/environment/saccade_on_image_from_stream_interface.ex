defmodule Monty.Experiment.Environment.SaccadeOnImageFromStreamInterface do
  @moduledoc """
  Which frame of a streamed capture an episode is about, and which one comes next.

  Mirrors `tbp/monty/experiment/environment.py::SaccadeOnImageFromStreamInterface`.
  A streamed capture has no scenes to name and no object to be of: Monty gives
  every episode the same target — `no_label`, at the origin, with no rotation —
  and the episode's only identity is which frame the world was switched to. So
  this interface is the frame counter and that fixed target.

  Monty cycles to `current_scene + 1` without end, because its stream keeps
  writing frames. A directory of frames is not endless, so the cycle wraps at the
  frames the world was opened with; a world fed by a live capture keeps growing
  only after a new `new/1`, and that difference is written down here rather than
  hidden in a mod.
  """

  alias Monty.Frameworks.Environments.TwoDData.SaccadeOnImageEnvironment
  alias Monty.Frameworks.Environments.TwoDData.SaccadeOnImageFromStreamEnvironment

  @enforce_keys [:frames]
  defstruct frames: 0,
            current_scene: 0,
            episodes: 0,
            epochs: 0,
            primary_target: nil,
            positioning_procedures: []

  @type t :: %__MODULE__{
          frames: non_neg_integer(),
          current_scene: non_neg_integer(),
          episodes: non_neg_integer(),
          epochs: non_neg_integer(),
          primary_target: map() | nil,
          positioning_procedures: list()
        }

  @typedoc """
  The streamed image world this interface switches frames of.

  The plain image world's type, because a streamed capture *is* that world opened
  with `layout: :stream`: this module answers `new/1` with it and delegates
  `step/2`, `reset/1`, `stop/1` and the rest to it, so the two names have one
  shape rather than two.
  """
  @type environment :: SaccadeOnImageEnvironment.t()

  @doc """
  The interface over a world's frames.

  Options: `:frames` (how many the world was opened with), and
  `:positioning_procedures`.
  """
  @spec new(keyword()) :: t()
  def new(options) do
    %__MODULE__{
      frames: Keyword.fetch!(options, :frames),
      positioning_procedures: Keyword.get(options, :positioning_procedures, [])
    }
  end

  @doc """
  An epoch always starts at the stream's first frame, as Monty's does.
  """
  @spec pre_epoch(t(), environment()) :: {:ok, t(), environment()}
  def pre_epoch(%__MODULE__{} = interface, environment),
    do: change_scene_by_idx(interface, 0, environment)

  @doc """
  The episode after this one: the next frame becomes the world's scene.
  """
  @spec post_episode(t(), environment()) :: {:ok, t(), environment()}
  def post_episode(%__MODULE__{} = interface, environment) do
    with {:ok, interface, environment} <- cycle_scene(interface, environment) do
      {:ok, %{interface | episodes: interface.episodes + 1}, environment}
    end
  end

  @doc "An epoch ends by counting, as Monty's does."
  @spec post_epoch(t()) :: t()
  def post_epoch(%__MODULE__{} = interface), do: %{interface | epochs: interface.epochs + 1}

  @doc """
  The next frame, wrapping at the last one the world holds.
  """
  @spec cycle_scene(t(), environment()) :: {:ok, t(), environment()}
  def cycle_scene(%__MODULE__{} = interface, environment) do
    next =
      if interface.frames == 0, do: 0, else: rem(interface.current_scene + 1, interface.frames)

    change_scene_by_idx(interface, next, environment)
  end

  @doc """
  Switches the world to the frame at `index`, and makes that the episode's target.

  Monty's target for this interface is the same for every frame — `no_label` at
  the origin — because a streamed capture arrives without a name.
  """
  @spec change_scene_by_idx(t(), non_neg_integer(), environment()) :: {:ok, t(), environment()}
  def change_scene_by_idx(%__MODULE__{} = interface, index, environment) do
    target = %{
      "object_name" => "no_label",
      "euler_rotation" => [0.0, 0.0, 0.0],
      "position" => [0.0, 0.0, 0.0],
      "rotation" => [1.0, 0.0, 0.0, 0.0],
      "scale" => [1.0, 1.0, 1.0]
    }

    {:ok, %{interface | current_scene: index, primary_target: target},
     SaccadeOnImageFromStreamEnvironment.switch_to_scene(environment, index)}
  end
end
