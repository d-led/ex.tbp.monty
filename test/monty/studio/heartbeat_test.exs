defmodule Monty.Studio.HeartbeatTest do
  @moduledoc """
  A run stepped by `mix monty.run` is not visible to any node's registry, so the
  only evidence it exists is its record. These tests are about the one window the
  record used to be silent in — the work between two episodes — and about the
  process that now says the run is alive through it.
  """

  use ExTbpMontyWeb.ConnCase, async: false

  import Ecto.Query

  alias ExTbpMonty.Repo
  alias Monty.Studio.{Heartbeat, RunHistory}
  alias Monty.Studio.Jobs.Reaper
  alias Monty.Test.Tmp

  setup do
    Tmp.env_dir("studio-heartbeat-runs", :studio_artifacts_dir)
    :ok
  end

  test "a record that has been quiet is spoken for by the heartbeat" do
    record = running_run()
    _quiet = quiet_since(record, 300)

    heartbeat = Heartbeat.start(record, every_ms: 10)
    # A call is answered after every message already in the queue, so this is the
    # barrier: by the time it returns, the tick that follows `init` has written.
    _state = :sys.get_state(heartbeat)

    assert RunHistory.quiet_for(RunHistory.get(record.id)) < 10
    :ok = Heartbeat.stop(heartbeat)
  end

  test "a run between two episodes is not abandoned by a node that booted beside it" do
    record = running_run()
    _quiet = quiet_since(record, 300)

    heartbeat = Heartbeat.start(record, every_ms: 10)
    _state = :sys.get_state(heartbeat)

    assert Reaper.sweep() == 0
    assert RunHistory.get(record.id).status == "running"
    :ok = Heartbeat.stop(heartbeat)
  end

  test "a run with no record has nothing to say" do
    assert Heartbeat.start(nil) == nil
    assert Heartbeat.stop(nil) == :ok
  end

  defp running_run do
    {:ok, queued} =
      RunHistory.start(%{
        experiment: "tutorial/first_experiment",
        source: "monty",
        steps: 2,
        config: %{"experiment" => %{"config" => %{}}},
        inputs: %{}
      })

    {:ok, running} = RunHistory.mark_running(queued)
    running
  end

  # The row of a run whose loop has not written it for a while: the episode
  # boundary that is longer than the grace the reaper allows.
  defp quiet_since(record, seconds) do
    at = DateTime.add(DateTime.utc_now(), -seconds, :second)

    {1, nil} =
      Repo.update_all(from(r in RunHistory.Run, where: r.id == ^record.id),
        set: [updated_at: at]
      )

    record
  end
end
