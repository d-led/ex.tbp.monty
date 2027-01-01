# Catching up with Monty

Monty moves, and this port has to move with it, module for module. This page
records the moves: from Monty 0.60.0 through 0.65.0 and the commits after
it, what upstream changed, what this tree changed with it, and what is still open here. Read it
when you want to know why a name looks new, or which of Monty's recent decisions
this port has already taken.

The inputs are the check of record. `priv/monty/inputs.json` names the Monty
revision the configs and snapshots were copied from, `mix monty.inputs --check`
says whether the copy is current, and `mix monty.config.snapshots` compares every
copied config against Monty's committed snapshot. This page explains what those
commands see; it does not replace them.

## The change in one paragraph

A goal used to be a place to stand, and the learning module that generated it
worked out where that place was by carrying a `desired_object_distance` of its
own. In 0.62 a goal is a place on the object plus the surface normal there, and
the stand-off belongs to the motor policy that jumps: `JumpToObserveGoal` multiplies its
own `desired_object_distance` by 1.5 and lands behind the normal. The direction a
sensor should look is no longer a matrix of one row and two NaNs (`GazeDirection`)
but a vector (`SurfaceNormal`), and where a surface normal was never a thing that
could be rotated, the type now says so instead of a comment.

## What Monty changed

Grouped as upstream grouped it: 0.61.0 and 0.62.0.

### Goals and pose vectors

- **LM goal specification is on object.** The goal generator returns the surface
  point and the surface normal; `proposed_surface_loc` is gone from the goal's
  info, and so is the generator's `desired_object_distance`.
- **`GazeDirection` is replaced by `SurfaceNormal`.** The CMP accepts
  `SurfacePoseVectors`, `SurfaceNormal` or `OrientationMatrix`; `transform_*` and
  rotation refuse a `SurfaceNormal`, and a buffer refuses to store one.
- **The jump stand-off moved to the policy.** `derive_set_agent_pose_for_jump_from_goal`
  is one function in `motor_policies`, shared by `JumpToObserveGoal` and
  `InformedPolicy`, and its `desired_object_distance` is now required.
- **A grid averages pose vectors by kind.** `GridObjectModel` takes a
  `pose_vector_type`, records it on the graph, and averages either with
  `orientation_matrix_mean` (a rotation mean; no surface-side vote, no
  curvature-direction flip) or with `surface_pose_vector_mean` (the old vote).
- **The buffer records what arrived.** `FeatureAtLocationBuffer.pose_vector_types`
  is threaded into `GraphMemory.update_memory/8` and into every model the graph
  memory builds.
- **`get_num_matching_steps` became `get_num_processed_steps`.** It counted
  exploration steps too, and now says so.
- **`get_infos_for_graph_update` is gone.** `_update_memory` reads the buffer's
  locations, features and stats directly.

### Recognition and episodes

- **`RecognitionStrategy` no longer receives Monty.** It takes the learning
  modules and a `StepType` (`MATCHING` / `EXPLORING`), so the strategies no
  longer reach into the model for `is_exploring` or `learning_modules`.
- **`MatchCriteria` became `MatchCriterion`, and its argument is `criterion`.**
  Configs name the strategy and pass `criterion:`.
- **`pre_episode` returns a `PreEpisodeResult`.** `run_episode` became
  `try_run_episode`, and a pre-episode can say "skip this one" with
  `proceed: False`. The `skip_on_object_not_visible` flag moved off the base
  experiment onto the pretraining experiment, which is the only class that reads
  it.
- **`ObjectNotVisibleError` became `ObjectNotVisible`.**
- **Bug fix: `align_multiple_orthonormal_vectors` receives
  `OrientationMatrix.value`.** The burst sampler was passing the wrapper where the
  matrix was expected.

### Smaller ones

- `Rotation.align_vectors` drops `return_sensitivity`; the geometry module is
  typed with `npt.NDArray[np.float64]`.
- `isinstance` chains become `match` statements in the classes a step runs
  through.
- `MontyBase.is_exploring` is removed (`step_type` is the answer).
- The simulator's `add_object` no longer takes `primary_target_object`; a
  distractor is placed without being told what to keep clear of.
