defmodule Monty.Frameworks.Experiments.SeedMontyTest do
  @moduledoc """
  Episode seeds and object initialisers answer the numbers Monty recorded.

  `scripts/record_monty_seed.py` records `episode_seed/3` over seeds, modes and
  episodes, then `Default`, `RandomRotation` and `Predefined` poses over epochs
  and episodes. The port is fed the same inputs and compared with Monty's
  answers — positions, Euler angles, wxyz quaternions and scales, including the
  default and custom pose lists.

  Numbers are compared to `1.0e-12`; episode seeds are exact. `async: true`: the
  fixture is read-only and no application setting is touched.
  """

  use ExUnit.Case, async: true

  alias Monty.Frameworks.Environments.ObjectInitSamplers.{Default, Predefined, RandomRotation}
  alias Monty.Frameworks.Experiments.Seed

  @fixture Path.expand("../../../fixtures/monty_seed.json", __DIR__)
  @tolerance 1.0e-12

  test "the port answers Monty's episode seeds and object initialisers" do
    %{"cases" => cases} = @fixture |> File.read!() |> Jason.decode!()

    for %{"operation" => operation, "args" => args, "expected" => expected} <- cases do
      actual = call(operation, args)
      assert_close(actual, expected, "#{operation}#{inspect(args)}")
    end
  end

  defp call("episode_seed", [seed, mode, episode]),
    do: Seed.episode_seed(seed, mode(mode), episode)

  defp call("default_sampler", [seed, mode, epoch, episode]),
    do: Default.call(seed, mode(mode), epoch, episode)

  defp call("random_rotation_sampler", [position, scale, seed, mode, epoch, episode]) do
    options =
      []
      |> maybe_put(:position, tuple(position))
      |> maybe_put(:scale, tuple(scale))

    RandomRotation.new(options)
    |> RandomRotation.call(seed, mode(mode), epoch, episode)
  end

  defp call("predefined_sampler", [
         positions,
         rotations,
         scales,
         change_every_episode,
         seed,
         mode,
         epoch,
         episode
       ]) do
    options =
      [change_every_episode: change_every_episode]
      |> maybe_put(:positions, positions)
      |> maybe_put(:rotations, rotations)
      |> maybe_put(:scales, scales)

    Predefined.new(options)
    |> Predefined.call(seed, mode(mode), epoch, episode)
  end

  defp mode("train"), do: :train
  defp mode("eval"), do: :eval

  defp tuple(nil), do: nil
  defp tuple([x, y, z]), do: {x, y, z}

  defp maybe_put(options, _key, nil), do: options
  defp maybe_put(options, key, value), do: Keyword.put(options, key, value)

  defp assert_close(actual, expected, path) when is_map(actual) and is_map(expected) do
    assert Enum.sort(Map.keys(actual)) == Enum.sort(Map.keys(expected)),
           "#{path}: keys #{inspect(Map.keys(actual))} vs #{inspect(Map.keys(expected))}"

    for key <- Map.keys(expected) do
      assert_close(Map.fetch!(actual, key), Map.fetch!(expected, key), "#{path}.#{key}")
    end
  end

  defp assert_close(actual, expected, path) when is_list(actual) and is_list(expected) do
    assert length(actual) == length(expected),
           "#{path}: length #{length(actual)} vs #{length(expected)}"

    Enum.zip_with(actual, expected, fn a, e -> assert_close(a, e, path) end)
  end

  defp assert_close(actual, expected, path)
       when is_integer(actual) and is_integer(expected) do
    assert actual == expected, "#{path}: #{actual} vs #{expected}"
  end

  defp assert_close(actual, expected, path) when is_number(actual) and is_number(expected) do
    assert_in_delta actual, expected, @tolerance, "#{path}: #{actual} vs #{expected}"
  end

  defp assert_close(actual, expected, path) do
    assert actual == expected, "#{path}: #{inspect(actual)} vs #{inspect(expected)}"
  end
end
