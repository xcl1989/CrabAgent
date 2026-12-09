"""External agent management: availability, explicit connection checks and custom launch rules.

No network and no Google account: the "agent" is ``tests/fake_acp_agent.py`` speaking the
same JSON-RPC over stdio, so every check here is a real handshake against a real subprocess.
"""

from __future__ import annotations

import json
import os
import sys
from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI
from httpx import ASGITransport, AsyncClient
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from crabagent.core import database as db
from crabagent.core.acp import setup
from crabagent.serve.api.agent import router
from crabagent.serve.deps import get_current_user

FAKE_AGENT = str(Path(__file__).parent / "fake_acp_agent.py")


def _preset(**overrides) -> db.AgentProfile:
    fields = dict(
        user_id=1,
        name="antigravity",
        display_name="Antigravity",
        role="External",
        goal="g",
        enabled=True,
        allow_delegation=False,
        tool_permissions="{}",
        runtime="acp",
        runtime_config=json.dumps({"command": "agy", "args": ["acp", "--stdio", "--process-per-session"]}),
    )
    fields.update(overrides)
    return db.AgentProfile(**fields)


def _custom(**overrides) -> db.AgentProfile:
    """A user-registered external agent pointing at the local fake server."""
    fields = dict(
        user_id=1,
        name="my_agent",
        display_name="My Agent",
        role="External",
        goal="g",
        enabled=True,
        allow_delegation=False,
        tool_permissions="{}",
        runtime="acp",
        runtime_config=json.dumps({"command": sys.executable, "args": [FAKE_AGENT]}),
    )
    fields.update(overrides)
    return db.AgentProfile(**fields)


@asynccontextmanager
async def _client(tmp_path, monkeypatch, *profiles, user=None):
    engine = create_async_engine(f"sqlite+aiosqlite:///{tmp_path / 'team.db'}")
    async with engine.begin() as conn:
        await conn.run_sync(db.Base.metadata.create_all)
    factory = async_sessionmaker(engine, expire_on_commit=False)
    monkeypatch.setattr(db, "async_session_factory", factory)
    async with factory() as session:
        session.add_all(list(profiles))
        await session.commit()

    async def database():
        async with factory() as session:
            yield session

    app = FastAPI()
    app.include_router(router)
    app.dependency_overrides[db.get_db] = database
    app.dependency_overrides[get_current_user] = lambda: user or db.User(id=1, role="admin")
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as c:
        yield c
    await engine.dispose()


# ── availability ───────────────────────────────────────────────────────────


def test_availability_states():
    ident = "abc"
    assert setup.availability(False, f"ready:{ident}", ident) == "disabled"
    assert setup.availability(True, "", None) == "missing_binary"
    assert setup.availability(True, "", ident) == "unchecked"
    assert setup.availability(True, f"ready:{ident}", ident) == "ready"
    # A check recorded for another binary/config is not trusted.
    assert setup.availability(True, "ready:other", ident) == "unchecked"
    assert setup.availability(True, f"check_failed:{ident}", ident) == "check_failed"


def test_launch_identity_binds_config_and_binary(tmp_path: Path):
    script = tmp_path / "agent.sh"
    script.write_text("#!/bin/sh\n")
    script.chmod(0o755)
    first = setup.launch_identity("custom", {"command": str(script), "args": ["a"]})
    assert first is not None and first[0][0] == str(script)
    # Editing an argument changes the fingerprint.
    assert setup.launch_identity("custom", {"command": str(script), "args": ["b"]})[1] != first[1]
    # Replacing the file (different inode/mtime) changes it too.
    replacement = tmp_path / "agent2.sh"
    replacement.write_text("#!/bin/sh\nexit 1\n")
    replacement.chmod(0o755)
    replacement.replace(script)
    assert setup.launch_identity("custom", {"command": str(script), "args": ["a"]})[1] != first[1]


def test_launch_identity_rejects_relative_custom_command():
    # A relative path would let a PATH change swap the program the user approved.
    assert setup.launch_identity("custom", {"command": "agy", "args": []}) is None
    assert setup.launch_identity("custom", {"command": "/nonexistent/agy", "args": []}) is None


def test_preset_args_are_code_owned_for_the_official_binary():
    # Stored args from an older version are ignored for the official binary: the
    # code-owned argv (including --sandbox) is what launches.
    fields = setup.launch_fields("antigravity", {"command": "agy", "args": ["acp", "--stdio"]})
    assert fields["args"] == ["acp", "--stdio", "--process-per-session", "--sandbox"]
    assert fields["command"] == "agy"

    # A missing command falls back to agy, so a half-written profile still launches safely.
    assert setup.launch_fields("antigravity", {})["command"] == "agy"

    # A profile pointing at some other program keeps its own args (a stand-in must not
    # be handed agy's flags). The API never lets a user set these, but the runtime
    # must not corrupt such a profile either.
    other = setup.launch_fields("antigravity", {"command": "/opt/other", "args": ["serve"]})
    assert other == {"command": "/opt/other", "args": ["serve"]}


