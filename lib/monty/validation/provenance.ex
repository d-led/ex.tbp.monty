defmodule Monty.Validation.Provenance do
  @moduledoc """
  Which Monty revision each recorded fixture came from, held to the tree.

  Every `scripts/record_monty_*.py` writes its fixture under `test/fixtures/`
  and records the Monty commit, the recorder and the interpreter it ran in
  (`scripts/monty_provenance.py`) in `test/fixtures/monty_provenance.json`.
  A recording can move the last digits when Monty or its libraries move, so the
  recording has to say what it is a fact about.

  `check/1` answers what does not match, in lists a caller can report:

    * `unrecorded` — a `monty_*` fixture with no manifest entry, or an entry
      with no revision
    * `missing_recorders` — a manifest entry whose recorder is not in the tree
    * `disagreements` — `priv/monty/inputs.json` and the module map naming
      different Monty revisions, or `docs/validation.md` naming a revision that
      is not the pinned one
    * `stale` — fixtures recorded from a revision other than the pinned one,
      with the recorder that refreshes them

  Stale is a listing, not a failure: a fixture recorded at an earlier commit is
  still a fact about that commit. The other three are the record contradicting
  itself.
  """

  @manifest "test/fixtures/monty_provenance.json"
  @manifest_name "monty_provenance.json"
  @inputs "priv/monty/inputs.json"
  @validation_doc "docs/validation.md"
  @fixture_dir "test/fixtures"

  # A revision claim in prose: `monty@<sha>`, `Monty at <sha>` (optionally
  # backticked), or the Python checkout named the same way.
  @revision_claim ~r/(?:monty@|Monty at `?|monty-orig`? at `?)([0-9a-f]{7,40})/

  @type stale :: %{
          fixture: String.t(),
          recorded: String.t(),
          current: String.t(),
          recorder: String.t()
        }

  @type result :: %{
          pinned: String.t() | nil,
          unrecorded: [String.t()],
          missing_recorders: [String.t()],
          disagreements: [String.t()],
          stale: [stale()]
        }

  @doc "The fixtures recorded from Monty: fixture path => what was recorded."
  @spec manifest(Path.t()) :: %{String.t() => map()}
  # sobelow_skip ["Traversal.FileModule"]
  def manifest(path \\ manifest_path()) do
    path
    |> File.read!()
    |> Jason.decode!()
    |> Map.get("fixtures", %{})
  end

  @doc """
  What in the record does not match the tree it describes.

  Options: `:root` (the project root, `File.cwd!()` by default), `:manifest`
  (a manifest path), and `:map_revision` (the revision the module map names;
  read from `Monty.ModuleMap.Data.sources/0` when omitted).
  """
  @spec check(keyword()) :: result()
  # sobelow_skip ["Traversal.FileModule"]
  def check(options \\ []) do
    root = Keyword.get(options, :root, File.cwd!())
    manifest = manifest(Keyword.get(options, :manifest, Path.join(root, @manifest)))
    inputs = inputs_revision(Path.join(root, @inputs))
    map = Keyword.get_lazy(options, :map_revision, &map_revision/0)
    pinned = map || inputs
    fixtures = fixtures(root)

    %{
      pinned: pinned,
      unrecorded: Enum.reject(fixtures, &recorded?(manifest, &1)),
      missing_recorders: missing_recorders(manifest, root),
      disagreements:
        pin_disagreements(inputs, map) ++
          doc_disagreements(Path.join(root, @validation_doc), pinned),
      stale: stale(manifest, fixtures, pinned)
    }
  end

  @doc "The revision as the tasks print it: the first eight hex digits."
  @spec short(String.t() | nil) :: String.t()
  def short(nil), do: "none"
  def short(revision), do: String.slice(revision, 0, 8)

  defp fixtures(root) do
    Path.join([root, @fixture_dir, "monty_*"])
    |> Path.wildcard()
    |> Enum.filter(&(Path.extname(&1) in [".json", ".jsonl"]))
    |> Enum.reject(&(Path.basename(&1) == @manifest_name))
    |> Enum.map(&Path.join(@fixture_dir, Path.basename(&1)))
    |> Enum.sort()
  end

  defp recorded?(manifest, fixture) do
    case Map.get(manifest, fixture) do
      %{"monty_revision" => revision} -> revision?(revision)
      _no_entry -> false
    end
  end

  defp revision?(value), do: is_binary(value) and String.match?(value, ~r/\A[0-9a-f]{7,40}\z/)

  defp missing_recorders(manifest, root) do
    manifest
    |> Enum.map(fn {_fixture, entry} -> Map.get(entry, "recorder", "(none)") end)
    |> Enum.uniq()
    |> Enum.reject(&File.exists?(Path.join(root, &1)))
    |> Enum.sort()
  end

  defp stale(_manifest, _fixtures, nil), do: []

  defp stale(manifest, fixtures, pinned) do
    for fixture <- fixtures,
        %{"monty_revision" => recorded, "recorder" => recorder} <- [Map.get(manifest, fixture)],
        revision?(recorded),
        not same_revision?(recorded, pinned) do
      %{fixture: fixture, recorded: recorded, current: pinned, recorder: recorder}
    end
  end

  # `path` is the tree's own `priv/monty/inputs.json`, or a test's record: the
  # caller names a file this repository holds.
  # sobelow_skip ["Traversal.FileModule"]
  defp inputs_revision(path) do
    with {:ok, text} <- File.read(path),
         {:ok, %{"monty" => monty}} <- Jason.decode(text),
         true <- revision?(monty) do
      monty
    else
      _not_a_revision -> nil
    end
  end

  defp map_revision do
    case Map.get(Monty.ModuleMap.Data.sources(), "monty", %{}) do
      %{"commit" => commit} when is_binary(commit) -> if revision?(commit), do: commit
      _no_revision -> nil
    end
  end

  defp pin_disagreements(nil, _map),
    do: ["priv/monty/inputs.json does not name a Monty revision"]

  defp pin_disagreements(_inputs, nil),
    do: ["the module map does not name a Monty revision"]

  defp pin_disagreements(inputs, map) do
    if same_revision?(inputs, map) do
      []
    else
      [
        "priv/monty/inputs.json names monty@#{short(inputs)}, " <>
          "the module map names monty@#{short(map)}"
      ]
    end
  end

  # `path` is the tree's own `docs/validation.md`, or a test's page.
  # sobelow_skip ["Traversal.FileModule"]
  defp doc_disagreements(path, pinned) do
    case File.read(path) do
      {:ok, text} ->
        text
        |> String.split("\n")
        |> Enum.with_index(1)
        |> Enum.flat_map(&claim_disagreements(&1, pinned))

      {:error, _unreadable} ->
        ["docs/validation.md cannot be read"]
    end
  end

  defp claim_disagreements({line, number}, pinned) do
    expected =
      if pinned,
        do: "the module map names monty@#{short(pinned)}",
        else: "the module map names no revision"

    @revision_claim
    |> Regex.scan(line)
    |> Enum.map(fn [_, claimed] -> claimed end)
    |> Enum.reject(&(pinned != nil and same_revision?(&1, pinned)))
    |> Enum.map(fn claimed ->
      "docs/validation.md line #{number} names monty@#{short(claimed)}, #{expected}"
    end)
  end

  # One revision may be written short and the other full.
  defp same_revision?(a, b), do: String.starts_with?(a, b) or String.starts_with?(b, a)

  defp manifest_path, do: Path.join(File.cwd!(), @manifest)
end
