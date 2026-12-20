defmodule Monty.Attention.AttentionSystem.FilteredGoals do
  @moduledoc """
  The goals attention kept, still grouped by sender: Monty's
  `attention/attention_system.py::FilteredGoals`.

  Mirrors `@dataclass class FilteredGoals: sm_goals, lm_goals`.
  """

  @enforce_keys [:sm_goals, :lm_goals]
  defstruct [:sm_goals, :lm_goals]

  @type t :: %__MODULE__{
          sm_goals: %{optional(String.t()) => [Monty.Cmp.Goal.t()]},
          lm_goals: %{optional(String.t()) => [Monty.Cmp.Goal.t()]}
        }
end
