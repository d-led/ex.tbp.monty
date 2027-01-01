defmodule Monty.Test.RecordingAttention do
  @moduledoc """
  An attention system that reports what it was handed and answers what it was
  told to.

  Monty's `monty_base_test.py` holds a `MagicMock` attention system and reads the
  arguments it was called with; this is the same idea as a struct, so a case can
  read the goals and the regions in the order `_pass_goals` builds them — and the
  answer it gives is what the motor system must then receive.

  It counts its own steps, which is the only way to see from outside that the
  coordinator puts the system back: a system stepped and thrown away counts one
  step however long the episode runs.
  """

  @behaviour Monty.Attention.AttentionSystem

  alias Monty.Attention.AttentionSystem.FilteredGoals

  defstruct notify: nil, keep: :first, steps: 0

  def new(opts \\ []),
    do: struct!(__MODULE__, Keyword.merge([notify: self(), keep: :first], opts))

  @impl true
  def step(%__MODULE__{} = system), do: system

  @impl true
  def filter_sm_percepts(%__MODULE__{} = system, sm_percepts, _regions),
    do: {system, sm_percepts}

  @impl true
  def filter_goals(%__MODULE__{} = system, sm_goals, lm_goals, regions) do
    goals = goals(sm_goals) ++ goals(lm_goals)
    send(system.notify, {:attention, goals, regions})
    {kept_sm, kept_lm} = keep_groups(system.keep, sm_goals, lm_goals)

    filtered = %FilteredGoals{sm_goals: kept_sm, lm_goals: kept_lm}
    {%{system | steps: system.steps + 1}, filtered}
  end

  @impl true
  def reset(%__MODULE__{} = system) do
    send(system.notify, :attention_reset)
    %{system | steps: 0}
  end

  @impl true
  def state_dict(%__MODULE__{} = system), do: %{steps: system.steps}

  defp goals(goals_by_sender),
    do: goals_by_sender |> Map.values() |> Enum.flat_map(&Enum.to_list/1)

  defp keep_groups(:all, sm_goals, lm_goals), do: {sm_goals, lm_goals}

  defp keep_groups(:first, sm_goals, lm_goals) do
    case Enum.find(sm_goals, fn {_id, goals} -> goals != [] end) do
      {id, [goal | _rest]} ->
        {%{id => [goal]}, %{}}

      nil ->
        case Enum.find(lm_goals, fn {_id, goals} -> goals != [] end) do
          {id, [goal | _rest]} -> {%{}, %{id => [goal]}}
          nil -> {%{}, %{}}
        end
    end
  end
end
