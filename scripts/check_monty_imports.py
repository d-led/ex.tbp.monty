"""Which of Monty's source modules an interpreter can import.

The validation recorders run Monty's own modules as an oracle, and what an
interpreter can import decides which recorder can run there. Rather than trust
a list, this walks the checkout and imports each module:

    .monty-oracle/bin/python scripts/check_monty_imports.py

Skips `conf` (Hydra configs, not modules), `simulators` (need a simulator
installation) and `telemetry` (not imported by the recorders). Prints the split
it attempted and every failure with the exception; exits non-zero when any
import fails, so a fresh interpreter can be checked before recording.
"""

from __future__ import annotations

import importlib
import sys
from pathlib import Path

MONTY_SRC = Path(__file__).resolve().parents[2] / "monty-orig" / "src"
PACKAGE = Path("tbp") / "monty"
SKIPPED_DIRECTORIES = {"conf", "simulators", "telemetry"}


def module_names() -> list[str]:
    root = MONTY_SRC / PACKAGE

    names = []
    for path in sorted(root.rglob("*.py")):
        relative = path.relative_to(root)
        if "__pycache__" in relative.parts:
            continue
        if any(part in SKIPPED_DIRECTORIES for part in relative.parts[:-1]):
            continue

        parts = [*PACKAGE.parts, *relative.parts]
        if parts[-1] == "__init__.py":
            parts = parts[:-1]
        else:
            parts[-1] = parts[-1].removesuffix(".py")
        names.append(".".join(parts))

    return names


def main() -> int:
    sys.path.insert(0, str(MONTY_SRC))

    attempted = module_names()
    failures = []
    for name in attempted:
        try:
            importlib.import_module(name)
        except Exception as error:  # noqa: BLE001 - the report is the point
            failures.append((name, type(error).__name__, str(error)))

    print(f"imported {len(attempted) - len(failures)} of {len(attempted)} Monty modules")
    for name, kind, message in failures:
        print(f"  {name}: {kind}: {message}")

    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