- WandB tags are coerced to strings (a digits-only tag reached W&B as an int),
  and detailed stats are written with `"\n"` rather than `os.linesep`.

## Configs: what left, what arrived, what changed meaning

Copied under `priv/monty/conf/`; the snapshot comparison covers every one.

### Removed

- `monty/learning_module/evidence_1lm_nn10_dod0025.yaml`
- `monty/learning_module/evidence_1lm_nn5_dod003.yaml`
- `monty/learning_module/noresetevidence_1lm_dod0025.yaml`

### Added

- `monty/learning_module/evidence_1lm_nn5_no_bursting.yaml`
- `termination/any4_any_mfgm_t3e3exp1000_t250e500tot500.yaml`

### Renamed, and the names mean what the suffix says

- `evidence_1lm_nn10_dod003` → `evidence_1lm_nn10`
- `evidence_1lm_nn10_dod003_dts02_gsg0` → `evidence_1lm_nn10_dts02_gsg0`
- `evidence_5lm_nn10_dod003` → `evidence_5lm_nn10`
- `noresetevidence_1lm_dod0025` → `noresetevidence_1lm`
- `evidence_1lm_nn5_dod0025` → `evidence_1lm_nn5_no_bursting`

The last one is the interesting one. `evidence_1lm_nn5` used to be the plain
five-neighbour module; it now carries `burst_sampling_5nn` and a goal generator,
and the older, burst-free module lives on under `evidence_1lm_nn5_no_bursting`,
which the unsupervised surface-agent benchmarks use. A config that says `nn5`
today is not the config that said `nn5` in 0.60.

Because `desired_object_distance` no longer lives on the goal generator, it
disappeared from `evidence_1lm_nn10`, `evidence_5lm_nn10`, `evidence_3lm_*`,
`noresetevidence_1lm`, and the compositional modules — and appeared once, on the
policy, in `monty/motor_system_config/distant_5.yaml` as
`desired_object_distance: 0.03`.

The renames reach the port's own experiment set too: `dogs/inference` named
`noresetevidence_1lm_dod0025` and stopped composing when the refresh removed it,
which `mix monty.readiness` reported as `does_not_compose` rather than as a
missing class. It names `noresetevidence_1lm` now, as Monty's
`unsupervised_inference_distinctobj_surf_agent` does.

### The compositional benchmarks changed how they stop

Both `supervised_pre_training_cows_*_compositional` experiments moved from
`termination/any3_any_mfgm_t3e3exp1000_t250e500tot500` to
`...any4...`: four learning modules must match, not three. Together with the
retraining described below, that is the upstream answer to compositional parents
that had been exploring after they already knew.

Every `termination/any1_*` config now names `MatchCriterion` and passes
`criterion:`.

## Pretrained models

`conf/constants/defaults.yaml` names the two directories the configs expect under
`$MONTY_MODELS`:

| Config key                     | Directory                              |
| ------------------------------ | -------------------------------------- |
| `pretrained_dir`               | `pretrained_ycb_v16`                   |
| `compositional_pretrained_dir` | `pretrained_compositional_objects_v17` |

