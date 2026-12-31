# The simulator port

Monty's world is a Python process (MuJoCo, Habitat, later a camera). It cannot
run in the BEAM, so it sits on the other side of a port, and everything that is
_not_ the world — the model, the body, the policies, the learning modules — stays
here.

**No run's world uses this port any more.** The world a run steps is
`priv/monty_py/world.py`, MuJoCo driven in the interpreter this application
carries ([architecture](architecture.md#where-python-is)), and the other choice is
the stand-in scene, which is Elixir. What is described below is the contract and
the `scripts/`-side peer that a run used when the world was a separate process;
they are kept because the protocol is tested and the peer is how a Habitat world
would be reached if one were ever carried, not because a run today reaches them.

Elixir side, both written and tested:

| Module                              | What it is                                                                        |
| ----------------------------------- | --------------------------------------------------------------------------------- |
| `Monty.Simulators.Port.Protocol`    | the contract, in both directions                                                  |
| `Monty.Simulators.Port.Environment` | the process that owns the port: one request in flight, a timeout that is an error |

The Python side is [`scripts/monty_simulator_peer.py`](../scripts/monty_simulator_peer.py):
the experiment's own eval interface and its own environment class, on the far
side of the port, driven by Hydra out of a checkout. Which class that is comes
from the composed config rather than from this port: the `mujoco_*` environments
name `MuJoCoSimulator` (nineteen of the shipped ones, `tutorial/first_experiment`
and `base_config_10distinctobj_dist_agent` among them) and the `habitat_*` ones
name `HabitatEnvironment`, Habitat-Sim. The page's world selector names the
engine it finds there, so "via Monty's Python" names the engine rather than a
guess. `Monty.Simulators.Habitat.Environment.HabitatEnvironment`
is that peer's handle and the name in the module map, and no run holds it: a
config naming Habitat is refused as a world this build does not have, with the
words a page shows rather than a crash, and the setup page says which engine it
found. Under test the
peer is [`test/support/probe_world.py`](../test/support/probe_world.py) — a probe,
not a world: it answers from what it was sent, which is exactly what a test of
the framing wants — and
[`test/support/broken_world.py`](../test/support/broken_world.py), which refuses
to start the way a simulator with a missing dependency does.

MuJoCo is not this page's business any more: it runs in this application's own
interpreter ([architecture](architecture.md#where-python-is)), which is why no
run reaches the peer at all. What is still not done is a camera, which is the
live-episode case in [`parallel-and-live.md`](parallel-and-live.md), not this one.

## Which world a run steps, and who decides

The world is the experiment's, not the deployment's.

| the experiment's config names                                         | what a run steps                                                                                                                              |
| --------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------- |
| MuJoCo — `environment.env_init_func` is `MuJoCoSimulator`             | MuJoCo, in the interpreter this application carries; every node has it                                                                        |
| MuJoCo, and `--world ex_mujoco`                                       | the same scene, compiled and stepped by `ex_mujoco` — no interpreter, and OpenGL needed for the images                                        |
| a world a plugin brings                                               | that world, by the plugin's own name; the node that steps it declares the capability (`world:<name>`, `ExTbpMonty.Cluster.Placement.needs/1`) |
| a world nobody here carries (`HabitatEnvironment`, an unported class) | nothing: refused with that class named, in the words a page shows (`Monty.Studio.Setup`'s `uncarried_world/1`)                                |
| nothing at all                                                        | MuJoCo (`Monty.Studio.Setup.configured_world/0`)                                                                                              |

There is **no deployment knob**. This application used to read a
`world_simulator` from its own configuration, which made "which world" a property
of the machine — it made sense while a node could be _the Habitat node_, and it
does not any more: Habitat is on its way out of Monty, MuJoCo costs nothing here
because its interpreter travels with the release, and a world somebody else owns
belongs to whoever brings it. So `config/config.exs` names no world, and the
`world:<name>` capability is how a cluster says which node may step a run whose
world is not MuJoCo's.

What is left configurable is a **substitution**, and only a caller asks for it:

- `--world synthetic` (the CLI), the run page's selector, and an MCP tool's
  `world: "synthetic"` ask for this port's stand-in — a sphere in the BEAM, no
  interpreter, no assets. It is a development world: nothing it produces is a
  result of the experiment, and a run that stepped it says so in its findings
  (`:world_is_a_stand_in`).
- `config/test.exs` substitutes the same stand-in for the whole suite, because a
  test machine is not required to have an interpreter. That is the suite's
  setting, not a deployment's.

A world a plugin brings is the plugin's to own: it publishes
`world:<its name>`, and the core resolves it by name the way a CAD part is
resolved today (`Monty.Studio.Setup.world/4`'s `:cad` clause — the package is
asked for by name, and a node that does not have it says so rather than failing
inside a world). Registering a world generically is the next step; until then a
non-MuJoCo world that is not the stand-in is refused, and refused by name.

### Two ways to step the same MuJoCo scene

Monty's world is MuJoCo's, and this application carries two bindings of it. They
build the same scene from the same numbers and answer the same two payloads, so a
run cannot tell which one stepped it:

|            | `:mujoco`                                               | `:ex_mujoco`                                                 |
| ---------- | ------------------------------------------------------- | ------------------------------------------------------------ |
| the scene  | `priv/monty_py/world.py`, through MuJoCo's **spec API** | `Monty.Simulators.ExMujoco.Scene`, as **MJCF text**          |
| the engine | the interpreter in `config/pythonx.exs`                 | `ex_mujoco`, a C++ NIF over MuJoCo's C API                   |
| the images | MuJoCo's Python renderer                                | the same renderer, through this package's own OpenGL context |
| needs      | nothing                                                 | an OpenGL context (CGL on macOS, EGL on Linux)               |

`Monty.Simulators.ExMujoco.Agent` answers the action vocabulary and
`…Simulator` renders and reads back, both written against the same action maps
(`ActionJSONEncoder`) the Python world parses — an action cannot mean two things
in two places.

**The two MuJoCo libraries must not shadow each other.** The NIF is built
`-undefined dynamic_lookup` in a flat namespace, so an `mj_*` symbol binds to the
first definition in the process, and the Python world imports a MuJoCo of its own
when a run first steps it. `ExTbpMonty.Application` therefore loads `ex_mujoco`'s
library at boot, before any world can be stepped; `ex_mujoco` checks that the
library it reaches is the version its bindings were generated from and refuses the
model otherwise, so getting this wrong is a refused run with a sentence rather
than two physics answering as one.

On a cluster, a node that may step the compiled world declares `world:ex_mujoco`
in `MONTY_CAPABILITIES` — the same tag vocabulary as any other world, because an
OpenGL context is a property of the machine and not of the engine. No node
declaring it does not hold a run hostage: a tag nobody declares leaves the run on
the node that asked for it (`ExTbpMonty.Cluster.Placement`).

The two worlds do **not** pin the same MuJoCo _version_: `ex_mujoco` pins its own
(`mujoco.version` in the package), while the embedded interpreter takes whatever
`uv` resolves for the `mujoco` line in `config/pythonx.exs`. A version difference
is a shading difference — the images' colours move by a few percent while the
depth and the geometry stay identical — so the two worlds agree on an episode's
conclusions far more closely than on its pictures.

**What each costs.** `scripts/bench_worlds.exs` steps both with the same actions,
interleaved, and reports the pair: a step is the world's share plus the model's
matching, and the world is what differs. Forty steps of `base_10simobj_surf_agent`
on an idle 8-core laptop: `:mujoco` 6.2–7.8 ms and 296 000–302 000 reductions a
step, `:ex_mujoco` 3.7–4.0 ms and 203 000 — about **0.5–0.6 of the wall and two
thirds of the reductions**, a ratio that holds on a loaded machine too (9.2 vs
5.1 ms there; the absolute figures move, the pair does not).
`scripts/probe_world_parity.exs` is the same pair compared instead of timed: both
worlds are stepped through the same actions and their depth, images, semantic ids
and poses are compared at every step. `scripts/compare_runs.exs` compares two
finished `mix monty.run` logs episode by episode — the conclusion each episode
reached and what it cost in steps — which is how the two worlds' 140-episode runs
were read: 133 of 140 the same conclusion, and all seven disagreements a step
budget reached in one world and not the other.

## The world the runtime develops against

A run that chooses the stand-in steps against
`Monty.Simulators.Synthetic.Environment`, which implements
the same idea as a
value (`Monty.Simulators.Environment`): `new/1`, `step/2`, `reset/1`, answering
`{observations, proprioceptive_state, world}`. It moves the agent by the actions
the body chose — `Monty.Simulators.Synthetic.Kinematics` follows MuJoCo's
conventions for the actions it honours — and refuses the ones it does not
instead of silently ignoring them.

It has one object in it: `Monty.Simulators.Synthetic.Scene`, a sphere, and it
answers what a camera answers — depth, colour and semantic id — and nothing
else. A sphere is the object because its surface is known in closed form, so the
sensor's **estimate** of it can be checked: the patch fit returns −20.02 for a
five-centimetre sphere's exact −20, and the policy steers by that estimate
rather than by the world's answer. That is why `Monty.Studio.Setup` builds the
**body from the experiment's config**: a studio run of a surface experiment is
`SurfacePolicyCurvatureInformed` choosing every action, the world moving by them,
and the policy seeing the result on the next step.

The scene renders a **patch**, not a single ray: `Scene.render/3` answers depth,
colour and semantic images from a pinhole camera, described the way Monty's own
experiments describe theirs — a resolution in pixels, a zoom, and Habitat's
90-degree field of view. The studio reads those numbers out of the experiment's
agent, so `base_10simobj_surf_agent` renders its patch 64 pixels across at ten
times zoom, which is `fx = tan(hfov / 2) / zoom = 0.1` on the image plane.

That is not decoration. `DepthTo3DLocations` unprojects a depth image with
exactly those numbers, so a world rendering a different camera would make the
transform disagree with it about which ray a pixel came from. Depth is measured
along the sensor's axis rather than along the ray, as a depth camera measures
it, for the same reason: unprojecting a ray distance as an axis depth puts the
point somewhere the surface is not.

One pixel is the default, and it is a ray.

Where the episode **starts** comes from the experiment too. `base_10simobj_surf_agent`
puts the agent 0.2 m from the object's centre with its patch camera on the agent
and its view finder 3 cm behind it, and the sphere goes where the config puts the
object. That is what makes the body behave like Monty's: from there the surface
policy's own `_move_to_visible_object` steps forward until the view finder is at
`desired_object_distance`, which brings the patch within a finger's 5 cm reach,
and only then does it start sampling movements along the surface. A world that
started with its cameras already touching the object would never show that.

The stand-in's own placement — a decimetre back, a centimetre apart — is only
what a world with no scene description falls back to.

The sensor makes of that what Monty's `CameraSM` makes of a depth image. It reads
the mask the transform left — coverage is the share of the patch on the surface
the camera is pointed at, and `min_depth`/`mean_depth` are taken over those
pixels — estimates the surface with `SensorProcessing.surface_normal_total_least_squares/4`
and `SensorProcessing.principal_curvatures/4`, reports the curvatures and their
signed logarithm, and takes the centre pixel as hue, saturation and value
(`hsv`, by the conversion `skimage` supplies and
`Monty.Frameworks.Utils.SensorProcessing.rgb2hsv/1` reproduces). The names are
the ones `feature_weights` in Monty's configs use, so a learning module built
from a config finds every feature it was told to weight.

A sphere has one more thing to say about it: the gap `pc1 - pc2` between its two
curvatures is under Monty's `pc1_is_pc2_threshold` of 10, so `pose_fully_defined`
is false and a curvature direction is not offered as something to match on.
Monty would say the same about a ball, and its own policies fall back to their
non-curvature behaviour.

What it is not: Monty's world. A sphere's numbers are not MuJoCo's, so a run
against it says whether the parts agree with each other — not whether they agree
with Monty. Only the peer below can answer the second question.

## The contract

Framing is a four-byte big-endian length then UTF-8 JSON, which is Erlang's
`{:packet, 4}`; the peer writes the same four bytes itself. One request, one
reply, both carrying an `id`, so a late reply to a request that already timed out
is recognisable instead of being read as this one.

```json
→ {"id": 1, "command": "reset", "sensor_ids": ["patch"]}
← {"id": 1, "ok": true,
   "primary_target": {"object_name": "mug", "rotation": {...}, "position": [...]},
   "semantic_id_to_label": {"1": "mug", "2": "bowl"}}

→ {"id": 2, "command": "step",
   "actions": [{"action": "move_forward", "agent_id": "agent_id_0", "distance": 0.004}]}
← {"id": 2,
   "observations": {"agent_id_0": {"patch": {"location": [0, 0, 0.2], "...": "..."}}},
   "proprioceptive_state": {"agent_id_0": {"position": [0, 0, 0],
                                           "rotation": [1, 0, 0, 0],
                                           "sensors": {"patch": {"position": [0, 0, 0.1],
                                                                 "rotation": [1, 0, 0, 0]}}}}}

← {"id": 2, "error": "the sensor id is not known"}
```

The two extra keys on a `reset` answer are the episode's own facts, and only a
reset has them: which object the episode is about — the interface sampled it, so
nothing else knows — and what the scene's semantic ids mean. Without the first the
model scores itself against nothing; without the second a run cannot name what it
recognised, and a world without ground truth (MuJoCo) contributes an empty map
rather than an error.

The action maps are Monty's own `dict(action)` — `ActionJSONEncoder` on this side,
so the peer parses what Monty's simulator already parses. Units are Monty's:
metres, degrees, quaternions `wxyz`, poses relative to the agent.

## What the peer must do

1. Read a length, then that many bytes; answer with a length, then JSON.
2. Answer `reset` by putting the world into its first-step state, and `step` by
   advancing the world by the actions it was given, then reporting every sensor
   named at `reset`.
3. Keep stdout for JSON only. Log to stderr — stdout is the channel.
4. Never send a reply for a request it did not receive in full; a partially read
   frame would desynchronise the stream for ever.

## Why a port and not a NIF

A NIF blocks a scheduler for as long as the simulator runs, cannot be
interrupted, and takes the VM down when it segfaults. MuJoCo does all three. The
port costs one copy per step and buys isolation, a timeout that works, and the
ability to run the simulator on another machine later.

## What is left

1. **A second far side.** MuJoCo is the same contract with a heavier peer: the
   `mujoco` wheel and its off-screen rendering, the MJCF scenes, the YCB models
   under `MONTY_DATA`. The Elixir half changes in one place (which world
   `Monty.Studio.Setup` builds).
2. **A live source.** A camera or a robot needs a clock the model does not own,
   and a process per device publishing its latest frame and pose — the shape
   [`parallel-and-live.md`](parallel-and-live.md) §4 describes.
3. **The comparison the peer makes possible.**
   [`scripts/probe_world_episodes.exs`](../scripts/probe_world_episodes.exs)
   already runs a config's own model against Monty's world; what that shows —
   objects agree, step counts part in the middle of an episode because of the
   random-stream difference in §2.1 of [`monty-differences.md`](monty-differences.md) — is in
   [`validation.md`](validation.md). Closing that gap is a diff of two action
   logs, not a design.
