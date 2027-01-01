defmodule Monty.Attention.AttentionSystem do
  @moduledoc """
  What attention does to a step — Monty's `attention/attention_system.py`.

  Sensors propose where to look (`Monty.Cmp.AttentionRegion`), the goal generator
  proposes what to do (`Monty.Cmp.Goal`), and the attention system sits between
  them: it keeps a grid of how interesting each part of space has been, and it
  answers which goals are worth pursuing given that grid.

  Monty declares the contract as a `Protocol` over `filter_sm_percepts`,
  `filter_goals`, `reset` and `state_dict`, and the systems are objects with a
  `_grid` they mutate. Here the system is a struct and the filters answer
  `{system, result}` — the caller threads the system, so what a step did is
  visible in its return value rather than only in the object afterwards.
  """

  alias Monty.Attention.AttentionSystem.FilteredGoals
  alias Monty.Cmp.{AttentionRegion, Goal, Message}
  alias Monty.Memento

  @doc "Step the attention system prior to any filtering."
  @callback step(system :: term()) :: system :: term()

  @doc "Filter the sensor modules' percepts given where the sensors looked."
  @callback filter_sm_percepts(system :: term(), %{optional(String.t()) => Message.t()}, [
                AttentionRegion.t()
              ]) :: {system :: term(), %{optional(String.t()) => Message.t()}}

  @doc "Filter the sensor and learning modules' goals given where the sensors looked."
  @callback filter_goals(
              system :: term(),
              %{optional(String.t()) => [Goal.t()]},
              %{optional(String.t()) => [Goal.t()]},
              [AttentionRegion.t()]
            ) :: {system :: term(), FilteredGoals.t()}

  @doc "Forget everything attention has learned."
  @callback reset(system :: term()) :: system :: term()

  @doc "The system's state, for a recording run."
  @callback state_dict(system :: term()) :: Memento.t()
end