The two releases moved again after 0.62.0 (PR #1353): MuJoCo shadow maps and
MSAA were disabled to match Habitat, and both archives were exported again.
The comments beside each directory say why each retrain happened:

- **ycb v14** — retrained with a rotation mean for `OrientationMatrix` pose vectors.
- **ycb v15** — retrained with burst sampling fixed for `OrientationMatrix` inputs.
- **ycb v16** — exported for the MuJoCo shadow-map/MSAA rendering change.
- **compositional v16** — compositional parents retrained without exploratory steps.
- **compositional v17** — exported for the MuJoCo shadow-map/MSAA rendering change.

The archives are published beside the earlier ones, in the pretrained-models
bucket Monty's docs use, as `pretrained_ycb_v16.tgz` and
`pretrained_compositional_objects_v17.tgz` (and their `.zip` siblings).
`priv/prerequisites.yaml` lists both as downloads; download instructions and the
experiments that need them are in Monty's own `docs/how-to-use-monty/getting-started.md`
and `docs/overview/benchmark-experiments.md`.

## Numbers that moved

Upstream re-ran benchmarks in this window and updated the CSVs it commits. From
`benchmarks/` at 0.62.0:

- `ycb_unsupervised_inference.csv` — `unsupervised_inference_distinctobj_surf_agent`
  from 100% to 99% correct, 99 to 96 match steps, 72 to 34 minutes.
- `cows_small.csv` and `cows_large.csv` — the compositional rows changed with the
  retrain and the four-module termination above.

These are measurements of Monty on Monty's machine, not of this port.

## What this tree did with it

Ported, with Monty's tests translated one case for one:

- `Monty.Geometry.SurfaceNormal`, and `GazeDirection` deleted.
- `Monty.Cmp.Message.surface_normal/1` answering `{:ok, normal}` /
  `{:error, :no_pose_vectors}` / `{:error, {:not_a_surface_normal, module}}`, and
  `rotate/2` refusing what it cannot rotate.
- The wire type `surface_normal` in the CMP encoder.
- `pose_vector_types` on the buffer, on `GraphMemory`, and on
  `GridObjectModel`, with the two means in `ObjectModelUtils`.
- The goal generator returning the surface point and a `SurfaceNormal`, and
  `MotorPolicies.derive_set_agent_pose_for_jump_from_goal/3` doing the 1.5× stand-off
  for `JumpToObserveGoal` and `InformedPolicy`.
- `SurfacePolicy` and `SurfacePolicyCurvatureInformed` requiring
  `desired_object_distance`.
- `get_num_processed_steps`, and the removal of `get_infos_for_graph_update`.
- `MatchCriterion` replacing `MatchCriteria`, with `criterion` as its option.

## After 0.62.0: the policy rename and the rendering change

A later pull brought three changes with it:

- **`JumpToGoal` is `JumpToObserveGoal`**, with `DistantPolicySelector`'s option,
  field and state-dict key renamed with it (`jump_to_observe_goal`). This tree
  renamed the module, file and option in step.
- **`derive_set_agent_pose_for_jump_from_goal` normalizes the goal's surface
  normal** before placing the agent 1.5× the desired distance out along it; a
  scaled normal names the same direction, not a longer stand-off.
- **MuJoCo shadow maps and MSAA are disabled** (`shadowsize` and `offsamples`
  zero), on every compile and recompile, in the Python world and in the MJCF
  scene this tree builds for `ex_mujoco`. With the YCB textures already carrying
  their shadows this is a software-rendering saving; the pretrained directories
  moved to `pretrained_ycb_v16` and `pretrained_compositional_objects_v17` for
  the re-export.

## Experiments after the pull

`mix monty.readiness --all` is the check of record for the experiment set: every
configuration Monty ships that names an experiment class either runs here or is
the test-double fixture (`test/profile/base`). None is refused for a missing
class or a blocked download; the `test/hierarchy/*` files without an
`experiment._target_` are partial configs, not experiments, and are not offered.
No experiment needed deprecating. This tree's own sets (`dogs`, `cad`, `sharing`,
`live`) sit beside Monty's mirror and remain; each opens without a finding.

## After 0.63.0: cortical messaging, attention and `Result`

Monty 0.63.0 reworks how messages travel between sensor modules, learning
modules, attention and the motor system, and introduces a result type for
operations that can refuse.

- **`Result[T, E]` is `Ok[T] | Err[E]`.** `Monty.Result` and its `Ok`/`Err`
  structs are ported. VOCUS2 operating limits answer a `Result`, and the
  affected tests translate the new verdicts.
- **The CMP gained `Location` and `HasOptionalLocation`.** `location_mean/1`
  accepts any collection whose elements have a `location`, including a
  `Location` message. Both are ported.
- **Attention filters percepts and grouped goals.** `AttentionSystem` no longer
  has `step/3`: it has `filter_sm_percepts/3` and `filter_goals/4`, which answer
  a `FilteredGoals` with goals grouped by sender and drop a sender whose goals
  were all filtered out. The default and no-op systems and the attention tests
  are ported, and the runtime step feeds per-sensor and per-module goals and
  regions through the grouped filter.
