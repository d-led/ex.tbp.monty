# Changelog

One number names two things: this package, and the application beside it in the
repository, whose engine this is. Only the core is published — a version on Hex
is this package.

## 0.1.8

Monty v0.64 and v0.65 are followed: a validated surface frame, a curvature fit
that answers nothing when the patch does not determine it, and that fit in the
native kernel again.

### Added

- **Monty 0.64 and 0.65, module for module.** `Goal.location_tolerance`
  replaces `goal_tolerances`; `RecognitionResult` loses `global_time_out` and
  `GraphLM.terminal_state` loses `pose_time_out`; `set_detected_object` names
  `new_object{n}` whenever nothing is possible, so the evidence module concludes
  as its parent does, and the possible-matches rule answers no object at all when
  the best evidence is negative. `LinearAlgebra` gains the generalized symmetric
  eigenvalue problem and a two-by-two Cholesky, and its Jacobi tolerance is
  relative to the matrix's own size.
- **A validated surface frame.** `SurfacePoseVectors` refuses a frame that is not
  a proper rotation — wrong shape, rows not orthonormal within
  `Monty.Math.default_tolerance/0`, or a left-handed frame — and every
  construction goes through it: a decoded message, a rotated message, a rotated
  pose, the constant 2-D frame of edge detection.
- **`PrincipalCurvatures`**, and a fit that answers one or `nil`: the patch in
  units of its own largest offset, a weighted quadratic fit over the six terms
  `1, u, v, u²/2, uv, v²/2`, the first and second fundamental forms of the fitted
  surface and the generalized eigenproblem between them. `pc2_direction` is the
  cross product that completes the frame, so the two directions are orthonormal
  by construction.

### Changed

- **The surface normal comes from the covariance** (`np.cov`, bias), and is `nil`
  when the patch does not determine one: the middle pixel is off the object, or
  the least-spread direction is not separated from the middle eigenvalue.
- **The sensor's percept follows.** `ObservationProcessor` fits curvatures only
  when it has a normal; without them a percept carries a `SurfaceNormal` and
  `pose_fully_defined: false`, and with them that flag is the signed gap
  `pc1_curvature - pc2_curvature >= pc1_is_pc2_threshold`.
- **A principal direction carries scipy's sign.**
  `LinearAlgebra.generalized_symmetric_eigen/2` takes scipy's own two-by-two
  route (`dlaev2`, through `two_by_two/1`) instead of Cholesky-then-Jacobi, so
  `pc1_direction` points the way Monty's does — the sign a surface policy's
  first curvature-guided step follows. Both the kernel and the Elixir reference
  are held to Monty's recorded answers for a set of patches by
  `test/monty/frameworks/utils/sensor_processing_monty_fixture_test.exs`.
- **The curvature kernel is on the 0.64 arithmetic.** `MatcherNif.principal_curvatures/5`
  mirrors the Elixir reference operation for operation and is held to equal
  floats by a parity test; a 64×64 patch costs the reference 3 800 µs where the
  kernel answers in 310 µs (`scripts/probe_curvature_cost.exs`, one run, both
  ways).
- **An error inside a per-object evidence update reaches the caller**: the
  round's tasks are linked to the process that asked for them, so `receive` dies
  with the exception, or answers it as a raise when it traps exits.
- The configs, snapshots, module map and provenance follow the pull to v0.65.0.

## 0.1.7

Dependencies and toolchain only; no Monty module changed.

- `ex_monty_cad` is a Hex dependency again — 0.7.0 instead of a git ref — and
  `ex_quiddity` moves to 0.1.4.
- `boundary` 0.12.1, `delta_crdt` 0.6.6 and `earmark_parser` 1.4.49 replace the
  previous locks; the examples use `ex_tbp_monty_core` 0.1.6 and
  `ex_monty_plugin` 0.1.6.
- CI and the publish job run Elixir 1.20.5 on OTP 29.2.1.

## 0.1.6

Monty v0.63 is followed, the image world streams, and a step is measured
against Monty's own runner.

### Added

