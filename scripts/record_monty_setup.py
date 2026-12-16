"""Record what Monty's composed config resolves to for representative experiments.

`Monty.Studio.Setup` reads the same Hydra config tree and turns it into the
modules, tolerances, goals, policy and logging a run is built from. This
recorder asks Monty's own Hydra composition for the same values and writes them
down, so a port setup can be compared field for field with the config Monty
would construct — not only with the YAML tree the config snapshots already
compare.

    PYTHONPATH=../monty-orig/src ../monty-orig/.venv-oracle/bin/python \\
        scripts/record_monty_setup.py

Writes `test/fixtures/monty_setup.json`. Paths are written relative to the
`MONTY_*` roots, so a machine's home directory is not part of the fixture.
"""

from __future__ import annotations

import json
import os
import sys
from pathlib import Path

MONTY_SRC = Path(__file__).resolve().parents[2] / "monty-orig" / "src"
sys.path.insert(0, str(MONTY_SRC))

import numpy as np  # noqa: E402
from hydra import compose, initialize_config_module  # noqa: E402
from omegaconf import OmegaConf  # noqa: E402

from monty_provenance import record  # noqa: E402
from tbp.monty.hydra import register_resolvers  # noqa: E402

OUT = Path(__file__).resolve().parents[1] / "test" / "fixtures" / "monty_setup.json"

EXPERIMENTS = [
    "base_config_10distinctobj_dist_agent",
    "tutorial/surf_agent_2obj_unsupervised",
    "randrot_noise_10distinctobj_5lms_dist_agent",
]

ROOT_VARIABLES = {
    "MONTY_MODELS": "/monty/models",
    "MONTY_DATA": "/monty/data",
    "MONTY_LOGS": "/monty/logs",
    "MONTY_LIBRARIES": "/monty/libraries",
}


def _short(target: object) -> object:
    """A class's short name, from a target path or a resolved class."""
    if isinstance(target, type):
        return target.__name__
    if isinstance(target, str):
        return target.split(".")[-1]
    return target


def _plain(value: object) -> object:
    """JSON-safe, with resolved classes as the dotted paths the port stores."""
    if isinstance(value, type):
        return f"{value.__module__}.{value.__qualname__}"
    if isinstance(value, np.ndarray):
        return _plain(value.tolist())
    if isinstance(value, np.generic):
        return value.item()
    if isinstance(value, dict):
        return {str(key): _plain(item) for key, item in value.items()}
    if isinstance(value, (list, tuple)):
        return [_plain(item) for item in value]
    if isinstance(value, Path):
        return str(value)
    return value


def _path_roots() -> list[tuple[str, str]]:
    roots = {}
    for variable, value in ROOT_VARIABLES.items():
        os.environ[variable] = value
        roots[os.path.normpath(value)] = f"<{variable}>"

    home = os.path.normpath(os.path.expanduser("~"))
    roots.setdefault(home, "<HOME>")
    return sorted(roots.items(), key=lambda entry: len(entry[0]), reverse=True)


def _relativise(value: object, roots: list[tuple[str, str]]) -> object:
    if isinstance(value, str):
        for root, token in roots:
            if value == root or value.startswith(root + os.sep):
                return token + value[len(root) :]
        return value
    if isinstance(value, dict):
        return {key: _relativise(item, roots) for key, item in value.items()}
    if isinstance(value, list):
        return [_relativise(item, roots) for item in value]
    return value


def _setup(name: str, roots: dict[str, str]) -> dict:
    with initialize_config_module("tbp.monty.conf", version_base=None):
        cfg = compose(config_name="experiment", overrides=[f"experiment={name}"])

    config = OmegaConf.to_container(cfg.experiment.config, resolve=True)
    monty_config = config["monty_config"]
    eval_args = config.get("eval_env_interface_args") or {}
    train_args = config.get("train_env_interface_args") or {}

    object_names = eval_args.get("object_names") or train_args.get("object_names") or []
    positioning = eval_args.get("positioning_procedures") or []

    sensors = [
        {
            "key": key,
            "id": entry.get("sensor_module_id", key),
            "class": _short(entry.get("_target_")),
            "config": _plain(entry),
        }
        for key, entry in monty_config["sensor_modules"].items()
    ]

    learning_modules = [
        {
            "key": key,
            "id": entry.get("learning_module_id", key),
            "class": _short(entry.get("_target_")),
            "config": _plain(entry),
        }
        for key, entry in monty_config["learning_modules"].items()
    ]

    logging = config.get("logging") or {}
    data_logger = logging.get("monty_data_logger") or {}
    handlers = [
        {
            "class": _short(handler.get("_target_")),
            "config": _plain({key: value for key, value in handler.items() if key != "_target_"}),
        }
        for handler in data_logger.get("handlers") or []
    ]

    agent_targets = (
        (config.get("environment") or {})
        .get("env_init_args", {})
        .get("agents", [{}])
    )
    agent_class = _short(agent_targets[0].get("_target_")) if agent_targets else None

    setup = {
        "experiment_class": _short(cfg.experiment.get("_target_")),
        "monty_class": _short(monty_config.get("monty_class")),
        "agent_class": agent_class,
        "seed": config.get("seed"),
        "epochs": {
            "train": config.get("n_train_epochs"),
            "eval": config.get("n_eval_epochs"),
        },
        "phases": {
            "train": config.get("do_train") is True,
            "eval": config.get("do_eval", True) is not False,
        },
        "model_name_or_path": _plain(config.get("model_name_or_path")),
        "supervised_lm_ids": _plain(config.get("supervised_lm_ids")),
        "sensors": sensors,
        "learning_modules": learning_modules,
        "motor_system_config": _plain(monty_config.get("motor_system_config", {})),
        "recognition_strategy": _plain(config.get("recognition_strategy")),
        "object_names": _plain(object_names),
        "positioning": _plain(positioning),
        "logging": {
            "run_name": _plain(logging.get("run_name")),
            "output_dir": _plain(logging.get("output_dir")),
            "logger": _short(data_logger.get("_target_")),
            "handlers": handlers,
        },
    }

    return _relativise(setup, roots)


def main() -> None:
    roots = _path_roots()
    register_resolvers()

    fixtures = {
        name: _setup(name, roots)
        for name in EXPERIMENTS
    }

    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps({"experiments": fixtures}, indent=2, sort_keys=True) + "\n")
    print(f"wrote {OUT} ({len(fixtures)} experiments)")
    record(__file__, OUT)


if __name__ == "__main__":
    main()
