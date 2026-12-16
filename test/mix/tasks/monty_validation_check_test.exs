defmodule Mix.Tasks.Monty.Validation.CheckTest do
  @moduledoc """
  The validation check prints stale fixtures with their refresh commands and
  refuses a record that has no revision.

  A fixture recorded from an earlier Monty commit is a fact about that commit,
  so the task prints it and exits zero; a fixture with no revision at all is a
  gap in the record and fails the task.
  """

  use ExUnit.Case, async: false

  alias Monty.ModuleMap

  @pinned Map.fetch!(ModuleMap.sources(), "monty") |> Map.fetch!("commit")
  @short String.slice(@pinned, 0, 8)
  @earlier "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

  setup do
    previous = Mix.shell()
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(previous) end)

    root = Path.join(System.tmp_dir!(), "monty-check-#{System.unique_integer([:positive])}")
    File.mkdir_p!(Path.join([root, "test", "fixtures"]))
    File.mkdir_p!(Path.join([root, "priv", "monty"]))
    File.mkdir_p!(Path.join([root, "docs"]))
    File.mkdir_p!(Path.join([root, "scripts"]))

    File.write!(
      Path.join([root, "priv", "monty", "inputs.json"]),
      Jason.encode!(%{"monty" => @short})
    )

    File.write!(Path.join([root, "docs", "validation.md"]), "")
    File.write!(Path.join([root, "scripts", "record_monty_a.py"]), "")
    File.write!(Path.join([root, "test", "fixtures", "monty_a.json"]), "{}\n")
    manifest(root, @pinned)

    on_exit(fn -> File.rm_rf!(root) end)
    {:ok, root: root}
  end

  test "a record at the pinned revision says so", %{root: root} do
    Mix.Tasks.Monty.Validation.Check.run(["--root", root])

    assert_received {:mix_shell, :info, [message]}
    assert message == "fixtures: all recorded from monty@#{@short}"
  end

  test "an earlier recording is listed with the command that refreshes it", %{root: root} do
    manifest(root, @earlier)

    Mix.Tasks.Monty.Validation.Check.run(["--root", root])

    messages = collect_info()
    assert Enum.any?(messages, &(&1 =~ "1 recorded from an earlier Monty revision"))
    assert Enum.any?(messages, &(&1 =~ "test/fixtures/monty_a.json: recorded aaaaaaaa"))

    assert Enum.any?(
             messages,
             &(&1 =~ "refresh: .monty-oracle/bin/python scripts/record_monty_a.py")
           )
  end

  test "a fixture with no revision fails the check", %{root: root} do
    File.write!(Path.join([root, "test", "fixtures", "monty_b.json"]), "{}\n")

    assert_raise Mix.Error, ~r/monty_b\.json has no recorded Monty revision/, fn ->
      Mix.Tasks.Monty.Validation.Check.run(["--root", root])
    end
  end

  defp manifest(root, revision) do
    entries = %{
      "test/fixtures/monty_a.json" => %{
        "monty_revision" => revision,
        "recorder" => "scripts/record_monty_a.py",
        "environment" => %{}
      }
    }

    path = Path.join([root, "test", "fixtures", "monty_provenance.json"])
    File.write!(path, Jason.encode!(%{"fixtures" => entries}))
  end

  defp collect_info(acc \\ []) do
    receive do
      {:mix_shell, :info, [message]} -> collect_info([message | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end
end
