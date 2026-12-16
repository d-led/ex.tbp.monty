defmodule Monty.Validation.ProvenanceTest do
  @moduledoc """
  The record of which Monty revision each fixture came from, held to the tree.

  A recording is a fact about the commit it was taken from. These cases pin what
  the check calls a gap — a fixture with no entry, an entry recorded from
  another revision, a pin that disagrees with the module map, a page naming a
  different revision — and that the repository's own record has none.
  """

  use ExUnit.Case, async: true

  alias Monty.Validation.Provenance

  @pinned "0123456789abcdef0123456789abcdef01234567"
  @earlier "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

  setup do
    root =
      Path.join(System.tmp_dir!(), "monty-validation-#{System.unique_integer([:positive])}")

    File.mkdir_p!(Path.join([root, "test", "fixtures"]))
    File.mkdir_p!(Path.join([root, "priv", "monty"]))
    File.mkdir_p!(Path.join([root, "docs"]))
    File.mkdir_p!(Path.join([root, "scripts"]))
    on_exit(fn -> File.rm_rf!(root) end)

    {:ok, root: root}
  end

  test "a record with every fixture at the pinned revision has nothing wrong", %{root: root} do
    fixture(root, "monty_a.json")
    recorder(root, "scripts/record_monty_a.py")
    inputs(root, String.slice(@pinned, 0, 8))
    docs(root, "Recorded from `monty@#{String.slice(@pinned, 0, 8)}`.\n")

    manifest(root, %{"test/fixtures/monty_a.json" => entry()})

    assert Provenance.check(root: root, map_revision: @pinned) == %{
             pinned: @pinned,
             unrecorded: [],
             missing_recorders: [],
             disagreements: [],
             stale: []
           }
  end

  test "a fixture without an entry is named", %{root: root} do
    fixture(root, "monty_a.json")
    fixture(root, "monty_missing.jsonl")
    recorder(root, "scripts/record_monty_a.py")
    inputs(root, String.slice(@pinned, 0, 8))
    docs(root, "")
    manifest(root, %{"test/fixtures/monty_a.json" => entry()})

    result = Provenance.check(root: root, map_revision: @pinned)

    assert result.unrecorded == ["test/fixtures/monty_missing.jsonl"]
  end

  test "a fixture recorded from another revision is stale, with the recorder that refreshes it",
       %{root: root} do
    fixture(root, "monty_a.json")
    recorder(root, "scripts/record_monty_a.py")
    inputs(root, String.slice(@pinned, 0, 8))
    docs(root, "")
    manifest(root, %{"test/fixtures/monty_a.json" => entry(@earlier)})

    result = Provenance.check(root: root, map_revision: @pinned)

    assert result.stale == [
             %{
               fixture: "test/fixtures/monty_a.json",
               recorded: @earlier,
               current: @pinned,
               recorder: "scripts/record_monty_a.py"
             }
           ]

    assert result.unrecorded == []
    assert result.disagreements == []
  end

  test "an entry whose recorder is not in the tree is named", %{root: root} do
    fixture(root, "monty_a.json")
    inputs(root, String.slice(@pinned, 0, 8))
    docs(root, "")
    manifest(root, %{"test/fixtures/monty_a.json" => entry()})

    result = Provenance.check(root: root, map_revision: @pinned)

    assert result.missing_recorders == ["scripts/record_monty_a.py"]
  end

  test "the copied configs and the module map must pin the same Monty revision", %{root: root} do
    fixture(root, "monty_a.json")
    recorder(root, "scripts/record_monty_a.py")
    inputs(root, "ffffffff")
    docs(root, "")
    manifest(root, %{"test/fixtures/monty_a.json" => entry()})

    result = Provenance.check(root: root, map_revision: @pinned)

    assert result.disagreements == [
             "priv/monty/inputs.json names monty@ffffffff, the module map names monty@#{String.slice(@pinned, 0, 8)}"
           ]
  end

  test "a page naming a different Monty revision is a disagreement, with its line", %{
    root: root
  } do
    fixture(root, "monty_a.json")
    recorder(root, "scripts/record_monty_a.py")
    inputs(root, String.slice(@pinned, 0, 8))
    docs(root, "first line\nTaken from Monty at `#{@earlier}`.\n")
    manifest(root, %{"test/fixtures/monty_a.json" => entry()})

    result = Provenance.check(root: root, map_revision: @pinned)

    assert result.disagreements == [
             "docs/validation.md line 2 names monty@#{String.slice(@earlier, 0, 8)}, the module map names monty@#{String.slice(@pinned, 0, 8)}"
           ]
  end

  test "the repository's own record has no gaps" do
    result = Provenance.check()

    assert result.pinned != nil
    assert result.unrecorded == []
    assert result.missing_recorders == []
    assert result.disagreements == []
  end

  # -- the small tree a check reads ------------------------------------------

  defp fixture(root, name) do
    File.write!(Path.join([root, "test", "fixtures", name]), "{}\n")
  end

  defp recorder(root, path), do: File.write!(Path.join(root, path), "")

  defp inputs(root, monty) do
    File.write!(
      Path.join([root, "priv", "monty", "inputs.json"]),
      Jason.encode!(%{"monty" => monty})
    )
  end

  defp docs(root, text), do: File.write!(Path.join([root, "docs", "validation.md"]), text)

  defp manifest(root, fixtures) do
    path = Path.join([root, "test", "fixtures", "monty_provenance.json"])
    File.write!(path, Jason.encode!(%{"fixtures" => fixtures}, pretty: true))
  end

  defp entry(revision \\ @pinned) do
    %{
      "monty_revision" => revision,
      "recorder" => "scripts/record_monty_a.py",
      "environment" => %{"python" => "3.13.11"}
    }
  end
end
