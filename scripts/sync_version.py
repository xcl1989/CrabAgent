#!/usr/bin/env python3
"""同步版本号：从 pyproject.toml 读取版本，同步 Python、Electron 与 iOS project.yml。"""

from __future__ import annotations

import json
import re
import runpy
import sys
from pathlib import Path

PROJECT_ROOT = Path(__file__).resolve().parent.parent


def read_pyproject_version() -> str:
    helpers = runpy.run_path(str(PROJECT_ROOT / "src/crabagent/_version.py"))
    return helpers["project_version"](PROJECT_ROOT)


def _load_json(path: Path):
    """Parse a JSON file, returning ``None`` when it is unreadable.

    A leftover merge conflict or a half-written file must not abort the whole
    sync: the other Electron directory still needs its version bumped.
    """
    try:
        return json.loads(path.read_text())
    except (OSError, ValueError) as exc:
        print(f"SKIP: {path.relative_to(PROJECT_ROOT)} is not valid JSON ({exc.__class__.__name__})")
        return None


def update_package_json(path: Path, version: str) -> bool:
    if not path.exists():
        print(f"SKIP: {path} not found")
        return False
    data = _load_json(path)
    if data is None:
        return False
    old = data.get("version", "")
    if old == version:
        return False
    data["version"] = version
    path.write_text(json.dumps(data, indent=2) + "\n")
    print(f"UPDATED: {path.relative_to(PROJECT_ROOT)}  {old} → {version}")
    return True


def update_package_lock(path: Path, version: str) -> bool:
    if not path.exists():
        print(f"SKIP: {path} not found")
        return False
    data = _load_json(path)
    if data is None:
        return False
    old = data.get("version", "")
    root = data.get("packages", {}).get("")
    root_old = root.get("version", "") if isinstance(root, dict) else ""
    if old == version and root_old == version:
        return False
    data["version"] = version
    if isinstance(root, dict):
        root["version"] = version
    path.write_text(json.dumps(data, indent=2) + "\n")
    print(f"UPDATED: {path.relative_to(PROJECT_ROOT)}  {old or root_old} → {version}")
    return True


_IOS_VERSION_RE = re.compile(r'^(\s*MARKETING_VERSION:\s*")([^"]+)("\s*)$', re.MULTILINE)


def read_ios_project_version(path: Path) -> str | None:
    if not path.exists():
        return None
    m = _IOS_VERSION_RE.search(path.read_text(encoding="utf-8"))
    return m.group(2) if m else None


def update_ios_project_yml(path: Path, version: str) -> bool:
    if not path.exists():
        print(f"SKIP: {path} not found")
        return False
    text = path.read_text(encoding="utf-8")
    m = _IOS_VERSION_RE.search(text)
    if not m:
        print(f"SKIP: MARKETING_VERSION not found in {path.relative_to(PROJECT_ROOT)}")
        return False
    old = m.group(2)
    if old == version:
        return False
    updated = _IOS_VERSION_RE.sub(rf"\g<1>{version}\g<3>", text, count=1)
    path.write_text(updated, encoding="utf-8")
    print(f"UPDATED: {path.relative_to(PROJECT_ROOT)}  {old} → {version}")
    return True


def main():
    version = read_pyproject_version()
    target = PROJECT_ROOT / "src/crabagent/VERSION"
    ios_project = PROJECT_ROOT / "ios/App/project.yml"
    packages = [PROJECT_ROOT / "electron", target.parent / "electron"]
    if "--check" in sys.argv:
        for path in [target, *(folder / name for folder in packages for name in ("package.json", "package-lock.json"))]:
            if path == target:
                versions = [path.read_text().strip()]
            else:
                data = json.loads(path.read_text())
                versions = [data["version"]]
                if path.name == "package-lock.json":
                    versions.append(data["packages"][""]["version"])
            if any(item != version for item in versions):
                sys.exit(f"ERROR: {path} has {versions}, expected {version}")
            print(f"OK: {path.relative_to(PROJECT_ROOT)} = {version}")
        if ios_project.exists():
            ios_ver = read_ios_project_version(ios_project)
            if ios_ver != version:
                sys.exit(f"ERROR: {ios_project} has {ios_ver}, expected {version}")
            print(f"OK: {ios_project.relative_to(PROJECT_ROOT)} = {version}")
        return
    changed = not target.exists() or target.read_text().strip() != version
    if changed:
        target.write_text(version + "\n")
        print(f"UPDATED: {target.relative_to(PROJECT_ROOT)} → {version}")
    for pkg in [
        PROJECT_ROOT / "electron" / "package.json",
        PROJECT_ROOT / "src" / "crabagent" / "electron" / "package.json",
    ]:
        if update_package_json(pkg, version):
            changed = True
    for lock in [
        PROJECT_ROOT / "electron" / "package-lock.json",
        PROJECT_ROOT / "src" / "crabagent" / "electron" / "package-lock.json",
    ]:
        if update_package_lock(lock, version):
            changed = True
    if update_ios_project_yml(ios_project, version):
        changed = True
    if not changed:
        print(f"All version files already at v{version}, nothing to update.")


if __name__ == "__main__":
    main()
