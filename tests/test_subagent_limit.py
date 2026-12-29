import asyncio
from types import SimpleNamespace
from unittest.mock import AsyncMock

import pytest
from fastapi import HTTPException
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from crabagent.core import database
from crabagent.core.agent import agents, background, background_group
from crabagent.core.agent import subagent_limit as limits
from crabagent.core.agent.tools.agent import delegate_parallel
from crabagent.serve.api.settings import UpdateSettingsRequest, update_settings


async def test_resize_and_cancel_across_foreground_and_background(monkeypatch):
    gate = limits.AgentGate()
    gate.resize(1)
    monkeypatch.setattr(limits, "gate", gate)
    monkeypatch.setattr(database, "run_record_create", AsyncMock(return_value=1))
    monkeypatch.setattr(background, "_set", AsyncMock(return_value=True))
    started = asyncio.Queue()
    release = asyncio.Event()

    async def spawn(agent, task, ctx, **kwargs):
        started.put_nowait(task)
        await release.wait()
        return agents.BackgroundAgentResult("succeeded", "ok")

    monkeypatch.setattr(agents, "spawn_sub_agent", spawn)
    ctx = SimpleNamespace(metadata={}, event_bus=SimpleNamespace(emit=AsyncMock()))
    async with asyncio.timeout(3):
        job = asyncio.create_task(background._run("job", ctx, "agent", "bg"))
        assert await started.get() == "bg"
        pipeline = asyncio.create_task(
            delegate_parallel([{"agent_name": "agent", "task": str(i)} for i in range(5)], ctx)
        )
        await asyncio.sleep(0.01)
        assert started.empty()
        gate.resize(2)
        await started.get()
        assert gate.active == 2
        gate.resize(1)
        job.cancel()
        with pytest.raises(asyncio.CancelledError):
            await job
        await asyncio.sleep(0)
        assert gate.active == 1 and started.empty()
        release.set()
        assert "5/5 succeeded" in await pipeline
        assert gate.active == 0


async def test_admin_save_and_restore(monkeypatch):
    engine = create_async_engine("sqlite+aiosqlite://")
    factory = async_sessionmaker(engine, expire_on_commit=False)
    monkeypatch.setattr(database, "async_session_factory", factory)
    original = limits.gate.limit
    try:
        async with engine.begin() as conn:
            await conn.run_sync(database.Base.metadata.create_all)
        async with factory() as db:

            async def save(value, role="admin"):
                return await update_settings(
                    UpdateSettingsRequest(settings={limits.KEY: value}), SimpleNamespace(role=role, id=1), db
                )

            for value in ("0", "33", "3.5", "abc"):
                with pytest.raises(HTTPException) as exc:
                    await save(value)
                assert exc.value.status_code == 422
            with pytest.raises(HTTPException) as exc:
                await save("12", "member")
            assert exc.value.status_code == 403
            assert (await save("12"))[limits.KEY] == "12"
            assert limits.gate.limit == 12
        limits.configure(1)
        await limits.restore()
        assert limits.gate.limit == background.MAX_ACTIVE_JOBS == background_group.MAX_PARALLEL_STEPS == 12
    finally:
        limits.configure(original)
        await engine.dispose()
