import time
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import AsyncMock

import pytest
from fastapi import HTTPException
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from crabagent.core.database import Base
from crabagent.serve.services.conversation import create_conversation
from crabagent.serve.services.voice_session import VoiceExecution, VoiceRoute, personal_workspace, route_voice


@pytest.fixture
async def db(tmp_path, monkeypatch):
    monkeypatch.setattr(Path, "home", lambda: tmp_path)
    from crabagent.core.agent import agents, loop
    from crabagent.serve.api import provider

    monkeypatch.setattr(loop, "_get_default_model_settings", AsyncMock(return_value=("global", "primary")))
    monkeypatch.setattr(
        loop, "_resolve_provider", AsyncMock(side_effect=lambda name: SimpleNamespace(name=name, provider_type="test"))
    )
    monkeypatch.setattr(
        provider,
        "get_provider_models",
        AsyncMock(return_value=[{"id": "global"}, {"id": "fast", "reasoning_efforts": ["high"]}]),
    )
    monkeypatch.setattr(
        agents, "get_agent", AsyncMock(side_effect=lambda name: {"runtime": "llm" if name == "coder" else "acp"})
    )
    engine = create_async_engine(f"sqlite+aiosqlite:///{tmp_path / 'voice.db'}")
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
    async with async_sessionmaker(engine, expire_on_commit=False)() as session:
        yield session
    await engine.dispose()


async def test_personal_isolated_and_preserves_existing_rules(db):
    req = VoiceRoute(app="com.apple.Safari", title="摘要")
    a, created = await route_voice(db, 1, req)
    folder = personal_workspace(1)
    assert created and a.source == "voice" and Path(a.workspace) == folder
    assert (folder / "成果").is_dir() and (folder / ".crabagent/tmp").is_dir()
    (folder / "AGENTS.md").write_text("user rules")
    a.voice_finished = time.time()
    await db.commit()
    assert await route_voice(db, 1, req) == (a, False)
    assert (folder / "AGENTS.md").read_text() == "user rules"
    assert (await route_voice(db, 1, VoiceRoute(app="com.apple.Mail")))[1]
    assert (await route_voice(db, 1, VoiceRoute(strategy="recent", app="com.apple.Mail"))) == (a, False)
    other, created = await route_voice(db, 2, req)
    assert created and other.workspace != a.workspace
    assert (await route_voice(db, 1, VoiceRoute(strategy="new", app=req.app)))[1]
    a.voice_finished -= 901
    await db.commit()
    assert (await route_voice(db, 1, req))[1]
    assert await route_voice(db, 1, VoiceRoute(app=req.app, minutes=30)) == (a, False)
    a.archived = True
    await db.commit()
    with pytest.raises(HTTPException):
        await route_voice(db, 1, VoiceRoute(strategy="recent", explicit=True))


async def test_follow_fixed_and_current(db, tmp_path):
    main = await create_conversation(db, 1, workspace=str(tmp_path))
    current = VoiceRoute(strategy="current", current=main.session_id)
    assert await route_voice(db, 1, current) == (main, False)
    with pytest.raises(HTTPException):
        await route_voice(db, 2, current)
    fixed = VoiceRoute(space="fixed", workspace=str(tmp_path), app="test")
    with pytest.raises(HTTPException):
        await route_voice(db, 2, fixed)
    a, created = await route_voice(db, 1, fixed)
    assert created and a.workspace == main.workspace and a != main
    a.voice_finished = time.time()
    await db.commit()
    assert await route_voice(db, 1, VoiceRoute(space="follow", current=main.session_id, app="test")) == (a, False)
    assert (await route_voice(db, 1, VoiceRoute(app="test")))[1]