- **The buffer keeps one input-percept collection per step.**
  `FeatureAtLocationBuffer.append_input_percepts/2` appends the step's
  collection rather than one percept, `get_previous_input_percepts/1` answers
  the previous step's collection, and the goal generator finds its channel in
  it. `get_all_input_percepts/1` is gone. This is ported.
- **The config renames follow upstream.** `motor_system_config` is
  `motor_system`, `missing_depthto3d_*` is `depthto3d_*`, and
  `noise_depthto3d_*` / `gaussianblur_depthto3d_*` follow. The copied configs,
  snapshots, port-owned experiment sets, module map and provenance are refreshed.

**The cortical messaging flow is ported.** Monty's learning modules take part
through `receive`, `send` and `path_integrate`, exchange
`LearningModuleMessages`, and the runtime step runs sensor modules → percept
attention → location path integration → recurrent receive/send/vote rounds →
goal attention → motor. The graph, evidence, feature, displacement and no-reset
evidence modules implement the new methods, and the step hands them sensor
percepts first, learning-module percepts after, and locations separately.

**`StepType` and the recognition policy signature are ported.**
`Monty.Experiment.RecognitionStrategy.StepType` names matching and exploring,
and recognition policies now take the counters, the learning modules' readings
and the step type (`RecognitionStrategy.call/4`) rather than a model view. The
parity fixture and strategy tests use the same shape.

**`PreEpisodeResult` and `try_run_episode` are ported.** `pre_episode` answers
`{PreEpisodeResult.t(), state}` or `{:error, reason}`, and
`MontyExperiment.try_run_episode/4` skips the steps and `post_episode` when
`proceed` is false. The pretraining experiment reads
`skip_on_object_not_visible` from the experiment config, logs and skips a
training pose whose target is not visible, and still treats an evaluation pose
as an error.

## After 0.64.0: a validated frame, and a curvature fit that answers nothing

Monty 0.64.0 rewrites two things this port had carefully reproduced: the
sensor's fit of a surface normal and its principal curvatures, and the shape the
evidence module concludes in. The inputs, configs and snapshots were pulled
first (`mix monty.inputs --check`, `mix monty.config.snapshots`); the code
followed, and this is it.

- **`Goal.location_tolerance` replaces `Goal.goal_tolerances`.** A goal carries
  the one distance within which two places count as the same, and
  `GraphGoalGenerator` answers whether two messages have distinct locations by
  comparing the distance between them with it. A message with no location has no
  location to compare, so it is distinct from nothing and equal to nothing;
  `EvidenceGoalGenerator` passes the config's `location_tolerance` on, and
  a goal always says which distance it means.
- **`RecognitionResult` loses `global_time_out`.** A result is the three
  booleans that remain — `is_done`, `time_out_lms`, `start_exploring` — and the
  strategies that build one say only those. `monty_recognition_strategy.json`
  was re-recorded.
- **`SurfacePoseVectors` is validated.** The constructor refuses a frame that is
  not a proper rotation: wrong shape, rows that are not orthonormal within
  `Monty.Math.default_tolerance/0`, or a left-handed frame. Every construction
  in the port goes through it — a decoded message, a rotated message, a rotated
  pose, the constant 2-D frame of edge detection — because a frame is what a
  hypothesis is turned by, and a left-handed one matches an object to its mirror
  image without any number looking wrong. Monty's `SurfacePoseVectorsTest` is
  translated into `test/monty/geometry/surface_pose_vectors_monty_test.exs`.
- **The surface normal comes from the covariance.** `np.cov(...,
rowvar=False, bias=True)` replaces the scatter matrix that divided the mean by
  the count twice (§1.9 of [`monty-differences.md`](monty-differences.md) is
  closed), and the normal is `nil` — not a placeholder with a flag — when the
  patch does not determine one: the middle pixel is off the object, or the
  least-spread direction is not separated from the middle eigenvalue
  (`_is_degenerate_patch`).
