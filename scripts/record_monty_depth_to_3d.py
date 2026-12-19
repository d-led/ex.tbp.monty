"""Record Monty's depth-to-3D transform on realistic camera observations.

`DepthTo3DLocations` is where every experiment turns a depth image into the
points its sensor modules see. The port mirrors its unprojection, its
on-surface mask and its camera-to-world frame; this records what Monty's own
implementation answers for the shapes the experiment runs into, so the port is
compared with Monty rather than with itself.

    .monty-oracle/bin/python scripts/record_monty_depth_to_3d.py

Writes `test/fixtures/monty_depth_to_3d.json`.

## What is recorded

Three views, each with the transform options of a real Monty experiment or a
configuration file:

  - a surface agent's clipped 10x10 patch, including a depth of zero and a
    depth beyond the finger's reach;
  - a distant agent's two sensors, with a non-square patch whose depths have a
    gap between two surfaces, and a view finder that sees nothing nearer than a
    metre;
  - a semantic sensor's view, asking for the surface points only.

The agent and sensor poses are stored as `wxyz` quaternions with positions, so
the port reconstructs the same frames. The observations are written before and
after the call: Monty clips depth and semantic images in place, and those
clipped images feed the points.
"""

from __future__ import annotations

import copy
import json
import sys
from pathlib import Path

MONTY_SRC = Path(__file__).resolve().parents[2] / "monty-orig" / "src"
sys.path.insert(0, str(MONTY_SRC))

import numpy as np  # noqa: E402
import quaternion as qt  # noqa: E402

from monty_provenance import record  # noqa: E402
from tbp.monty.frameworks.environment_utils.transforms import (  # noqa: E402
    DepthTo3DLocations,
    TransformContext,
)
from tbp.monty.frameworks.models.motor_system_state import (  # noqa: E402
    AgentState,
    ProprioceptiveState,
    SensorState,
)

OUT = (
    Path(__file__).resolve().parents[1]
    / "test"
    / "fixtures"
    / "monty_depth_to_3d.json"
)

AGENT = "agent_id_0"


def _rotation(degrees):
    """A quaternion from rotation-vector degrees, as Monty stores it."""
    return qt.from_rotation_vector(np.deg2rad(np.asarray(degrees, dtype=np.float64)))


def _wxyz(rotation):
    return [float(rotation.w), float(rotation.x), float(rotation.y), float(rotation.z)]


def _quaternion(wxyz):
    return qt.quaternion(wxyz[0], wxyz[1], wxyz[2], wxyz[3])


def _state_json(sensors, agent_degrees, agent_position):
    return {
        AGENT: {
            "position": [float(value) for value in agent_position],
            "rotation_wxyz": _wxyz(_rotation(agent_degrees)),
            "sensors": {
                sensor_id: {
                    "position": [float(value) for value in position],
                    "rotation_wxyz": _wxyz(_rotation(degrees)),
                }
                for sensor_id, (position, degrees) in sensors.items()
            },
        }
    }


def _state_from_json(state):
    return ProprioceptiveState(
        {
            agent_id: AgentState(
                sensors={
                    sensor_id: SensorState(
                        position=np.asarray(sensor["position"], dtype=np.float64),
                        rotation=_quaternion(sensor["rotation_wxyz"]),
                    )
                    for sensor_id, sensor in agent["sensors"].items()
                },
                position=np.asarray(agent["position"], dtype=np.float64),
                rotation=_quaternion(agent["rotation_wxyz"]),
            )
            for agent_id, agent in state.items()
        }
    )


def _jsonable(value):
    if isinstance(value, np.ndarray):
        return value.tolist()
    if isinstance(value, (list, tuple)):
        return [_jsonable(item) for item in value]
    return value


def _flat(rows, columns, depth):
    return [[depth for _ in range(columns)] for _ in range(rows)]


def _surface_view():
    """A 10x10 finger view: object in the middle, some depths out of reach."""
    depth = _flat(10, 10, 0.2)
    for row in range(3, 7):
        for column in range(3, 7):
            depth[row][column] = 0.03

    depth[0][0] = 0.0
    depth[9][9] = 0.07

    return {
        "name": "a surface agent clips a finger's 10x10 view",
        "transform": {
            "agent_id": AGENT,
            "sensor_ids": ["patch"],
            "resolutions": [[10, 10]],
            "zooms": [10.0],
            "hfov": [90.0],
            "clip_value": 0.05,
            "depth_clip_sensors": [0],
            "world_coord": True,
            "get_all_points": True,
            "use_semantic_sensor": False,
        },
        "observations": {AGENT: {"patch": {"depth": depth}}},
        "state": _state_json(
            sensors={"patch": ([0.02, -0.01, 0.1], [0.0, 0.0, 30.0])},
            agent_degrees=[0.0, 0.0, 90.0],
            agent_position=[0.1, 0.5, -0.2],
        ),
    }


