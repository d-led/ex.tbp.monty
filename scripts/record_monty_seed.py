"""Record Monty's episode seeds and object initialisers on fixed sequences.

`frameworks/experiments/seed.py` derives each episode's seed from the
experiment's seed, its mode and the episode number; `frameworks/environments/
object_init_samplers.py` turns that seed into the pose an object is presented
in. The port has hand-written cases for a few numbers; this records Monty's own
answers across seeds, modes, epochs and episodes so the port can replay them.

    .monty-oracle/bin/python scripts/record_monty_seed.py

Writes `test/fixtures/monty_seed.json`.

## What is recorded

`episode_seed` for four seeds, both modes and five episodes; `Default` and
`RandomRotation` poses, including the draw's `position`, Euler angles, wxyz
quaternion and scale; and `Predefined` poses across epochs, episodes and the
`change_every_episode` switch, with default and custom pose lists. Numbers are
compared to `1e-12`.
"""

from __future__ import annotations

import json
import math
from pathlib import Path
import sys

MONTY_SRC = Path(__file__).resolve().parents[2] / "monty-orig" / "src"
sys.path.insert(0, str(MONTY_SRC))

import numpy as np  # noqa: E402

from monty_provenance import record  # noqa: E402
from tbp.monty.frameworks.environments.object_init_samplers import (  # noqa: E402
    Default,
    Predefined,
    RandomRotation,
)
from tbp.monty.frameworks.experiments.mode import ExperimentMode  # noqa: E402
from tbp.monty.frameworks.experiments.seed import episode_seed  # noqa: E402

OUT = (
    Path(__file__).resolve().parents[1]
    / "test"
    / "fixtures"
    / "monty_seed.json"
)


def _jsonable(value):
    if value is None:
        return None
    if isinstance(value, np.ndarray):
        return _jsonable(value.tolist())
    if isinstance(value, (np.floating, float)):
        number = float(value)
        if math.isnan(number):
            return None
        if math.isinf(number):
            return "infinity"
        return number
    if isinstance(value, (bool, np.bool_)):
        return bool(value)
    if isinstance(value, (np.integer, int)):
        return int(value)
    if isinstance(value, (list, tuple)):
        return [_jsonable(item) for item in value]
    if isinstance(value, dict):
        return {str(key): _jsonable(item) for key, item in value.items()}
    return value


def _params(params):
    return _jsonable(dict(params))


def _case(operation, args, expected):
    return {"operation": operation, "args": _jsonable(args), "expected": _jsonable(expected)}


def _mode(name):
    return ExperimentMode.TRAIN if name == "train" else ExperimentMode.EVAL


def main():
    cases = []

    for seed in (0, 1, 42, 12_345):
        for mode in ("train", "eval"):
            for episode in (0, 1, 2, 9, 100):
                cases.append(
                    _case(
                        "episode_seed",
                        [seed, mode, episode],
                        episode_seed(seed, _mode(mode), episode),
                    )
                )

    for seed in (0, 42):
        for mode in ("train", "eval"):
            for epoch in (0, 3):
                for episode in (0, 1, 4):
                    cases.append(
                        _case(
                            "default_sampler",
                            [seed, mode, epoch, episode],
                            _params(Default()(seed, _mode(mode), epoch, episode)),
                        )
                    )

    for position, scale in ((None, None), ([0.25, -1.5, 2.0], [2.0, 0.5, 1.5])):
        for seed in (0, 42):
            for mode in ("train", "eval"):
                for episode in (0, 1, 3):
                    sampler = RandomRotation(position=position, scale=scale)
                    cases.append(
                        _case(
                            "random_rotation_sampler",
                            [position, scale, seed, mode, 0, episode],
                            _params(sampler(seed, _mode(mode), 0, episode)),
                        )
                    )

    predefined_configs = [
        {},
        {
            "positions": [[0.0, 1.5, 0.0], [0.5, 1.0, -0.25]],
            "rotations": [[0.0, 0.0, 0.0], [45.0, 0.0, 0.0], [90.0, 30.0, -15.0]],
            "scales": [[1.0, 1.0, 1.0], [2.0, 0.5, 1.5]],
        },
    ]
    for config in predefined_configs:
        for change_every_episode in (False, True):
            sampler = Predefined(
                positions=config.get("positions"),
                rotations=config.get("rotations"),
                scales=config.get("scales"),
                change_every_episode=change_every_episode,
            )
            for seed in (0, 42):
                for mode in ("train", "eval"):
                    for epoch, episode in ((0, 0), (1, 0), (0, 1), (2, 3)):
                        cases.append(
                            _case(
                                "predefined_sampler",
                                [
                                    config.get("positions"),
                                    config.get("rotations"),
                                    config.get("scales"),
                                    change_every_episode,
                                    seed,
                                    mode,
                                    epoch,
                                    episode,
                                ],
                                _params(sampler(seed, _mode(mode), epoch, episode)),
                            )
                        )

    fixture = {"cases": cases}
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(fixture, indent=2) + "\n")
    record(__file__, OUT)
    print(f"wrote {len(cases)} seed and sampler cases to {OUT.relative_to(Path(__file__).resolve().parents[1])}")


if __name__ == "__main__":
    main()
