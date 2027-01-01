# Monty on the BEAM

[Monty](https://github.com/thousandbrainsproject/tbp.monty) is the Thousand
Brains Project's system: a sensor module moves over an object, learning modules
model it, and the model says where the sensor is on it.

This is that system rewritten in Elixir, with one idea behind it: **run Monty's
experiments with a couple of clicks, install nothing, and reach Monty's
documentation through an MCP.**

<p>
  <img src="docs/img/web-view.png" width="800" alt="An experiment in the studio: evidence over steps, both camera views, and the object">
  <img src="docs/img/prerequisites.png" width="800" alt="The prerequisites page: what a run needs on disk, and one button to fetch it">
</p>

The port is module for module, and checked against Monty's own numbers —
[what is ported](docs/features.md), [what was compared](docs/validation.md),
[what differs](docs/monty-differences.md), and
[what each release changed](packages/ex_tbp_monty_core/CHANGELOG.md).

## Start

**In a browser, with Docker.** One file, one command, no database to set up:

```bash
curl -fsSLO https://raw.githubusercontent.com/d-led/ex.tbp.monty/main/docker-compose.quickstart.yml
docker compose -f docker-compose.quickstart.yml up
```

→ <http://localhost:6401>

The image is `ghcr.io/d-led/ex.tbp.monty:latest` (amd64 and arm64). It migrates
itself as it boots and keeps its database, downloads and run records on named
volumes: `down` keeps them, `down -v` deletes them.

To run against Postgres, use
[docker-compose.postgres.yml](docker-compose.postgres.yml). To run the image
against a Postgres you already have, see [docs/container.md](docs/container.md).

**As an app, nothing installed.** The same studio in a native window, with its
own server inside — no Docker, no Elixir:

```bash
# macOS (Apple Silicon) and Linux (x86-64)
curl -fsSL https://raw.githubusercontent.com/d-led/ex.tbp.monty/main/scripts/run-desktop.sh | bash
```

```powershell
# Windows
powershell -ExecutionPolicy Bypass -Command "irm https://raw.githubusercontent.com/d-led/ex.tbp.monty/main/scripts/run-desktop.ps1 | iex"
```

It unpacks the newest build of `main` into `./ex-tbp-monty-<platform>/` and opens
it. Delete that folder to remove it. Run it again to open what is there, or pass
`--update` (`$env:EX_TBP_MONTY_UPDATE = 1` on Windows) for the newest build. A
tagged release keeps the same file on its releases page. Or take the file
yourself:

| Platform    | Download                                                                                                       |
| ----------- | -------------------------------------------------------------------------------------------------------------- |
| macOS arm64 | [ex-tbp-monty-osx-arm64](https://nightly.link/d-led/ex.tbp.monty/workflows/ci/main/ex-tbp-monty-osx-arm64.zip) |
| Linux x64   | [ex-tbp-monty-linux-x64](https://nightly.link/d-led/ex.tbp.monty/workflows/ci/main/ex-tbp-monty-linux-x64.zip) |
| Windows x64 | [ex-tbp-monty-win-x64](https://nightly.link/d-led/ex.tbp.monty/workflows/ci/main/ex-tbp-monty-win-x64.zip)     |

Those are the three builds the workflow makes. Intel Macs and arm64 Linux build
their own: `scripts/package.sh osx-x64` and `scripts/package.sh linux-arm64`. A
checkout opens the window with `scripts/start-desktop.sh`. The macOS app is
unsigned, so its first launch is right-click → Open. What each download holds,
and why it is larger than the app (mostly the Python interpreter the release
carries), is in [docs/desktop.md](docs/desktop.md).

## From source

```bash
scripts/init-dev.sh    # Postgres on 6432, dependencies, database, assets
scripts/run-dev.sh     # http://localhost:4000
```

A release and the desktop app keep their data in a SQLite file unless
`DATABASE_URL` names a server —
[docs/developers.md](docs/developers.md#a-file-instead-of-a-server).

You need Elixir 1.20, node/npm, Docker and a Rust toolchain. The first and the
last install themselves when the machine has neither:

```bash
scripts/install-elixir.sh    # Elixir 1.20.5 + OTP 29.1, per user, no root
scripts/install-rust.sh      # the Rust toolchain
```

Both take no arguments and do nothing where their toolchain is already there.
Rust is a _build_ requirement only: the native kernels compile with the app, and
the release carries them. Tests, the gates CI runs, and how to add a module:
[docs/developers.md](docs/developers.md).

## Then what

Open **Experiments**, pick one, press **Run it**. The page shows the config as
Monty wrote it and as this app composes it. Then it streams the run: evidence
over steps, the hypothesis space, both camera views, and where the agent is on
the object. Every run is recorded and replays step by step.

If files are missing, **Prerequisites** names them and fetches them in one click.
An experiment built from a class this port has not written is refused, and the
page names the class. A stand-in would be a different experiment.

## Three ways in

- **The studio**, above: a page per experiment, runs kept and replayable.
- **An assistant**, through `/mcp`: ask about Monty's theory, roadmap and code;
  preview, save and run experiments. `http://localhost:4001/mcp` is already in
  [`.vscode/mcp.json`](.vscode/mcp.json). Start the dev server with `PORT=4001`,
  or copy the address `/mcp/config` prints — [docs/mcp.md](docs/mcp.md).
- **A terminal**: the same run record without a browser, and a measurement of it:

```bash
mix monty.run base_config_10distinctobj_dist_agent --episodes 1 --steps 8
mix monty.bench base_config_10distinctobj_dist_agent --steps 5
```

Flags and what each prints: [docs/features.md](docs/features.md).

## How it follows Monty

- **The same modules.** Python `path/file.py::Class` becomes
  `Monty.Path.File.Class` by one rule, with nothing renamed to suit Elixir —
  [`packages/ex_tbp_monty_core/lib/monty/module_map/data.ex`](packages/ex_tbp_monty_core/lib/monty/module_map/data.ex),
  checked by `mix monty.module_map.verify`.
- **The same configs.** Monty's Hydra YAML is read unchanged from
  [`priv/monty`](priv/monty), so no Monty checkout is needed; every experiment
  Monty snapshots composes to the same tree here —
  [docs/config-compatibility.md](docs/config-compatibility.md). Which module a
  config's class name becomes, and the processes it runs in, drawn for one
  tutorial config — [docs/config-to-modules.md](docs/config-to-modules.md).
- **Processes, not a loop.** A step is a barrier over processes: sensor modules,
  learning modules and the motor system exchange CMP messages. A vote is a round
  with a deadline — [docs/architecture.md](docs/architecture.md).
- **MuJoCo is the world a run steps.** Monty's own simulator is copied into
  `priv/monty_py` rather than ported, and runs in the interpreter the release
  carries. The Elixir stand-in scene is the alternative. Habitat is not carried:
  a Habitat config is refused rather than given MuJoCo's scene and allowed to
  look as if it ran — [docs/simulator-port.md](docs/simulator-port.md).
- **Checked against Monty.** [docs/validation.md](docs/validation.md) says what
  was compared and with which numbers;
  [docs/features.md](docs/features.md) says what is ported.

## Where it differs

Monty steps one object graph in one loop. Here every module is a process. Voting
is a round with a deadline, a dead module is replaced mid-step, each module draws
from its own seeded stream, and state is returned rather than mutated. What
follows from that, and what looks wrong upstream, is in
[docs/monty-differences.md](docs/monty-differences.md).

## Docs

Four kinds of page, one folder: [docs/README.md](docs/README.md).

| Kind             | Answers                                                                     |
| ---------------- | --------------------------------------------------------------------------- |
| Learn it         | how do I get from nothing to a finished run?                                |
| Do a task        | how do I run the image, the app, a cluster, a plugin?                       |
| Look up a fact   | is this ported, which config keys, which tools, which experiments run here? |
| Understand why   | what is Monty's model, and where does this port disagree?                   |
| Work on the code | [docs/developers.md](docs/developers.md): invariants, tests, gates          |

## Ontology

The project's own model lives in [`ontology/`](ontology/schema.json) as facts
plus rules, reasoned over with
[Retex](https://github.com/lorenzosinisi/retex_ontology) through the
`ontology-ex-tbp-monty` MCP server that [`.mcp.json`](.mcp.json) and
[`.vscode/mcp.json`](.vscode/mcp.json) declare, or the `onto` command (`onto
help` lists it all). It holds both what the port is and how it came to be:

- **where to read** — every docs page as a `DocPage` of one of the four kinds,
  with the one-line answer from [docs/README.md](docs/README.md);
- **Monty's own docs** — every page of Monty's `docs/` tree as a `MontyDocPage`:
  its area, its published address and its place in `docs/hierarchy.md`, the Monty
  files it documents, and — for the future-work pages — the status, size
  estimate, skills, outputs and metric it declares, read at the Monty commit the
  map was built from; and every term Monty's glossary defines as a `Term`, with
  the glossary's own wording and the pages the entry links to;
- **the Python relation** — each Monty file and class as it stands in Monty's
  checkout: its path under `src/tbp/monty` or `src/tbp/teleop`, the Elixir
  module the naming rule gives it, and whether it is implemented, planned,
  partial or excluded (and why), from the module map, the port census and the
  target census;
- **the libraries it builds on** — each one as a `Dependency`: who publishes it
  (`d-led` for ours), what it is used for here, the requirement `mix.exs` writes
  or the library that brings it in, the modules that call it, and what happens
  when it is absent;
- **the rules that bind a change** — from [AGENTS.md](AGENTS.md) and
  [docs/developers.md](docs/developers.md), each with its statement;
- **what proves what** — the gates, the writer behind each generated or copied
  path and the gate that checks it, and the two workflows;
- **what is generated** — which paths a command writes and which gate proves
  them fresh;
- **catching up with a Monty pull** — the pull itself (its commits, its tag and
  the Monty files it touched) and the chain `mix monty.refresh` runs, in order.
- **how it came to be** — the five-step porting loop
  ([docs/contributing-a-module.md](docs/contributing-a-module.md)), the three
  kinds of check against Monty (replayed, recorded, counted), every entry of
  [docs/monty-differences.md](docs/monty-differences.md) with the port's
  decision and whether it changes a run's numbers, the roadmap phases, the
  readiness answers, and what is not built.

Ask it before reading five files:

| question                                     | command                                                                                                          |
| -------------------------------------------- | ---------------------------------------------------------------------------------------------------------------- |
| where would Monty's class live here?         | `onto describe 'src/tbp/monty/frameworks/models/evidence_matching/learning_module.py::EvidenceGraphLM'`          |
| which planned classes do configs name?       | `onto query '[["?c","config_gap",true]]'`                                                                        |
| …and what are they in Monty?                 | `onto query '[["?c","config_gap",true],["?c","form","?k"]]'`                                                     |
| which Python files are excluded, and why?    | `onto query '[["?f","is_a","PythonFile"],["?f","status","excluded"]]'`, then `onto describe <file>`              |
| which Python files are still planned?        | `onto query '[["?f","is_a","PythonFile"],["?f","status","planned"]]'`                                            |
| which Monty commit is the map built from?    | `onto query '["monty","commit","?c"]'`                                                                           |
| what does a Monty pull change?               | `onto describe monty-379594ed`                                                                                   |
| in what order is a pull caught up?           | `onto query '["?x","step","?n"]'`                                                                                |
| which pulled Monty files are planned?        | `onto query '[["?f","changed_in","monty-379594ed"],["?f","status","planned"]]'`                                  |
| where do I read about X?                     | `onto query '["?p","kind","Understand why"]'` (or `Learn it`, `Do a task`, `Look up a fact`, `Work on the code`) |
| which Monty docs page explains this file?    | `onto query '[["?p","covers","src/tbp/monty/frameworks/models/motor_system.py"]]'`                               |
| what does Monty mean by X?                   | `onto describe "Reference Frame"`                                                                                |
| which terms does Monty's glossary define?    | `onto query '["?t","is_a","Term"]'`                                                                              |
| what does Monty's future work leave open?    | `onto query '[["?p","is_a","FutureWorkItem"],["?p","work_status","open"]]'`                                      |
| which future-work jobs ask for python?       | `onto query '[["?p","skills","python"]]'`                                                                        |
| what does Monty's how-monty-works area say?  | `onto query '[["?p","area","how-monty-works"]]'`                                                                 |
| what proves the module map?                  | `onto query '["module-map-verify","proves","?w"]'`                                                               |
| what are the gates?                          | `onto query '["?g","is_a","Gate"]'`                                                                              |
| what binds a change here?                    | `onto query '["?r","is_a","Rule"]'`, then `onto describe module-for-module`                                      |
| may I edit this file by hand?                | `onto can hand_edit_generated priv/monty/conf` — denied; its writer is `mix monty.inputs`                        |
| may I publish this version?                  | `onto can publish_release ex_tbp_monty_core` — needs the tag's maintainer                                        |
| how do I port a Monty module?                | `onto query '[["?s","is_a","MethodStep"],["?s","order","?n"]]'`                                                  |
| which differences change a run's numbers?    | `onto query '[["?d","changes_numbers",true]]'`                                                                   |
| how strongly is a claim checked?             | `onto query '[["?k","rank","?n"]]'`                                                                              |
| in what order does the rest of Monty arrive? | `onto query '[["?p","is_a","Phase"],["?p","order","?n"]]'`                                                       |
| what does a readiness answer mean?           | `onto describe "waiting for prerequisites"`                                                                      |
| what is not built?                           | `onto query '["?x","is_a","NotBuilt"]'`                                                                          |
| what does ex_mujoco do here?                 | `onto describe ex_mujoco`                                                                                        |
| which libraries of ours does the tree use?   | `onto query '[["?d","is_a","Dependency"],["?d","owner","d-led"]]'`                                               |

The Python side is named the way Monty's checkout is: `src/tbp/monty/…` is the
file's path in Monty, not in this repository. Nothing in `ontology/` names a
local directory.

## Citation

What this port follows is described in the papers below. If you use it in your
work, cite them. The port itself is citable too: [`CITATION.cff`](CITATION.cff)
is what GitHub's _Cite this repository_ button reads, and Zenodo mints a DOI for
each release.

```bibtex
@article{leadholm2026thousandbrains,
  title   = {Thousand-Brains Systems: Sensorimotor Intelligence for Rapid, Robust Learning and Inference},
  author  = {Leadholm, Niels and Clay, Viviane and Knudstrup, Scott and Lee, Hojae and Hawkins, Jeff},
  journal = {Neural Computation},
  year    = {2026},
  doi     = {10.1162/neco.a.1508}
}

@article{clay2024thousandbrains,
  title   = {The Thousand Brains Project: A New Paradigm for Sensorimotor Intelligence},
  author  = {Clay, Viviane and Leadholm, Niels and Hawkins, Jeff},
  journal = {arXiv preprint arXiv:2412.18354},
  year    = {2024},
  url     = {https://arxiv.org/abs/2412.18354}
}

@article{hawkins2019framework,
  title   = {A Framework for Intelligence and Cortical Function Based on Grid Cells in the Neocortex},
  author  = {Hawkins, Jeff and Lewis, Marcus and Klukas, Mirko and Purdy, Scott and Ahmad, Subutai},
  journal = {Frontiers in Neural Circuits},
  volume  = {12},
  pages   = {121},
  year    = {2019},
  doi     = {10.3389/fncir.2018.00121}
}
```

## Licence

MPL-2.0 — see [LICENSE](LICENSE). Monty itself is MIT-licensed. This project
copies Monty's config tree verbatim, and the snapshots our composer is checked
against. Those files stay Monty's, with its licence beside them in
[priv/monty/LICENSE](priv/monty/LICENSE).

Everything else third-party is a dependency, not a copy, and each fetched package
keeps its licence. The build files are the list:

- Elixir libraries in [`mix.exs`](mix.exs), pinned in [`mix.lock`](mix.lock)
- browser packages in [`assets/package.json`](assets/package.json)
- Python in [`config/pythonx.exs`](config/pythonx.exs)
- the NIFs and the window in
  [`packages/ex_tbp_monty_core/native`](packages/ex_tbp_monty_core/native) and
  [`src-tauri/Cargo.toml`](src-tauri/Cargo.toml)
- the image's base images in the [Dockerfile](Dockerfile)