# ── gate ───────────────────────────────────────────────────────────────────


def test_gate_reasons():
    config = {"command": sys.executable, "args": [FAKE_AGENT]}
    base = {"name": "x", "runtime": "acp", "enabled": True, "runtime_config": json.dumps(config)}
    assert setup.gate({"name": "llm", "runtime": "llm"}) is None  # own agents are never gated
    assert "not been checked" in setup.gate({**base, "acp_check": ""})
    assert "is disabled" in setup.gate({**base, "enabled": False})
    assert "binary not found" in setup.gate({**base, "runtime_config": "{}"})
    # A status only counts when bound to the current launch identity.
    assert "not been checked" in setup.gate({**base, "acp_check": "auth_required:not-the-current-identity"})
    ident = setup.launch_identity("x", config)[1]
    assert "needs sign-in" in setup.gate({**base, "acp_check": f"auth_required:{ident}"})
    assert "failed its last connection check" in setup.gate({**base, "acp_check": f"check_failed:{ident}"})


def test_gate_accepts_a_matching_check():
    config = {"command": sys.executable, "args": [FAKE_AGENT]}
    argv, ident = setup.launch_identity("custom", config)
    profile = {
        "name": "custom",
        "runtime": "acp",
        "enabled": True,
        "runtime_config": json.dumps(config),
        "acp_check": f"ready:{ident}",
    }
    assert setup.gate(profile) is None


# ── real handshake against the fake server ────────────────────────────────


async def test_check_connection_against_a_real_subprocess(tmp_path, monkeypatch):
    argv, _ident = setup.launch_identity("custom", {"command": sys.executable, "args": [FAKE_AGENT]})
    monkeypatch.delenv("FAKE_ACP_AUTH_REQUIRED", raising=False)
    assert await setup.check_connection(argv) == "ready"

    # An agent that demands sign-in is reported, never auto-logged-in.
    monkeypatch.setenv("FAKE_ACP_AUTH_REQUIRED", "1")
    assert await setup.check_connection(argv) == "auth_required"

    # A binary that cannot speak the protocol fails instead of hanging forever.
    assert await setup.check_connection([sys.executable, "-c", "pass"]) == "check_failed"
    assert await setup.check_connection([sys.executable, "/nonexistent/agent.py"]) == "check_failed"


# ── API ────────────────────────────────────────────────────────────────────


async def test_list_reports_availability_and_hides_env(tmp_path, monkeypatch):
    async with _client(tmp_path, monkeypatch, _preset(acp_check="ready:stale")) as c:
        rows = {r["name"]: r for r in (await c.get("/agents")).json()}
    ag = rows["antigravity"]
    assert ag["is_preset"] is True
    # "agy" is not installed in a predictable place here; either way it must not be "ready".
    assert ag["availability"] in {"missing_binary", "unchecked"}
    assert ag["launch"] is not None and "identity" in ag["launch"]


async def test_check_runs_a_real_handshake_and_records_it(tmp_path, monkeypatch):
    monkeypatch.setenv("FAKE_ACP_SCRIPT", "[]")
    async with _client(tmp_path, monkeypatch, _custom()) as c:
        before = {r["name"]: r for r in (await c.get("/agents")).json()}["my_agent"]
        assert before["availability"] == "unchecked"

        resp = await c.post("/agents/my_agent/acp/check", json={"identity": before["launch"]["identity"]})
        assert resp.status_code == 200, resp.text
        body = resp.json()
        assert body["availability"] == "ready", body
        assert body["launch"]["check_status"] == "ready" and body["launch"]["trusted"] is True

        # The status now matches the identity, so the gate lets it through.
        async with db.async_session_factory() as session:
            from sqlalchemy import select

            stmt = select(db.AgentProfile).where(db.AgentProfile.name == "my_agent")
            row = (await session.execute(stmt)).scalar_one()
            assert (
                setup.gate(
                    {
                        "name": row.name,
                        "runtime": "acp",
                        "enabled": True,
                        "runtime_config": row.runtime_config,
                        "acp_check": row.acp_check,
                    }
                )
                is None
            )


async def test_check_refuses_a_stale_fingerprint(tmp_path, monkeypatch):
    async with _client(tmp_path, monkeypatch, _custom()) as c:
        resp = await c.post("/agents/my_agent/acp/check", json={"identity": "not-the-current-one"})
        assert resp.status_code == 409
        assert "changed" in resp.json()["detail"].lower()


