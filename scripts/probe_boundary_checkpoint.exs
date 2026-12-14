# What a boundary's record write costs, at the size a real run reaches.
#
#   MIX_ENV=test mix run scripts/probe_boundary_checkpoint.exs 64000
#
# The argument is how many steps the row already holds; the probe then writes one
# episode (eight thousand steps, the size `dogs/surf_unsupervised` writes at each
# boundary) onto it and prints what that cost, and checks that the record it
# leaves is the run — the steps in order, and the counters the row keeps.
#
# It starts the desktop build's adapter itself, on a file in the temp directory,
# whatever `config/test.exs` names: the append this measures is `append_text/5`,
# the one that has to concatenate a JSON document in a text column, and Postgres
# does that with a `||` instead. `docs/speed.md` has the readings it prints.
alias Monty.Studio.RunHistory
alias Monty.Studio.RunHistory.Run

already =
  System.argv()
  |> List.first()
  |> then(&if(&1, do: String.to_integer(&1), else: 64_000))

episode = 8_000

database = Path.join(System.tmp_dir!(), "probe-boundary-#{System.unique_integer([:positive])}.db")

{:ok, _} =
  ExTbpMonty.Repo.SQLite.start_link(
    database: database,
    pool_size: 1,
    journal_mode: :wal,
    busy_timeout: 5_000
  )

previous = Application.get_env(:ex_tbp_monty, :repo)
Application.put_env(:ex_tbp_monty, :repo, ExTbpMonty.Repo.SQLite)

Ecto.Migrator.run(
  ExTbpMonty.Repo.SQLite,
  Application.app_dir(:ex_tbp_monty, "priv/repo/migrations"),
  :up,
  all: true
)

# The step entries are the shape a real transcript has (`RunLog.entry/3`'s), with
# the numbers copied from a row of that run: the cost is JSON, and a smaller
# entry would measure a smaller JSON.
entry = fn i ->
  %{
    "actions" => 1,
    "at" => "2026-12-14T01:00:15.590581Z",
    "await_us" => 14,
    "beliefs" => %{
      "learning_module_0" => %{
        "detected_object" => nil,
        "graphs" => %{},
        "mlh" => nil,
        "possible_matches" => [],
        "terminal_state" => nil,
        "x_percent_threshold" => 50
      }
    },
    "duration_us" => 14_546,
    "episode" => div(i, episode),
    "goals" => 0,
    "inputs" => %{"learning_module_0" => 0},
    "modules_us" => 24,
    "motor_us" => 3_944,
    "percepts" => ["patch"],
    "round_parts" => %{"attention" => 1_152, "goals" => 10, "regions" => 1_309},
    "round_us" => 2_474,
    "sensors_us" => 8_073,
    "step" => rem(i, episode),
    "votes" => %{"sent" => 0, "used" => 0},
    "world_us" => 11_606
  }
end

steps = fn from, count -> for i <- from..(from + count - 1), do: entry.(i) end

{:ok, row} = ExTbpMonty.Repo.insert(%Run{experiment: "probe", status: "running"})

{fill_us, _} =
  :timer.tc(fn ->
    RunHistory.checkpoint_steps(%{row | log: []}, steps.(0, already), [], timeline: :skip)
  end)

IO.puts("filling the row with #{already} steps: #{div(fill_us, 1000)} ms")

# The record a boundary starts from: the row's counters, and the steps it has not
# written yet. `mix monty.run` hands over exactly this pair.
{boundary_us, _} =
  :timer.tc(fn ->
    RunHistory.checkpoint_steps(
      %{row | log: [], steps_done: already},
      steps.(already, episode),
      [], timeline: :skip)
  end)

held = RunHistory.get(row.id)

IO.puts("one boundary onto #{already}: #{div(boundary_us, 1000)} ms")
IO.puts("the row holds #{length(held.log)} steps, counter #{held.steps_done}")

if length(held.log) != already + episode or held.steps_done != already + episode do
  raise "the append lost steps: #{length(held.log)} in the document, #{held.steps_done} counted"
end

Application.put_env(:ex_tbp_monty, :repo, previous)
File.rm_rf(database)
