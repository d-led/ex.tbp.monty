# Roadmap

Where this port stands, and the order the rest arrives in. The ordering is not
preference: each phase removes the reason the next one cannot be checked.

Three rules hold across every phase, and a change that breaks one is a bug, not
a trade-off:

1. **Module for module.** Python `a/b.py::C` is `Monty.A.B.C`. Never rename a
   mapped module to a prettier one; `mix monty.module_map.verify` enforces it.
2. **Monty's vocabulary.** Metres, degrees in actions, `wxyz` quaternions,
   semantic id `0` for background, `pose_vectors`, `sm_to_lm_matrix`, epochs.
   A Monty developer should recognise the experiment before noticing the Elixir.
3. **Functional core, actor shell.** Ported algorithms are pure modules that
   read like their Python; `Monty.Runtime.*` only routes, holds state and
   measures. Determinism is a feature: one RNG stream per episode.
4. **A module arrives with Monty's own test for it, translated.** One case in
   `tests/unit/**` becomes one ExUnit test that names the case it translates;
   where Monty drove a private method, ours drives the nearest public entry point
   and says so. A hand-written behaviour test states intent, never parity, and is
   not counted as such. Monty names its modules `<thing>_test.py` (older releases
   used `test_<thing>.py`), and the count is `scripts/test_map.py`'s to print —
   `--missing` names every case that has no translator yet. The file does not
   quote the number: a count in prose is stale the week after it is written.

## Where the port stands

The v0.1 studio is built: the app and its gates, config composition, the module
map, the runtime, the studio pages, prerequisites, run history, and the headless
`mix monty.run` / `mix monty.bench`.

For any experiment the studio can show its wiring, its checks, how much of it is
ported, and — where ported — a real run.

The phases below are what remains. `mix monty.readiness` and
`mix monty.module_map.verify` print the live counts. Do not quote counts from
prose.

The classes a step runs through are also checked **function for function**:
`MIX_ENV=test mix run --no-start scripts/loop_map.exs` prints, per loop class,
which of Monty's methods have a counterpart here and which do not, with the
nearest name on the other side. A rename is a defect; a port-only helper is a
sub-step of a Monty method, or a deviation that has to be written down. The
script draws the same line on this side: a `defp` is a step inside a method and
is counted, a public function has to have a reason in the script's own table.

