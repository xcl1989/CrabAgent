"""Tests for Meeting persistence, structured analysis, tasks/memory/markdown export, and audio retention."""

from __future__ import annotations

import json
from unittest.mock import AsyncMock, patch

import pytest
from httpx import ASGITransport, AsyncClient
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine

from crabagent.core import database as db_mod
from crabagent.core.database import Base, User, get_db
from crabagent.core.meeting.service import (
    _extract_json_block,
    export_meeting_markdown,
    normalize_minutes,
    parse_imported_transcript,
    repair_minutes_dict,
    safe_meeting_audio_path,
)
from crabagent.serve.app import create_app
from crabagent.serve.services.auth import create_access_token


@pytest.fixture
async def meeting_client(tmp_path, monkeypatch):
    db_path = tmp_path / "test_meetings.db"
    engine = create_async_engine(f"sqlite+aiosqlite:///{db_path}")
    session_factory = async_sessionmaker(engine, class_=AsyncSession, expire_on_commit=False)

    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)

    audio_root = tmp_path / "meetings_audio"
    audio_root.mkdir()
    monkeypatch.setattr("crabagent.core.meeting.service.meetings_audio_root", lambda: audio_root)
    monkeypatch.setattr("crabagent.serve.api.meetings.meetings_audio_root", lambda: audio_root)
    monkeypatch.setattr(db_mod, "async_session_factory", session_factory)

    async with session_factory() as session:
        user = User(id=1, username="tester", password_hash="x", enabled=True, role="admin")
        session.add(user)
        await session.commit()

    app = create_app()

    async def _override_db():
        async with session_factory() as s:
            yield s

    app.dependency_overrides[get_db] = _override_db
    token = create_access_token(1)

    async with AsyncClient(
        transport=ASGITransport(app=app),
        base_url="http://test",
        headers={"Authorization": f"Bearer {token}"},
    ) as client:
        yield client, token, tmp_path, audio_root

    await engine.dispose()


def test_parse_imported_transcript_and_markdown_export():
    parsed = parse_imported_transcript(
        "[10:01] 张三: 我们下周五前上线会议模式\n[10:02] 我: 好的，我负责音频采集\n纯记录要点"
    )
    assert len(parsed) == 3
    assert parsed[0]["speaker"] == "张三"
    assert parsed[0]["channel"] == "other"
    assert parsed[1]["channel"] == "me"
    assert parsed[2]["channel"] == "note"

    minutes = normalize_minutes(
        {
            "summary": "讨论会议模式架构",
            "decisions": ["保留原始 WAV 音频"],
            "action_items": [
                {"title": "完成双通道采集", "assignee": "我", "deadline": "2026-12-31", "priority": "high"}
            ],
            "open_questions": ["是否需要云端备份"],
            "highlights": ["本机 MLX Qwen 推理"],
        }
    )
    md = export_meeting_markdown(
        title="架构评审",
        started_at="2026-12-29 17:40",
        duration_seconds=900,
        participants=["我", "张三"],
        minutes=minutes,
        notes=parsed,
    )
    assert "# 架构评审" in md
    assert "保留原始 WAV 音频" in md
    assert "完成双通道采集" in md
    assert "我们下周五前上线会议模式" in md


def test_safe_meeting_audio_path_rejects_traversal(tmp_path, monkeypatch):
    monkeypatch.setattr("crabagent.core.meeting.service.meetings_audio_root", lambda: tmp_path)
    mid = "a" * 32
    ok_dir = tmp_path / mid
    ok_dir.mkdir()
    ok_file = ok_dir / "recording.wav"
    ok_file.write_bytes(b"RIFF")

    assert safe_meeting_audio_path(mid, str(ok_file)) == ok_file.resolve()
    assert safe_meeting_audio_path(mid, str(tmp_path / "other" / "recording.wav")) is None
    assert safe_meeting_audio_path(mid, str(ok_dir / "evil.exe")) is None
    assert safe_meeting_audio_path("../bad", str(ok_file)) is None


