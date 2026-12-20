defmodule Monty.Frameworks.Models.AbstractMontyClasses.LearningModuleMessages do
  @moduledoc """
  What a learning module sends in one message round: Monty's
  `abstract_monty_classes.py::LearningModuleMessages`.

  Mirrors `@dataclass class LearningModuleMessages: contexts, percept, votes,
  goals, region`.
  """

  alias Monty.Cmp.{AttentionRegion, Goal, Message}

  @enforce_keys [:contexts, :percept, :votes, :goals, :region]
  defstruct [:contexts, :percept, :votes, :goals, :region]

  @type t :: %__MODULE__{
          contexts: %{optional(String.t()) => Message.t()},
          percept: Message.t() | nil,
          votes: term(),
          goals: [Goal.t()],
          region: AttentionRegion.t()
        }
end