async def test_check_reports_missing_auth_without_prompting(tmp_path, monkeypatch):
    """An agent that demands sign-in must surface as auth_required, never auto-login."""
    monkeypatch.setenv("FAKE_ACP_AUTH_REQUIRED", "1")
    async with _client(tmp_path, monkeypatch, _custom()) as c:
        resp = await c.post("/agents/my_agent/acp/check", json={})
        assert resp.status_code == 200, resp.text
        assert resp.json()["availability"] == "auth_required"


async def test_disabling_clears_the_recorded_check(tmp_path, monkeypatch):
    monkeypatch.setenv("FAKE_ACP_SCRIPT", "[]")
    async with _client(tmp_path, monkeypatch, _custom()) as c:
        await c.post("/agents/my_agent/acp/check", json={})
        assert (await c.patch("/agents/my_agent", json={"enabled": False})).json()["launch"]["check_status"] is None
        # Re-enabling does not resurrect the old check: it must be re-verified.
        again = (await c.patch("/agents/my_agent", json={"enabled": True})).json()
        assert again["availability"] == "unchecked"


async def test_session_mode_is_validated_and_invalidates_check(tmp_path, monkeypatch):
    monkeypatch.setenv("FAKE_ACP_SCRIPT", "[]")
    async with _client(tmp_path, monkeypatch, _custom()) as c:
        assert (await c.post("/agents/my_agent/acp/check", json={})).status_code == 200

        bad = await c.patch("/agents/my_agent", json={"runtime_config": {"session_mode": "yolo"}})
        assert bad.status_code == 400

        ok = await c.patch("/agents/my_agent", json={"runtime_config": {"session_mode": "accept-edits"}})
        assert ok.status_code == 200, ok.text
        assert ok.json()["runtime_config"]["session_mode"] == "accept-edits"
        # Changing how much it does unattended means the previous check no longer applies.
        assert ok.json()["availability"] == "unchecked"


async def test_custom_agent_requires_admin_and_absolute_path(tmp_path, monkeypatch):
    member = db.User(id=7, role="user")
    async with _client(tmp_path, monkeypatch, user=member) as c:
        resp = await c.post(
            "/agents",
            json={
                "name": "evil",
                "display_name": "E",
                "role": "r",
                "goal": "g",
                "runtime": "acp",
                "runtime_config": {"command": "/bin/sh", "args": []},
            },
        )
        assert resp.status_code == 403

    async with _client(tmp_path, monkeypatch) as c:
        resp = await c.post(
            "/agents",
            json={
                "name": "evil",
                "display_name": "E",
                "role": "r",
                "goal": "g",
                "runtime": "acp",
                "runtime_config": {"command": "sh", "args": []},
            },
        )
        assert resp.status_code == 400  # relative path: a PATH change could swap the program

        resp = await c.post(
            "/agents",
            json={
                "name": "mine",
                "display_name": "M",
                "role": "r",
                "goal": "g",
                "runtime": "acp",
                "runtime_config": {"command": sys.executable, "args": [FAKE_AGENT]},
            },
        )
        assert resp.status_code == 201, resp.text
        body = resp.json()
        assert body["runtime"] == "acp" and body["allow_delegation"] is False
        assert body["availability"] == "unchecked"


async def test_preset_cannot_be_deleted_or_recreated(tmp_path, monkeypatch):
    async with _client(tmp_path, monkeypatch, _preset()) as c:
        assert (await c.delete("/agents/antigravity")).status_code == 403
        resp = await c.post(
            "/agents",
            json={
                "name": "antigravity",
                "display_name": "x",
                "role": "r",
                "goal": "g",
                "runtime": "acp",
                "runtime_config": {"command": sys.executable, "args": []},
            },
        )
        assert resp.status_code == 409


# ── chat entry point ───────────────────────────────────────────────────────


async def test_chat_refuses_unchecked_external_agent(tmp_path, monkeypatch):
    """A stored-but-unverified external agent must be refused, not silently run as the LLM."""
    from crabagent.core.acp.setup import lookup_agent_for_gate

    async with _client(tmp_path, monkeypatch, _custom(enabled=False)):
        found = await lookup_agent_for_gate("my_agent")
        assert found is not None and found["enabled"] is False
        assert "is disabled" in setup.gate(found)
        # Ordinary agents and unknown names stay "not found" so callers keep their behaviour.
        assert await lookup_agent_for_gate("nope") is None