@pytest.mark.asyncio
async def test_meeting_full_lifecycle_audio_analyze_tasks_export_memory(meeting_client):
    client, token, tmp_path, _audio_root = meeting_client
    ws = tmp_path / "ws"
    ws.mkdir()

    # 1. Create meeting
    r = await client.post(
        "/api/meetings",
        json={
            "title": "Q4 产品周会",
            "session_id": "sess1234",
            "workspace": str(ws),
            "participants": ["我", "Alice"],
            "template": "weekly",
        },
    )
    assert r.status_code == 200
    meeting = r.json()
    mid = meeting["id"]
    assert meeting["title"] == "Q4 产品周会"

    # 2. Empty analyze must fail cleanly (no empty prompt leak)
    r_empty = await client.post(f"/api/meetings/{mid}/analyze", json={"mode": "full"})
    assert r_empty.status_code == 400

    # 3. Import transcript lines
    r_imp = await client.post(
        f"/api/meetings/{mid}/import",
        json={"text": "[14:00] Alice: 下周三前完成双通道录音测试\n[14:01] 我: 确认保留本地原始音频"},
    )
    assert r_imp.status_code == 200
    assert r_imp.json()["imported_count"] == 2

    # 4. Upload & stream retained raw audio
    wav_bytes = (
        b"RIFF$\x00\x00\x00WAVEfmt \x10\x00\x00\x00\x01\x00\x01\x00"
        b"\x80>\x00\x00\x00}\x00\x00\x02\x00\x10\x00data\x00\x00\x00\x00"
    )
    r_up = await client.post(
        f"/api/meetings/{mid}/audio",
        files={"file": ("recording.wav", wav_bytes, "audio/wav")},
        data={"duration_ms": "4200"},
    )
    assert r_up.status_code == 200
    assert r_up.json()["has_audio"] is True
    assert r_up.json()["audio_duration_ms"] == 4200

    r_stream = await client.get(f"/api/meetings/{mid}/audio?token={token}")
    assert r_stream.status_code == 200
    assert r_stream.content == wav_bytes

    # 5. Structured analyze via mocked LLM
    fake_json = json.dumps(
        {
            "summary": "明确会议模式支持本地原始音频保留与双通道录音测试。",
            "decisions": ["会议结束后保留本地原始 WAV 音频"],
            "action_items": [
                {
                    "title": "完成双通道录音测试",
                    "description": "覆盖耳机与外放场景",
                    "assignee": "Alice",
                    "deadline": "2027-01-06",
                    "priority": "high",
                }
            ],
            "open_questions": ["是否需要定期清理旧录音"],
            "highlights": ["本地 Qwen ASR 定稿"],
        },
        ensure_ascii=False,
    )
    with patch("crabagent.core.meeting.service.call_meeting_llm", new=AsyncMock(return_value=fake_json)):
        r_ana = await client.post(f"/api/meetings/{mid}/analyze", json={"mode": "full"})
    assert r_ana.status_code == 200
    minutes = r_ana.json()["minutes"]
    assert len(minutes["action_items"]) == 1
    assert minutes["decisions"] == ["会议结束后保留本地原始 WAV 音频"]

    # 6. In-meeting copilot ask
    with patch(
        "crabagent.core.meeting.service.call_meeting_llm",
        new=AsyncMock(return_value="目前结论是保留本地原始音频。"),
    ):
        r_ask = await client.post(f"/api/meetings/{mid}/ask", json={"question": "目前达成了什么共识？"})
    assert r_ask.status_code == 200
    assert "保留本地原始音频" in r_ask.json()["answer"]

    # 7. Batch create tasks (idempotent on second call)
    r_tasks = await client.post(f"/api/meetings/{mid}/tasks", json={})
    assert r_tasks.status_code == 200
    assert len(r_tasks.json()["created"]) == 1
    r_tasks_again = await client.post(f"/api/meetings/{mid}/tasks", json={})
    assert r_tasks_again.status_code == 200
    assert len(r_tasks_again.json()["created"]) == 0

    # 8. Export Markdown to workspace
    r_exp = await client.post(f"/api/meetings/{mid}/export", json={"format": "md"})
    assert r_exp.status_code == 200
    exported_path = r_exp.json()["path"]
    assert exported_path.startswith(str(ws.resolve()))
    assert "完成双通道录音测试" in r_exp.json()["content"]

    # 9. Save decisions to workspace memory
    r_mem = await client.post(f"/api/meetings/{mid}/memories", json={})
    assert r_mem.status_code == 200
    assert r_mem.json()["saved"] == 1

    # 10. List & delete cleans up audio
    r_list = await client.get("/api/meetings")
    assert r_list.status_code == 200
    assert any(m["id"] == mid for m in r_list.json()["meetings"])

    r_del = await client.delete(f"/api/meetings/{mid}")
    assert r_del.status_code == 200
    assert (await client.get(f"/api/meetings/{mid}/audio?token={token}")).status_code == 404


def test_extract_and_repair_json_with_unescaped_inner_quotes():
    broken_llm_output = (
        '{\n'
        '  "summary": "明确调整方向为完整交代"四六合一"及退税、报销的动因与推行困难。",\n'
        '  "decisions": [\n'
        '    "本次以调整现有内容为主，补充素材截图",\n'
        '  ],\n'
        '  "action_items": [\n'
        '    {\n'
        '      "title": "完整补充"四六合一"、退税、报销等业务的背景描述",\n'
        '      "description": "讲全场景价值",\n'
        '      "assignee": "我",\n'
        '      "deadline": "",\n'
        '      "priority": "high"\n'
        '    }\n'
        '  ],\n'
        '  "open_questions": ["完成时间节点待确认"],\n'
        '  "highlights": ["强调"四六合一"场景价值"]\n'
        '}'
    )
    parsed = _extract_json_block(broken_llm_output)
    assert '完整交代"四六合一"及退税' in parsed["summary"]
    assert len(parsed["decisions"]) == 1
    assert len(parsed["action_items"]) == 1
    assert '完整补充"四六合一"' in parsed["action_items"][0]["title"]
    assert len(parsed["highlights"]) == 1

    # Also auto-recover legacy DB rows where raw JSON fell back into `summary`
    legacy_corrupted = {
        "summary": broken_llm_output,
        "decisions": [],
        "action_items": [],
        "open_questions": [],
        "highlights": [],
    }
    repaired = repair_minutes_dict(legacy_corrupted)
    assert not repaired["summary"].startswith("{")
    assert len(repaired["decisions"]) == 1
    assert len(repaired["action_items"]) == 1
    assert repaired["action_items"][0]["priority"] == "high"
    assert len(repaired["highlights"]) == 1

