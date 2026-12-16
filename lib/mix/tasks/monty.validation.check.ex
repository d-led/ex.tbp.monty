defmodule Mix.Tasks.Monty.Validation.Check do
  @shortdoc "Checks that recorded fixtures name the Monty revision they came from"

  @moduledoc """
  Checks `test/fixtures/monty_provenance.json` against the tree it describes.

      mix monty.validation.check

  Every `monty_*` fixture must have an entry naming the Monty commit it was
  recorded from and the recorder that wrote it. `priv/monty/inputs.json` and the
  module map must name the same revision, and `docs/validation.md` must not name
  a different one.

  Fixtures recorded from an earlier commit are listed with the command that
  refreshes them. They are facts about that commit, not a contradiction in the
  record; the task fails only on a fixture with no revision, a recorder that is
  not in the tree, or two pins that disagree.
  """

  use Mix.Task

  alias Monty.Validation.Provenance

  @impl true
  def run(arguments) do
    {options, _rest, _invalid} = OptionParser.parse(arguments, strict: [root: :string])
    result = Provenance.check(options)

    case problems(result) do
      [] -> report(result)
      problems -> Mix.raise(Enum.join(problems, "\n"))
    end
  end

  defp problems(result) do
    Enum.map(result.unrecorded, &"fixtures: #{&1} has no recorded Monty revision") ++
      Enum.map(result.missing_recorders, &"fixtures: #{&1} is not in the tree") ++
      Enum.map(result.disagreements, &"fixtures: #{&1}")
  end

  defp report(%{stale: []} = result) do
    Mix.shell().info("fixtures: all recorded from monty@#{Provenance.short(result.pinned)}")
  end

  defp report(%{stale: stale}) do
    Mix.shell().info("fixtures: #{length(stale)} recorded from an earlier Monty revision:")

    Enum.each(stale, fn %{
                          fixture: fixture,
                          recorded: recorded,
                          current: current,
                          recorder: recorder
                        } ->
      Mix.shell().info(
        "  #{fixture}: recorded #{Provenance.short(recorded)}, " <>
          "the pinned revision is #{Provenance.short(current)}"
      )

      Mix.shell().info("    refresh: #{refresh_command(recorder, fixture)}")
    end)
  end

  defp refresh_command("scripts/record_monty_recognition_strategy.py", fixture) do
    ".monty-oracle/bin/python scripts/record_monty_recognition_strategy.py --out #{fixture}"
  end

  defp refresh_command("scripts/record_monty_episode.py", _fixture) do
    "scripts/record_monty_episode.py — in Monty's pinned environment; the invocation is in its docstring"
  end

  defp refresh_command(recorder, _fixture) do
    ".monty-oracle/bin/python #{recorder}"
  end
end
