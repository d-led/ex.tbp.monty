"""Record Monty's graph-matching utility answers on fixed inputs.

`frameworks/utils/graph_matching_utils.py` holds the small numerical rules a
learning module asks while matching: how many neighbours a graph can support,
which paths are duplicates, whether a pose's features lie in tolerance, how
evidence is scaled for voting, the distance from a hypothesis to its neighbours,
and the evidence-drop tests for leaving an object. The port translates Monty's
unit tests for these; this records the values Monty's implementation answers so
the port is compared with Monty rather than only with its own reading.

    .monty-oracle/bin/python scripts/record_monty_graph_matching_utils.py

Writes `test/fixtures/monty_graph_matching_utils.json`.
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
from tbp.monty.frameworks.utils import graph_matching_utils as gmu  # noqa: E402

OUT = (
    Path(__file__).resolve().parents[1]
    / "test"
    / "fixtures"
    / "monty_graph_matching_utils.json"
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
    if isinstance(value, np.integer):
        return int(value)
    if isinstance(value, np.bool_):
        return bool(value)
    if isinstance(value, dict):
        return {str(key): _jsonable(item) for key, item in value.items()}
    if isinstance(value, (list, tuple)):
        return [_jsonable(item) for item in value]
    return value


def _case(operation, args, expected):
    return {"operation": operation, "args": _jsonable(args), "expected": _jsonable(expected)}


def main():
    paths = [
        [[0.0, 0.0, 0.0], [1.0, 0.0, 0.0]],
        [[0.0, 0.0, 0.0], [1.0001, 0.0, 0.0]],
        [[0.0, 0.0, 0.0], [0.0, 1.0, 0.0]],
    ]
    predicted = np.array([[0.0, 0.0, 0.0], [1.0, 0.5, -0.5]])
    nearest = np.array(
        [
            [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0]],
            [[1.0, 0.5, 0.5], [2.0, 0.5, -0.5]],
        ]
    )
    normals = np.array([[0.0, 0.0, 1.0], [0.0, 1.0, 0.0]])
    evidences = {
        "mug": np.array([-0.5, 0.25, 2.0]),
        "bowl": np.array([-1.0, 0.0, 1.0]),
    }
    per_object = {
        "mug": np.array([-0.5, 0.0, 0.5]),
        "bowl": np.array([0.0, 1.0]),
    }
    history = [0.0, 1.0, 0.8, 0.5, 0.1]
    history_with_rise = [0.0, -1.0, -1.5, 0.2, -0.1, -0.4]

    cases = [
        _case("correct_k_n", [1, 2], gmu.get_correct_k_n(1, 2)),
        _case("correct_k_n", [2, 10], gmu.get_correct_k_n(2, 10)),
        _case("correct_k_n", [5, 5], gmu.get_correct_k_n(5, 5)),
        _case("unique_paths", [paths, 0.01], gmu.get_unique_paths(paths, 0.01)),
        _case(
            "unique_paths",
            [paths, 0.5],
            gmu.get_unique_paths(paths, 0.5),
        ),
        _case(
            "in_ranges",
            [[0.5, 355.0, -2.0], [[0.0, 1.0], [350.0, 10.0], [0.0, 5.0]]],
            gmu.is_in_ranges(np.array([0.5, 355.0, -2.0]), [(0.0, 1.0), (350.0, 10.0), (0.0, 5.0)]),
        ),
        _case(
            "in_ranges",
            [[0.5, 180.0], [[0.0, 1.0], [350.0, 10.0]]],
            gmu.is_in_ranges(np.array([0.5, 180.0]), [(0.0, 1.0), (350.0, 10.0)]),
        ),
        _case(
            "relevant_curvature",
            [{"principal_curvatures": [-0.3, 0.7]}],
            gmu.get_relevant_curvature({"principal_curvatures": [-0.3, 0.7]}),
        ),
        _case(
            "relevant_curvature",
            [{"principal_curvatures_log": [-1.2, 0.4]}],
            gmu.get_relevant_curvature({"principal_curvatures_log": [-1.2, 0.4]}),
        ),
        _case(
            "relevant_curvature",
            [{"mean_curvature": 0.25}],
            gmu.get_relevant_curvature({"mean_curvature": 0.25}),
        ),
        _case(
            "relevant_curvature",
            [{}],
            gmu.get_relevant_curvature({}),
        ),
        _case(
            "scaled_evidences",
            [evidences, False],
            gmu.get_scaled_evidences(evidences, per_object=False),
        ),
        _case(
            "scaled_evidences",
            [per_object, True],
            gmu.get_scaled_evidences(per_object, per_object=True),
        ),
        _case(
            "euclidean_distances",
            [predicted.tolist(), nearest.tolist()],
            gmu.euclidean_distances(predicted, nearest),
        ),
        _case(
            "custom_distances",
            [predicted.tolist(), nearest.tolist(), normals.tolist(), 0.25],
            gmu.custom_distances(predicted, nearest, normals, 0.25),
        ),
        _case(
            "exponential_kernel",
            [4, 3.0],
            gmu.create_exponential_kernel(4, 3.0),
        ),
        _case(
            "detect_new_object_exponential",
            [history, -1.0, 3],
            gmu.detect_new_object_exponential(history, detection_threshold=-1.0, decay_rate=3),
        ),
        _case(
            "detect_new_object_exponential",
            [history_with_rise, -0.5, 2],
            gmu.detect_new_object_exponential(
                history_with_rise, detection_threshold=-0.5, decay_rate=2
            ),
        ),
        _case(
            "detect_new_object_k_steps",
            [history_with_rise, -0.5, 2, True],
            gmu.detect_new_object_k_steps(
                history_with_rise,
                detection_threshold=-0.5,
                k=2,
                reset_at_positive_jump=True,
            ),
        ),
        _case(
            "detect_new_object_k_steps",
            [history, -0.5, 2, False],
            gmu.detect_new_object_k_steps(
                history, detection_threshold=-0.5, k=2, reset_at_positive_jump=False
            ),
        ),
        _case(
            "delta_evidence_values",
            [history_with_rise],
            gmu.process_delta_evidence_values(history_with_rise),
        ),
        _case(
            "find_step_on_new_object",
            [["mug", "mug", "bowl", "bowl", "bowl", "mug"], "mug", 3],
            gmu.find_step_on_new_object(
                np.array(["mug", "mug", "bowl", "bowl", "bowl", "mug"]),
                "mug",
                3,
            ),
        ),
        _case(
            "find_step_on_new_object",
            [["mug", "bowl", "mug"], "mug", 2],
            gmu.find_step_on_new_object(np.array(["mug", "bowl", "mug"]), "mug", 2),
        ),
    ]

    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps({"cases": cases}, indent=1) + "\n")
    print(f"wrote {OUT} ({len(cases)} cases)")
    record(__file__, OUT)


if __name__ == "__main__":
    main()
