"""Record Monty's spatial arithmetic on fixed inputs.

`frameworks/utils/spatial_arithmetics.py` is the geometry both learning modules
and motor policies build on: unit vectors, tangent-plane projections, signed
angles, orthonormal frames and pose rotations. The port translates Monty's unit
tests and has its own tests, but those assert properties; this records what
Monty's implementation itself answers so the port can be compared number for
number.

    .monty-oracle/bin/python scripts/record_monty_spatial_arithmetics.py

Writes `test/fixtures/monty_spatial_arithmetics.json`.

## What is recorded

Fixed inputs for the pure numeric helpers: normalization, projection, parallel
test, the three angle forms, orthonormality, frame alignment, the right-hand
angle, singularity, planar direction sampling, and rotating pose-vector sets.
The `get_angle_beefed_up` undefined cases are recorded as `"infinity"`, which is
the port's `:infinity` (`docs/monty-differences.md` §2).
"""

from __future__ import annotations

import json
import math
import sys
from pathlib import Path

MONTY_SRC = Path(__file__).resolve().parents[2] / "monty-orig" / "src"
sys.path.insert(0, str(MONTY_SRC))

import numpy as np  # noqa: E402

from monty_provenance import record  # noqa: E402
from tbp.monty.frameworks.utils import spatial_arithmetics as spa  # noqa: E402
from tbp.monty.geometry import Rotation  # noqa: E402

OUT = (
    Path(__file__).resolve().parents[1]
    / "test"
    / "fixtures"
    / "monty_spatial_arithmetics.json"
)


def _jsonable(value):
    if value is None:
        return None
    if isinstance(value, np.ndarray):
        return _jsonable(value.tolist())
    if isinstance(value, (np.floating, float)):
        if math.isinf(float(value)):
            return "infinity"
        return float(value)
    if isinstance(value, np.bool_):
        return bool(value)
    if isinstance(value, (np.integer, int)):
        return int(value)
    if isinstance(value, (list, tuple)):
        return [_jsonable(item) for item in value]
    if hasattr(value, "as_quat"):
        return _jsonable(value.as_quat())
    return value


def _case(operation, args, expected):
    return {"operation": operation, "args": args, "expected": _jsonable(expected)}


