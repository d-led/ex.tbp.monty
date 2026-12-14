defmodule Monty.Studio.Profile do
  @moduledoc """
  One phase of a run, measured: `profile/profile-<label>.txt` beside the run.

  Monty's `ProfileExperimentMixin` wraps `setup_experiment`, `run_epoch` and every
  `run_episode` in a `cProfile` run and writes what it measured with pandas —
  one CSV per phase, named for the phase (`profile-train_epoch_0_episode_0.csv`).
  The labels here are Monty's for that reason: a reader who knows which file to
  expect in Monty's output folder expects the same names in a run's.

  The measurement is `:eprof`, which counts calls and time per function in a
  process and in the processes it spawns — the question `cProfile` answers. Two
  properties of it decide the shape of this module:

    * `:eprof` writes its report and hands nothing back (`analyze/1` returns
      `:ok`), and its `dest` option is not honoured in this OTP. So the table is
      captured by pointing the profiler's group leader at the file while it
      starts — the standard way to send a process's own output somewhere — and
      the file is `.txt`: it is `:eprof`'s table, not a pandas CSV, and naming it
      `.csv` would say otherwise.
    * It profiles *processes*, so it has to be told which one is doing the work.
      A run's steps happen in the run's own process (`Monty.Studio.Run`), not in
      whoever asked for them, so the caller names it.

  Off unless a run asks for it: `:eprof` is a heavyweight instrument, and an
  episode under it takes many times longer than the episode itself. That is the
  price of a function-level answer, and it is why a run that wants one says so
  instead of every run paying it.

  `--profile` is the door that asks today (`mix monty.run`). A run started from a
  page is stepped by the queue's callbacks rather than by one call, which is what
  `begin/3` and `finish/1` are for, and that door is not wired to them yet.
  `docs/speed.md` says how to read a table.
  """

  # `:eprof` is OTP's `tools` application, which a release does not carry: this
  # module compiles into every build, and only a development one can start it.
  # Named here so the absence is a fact the build knows rather than a warning, and
  # `begin/3` says so in words if it is asked anyway.
  @compile {:no_warn_undefined, :eprof}

  @typedoc """
  A phase that was started and has not been closed: the table it is being written
  into, and where that is.
  """
  @type token :: %{table: pid(), path: Path.t()}

  @doc """
  Starts measuring `pids` for a phase called `label`, into
  `dir/profile/profile-<label>.txt`.

  For an episode whose body is a sequence of calls rather than one function — a
  run started from a page is stepped by the queue's callbacks, one per phase of
  the episode — the two halves are taken apart: this, and `finish/1`. `measure/4`
  is the two around one function.
  """
  # The path is the run's own directory — the one its record and its log are
  # written to — plus a label whose every character a path cannot carry has been
  # replaced (`slug/1`). Nothing here comes from a browser.
  # sobelow_skip ["Traversal.FileModule"]
  @spec begin(Path.t(), String.t(), [pid()]) :: token()
  def begin(dir, label, pids) do
    refuse_without_eprof!()

    path = Path.join([dir, "profile", "profile-" <> slug(label) <> ".txt"])
    File.mkdir_p!(Path.dirname(path))
    {:ok, table} = File.open(path, [:write, :utf8])

    start(table)
    :eprof.start_profiling(pids)
    %{table: table, path: path}
  end

  # A build that has no `tools` has no `:eprof`, and a run asked to profile there
  # is owed the reason rather than an undefined-function crash at its first phase.
  defp refuse_without_eprof! do
    if Code.ensure_loaded?(:eprof) do
      :ok
    else
      raise "profiling needs OTP's `tools` application, which this build does not " <>
              "carry: `--profile` is for a development build, where `tools` ships " <>
              "with Erlang."
    end
  end

  @doc """
  Ends the measurement `begin/3` started, writes its table, and answers where that
  is.
  """
  @spec finish(token()) :: Path.t()
  def finish(%{table: table, path: path}) do
    :eprof.stop_profiling()
    :eprof.analyze(:total)
    :eprof.stop()
    File.close(table)
    path
  end

  @doc """
  Runs `work` with `pids` and everything they spawn profiled, and writes the
  table to `dir/profile/profile-<label>.txt`.

  Answers what `work` answered — a caller wraps a phase, it does not have to
  thread a result out — and the table is written whether `work` returned or
  raised, because a phase that died is the one worth looking at.
  """
  @spec measure(Path.t(), String.t(), [pid()], (-> result)) :: result when result: term()
  def measure(dir, label, pids, work) do
    token = begin(dir, label, pids)

    try do
      work.()
    after
      finish(token)
    end
  end

  # `:eprof` is a server whose report goes to the group leader it inherited when
  # it started, so the file has to be in place before it starts and the caller's
  # own output back afterwards. A second phase finds it already started, which is
  # this function's other answer.
  defp start(table) do
    previous = Process.group_leader()
    Process.group_leader(self(), table)

    started =
      case :eprof.start() do
        {:ok, _pid} -> :ok
        {:error, {:already_started, _pid}} -> :ok
      end

    Process.group_leader(self(), previous)
    started
  end

  # A label names a file, so it carries nothing a path cannot: Monty's epoch and
  # episode numbers stay, and the separators a shell or a spreadsheet would read
  # differently do not.
  defp slug(label), do: String.replace(label, ~r/[^A-Za-z0-9_.\-]/, "_")
end
