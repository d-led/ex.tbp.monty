defmodule Monty.Studio.Heartbeat do
  @moduledoc """
  A run says it is alive on a clock of its own, not on its loop's.

  A run steps in a loop, and between two steps it does work that is not a step:
  it writes the episode's statistics, hands the memory on, and closes the
  episode's record. That work is minutes long on a real memory, and a run that is
  quiet for it looks exactly like a run whose process died — which is what
  `Monty.Studio.Jobs.Reaper` decides on, for the one kind of run it cannot see a
  process for. A `mix monty.run` run enqueues no job and lives in its own VM, so
  the record is the only evidence it exists, and an episode boundary longer than
  the grace ended a healthy training run: a second VM booted, its boot sweep read
  the record as dead, marked the run failed, and the run died on its next
  checkpoint.

  So the saying is not the loop's job. This process says it every ten seconds
  (`RunHistory.heartbeat/2`'s own interval) for as long as the loop is anywhere
  at all, and it is linked to whoever started it: a loop that dies takes the
  heartbeat with it, and the record then goes quiet and is reaped, which is the
  answer that was wanted.

  A run with no record has nothing to say, and `nil` is what it gets back.
  """

  use GenServer

  alias Monty.Studio.RunHistory

  # The ten seconds `RunHistory.heartbeat/2` allows between its own writes, and
  # six times inside the minute a run is given before it is called abandoned.
  @every_ms 10_000

  @doc """
  Starts saying that `run` is alive, every `:every_ms` (default ten seconds).
  """
  @spec start(RunHistory.Run.t() | nil, keyword()) :: pid() | nil
  def start(run, opts \\ [])

  def start(nil, _opts), do: nil

  def start(%RunHistory.Run{} = run, opts) do
    {:ok, pid} = GenServer.start_link(__MODULE__, {run, Keyword.get(opts, :every_ms, @every_ms)})
    pid
  end

  @doc "Stops saying it."
  @spec stop(pid() | nil) :: :ok
  def stop(nil), do: :ok
  def stop(pid), do: GenServer.stop(pid)

  @impl true
  def init({run, every}) do
    :ok = RunHistory.alive(run)
    {:ok, %{run: run, every: every}, every}
  end

  @impl true
  def handle_info(:timeout, %{run: run, every: every} = state) do
    :ok = RunHistory.alive(run)
    {:noreply, state, every}
  end
end
