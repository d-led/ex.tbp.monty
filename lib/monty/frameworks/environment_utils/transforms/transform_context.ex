defmodule Monty.Frameworks.EnvironmentUtils.Transforms.TransformContext do
  @moduledoc """
  What an environment transform knows about the step it is transforming.

  Mirrors `tbp/monty/frameworks/environment_utils/transforms.py::TransformContext`:
  the random stream, and where the agents and their sensors were.

  Monty passes its one runtime `rng` here. The port passes the episode's one
  `Monty.Random.Stream` (`Monty.Context.rng/1`), so a transform that adds noise
  draws NumPy's numbers in the same order as Monty's (`docs/monty-differences.md`
  §2.1).
  """

  @type rng :: Monty.Random.Stream.server() | nil
  @type state :: Monty.Frameworks.Models.MotorSystemState.ProprioceptiveState.t() | nil

  defstruct rng: nil, state: nil

  @type t :: %__MODULE__{rng: rng() | nil, state: state()}
end
