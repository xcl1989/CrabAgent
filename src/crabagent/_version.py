"""Version resolution shared by the runtime and the desktop build (stdlib only)."""

import json
import re
import tomllib
from importlib import metadata
from pathlib import Path


def checked(value: str) -> str:
    if not isinstance(value, str) or not re.fullmatch(r"\d+\.\d+\.\d+", value) or value == "0.0.0":
        raise ValueError(f"Invalid CrabAgent version: {value!r}")
    return value


def project_version(root: Path) -> str:
    project = tomllib.loads((root / "pyproject.toml").read_text(encoding="utf-8"))["project"]
    if project["name"] != "crabagent":
        raise ValueError(f"Not a CrabAgent project: {root}")
    return checked(project["version"])


def resolve_version(package: Path, *, frozen: bool) -> str:
    if frozen:
        return checked((package / "VERSION").read_text(encoding="utf-8").strip())
    if package.parent.name == "src" and (package.parent.parent / "pyproject.toml").is_file():
        return project_version(package.parent.parent)
    return checked(metadata.version("crabagent"))


def stage_version(package: Path, work: Path) -> Path:
    """Never write into site-packages or reuse stale build output."""
    version = resolve_version(package, frozen=False)
    shell = json.loads((package / "electron" / "package.json").read_text(encoding="utf-8"))["version"]
    if shell != version:
        raise ValueError(f"Electron {shell} != backend {version}; run scripts/sync_version.py or reinstall CrabAgent")
    work.mkdir(parents=True, exist_ok=True)
    target = work / "VERSION"
    target.write_text(version + "\n", encoding="utf-8")
    return target
