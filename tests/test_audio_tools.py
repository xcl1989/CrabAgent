"""Offline Sound tests. No credentials, live requests or subscription use."""

import asyncio
import io
import json
import wave
from pathlib import Path
from unittest.mock import AsyncMock

import httpx
import pytest

from crabagent.core.agent.context import AgentContext
from crabagent.core.agent.tools.registry import registry
from crabagent.core.audio import sound
from crabagent.core.task.artifact_service import extract_tool_paths
from crabagent.serve.api import chatgpt_auth


@pytest.fixture
def ctx(tmp_path, monkeypatch):
    monkeypatch.setattr(
        chatgpt_auth, "get_codex_request_headers", AsyncMock(side_effect=AssertionError("no real login"))
    )
    return AgentContext(workspace=tmp_path, tool_registry=registry.clone())


def fixture_wav():
    buffer = io.BytesIO()
    with wave.open(buffer, "wb") as f:
        f.setparams((1, 2, 16000, 0, "NONE", "NONE"))
        f.writeframes(bytes(32000))  # silent parser fixture
    return buffer.getvalue()


@pytest.mark.parametrize("kind", ["sfx", "ambience", "instrumental"])
async def test_full_tool(ctx, monkeypatch, kind):
    monkeypatch.setattr("crabagent.core.proxy.resolve_category_proxy", AsyncMock(return_value=""))
    monkeypatch.setattr(sound, "getproxies", lambda: {"https": "http://localhost:1", "all": "socks5://localhost:2"})
    monkeypatch.setattr(sound, "proxy_bypass", lambda host: False)
    wav = fixture_wav()
    posted = []
    monkeypatch.setattr(
        chatgpt_auth,
        "get_codex_request_headers",
        AsyncMock(return_value={"Authorization": "Bearer test", "originator": "ignored"}),
    )

    async def handle(self, req):
        if req.method == "POST":
            assert req.headers["authorization"] == "Bearer test" and "originator" not in req.headers
            payload = json.loads(await req.aread())
            posted.append(payload)
            assert payload["params"]["name"] == "sound.generate_audio"
            assert payload["params"]["arguments"]["seconds"] == 1
            item = {
                "type": "resource_link",
                "mimeType": "audio/wav",
                "size": len(wav),
                "_meta": {"openai/downloadUrl": "https://assets.oaiusercontent.com/sample?sig=PRIVATE"},
            }
            reply = {"id": payload["id"], "result": {"content": [{"type": "resource_link", "name": "state.dat"}, item]}}
            return httpx.Response(
                200,
                headers={"content-type": "text/event-stream"},
                stream=httpx.ByteStream(f"data: {json.dumps(reply)}\n\ndata: [DONE]\n\n".encode()),
            )
        assert "authorization" not in req.headers and "cookie" not in req.headers
        return httpx.Response(200, stream=httpx.ByteStream(wav))

    monkeypatch.setattr(httpx.AsyncHTTPTransport, "handle_async_request", handle)
    result = await ctx.tool_registry.execute(
        "audio_generate", {"prompt": "test", "kind": kind, "seconds": 1, "output_name": "../../clip"}, context=ctx
    )
    assert len(posted) == 1 and "PRIVATE" not in result
    obj = json.loads(result)
    assert obj.get("generated") == 1, obj
    path = Path(obj["files"][0])
    assert path.read_bytes() == wav
    assert path.parent == ctx.workspace / ".crabagent/assets/audio"
    assert path == ctx.workspace / obj["workspace_relative"] and obj["workspace_relative"] in obj["markdown"]
    assert obj["audio"][0]["silent"] and obj["audio"][0]["seconds"] == 1
    assert extract_tool_paths("audio_generate", {"file_path": "fake"}, result) == [(str(path), path.name)]


async def test_permissions(ctx):
    assert registry.get("audio_generate").requires_permission == registry.get("image_generate").requires_permission
    ctx.tool_permissions["audio_generate"] = "deny"
    assert "disabled" in await ctx.tool_registry.execute("audio_generate", {"prompt": "test"}, context=ctx)
    ctx.tool_permissions["audio_generate"] = "confirm"
    ctx.confirm_callback = AsyncMock(return_value=False)
    assert "denied" in await ctx.tool_registry.execute("audio_generate", {"prompt": "test"}, context=ctx)
    ctx.confirm_callback.assert_awaited_once()
    chatgpt_auth.get_codex_request_headers.assert_not_called()


@pytest.mark.parametrize(
    "args", [{"seconds": False}, {"seconds": 31}, {"seconds": 0}, {"kind": "speech"}, {"prompt": " "}]
)
async def test_invalid_input(ctx, args):
    raw = await registry.execute("audio_generate", {"prompt": "rain", **args}, context=ctx)
    assert json.loads(raw)["code"] == "invalid_input"
    chatgpt_auth.get_codex_request_headers.assert_not_called()


async def test_symlink(ctx):
    (ctx.workspace / ".crabagent").symlink_to(ctx.workspace, target_is_directory=True)
    assert (
        json.loads(await registry.execute("audio_generate", {"prompt": "test"}, context=ctx))["code"] == "save_failed"
    )
    chatgpt_auth.get_codex_request_headers.assert_not_called()


async def test_timeout_never_reposts_or_leaks(ctx, monkeypatch):
    submit = AsyncMock(side_effect=TimeoutError("PRIVATE"))
    monkeypatch.setattr(sound, "_submit", submit)
    raw = await registry.execute("audio_generate", {"prompt": "test"}, context=ctx)
    assert json.loads(raw)["code"] == "unknown" and "PRIVATE" not in raw
    assert extract_tool_paths("audio_generate", {}, raw) == []
    submit.assert_awaited_once()


async def test_cancel_propagates(monkeypatch):
    monkeypatch.setattr(sound, "_submit", AsyncMock(side_effect=asyncio.CancelledError()))
    with pytest.raises(asyncio.CancelledError):
        await sound.generate("test", 1)


@pytest.mark.parametrize(
    "url",
    [
        "http://example.org",
        "https://localhost",
        "https://foo.openai.com.invalid",
        "https://a.openai.com:8080",
        "https://name@a.openai.com",
    ],
)
async def test_untrusted_download(url):
    with pytest.raises(sound.SoundError, match="untrusted_resource"):
        await sound._download({"_meta": {"openai/downloadUrl": url}})


def test_result_validation():
    item = {"type": "resource_link", "name": "audio.wav"}
    reply = json.dumps({"id": "a", "result": {"content": [item]}}).encode()
    assert sound._result(reply, "application/json", "a") == item
    with pytest.raises(sound.SoundError, match="unknown"):
        sound._result(reply, "application/json", "b")
    with pytest.raises(sound.SoundError, match="unknown"):
        sound._result((b"data: " + reply + b"\n\n") * 2, "text/event-stream", "a")
    with pytest.raises(sound.SoundError, match="invalid_wav"):
        sound.inspect_wav(fixture_wav()[:-20])