def main():
    identity = np.eye(3)
    quarter_turn = Rotation.from_euler("xyz", [0.0, 0.0, 90.0], degrees=True).as_matrix()
    half_turn_x = Rotation.from_euler("xyz", [180.0, 0.0, 0.0], degrees=True).as_matrix()
    frame = np.array([[0.0, 0.0, 1.0], [1.0, 0.0, 0.0], [0.0, 1.0, 0.0]])
    other_frame = np.array([[1.0, 0.0, 0.0], [0.0, 0.0, 1.0], [0.0, -1.0, 0.0]])
    mirrored = np.array([[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, -1.0]])

    cases = [
        _case("normalize", [[3.0, 4.0, 0.0]], spa.normalize([3.0, 4.0, 0.0])),
        _case("normalize", [[-1.0, -2.0, 2.0]], spa.normalize([-1.0, -2.0, 2.0])),
        _case(
            "project_onto_tangent_plane",
            [[1.0, 2.0, 3.0], [0.0, 0.0, 2.0]],
            spa.project_onto_tangent_plane([1.0, 2.0, 3.0], [0.0, 0.0, 2.0]),
        ),
        _case("is_parallel", [[1.0, 0.0, 0.0], [-1.0, 0.0, 0.0]], spa.is_parallel([1.0, 0.0, 0.0], [-1.0, 0.0, 0.0])),
        _case("is_parallel", [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0]], spa.is_parallel([1.0, 0.0, 0.0], [0.0, 1.0, 0.0])),
        _case("get_angle", [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0]], spa.get_angle([1.0, 0.0, 0.0], [0.0, 1.0, 0.0])),
        _case("get_angle", [[1.0, 0.0, 0.0], [1.0, 0.0, 0.0]], spa.get_angle([1.0, 0.0, 0.0], [1.0, 0.0, 0.0])),
        _case(
            "get_angle_beefed_up",
            [[2.0, 0.0, 0.0], [0.0, 3.0, 0.0]],
            spa.get_angle_beefed_up([2.0, 0.0, 0.0], [0.0, 3.0, 0.0]),
        ),
        _case(
            "get_angle_beefed_up",
            [[0.0, 0.0, 0.0], [1.0, 0.0, 0.0]],
            spa.get_angle_beefed_up([0.0, 0.0, 0.0], [1.0, 0.0, 0.0]),
        ),
        _case(
            "get_angle_beefed_up",
            [None, [1.0, 0.0, 0.0]],
            spa.get_angle_beefed_up(None, [1.0, 0.0, 0.0]),
        ),
        _case(
            "get_angles_for_all_hypotheses",
            [
                [[[1.0, 0.0, 0.0], [0.0, 1.0, 0.0]], [[0.0, 0.0, 1.0], [0.0, 1.0, 0.0]]],
                [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0]],
            ],
            spa.get_angles_for_all_hypotheses(
                np.array(
                    [
                        [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0]],
                        [[0.0, 0.0, 1.0], [0.0, 1.0, 0.0]],
                    ]
                ),
                np.array([[1.0, 0.0, 0.0], [0.0, 1.0, 0.0]]),
            ),
        ),
        _case(
            "get_angle_between",
            [[1.0, 2.0, 0.0], [0.0, 3.0, 0.0]],
            spa.get_angle_between(np.array([1.0, 2.0, 0.0]), np.array([0.0, 3.0, 0.0])),
        ),
        _case(
            "get_angle_between",
            [[0.0, 0.0, 0.0], [1.0, 0.0, 0.0]],
            spa.get_angle_between(np.array([0.0, 0.0, 0.0]), np.array([1.0, 0.0, 0.0])),
        ),
        _case("check_orthonormal", [identity.tolist()], spa.check_orthonormal(identity)),
        _case("check_orthonormal", [frame.tolist()], spa.check_orthonormal(frame)),
        _case(
            "check_orthonormal",
            [[[1.0, 0.0, 0.0], [0.0, 0.9, 0.0], [0.0, 0.0, 1.0]]],
            spa.check_orthonormal(np.array([[1.0, 0.0, 0.0], [0.0, 0.9, 0.0], [0.0, 0.0, 1.0]])),
        ),
        _case(
            "align_orthonormal_vectors_as_matrix",
            [identity.tolist(), quarter_turn.tolist()],
            spa.align_orthonormal_vectors(identity, quarter_turn, as_scipy=False)[0],
        ),
        _case(
            "align_orthonormal_vectors_as_matrix",
            [frame.tolist(), other_frame.tolist()],
            spa.align_orthonormal_vectors(frame, other_frame, as_scipy=False)[0],
        ),
        _case(
            "align_orthonormal_vectors_as_matrix",
            [identity.tolist(), mirrored.tolist()],
            spa.align_orthonormal_vectors(identity, mirrored, as_scipy=False)[0],
        ),
        _case(
            "align_multiple_orthonormal_vectors_as_matrices",
            [[frame.tolist(), identity.tolist()], other_frame.tolist()],
            spa.align_multiple_orthonormal_vectors(
                np.array([frame, identity]), other_frame, as_scipy=False
            ),
        ),
        _case(
            "get_right_hand_angle",
            [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]],
            spa.get_right_hand_angle([1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]),
        ),
        _case(
            "get_right_hand_angle",
            [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, -1.0]],
            spa.get_right_hand_angle([1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, -1.0]),
        ),
        _case("non_singular_mat", [identity.tolist()], spa.non_singular_mat(identity)),
        _case(
            "non_singular_mat",
            [[[1.0, 0.0, 0.0], [1.0, 0.0, 0.0], [0.0, 0.0, 1.0]]],
            spa.non_singular_mat(np.array([[1.0, 0.0, 0.0], [1.0, 0.0, 0.0], [0.0, 0.0, 1.0]])),
        ),
        _case(
            "get_more_directions_in_plane",
            [frame.tolist(), 4],
            spa.get_more_directions_in_plane(frame, 4),
        ),
    ]

    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps({"cases": cases}, indent=1) + "\n")
    print(f"wrote {OUT} ({len(cases)} cases)")
    record(__file__, OUT)


if __name__ == "__main__":
    main()
