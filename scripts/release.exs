# The version of the published package, bumped in one place and written into
# everything that carries it.
#
#   elixir scripts/release.exs bump patch    # 0.1.0 -> 0.1.1
#   elixir scripts/release.exs bump minor
#   elixir scripts/release.exs bump major
#   elixir scripts/release.exs check         # exit 1 when they disagree
#
# The core is what hex publishes; the application beside it is that package's
# main user and is not published, but its `@version` names the version its own
# build reports, so it moves with the package. The window's bundle config and
# its crate are here because they name the Linux installers: left out, the tag
# shipped `Monty.on.the.BEAM_0.1.0_amd64.AppImage` on 0.1.5. `VERSION` is the
# source: the other files are read only to check that nothing drifted.
#
# `check` is a gate on every push (`scripts/quality.sh`), not only at tagging
# time: a version edited in one file by hand used to survive until the tag, and
# then the tag was refused — `0.1.2` reached two files by hand and the third sat
# at `0.1.1` until someone noticed.
#
# Tagging is a separate step (`scripts/tag_and_push_version.sh`) and publishes
# nothing by itself: `.github/workflows/publish.yml` releases from the tag, and
# only after the commit's CI is green.
defmodule Release do
  @version_file "VERSION"

  # Every file that states the version, the pattern that carries it, and the shape
  # it is written in. The package first: it is the thing whose number hex will
  # show. The window's bundle config and its crate are the two that name the
  # Linux installers — left out of this list, the `0.1.5` tag shipped
  # `Monty.on.the.BEAM_0.1.0_amd64.AppImage`.
  @versioned [
    {"packages/ex_tbp_monty_core/mix.exs", ~r/@version "([^"]+)"/, :elixir_attribute},
    {"mix.exs", ~r/@version "([^"]+)"/, :elixir_attribute},
    {"src-tauri/tauri.conf.json", ~r/"version": "([^"]+)"/, :json_key},
    # The crate's own number, at the top level: it is what the window's binary
    # reports, and what tauri falls back to when the bundle config omits one.
    {"src-tauri/Cargo.toml", ~r/^version = "([^"]+)"/m, :toml_key}
  ]

  @readme "packages/ex_tbp_monty_core/README.md"

  def main(["bump", kind]) do
    current = current_version()
    next = bump(kind, current)

    File.write!(@version_file, next <> "\n")
    Enum.each(@versioned, &state!(&1, next))
    pinned = pin(@readme, next)

    IO.puts("#{current} -> #{next}")
    IO.puts("Updated #{@version_file}, #{length(@versioned)} versioned file(s)#{pinned}")

    # The bump is only done when the tree agrees with itself: a file that was
    # already at the next number is not a failure (this ran after one `mix.exs`
    # had been edited by hand), but a file the pattern did not reach would leave
    # the same drift the bump exists to prevent.
    main(["check"])

    IO.puts("\nNext: review the diff, commit, push, wait for CI to be green, then")
    IO.puts("./scripts/tag_and_push_version.sh")
  end

  def main(["check"]) do
    versions =
      [{"VERSION", current_version()} |
         Enum.map(@versioned, fn entry -> {elem(entry, 0), stated(entry)} end)]

    case Enum.uniq_by(versions, &elem(&1, 1)) do
      [_one] ->
        IO.puts("Everything is at #{current_version()}")

      _disagreement ->
        Enum.each(versions, fn {name, version} -> IO.puts("  #{name}: #{version}") end)
        Mix.raise("Versions disagree; run `elixir scripts/release.exs bump patch`")
    end
  end

  def main(_) do
    Mix.raise("Usage: elixir scripts/release.exs bump {major|minor|patch} | check")
  end

  defp bump("major", version), do: version |> parts() |> then(fn [m, _, _] -> "#{m + 1}.0.0" end)

  defp bump("minor", version),
    do: version |> parts() |> then(fn [m, n, _] -> "#{m}.#{n + 1}.0" end)

  defp bump("patch", version),
    do: version |> parts() |> then(fn [m, n, p] -> "#{m}.#{n}.#{p + 1}" end)

  defp bump(kind, _version),
    do: Mix.raise("Unknown bump #{inspect(kind)}; use major, minor or patch")

  defp parts(version) do
    case String.split(version, ".") do
      [major, minor, patch] ->
        [String.to_integer(major), String.to_integer(minor), String.to_integer(patch)]

      _not_a_release ->
        Mix.raise("Cannot parse version #{version}")
    end
  end

  defp current_version do
    @version_file |> File.read!() |> String.trim()
  end

  # What a file states, or a raise: a file the pattern does not reach is the one
  # case where "nothing to change" would mean the wrong thing.
  defp stated({path, pattern, _shape}) do
    case Regex.run(pattern, File.read!(path)) do
      [_, version] -> version
      nil -> Mix.raise("No version in #{path}")
    end
  end

  # The file with the version written into it, or the same contents back when it
  # already states it — the bump is safe to run twice.
  defp state!({path, pattern, shape}, version) do
    contents = File.read!(path)
    unless Regex.match?(pattern, contents), do: Mix.raise("No version in #{path}")

    next = Regex.replace(pattern, contents, write(shape, version))
    if next != contents, do: File.write!(path, next)
  end

  defp write(:elixir_attribute, version), do: ~s(@version "#{version}")
  defp write(:json_key, version), do: ~s("version": "#{version}")
  defp write(:toml_key, version), do: ~s(version = "#{version}")

  # The README's dependency line is what a reader copies, so it is pinned to the
  # version being released rather than left at whatever it said.
  defp pin(path, version) do
    pattern = ~r/\{:ex_tbp_monty_core, "~> [^"]+"\}/
    contents = File.read!(path)

    if Regex.match?(pattern, contents) do
      File.write!(path, Regex.replace(pattern, contents, ~s({:ex_tbp_monty_core, "~> #{version}"})))
      " and the README's dependency line"
    else
      ""
    end
  end
end

Release.main(System.argv())
