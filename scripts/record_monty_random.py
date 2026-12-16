"""Record NumPy's draw sequence and generator state after each operation.

`Monty.Random.Numpy` is a port of NumPy's `RandomState` as Monty draws from it.
These operations are the sequence Monty's consumers make — `random_sample` for
a coin flip, `uniform` for a rotation or a position, `normal` for noise,
`choice` for an action or a distractor, `randint` inside it — interleaved so that
each operation's draws and the generator's state afterwards (`pos`, and the
spare normal a polar pair leaves) are recorded together.

    .monty-oracle/bin/python scripts/record_monty_random.py

Writes `test/fixtures/monty_random_numpy.json`.
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

MONTY_SRC = Path(__file__).resolve().parents[2] / "monty-orig" / "src"
sys.path.insert(0, str(MONTY_SRC))

import numpy as np  # noqa: E402

from monty_provenance import record  # noqa: E402

OUT = Path(__file__).resolve().parents[1] / "test" / "fixtures" / "monty_random_numpy.json"

# The episode seed of base_config_10distinctobj_dist_agent, the stream the
# acceptance ladder and the recorded episodes use.
SEED = 1_170_100_843

# Each operation is an (op, args) pair; `n` is the number of draws the caller
# asks for in that call, as Monty's consumers do.
OPERATIONS = [
    ("random", [3]),
    ("uniform", [-180.0, 180.0, 3]),
    ("choice", [4, 5]),
    ("randint", [10, 20, 4]),
    # An odd number of normals leaves the second of its polar pair cached; a
    # random_sample in between does not consume it; the next normal does.
    ("normal", [0.0, 0.1, 3]),
    ("random", [1]),
    ("normal", [0.0, 1.0, 1]),
    ("normal", [0.0, 1.0, 2]),
    # A one-item choice has no range to draw in and spends no word.
    ("choice", [1, 3]),
    ("uniform", [0.0, 1.0, 2]),
]


def _draws(rng, op, args):
    if op == "random":
        return [float(value) for value in rng.random_sample(args[0])]
    if op == "uniform":
        low, high, count = args
        return [float(value) for value in rng.uniform(low, high, count)]
    if op == "choice":
        count, draws = args
        return [int(value) for value in rng.choice(count, size=draws)]
    if op == "randint":
        low, high, draws = args
        return [int(value) for value in rng.randint(low, high, size=draws)]
    if op == "normal":
        loc, scale, count = args
        return [float(value) for value in rng.normal(loc, scale, count)]
    raise ValueError(f"unknown operation {op}")


def _state(rng):
    _name, _keys, pos, has_gauss, gauss = rng.get_state()
    return {
        "pos": int(pos),
        "has_gauss": int(has_gauss),
        "gauss": float(gauss) if has_gauss else 0.0,
    }


def main():
    rng = np.random.RandomState(SEED)
    operations = []

    for op, args in OPERATIONS:
        draws = _draws(rng, op, args)
        operations.append({"op": op, "args": args, "draws": draws, "state": _state(rng)})

    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(
        json.dumps({"seed": SEED, "operations": operations}, indent=2) + "\n"
    )
    print(f"wrote {OUT} ({len(operations)} operations)")
    record(__file__, OUT)


if __name__ == "__main__":
    main()