- **Monty 0.62 and 0.63, module for module.** A goal is a surface point plus its
  normal (`SurfaceNormal` replaces `GazeDirection`), the jump stand-off belongs
  to the motor policy, `MatchCriteria` became `MatchCriterion` beside a
  `StepType`, and `pre_episode` answers a `PreEpisodeResult` that
  `try_run_episode` can skip on. The cortical messaging flow is ported: learning
  modules `receive`, `send` and `path_integrate`, and a step runs sensor
  modules → percept attention → path integration → receive/send/vote rounds →
  goal attention → motor. Attention filters percepts and grouped goals,
  `Monty.Result` (`Ok`/`Err`) and the CMP's `Location` and
  `HasOptionalLocation` are ported, and VOCUS2's operating limits answer a
  `Result`.
- **The streamed image world.** `SaccadeOnImageFromStreamEnvironment` and its
  interface — the one environment 0.1.5 said this port had not written.
- **Parity evidence recorded from Monty.** Golden fixtures for setup, geometry,
  spatial arithmetic, graph-matching utilities, attention, seeds and samplers,
  action JSON and the edge detector, with their provenance pinned and checked;
  a step-diff probe with restartable snapshots; a benchmark against Monty's own
  runner.

### Changed

- Patches stay encoded through telemetry, concurrent sensor requests go out
  directly, and the sensor and view-finder hot paths do less per pixel and per
  hypothesis.
- A memory loads into the configured grid memory, noise is drawn from the
  episode's stream, and the semantic mask keeps its labels in the depth surface
  mask.
- The configs, snapshots, module map and provenance follow upstream's renames
  (`motor_system`, `depthto3d_*`).

## 0.1.5

The worlds a config can name, the salience its own sensor asks for, and a run
you can watch.

### Added

- **Three more worlds.** The **image world** — `SaccadeOnImageEnvironment` and
  its interface, one capture per episode, PNGs read byte for byte — so the
  scanned-model family runs; the **Omniglot world**, a drawing stepped along its
  pen path; and the **fly body** (FlyGym and flyverse) with Objaverse corpora as
  a world the port threads. A world is now the engine a config names, and the
  data set is its input, so a config is refused for the thing it actually lacks.
- **Salience that a config's own sensor uses.** `SlicMerge` is ported (skimage's
  SLIC and the BFS merge, in Elixir), `Vocus2` is read in both shapes a config
  writes it, a region carries the object's locations, and **the attention system
  a config names is stepped** rather than refused. The cows family's configs now
  step their own view finder instead of a stand-in camera.
- **The compiled world, by default, on Monty's MuJoCo.** `ex_mujoco` (MuJoCo
  3.13.0, the version Monty builds against) is the default world; a renderer
  keeps its own GL context for its frame and for its close.
- **A run's pictures as video**, one file a sensor, served at a page's rate and
  archived step by step; a picture can no longer stop the process that writes
  it.
- **Divided runs** from the command line and the page: `run_parallel`'s episode
  selection grammar with all of Monty's cases, a measured per-episode cost, and
  two parts of one divided run compared side by side.
- **A CAD page started from a STEP file**, whose Make click teaches the part you
  brought; one memory can hold several parts or one object per feature; a stale
  memory's warning names the input that moved and draws the click.
- **Upstream parity moves twice**: Monty v0.59.0 (the model gate in
  `get_output`, every constructor argument a config names passed through, v11
  compositional memories) and then v0.60.0, where the step-type decision becomes
  a strategy.
- **Installed apps.** A window on macOS, Linux and Windows, with the sample
  plugin nodes as companion apps beside it; a commit builds one archive, a tag
  publishes the rest, and each window boots what it packaged before CI calls it
  green.

### Changed

- `mix monty.test_map` prints how much of Monty's own unit suite is translated,
  and CI runs it; `mix monty.module_map.verify` now calls a planned class that
  exists _drift_.
- Every translated test names the Monty case it translates, and the ones that
  cannot be translated are counted rather than dropped.

### Known gaps

