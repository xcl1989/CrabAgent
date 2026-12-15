from __future__ import annotations

from pathlib import Path

import pytest
from fastapi import HTTPException

from crabagent.serve.api.files import _is_relative_to


def test_is_relative_to_detects_nested_path(tmp_path: Path):
    parent = tmp_path / "folder"
    child = parent / "nested"
    child.mkdir(parents=True)

    assert _is_relative_to(child, parent)
    assert not _is_relative_to(parent, child)


def test_relative_path_resolution_blocks_workspace_escape(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    from crabagent.serve.api import files
    from crabagent.core.config import settings

    monkeypatch.setattr(settings, "workspace", tmp_path)
    with pytest.raises(HTTPException, match="Path outside workspace"):
        files._resolve_file_path("../outside")


@pytest.mark.asyncio
async def test_file_editor_rejects_stale_save(tmp_path, monkeypatch):
    from types import SimpleNamespace

    from crabagent.core.config import settings
    from crabagent.serve.api import files

    monkeypatch.setattr(settings, "workspace", tmp_path)
    target = tmp_path / "test.txt"
    target.write_text("original")
    result = await files.read_file(path="test.txt", absolute=False, user=SimpleNamespace(id=1), db=None)
    target.write_text("other")
    req = files.WriteFileRequest(path="test.txt", content="draft", expected_version=result["version"])
    with pytest.raises(HTTPException) as exc:
        await files.write_file(req, user=SimpleNamespace(id=1), db=None)
    assert exc.value.status_code == 409
    assert target.read_text() == "other"


@pytest.mark.asyncio
async def test_file_editor_requires_base_version(tmp_path, monkeypatch):
    from types import SimpleNamespace

    from crabagent.core.config import settings
    from crabagent.serve.api import files

    monkeypatch.setattr(settings, "workspace", tmp_path)
    with pytest.raises(HTTPException) as exc:
        await files.write_file(
            files.WriteFileRequest(path="test.txt", content="draft"), user=SimpleNamespace(id=1), db=None
        )
    assert exc.value.status_code == 428


@pytest.mark.asyncio
async def test_version_endpoint_detects_external_modification(tmp_path, monkeypatch):
    from types import SimpleNamespace

    from crabagent.core.config import settings
    from crabagent.serve.api.files import get_file_version

    monkeypatch.setattr(settings, "workspace", tmp_path)
    target = tmp_path / "data.txt"
    target.write_text("one")
    before = await get_file_version("data.txt", absolute=False, user=SimpleNamespace(id=1))
    target.write_text("two")
    after = await get_file_version("data.txt", absolute=False, user=SimpleNamespace(id=1))
    assert before["version"] != after["version"]
    target.unlink()
    deleted = await get_file_version("data.txt", absolute=False, user=SimpleNamespace(id=1))
    assert deleted["version"] == "missing"


def test_build_tree_skips_recursing_into_heavy_directories(tmp_path: Path):
    from crabagent.serve.api.files import _build_tree

    (tmp_path / "src").mkdir()
    (tmp_path / "src" / "app.py").write_text("print('hi')")
    (tmp_path / "node_modules" / "pkg").mkdir(parents=True)
    (tmp_path / "node_modules" / "pkg" / "index.js").write_text("module.exports = {}")

    entries = _build_tree(tmp_path, tmp_path, depth=2, absolute=False)
    by_name = {entry["name"]: entry for entry in entries}
    assert "src" in by_name and by_name["src"].get("children") == [
        {"name": "app.py", "path": "src/app.py", "type": "file"}
    ]
    assert "node_modules" in by_name
    assert "children" not in by_name["node_modules"]


@pytest.mark.asyncio
async def test_get_image_resolves_relative_path_against_session_workspace(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
):
    from types import SimpleNamespace

    from crabagent.core.config import settings
    from crabagent.serve.api import files
    from crabagent.serve.services import auth

    server_ws = tmp_path / "server-ws"
    session_ws = tmp_path / "game-ws"
    server_ws.mkdir()
    img = session_ws / "shots" / "p22" / "before.png"
    img.parent.mkdir(parents=True)
    img.write_bytes(b"\x89PNG\r\n\x1a\n")

    monkeypatch.setattr(settings, "workspace", server_ws)
    monkeypatch.setattr(auth, "decode_access_token", lambda token: {"sub": "1"} if token == "ok" else None)

    async def fake_user(_db, uid):
        return SimpleNamespace(id=uid, enabled=True)

    monkeypatch.setattr(auth, "get_user_by_id", fake_user)

    # Without workspace, relative path looks in server_ws and 404s.
    with pytest.raises(HTTPException) as missing:
        await files.get_image(path="shots/p22/before.png", absolute=False, workspace=None, token="ok", db=None)
    assert missing.value.status_code == 404

    # With conversation workspace, relative path resolves inside session_ws.
    resp = await files.get_image(
        path="shots/p22/before.png",
        absolute=False,
        workspace=str(session_ws),
        token="ok",
        db=None,
    )
    assert Path(resp.path) == img.resolve()

    # Path traversal outside the provided workspace is still rejected.
    with pytest.raises(HTTPException) as escaped:
        await files.get_image(path="../outside.png", absolute=False, workspace=str(session_ws), token="ok", db=None)
    assert escaped.value.status_code == 400