async def test_voice_execution_locked_and_current_override(db):
    from crabagent.serve.api.session import voice_route

    user = SimpleNamespace(id=1)
    first = await voice_route(VoiceRoute(app="a"), user, db)
    assert first["execution"] == VoiceExecution(model="global", provider="primary")
    choice = VoiceExecution(model="fast", provider="other", agent="coder", effort="high")
    second = await voice_route(VoiceRoute(app="b", execution=choice), user, db)
    assert second["execution"] == choice
    sid = second["session"].session_id
    from crabagent.serve.services.conversation import update_conversation

    await update_conversation(db, sid, voice_finished=time.time())
    resumed = await voice_route(VoiceRoute(strategy="recent"), user, db)
    assert resumed["execution"] == choice and not resumed["created"]
    main = await voice_route(VoiceRoute(strategy="current", current=sid, execution=first["execution"]), user, db)
    assert main["execution"] == first["execution"]


@pytest.mark.parametrize("patch", [{"model": "gone"}, {"agent": "external"}, {"effort": "low"}, {"provider": ""}])
async def test_voice_invalid_execution_never_falls_back(db, patch):
    from crabagent.serve.services.conversation import list_conversations

    choice = VoiceExecution(model="fast", provider="other").model_copy(update=patch)
    with pytest.raises(HTTPException) as err:
        await route_voice(db, 1, VoiceRoute(execution=choice))
    assert err.value.status_code == 409
    assert not await list_conversations(db, 1)


async def test_disabled_provider_does_not_try_global(db, monkeypatch):
    from crabagent.core.agent import loop

    disabled = AsyncMock(side_effect=ValueError("disabled"))
    monkeypatch.setattr(loop, "_resolve_provider", disabled)
    with pytest.raises(HTTPException):
        await route_voice(db, 1, VoiceRoute(execution=VoiceExecution(model="fast", provider="gone")))
    disabled.assert_awaited_once_with("gone")


async def test_voice_ready_acp_agent_creates_and_resumes(db, monkeypatch):
    from crabagent.core.acp import manager as acp_manager
    from crabagent.core.acp import setup as acp_setup
    from crabagent.core.agent import agents
    from crabagent.serve.api.session import voice_route
    from crabagent.serve.services.conversation import update_conversation

    monkeypatch.setattr(
        agents,
        "get_agent",
        AsyncMock(
            return_value={
                "name": "antigravity",
                "runtime": "acp",
                "enabled": True,
                "model": "gemini-helium",
                "runtime_config": {"command": "agy", "default_model": "gemini-helium"},
            }
        ),
    )
    monkeypatch.setattr(acp_setup, "gate", lambda _profile: None)
    monkeypatch.setattr(
        acp_manager,
        "list_available_models",
        AsyncMock(
            return_value={
                "models": [{"id": "gemini-helium", "name": "Gemini Helium"}],
                "thinking_levels": ["low", "medium", "high"],
            }
        ),
    )

    user = SimpleNamespace(id=1)
    choice = VoiceExecution(model="gemini-helium", provider="", agent="antigravity", effort="low")
    first = await voice_route(VoiceRoute(app="com.apple.Safari", execution=choice), user, db)
    assert first["created"] is True
    assert first["execution"] == choice

    sid = first["session"].session_id
    await update_conversation(db, sid, voice_finished=time.time())
    resumed = await voice_route(VoiceRoute(strategy="recent"), user, db)
    assert resumed["created"] is False
    assert resumed["execution"] == choice

    # Unknown ACP model or unsupported thinking level still raises 409
    with pytest.raises(HTTPException) as bad_model:
        await voice_route(
            VoiceRoute(app="com.apple.Notes", execution=VoiceExecution(model="unknown", agent="antigravity")),
            user,
            db,
        )
    assert bad_model.value.status_code == 409

    with pytest.raises(HTTPException) as bad_effort:
        await voice_route(
            VoiceRoute(
                app="com.apple.Notes",
                execution=VoiceExecution(model="gemini-helium", agent="antigravity", effort="max"),
            ),
            user,
            db,
        )
    assert bad_effort.value.status_code == 409
