defmodule Monty.Experiment.RecognitionStrategy.StepType do
  @moduledoc """
  The kind of step Monty is taking: matching or exploring.

  Mirrors `tbp/monty/experiment/recognition_strategy.py::StepType`. Monty makes
  it an enum whose values are `"matching_step"` and `"exploratory_step"`; here
  those values are the atoms `:matching` and `:exploring`, and the strings only
  appear where a config or a stored step type needs them.
  """

  @typedoc "`tbp.monty`'s `StepType`."
  @type t :: :matching | :exploring

  @doc "The two step types, in Monty's declaration order."
  @spec all() :: [t()]
  def all, do: [:matching, :exploring]

  @doc "The step type's Monty value."
  @spec to_string(t()) :: String.t()
  def to_string(:matching), do: "matching_step"
  def to_string(:exploring), do: "exploratory_step"

  @doc "A step type from Monty's stored value, or `:error` for an unknown one."
  @spec from_string(String.t()) :: {:ok, t()} | :error
  def from_string("matching_step"), do: {:ok, :matching}
  def from_string("exploratory_step"), do: {:ok, :exploring}
  def from_string(_other), do: :error

  @doc "The step type of a runtime step state."
  @spec from_runtime(:matching | :exploratory) :: t()
  def from_runtime(:matching), do: :matching
  def from_runtime(:exploratory), do: :exploring
end
