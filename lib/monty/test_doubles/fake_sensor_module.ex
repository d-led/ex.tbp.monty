defmodule Monty.TestDoubles.FakeSensorModule do
  @moduledoc """
  Monty's `FakeSensorModule`: a sensor that answers every step the same way.

  `tests/unit/frameworks/models/fakes/sensor_modules.py` exists to exercise the
  experiment shell without a camera in it — one message at the origin, the pose
  of an identity frame, and the observation itself carried as the message's
  features. The three configs that name it (`test/base_config/base`,
  `test/profile/base`, `test/run`) are Monty's harness fixtures, and they are
  here for the same reason: they step every part of a run and ask no question
  about perception.

  Nothing of it is a stand-in for a class this port has not written. It *is* the
  class the config names, which is why it lives under this tree's own name rather
  than in the module map's Monty side.
  """

  use Monty.Frameworks.Models.AbstractMontyClasses.SensorModule

  alias Monty.Cmp.Message
  alias Monty.Geometry.SurfacePoseVectors

  @enforce_keys [:sensor_module_id]
  defstruct sensor_module_id: nil

  @type t :: %__MODULE__{sensor_module_id: atom() | String.t()}

  @doc """
  The fake a config names, or `:unsupported_sensor_module` for any other class.

  Monty's fake takes nothing but its id, so a config that gives it features is
  still this fake: it reports them, and the message's own features are the pose.
  """
  @spec from_config(map(), keyword()) :: {:ok, t()} | {:error, term()}
  def from_config(%{"_target_" => target}, _options) do
    if String.ends_with?(target, ".FakeSensorModule") do
      {:ok, %__MODULE__{sensor_module_id: :patch}}
    else
      {:error, {:unsupported_sensor_module, target}}
    end
  end

  def from_config(%{} = config, _options),
    do: {:error, {:unsupported_sensor_module, Map.get(config, "_target_")}}

  @impl true
  def update_state(_agent_state, %__MODULE__{} = sensor), do: sensor

  @impl true
  def step(observation, _motor_only?, _ctx, %__MODULE__{} = sensor) do
    # Monty's own answer, value for value: the origin, an identity frame, the
    # observation carried as the message's features, and full confidence.
    pose_vectors = SurfacePoseVectors.new([0.0, 0.0, 1.0], [1.0, 0.0, 0.0], [0.0, 1.0, 0.0])

    {:ok, message} =
      Message.new(%{
        location: [0.0, 0.0, 0.0],
        morphological_features: %{"pose_vectors" => pose_vectors, "pose_fully_defined" => true},
        non_morphological_features: observation,
        confidence: 1.0,
        pass_message: true,
        process_features_in_lm: true,
        sender_id: sensor.sensor_module_id,
        sender_type: :sm
      })

    {message, sensor}
  end

  @impl true
  def reset(%__MODULE__{} = sensor), do: sensor

  @doc "Monty's fake keeps nothing, and says so with an empty record."
  @spec state_dict(t()) :: map()
  def state_dict(%__MODULE__{}), do: %{}
end
