defmodule Monty.Cmp.HasOptionalLocation do
  @moduledoc """
  Anything that may carry a location: Monty's `cmp.py::HasOptionalLocation`.

  Monty declares this as a `Protocol` with a single `location` property. A
  behaviour cannot describe a property, so this module records the protocol's
  contract for the CMP's location-bearing messages.
  """

  @type t :: %{location: Monty.Cmp.Message.vector() | nil}

  @callback location(t()) :: Monty.Cmp.Message.vector() | nil
end
