import json
from types import SimpleNamespace

import pytest
from sqlalchemy import select
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from crabagent.core import database, provider_store
from crabagent.core.agent import memory_merge, reflect


@pytest.mark.asyncio
async def test_semantic_merge_scope_and_conflict(tmp_path, monkeypatch):
    engine = create_async_engine(f"sqlite+aiosqlite:///{tmp_path / 'merge.db'}")
    async with engine.begin() as conn:
        await conn.run_sync(database.AgentMemory.__table__.create)
        await conn.run_sync(database.MemoryEmbedding.__table__.create)
    sessions = async_sessionmaker(engine, expire_on_commit=False)
    monkeypatch.setattr(database, "async_session_factory", sessions)
    async with sessions() as db:
        db.add_all([
            database.AgentMemory(user_id=1, memory_type="user_preference", key="old", category="format",
                                 scope="global", workspace_path="", agent_name="", content="Use compact replies"),
            database.AgentMemory(user_id=2, memory_type="user_preference", key="other", category="format",
                                 scope="global", workspace_path="", agent_name="", content="Use compact replies"),
        ])
        await db.commit()
    async def provider():
        return SimpleNamespace(provider_type="openai")
    monkeypatch.setattr(reflect, "get_default_provider", provider)
    async def params(_):
        return {"api_key": "test"}
    async def similar(*args):
        return 0.95
    async def response(**kwargs):
        return SimpleNamespace(choices=[SimpleNamespace(message=SimpleNamespace(content=json.dumps({
            "merge": True, "content": "Use compact replies and include actionable next steps."})))])
    monkeypatch.setattr(provider_store, "resolve_litellm_params", params)
    monkeypatch.setattr(memory_merge, "embedding_similarity_score", similar)
    monkeypatch.setattr(memory_merge.litellm, "acompletion", response)
    pref = {"category": "format", "content": "Keep responses brief and include next steps"}
    assert await memory_merge.merge_preference(1, pref, "test")
    async with sessions() as db:
        rows = (await db.execute(select(database.AgentMemory).order_by(database.AgentMemory.user_id))).scalars().all()
        assert "next steps" in rows[0].content
        assert rows[1].content == "Use compact replies"
    async def reject(**kwargs):
        return SimpleNamespace(choices=[SimpleNamespace(message=SimpleNamespace(content='{"merge":false}'))])
    monkeypatch.setattr(memory_merge.litellm, "acompletion", reject)
    assert not await memory_merge.merge_preference(1, pref, "test")
    await engine.dispose()


@pytest.mark.asyncio
async def test_semantic_merge_skips_retired_provider_and_rebuilds_embedding(tmp_path, monkeypatch):

    engine = create_async_engine(f"sqlite+aiosqlite:///{tmp_path / 'merge2.db'}")
    async with engine.begin() as conn:
        await conn.run_sync(database.AgentMemory.__table__.create)
        await conn.run_sync(database.MemoryEmbedding.__table__.create)
    sessions = async_sessionmaker(engine, expire_on_commit=False)
    monkeypatch.setattr(database, "async_session_factory", sessions)
    async with sessions() as db:
        db.add(
            database.AgentMemory(
                user_id=1,
                memory_type="user_preference",
                key="user_pref:style",
                category="response_style",
                scope="global",
                workspace_path="",
                agent_name="",
                content="Use compact replies",
            )
        )
        await db.commit()

    async def params(_):
        return {"api_key": "test"}

    async def similar(*args):
        return 0.95

    called = []
    rebuilt = []

    async def completion(**kwargs):
        called.append(kwargs)
        payload = json.dumps({"merge": True, "content": "Use compact bullet replies"})
        return SimpleNamespace(
            choices=[SimpleNamespace(message=SimpleNamespace(content=payload))]
        )

    async def record_embed(memory_id, key, content):
        rebuilt.append((memory_id, key, content))

    monkeypatch.setattr(provider_store, "resolve_litellm_params", params)
    monkeypatch.setattr(memory_merge, "embedding_similarity_score", similar)
    monkeypatch.setattr(memory_merge.litellm, "acompletion", completion)
    monkeypatch.setattr(database, "agent_memory_ensure_embedding", record_embed)

    async def retired_provider(*args):
        return SimpleNamespace(provider_type="gemini-subscription", name="legacy")

    monkeypatch.setattr(reflect, "get_default_provider", retired_provider)
    pref = {"category": "response_style", "key": "user_pref:style", "content": "Prefer short bullet replies"}
    assert not await memory_merge.merge_preference(1, pref, "gemini-2.5-pro")
    assert called == []

    async def chatgpt_provider(*args):
        return SimpleNamespace(provider_type="chatgpt", name="gptplus")

    monkeypatch.setattr(reflect, "get_default_provider", chatgpt_provider)
    assert await memory_merge.merge_preference(1, pref, "gpt-5")
    assert len(called) == 1
    assert called[0]["model"] == "chatgpt/gpt-5"
    assert "max_tokens" not in called[0]
    assert len(rebuilt) == 1 and rebuilt[0][1:] == ("user_pref:style", "Use compact bullet replies")
    await engine.dispose()
