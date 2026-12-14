defmodule Monty.Studio.RunHistorySQLiteTest do
  @moduledoc """
  The desktop build's adapter: a run's transcript is one JSON document in a text
  column, and a boundary appends to it rather than rewriting it (`append_text/5`).

  The suite's own database is Postgres (`config/test.exs` names it), where the
  column is `jsonb` and the append is a `||` the server does. That statement and
  this one are different SQL, so a test of one is not evidence for the other — and
  the text one went in with a missing comma, which no `jsonb` test could catch.

  Not `async: false` because of the database but because of the switch: the module
  that `Monty.Studio.RunHistory` writes through is the application's, so this test
  gives the application a different answer for as long as it runs.
  """

  use ExUnit.Case, async: false

  alias Monty.Studio.RunHistory

  setup do
    directory =
      Path.join(System.tmp_dir!(), "run-history-sqlite-#{System.unique_integer([:positive])}")

    File.mkdir_p!(directory)
    database = Path.join(directory, "runs.db")

    {:ok, _} =
      start_supervised(
        {ExTbpMonty.Repo.SQLite,
         database: database, pool_size: 1, journal_mode: :wal, busy_timeout: 5_000}
      )

    previous = Application.get_env(:ex_tbp_monty, :repo)
    Application.put_env(:ex_tbp_monty, :repo, ExTbpMonty.Repo.SQLite)

    Ecto.Migrator.run(
      ExTbpMonty.Repo.SQLite,
      Application.app_dir(:ex_tbp_monty, "priv/repo/migrations"),
      :up,
      all: true
    )

    on_exit(fn ->
      Application.put_env(:ex_tbp_monty, :repo, previous)
      File.rm_rf(directory)
    end)

    :ok
  end

  test "a boundary appends to the document instead of rewriting it" do
    step = fn n -> %{"step" => n, "episode" => div(n, 2)} end

    {:ok, row} = RunHistory.start(%{experiment: "tutorial/first_experiment", status: "running"})

    # What `mix monty.run` hands over at two boundaries: the record it holds, and
    # the steps the row does not have yet.
    {:ok, first} =
      RunHistory.checkpoint(%{row | log: [step.(0), step.(1)], steps_done: 0}, timeline: :skip)

    {:ok, _} =
      RunHistory.checkpoint(
        %{first | log: [step.(0), step.(1), step.(2)], steps_done: 2},
        timeline: :skip
      )

    written = RunHistory.get(row.id)

    assert Enum.map(written.log, & &1["step"]) == [0, 1, 2]
    assert written.steps_done == 3
    assert written.episodes_done == 2
  end
end