One pair of Monty's methods is absent rather than renamed, and it is a behaviour
question, not a name: Monty brackets every epoch with `pre_epoch` and
`post_epoch` — choose the interface for the mode, tell the interface and the
loggers, then save `model.pt`, `exp_state_dict.pt` and `config.pt` into a
directory named after the epoch, and count it. This port chooses the mode and the
objects once per phase, keeps the memory once per run, and counts epochs in the
run's record. Whether a run should write a memory release per epoch is a decision
about what a run leaves behind, so it is written down in
[`monty-differences.md`](monty-differences.md#225-two-epoch-brackets-have-no-counterpart-here)
rather than settled in passing.

## Phase 1 — the numeric core, done

Every class the loop of this experiment runs through is implemented — the maths,
the buffers, the hypotheses and their updater, the graph memory, the learning
module, the sensors, the goal generator and motor system, the model and the
experiment loop — and `Mix.Tasks.Monty.Readiness` and `Setup.ported/1` print
which as they are asked rather than this file remembering it. The earlier
divergence on `test/evidence_lm/evidence_mujoco` was not in the burst sampler:
a fresh training replay showed the step report named the step type after a
concluding step switched the model to exploring, and newly built hypotheses
started `possible` where Monty starts them unset, advancing the symmetry count
a step early. Both are fixed, and the replay now follows Monty's episode
lengths, step types and symmetry evidence. Re-measured on this Mac against a
fresh Monty recording of `test/evidence_lm/evidence` (MuJoCo 4.0.1, one
training epoch then one evaluation epoch): the evaluation follows Monty's
hypothesis counts and evidence step for step, including the last step where
the best hypothesis leaves the graph and the evidence drops, so the earlier
monotonic-evidence observation no longer reproduces. The recording is
`test/fixtures/monty_evidence_train_eval.jsonl` and
`test/monty/training_replay_test.exs` is the referee. The cases of
`evidence_lm_test.py` are cited in the port's test file.

## Phase 2 — the environment bridge, done

Accuracy cannot be compared before the world is real, so this comes before
benchmarks rather than after. What is built: MuJoCo is what a run steps, either
through the compiled binding (`:ex_mujoco`) or Monty's own simulator in the
interpreter this release carries (`:mujoco`), and it is Monty's own
`MuJoCoSimulator`, agents, cameras and actuations in both cases, with no
checkout and nothing from PyPI. The observation transforms are Elixir
(`DepthTo3DLocations`, `AddNoiseToRawDepthImage` and the rest of
[`environment_utils/transforms/`](../lib/monty/frameworks/environment_utils/transforms)),
a recorded episode replays through the real runtime
([`recording_episode_test.exs`](../test/monty/recording_episode_test.exs)), and a
sensor answers base64 PNGs so the page that draws a run's frames holds a
camera's.

The MuJoCo classes stay `:planned` in the map on purpose: their code is copied
rather than ported, so there is no Elixir module per class to point at, and
"ported" keeps meaning "there is an Elixir module to read"
([`from-monty.md`](from-monty.md) records the copy).

`Monty.Simulators.Port` is the boundary a world outside this release would come
through, tested in both directions: [`monty_simulator_peer.py`](../scripts/monty_simulator_peer.py)
is Monty's own `HabitatEnvironment` and eval interface in Monty's pinned conda
environment, and `Monty.Simulators.Habitat.Environment.HabitatEnvironment` is the
handle that would own it. Habitat-Sim is not carried — a conda package for
another Python, and on its way out of Monty — so a Habitat config is refused as a
world this build does not have rather than silently given MuJoCo's scene.

**The bridge is done.** The random stream is Monty's (`Monty.Random.Numpy` is
NumPy's generator, `Monty.Random.Stream` the one stream an episode draws from),
and a fresh recording of `base_10simobj_surf_agent` replayed through
[`probe_action_stream.exs`](../scripts/probe_action_stream.exs) agrees action for
action on every step before the experiment moves the agent. With the `rgb2hsv`
value scale fixed, the percepts and evidence agree, and on
`base_config_10distinctobj_dist_agent` Monty's own `run.py` and the studio's
runner conclude on the same object in every episode, with total steps 0.25 %
apart. An episode's own length is not expected to be identical: a policy's
random walk over evidence can reach the same conclusion by a different path.
[`validation.md`](validation.md) records the checks, the tolerance and the one
Habitat smoke through `probe_world_studio_run.exs`.

The remaining measurement is Phase 3's accuracy harness, which compares whole
benchmark runs rather than single episodes.

**Done when** (met): the same config's episodes conclude on the same object as
Monty's own world, with the run total within the recorded tolerance.

## Phase 3 — benchmarks and profiles

- `mix monty.bench` (exists) times the timestep loop per experiment shape.
- Accuracy harness against Monty's own benchmarks (`benchmarks/*.csv`,
  `benchmarks/results/`): the same episodes, the same seeds, one table.
- **The 77-object experiment runs — since 2026-11-19.** It was killed while its
  model was being built, before step 0, when a process passed the 4 GB ceiling; at
  a 3 GB ceiling of its own it died at `Total Heap Size: 459 908 514` words. The
  library is 213 MB of heap and the module holds it rather than copying it, so what
  died was the library **copied between processes** — the readings and the
  correction of a first, wrong one are in
  [`validation.md`](validation.md#where-the-77-object-benchmark-stops-2026-11-16).
  Two changes closed it: a module's state is built in the module's own process from
  the library's identity, never from the library (`Setup.model_spec/3` with
  `lazy_state: true` — a ten-object spec is 241.3 MB eager and 8.9 KB lazy, and the
  acceptance ladder through it is digit for digit); and the command line stopped
  loading the library itself (`mix monty.run` passed all 213 MB as `memory:` on
  every episode, which put it back in every copy the spec became). Measured on this
  Mac: `base_77obj_dist_agent --episodes 1 --steps 40 --no-record` steps and
  concludes — 26 steps, evidence 21.22 with one object possible, 43 181 goals, exit
  0, 8.1 s of model time and 0.2 s of world.

  What is left here is the phase's own work, not a blocker: the accuracy harness
  against Monty's benchmarks, and the cost of a step on a library this size —
  310 ms of model time a step is where the remaining time goes.