- `SaccadeOnImageFromStream*` is the one environment this port has not written.
- The two MuJoCo worlds render the same scene with slightly different pixels;
  the difference and its size are in `docs/monty-differences.md`.

## 0.1.4

A cluster, a memory that recognises dogs, and one number per episode.

### Added

- **Clusters that place work.** A node declares capability tags, a run goes only
  where its tags say it may, a run waiting for another node says so, a stop
  reaches every node, each node reaps its own rows, and a panel lists what the
  other nodes have been running. A lone node still performs everything it always
  did.
- **The same MuJoCo scene without the interpreter** — a compiled world whose
  step is cheaper than the embedded interpreter's, pinned from Hex.
- **Training that leads somewhere**: the dogs' corpus trains a memory, the
  density that memory needs is measured, and an inference run recognises a dog
  against it.
- **One row per episode** in the statistics (verdict, evidence, goals), `mix
monty.compare` for two runs episode by episode, and a divided run read as one
  run given its parts.
- **The window may load only its own pages**, starts the sample plugins, and
  carries them in its bundle; the dashboard became a page the window can leave.

### Changed

- A memory says which object built each graph, and a library keeps the names its
  parts trained.

## 0.1.3

Bumped in the tree and never tagged, so nothing was published under it; what it
added is in 0.1.4. It made the cluster a start-up decision the environment
states, gave a step's pictures their place in the run rather than a number in the
episode, read a matcher column where its bytes are, and stepped one model per
evaluation phase.

## 0.1.2

A run is a queued job with one owner, and the release script refuses drift.

### Added

- A run is queued until a worker claims it, is alive while a pid steps it, and a
  page that heard nothing repairs itself; a CLI node takes no studio job.
- The world's time is summed with the model's, and both are said.

### Fixed

- A legacy run's pictures move out of its row, and the row shrinks; a SQLite
  boundary no longer hands the pictures back on every write.
- The Hex page's quickstart is a program that runs, the model supervisor is the
  library's, and the core does not depend on a web framework to escape.

### Changed

- One version, bumped by script: the bump always works, CI refuses a tree whose
  versions disagree, a tag can name its version, and a tag attaches the bundles
  rather than a run's leftovers.

## 0.1.1

The run page learns what drawing a run costs, and the benchmark is measured on
both sides.

### Changed

- Charts are drawn in a task, cut as the run is read, and a zoom stops
  following; a flat stretch is drawn by its ends; hover samples are made once a
  chart rather than once a render.
- The transcript is read where it is needed, not inside the one process every
  page shares.
- Parallel work is divided, not copied: every part of a run has a card.

### Measured

- The whole benchmark on both sides, the world step, and the crossing's cost —
  written up in `docs/speed.md` and `docs/validation.md` with the commands that
  produced them.

## 0.1.0

The first release: the loop, the studio that shows it, and one way to run both.

### Added

- **The loop** (`Monty.Runtime.*`): one process per learning and sensor module,
  a coordinator that steps them, and the barrier that waits for a round. The
  modules under `Monty.*` are pure and keep Monty's own names — Python `a/b.py::C`
  is `Monty.A.B.C`, enforced by a generated module map.
- **The studio**: Monty's own Hydra configs and their snapshots, a catalogue
  that says which experiments run here and what the rest need, the run page with
  charts and camera frames, the prerequisites page, and the module map as a page.
- **Two worlds**: a stand-in scene the suite can drive anywhere, and MuJoCo
  through an embedded interpreter.
- **The rest of the port**: the attention package, `TwoDSensorModule` with the
  edge detector, the salience sensor, `FeatureGraphLM` and `DisplacementGraphLM`,
  the training loop that hands each episode the memory the last one wrote, and
  wandb logging.
- **A native window** carrying the studio and its own server, so the app needs
  nothing installed.
- **Interfaces**: an assistant's tools over MCP, a Docker Compose quickstart, and
  images for both architectures.
- **Tests that are translations**: each ported module arrives with the Python
  case that specifies it, and a fixture recorded from Monty where floats matter.