- **The principal curvatures come from a weighted quadratic fit.** The patch is
  fitted in units of its own largest offset, in the tangent frame of the given
  normal, over the six terms `1, u, v, u²/2, uv, v²/2`; the first and second
  fundamental forms of the fitted surface are built from the coefficients and
  the curvatures are the eigenvalues of one against the other
  (`scipy.linalg.eigh(second, first)`). `pc2_direction` is the cross product
  that completes the frame, so the frame is orthonormal by construction — where
  before the two directions were fitted independently and need not have been
  square to each other. `PrincipalCurvatures` is ported as a struct, and the
  function answers it or `nil`. The fit is a native kernel too:
  `MatcherNif.principal_curvatures/5` was rewritten to the 0.64 arithmetic —
  operation for operation, the reference's own order — and
  `test/monty/frameworks/utils/sensor_processing_native_parity_test.exs` holds
  the two to equal floats on a curved patch, one hanging off the object, an
  unweighted fit, an umbilical one, noisy surfaces, and the two patches that
  answer `nil`. The Elixir path is the reference a machine without the kernels
  runs; a 64×64 patch costs it 3 800 µs and 465 000 reductions where the kernel
  answers in 310 µs and 28 000 (`scripts/probe_curvature_cost.exs`, one run,
  both ways).
- **A principal direction carries scipy's sign.** A direction and its negation
  describe the same surface; which one comes out is the eigen-routine's
  arithmetic, and it is not invisible — `pc1_direction` steers a surface
  policy's first curvature-guided step. For the 2×2 pair of fundamental forms
  `scipy.linalg.eigh(second, first)` walks `dsygvd` → `dsteqr`, whose two-by-two
  branch is `dlaev2`; `LinearAlgebra.generalized_symmetric_eigen/2` and the
  kernel now take the same route (`two_by_two/1`), so the sign is scipy's rather
  than the port's own. `scripts/record_monty_sensor_processing.py` records what
  Monty answers for a set of patches — `principal_curvatures` and
  `surface_normal_total_least_squares`, on bowls, a saddle, a flat one, a tilted
  one, a noisy one with holes, random ones and two that have no fit — and
  `test/monty/frameworks/utils/sensor_processing_monty_fixture_test.exs` holds
  both port paths to it: the curvatures, the directions' axes and their sign
  wherever the patch decides it, the normals, and `nil` where Monty has no fit.
  On a quadric aligned with the tangent frame the cross term is rounding noise
  and the two land on either end of the same axis — that is the one place the
  recording cannot ask the question.
- **The sensor's percept follows.** `ObservationProcessor` fits curvatures only
  when it has a normal; without curvatures the percept carries a `SurfaceNormal`
  and `pose_fully_defined: false` rather than a degenerate frame, and with them
  `pose_fully_defined` is `pc1_curvature - pc2_curvature >=
pc1_is_pc2_threshold` — the signed gap, so a patch that bends the same way in
  every direction is not fully posed.
- **The evidence module concludes as its parent does.** `set_detected_object`
  names `new_object{n}` whenever nothing is possible, a match or not, and
  `terminal_state` loses `pose_time_out`; the possible-matches rule answers no
  object at all when the best evidence is negative, before it looks at the
  spread. The evaluation-time naming a timed-out module used to do is gone with
  it.
- **What this tree has not taken.** Monty's two new cases for `use_multithreading`
  — that an error raised inside a per-object update thread reaches the caller —
  are one translated and one excluded. An error in an evidence update reaches the
  caller of `receive` (the round's tasks are linked to the process that asked for
  them, so it dies with the exception, or answers it as a raise when it traps
  exits); the vote round has no threads here — `receive_votes/2` weighs each
  object's hypotheses in the calling process — so there is no thread whose
  failure could be lost. The acceptance ladder
  (`test/fixtures/acceptance_ladder.json`) was re-recorded because the stand-in
  world's percepts go through `ObservationProcessor`, and they are Monty's 0.64
  percepts now.

## After 0.65.0: one filter for percepts and goals, and an MLH with nothing behind it

Four commits past the 0.65.0 tag: one attention system that filters percepts as
well as goals, one fix to what a module answers when it holds no hypotheses, one
maintainer change (this page has nothing to say about it), and one config pull
that stops the unsupervised benchmarks saving raw frames. The inputs were pulled
first; `mix monty.config.snapshots` and `mix monty.inputs --check` say whether
the copy is current.

