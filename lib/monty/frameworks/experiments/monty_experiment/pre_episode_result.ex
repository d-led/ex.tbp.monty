defmodule Monty.Frameworks.Experiments.MontyExperiment.PreEpisodeResult do
  @moduledoc """
  What `pre_episode` decided about an episode.

  Mirrors `tbp/monty/frameworks/experiments/monty_experiment.py::PreEpisodeResult`.
  `proceed` is whether the episode is run; when it is false, the experiment
  moves on to the next episode without terminating.
  """

  defstruct proceed: true

  @type t :: %__MODULE__{proceed: boolean()}
end
