# The first step and field where the port leaves Monty's recorded state.
#
#   MIX_ENV=test mix run scripts/probe_step_diff.exs [episode] [options]
#
# `test/fixtures/monty_dist_agent_10episodes.jsonl` records what Monty's
# learning module concluded after every step of every episode. This replays one
# episode's percepts through the port and compares the same fields after each
# step: possible matches, the most likely hypothesis, every graph's evidence
# space, the symmetry counter and the pose-uniqueness numbers. The first field
# that differs is printed with both values, and the run stops there.
#
# Options:
#
#   --steps N            compare at most N steps (default: the whole episode)
#   --full               include every hypothesis' evidence, location and pose
#                        (the shape a recording made with MONTY_RECORD_EVIDENCE)
#   --reference          run the reference kernels instead of the native ones
#   --show-graph GRAPH --at STEP
#                        print that graph's two summaries at STEP
#   --save-at K          save the port's learning-module state after step K
#   --save-to PATH       where to save it (default: /tmp/port-step-<episode>-<K>.term)
#   --resume PATH        start from a saved state instead of replaying from step 1
#
# A saved state is the LM process's term (with its derived k-d indexes dropped,
# since they are caches a model rebuilds when queried), so resuming it starts a
# fresh model with the same memory and short-term state and replays only the
# remaining percepts. A divergence at step 20 can then be reproduced without
# replaying steps 1-19 each time.

alias Monty.Runtime.{LearningModuleServer, Model, Registry}
alias Monty.Simulators.Recording
alias Monty.Simulators.Synthetic.Environment
alias Monty.Studio.Setup
alias Monty.Test.MontyRecording
alias Monty.Validation.{StepDiff, StepSnapshot}

fixture = "test/fixtures/monty_dist_agent_10episodes.jsonl"
experiment = "base_config_10distinctobj_dist_agent"
channel = "patch"

Code.require_file("probe_support.exs", __DIR__)

{options, positional, invalid} =
  OptionParser.parse(System.argv(),
    strict: [
      steps: :integer,
      full: :boolean,
      reference: :boolean,
      show_graph: :string,
      at: :integer,
      save_at: :integer,
      save_to: :string,
      resume: :string
    ]
  )

if invalid != [] do
  Mix.raise("unknown options: #{inspect(invalid)} (see the header for usage)")
end

resume =
  case options[:resume] do
    nil -> nil
    path -> path |> File.read!() |> :erlang.binary_to_term()
  end

episode =
  case positional do
    [number | _rest] -> String.to_integer(number)
    [] -> if(resume, do: resume.episode, else: 1)
  end

if options[:reference], do: Application.put_env(:ex_tbp_monty, :native_kernels?, false)

opened = ProbeSupport.setup(experiment)
setup = opened.setup
spec = Setup.model_spec(setup, "step-diff-template")
module_id = hd(spec.learning_modules).id

percepts =
  fixture
  |> MontyRecording.episodes!(learning_module: module_id)
  |> Enum.at(episode - 1)
  |> Enum.map(fn
    [] -> nil
    [percept | _rest] -> percept
  end)

recorded_states =
  fixture
  |> MontyRecording.episode_states!(learning_module: module_id)
  |> Enum.at(episode - 1)

if episode < 1 or episode > length(MontyRecording.episodes!(fixture, learning_module: module_id)) do
  Mix.raise("no episode #{episode} in the recording")
end

full? =
  options[:full] ||
    Enum.any?(recorded_states, fn state ->
      state
      |> Map.get("graphs", %{})
      |> Enum.any?(fn {_graph_id, graph} -> Map.has_key?(graph, "evidence_all") end)
    end)

max_step = min(options[:steps] || length(percepts), length(percepts))

{start_step, lm_state, remaining} =
  case resume do
    nil ->
      {0, nil, percepts}

    %{episode: ^episode, step: step, state: state} ->
      {step, state, Enum.drop(percepts, step)}

    %{episode: other} ->
      Mix.raise("the saved state is from episode #{other}, not episode #{episode}")
  end

id = "step-diff-#{System.unique_integer([:positive])}"

spec =
  spec
  |> Map.put(:model_id, id)
  |> Map.put(:sensor_modules, [
    %{
      id: channel,
      agent_id: Environment.agent_id(),
      module: Recording.SensorModule,
      state: Recording.SensorModule.new(channel, remaining)
    }
  ])
  |> Map.drop([:motor])

spec =
  if lm_state do
    %{
      spec
      | learning_modules:
          Enum.map(spec.learning_modules, fn module ->
            if module.id == module_id,
              do: %{module | state: StepSnapshot.restore(module.state, lm_state)},
              else: module
          end)
    }
  else
    spec
  end

{:ok, _pid} = DynamicSupervisor.start_child(ExTbpMonty.Core.ModelSupervisor, {Model, spec})
:ok = Model.set_experiment_mode(id, :eval)
if is_nil(resume), do: :ok = Model.reset_episode(id)

lm_server = Registry.via({:learning_module, id, module_id})

save_at = options[:save_at]
save_to = options[:save_to] || (save_at && "/tmp/port-step-#{episode}-#{save_at}.term")

compare =
  if max_step > start_step do
    Enum.reduce_while((start_step + 1)..max_step//1, :none, fn step, _acc ->
      {:ok, _actions, _info} =
        Model.step(id, %{Environment.agent_id() => %{}}, %{}, Monty.Context.new(0))

      lm = LearningModuleServer.state(lm_server)

      if step == save_at do
        File.write!(
          save_to,
          :erlang.term_to_binary(%{episode: episode, step: step, state: StepSnapshot.take(lm)})
        )

        IO.puts("saved the port's state after step #{step} to #{save_to}")
      end

      snapshot = StepDiff.snapshot(lm, full: full?)
      monty = Enum.at(recorded_states, step - 1)

      if options[:show_graph] && step == (options[:at] || step) do
        graph = options[:show_graph]
        IO.inspect(snapshot["graphs"][graph], label: "port graphs.#{graph}")
        IO.inspect(get_in(monty, ["graphs", graph]), label: "monty graphs.#{graph}")
      end

      case StepDiff.first_difference(snapshot, monty) do
        nil -> {:cont, :none}
        difference -> {:halt, {:difference, step, difference}}
      end
    end)
  else
    :none
  end

Model.stop(id)

case compare do
  :none ->
    IO.puts("episode #{episode}: no difference in #{max_step - start_step} compared steps")

  {:difference, step, %{field: field, port: port, monty: monty}} ->
    IO.puts("first difference: episode #{episode}, step #{step} · #{field}")
    IO.puts("  port:  #{inspect(port, limit: 20)}")
    IO.puts("  monty: #{inspect(monty, limit: 20)}")
end
