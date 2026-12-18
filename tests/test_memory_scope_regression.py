"""Regression tests for memory isolation and embedding invalidation."""

import pytest
import pytest_asyncio
from sqlalchemy import select
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from crabagent.core import database
from crabagent.serve.api.memory import list_memories


@pytest_asyncio.fixture
async def db(tmp_path, monkeypatch):
    engine = create_async_engine(f"sqlite+aiosqlite:///{tmp_path / 'memory.db'}")
    async with engine.begin() as conn:
        await conn.run_sync(database.AgentMemory.__table__.create)
        await conn.run_sync(database.MemoryEmbedding.__table__.create)
    sessions = async_sessionmaker(engine, expire_on_commit=False)
    monkeypatch.setattr(database, "async_session_factory", sessions)

    async def no_embedding(*args):
        pass

    monkeypatch.setattr(database, "agent_memory_ensure_embedding", no_embedding)
    yield sessions
    await engine.dispose()


@pytest.mark.asyncio
async def test_scoped_upsert_and_search(db):
    for scope, workspace, agent, content in [
        ("global", "", "", "global"),
        ("workspace", "/a", "", "project a"),
        ("workspace", "/b", "", "project b"),
        ("agent", "/a", "coder", "coder a"),
        ("agent", "/a", "other", "other a"),
    ]:
        await database.agent_memory_upsert(1, "team", agent, "test", "same", content,
                                           scope=scope, workspace_path=workspace)
    rows = await database.agent_memory_search(1, "same", limit=20, visible_only=True,
                                              workspace_path="/a", agent_name="coder")
    assert {r["content"] for r in rows} == {"global", "project a", "coder a"}
    assert not await database.agent_memory_delete(1, "same")
    async with db() as session:
        assert len((await session.execute(select(database.AgentMemory))).scalars().all()) == 5


@pytest.mark.asyncio
async def test_embedding_invalidated_and_deleted(db):
    await database.agent_memory_upsert(1, "team", "", "test", "key", "old")
    async with db() as session:
        row = (await session.execute(select(database.AgentMemory))).scalar_one()
        session.add(database.MemoryEmbedding(memory_id=row.id, embedding="old", model_name="test"))
        await session.commit()
    assert await database.agent_memory_replace(1, "key", "old", "new")
    async with db() as session:
        assert (await session.execute(select(database.MemoryEmbedding))).scalars().all() == []
        session.add(database.MemoryEmbedding(memory_id=row.id, embedding="new", model_name="test"))
        await session.commit()
    assert await database.agent_memory_delete(1, "key")
    async with db() as session:
        assert (await session.execute(select(database.MemoryEmbedding))).scalars().all() == []


@pytest.mark.asyncio
async def test_management_search_before_limit(db):
    from types import SimpleNamespace

    async with db() as session:
        session.add_all([database.AgentMemory(user_id=1, memory_type="team", key="match", content="old"),
                         database.AgentMemory(user_id=1, memory_type="team", key="other", content="new")])
        await session.commit()
        result = await list_memories(memory_type="", category="", agent_name="", workspace="",
                                     scope="", recall_policy="", limit=1, q="match",
                                     user=SimpleNamespace(id=1), db=session)
        assert [row["key"] for row in result] == ["match"]


@pytest.mark.asyncio
async def test_concurrent_scoped_upsert(db):
    import asyncio

    await asyncio.gather(*(
        database.agent_memory_upsert(1, "team", "", "test", "same", str(i),
                                     scope="workspace", workspace_path="/a")
        for i in range(8)
    ))
    async with db() as session:
        rows = (await session.execute(select(database.AgentMemory))).scalars().all()
        assert len(rows) == 1


@pytest.mark.asyncio
async def test_precise_delete_is_visibility_scoped(db):
    await database.agent_memory_upsert(1, "team", "", "test", "same", "a",
                                       scope="workspace", workspace_path="/a")
    await database.agent_memory_upsert(1, "team", "", "test", "same", "b",
                                       scope="workspace", workspace_path="/b")
    async with db() as session:
        rows = (await session.execute(select(database.AgentMemory))).scalars().all()
        ids = {row.content: row.id for row in rows}
    assert not await database.agent_memory_delete(1, "same", memory_id=ids["b"],
                                                   visible_only=True, workspace_path="/a")
    assert await database.agent_memory_delete(1, "same", memory_id=ids["a"],
                                              visible_only=True, workspace_path="/a")


