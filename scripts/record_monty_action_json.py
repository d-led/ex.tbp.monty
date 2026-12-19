"""Record Monty's action JSON encoding for every action type.

`frameworks/actions/actions.py::ActionJSONEncoder` turns each action into the
JSON object it crosses a boundary as: the action name under `"action"`, then
each parameter. The port translates the decoder and encoder round-trip tests;
this records Monty's own encoding of one fixed instance of every action so the
port's `ActionJSONEncoder` can be compared key for key.

    .monty-oracle/bin/python scripts/record_monty_action_json.py

Writes `test/fixtures/monty_action_json.json`.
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
from tbp.monty.frameworks.actions.actions import (  # noqa: E402
    ActionJSONEncoder,
    LookDown,
    LookUp,
    MoveForward,
    MoveTangentially,
    OrientHorizontal,
    OrientVertical,
    SetAgentPitch,
    SetAgentPose,
    SetSensorPitch,
    SetSensorPose,
    SetSensorRotation,
    SetYaw,
    TurnLeft,
    TurnRight,
)

OUT = (
    Path(__file__).resolve().parents[1]
    / "test"
    / "fixtures"
    / "monty_action_json.json"
)

ACTIONS = {
    "look_down": LookDown,
    "look_up": LookUp,
    "move_forward": MoveForward,
    "move_tangentially": MoveTangentially,
    "orient_horizontal": OrientHorizontal,
    "orient_vertical": OrientVertical,
    "set_agent_pitch": SetAgentPitch,
    "set_agent_pose": SetAgentPose,
    "set_sensor_pitch": SetSensorPitch,
    "set_sensor_pose": SetSensorPose,
    "set_sensor_rotation": SetSensorRotation,
    "set_yaw": SetYaw,
    "turn_left": TurnLeft,
    "turn_right": TurnRight,
}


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


def main():
    specs = [
        ("look_down", {"agent_id": "agent_id_0", "rotation_degrees": 30.0, "constraint_degrees": 45.0}),
        ("look_up", {"agent_id": "agent_id_0", "rotation_degrees": 15.5, "constraint_degrees": 60.0}),
        ("move_forward", {"agent_id": "agent_id_0", "distance": 0.05}),
        (
            "move_tangentially",
            {"agent_id": "agent_id_0", "distance": 0.025, "direction": [1.0, 0.0, 0.0]},
        ),
        (
            "orient_horizontal",
            {
                "agent_id": "agent_id_0",
                "rotation_degrees": -20.0,
                "left_distance": 0.01,
                "forward_distance": 0.04,
            },
        ),
        (
            "orient_vertical",
            {
                "agent_id": "agent_id_0",
                "rotation_degrees": 10.0,
                "down_distance": -0.02,
                "forward_distance": 0.03,
            },
        ),
        ("set_agent_pitch", {"agent_id": "agent_id_0", "pitch_degrees": -5.0}),
        (
            "set_agent_pose",
            {
                "agent_id": "agent_id_0",
                "location": [1.0, 2.0, 3.0],
                "rotation_quat": [0.5, 0.5, 0.5, 0.5],
            },
        ),
        ("set_sensor_pitch", {"agent_id": "agent_id_0", "pitch_degrees": 12.5}),
        (
            "set_sensor_pose",
            {
                "agent_id": "agent_id_0",
                "location": [4.0, 5.0, 6.0],
                "rotation_quat": [1.0, 0.0, 0.0, 0.0],
            },
        ),
        (
            "set_sensor_rotation",
            {"agent_id": "agent_id_0", "rotation_quat": [0.7071067811865476, 0.0, 0.0, 0.7071067811865476]},
        ),
        ("set_yaw", {"agent_id": "agent_id_0", "rotation_degrees": 90.0}),
        ("turn_left", {"agent_id": "agent_id_0", "rotation_degrees": 7.5}),
        ("turn_right", {"agent_id": "agent_id_0", "rotation_degrees": -7.5}),
    ]

    cases = []
    for name, fields in specs:
        action_class = ACTIONS[name]
        action = action_class(**fields)
        expected = json.loads(json.dumps(action, cls=ActionJSONEncoder))
        cases.append({"action": name, "fields": fields, "expected": _jsonable(expected)})

    fixture = {"cases": cases}
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(fixture, indent=2) + "\n")
    record(__file__, OUT)
    print(f"wrote {len(cases)} action JSON cases to {OUT.relative_to(Path(__file__).resolve().parents[1])}")


if __name__ == "__main__":
    main()
