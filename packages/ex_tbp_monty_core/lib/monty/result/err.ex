defmodule Monty.Result.Err do
  @moduledoc """
  A refused result: Monty's `result.py::Err`.

  Mirrors `@dataclass(frozen=True, slots=True) class Err[E]: value: E`.
  """

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: term()}
end
