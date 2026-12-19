defmodule Monty.Context do
  @moduledoc """
  What a module needs to know about the run it is part of.

  Mirrors `tbp/monty/context.py::RuntimeContext`. Python threads one mutable
  `RandomState` through every module; here `rng` is the handle of the episode's
  one stream (`Monty.Random.Stream`), and a module draws from it in the order it
  is stepped — so the draws are NumPy's, in Monty's order, and a run is still a
  function of its episode seed.

  Every draw site — action samplers, camera message noise, environment transforms
  and sensor-module transforms — draws from this stream, as Monty's does.
  `docs/monty-differences.md` §2.1 records what the generator reproduces.

  The step is advanced by the coordinator, never by a module.
  """

  @enforce_keys [:episode_seed]
  defstruct episode_seed: 0, step: 0, mode: :matching, suppress_runtime_errors: false, rng: nil

  @type mode :: :matching | :exploratory

  @type t :: %__MODULE__{
          episode_seed: non_neg_integer(),
          step: non_neg_integer(),
          mode: mode(),
          suppress_runtime_errors: boolean(),
          rng: GenServer.server() | nil
        }

  @doc "A context for the first step of an episode."
  @spec new(non_neg_integer(), keyword()) :: t()
  def new(episode_seed, opts \\ []) do
    %__MODULE__{
      episode_seed: episode_seed,
      mode: Keyword.get(opts, :mode, :matching),
      suppress_runtime_errors: Keyword.get(opts, :suppress_runtime_errors, false)
    }
  end

  @doc "The same context one step later."
  @spec next(t()) :: t()
  def next(%__MODULE__{} = ctx), do: %{ctx | step: ctx.step + 1}

  @doc """
  The episode's one stream, which is what Monty's `ctx.rng` is.

  A module that draws — a sampler choosing an action, a noise transform adding
  a value — draws from this, in the order it is stepped. A context built by hand
  for a unit test has none until the test gives it one (`Monty.EpisodeStream`),
  and a draw asked of such a context says so rather than quietly answering a
  second stream of its own.
  """
  @spec rng(t()) :: GenServer.server()
  def rng(%__MODULE__{rng: nil}) do
    raise ArgumentError,
          "this context has no episode stream (ctx.rng); a module that draws needs one"
  end

  def rng(%__MODULE__{rng: server}), do: server
end
