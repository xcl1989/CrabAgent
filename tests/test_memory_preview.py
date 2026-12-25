from types import SimpleNamespace
from unittest.mock import AsyncMock

from sqlalchemy import select

from crabagent.core import database as db
from crabagent.core.agent import reflect
from crabagent.core.agent.session_memory import SessionMemory
from crabagent.serve.api.memory import RecallPreviewRequest, preview_memory
from tests.test_session_memory_guard import add_source


async def test_preview_matches_selection_without_writing_or_exposing_body(sessions, monkeypatch):
    monkeypatch.setattr(db, "agent_memory_vector_candidates", AsyncMock(return_value=[]))
    for key, kwargs in [
        ("alpha", {}),
        ("paused", {"recall_policy": "manual"}),
        ("elsewhere", {"scope": "workspace", "workspace_path": "/b"}),
        ("foreign", {"user_id": 8}),
    ]:
        await add_source(sessions, key, "python packaging PRIVATE", summary="digest", **kwargs)
    q = "python packaging"
    async with sessions() as session:
        result = await preview_memory(RecallPreviewRequest(query=q, workspace="/a"), SimpleNamespace(id=7), session)
        assert [i["key"] for i in result["items"]] == ["alpha"]
        assert result["items"][0]["terms"] == ["packaging", "python"]
        assert "PRIVATE" not in str(result)
        assert not await session.scalar(select(db.ConversationMemoryInjection))
        assert not any(await session.scalars(select(db.AgentMemory.access_count)))
    assert await SessionMemory(7, 1, "main", "/a").prepare(1, q, set(), "default")
    async with sessions() as session:
        assert [
            r.key
            for r in await session.scalars(
                select(db.AgentMemory).join(
                    db.ConversationMemoryInjection,
                    db.ConversationMemoryInjection.memory_uid == db.AgentMemory.memory_uid,
                )
            )
        ] == ["alpha"]


async def test_auto_update_does_not_resume_paused_entry(sessions, monkeypatch):
    monkeypatch.setattr(db, "async_session_factory", sessions)
    monkeypatch.setattr(db, "agent_memory_ensure_embedding", AsyncMock())
    await db.agent_memory_upsert(
        7,
        "agent_lesson",
        "coder",
        "general",
        "build",
        "old",
        scope="agent",
        recall_policy="manual",
        summary="old digest",
    )
    await db.agent_memory_upsert(
        7, "agent_lesson", "coder", "general", "build", "new", scope="agent", recall_policy="query_only"
    )
    async with sessions() as session:
        row = await session.scalar(select(db.AgentMemory))
        assert row.recall_policy == "manual" and not row.summary


async def test_reflection_rejects_unlabelled_drafts(monkeypatch):
    monkeypatch.setattr(reflect, "_resolve_provider_and_params", AsyncMock(return_value=(SimpleNamespace(provider_type="openai"), {"api_key": "fixture"})))
    monkeypatch.setattr(reflect, "get_default_provider", AsyncMock(return_value=None))
    for text in [
        "Alternatively: copy the produced DMG",
        "Slug: copy-the-file",
        "Insight: Candidate: copy the package",
        "<think>\nInsight: This is a draft\n</think>",
    ]:
        output = SimpleNamespace(choices=[SimpleNamespace(message=SimpleNamespace(content=text))])
        monkeypatch.setattr(reflect, "litellm", SimpleNamespace(acompletion=AsyncMock(return_value=output)))
        assert (
            await reflect.llm_reflect_lesson(
                agent_name="coder",
                task="build",
                result="ok",
                task_category="code",
                stats=dict(iterations=4, tokens=10, elapsed=1),
                model="fixture",
            )
            is None
        )
    assert (
        reflect._lesson_summary("运行 sync_version.py 再检查 0.21.1。下一步") == "运行 sync_version.py 再检查 0.21.1。"
    )
