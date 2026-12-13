# The per-graph round against Monty's loop, on a real config.
#
#   MIX_ENV=test mix run scripts/probe_round_or_loop.exs [experiment] [steps] [world]
#
# `EvidenceGraphLM` updates every object's hypothesis space either in a round —
# one process an object, `Task.async_stream/3`, merged afterwards — or in
# Monty's loop, one update after another on the caller. The round exists because
# the objects share nothing; what it costs is the copy: a task is handed a copy
# of what its closure holds, and a step's features travel with it.
#
# This runs the same config twice, once with `round_objects?: false` on every
# learning module (Monty's loop) and once as the config has it, and reports what
# a step costs each way: model time, the reductions the VM scheduled, and the
# garbage made. The order is alternated by `--swap` so a machine that drifts
# between the two arms is visible rather than assumed.
#
# Both arms load the same memory and step the same world, so the numbers are
# comparable; the answers are not compared here — `evidence_graph_lm_parallel_test.exs`
# is what holds the two paths equal, field by field.

alias Monty.Context
alias Monty.Experiment.Environment.Interface
alias Monty.Runtime.Model
alias Monty.Studio

Code.require_file("probe_support.exs", __DIR__)

experiment = List.first(System.argv()) || "base_config_10distinctobj_dist_agent"
steps = System.argv() |> Enum.at(1) |> then(&(&1 && String.to_integer(&1))) || 40
world = System.argv() |> Enum.at(2) |> then(&(&1 && String.to_existing_atom(&1)))
swap? = "--swap" in System.argv()

opened =
  ProbeSupport.setup(experiment, if(world, do: [world_simulator: world], else: []))

# The switch is the port's own config key on each learning module, the one a
# YAML writes beside `use_multithreading` (`graph_round?/1` reads the field it
# becomes).
round_off = fn setup ->
  put_in(
    setup.learning_modules,
    Enum.map(setup.learning_modules, fn lm ->
      %{lm | config: Map.put(lm.config, "round_objects", false)}
    end)
  )
end

run = fn label, setup ->
  {:ok, run} = Studio.Run.start(setup, steps: steps * 10)
  :ok = Studio.Run.set_ground_truth(run)

  {collections, words, _} = :erlang.statistics(:garbage_collection)
  reductions_before = :erlang.statistics(:reductions) |> elem(0)
  started = System.monotonic_time()

  run =
    Enum.reduce(1..steps, run, fn _step, run ->
      {_world_us, {observations, proprio, interface}} =
        :timer.tc(fn -> Interface.step(run.interface, run.pending_actions) end)

      {:ok, actions, _info} =
        Model.step(
          run.model_id,
          observations,
          proprio,
          %{Context.new(run.episode_seed) | step: run.step}
        )

      %{run | interface: interface, step: run.step + 1, pending_actions: actions}
    end)

  elapsed = System.monotonic_time() - started
  reductions_after = :erlang.statistics(:reductions) |> elem(0)
  {collections_after, words_after, _} = :erlang.statistics(:garbage_collection)

  IO.puts(
    "  #{String.pad_trailing(label, 10)} " <>
      "#{String.pad_leading("#{div(System.convert_time_unit(elapsed, :native, :microsecond), steps)}", 7)} µs/step, " <>
      "#{String.pad_leading("#{div(reductions_after - reductions_before, steps)}", 9)} reductions/step, " <>
      "#{String.pad_leading("#{div(words_after - words, steps * 125_000)}", 4)} MB/step, " <>
      "#{collections_after - collections} collections"
  )

  # `stop/1` answers `:ok` and is safe to call twice.
  :ok = Studio.Run.stop(run)
end

IO.puts("#{experiment}: #{steps} steps, world #{world || :synthetic}")

arms = [
  {"round", opened.setup},
  {"loop", round_off.(opened.setup)}
]

arms = if swap?, do: Enum.reverse(arms), else: arms

Enum.each(arms, fn {label, setup} -> run.(label, setup) end)
