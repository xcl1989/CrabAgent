"""Regression coverage for current-turn task result extraction."""
import pytest

from crabagent.core.event import AgentEvent, EventType
from crabagent.core.task import service


class FakeDB:
    async def __aenter__(self):
        return self

    async def __aexit__(self, *args):
        return False


def event(kind, **data):
    return AgentEvent(type=kind, data=data)


@pytest.mark.asyncio
@pytest.mark.parametrize("events,expected", [
    ([event(EventType.MESSAGE_CREATED, message={"role": "assistant", "content": "检查中", "tool_calls": [{"id": "1"}]}),
      event(EventType.TEXT_DONE, text="检查中"), event(EventType.TOOL_CALL), event(EventType.TOOL_RESULT),
      event(EventType.MESSAGE_CREATED, message={"role": "assistant", "content": "最终结果"}),
      event(EventType.TEXT_DONE, text="最终结果")], "最终结果"),
    ([event(EventType.TEXT_DONE, text="先检查"), event(EventType.TOOL_CALL), event(EventType.TOOL_RESULT),
      event(EventType.TEXT_DONE, text="结果第一段"),
      event(EventType.MESSAGE_CREATED, message={"role": "assistant", "content": "结果第一段"}),
      event(EventType.MESSAGE_CREATED, message={"role": "assistant", "content": "结果第二段"})], "结果第一段\n\n结果第二段"),
    ([event(EventType.MESSAGE_CREATED, message={"role": "assistant", "content": "进行中", "tool_calls": [{"id": "1"}]}),
      event(EventType.TEXT_DONE, text="进行中"), event(EventType.TOOL_CALL), event(EventType.TOOL_RESULT)], ""),
    ([], ""),
])
async def test_summary_uses_only_final_current_turn(monkeypatch, events, expected):
    captured = []

    async def finish(db, **kwargs):
        captured.append(kwargs)

    monkeypatch.setattr(service, "finish_agent_run", finish)
    monkeypatch.setattr("crabagent.core.database.async_session_factory", FakeDB)
    linker = service.TaskLifecycleLinker(1, "session")
    linker.run_ids = [1]
    for item in events:
        await linker.handle_event(item)
    await linker.handle_event(event(EventType.AGENT_END))
    assert captured[0]["result_summary"] == expected


@pytest.mark.asyncio
async def test_no_file_summary_requires_non_whitespace():
    from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine
    from crabagent.core.database import Base
    from crabagent.core.task import completion, store

    engine = create_async_engine("sqlite+aiosqlite:///:memory:")
    try:
        async with engine.begin() as conn:
            await conn.run_sync(Base.metadata.create_all)
        async with async_sessionmaker(engine, expire_on_commit=False)() as db:
            task = await store.add_task(db, user_id=1, title="无文件任务")
            await store.update_task(db, task["id"], 1, result_summary="  \n ")
            verdict = await completion.judge_task(db, task["id"], 1)
            assert verdict["status"] == "failed"
            await store.update_task(db, task["id"], 1, result_summary="已完成分析")
            verdict = await completion.judge_task(db, task["id"], 1)
            assert verdict["status"] == "done"
    finally:
        await engine.dispose()
