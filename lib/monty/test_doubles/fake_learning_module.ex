defmodule Monty.TestDoubles.FakeLearningModule do
  @moduledoc """
  Monty's `FakeLearningModule`: a module that is stepped and decides nothing.

  `tests/unit/frameworks/models/fakes/learning_modules.py` is a placeholder for
  the experiment shell's tests — every step is a no-op, no vote is cast, no goal
  proposed, and its only state is two attributes a test reads back. The configs
  that name it (`test/base_config/base`, `test/profile/base`, `test/run`) exist
  to step every part of a run once, not to recognise an object: their termination
  is a step limit, and it is what stops them.

  It is the class those configs name, not a stand-in for one this port has not
  written, so it answers Monty's own values: `send_out_vote` nothing,
  `conclusion` nothing, and `state_dict` the two attributes.
  """

  use Monty.Frameworks.Models.AbstractMontyClasses.LearningModule

  @enforce_keys [:test_attr_1, :test_attr_2]
  defstruct test_attr_1: true, test_attr_2: true

  @type t :: %__MODULE__{test_attr_1: term(), test_attr_2: term()}

  @doc "The fake a config names, or `:unsupported_learning_module` for another class."
  @spec from_config(map(), keyword()) :: {:ok, t()} | {:error, term()}
  def from_config(%{"_target_" => target}, _options) do
    if String.ends_with?(target, ".FakeLearningModule") do
      {:ok, %__MODULE__{test_attr_1: true, test_attr_2: true}}
    else
      {:error, {:unsupported_learning_module, target}}
    end
  end

  def from_config(%{} = config, _options),
    do: {:error, {:unsupported_learning_module, Map.get(config, "_target_")}}

  @doc "Monty's fake starts with nothing learned."
  @spec new(keyword()) :: t()
  def new(_options \\ []), do: %__MODULE__{test_attr_1: true, test_attr_2: true}

  @impl true
  def receive(
        _ctx,
        _sm_percepts,
        _lm_percepts,
        _lm_contexts,
        _lm_votes,
        %__MODULE__{} = module,
        _compute?
      ),
      do: {:ok, module}

  @impl true
  def send_out_vote(%__MODULE__{} = module), do: {nil, module}

  @impl true
  def receive_votes(_vote, %__MODULE__{} = module), do: {:ok, module}

  @impl true
  def reset_stm(%__MODULE__{} = module), do: module

  @impl true
  def add_lm_processing_to_buffer_stats(%__MODULE__{} = module, _processed?),
    do: module

  @impl true
  def observation_processed?(%__MODULE__{}), do: false

  @impl true
  def conclusion(%__MODULE__{}), do: nil

  @impl true
  def update_terminal_condition(%__MODULE__{} = module), do: {module, nil}

  @impl true
  def set_terminal_state(%__MODULE__{} = module, _terminal_state), do: module

  @impl true
  def set_experiment_mode(%__MODULE__{} = module, _mode), do: module

  @impl true
  def update_ltm_from_stm(%__MODULE__{} = module), do: module

  @impl true
  def set_target(%__MODULE__{} = module, _target), do: module

  @impl true
  def set_stepwise_target(%__MODULE__{} = module, _target), do: module

  @impl true
  def fixme_update_ground_truth(%__MODULE__{} = module), do: module

  @doc "The two attributes Monty's fake reports, and nothing else."
  @spec state_dict(t()) :: map()
  def state_dict(%__MODULE__{} = module),
    do: %{test_attr_1: module.test_attr_1, test_attr_2: module.test_attr_2}
end
