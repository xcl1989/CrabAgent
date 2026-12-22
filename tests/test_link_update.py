import hashlib
import sqlite3
import time
from types import SimpleNamespace as NS
from unittest.mock import AsyncMock, Mock

import pytest
from fastapi import HTTPException

from crabagent.cli import link_update as up
from crabagent.serve.api import link_update as api


@pytest.fixture
def root(tmp_path, monkeypatch):
    monkeypatch.setattr(up, "ROOT", tmp_path)
    monkeypatch.setattr(up, "DB", tmp_path / "state.db")
    with sqlite3.connect(up.DB) as c:
        c.execute("create table t(a)")
        c.execute("insert into t values (12)")
    return tmp_path


@pytest.mark.parametrize("bad", ["1.2.3rc1", "../other", "0.1.0; other", "x", "1.2.3\n"])
def test_version(bad):
    with pytest.raises(ValueError):
        up.version(bad)
    assert up.version("1.2.10") > up.version("1.2.9")
    with pytest.raises(ValueError):
        up.slot_path(bad)


@pytest.mark.parametrize("ok", [True, False])
def test_switch(root, monkeypatch, ok):
    new = NS(poll=lambda: None, terminate=Mock(), wait=Mock())
    old = object()
    monkeypatch.setattr(up, "launch", Mock(side_effect=[new, old]))
    monkeypatch.setattr(up, "healthy", Mock(side_effect=[ok, True]))
    slot = dict(target="999.1.0", user=1, slot="a" * 32)
    proc, active = up.switch(None, {}, slot)
    assert proc is (new if ok else old)
    assert active == up.read("active.json") == (slot if ok else {})
    assert up.read("history.json")[0]["phase"] == ("completed" if ok else "rolled_back")
    with sqlite3.connect(next(root.glob("*.sqlite3"))) as c:
        assert c.execute("select * from t").fetchone() == (12,)
    assert new.terminate.called is not ok


async def test_admin(monkeypatch):
    monkeypatch.setattr(api, "get_user_by_id", AsyncMock(return_value=NS(enabled=True, id=1, role="admin")))
    monkeypatch.setattr(api, "decode_access_token", lambda _: {"typ": "device"})
    with pytest.raises(HTTPException) as exc:
        await api.admin(None, NS(id=1), "device", None)
    assert exc.value.status_code == 403


async def test_approval(root, monkeypatch):
    state = NS(link_server=NS(should_exit=False), link_approval_hash=hashlib.sha256(b"proof").hexdigest())
    req = NS(app=NS(state=state))
    monkeypatch.setattr(api, "__version__", "0.1.0")
    monkeypatch.setattr(api, "busy", AsyncMock(return_value=False))
    monkeypatch.setattr(api, "enabled", lambda r: True)
    monkeypatch.setattr(up, "release", lambda: ("0.2.0", "abc"))
    monkeypatch.setattr(up, "stage", lambda *args: "a" * 32)
    offer = await api.check(req, 7)
    ack = api.Approval(approval="proof", target="0.2.0", ticket=offer["ticket"])
    for data, user in [
        (ack, 8),
        (ack.model_copy(update={"target": "0.3.0"}), 7),
        (api.Approval(approval="bad", target="0.2.0", ticket=ack.ticket), 7),
    ]:
        with pytest.raises(HTTPException):
            await api.apply(data, req, user)
    state.link_offer = (*state.link_offer[:-1], time.monotonic() - 1)
    with pytest.raises(HTTPException):
        await api.apply(ack, req, 7)
    assert not state.link_server.should_exit
    ack.ticket = (await api.check(req, 7))["ticket"]
    await api.apply(ack, req, 7)
    await state.link_job
    assert state.link_server.should_exit and up.read("pending.json")["target"] == "0.2.0"
    with pytest.raises(HTTPException):
        await api.apply(ack, req, 7)


async def test_preparation_failure_keeps_server(root, monkeypatch):
    monkeypatch.setattr(up, "stage", Mock(side_effect=ValueError("bad hash")))
    state = NS(link_server=NS(should_exit=False), link_busy=True)
    await api.prepare(NS(state=state), "1.2.3", "abc", 1)
    assert not state.link_server.should_exit and not state.link_busy
    assert up.read("history.json")[0]["phase"] == "failed"
    assert not up.read("pending.json")


def test_managed_process_health(tmp_path):
    """Use a disposable home, actual CLI child and loopback HTTP, no live DB."""
    import os
    import secrets
    import socket
    import subprocess
    import sys
    from pathlib import Path

    import httpx

    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    env = {
        **os.environ,
        "HOME": str(tmp_path),
        "USERPROFILE": str(tmp_path),
        "CRAB_MEMORY_EMBEDDING": "off",
        "CRAB_LINK_PARENT": str(os.getpid()),
        "CRAB_LINK_APPROVAL_HASH": "a" * 64,
        "CRAB_JWT_SECRET": secrets.token_hex(32),
    }
    env.pop("CRAB_DB_URL", None)
    source = str(Path(up.__file__).resolve().parents[2])
    child = subprocess.Popen(
        [sys.executable, "-P", "-E", "-c", up.ENTRY, source, "--serve", "--host", "127.0.0.1", "--port", str(port)],
        cwd=tmp_path,
        env=env,
    )
    try:
        assert up.healthy(child, NS(host="127.0.0.1", port=port), up.__version__, timeout=35)
        with httpx.Client(trust_env=False) as client:
            assert client.get(f"http://127.0.0.1:{port}/api/link/update").status_code == 401
        assert (tmp_path / ".crabagent" / "crabagent.db").is_file()
    finally:
        if child.poll() is None:
            child.terminate()
            child.wait(timeout=15)


@pytest.mark.parametrize("phase", ["preparing", "switching", "cancelling", "completed"])
def test_supervisor_reconciles_once(root, phase):
    up.record(phase, "1.0.0", 7)
    up.save("pending.json", dict(pid=1))
    up.reconcile()
    up.reconcile()
    assert not up.read("pending.json")
    phases = [event["phase"] for event in up.read("history.json")]
    assert phases == (["completed"] if phase == "completed" else ["interrupted", phase])


async def test_cancel_during_last_busy_check(root, monkeypatch):
    state = NS(
        link_server=NS(should_exit=False),
        link_busy=True,
        link_operation=dict(id="this", user=7, target="1.2.3", cancel=False),
    )
    req = NS(app=NS(state=state))
    monkeypatch.setattr(up, "stage", lambda *args: "a" * 32)

    async def last_check(app):
        for op, user in [("stale", 7), ("this", 8)]:
            with pytest.raises(HTTPException):
                await api.cancel(api.Cancellation(operation=op), req, user)
        for _ in range(2):
            await api.cancel(api.Cancellation(operation="this"), req, 7)
        assert state.link_busy
        return False

    monkeypatch.setattr(api, "busy", last_check)
    await api.prepare(req.app, "1.2.3", "abc", 7)
    assert not state.link_busy and not state.link_server.should_exit
    assert not up.read("pending.json")
    assert [item["phase"] for item in up.read("history.json")] == ["cancelled", "cancelling"]


async def test_no_cancel_after_switch(root):
    req = NS(app=NS(state=NS(link_operation=dict(id="this", user=7), link_switch=True)))
    with pytest.raises(HTTPException) as exc:
        await api.cancel(api.Cancellation(operation="this"), req, 7)
    assert exc.value.status_code == 409
