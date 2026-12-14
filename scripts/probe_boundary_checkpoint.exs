# What a boundary's record write costs, at the size a real run reaches.
#
#   MIX_ENV=test MONTY_DB=sqlite mix run scripts/probe_boundary_checkpoint.exs 64000
#
# The argument is how many steps the row already holds; the probe then writes one
# episode (eight thousand steps, the size `dogs/surf_unsupervised` writes at each
# boundary) onto it and prints what that cost. `docs/speed.md` has the two
# readings this prints — 413 ms onto eight thousand steps, 778 ms onto sixty-four
# thousand — which is the measurement that made the append worth having.
#
# The step entries are the shape a real transcript has (`RunLog.entry/3`'s), with
# the numbers copied from a row of that run: the cost is JSON, and a smaller
# entry would measure a smaller JSON.
alias Monty.Studio.RunHistory
alias Monty.Studio.RunHistory.Run

already =
  System.argv()
  |> List.first()
  |> then(&if(&1, do: String.to_integer(&1), else: 64_000))

episode = 8_000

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

# The record the boundary starts from: the row's counters, and the steps it has
# not written yet. `mix monty.run` hands over exactly this pair.
{boundary_us, _} =
  :timer.tc(fn ->
    RunHistory.checkpoint_steps(
      %{row | log: [], steps_done: already},
      steps.(already, episode),
      [], timeline: :skip)
  end)

held = RunHistory.get(row.id)

IO.puts("one boundary onto #{already}: #{div(boundary_us, 1000)} ms")
IO.puts("the row now holds #{length(held.log)} steps, counter #{held.steps_done}")

ExTbpMonty.Repo.delete_all(Run)
