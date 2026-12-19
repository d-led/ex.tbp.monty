"""Record Monty's `FeatureAtLocationBuffer` answers on fixed percepts.

`frameworks/models/buffer.py` is where a learning module keeps its episode:
locations, per-channel features with step alignment, displacements and the
object flag. The port translates Monty's property tests; this records what
Monty's own implementation answers for three steps with two sensor channels
and one learning-module channel, including a channel that goes silent and a
last step off the object.

    ../monty-orig/.venv-oracle/bin/python scripts/record_monty_buffer.py

Monty's buffer imports torch through `BufferEncoder`, so this runs in the
oracle environment that has it (or `.monty-oracle` built with
`WITH_TORCH=1`).

Writes `test/fixtures/monty_buffer.json`.

## What is recorded

The step percepts themselves (`percepts`) plus fixed reads: size, location,
on-object locations and flags, displacement, both pose readings (one of them
from a channel that stopped sending), `get_all_features_on_object` with NaN
padding, `at/2` at step 0 (all channels present), and the statistics getters
after two updates.
A missing feature value is Monty's NaN, spelled `null`, which is the port's
`nil`; dimensions and object flags are exact and numbers compare to `1e-12`.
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
from tbp.monty.cmp import Message  # noqa: E402
from tbp.monty.frameworks.models.buffer import FeatureAtLocationBuffer  # noqa: E402
from tbp.monty.geometry import SurfacePoseVectors  # noqa: E402

OUT = (
    Path(__file__).resolve().parents[1]
    / "test"
    / "fixtures"
    / "monty_buffer.json"
)

POSE_A = [[0.0, 0.0, 1.0], [1.0, 0.0, 0.0], [0.0, 1.0, 0.0]]
POSE_B = [[1.0, 0.0, 0.0], [0.0, 0.0, 1.0], [0.0, -1.0, 0.0]]
POSE_C = [[0.0, 0.0, -1.0], [0.0, 1.0, 0.0], [1.0, 0.0, 0.0]]
POSE_A2 = [[0.0, 0.0, 1.0], [0.0, 1.0, 0.0], [-1.0, 0.0, 0.0]]
POSE_A3 = [[1.0, 0.0, 0.0], [0.0, 0.0, 1.0], [0.0, -1.0, 0.0]]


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


def _message(
    sender_id,
    sender_type,
    location,
    pose_vectors,
    hsv,
    *,
    on_object=1.0,
    pose_fully_defined=True,
    object_id=None,
    process_features_in_lm=True,
    displacement=None,
):
    return {
        "sender_id": sender_id,
        "sender_type": sender_type,
        "location": location,
        "morphological_features": {
            "pose_vectors": pose_vectors,
            "pose_fully_defined": pose_fully_defined,
            "on_object": on_object,
        },
        "non_morphological_features": {
            "hsv": hsv,
            **({"object_id": object_id} if object_id is not None else {}),
        },
        "process_features_in_lm": process_features_in_lm,
        "displacement": displacement,
    }


def _monty_message(spec):
    morphological = dict(spec["morphological_features"])
    morphological["pose_vectors"] = SurfacePoseVectors(
        np.array(morphological["pose_vectors"], dtype=float)
    )
    message = Message(
        location=np.array(spec["location"], dtype=float),
        morphological_features=morphological,
        non_morphological_features=dict(spec["non_morphological_features"]),
        confidence=1.0,
        pass_message=True,
        sender_id=spec["sender_id"],
        sender_type=spec["sender_type"],
        process_features_in_lm=spec["process_features_in_lm"],
    )
    if spec["displacement"] is not None:
        message.set_displacement(np.array(spec["displacement"], dtype=float))
    return message


def _case(operation, args, expected):
    return {"operation": operation, "args": args, "expected": _jsonable(expected)}


def main():
    percepts = [
        [
            _message(
                "SM_0",
                "SM",
                [1.0, 2.0, 3.0],
                POSE_A,
                [0.1, 0.2, 0.3],
                displacement=[0.0, 0.0, 0.0],
            ),
            _message("SM_1", "SM", [3.0, 4.0, 5.0], POSE_B, [0.4, 0.5, 0.6]),
            _message(
                "LM_0",
                "LM",
                [100.0, 100.0, 100.0],
                POSE_C,
                [0.7, 0.8, 0.9],
                object_id=1.0,
            ),
        ],
        [
            _message(
                "SM_0",
                "SM",
                [4.0, 5.0, 6.0],
                POSE_A2,
                [0.2, 0.3, 0.4],
                pose_fully_defined=False,
                displacement=[0.1, 0.2, 0.2],
            ),
        ],
        [
            _message(
                "SM_0",
                "SM",
                [7.0, 8.0, 9.0],
                POSE_A3,
                [0.3, 0.4, 0.5],
                on_object=0.0,
                displacement=[0.3, 0.4, 0.0],
            ),
        ],
    ]

    buffer = FeatureAtLocationBuffer()
    for step in percepts:
        buffer.append([_monty_message(spec) for spec in step])

    stats_updates = [
        {"lm_processed_steps": True, "goal_state_achieved": "goal-0"},
        {"lm_processed_steps": False, "matching_step_when_output_goal_set": 1},
    ]
    for update in stats_updates:
        buffer.update_stats(update, update_time=False)

    cases = [
        _case("size", [], len(buffer)),
        _case("current_location", [], buffer.current_location()),
        _case("get_all_locations_on_object", [], buffer.get_all_locations_on_object()),
        _case("get_currently_on_object", [], buffer.get_currently_on_object()),
        _case("current_displacement", [], buffer.current_displacement()),
        _case("first_displacement_len", [], buffer.first_displacement_len()),
        _case("get_current_pose", ["first"], buffer.get_current_pose("first")),
        _case("get_current_pose", ["LM_0"], buffer.get_current_pose("LM_0")),
        _case("get_all_features_on_object", [], buffer.get_all_features_on_object()),
        _case("get_last_obs_processed", [], buffer.get_last_obs_processed()),
        _case("get_num_processed_steps", [], buffer.get_num_processed_steps()),
        _case("get_num_goals_generated", [], buffer.get_num_goals_generated()),
        _case(
            "get_matching_step_when_output_goal_set",
            [],
            buffer.get_matching_step_when_output_goal_set(),
        ),
        _case(
            "get_num_steps_post_output_goal_generated",
            [],
            buffer.get_num_steps_post_output_goal_generated(),
        ),
        # Monty's `__getitem__` indexes a channel's own array and raises for a
        # step that channel missed; the port returns the padded `nil` row there,
        # so only step 0 — the one every channel sent — can be compared.
        _case("at", [0], buffer[0]),
    ]

    fixture = {"percepts": percepts, "stats_updates": stats_updates, "cases": cases}
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(fixture, indent=2) + "\n")
    record(__file__, OUT)
    print(f"wrote {len(cases)} buffer cases to {OUT.relative_to(Path(__file__).resolve().parents[1])}")


if __name__ == "__main__":
    main()
