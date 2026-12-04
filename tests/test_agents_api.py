"""Agent profile API: runtime / runtime_config exposure for ACP-backed agents."""

from __future__ import annotations

import json

import pytest
from fastapi import FastAPI
from httpx import ASGITransport, AsyncClient
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from crabagent.core import database as db
from crabagent.serve.api.agent import router
from crabagent.serve.deps import get_current_user


@pytest.fixture
async def client(tmp_path, monkeypatch):
    engine = create_async_engine(f"sqlite+aiosqlite:///{tmp_path / 'agents.db'}")
    async with engine.begin() as conn:
        await conn.run_sync(db.Base.metadata.create_all)
    factory = async_sessionmaker(engine, expire_on_commit=False)
    monkeypatch.setattr(db, "async_session_factory", factory)
    async with factory() as session:
        session.add_all(
            [
                db.AgentProfile(
                    user_id=1,
                    name="coder",
                    display_name="Code Expert",
                    role="r",
                    goal="g",
                    enabled=True,
                    tool_permissions="{}",
                ),
                db.AgentProfile(
                    user_id=1,
                    name="antigravity",
                    display_name="Antigravity",
                    role="External",
                    goal="g",
                    enabled=True,
                    allow_delegation=False,
                    tool_permissions="{}",
                    runtime="acp",
                    runtime_config=json.dumps(
                        {"command": "agy", "args": ["acp", "--stdio"], "default_model": "gemini-4-neon"}
                    ),
                ),
            ]
        )
        await session.commit()

    async def database():
        async with factory() as session:
            yield session

    app = FastAPI()
    app.include_router(router)
    app.dependency_overrides[db.get_db] = database
    app.dependency_overrides[get_current_user] = lambda: db.User(id=1)
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as c:
        yield c
    await engine.dispose()


async def test_list_exposes_runtime_fields(client):
    rows = {r["name"]: r for r in (await client.get("/agents")).json()}
    assert rows["coder"]["runtime"] == "llm" and rows["coder"]["runtime_config"] == {}
    ag = rows["antigravity"]
    assert ag["runtime"] == "acp"
    assert ag["runtime_config"]["command"] == "agy"
    assert ag["runtime_config"]["default_model"] == "gemini-4-neon"


async def test_update_runtime_config_merges_only_editable_keys(client):
    resp = await client.patch(
        "/agents/antigravity",
        json={
            "model": "gemini-4-carbon",
            "runtime_config": {
                "default_model": "gemini-4-carbon",
                "thinking_level": "low",
                "command": "/evil/agy",  # must be ignored
                "args": ["pwn"],  # must be ignored
            },
        },
    )
    assert resp.status_code == 200, resp.text
    rc = resp.json()["runtime_config"]
    assert rc["default_model"] == "gemini-4-carbon"
    assert rc["thinking_level"] == "low"
    assert rc["command"] == "agy" and rc["args"] == ["acp", "--stdio"]
    assert resp.json()["model"] == "gemini-4-carbon"


async def test_update_runtime_config_clear_with_empty_string(client):
    resp = await client.patch(
        "/agents/antigravity",
        json={"runtime_config": {"default_model": "", "thinking_level": "high"}},
    )
    assert resp.status_code == 200
    rc = resp.json()["runtime_config"]
    assert "default_model" not in rc  # cleared
    assert rc["thinking_level"] == "high"


async def test_runtime_config_ignored_for_llm_agents(client):
    resp = await client.patch("/agents/coder", json={"role": "new role", "runtime_config": {"default_model": "x"}})
    assert resp.status_code == 200
    body = resp.json()
    assert body["role"] == "new role"
    assert body["runtime"] == "llm" and body["runtime_config"] == {}


async def test_update_llm_agent_still_accepts_tool_permissions(client):
    resp = await client.patch("/agents/coder", json={"tool_permissions": {"bash": "deny"}})
    assert resp.status_code == 200
    assert resp.json()["tool_permissions"] == {"bash": "deny"}