def _two_sensor_view():
    """A distant agent's patch (two surfaces) and view finder (nothing near)."""
    patch = _flat(8, 6, 0.8)
    for row in range(0, 4):
        for column in range(0, 6):
            patch[row][column] = 0.4

    view_finder = _flat(5, 7, 1.5)

    return {
        "name": "a distant agent views a patch with two surfaces and a far view finder",
        "transform": {
            "agent_id": AGENT,
            "sensor_ids": ["patch", "view_finder"],
            "resolutions": [[8, 6], [5, 7]],
            "zooms": [10.0, 1.0],
            "hfov": [90.0, 90.0],
            "clip_value": 0.05,
            "depth_clip_sensors": [],
            "world_coord": True,
            "get_all_points": True,
            "use_semantic_sensor": False,
        },
        "observations": {
            AGENT: {
                "patch": {"depth": patch},
                "view_finder": {"depth": view_finder},
            }
        },
        "state": _state_json(
            sensors={
                "patch": ([0.02, -0.01, 0.1], [0.0, 0.0, 30.0]),
                "view_finder": ([0.0, 1.5, 0.2], [0.0, 0.0, 0.0]),
            },
            agent_degrees=[0.0, 0.0, 90.0],
            agent_position=[0.1, 0.5, -0.2],
        ),
    }


def _semantic_view():
    """A semantic sensor's patch, asking only for the points on its surface."""
    depth = _flat(7, 5, 1.4)
    semantic = _flat(7, 5, 0.0)
    for row in range(1, 6):
        for column in range(1, 4):
            depth[row][column] = 0.6
            semantic[row][column] = 25.0 if row < 4 else 13.0

    return {
        "name": "a semantic sensor asks for surface points only",
        "transform": {
            "agent_id": AGENT,
            "sensor_ids": ["patch"],
            "resolutions": [[7, 5]],
            "zooms": [1.0],
            "hfov": [90.0],
            "clip_value": 0.05,
            "depth_clip_sensors": [],
            "world_coord": True,
            "get_all_points": False,
            "use_semantic_sensor": True,
        },
        "observations": {AGENT: {"patch": {"depth": depth, "semantic": semantic}}},
        "state": _state_json(
            sensors={"patch": ([0.02, -0.01, 0.1], [0.0, 15.0, 0.0])},
            agent_degrees=[0.0, 30.0, 45.0],
            agent_position=[-0.3, 0.2, 0.4],
        ),
    }


def _expected(observations, agent_id, sensor_ids):
    return {
        sensor_id: {
            key: _jsonable(observations[agent_id][sensor_id][key])
            for key in (
                "depth",
                "semantic",
                "semantic_3d",
                "sensor_frame_data",
                "cam_to_world",
            )
            if key in observations[agent_id][sensor_id]
        }
        for sensor_id in sensor_ids
    }


def _record_case(case):
    # Monty's constructor converts `hfov` from degrees to radians in place, so
    # pass it a copy: the fixture must keep the degrees the config names.
    options = copy.deepcopy(case["transform"])
    transform = DepthTo3DLocations(
        agent_id=options["agent_id"],
        sensor_ids=options["sensor_ids"],
        resolutions=options["resolutions"],
        zooms=options["zooms"],
        hfov=options["hfov"],
        clip_value=options["clip_value"],
        depth_clip_sensors=options["depth_clip_sensors"],
        world_coord=options["world_coord"],
        get_all_points=options["get_all_points"],
        use_semantic_sensor=options["use_semantic_sensor"],
    )

    observations = json.loads(json.dumps(case["observations"]))
    for sensors in observations.values():
        for sensor in sensors.values():
            sensor["depth"] = np.asarray(sensor["depth"], dtype=np.float64)
            if "semantic" in sensor:
                sensor["semantic"] = np.asarray(sensor["semantic"], dtype=np.float64)

    transformed = transform(
        observations,
        TransformContext(
            rng=np.random.RandomState(0),
            state=_state_from_json(case["state"]),
        ),
    )
    return _expected(transformed, AGENT, case["transform"]["sensor_ids"])


def main():
    cases = [_surface_view(), _two_sensor_view(), _semantic_view()]

    fixture = {
        "agent_id": AGENT,
        "cases": [
            {
                "name": case["name"],
                "transform": case["transform"],
                "observations": case["observations"],
                "state": case["state"],
                "expected": _record_case(case),
            }
            for case in cases
        ],
    }

    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(fixture, indent=1) + "\n")
    print(f"wrote {OUT} ({len(cases)} cases)")
    record(__file__, OUT)


if __name__ == "__main__":
    main()
