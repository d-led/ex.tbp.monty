defmodule Monty.Result do
  @moduledoc """
  The result of an operation that can refuse: Monty's `result.py`.

  Monty's `Result[T, E]` is a union of two frozen dataclasses, `Ok[T]` and
  `Err[E]`. Here those are `Monty.Result.Ok` and `Monty.Result.Err` structs,
  and this module is the shared type they form.
  """

  @type t :: Monty.Result.Ok.t() | Monty.Result.Err.t()
end
