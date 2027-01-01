"""Record Monty's own curvature and normal fit for a set of sensor patches.

`frameworks/utils/sensor_processing.py::principal_curvatures` fits a quadric to
the on-object points of a patch and answers the two curvatures at the centre and
their directions; `surface_normal_total_least_squares` fits the plane the same
patch lies near. The port reimplements both — in Elixir and in the matcher's
Rust kernel — so this records Monty's answers to the same patches, and
`test/monty/frameworks/utils/sensor_processing_monty_fixture_test.exs` holds
both port paths to them.

The patches are generated here rather than recorded, so the fixture is Monty's
answers and the inputs it was asked about, nothing else. Shapes whose principal
directions are the tangent frame's axes are recorded beside tilted, noisy and
holed ones: the axes of the frame are where the two implementations can part
company without either being wrong about the surface.

    PYTHONPATH=../monty-orig/src ../monty-orig/.venv-oracle/bin/python \\
        scripts/record_monty_sensor_processing.py

Writes `test/fixtures/monty_sensor_processing.json`.
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

MONTY_SRC = Path(__file__).resolve().parents[2] / "monty-orig" / "src"
sys.path.insert(0, str(MONTY_SRC))

import numpy as np  # noqa: E402

from monty_provenance import record  # noqa: E402
from tbp.monty.frameworks.utils.sensor_processing import (  # noqa: E402
    principal_curvatures,
    surface_normal_total_least_squares,
)

OUT = (
    Path(__file__).resolve().parents[1]
    / "test"
    / "fixtures"
    / "monty_sensor_processing.json"
)

# One random stream for the whole recording, so the fixture is the same every
# time it is taken from the same Monty commit.
RNG = np.random.default_rng(20270101)


def rotation(axis, angle):
    """A rotation matrix about `axis` by `angle` radians (Rodrigues)."""
    axis = np.asarray(axis, dtype=np.float64)
    x, y, z = axis / np.linalg.norm(axis)
    c, s = np.cos(angle), np.sin(angle)
    one = 1.0 - c
    return np.array(
        [
            [c + x * x * one, x * y * one - z * s, x * z * one + y * s],
            [y * x * one + z * s, c + y * y * one, y * z * one - x * s],
            [z * x * one - y * s, z * y * one + x * s, c + z * z * one],
        ]
    )


def paraboloid(
    width, curvature_x, curvature_y, tilt=None, noise=0.0, hole=0.0, on_object=None
):
    """A `width` x `width` patch of z = 0.5 - kx x^2 - ky y^2, row-major."""
    centre = width // 2
    rows = []
    for row in range(width):
        for column in range(width):
            x = (column - centre) * 0.002
            y = (row - centre) * 0.002
            z = 0.5 - curvature_x * x * x - curvature_y * y * y
            mask = 1.0 if on_object is None or on_object(row, column) else 0.0
            if hole and (row, column) != (centre, centre) and RNG.random() < hole:
                mask = 0.0
            if noise:
                z += RNG.normal(0.0, noise)
            point = np.array([x, y, z, mask])
            if tilt is not None:
                point[:3] = tilt @ point[:3]
            rows.append(point)
    return np.array(rows, dtype=np.float64)


def centre_of(width):
    return width * width // 2 + width // 2


def sign_check(curvatures, aligned):
    """How much the direction's sign is the fit's to decide.

    `"none"` when the two curvatures are equal (an umbilical point has no
    principal directions), `"axis"` when the patch's quadric is aligned with
    the fitted frame so its cross term is zero and its sign is rounding noise,
    `"sign"` otherwise.
    """
    if curvatures is None:
        return "none"
    if abs(curvatures.pc1_curvature - curvatures.pc2_curvature) < 1e-9 * max(
        1.0, abs(curvatures.pc1_curvature)
    ):
        return "none"
    return "axis" if aligned else "sign"


def case(name, aligned, patch, center_index, normal, **options):
    normal = np.asarray(normal, dtype=np.float64)
    fitted = principal_curvatures(patch, center_index, normal, **options)
    plane = surface_normal_total_least_squares(patch, center_index, normal)
    return {
        "name": name,
        "width": int(round(np.sqrt(patch.shape[0]))),
        "centre": int(center_index),
        "patch": patch.tolist(),
        "normal": normal.tolist(),
        "options": options,
        "sign_check": sign_check(fitted, aligned),
        "curvatures": None
        if fitted is None
        else {
            "pc1": float(fitted.pc1_curvature),
            "pc2": float(fitted.pc2_curvature),
            "pc1_direction": fitted.pc1_direction.tolist(),
            "pc2_direction": fitted.pc2_direction.tolist(),
        },
        "surface_normal": None if plane is None else plane.tolist(),
    }


def main():
    cases = []

    width = 41
    centre = centre_of(width)

    cases.append(
        case("bowl", True, paraboloid(width, 0.4, 1.3), centre, [0.0, 0.0, 1.0])
    )
    cases.append(
        case(
            "bowl unweighted",
            True,
            paraboloid(width, 0.4, 1.3),
            centre,
            [0.0, 0.0, 1.0],
            weighted=False,
        )
    )

    tilt = rotation([1.0, 2.0, 0.5], 0.6)
    cases.append(
        case(
            "tilted bowl",
            False,
            paraboloid(width, 0.4, 1.3, tilt=tilt),
            centre,
            tilt @ np.array([0.0, 0.0, 1.0]),
        )
    )
    cases.append(
        case(
            "holey bowl",
            False,
            paraboloid(width, 0.4, 1.3, noise=1e-5, hole=0.05),
            centre,
            [0.0, 0.0, 1.0],
        )
    )

    width = 21
    centre = centre_of(width)

    cases.append(
        case("sphere", True, paraboloid(width, 0.6, 0.6), centre, [0.0, 0.0, 1.0])
    )
    cases.append(
        case("saddle", True, paraboloid(width, 0.4, -1.3), centre, [0.0, 0.0, 1.0])
    )
    cases.append(
        case("flat", True, paraboloid(width, 0.0, 0.0), centre, [0.0, 0.0, 1.0])
    )

    # A bowl whose patch is coarser than any shape above, and whose normal faces
    # away from the sensor: the bowl the port's own sign test is written on.
    xs = -0.01 + np.arange(5) * 0.005
    small = np.array(
        [[x, y, 0.5 * (x * x + 2.0 * y * y), 1.0] for y in xs for x in xs],
        dtype=np.float64,
    )
    cases.append(
        case("sign bowl", True, small, 12, [0.0, 0.0, -1.0], weighted=False)
    )

    # Two patches Monty answers with nothing at all: the middle pixel off the
    # object, and too few pixels on it to pin six coefficients down.
    cases.append(
        case(
            "centre off the object",
            True,
            paraboloid(
                width, 0.4, 1.3, on_object=lambda row, column: row < 4 and column < 4
            ),
            centre,
            [0.0, 0.0, 1.0],
        )
    )
    cases.append(
        case(
            "three pixels on the object",
            True,
            paraboloid(
                width,
                0.4,
                1.3,
                on_object=lambda row, column: row == centre and column in (0, 1, centre),
            ),
            centre,
            [0.0, 0.0, 1.0],
        )
    )

    # Random bowls and saddles, weighted and not: the population the port has to
    # agree with, not only the shapes a test names.
    for index in range(6):
        k1 = RNG.uniform(-2.0, 2.0)
        k2 = RNG.uniform(-2.0, 2.0)
        patch = paraboloid(
            width, k1, k2, noise=RNG.uniform(0.0, 2e-5), hole=RNG.uniform(0.0, 0.1)
        )
        cases.append(
            case(
                f"random {index}",
                False,
                patch,
                centre,
                [0.0, 0.0, 1.0],
                weighted=bool(index % 2 == 0),
            )
        )

    # The local plane Monty's sensor would hand over: its own total-least-squares
    # normal on a tilted bowl, so the fit is asked with a normal it did not start
    # from.
    for index in range(4):
        k1 = RNG.uniform(0.1, 1.5)
        k2 = RNG.uniform(0.1, 1.5)
        tilt = rotation(RNG.normal(size=3), RNG.uniform(0.0, 1.0))
        patch = paraboloid(width, k1, k2, tilt=tilt, noise=RNG.uniform(0.0, 1e-5))
        true_normal = tilt @ np.array([0.0, 0.0, 1.0])
        fitted = surface_normal_total_least_squares(patch, centre, true_normal)
        cases.append(case(f"fitted normal {index}", False, patch, centre, fitted))

    fixture = {"cases": cases}
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(fixture, separators=(",", ":")) + "\n")
    record(__file__, OUT)
    print(f"wrote {len(cases)} sensor processing cases to {OUT.name}")


if __name__ == "__main__":
    main()
