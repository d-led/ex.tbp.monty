defmodule Monty.Studio.ProfileTest do
  @moduledoc """
  A measured phase leaves `:eprof`'s table in the run's directory, under the name
  Monty's profiling gives that phase.

  Not `async: true`: `:eprof` is one server for the whole node, and a second
  module starting it would be measuring the first one's phases.
  """

  use ExUnit.Case, async: false

  alias Monty.Studio.Profile
  alias Monty.Test.Tmp

  test "the table names the functions the phase ran" do
    dir = Tmp.dir("profile")

    Profile.measure(dir, "train_epoch_0_episode_0", [self()], &only_the_phase_calls_this/0)

    table = File.read!(Path.join(dir, "profile/profile-train_epoch_0_episode_0.txt"))
    assert table =~ "only_the_phase_calls_this"
  end

  test "the answer is what the phase answered" do
    dir = Tmp.dir("profile")

    assert Profile.measure(dir, "train_epoch_0_episode_0", [self()], fn -> :the_answer end) ==
             :the_answer
  end

  test "a phase that died still leaves its table" do
    dir = Tmp.dir("profile")

    assert_raise RuntimeError, "the world was not there", fn ->
      Profile.measure(dir, "train_epoch_0_episode_0", [self()], fn ->
        only_the_phase_calls_this()
        raise "the world was not there"
      end)
    end

    table = File.read!(Path.join(dir, "profile/profile-train_epoch_0_episode_0.txt"))
    assert table =~ "only_the_phase_calls_this"
  end

  test "a phase bracketed by hand leaves the table a wrapped one does" do
    dir = Tmp.dir("profile")

    %{path: path} =
      token = Profile.begin(dir, "train_epoch_0_episode_0", [self()])

    only_the_phase_calls_this()
    Profile.finish(token)

    assert path == Path.join(dir, "profile/profile-train_epoch_0_episode_0.txt")
    assert File.read!(path) =~ "only_the_phase_calls_this"
  end

  test "a label keeps Monty's numbers and loses what a path cannot carry" do
    dir = Tmp.dir("profile")

    Profile.measure(dir, "eval_epoch_0 episode 1", [self()], fn -> :done end)

    assert File.exists?(Path.join(dir, "profile/profile-eval_epoch_0_episode_1.txt"))
  end

  def only_the_phase_calls_this, do: :ran
end
