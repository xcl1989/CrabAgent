import ast
import json
from pathlib import Path

import pytest

from crabagent import _version

ROOT = Path(__file__).resolve().parents[1]


def test_source_wins_over_stale_metadata(tmp_path, monkeypatch):
    monkeypatch.setattr(_version.metadata, "version", lambda _: "0.18.0")
    package = tmp_path / "src/crabagent"
    package.mkdir(parents=True)
    (tmp_path / "pyproject.toml").write_text('[project]\nname="crabagent"\nversion="1.2.3"')
    (package / "VERSION").write_text("0.0.0")
    assert _version.resolve_version(package, frozen=False) == "1.2.3"
    with pytest.raises(ValueError):
        _version.resolve_version(package, frozen=True)


def test_wheel_stages_from_metadata(tmp_path, monkeypatch):
    monkeypatch.setattr(_version.metadata, "version", lambda _: "1.2.3")
    package = tmp_path / "site-packages/crabagent"
    (package / "electron").mkdir(parents=True)
    shell = package / "electron/package.json"
    shell.write_text(json.dumps({"version": "1.2.3"}))
    target = _version.stage_version(package, tmp_path / "work")
    assert not (package / "VERSION").exists()
    monkeypatch.setattr(_version.metadata, "version", lambda _: "0.18.0")
    assert _version.resolve_version(target.parent, frozen=True) == "1.2.3"
    with pytest.raises(ValueError, match="Electron"):
        _version.stage_version(package, target.parent)


@pytest.mark.parametrize("value", ["0.0.0", "", "bad"])
def test_bad_version_stops_staging(value, tmp_path, monkeypatch):
    monkeypatch.setattr(_version.metadata, "version", lambda _: value)
    with pytest.raises(ValueError):
        _version.stage_version(tmp_path / "pkg", tmp_path / "work")


@pytest.mark.parametrize("flat", [False, True])
def test_spec_version_prelude_only(flat, tmp_path, monkeypatch):
    # Exercise the actual CLI layout rewrite without importing or running PyInstaller.
    package = ROOT / "src/crabagent"
    spec = (package if flat else ROOT) / "crabagent.spec"
    if flat:
        tree = ast.parse((package / "cli/__main__.py").read_text())
        rewrite = next(n for n in ast.walk(tree) if isinstance(n, ast.FunctionDef) and n.name == "_fix_spec_paths")
        scope = {"Path": Path}
        exec(compile(ast.Module(body=[rewrite], type_ignores=[]), "<layout>", "exec"), scope)
        copy = tmp_path / spec.name
        copy.write_text(spec.read_text())
        scope["_fix_spec_paths"](copy, package)
        spec = copy
    monkeypatch.chdir(tmp_path if flat else ROOT)
    prelude = spec.read_text().split("# ── Project paths")[1].split("# ── Exclude massive")[0].split("\n", 1)[1]
    import os

    exec(prelude, {"Path": Path, "os": os, "workpath": str(tmp_path)})
    assert _version.resolve_version(tmp_path, frozen=True) == _version.project_version(ROOT)
