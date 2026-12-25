"""Offline tests for the built-in Edge TTS tool."""

import json
from pathlib import Path
from types import SimpleNamespace

import edge_tts
import pytest
from tinytag import TinyTag

from crabagent.core.agent.context import AgentContext
from crabagent.core.agent.tools.registry import registry
from crabagent.core.task.artifact_service import extract_tool_paths


@pytest.fixture
def ctx(tmp_path):
    return AgentContext(workspace=tmp_path, tool_registry=registry.clone())


async def test_narration(ctx, monkeypatch):
    async def stream(self):
        yield {"type": "audio", "data": b"test"}
        yield {"type": "SentenceBoundary", "offset": 0, "duration": 10000000, "text": "你好。"}

    monkeypatch.setattr(edge_tts.Communicate, "stream", stream)
    monkeypatch.setattr(TinyTag, "get", lambda path: SimpleNamespace(duration=1.0))
    assert registry.get("narration_generate").requires_permission
    raw = await ctx.tool_registry.execute(
        "narration_generate", {"text": "你好。", "voice": "云希", "output_name": "../../test"}, context=ctx
    )
    result = json.loads(raw)
    assert result["voice"] == "zh-CN-YunxiNeural"
    mp3, srt = [Path(p) for p, _ in extract_tool_paths("narration_generate", {}, raw)]
    assert mp3.parent == ctx.workspace.resolve() / ".crabagent/assets/audio"
    assert mp3.with_suffix(".srt") == srt
    assert "你好。" in srt.read_text(encoding="utf-8")
    assert mp3.read_bytes() == b"test"
    assert all(p.name in result["markdown"] for p in (mp3, srt))


@pytest.mark.parametrize("args", [{"text": " "}, {"text": "x", "rate": True}, {"text": "x", "voice": "invalid"}])
async def test_invalid(ctx, args):
    assert (await registry.execute("narration_generate", args, context=ctx)).startswith("Error:")


async def test_cleanup(ctx, monkeypatch):
    async def stream(self):
        yield {"type": "audio", "data": b"partial"}
        raise TimeoutError

    monkeypatch.setattr(edge_tts.Communicate, "stream", stream)
    assert "超时" in await registry.execute("narration_generate", {"text": "x"}, context=ctx)
    assert not list((ctx.workspace / ".crabagent/assets/audio").iterdir())