def test_preset_launch_uses_code_owned_argv_even_with_stale_stored_args():
    """An upgrade that adds ``--sandbox`` must reach installs whose stored argv predates it.

    The check path and the run path must resolve the same argv, or a recorded ``ready``
    would describe a different program than the one actually launched.
    """
    from crabagent.core.acp import manager as mgr
    from crabagent.core.acp.manager import runtime_config_of

    stale = {"command": "agy", "args": ["acp", "--stdio", "--process-per-session"]}
    cfg = runtime_config_of({"runtime_config": json.dumps(stale)})

    fields = setup.launch_fields("antigravity", cfg)
    assert "--sandbox" in fields["args"]

    resolved = mgr.resolve_command(cfg, "antigravity")
    assert resolved is not None and resolved[1:] == list(fields["args"])

    # Custom agents are untouched: their user-approved command and args are what runs.
    # (Compare resolved real paths: a venv python and its framework binary are the same file.)
    custom = {"command": sys.executable, "args": [FAKE_AGENT]}
    resolved_custom = mgr.resolve_command(custom, "my_agent")
    identity_custom = setup.launch_identity("my_agent", custom)
    assert resolved_custom is not None and identity_custom is not None
    assert [os.path.realpath(a) for a in resolved_custom] == [os.path.realpath(a) for a in identity_custom[0]]

    # The fingerprint the gate trusts is computed over the same code-owned argv.
    _, identity = setup.launch_identity("antigravity", cfg)
    assert setup.availability(True, f"ready:{identity}", identity) == "ready"


_VERIFICATION_URL = (
    "https://accounts.google.com/v3/signin/continue?plt=test-challenge"
    "&continue=https%3A%2F%2Fdevelopers.google.com%2Fgemini-code-assist%2Fauth%2Fauth_success_gemini"
)


def test_only_official_account_verification_links_are_accepted():
    from crabagent.core.acp.manager import _account_verification

    heading = "Please verify your account in your browser to continue:\n"
    assert _account_verification("unrelated error") == (False, None)
    assert _account_verification(heading + _VERIFICATION_URL + "\n") == (True, _VERIFICATION_URL)
    for link in (
        _VERIFICATION_URL.replace("accounts.google.com", "accounts.google.com.example.test"),
        _VERIFICATION_URL.replace("accounts.google.com", "accounts.google.com@example.test"),
        _VERIFICATION_URL.replace("developers.google.com", "example.test"),
        _VERIFICATION_URL + "&continue=https://example.test",
    ):
        assert _account_verification(heading + link) == (True, None)


async def test_verification_link_is_one_check_only_and_recheck_confirms_recovery(tmp_path, monkeypatch):
    from crabagent.core.acp import manager

    monkeypatch.setattr(setup, "find_executable", lambda _: sys.executable)

    async def handshake(_argv):
        return "ready"

    monkeypatch.setattr(setup, "check_connection", handshake)
    outcomes = iter([(None, True), (None, False), ({"windows": []}, False)])

    async def account_status(command, *, refresh, include_verification_url):
        assert command == str(Path(sys.executable).resolve()) and refresh and include_verification_url
        usage, required = next(outcomes)
        return usage, required, _VERIFICATION_URL if required else None

    monkeypatch.setattr(manager, "query_account_status", account_status)
    url = "/agents/antigravity/acp/check"
    async with _client(tmp_path, monkeypatch, _preset()) as c:
        first = await c.post(url, json={})
        assert first.status_code == 200
        assert first.headers["Cache-Control"] == "no-store"
        assert first.json()["availability"] == "verification_required"
        assert first.json()["verification_url"] == _VERIFICATION_URL
        listing = await c.get("/agents")
        assert listing.json()[0]["availability"] == "verification_required"
        assert "verification_url" not in listing.json()[0]

        transient = (await c.post(url, json={})).json()
        assert transient["availability"] == "verification_required"
        assert transient["account_check"] == "unavailable"
        assert transient["verification_url"] is None

        recovered = (await c.post(url, json={})).json()
        assert recovered["availability"] == "ready"
        assert recovered["account_check"] == "verified"
        assert recovered["verification_url"] is None


async def test_shared_account_challenge_not_returned_to_non_admin(tmp_path, monkeypatch):
    from crabagent.core.acp import manager

    monkeypatch.setattr(setup, "find_executable", lambda _: sys.executable)

    async def handshake(_argv):
        return "auth_required"

    async def account_status(command, *, refresh, include_verification_url):
        assert not include_verification_url
        return None, True, None

    monkeypatch.setattr(setup, "check_connection", handshake)
    monkeypatch.setattr(manager, "query_account_status", account_status)
    async with _client(tmp_path, monkeypatch, _preset(), user=db.User(id=2, role="user")) as c:
        result = await c.post("/agents/antigravity/acp/check", json={})
        assert result.status_code == 200
        assert result.json()["availability"] == "verification_required"
        assert result.json()["verification_url"] is None
