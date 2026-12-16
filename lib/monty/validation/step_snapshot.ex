defmodule Monty.Validation.StepSnapshot do
  @moduledoc """
  A learning module's episode state, small enough to write down and reload.

  A `Monty.Runtime` model is a set of processes, so a probe that wants to start
  a replay at step *k* needs the learning module's state as a value. The module
  itself is not such a value: it holds the graph memory, the hypotheses updater
  built over that memory, and a goal generator that points back at the module —
  writing the whole struct duplicates the memory several times and carries the
  k-d indexes inside it, which are native references and do not survive being
  reloaded in another VM.

  `take/1` keeps what a step changes: the buffer, the hypotheses, the possible
  matches, the conclusion and the updater's per-episode state. What is built
  from configuration or memory is left to the module the replay starts with;
  `restore/2` puts the taken state onto that module. The snapshot is a map of
  plain values and binaries, so it can be serialized with `:erlang` and holds no
  native references.

  The memory is not part of the snapshot: an evaluation replay starts from the
  same setup's library, and a training replay that changed memory would need the
  memory written as well.
  """

  alias Monty.Frameworks.Models.EvidenceMatching.LearningModule.EvidenceGraphLM
  alias Monty.Frameworks.Models.GoalGeneration.{EvidenceGoalGenerator, GraphGoalGenerator}

  @structural [:graph_memory, :gsg, :hypotheses_updater]
  @updater_structural [:graph_memory, :displacer, :scorer]

  @type t :: %{
          fields: map(),
          updater: {module(), map()} | nil,
          gsg: term()
        }

  @doc """
  The episode state of `lm`, as plain values that can be written down.
  """
  @spec take(EvidenceGraphLM.t()) :: t()
  def take(%EvidenceGraphLM{} = lm) do
    fields = lm |> Map.from_struct() |> Map.drop(@structural)

    %{
      fields: fields,
      updater: take_updater(lm.hypotheses_updater),
      gsg: take_gsg(lm.gsg)
    }
  end

  @doc """
  `fresh` with the episode state in `snapshot` restored.

  `fresh` supplies the configuration, memory and built updater/goal generator;
  the snapshot supplies what the episode has changed.
  """
  @spec restore(EvidenceGraphLM.t(), t()) :: EvidenceGraphLM.t()
  def restore(%EvidenceGraphLM{} = fresh, %{} = snapshot) do
    restored =
      Enum.reduce(snapshot.fields, fresh, fn {key, value}, lm -> Map.replace!(lm, key, value) end)

    restored =
      %{
        restored
        | hypotheses_updater: restore_updater(snapshot.updater, fresh.hypotheses_updater)
      }

    %{restored | gsg: restore_gsg(snapshot.gsg, fresh)}
  end

  defp take_updater(nil), do: nil

  defp take_updater({module, updater}) do
    {module, updater |> Map.from_struct() |> Map.drop(@updater_structural)}
  end

  defp restore_updater(nil, fresh), do: fresh

  defp restore_updater({module, fields}, {module, fresh}) do
    {module, Map.merge(fresh, fields)}
  end

  defp restore_updater({snapshot_module, _fields}, {fresh_module, _fresh}) do
    raise ArgumentError,
          "snapshot has a #{inspect(snapshot_module)} updater, but the module was built with " <>
            "#{inspect(fresh_module)}"
  end

  defp take_gsg(nil), do: nil

  defp take_gsg(%EvidenceGoalGenerator{base: %GraphGoalGenerator{} = base} = gsg),
    do: %{gsg | base: %{base | parent_lm: nil}}

  defp take_gsg(%GraphGoalGenerator{} = base), do: %{base | parent_lm: nil}
  defp take_gsg(other), do: other

  # The goal generator holds the module it read last so it can query its buffer
  # and hypothesis space. That pointer is replaced before every step (`point_at`),
  # so the snapshot drops it and restore points it at the fresh module.
  defp restore_gsg(nil, _fresh), do: nil

  defp restore_gsg(%EvidenceGoalGenerator{base: %GraphGoalGenerator{} = base} = gsg, fresh) do
    %{gsg | base: %{base | parent_lm: fresh}}
  end

  defp restore_gsg(%GraphGoalGenerator{} = base, fresh), do: %{base | parent_lm: fresh}
  defp restore_gsg(other, _fresh), do: other
end
