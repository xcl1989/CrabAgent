from types import SimpleNamespace
from unittest.mock import AsyncMock

import pytest
from fastapi import HTTPException
from sqlalchemy import delete, select, update

from crabagent.core.database import AgentMemory, MemoryRevision
from crabagent.serve.api import memory as api
from tests.test_session_memory_guard import add_source

USER = SimpleNamespace(id=7)


async def stamp(sessions, key):
    async with sessions() as db:
        row = await db.scalar(select(AgentMemory).where(AgentMemory.key == key))
        return dict(uid=row.memory_uid, revision=row.content_revision, epoch=row.visibility_epoch)


async def test_restore_body_as_new_revision_and_reject_stale_editor(sessions, monkeypatch):
    monkeypatch.setattr(api, "agent_memory_ensure_embedding", AsyncMock())
    await add_source(sessions, "rule", "old", recall_policy="manual", summary="prior")
    original = await stamp(sessions, "rule")
    async with sessions() as db:
        await api.change_content(api.ContentChange(**original, content="new"), USER, db)
    with pytest.raises(HTTPException) as exc:
        async with sessions() as db:
            await api.change_content(api.ContentChange(**original, content="late"), USER, db)
    assert exc.value.status_code == 409
    second = await stamp(sessions, "rule")
    async with sessions() as db:
        await api.change_content(api.ContentChange(**second, restore=1), USER, db)
    async with sessions() as db:
        info = await api.memory_history(original["uid"], USER, db)
        assert info["current"]["revision"] == 3 and info["current"]["content"] == "old"
        assert not info["current"]["summary"] and info["current"]["recall_policy"] == "manual"
        assert [i["content"] for i in info["history"]] == ["new", "old"]
        with pytest.raises(HTTPException) as exc:
            await api.memory_history(original["uid"], SimpleNamespace(id=8), db)
        assert exc.value.status_code == 404
    assert api.agent_memory_ensure_embedding.await_count == 2


async def test_history_retention_and_delete_are_transactional(sessions):
    await add_source(sessions, "note", "zero")
    async with sessions.begin() as db:
        for i in range(24):
            await db.execute(update(AgentMemory).values(content=str(i)))
        await db.execute(update(AgentMemory).values(access_count=5))
    async with sessions() as db:
        assert list(await db.scalars(select(MemoryRevision.revision).order_by(MemoryRevision.revision))) == list(
            range(5, 25)
        )
        await db.execute(delete(AgentMemory))
        assert not await db.scalar(select(MemoryRevision))
        await db.rollback()
        assert await db.scalar(select(MemoryRevision))


async def test_conflict_choice_checks_both_stamps_and_visibility(sessions):
    for key, agent, user in [("new", "coder", 7), ("old", "coder", 7), ("other", "writer", 7), ("foreign", "coder", 8)]:
        await add_source(sessions, key, key, user_id=user, scope="agent", workspace_path="/a", agent_name=agent)
    new = await stamp(sessions, "new")
    old = await stamp(sessions, "old")
    for keep in [await stamp(sessions, "other"), await stamp(sessions, "foreign"), {**new, "revision": 2}]:
        with pytest.raises(HTTPException) as exc:
            async with sessions() as db:
                await api.resolve_conflict(api.ConflictChoice(keep=keep, pause=old), USER, db)
        assert exc.value.status_code == 409
    async with sessions() as db:
        await api.resolve_conflict(api.ConflictChoice(keep=new, pause=old), USER, db)
    async with sessions() as db:
        assert list(await db.scalars(select(AgentMemory.key).where(AgentMemory.recall_policy == "manual"))) == ["old"]
        assert not await db.scalar(select(MemoryRevision))
