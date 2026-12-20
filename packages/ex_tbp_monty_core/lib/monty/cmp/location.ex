defmodule Monty.Cmp.Location do
  @moduledoc """
  A location message: Monty's `cmp.py::Location`.

  A sender that has a location to share but no percept to send — a sensor module
  between observations — puts it in one of these.
  """

  @enforce_keys [:location, :sender_id]
  defstruct [:location, :sender_id]

  @type t :: %__MODULE__{
          location: Monty.Cmp.Message.vector(),
          sender_id: String.t()
        }
end
