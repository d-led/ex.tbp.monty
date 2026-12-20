defmodule Monty.Result.Ok do
  @moduledoc """
  A successful result: Monty's `result.py::Ok`.

  Mirrors `@dataclass(frozen=True, slots=True) class Ok[T]: value: T`.
  """

  @enforce_keys [:value]
  defstruct [:value]

  @type t :: %__MODULE__{value: term()}
end
