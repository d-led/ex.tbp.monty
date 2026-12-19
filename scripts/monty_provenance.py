"""Where each recorded fixture came from.

Every recorder in `scripts/record_monty_*.py` writes Monty's own answers under
`test/fixtures/`. A recording is a fact about the commit it was taken from, so
each recorder calls `record(__file__, <fixture paths>)` after writing its
fixture. The entry — the Monty revision, the recorder, and the interpreter and
libraries the recorder imported — is merged into
`test/fixtures/monty_provenance.json`.

`mix monty.validation.check` holds that record to `priv/monty/inputs.json`, the
module map's sources, and the files in the fixtures directory.
"""

from __future__ import annotations

import importlib
import json
import platform
import subprocess
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
MANIFEST = REPO / "test" / "fixtures" / "monty_provenance.json"
MONTY_SRC = REPO.parent / "monty-orig" / "src"

# The libraries the recorders import. A different version can move the last
# digits of a recording (NumPy and OpenCV especially), so the interpreter that
# wrote a fixture is part of what the fixture claims.
LIBRARIES = (
    ("numpy", "numpy"),
    ("cv2", "opencv"),
    ("scipy", "scipy"),
    ("quaternion", "quaternion"),
    ("omegaconf", "omegaconf"),
    ("sklearn", "scikit-learn"),
    ("pandas", "pandas"),
)


def monty_revision(monty_src: Path = MONTY_SRC) -> str:
    """The commit of the Monty checkout a recording was taken from."""
    result = subprocess.run(
        ["git", "-C", str(monty_src), "rev-parse", "HEAD"],
        capture_output=True,
        text=True,
        check=False,
    )
    if result.returncode != 0:
        raise SystemExit(
            f"monty_provenance: cannot read the Monty revision at {monty_src}: "
            f"{result.stderr.strip()}"
        )
    return result.stdout.strip()


def environment() -> dict[str, str]:
    """The interpreter and the libraries a recorder imported."""
    versions = {"python": platform.python_version()}

    for module_name, label in LIBRARIES:
        try:
            module = importlib.import_module(module_name)
        except ImportError:
            continue
        version = getattr(module, "__version__", None)
        if version is not None:
            versions[label] = str(version)

    return versions


def record(recorder: str | Path, *fixtures: str | Path, monty_src: Path | None = None) -> None:
    """Record the provenance of the fixtures a recorder just wrote."""
    source = MONTY_SRC if monty_src is None else Path(monty_src)
    entry = {
        "monty_revision": monty_revision(source),
        "recorder": _relative(recorder),
        "environment": environment(),
    }

    manifest = _read()
    for fixture in fixtures:
        manifest["fixtures"][_relative(fixture)] = entry

    MANIFEST.parent.mkdir(parents=True, exist_ok=True)
    MANIFEST.write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n")
    print(f"recorded provenance for {len(fixtures)} fixture(s) in {MANIFEST.relative_to(REPO)}")


def _read() -> dict:
    if not MANIFEST.exists():
        return {"fixtures": {}}
    return json.loads(MANIFEST.read_text())


def _relative(path: str | Path) -> str:
    resolved = Path(path).resolve()
    try:
        return resolved.relative_to(REPO).as_posix()
    except ValueError as error:
        raise SystemExit(f"monty_provenance: {path} is outside {REPO}") from error
