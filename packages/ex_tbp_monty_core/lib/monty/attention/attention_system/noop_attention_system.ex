defmodule Monty.Attention.AttentionSystem.NoopAttentionSystem do
  @moduledoc """
  Attention that has no opinion: Monty's
  `attention/attention_system.py::NoopAttentionSystem`.

  Every goal the goal generator proposes is passed through, and nothing is
  recorded. A task uses this when it wants the attention seam to exist without
  paying for it.
  """

  @behaviour Monty.Attention.AttentionSystem

  alias Monty.Attention.AttentionSystem.FilteredGoals

  defstruct []

  @type t :: %__MODULE__{}

  @impl Monty.Attention.AttentionSystem
  def step(%__MODULE__{} = system), do: system

  @impl Monty.Attention.AttentionSystem
  def filter_sm_percepts(%__MODULE__{} = system, sm_percepts, _regions),
    do: {system, sm_percepts}

  @impl Monty.Attention.AttentionSystem
  def filter_goals(%__MODULE__{} = system, sm_goals, lm_goals, _regions) do
    {system, %FilteredGoals{sm_goals: sm_goals, lm_goals: lm_goals}}
  end

  @impl Monty.Attention.AttentionSystem
  def reset(%__MODULE__{} = system), do: system

  @impl Monty.Attention.AttentionSystem
  def state_dict(%__MODULE__{}), do: %{}
end
