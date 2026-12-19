# Port a Monty module in an afternoon

This is the practical loop for taking one Python file from Monty and making it
an Elixir module here. Read [`developers.md`](developers.md) for the invariants
and the commands that enforce them; this page is the order to work in.

## 1. Find the module's name and place

Start from Monty's Python path, for example

```
tbp/monty/frameworks/utils/spatial_arithmetics.py::align_multiple_orthonormal_vectors
```

Its Elixir home is read from
[`packages/ex_tbp_monty_core/lib/monty/module_map/data.ex`](../packages/ex_tbp_monty_core/lib/monty/module_map/data.ex):
the file maps to `Monty.Frameworks.Utils.SpatialArithmetics` (a repeated segment
collapsed, and the class name dropped when it repeats the file). If the entry is
missing or the checkout has moved, run:

```bash
mix monty.module_map.verify   # what the map says and what is missing
mix monty.module_map.gen      # rewrite it from the checkout, if Monty moved
mix monty.port_census         # what a still-planned class actually is
```

Do not rename a mapped module to something prettier. Finding Monty's file is the
feature. A Python file with no Elixir counterpart stays listed as planned; do not
hide it behind an implementation of something else.

Read the Python source and its tests before writing code. The test cases are the
behaviour to preserve: a translated case names the Monty case it came from, and a
case that cannot be translated is listed rather than dropped silently.

## 2. State the behaviour in a test

Write the test first, in `test/monty/` at the path that mirrors the module's
namespace. A parity test belongs beside the module and replays a fixture recorded
from Monty when the result is a number or a graph; a hand-written test states the
port's intent and does not count as parity evidence.

Use the existing test shapes:

- `test/monty/**/*_parity_test.exs` — exact values from a Monty recording;
- `test/monty/**/*_monty_test.exs` — a Monty unit case translated case for case;
- ordinary behaviour tests — what this port decides and why, with early exits
  and at most a few indentation levels.

Do not assert that an implementation is what it is. Given this input and this
call, the answer is that value; when a comparison would depend on a cache or a NIF
handle, compare the value the cache is derived from.

## 3. Write the module

Follow the shape already in the neighbouring modules:

- **Functional core.** Algorithms are pure functions over plain data, one to one
  with Monty's public methods where a method is part of a step. Comments say what
  a surprising line preserves, not what the next line does.
- **Actor shell only where there is a process.** `Monty.Runtime.*` owns
  processes, routing and telemetry; a GenServer callback that computes an
  algorithm is a bug. Client functions have typespecs and never expose raw
  `GenServer.call/3` at call sites.
- **Configs read, not invented.** A value the config names comes through the
  config reader; do not add a resolver or default Monty's `conf/` does not use.
- **Units and vocabulary stay Monty's.** Metres, degrees in actions, `wxyz`
  quaternions, `pose_vectors` and `pose_fully_defined`.
- **Determinism.** Draw from the episode's one `Monty.Random.Stream` in Monty's
  order; do not introduce process-local randomness. A new draw site needs a test
  that pins the stream's numbers or start position.

A new helper that is only a step of a Monty method is private; a public helper
needs a reason in the module's own documentation and in `scripts/loop_map.exs`.

## 4. Record a fixture when numbers come from Monty

When the claim is "Monty answers this", add a recorder under `scripts/` as
`record_monty_<topic>.py`, run it in a Monty environment, and commit its output
under `test/fixtures/`. The recorder's docstring names the invocation and the
Monty revision it ran against; `scripts/monty_provenance.py` records the
provenance, and `mix monty.inputs --check` keeps the pinned copy honest.

Never hand-edit a generated fixture or a file under `priv/monty/`. If a fixture
is stale, re-record it with the command in its recorder's docstring and note the
new provenance in the same change.

## 5. Run the gates

```bash
mix test test/monty/path/to/your_test.exs
scripts/reformat.sh          # mix format, then prettier for Markdown and JS
scripts/quality.sh --fast    # lint: compile, format, credo strict, sobelow
scripts/quality.sh           # lint, suite with coverage, CRAP — what CI runs
mix dialyzer                 # separate types job
```

Run the full gate before pushing. If the port changed a claim in
[`validation.md`](validation.md), [`readiness.md`](readiness.md) or
[`features.md`](features.md), update the page that made it; generated pages are
refreshed by their command, never edited by hand.
