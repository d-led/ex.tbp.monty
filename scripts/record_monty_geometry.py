"""Record Monty's geometry and rotation answers on fixed inputs.

`tbp.monty.geometry` holds the quaternion-order conversions and the `Rotation`
wrapper Monty uses everywhere: Euler angles, quaternions, matrices, applying a
rotation, composing and inverting it, its angle, the weighted mean and the
alignment of two vector sets. The port has translation tests for some cases;
this records Monty's own answers so the port can be compared number for number.

    .monty-oracle/bin/python scripts/record_monty_geometry.py

Writes `test/fixtures/monty_geometry.json`.

## What is recorded

Fixed conversions and rotations: scalar-order swaps, `from_euler("xyz", ...,
degrees=True)` and its matrix, quaternion and Euler answers, quaternions and
matrices back to rotation, applying a rotation to one and to several vectors,
inversion, composition, magnitude, weighted mean, vector alignment and
approximate equality. For `mean` and `align_vectors`, a quaternion and its
negative are the same rotation, so the matrix is the compared answer and the
quaternion sign is not recorded.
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
from tbp.monty.geometry import Rotation, to_scalar_first, to_scalar_last  # noqa: E402

OUT = (
    Path(__file__).resolve().parents[1]
    / "test"
    / "fixtures"
    / "monty_geometry.json"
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


def _from_euler(angles):
    return Rotation.from_euler("xyz", angles, degrees=True)


def _rotation_answers(rotation):
    return {
        "quaternion": rotation.as_quat(),
        "matrix": rotation.as_matrix(),
        "euler_degrees": rotation.as_euler("xyz", degrees=True),
    }


def _matrix_answer(rotation):
    return {"matrix": rotation.as_matrix()}


def _case(operation, args, expected):
    return {"operation": operation, "args": _jsonable(args), "expected": _jsonable(expected)}


def main():
    angles_cases = [
        [0.0, 0.0, 0.0],
        [0.0, 0.0, 90.0],
        [45.0, 30.0, -15.0],
        [120.0, -40.0, 15.0],
        [-30.0, 20.0, 150.0],
    ]
    quaternion_cases = [
        [1.0, 0.0, 0.0, 0.0],
        [math.sqrt(0.5), 0.0, 0.0, math.sqrt(0.5)],
        [0.5, 0.5, 0.5, 0.5],
        [2.0, 0.0, 0.0, 0.0],
    ]

    cases = [
        _case("to_scalar_first", [[1.0, 2.0, 3.0, 0.0]], to_scalar_first([1.0, 2.0, 3.0, 0.0])),
        _case(
            "to_scalar_first",
            [[[1.0, 2.0, 3.0, 0.0], [0.0, 4.0, 5.0, 6.0]]],
            to_scalar_first([[1.0, 2.0, 3.0, 0.0], [0.0, 4.0, 5.0, 6.0]]),
        ),
        _case("to_scalar_last", [[0.0, 1.0, 2.0, 3.0]], to_scalar_last([0.0, 1.0, 2.0, 3.0])),
        _case(
            "to_scalar_last",
            [[[0.0, 1.0, 2.0, 3.0], [4.0, 5.0, 6.0, 7.0]]],
            to_scalar_last([[0.0, 1.0, 2.0, 3.0], [4.0, 5.0, 6.0, 7.0]]),
        ),
        _case("identity", [], _rotation_answers(Rotation.identity())),
    ]

    for angles in angles_cases:
        rotation = _from_euler(angles)
        cases.append(_case("from_euler_xyz_degrees", [angles], _rotation_answers(rotation)))
        cases.append(_case("from_euler_matrix", [angles], _matrix_answer(rotation)))
        cases.append(_case("magnitude", [angles], rotation.magnitude()))
        cases.append(_case("invert", [angles], _rotation_answers(rotation.inv())))
        cases.append(_case("apply_vector", [angles, [1.0, 2.0, 3.0]], rotation.apply([1.0, 2.0, 3.0])))
        cases.append(
            _case(
                "apply_vectors",
                [angles, [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]]],
                rotation.apply([[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]]),
            )
        )
        cases.append(
            _case(
                "apply_inverse",
                [angles, [1.0, 2.0, 3.0]],
                rotation.inv().apply([1.0, 2.0, 3.0]),
            )
        )
        cases.append(
            _case(
                "from_matrix",
                [rotation.as_matrix().tolist()],
                _rotation_answers(Rotation.from_matrix(rotation.as_matrix())),
            )
        )

    for quaternion in quaternion_cases:
        rotation = Rotation.from_quat(quaternion)
        cases.append(_case("from_quaternion", [quaternion], _rotation_answers(rotation)))

    for left in angles_cases[:3]:
        for right in angles_cases[1:4]:
            cases.append(
                _case(
                    "multiply",
                    [left, right],
                    _rotation_answers(_from_euler(left) * _from_euler(right)),
                )
            )
            cases.append(
                _case(
                    "approx_equal",
                    [left, right, 1.0e-6],
                    _from_euler(left).approx_equal(_from_euler(right), tol=1.0e-6),
                )
            )

    for angles in angles_cases[:3]:
        cases.append(
            _case(
                "approx_equal_same",
                [angles, angles, 1.0e-6],
                _from_euler(angles).approx_equal(_from_euler(angles), tol=1.0e-6),
            )
        )

    mean_angles = [[0.0, 0.0, 0.0], [0.0, 0.0, 90.0], [45.0, 30.0, -15.0]]
    mean_rotations = [_from_euler(angles) for angles in mean_angles]
    cases.append(
        _case(
            "mean",
            [mean_angles, None],
            _matrix_answer(Rotation.concatenate(mean_rotations).mean()),
        )
    )
    cases.append(
        _case(
            "mean",
            [mean_angles, [1.0, 3.0, 2.0]],
            _matrix_answer(Rotation.concatenate(mean_rotations).mean(np.array([1.0, 3.0, 2.0]))),
        )
    )

    align_a = [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]]
    align_b = [[0.0, 1.0, 0.0], [-1.0, 0.0, 0.0], [0.0, 0.0, 1.0]]
    for weights in (None, [1.0, 2.0, 3.0]):
        rotation, rssd = Rotation.align_vectors(
            np.array(align_a),
            np.array(align_b),
            None if weights is None else np.array(weights),
        )
        cases.append(
            _case(
                "align_vectors",
                [align_a, align_b, weights],
                {"matrix": rotation.as_matrix(), "rssd": rssd},
            )
        )

    fixture = {"cases": cases}
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(fixture, indent=2) + "\n")
    record(__file__, OUT)
    print(f"wrote {len(cases)} geometry cases to {OUT.relative_to(Path(__file__).resolve().parents[1])}")


if __name__ == "__main__":
    main()
