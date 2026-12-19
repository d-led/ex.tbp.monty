"""Record Monty's edge detector on the patches its own tests use.

`EdgeDetector` is the image-side feature extractor: a patch of RGB and depth
becomes an edge angle, strength, coherence, and two verdicts — whether the edge
is geometric (a depth discontinuity) and whether it is strong and coherent
enough to call an edge at all. The port translates Monty's unit tests, but those
tests check the properties Monty asserts, not the numbers Monty's implementation
answers.

    .monty-oracle/bin/python scripts/record_monty_edge_detection.py

Writes `test/fixtures/monty_edge_detection.json`.

## What is recorded

Six 16x16 patches with their detector options:

  - a uniform grey patch, whose answer is "no edge";
  - a brightness edge at the right-hand border, rejected by the centre check;
  - a diagonal texture edge over flat depth, strong and coherent but not
    geometric;
  - the same edge over a depth step, which makes it geometric;
  - a vertical edge over flat depth;
  - the diagonal edge with a strength threshold above its strength.

The RGBA and depth patches are recorded too, so the port is fed exactly the
arrays Monty saw rather than a second rendering of the same generator.
"""

from __future__ import annotations

from dataclasses import asdict
import json
import math
import sys
from pathlib import Path

MONTY_SRC = Path(__file__).resolve().parents[2] / "monty-orig" / "src"
sys.path.insert(0, str(MONTY_SRC))

import numpy as np  # noqa: E402

from monty_provenance import record  # noqa: E402
from tbp.monty.frameworks.utils.edge_detection import EdgeDetector  # noqa: E402

OUT = (
    Path(__file__).resolve().parents[1]
    / "test"
    / "fixtures"
    / "monty_edge_detection.json"
)

SIZE = 16


def _jsonable(value):
    if isinstance(value, np.ndarray):
        return value.tolist()
    if isinstance(value, np.bool_):
        return bool(value)
    if isinstance(value, np.floating):
        return float(value)
    if isinstance(value, np.integer):
        return int(value)
    if isinstance(value, dict):
        return {key: _jsonable(item) for key, item in value.items()}
    if isinstance(value, (list, tuple)):
        return [_jsonable(item) for item in value]
    return value


def _flat_rgba(shade):
    return np.full((SIZE, SIZE, 4), [shade, shade, shade, 255], dtype=np.uint8)


def _angled_rgba(angle, foreground=(255, 255, 255), background=(0, 0, 0)):
    centre = (SIZE - 1) / 2
    rgba = np.zeros((SIZE, SIZE, 4), dtype=np.uint8)

    for row in range(SIZE):
        for column in range(SIZE):
            distance = (column - centre) * -math.sin(angle) + (row - centre) * math.cos(
                angle
            )
            shade = foreground if distance >= 0 else background
            rgba[row, column] = [*shade, 255]

    return rgba


def _angled_depth(angle, foreground=1.0, background=0.8):
    centre = (SIZE - 1) / 2
    depth = np.empty((SIZE, SIZE), dtype=np.float32)

    for row in range(SIZE):
        for column in range(SIZE):
            distance = (column - centre) * -math.sin(angle) + (row - centre) * math.cos(
                angle
            )
            depth[row, column] = foreground if distance >= 0 else background

    return depth


def _right_border_rgba():
    rgba = np.zeros((SIZE, SIZE, 4), dtype=np.uint8)
    rgba[:, SIZE - 4 :] = [255, 255, 255, 255]
    return rgba


def main():
    flat = np.ones((SIZE, SIZE), dtype=np.float32)
    diagonal = math.pi / 4
    vertical = math.pi / 2

    cases = [
        {
            "name": "a uniform patch has no edge",
            "detector": {},
            "rgba": _flat_rgba(128),
            "depth": flat,
        },
        {
            "name": "an edge at the right border is rejected by the centre check",
            "detector": {"radius": 8.0, "max_center_offset": 1},
            "rgba": _right_border_rgba(),
            "depth": flat,
        },
        {
            "name": "a diagonal brightness edge over flat depth is a texture edge",
            "detector": {},
            "rgba": _angled_rgba(diagonal),
            "depth": flat,
        },
        {
            "name": "a diagonal brightness edge over a depth step is geometric",
            "detector": {},
            "rgba": _angled_rgba(diagonal),
            "depth": _angled_depth(diagonal),
        },
        {
            "name": "a vertical brightness edge over flat depth",
            "detector": {},
            "rgba": _angled_rgba(vertical),
            "depth": flat,
        },
        {
            "name": "a diagonal edge below a raised strength threshold has no edge verdict",
            "detector": {"strength_threshold": 5.0},
            "rgba": _angled_rgba(diagonal),
            "depth": flat,
        },
    ]

    recorded = []
    for case in cases:
        detector = EdgeDetector(**case["detector"])
        observation = {"rgba": case["rgba"], "depth": case["depth"]}
        features = detector(observation)
        recorded.append(
            {
                "name": case["name"],
                "detector": case["detector"],
                "rgba": _jsonable(case["rgba"]),
                "depth": _jsonable(case["depth"]),
                "expected": _jsonable(asdict(features)),
            }
        )

    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps({"cases": recorded}, indent=1) + "\n")
    print(f"wrote {OUT} ({len(recorded)} cases)")
    record(__file__, OUT)


if __name__ == "__main__":
    main()