- Profiling before optimisation: `:tprof` for where the time goes, `:eprof` for
  call counts, `:fprof` when order matters. Optimise the loop the profile names,
  with a bench before and after in the same commit.
- Parallelism is already legal where it is safe: vote rounds have deadlines, and
  a deadline hit is reported rather than hidden.

- **Where a step's time stands now** (2026-11-22, this Mac, `ex_mujoco`, 24 steps
  of `base_config_10distinctobj_dist_agent`). A plain — location only — step is
  about 17 ms of world and model together and 0.78 M reductions, and **the view
  finder is 428 k of that**, its salience step 1.95 ms in isolation: a score over
  every pixel of the view, with a goal and a normal draw per on-object pixel. What
  a salience step still pays, in the order the measurement puts it: a goal per
  on-object pixel (~0.7 ms), the dither's draw (~0.5 ms, most of it NumPy's own
  generator), the view's walk (~0.5 ms) and the return inhibitor (~0.33 ms). The
  patch sensor is 158 k, the render is Rust and about 7 % of the step, and the
  picture pipeline (decode, the two transforms, the copies into each sensor
  process) is under 10 %. The instruments are `scripts/probe_step_phases.exs`,
  `probe_sensor_cost.exs` (per sensor), `probe_patch_cost.exs` (function by
  function, either world) and `probe_world_crossing.exs` (the world's own
  crossing, and one sensor's step, in place).

- **Settled by measurement, with the numbers in [`speed.md`](speed.md)**: the
  sensors step in Monty's order, because a round of them costs more; a module's
  vote is a loop, because a vote is half a millisecond of work; a graph's top
  nodes are partitioned rather than sorted; the episodes of a run divide across
  parts (1.7× and 2.07× on two measurements); a shared hypothesis space, a crate
  behind it, an ETS table and the pictures as binaries were each priced and
  rejected. The objects of a step are taken in a round, which is Monty's own
  answer: three episodes of `base_config_10distinctobj_dist_agent` are identical
  step for step in both shapes and the model takes 1.77 s in the round against
  3.60 s in the loop; a config asks for the loop with `round_objects: false`. In
  reductions the round is still 4 % more work, and on the clock it is **3.4×
  less** on the seventy-seven-object library once a task is handed one object
  rather than the library (this Mac, eight steps, the stand-in scene,
  337–345 ms a step against 95–103, now the default).

- **The three speed items are done** — the salience pass, the single crossing
  and the 77-object step; the measurements and what was rejected are in
  [speed.md](speed.md). What remains in this phase is its own **done when**: the
  accuracy harness against Monty's benchmarks, the bench table as a CI trend, and
  the multi-view comparison below.

- **Several viewpoints at once, and whether it is worth it.** A run can already
  put a ring of patch cameras on one agent and give each its own learning module
  with a vote between them: a shipped config does exactly that, and it steps here
  today —
  `mix monty.run randrot_noise_10distinctobj_5lms_dist_agent --steps 6 --episodes 1 --world ex_mujoco`
  prints a step whose percepts are every patch, and a vote round that answered
  for every module. So nothing in the architecture has to change to start from
  several sides of the object at once.

  What is not known is whether it is better. A step costs what its slowest module
  costs — the modules are separate processes and run concurrently — so the trade
  is one step of work multiplied by the number of viewpoints against fewer steps
  to a conclusion. Reading it means the multi-view config beside its one-sensor
  config on one machine: the conclusion, the step count, and the wall clock, as
  the same table Phase 3 wants for the benchmark. The memory is the same problem
  the 77-object bullet above describes, once per module.

  Four side views and one from above is a layout no shipped config has. An
  agent's `sensor_configs` is where it would be written, and it would be this
  port's own experiment rather than Monty's — so it belongs in
  [`monty-differences.md`](monty-differences.md) as a deviation with its numbers,
  not quietly in `conf/`.

**Done when**: a run of `base_77obj_dist_agent` produces a recognition rate
within the tolerance Monty's own noisy runs show, with its step count, and the
bench table is a CI trend.

## Phase 4 — episodes, training, artifacts

Epochs and training episodes run over the ported pipeline, and a run that
trains keeps what it learned: `Monty.Studio.Learned` writes each module's
memory into the run directory and the `trained` library, from both the queue
worker and `mix monty.run`, so a later config finds it through
`Setup.memory_for/2`. The referee for one config this build steps is
`test/monty/training_replay_test.exs`, described in [training.md](training.md).
CSV, detailed JSON, graph-matching and experiment loggers are ported;
`Monty.Prerequisites` refuses a missing model before a run starts and offers its
download.

What remains is the five WandB table, chart and marked-observation handler
classes. `WandbWrapper` and `WandbHandler` are already ported and tested offline.

**Done when** (met): a training experiment trains, saves, and a later run loads
it — from the page and from `mix monty.run`.

## Phase 5 — the studio, finished

- **Live, and honest** — done: `/runs/:id` draws evidence per object against the
  step, hypothesis counts and the frames each sensor received, and
  `/experiments/*name` streams a run as it steps. A chart that cannot be
  explained from the module's state is not shown.
- Config editor: edit a group, see the composed diff and the snapshot check
  before saving; a config Monty would reject cannot be saved.
- Step inspector: the CMP payload a sensor sent and what a learning module did
  with it — the view a Monty developer will actually debug with.
- Run comparison — done: `/compare` puts two runs of one experiment beside each
  other and refuses two different experiments.
- The teleop mirror (7 modules, `Teleop.*`) gets the same treatment.

## Phase 6 — upstream, written

- [`contributing-a-module.md`](contributing-a-module.md) is the afternoon loop
  for porting one Python file: the naming rule, the test and fixture recipe, and
  the gates it must pass.
- [`rfc-actor-split.md`](rfc-actor-split.md) is a draft TBP RFC describing the
  actor split, the vote-deadline experiment and what the studio is for — written
  for Monty's maintainers, in Monty's terms.

## Not in scope

No pretrained `.pt`/torch checkpoint import (graphs only; rebuild by running a training
experiment); no GPU or EXLA requirement — Nx is a lever, not a demand. **Clustering is no
longer out of scope**: a node can be named and joined to a cluster ([cluster.md](cluster.md),
[container.md](container.md)), additively — with `MONTY_CLUSTER` unset nothing starts and
nothing changes. Habitat-Sim is not carried: a Habitat config is refused as a world this
build does not have, rather than silently given MuJoCo's scene. wandb is where it was —
`WandbWrapper` and the Python client exist and are tested offline; what a deployment adds is
credentials, not code.

Two things that are not scope decisions but _later milestones_ — Monty's parallel episodes
(built: `Partition` + `Jobs.Run.run_wave`) and an episode against a live world — are worked
out in [parallel-and-live.md](parallel-and-live.md). The third axis, the one the thousand
brains is actually about — independent processes each holding a theory, instead of a loop
asking every module in turn — is worked out in [theories.md](theories.md).

## Decision: the pretrained library lives as long as the experiment

Monty loads pretrained models per learning module and per episode; the same
megabytes are read and parsed again for every episode of every epoch. We will not.

- **Constructed once, at experiment start**, by the run worker, from the
  experiment's configured model directory. One parse, one place that reports
  "these models, from this path, loaded in this long".
- **Handed to each episode as data.** A memory is an immutable value here, so a
  thousand episodes referencing the same library cost a reference each, not a
  copy. Nothing needs a process to guard it, which means nothing can be mutated
  behind an experiment's back.
- **Read-only for recognition.** Eval episodes match against the library and
  never extend it, so there is nothing to leak into the next experiment.
- **Training episodes write to their own memory**, seeded from the library, and
  are persisted explicitly at the end of an epoch. A training run that crashes
  half-way therefore cannot corrupt the library a later experiment starts from.
- **A process only if loading becomes lazy**: a library too large to parse up
  front becomes a reader with a read-only contract, not a mutable cache.

"Constructed at experiment start" is therefore not a cache with a lifetime
problem — it is the experiment's input, with the experiment's lifetime.