- **A goal filter is a filter.** `attention/goal_filter.py` is gone;
  `attention/filter.py` holds the protocol and its two implementations —
  `NoopFilter` and `HardFilter`, the same rules the two goal filters had. Both
  kinds of entry travel through one: `DefaultAttentionSystem` now takes
  `goal_filter` **and** `percept_filter`, with `HardFilter` for goals, as before,
  and `NoopFilter` for percepts, so nothing is dropped by default. In this tree
  `Monty.Attention.Filter` is the behaviour, `Filter.NoopFilter` and
  `Filter.HardFilter` the two implementations, and the `GoalFilter` modules are
  deleted. The recorded attention answers (`test/fixtures/monty_attention.json`)
  were re-recorded with Monty's new class names; the numbers did not move.
- **A percept is filtered by its sender, and a sender whose percept is dropped
  leaves the map.** `filter_sm_percepts` now runs the same pipeline the goal
  filter ran: the proposed grid, its telemetry, the merge into the current grid,
  then the filter — per sensor module, with the merged grid. It answered every
  percept before; now it answers what `percept_filter` kept, and a sensor module
  whose percept the filter drops is absent from the result, as a goal sender
  whose goals are all dropped already was.
- **Decay and expiry move into `step()`.** `filter_goals` no longer decays the
  grid or expires its faded voxels: `AttentionSystem.step` does both, and
  `MontyBase.step` calls it once the sensor modules have reported, before
  `attention_filter_sm_percepts`. The grid a step's proposals are weighed against
  is therefore one step older, and asking which goals to pursue no longer ages
  what attention knows. Here `Monty.Attention.AttentionSystem.step/1` is the new
  callback, `Monty.Runtime.Step.State.step_attention/1` calls it, and
  `Runtime.Step.prepare_sensor_messages/2` calls that before filtering.
- **`mlh_for_object` replaces `get_mlh_for_object`, and answers `nil`.** An
  object the module holds no hypotheses about has no most likely hypothesis;
  answering the current MLH named another object's pose. `goal_generation` uses
  the new read, and takes the top object's hypothesis twice when there is no
  second object to compare against.
- **`_calculate_most_likely_hypothesis()` takes no object.** It scans every
  object in memory, and with no evidence anywhere answers a copy of the current
  MLH with `graph_id: "new_object0"` and `mlh_id: None` — the pose the module
  believed survives the release of its memory, the name does not. The port's
  `calculate_most_likely_hypothesis/1` lost its optional object argument with it,
  and the behaviour test for a released memory was restated to the new rule.
- **The two pose-error measurements answer `None`.** In
  `TheoreticalLimitLMLoggingMixin`, `_theoretical_limit_target_object_pose_error`
  and `_mlh_target_object_pose_error` say `None` when the target object has no
  hypotheses — the second one through the new `mlh_for_object` — and the
  step's statistics write Monty's `-1` in place of it.
- **No raw frames by default.** `camera_surf_noise_raw1.yaml` is deleted, and
  the unsupervised benchmarks name the `..._raw0` sensor modules, whose view
  finder carries no `Snapshot` transform and whose camera does not save its raw
  observation. Thirteen experiment configs and their snapshots follow; nothing in
  this tree named the removed module. The studio test that read a transform off
  `surf_agent_unsupervised_10distinctobj`'s view finder now reads it off
  `tutorial/monty_meets_world_2dimage_inference`, which still saves its frames.
  One experiment in this machine's data directory, `cad/my_part_part_eval`, does
  not compose: it names `/monty/motor_system_config`, which Monty renamed
  `motor_system` before this pull. The studio writes the new name; that file is
  stale.
- **The tests moved with the code.** `tests/unit/attention/goal_filter_test.py`
  is gone and `tests/unit/attention/filter_test.py` is translated in its place —
  every rule twice, once for goals and once for messages. The attention system's
  cases grew with `step()` and the percept filter; the attention recorder's
  `Goal(...)` call had been stale since `location_tolerance` replaced
  `goal_tolerances` and is fixed.
