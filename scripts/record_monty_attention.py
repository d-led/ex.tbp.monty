"""Record Monty's attention primitives on fixed inputs.

`tbp.monty.attention` is the sparse voxel grid and the rules around it: which
voxel a point belongs to, how a linear decay moves weights toward zero, how two
grids merge, which goals a hard filter keeps, and how weights pool. The port has
translated property tests for these, but those state properties; this records
what Monty's own implementation answers so the port can be compared number for
number.

    ../monty-orig/.venv-oracle/bin/python scripts/record_monty_attention.py

Monty's attention package imports pandas for its `VoxelGrid` and, through
`BufferEncoder`, torch; `.venv-oracle` has both, or `.monty-oracle` built with
`WITH_TORCH=1` after `setup_monty_oracle.sh` installs pandas.

Writes `test/fixtures/monty_attention.json`.

## What is recorded

Fixed grids, points, decay rates, merges, goals and weight lists. A grid is
written in the port's stable order — voxels sorted, weights aligned to them —
which is how `VoxelGrid.encode/1` and `voxelize_and_bin_points/3` present the
port's map-backed grid. A missing voxel weight is Monty's NaN, spelled `null`;
`voxelize_and_bin_points` keeps point order, because its rows are zipped back to
the points.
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
from tbp.monty.attention.decay import LinearWeightDecay, NoopDecay  # noqa: E402
from tbp.monty.attention.goal_filter import HardGoalFilter, NoopGoalFilter  # noqa: E402
from tbp.monty.attention.merge import Union  # noqa: E402
from tbp.monty.attention.voxel_grid import (  # noqa: E402
    VoxelGrid,
    encode_voxel_grid,
    voxelize_and_bin_points,
    voxelize_points,
)
from tbp.monty.attention.weight_pooler import negative_priority_max_pool  # noqa: E402
from tbp.monty.cmp import Goal  # noqa: E402

OUT = (
    Path(__file__).resolve().parents[1]
    / "test"
    / "fixtures"
    / "monty_attention.json"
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


def _grid_spec(voxel_size, voxels, weights):
    return [
        float(voxel_size),
        [[int(coordinate) for coordinate in voxel] for voxel in voxels],
        [float(weight) for weight in weights],
    ]


def _grid(voxel_size, voxels, weights):
    return VoxelGrid(
        float(voxel_size),
        [tuple(int(c) for c in voxel) for voxel in voxels],
        np.array(weights, dtype=float),
    )


def _grid_answer(grid):
    encoded = encode_voxel_grid(grid)
    rows = sorted(
        zip(encoded["voxels"].tolist(), encoded["weight"].tolist()),
        key=lambda row: tuple(row[0]),
    )
    return {
        "voxel_size": float(encoded["voxel_size"]),
        "voxels": [[int(c) for c in voxel] for voxel, _weight in rows],
        "weight": [float(weight) for _voxel, weight in rows],
    }


def _goal(identifier, location=None):
    return Goal(
        location=None if location is None else np.array(location, dtype=float),
        morphological_features=None,
        non_morphological_features=None,
        confidence=1.0,
        pass_message=True,
        sender_id=identifier,
        sender_type="GSG",
        process_features_in_lm=False,
        goal_tolerances=None,
    )


def _goal_spec(identifier, location=None):
    return {
        "id": identifier,
        "location": None if location is None else [float(x) for x in location],
    }


def _case(operation, args, expected):
    return {"operation": operation, "args": args, "expected": _jsonable(expected)}


def main():
    grid = _grid(0.5, [[0, 0, 0], [-1, 2, 0], [3, -2, 1]], [0.25, -0.5, 2.0])
    points = [
        [0.1, 0.1, 0.1],
        [0.5, 0.0, 0.0],
        [-0.1, 1.2, 0.25],
        [2.0, -0.75, 0.75],
    ]

    points_5 = [
        [0.0, 0.0, 0.0],
        [0.5, 0.0, 0.0],
        [-0.0001, 0.0, 0.0],
        [1.49, -2.51, 0.25],
        [-0.5, 0.499, 0.999],
    ]
    points_1 = [[0.0, -1.0, 2.0], [0.999, -1.001, 3.0], [-0.5, -0.5, -0.5]]
    bin_points = [[0.0, 0.0, 0.0], [0.5, 0.0, 0.0], [-0.1, 1.2, 0.25], [1.0, -0.75, 0.75]]
    bin_weights = [1.5, -2.0, 0.0, 3.25]
    binned = voxelize_and_bin_points(
        0.5, np.array(bin_points), np.array(bin_weights)
    )

    cases = [
        _case(
            "voxelize_points",
            [0.5, points_5],
            voxelize_points(0.5, np.array(points_5)),
        ),
        _case(
            "voxelize_points",
            [1.0, points_1],
            voxelize_points(1.0, np.array(points_1)),
        ),
        _case(
            "voxelize_and_bin_points",
            [0.5, bin_points, bin_weights],
            [
                [list(voxel), float(weight)]
                for voxel, weight in zip(binned["voxel"], binned["weight"])
            ],
        ),
        _case(
            "weights_at_points_default",
            [_grid_spec(0.5, [[0, 0, 0], [-1, 2, 0], [3, -2, 1]], [0.25, -0.5, 2.0]), points],
            grid.weights_at_points(np.array(points)),
        ),
        _case(
            "weights_at_points_fill",
            [_grid_spec(0.5, [[0, 0, 0], [-1, 2, 0], [3, -2, 1]], [0.25, -0.5, 2.0]), points, -9.5],
            grid.weights_at_points(np.array(points), fill_value=-9.5),
        ),
        _case(
            "encode_grid",
            [_grid_spec(0.5, [[0, 0, 0], [-1, 2, 0], [3, -2, 1]], [0.25, -0.5, 2.0])],
            _grid_answer(grid),
        ),
        _case("empty_grid", [0.25], _grid_answer(VoxelGrid.empty(0.25))),
    ]

    decay_voxels = [[0, 0, 0], [1, 0, 0], [2, 0, 0], [0, 1, 0], [0, 2, 0], [0, 0, 1], [1, 1, 1]]
    decay_weights = [-1.0, -0.25, -0.1, 0.0, 0.1, 0.25, 0.75]
    for rate in (0.25, 0.0, 10.0):
        decayed = _grid(0.5, decay_voxels, decay_weights)
        LinearWeightDecay(rate)(decayed)
        cases.append(
            _case(
                "linear_weight_decay",
                [rate, _grid_spec(0.5, decay_voxels, decay_weights)],
                _grid_answer(decayed),
            )
        )

    empty_decayed = VoxelGrid.empty(0.5)
    LinearWeightDecay(0.25)(empty_decayed)
    cases.append(
        _case("linear_weight_decay", [0.25, _grid_spec(0.5, [], [])], _grid_answer(empty_decayed))
    )

    noop_grid = _grid(0.5, [[0, 0, 0], [1, 0, 0], [0, 1, 0]], [0.5, -0.25, 0.0])
    NoopDecay()(noop_grid)
    cases.append(
        _case(
            "noop_decay",
            [_grid_spec(0.5, [[0, 0, 0], [1, 0, 0], [0, 1, 0]], [0.5, -0.25, 0.0])],
            _grid_answer(noop_grid),
        )
    )

    merged = Union()(
        _grid(0.5, [[0, 0, 0], [1, 0, 0], [0, 1, 0]], [0.5, 0.25, -0.5]),
        _grid(0.5, [[1, 0, 0], [2, 0, 0], [0, 1, 0]], [-0.75, 1.5, 0.125]),
    )
    cases.append(
        _case(
            "union_merge",
            [
                _grid_spec(0.5, [[0, 0, 0], [1, 0, 0], [0, 1, 0]], [0.5, 0.25, -0.5]),
                _grid_spec(0.5, [[1, 0, 0], [2, 0, 0], [0, 1, 0]], [-0.75, 1.5, 0.125]),
            ],
            _grid_answer(merged),
        )
    )

    def goal_case(operation, filter_impl, grid_spec, specs):
        goals = [_goal(spec["id"], spec["location"]) for spec in specs]
        active_grid = _grid(*grid_spec) if grid_spec is not None else VoxelGrid.empty(1.0)
        kept = filter_impl(active_grid, goals)
        cases.append(
            _case(
                operation,
                [None if grid_spec is None else _grid_spec(*grid_spec), specs],
                [goal.sender_id for goal in kept],
            )
        )

    goal_case(
        "hard_goal_filter",
        HardGoalFilter(),
        [0.5, [[0, 0, 0], [1, 0, 0]], [-0.5, -1.0]],
        [
            _goal_spec("goal-neg-0", [0.25, 0.25, 0.25]),
            _goal_spec("goal-neg-1", [0.75, 0.25, 0.25]),
            _goal_spec("goal-outside", [4.25, 4.25, 4.25]),
            _goal_spec("goal-anywhere"),
        ],
    )
    goal_case(
        "hard_goal_filter",
        HardGoalFilter(),
        [0.5, [[0, 0, 0], [1, 0, 0], [0, 1, 0]], [0.75, -0.25, 0.0]],
        [
            _goal_spec("goal-positive", [0.25, 0.25, 0.25]),
            _goal_spec("goal-negative", [0.75, 0.25, 0.25]),
            _goal_spec("goal-zero", [0.25, 0.75, 0.25]),
            _goal_spec("goal-outside", [4.25, 4.25, 4.25]),
            _goal_spec("goal-anywhere"),
        ],
    )
    goal_case(
        "hard_goal_filter",
        HardGoalFilter(),
        [1.0, [], []],
        [_goal_spec("goal-empty-grid", [0.5, 0.5, 0.5]), _goal_spec("goal-anywhere")],
    )
    goal_case(
        "hard_goal_filter",
        HardGoalFilter(),
        [1.0, [[0, 0, 0]], [1.0]],
        [],
    )
    goal_case(
        "hard_goal_filter",
        HardGoalFilter(),
        [1.0, [[0, 0, 0]], [1.0]],
        [_goal_spec("goal-anywhere"), _goal_spec("goal-anywhere-2")],
    )
    goal_case(
        "noop_goal_filter",
        NoopGoalFilter(),
        [0.5, [[0, 0, 0]], [-0.5]],
        [
            _goal_spec("goal-located", [0.25, 0.25, 0.25]),
            _goal_spec("goal-anywhere"),
        ],
    )

    for values in ([0.1, 0.5, 0.25], [0.1, -0.2, 0.3], [-1.0, -2.0], [0.0]):
        cases.append(
            _case(
                "negative_priority_max_pool",
                [list(values)],
                negative_priority_max_pool(values),
            )
        )

    fixture = {"cases": cases}
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(fixture, indent=2) + "\n")
    record(__file__, OUT)
    print(f"wrote {len(cases)} attention cases to {OUT.relative_to(Path(__file__).resolve().parents[1])}")


if __name__ == "__main__":
    main()