@pytest.mark.asyncio
async def test_vector_recall_includes_unindexed_keyword_match(db, monkeypatch):
    import base64
    import struct

    from crabagent.core import memory_embed

    async def query_vector(_query):
        return [1.0, 0.0]

    monkeypatch.setattr(memory_embed, "encode_query", query_vector)
    await database.agent_memory_upsert(1, "team", "", "test", "indexed", "other")
    await database.agent_memory_upsert(1, "team", "", "test", "edited", "needle")
    async with db() as session:
        row = (await session.execute(select(database.AgentMemory).where(
            database.AgentMemory.key == "indexed"))).scalar_one()
        session.add(database.MemoryEmbedding(memory_id=row.id,
                    embedding=base64.b64encode(struct.pack("ff", 1.0, 0.0)).decode(),
                    model_name="test"))
        await session.commit()
    result = await database.agent_memory_search_vector(1, "needle", limit=2)
    assert "edited" in {item["key"] for item in result}


@pytest.mark.asyncio
async def test_vector_search_rebuilds_missing_embeddings(db, monkeypatch):
    from crabagent.core import memory_embed

    calls = []

    async def query_vector(_query):
        return [1.0, 0.0]

    async def rebuild(memory_id, key, content):
        calls.append((memory_id, key, content))

    monkeypatch.setattr(memory_embed, "encode_query", query_vector)
    monkeypatch.setattr(database, "agent_memory_ensure_embedding", rebuild)
    await database.agent_memory_upsert(1, "team", "", "test", "missing", "content")
    calls.clear()
    await database.agent_memory_search_vector(1, "content")
    assert len(calls) == 1
    assert calls[0][1:] == ("missing", "content")


@pytest.mark.asyncio
async def test_replace_and_api_mutations_rebuild_embeddings(db, monkeypatch):
    from types import SimpleNamespace

    from crabagent.serve.api import memory as memory_api

    rebuilt = []

    async def record_embed(memory_id, key, content):
        rebuilt.append((memory_id, key, content))

    monkeypatch.setattr(database, "agent_memory_ensure_embedding", record_embed)
    monkeypatch.setattr(memory_api, "agent_memory_ensure_embedding", record_embed)

    await database.agent_memory_upsert(1, "team", "", "test", "doc-key", "old content")
    rebuilt.clear()

    assert await database.agent_memory_replace(1, "doc-key", "old", "replaced")
    assert len(rebuilt) == 1 and rebuilt[0][1:] == ("doc-key", "replaced content")
    rebuilt.clear()

    async with db() as session:
        await memory_api.update_memory(
            key="doc-key",
            content="api updated",
            memory_id=None,
            importance=None,
            scope="",
            workspace_path="",
            recall_policy="",
            user=SimpleNamespace(id=1),
            db=session,
        )
    assert len(rebuilt) == 1 and rebuilt[0][1:] == ("doc-key", "api updated")
    rebuilt.clear()

    async with db() as session:
        await memory_api.sync_memories(
            memory_api.MemorySyncRequest(
                upserts=[
                    memory_api.MobileMemoryUpsert(
                        client_id="c1",
                        layer="profile",
                        key="mobile-pref",
                        content="likes concise answers",
                    )
                ]
            ),
            user=SimpleNamespace(id=1),
            db=session,
        )
    assert len(rebuilt) == 1 and rebuilt[0][1:] == ("mobile-pref", "likes concise answers")


@pytest.mark.asyncio
async def test_comma_separated_memory_type_and_agent_lesson_visibility(db):
    from types import SimpleNamespace

    await database.agent_memory_upsert(
        1, "agent_lesson", "coder", "code", "lesson:auto", "auto lesson", scope="agent", workspace_path="/w"
    )
    await database.agent_memory_upsert(
        1, "lesson", "coder", "code", "lesson:manual", "manual lesson", scope="agent", workspace_path="/w"
    )
    await database.agent_memory_upsert(
        1, "user_preference", "", "language", "user_pref:zh", "prefer Chinese", scope="global", workspace_path=""
    )
    await database.agent_memory_upsert(
        1, "user_profile", "mobile_sync", "profile", "mobile:bio", "iOS bio", scope="global", workspace_path=""
    )

    by_agent = await database.agent_memory_get_by_agent(1, "coder", limit=10, workspace_path="/w")
    assert {row["key"] for row in by_agent} == {"lesson:auto", "lesson:manual"}

    async with db() as session:
        lessons = await list_memories(
            memory_type="agent_lesson,lesson",
            category="",
            agent_name="",
            workspace="",
            scope="",
            recall_policy="",
            limit=50,
            q="",
            user=SimpleNamespace(id=1),
            db=session,
        )
        prefs = await list_memories(
            memory_type="user_preference,user_profile",
            category="",
            agent_name="",
            workspace="",
            scope="",
            recall_policy="",
            limit=50,
            q="",
            user=SimpleNamespace(id=1),
            db=session,
        )
    assert {row["key"] for row in lessons} == {"lesson:auto", "lesson:manual"}
    assert {row["key"] for row in prefs} == {"user_pref:zh", "mobile:bio"}


