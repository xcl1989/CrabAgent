import asyncio
import base64
import struct
from datetime import datetime
from unittest.mock import AsyncMock

import pytest
from fastapi import HTTPException
from sqlalchemy import delete, select, update

from crabagent.core import database as d
from crabagent.core import memory_embed
from crabagent.core.agent import reflect
from crabagent.core.agent.session_memory import SessionMemory
from crabagent.serve.api import memory as api
from tests.test_memory_history import USER, stamp
from tests.test_session_memory_guard import add_source

M = d.AgentMemory


async def replace(sessions, keep, old):
    pair = api.ConflictChoice(keep=await stamp(sessions, keep), pause=await stamp(sessions, old))
    async with sessions() as db:
        return await api.resolve_conflict(pair, USER, db)


async def test_chain_multiple_predecessors_restore_and_delete(sessions, monkeypatch):
    monkeypatch.setattr(d, "agent_memory_vector_candidates", AsyncMock(return_value=[]))
    for key in ["old", "other", "middle", "latest"]:
        await add_source(sessions, key, "release bundle " + key)
    await replace(sessions, "middle", "old")
    await replace(sessions, "middle", "other")
    await replace(sessions, "latest", "middle")
    with pytest.raises(HTTPException):
        await replace(sessions, "old", "latest")
    mid = await stamp(sessions, "middle")
    async with sessions() as db:
        info = await api.memory_history(mid["uid"], USER, db)
        assert {(x["direction"], x["key"]) for x in info["relations"]} == {
            ("previous", "old"),
            ("previous", "other"),
            ("successor", "latest"),
        }
        memories = await SessionMemory(7, 0, "main", "").fresh_turn(db, "release bundle", "coder")
        assert [r.key for r, _ in memories] == ["latest"]
        assert not await db.scalar(select(M).where(*d.unreviewed_memory()))
    async with sessions.begin() as db:
        await db.execute(update(M).where(M.key == "old").values(recall_policy="query_only"))
        await db.execute(delete(M).where(M.key == "latest"))
    async with sessions() as db:
        rows = {r.key: r for r in await db.scalars(select(M))}
        assert not rows["old"].replaced_by_uid and not rows["middle"].replaced_by_uid
        assert rows["middle"].recall_policy == "manual"
        assert rows["other"].replaced_by_uid == mid["uid"]


async def test_suggestions_scope_model_and_legacy(sessions):
    async with sessions.begin() as db:
        for key, role, model in [
            ("a", "coder", "ok"),
            ("b", "coder", "ok"),
            ("c", "writer", "ok"),
            ("d", "coder", "old"),
        ]:
            row = M(user_id=7, scope="", agent_name=role, key=key, content=key, memory_type="team")
            db.add(row)
            await db.flush()
            db.add(
                d.MemoryEmbedding(
                    memory_id=row.id,
                    model_name=memory_embed.get_model_name() if model == "ok" else model,
                    embedding=base64.b64encode(struct.pack("ff", 1, 0)).decode(),
                )
            )
    uid = (await stamp(sessions, "a"))["uid"]
    async with sessions() as db:
        info = await api.memory_history(uid, USER, db)
        assert [i["entry"]["key"] for i in info["suggestions"]] == ["b"]
    with pytest.raises(HTTPException):
        await replace(sessions, "a", "c")


async def test_concurrent_preference_dedup_and_rejection(sessions, monkeypatch):
    monkeypatch.setattr(d, "async_session_factory", sessions)
    monkeypatch.setattr(d, "agent_memory_ensure_embedding", AsyncMock())
    pref = dict(category="workflow", content="用中文回复。")
    counts = await asyncio.gather(*(reflect.persist_preferences(7, [dict(pref, key=k)]) for k in ["alpha", "beta"]))
    assert sum(counts) == 1
    async with sessions() as db:
        key = (await db.scalars(select(M))).one().key
    monkeypatch.setattr(reflect, "_resolve_provider_and_params", AsyncMock(return_value=(None, None)))
    assert not await reflect.persist_preferences(7, [dict(pref, key=key, content="不要用中文回复")], model="test")
    async with sessions() as db:
        assert (await db.scalars(select(M))).one().content == pref["content"]


async def test_protected_records_not_compacted(sessions, monkeypatch, tmp_path):
    from crabagent.core.memory_compaction import compact_memories

    monkeypatch.setattr(d, "async_session_factory", sessions)
    monkeypatch.setattr("pathlib.Path.home", lambda: tmp_path)
    monkeypatch.setattr(
        "crabagent.core.memory_batch_merge.semantic_consolidate", AsyncMock(return_value={"status": "ok", "merged": 0})
    )
    for key in ("new", "old", "spare"):
        await add_source(sessions, key, key, created_at=datetime(2025, 1, 1), importance=0 if key != "spare" else 1)
    await replace(sessions, "new", "old")
    await compact_memories(7, high_water=3, target=1)
    async with sessions() as db:
        assert {"new", "old"} <= set(await db.scalars(select(M.key)))
