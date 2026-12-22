"""Tests for M1 lock-screen suspension/push and M2 Privacy Curtain API."""

from __future__ import annotations

import asyncio
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from crabagent.core.agent.tools import macos_computer
from crabagent.core.computer.session import get_session
from crabagent.serve.api.curtain import router as curtain_router
from crabagent.serve.deps import get_current_user


def _make_context(session_id: str = "sess-lock-test"):
    return SimpleNamespace(metadata={"session_id": session_id, "branch_id": "main"}, confirm_callback=None)


@pytest.mark.asyncio
async def test_session_locked_returns_waiting_unlock_without_tripping_breaker():
    ctx = _make_context("sess-lock-1")
    macos_computer._LOCK_PUSH_RECENT.clear()
    push_mock = AsyncMock(return_value=True)

    with (
        patch.object(
            macos_computer,
            "_bridge_request",
            return_value={"ok": False, "error": "precondition failed: session is locked"},
        ),
        patch("crabagent.core.push.PushNotification.send", push_mock),
        patch("crabagent.core.push.load_config", AsyncMock(return_value=SimpleNamespace(deep_link_base="https://mac.ts.net"))),
    ):
        for _ in range(4):
            res = await macos_computer._call_bridge("macos_activate", {"bundleId": "com.apple.TextEdit"}, ctx)
            assert res["ok"] is False
            assert res["status"] == "waiting_unlock"
            assert res["retryable"] is False
            assert "SESSION_LOCKED" in res["error"]

        # Let scheduled fire-and-forget push task run.
        await asyncio.sleep(0.05)

    # 3-strike breaker must NOT be tripped by lock-screen errors.
    assert get_session(ctx).failures == 0
    # Push notification must be deduped to 1 within the 10-minute window.
    assert push_mock.await_count == 1
    assert "Mac 已锁屏" in push_mock.await_args.args[0]


@pytest.mark.asyncio
async def test_curtain_app_denied_is_marked_non_retryable_and_not_counted_as_failure():
    ctx = _make_context("sess-curtain-deny")
    with patch.object(
        macos_computer,
        "_bridge_request",
        return_value={
            "ok": False,
            "error": (
                "precondition failed: CURTAIN_APP_DENIED: "
                "com.apple.Terminal is blocked while Privacy Curtain is active"
            ),
        },
    ):
        res = await macos_computer._call_bridge("macos_activate", {"bundleId": "com.apple.Terminal"}, ctx)

    assert res["ok"] is False
    assert res["status"] == "blocked"
    assert res["retryable"] is False
    assert "CURTAIN_APP_DENIED" in res["error"]
    assert macos_computer._is_stale_error(RuntimeError(res["error"])) is True


def test_curtain_api_without_desktop_bridge(monkeypatch):
    monkeypatch.delenv("CRAB_COLLAB_BROWSER_PORT", raising=False)
    monkeypatch.delenv("CRAB_COLLAB_BROWSER_TOKEN", raising=False)

    app = FastAPI()
    app.include_router(curtain_router, prefix="/api")
    app.dependency_overrides[get_current_user] = lambda: SimpleNamespace(id=1, username="tester")
    client = TestClient(app)

    r_status = client.get("/api/computer/curtain")
    assert r_status.status_code == 200
    body = r_status.json()
    assert body["ok"] is True
    assert body["supported"] is False
    assert body["curtain"]["active"] is False

    r_enter = client.post("/api/computer/curtain/enter", json={"ttl_seconds": 3600, "delay_ms": 0})
    assert r_enter.status_code == 503


def test_curtain_api_forwards_to_bridge(monkeypatch):
    monkeypatch.setenv("CRAB_COLLAB_BROWSER_PORT", "54321")
    monkeypatch.setenv("CRAB_COLLAB_BROWSER_TOKEN", "secret-token")

    calls = []

    def fake_bridge(command, payload=None, context=None):
        calls.append((command, payload))
        if command == "macos_curtain_status":
            return {"ok": True, "supported": True, "curtain": {"active": False}}
        if command == "macos_curtain_enter":
            return {"ok": True, "curtain": {"active": True, "remainingSeconds": 3600}}
        if command == "macos_curtain_exit":
            return {"ok": True, "wasActive": True, "locked": payload["lockScreen"], "curtain": {"active": False}}
        raise AssertionError(f"unexpected command {command}")

    app = FastAPI()
    app.include_router(curtain_router, prefix="/api")
    app.dependency_overrides[get_current_user] = lambda: SimpleNamespace(id=1, username="tester")
    client = TestClient(app)

    with patch("crabagent.serve.api.curtain._bridge_request", side_effect=fake_bridge):
        assert client.get("/api/computer/curtain").json()["curtain"]["active"] is False
        enter = client.post(
            "/api/computer/curtain/enter",
            json={"ttl_seconds": 3600, "delay_ms": 0, "subtitle": "工作中"},
        )
        assert enter.status_code == 200
        assert enter.json()["curtain"]["active"] is True
        ex = client.post("/api/computer/curtain/exit", json={"lock_screen": True})
        assert ex.status_code == 200
        assert ex.json()["locked"] is True

    assert calls == [
        ("macos_curtain_status", {}),
        ("macos_curtain_enter", {"ttlSeconds": 3600, "delayMs": 0, "subtitle": "工作中"}),
        ("macos_curtain_exit", {"lockScreen": True}),
    ]