@pytest.mark.asyncio
async def test_vector_search_enforces_min_similarity_and_keeps_vector_hits_first(db, monkeypatch):
    import base64
    import struct

    from crabagent.core import memory_embed

    async def query_vector(_query):
        return [1.0, 0.0]

    monkeypatch.setattr(memory_embed, "encode_query", query_vector)
    await database.agent_memory_upsert(1, "team", "", "test", "high-sim", "vector winner", importance=0.5)
    await database.agent_memory_upsert(1, "team", "", "test", "low-sim", "irrelevant noise", importance=1.0)
    await database.agent_memory_upsert(1, "team", "", "test", "unindexed", "needle fallback", importance=0.9)

    async with db() as session:
        rows = {
            r.key: r
            for r in (await session.execute(select(database.AgentMemory))).scalars().all()
        }
        session.add_all(
            [
                database.MemoryEmbedding(
                    memory_id=rows["high-sim"].id,
                    embedding=base64.b64encode(struct.pack("ff", 0.95, 0.0)).decode(),
                    model_name="test",
                ),
                database.MemoryEmbedding(
                    memory_id=rows["low-sim"].id,
                    embedding=base64.b64encode(struct.pack("ff", 0.05, 0.0)).decode(),
                    model_name="test",
                ),
            ]
        )
        await session.commit()

    results = await database.agent_memory_search_vector(
        1, "needle", limit=2, fallback=True, min_similarity=0.45
    )
    keys = [item["key"] for item in results]
    assert "low-sim" not in keys
    assert keys == ["high-sim", "unindexed"]


async def test_memory_library_page_and_pause_are_scoped(db):
    from types import SimpleNamespace

    from crabagent.serve.api.memory import update_memory

    async with db() as session:
        session.add_all(
            [
                database.AgentMemory(
                    user_id=u,
                    memory_type="team",
                    key="same",
                    content="original",
                    summary="digest",
                    workspace_path=w,
                    scope="workspace",
                )
                for u, w in [(1, "/a"), (1, "/b"), (2, "/a")]
            ]
        )
        await session.commit()
        args = dict(
            memory_type="",
            category="",
            agent_name="",
            workspace="",
            scope="",
            recall_policy="",
            limit=1,
            q="",
            user=SimpleNamespace(id=1),
            db=session,
        )
        first, second = (await list_memories(**args))[0], (await list_memories(**args, offset=1))[0]
        assert first["id"] != second["id"] and first["summary"] == "digest"
        assert not await list_memories(**args, offset=2)
        for policy in ["manual", "query_only"]:
            await update_memory(
                key="same",
                memory_id=first["id"],
                content="",
                importance=None,
                scope="",
                workspace_path="",
                recall_policy=policy,
                user=args["user"],
                db=session,
            )
            rows = await list_memories(**{**args, "limit": 2})
            assert {e["id"]: e["recall_policy"] for e in rows} == {first["id"]: policy, second["id"]: ""}
            assert all(e["content"] == "original" for e in rows)


async def test_legacy_role_does_not_become_shared_or_cross_workspaces(db):
    async with db.begin() as session:
        for key, scope, path, role in [
            ('role', '', '', 'researcher'), ('local', '', '/a', 'researcher'),
            ('broken', 'global', '/a', ''), ('public', '', '', ''),
        ]:
            session.add(database.AgentMemory(user_id=1, memory_type='team', key=key, scope=scope,
                                            workspace_path=path, agent_name=role, content='sample'))

    async def keys(agent, path):
        found = await database.agent_memory_search(1, 'sample', visible_only=True, workspace_path=path, agent_name=agent)
        return {m['key'] for m in found}

    assert await keys('coder', '/a') == {'public'}
    assert await keys('researcher', '/a') == {'role', 'local', 'public'}
    assert await keys('researcher', '/b') == {'role', 'public'}
    assert [m['key'] for m in await database.agent_memory_get_by_type(1, 'team', scope='global')] == ['public']
    assert not await database.agent_memory_get_by_type(1, 'team', scope='workspace', workspace_path='/a')


async def test_malformed_global_is_not_shared_with_mobile(db):
    from types import SimpleNamespace
    from crabagent.serve.api import memory as api

    async with db() as session:
        row = database.AgentMemory(user_id=1, memory_type='team', key='local', scope='global',
                                   workspace_path='/a', source='mobile_sync', content='private')
        session.add(row)
        await session.commit()
        response = await api.sync_memories(api.MemorySyncRequest(deleted_keys=['local']), SimpleNamespace(id=1), session)
        assert not response.remote_updates
        assert await session.get(database.AgentMemory, row.id) is not None
