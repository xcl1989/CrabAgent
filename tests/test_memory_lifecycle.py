import json
from datetime import datetime, timedelta
from types import SimpleNamespace
from unittest.mock import AsyncMock

import pytest
from sqlalchemy import select

from crabagent.core import database as db
from crabagent.core.agent.memory_lifecycle import classify
from crabagent.core.agent.session_memory import SessionMemory
from crabagent.serve.api.memory import RecallPreviewRequest, preview_memory
from tests.test_session_memory_guard import add_source, payload


@pytest.mark.parametrize("days,weight", [(0, 1), (6, 1), (7, 0.5), (29, 0.5), (30, 0), (365, 0)])
def test_age_is_not_access_or_update_time(days, weight):
    now = datetime(2026, 12, 18)
    row = db.AgentMemory(
        memory_type="team",
        key="progress:alpha",
        content="正在下载",
        created_at=now - timedelta(days=days),
        updated_at=now,
        access_count=1000,
    )
    life = classify(row, now)
    assert life.kind == "temporary" and life.weight() == weight and life.weight(exact=True) == 1
    row.content_revision = 2
    assert classify(row, now).weight() == 1
    row.created_at = None
    assert classify(row, now).age_days is None


@pytest.mark.parametrize(
    "key,kind,text",
    [
        ("user_pref:language", "preference", "正在下载时用中文反馈"),
        ("lesson:device", "experience", "真机测试禁止复用正式 Bundle ID"),
        ("decision:ios", "decision", "iOS 仍未 git 提交，产品决策是保留今天页"),
        ("project:billing", "decision", "截至今天的统计口径"),
        ("project:voice", "decision", "正在下载，必须先检查存储空间"),
    ],
)
def test_durable_evidence_survives(key, kind, text):
    row = db.AgentMemory(memory_type="team", key=key, content=text, created_at=datetime(2020, 1, 1))
    life = classify(row)
    assert life.kind == kind and life.weight() == 1
    if key == "decision:ios":
        assert life.mixed and "status_hint" in json.loads(SessionMemory._payload(row))


async def test_preview_and_session_lifecycle(sessions, monkeypatch):
    now = datetime.now()
    for key, days in [("progress:old", 45), ("progress:recent", 10), ("progress:new", 1)]:
        await add_source(sessions, key, "orion artifact 正在下载 " + str(days), created_at=now - timedelta(days=days))
    await add_source(sessions, "progress:paused", "orion artifact 暂停", recall_policy="manual")
    async with sessions() as session:
        rows = list(await session.scalars(select(db.AgentMemory)))
        monkeypatch.setattr(
            db,
            "agent_memory_vector_candidates",
            AsyncMock(return_value=[{"memory_uid": row.memory_uid, "similarity": 0.95} for row in rows]),
        )

        async def preview(q):
            result = await preview_memory(RecallPreviewRequest(query=q, agent="coder"), SimpleNamespace(id=7), session)
            return result["items"]

        items = await preview("orion artifact")
        assert [(i["key"], i["time_weight"]) for i in items] == [("progress:new", 1), ("progress:recent", 0.5)]
        assert "正在下载" not in str(items)
        assert (await preview("progress:old"))[0]["key"] == "progress:old"
        assert not any(i["key"] == "progress:paused" for i in await preview("progress:paused"))
        assert all(not row.access_count for row in rows)
    memory = SessionMemory(7, 1, "main", "")
    assert await memory.prepare(1, "orion artifact", set(), "coder")
    blocks = [json.loads(x) for x in (await payload(memory, {1}, "coder"))[1]]
    assert [b["key"] for b in blocks] == [i["key"] for i in items]
    assert all("status_hint" in b and "record_created" in b for b in blocks)
