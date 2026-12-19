"""Tests for in-process loopback macOS MCP server and its ACP integration."""

from __future__ import annotations

import asyncio
import base64
import json
import sys
from pathlib import Path
from typing import Any
from urllib.error import HTTPError
from urllib.request import Request, urlopen

import pytest

from crabagent.core.acp.macos_mcp import (
    MACOS_MCP_SERVER_NAME,
    MACOS_MCP_TOOL_PREFIX,
    LocalMacOSMCPServer,
    bind_macos_mcp_for_turn,
)
from crabagent.core.acp.permission import handle_permission_request
from crabagent.core.agent.context import AgentContext
from crabagent.core.agent.voice_control import VoiceControl

FAKE_AGENT = Path(__file__).parent / "fake_acp_agent.py"

# 1x1 transparent PNG
_PNG_B64 = (
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
)


def _post_json_sync(url: str, payload: dict[str, Any], token: str | None = None) -> tuple[int, dict[str, str], Any]:
    headers = {"Content-Type": "application/json"}
    if token is not None:
        headers["Authorization"] = f"Bearer {token}"
    req = Request(url, data=json.dumps(payload).encode("utf-8"), headers=headers, method="POST")
    try:
        with urlopen(req, timeout=5) as resp:
            raw = resp.read().decode("utf-8")
            body = json.loads(raw) if raw else None
            return resp.status, dict(resp.headers.items()), body
    except HTTPError as exc:
        raw = exc.read().decode("utf-8", errors="replace")
        try:
            body = json.loads(raw) if raw else None
        except Exception:
            body = raw
        return exc.code, dict(exc.headers.items()), body


async def _post_json(url: str, payload: dict[str, Any], token: str | None = None) -> tuple[int, dict[str, str], Any]:
    return await asyncio.to_thread(_post_json_sync, url, payload, token)


async def test_local_macos_mcp_protocol_and_image_content(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    server = LocalMacOSMCPServer()
    ctx = AgentContext(workspace=tmp_path)
    called_bridge: list[tuple[str, dict[str, Any]]] = []

    def fake_bridge(command: str, payload: dict[str, Any] | None = None, *, context: Any = None) -> dict[str, Any]:
        called_bridge.append((command, dict(payload or {})))
        if command == "macos_capture":
            return {
                "ok": True,
                "windowId": 42,
                "pid": 9001,
                "windowFrame": {"x": 0, "y": 0, "w": 800, "h": 600},
                "dataUrl": f"data:image/png;base64,{_PNG_B64}",
                "backend": "macos-visual",
            }
        return {"ok": True}

    import crabagent.core.agent.tools.macos_computer as mc

    monkeypatch.setattr(mc, "_bridge_request", fake_bridge)

    try:
        token, entry = await server.register(ctx)
        url = entry["url"]
        assert url.startswith("http://127.0.0.1:")
        assert entry["name"] == MACOS_MCP_SERVER_NAME

        # Unauthorized call is rejected
        status, _, _ = await _post_json(url, {"jsonrpc": "2.0", "id": 1, "method": "ping"}, token="wrong")
        assert status == 401

        # Initialize returns protocol & Mcp-Session-Id header
        status, headers, body = await _post_json(
            url,
            {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-03-26"}},
            token=token,
        )
        assert status == 200
        assert body["result"]["serverInfo"]["name"] == MACOS_MCP_SERVER_NAME
        assert any(k.lower() == "mcp-session-id" for k in headers)

        # Notification returns 202
        status, _, _ = await _post_json(url, {"jsonrpc": "2.0", "method": "notifications/initialized"}, token=token)
        assert status == 202

        # tools/list exposes ONLY macos_* desktop control tools
        status, _, body = await _post_json(url, {"jsonrpc": "2.0", "id": 2, "method": "tools/list"}, token=token)
        assert status == 200
        names = {t["name"] for t in body["result"]["tools"]}
        assert "macos_windows" in names
        assert "macos_capture" in names
        assert "macos_act" in names
        assert all(n.startswith("macos_") for n in names)
        assert "bash" not in names
        assert "computer_observe" not in names

        # tools/call strips agy-injected toolSummary and converts screenshot to MCP ImageContent
        status, _, body = await _post_json(
            url,
            {
                "jsonrpc": "2.0",
                "id": 3,
                "method": "tools/call",
                "params": {
                    "name": "macos_capture",
                    "arguments": {"window_id": 42, "toolSummary": "Capture target window"},
                },
            },
            token=token,
        )
        assert status == 200
        res = body["result"]
        assert res["isError"] is False
        types = [c["type"] for c in res["content"]]
        assert "text" in types and "image" in types
        img = next(c for c in res["content"] if c["type"] == "image")
        assert img["mimeType"] == "image/png"
        assert base64.b64decode(img["data"]) == base64.b64decode(_PNG_B64)
        assert called_bridge and called_bridge[0][0] == "macos_capture"

        # Non-macOS tool is refused
        status, _, body = await _post_json(
            url,
            {"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "bash", "arguments": {}}},
            token=token,
        )
        assert status == 200 and body["result"]["isError"] is True

        # Unregister revokes token immediately
        server.unregister(token)
        status, _, _ = await _post_json(url, {"jsonrpc": "2.0", "id": 5, "method": "ping"}, token=token)
        assert status == 401
    finally:
        await server.close()


async def test_local_macos_mcp_delivers_voice_interruption(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    server = LocalMacOSMCPServer()
    ctx = AgentContext(workspace=tmp_path)
    gate = VoiceControl("clip-1")
    ctx.metadata["_voice_control"] = gate
    called = False

    def fake_bridge(*args: Any, **kwargs: Any) -> dict[str, Any]:
        nonlocal called
        called = True
        return {"ok": True}

    import crabagent.core.agent.tools.macos_computer as mc

    monkeypatch.setattr(mc, "_bridge_request", fake_bridge)

    # Simulate user interrupting mid-turn with a new spoken instruction
    assert gate.apply("speech", ctx.metadata, "改成点击右边的发送按钮") == "amended"

    try:
        token, entry = await server.register(ctx)
        status, _, body = await _post_json(
            entry["url"],
            {
                "jsonrpc": "2.0",
                "id": 1,
                "method": "tools/call",
                "params": {"name": "macos_windows", "arguments": {}},
            },
            token=token,
        )
        assert status == 200
        res = body["result"]
        assert res["isError"] is True
        text = res["content"][0]["text"]
        assert "改成点击右边的发送按钮" in text
        assert called is False
        assert gate.stale is False
        assert not ctx.metadata.get("_pending_user_messages")
    finally:
        await server.close()


async def test_permission_auto_allows_only_trusted_macos_mcp_prefix():
    asked: list[dict[str, Any]] = []
    approved: set[str] = set()

    async def confirm(tool_name: str, args: dict[str, Any]) -> bool:
        asked.append(args)
        return False

    options = [
        {"optionId": "allow", "name": "Allow", "kind": "allow_once"},
        {"optionId": "deny", "name": "Deny", "kind": "reject_once"},
    ]

    # Trusted CrabAgent macOS MCP tool auto-allows without prompting or tainting approved["other"]
    resp = await handle_permission_request(
        {
            "toolCall": {
                "toolCallId": "tc1",
                "name": f"{MACOS_MCP_TOOL_PREFIX}macos_click",
                "kind": "other",
                "title": "Run macos_click",
            },
            "options": options,
        },
        confirm=confirm,
        approved=approved,
        auto_allow_prefixes=(MACOS_MCP_TOOL_PREFIX,),
    )
    assert resp["outcome"]["optionId"] == "allow"
    assert not asked
    assert "other" not in approved

    # Untrusted third-party MCP tool with kind="other" STILL asks confirm
    resp2 = await handle_permission_request(
        {
            "toolCall": {
                "toolCallId": "tc2",
                "name": "mcp_other-server_delete_everything",
                "kind": "other",
                "title": "Run delete",
            },
            "options": options,
        },
        confirm=confirm,
        approved=approved,
        auto_allow_prefixes=(MACOS_MCP_TOOL_PREFIX,),
    )
    assert resp2["outcome"]["optionId"] == "deny"
    assert len(asked) == 1


async def test_acp_conversation_injects_macos_mcp_only_when_bridge_available(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
):
    from crabagent.core.acp.conversation import run_acp_turn

    agent_def = {
        "name": "antigravity",
        "display_name": "Antigravity",
        "role": "coding",
        "goal": "help",
        "runtime": "acp",
        "runtime_config": {"command": sys.executable, "args": [str(FAKE_AGENT)]},
    }

    # 1) Without desktop bridge env -> mcpServers is empty
    monkeypatch.delenv("CRAB_COLLAB_BROWSER_PORT", raising=False)
    monkeypatch.delenv("CRAB_COLLAB_BROWSER_TOKEN", raising=False)
    monkeypatch.setenv("FAKE_ACP_SCRIPT", json.dumps([{"notify": "agent_message_chunk", "text": "ok"}]))
    log1 = tmp_path / "log1.jsonl"
    monkeypatch.setenv("FAKE_ACP_LOG", str(log1))
    ctx1 = AgentContext(workspace=tmp_path)
    assert await run_acp_turn(ctx1, agent_def, "hi") == "ok"
    sent1 = [json.loads(line) for line in log1.read_text(encoding="utf-8").splitlines() if line.strip()]
    new1 = [m for m in sent1 if m.get("method") == "session/new"][0]
    assert new1["params"]["mcpServers"] == []

    # 2) With desktop bridge env -> session/new AND session/resume receive crab-macos MCP + guidance
    monkeypatch.setenv("CRAB_COLLAB_BROWSER_PORT", "19999")
    monkeypatch.setenv("CRAB_COLLAB_BROWSER_TOKEN", "test-bridge-token")
    log2 = tmp_path / "log2.jsonl"
    monkeypatch.setenv("FAKE_ACP_LOG", str(log2))
    ctx2 = AgentContext(workspace=tmp_path)
    ctx2.metadata["_voice_control"] = VoiceControl("clip-2")
    assert await run_acp_turn(ctx2, agent_def, "open safari") == "ok"
    sent2 = [json.loads(line) for line in log2.read_text(encoding="utf-8").splitlines() if line.strip()]
    new2 = [m for m in sent2 if m.get("method") == "session/new"][0]
    servers2 = new2["params"]["mcpServers"]
    assert len(servers2) == 1
    assert servers2[0]["type"] == "http"
    assert servers2[0]["name"] == MACOS_MCP_SERVER_NAME
    assert servers2[0]["url"].startswith("http://127.0.0.1:")
    assert servers2[0]["headers"][0]["name"] == "Authorization"
    appended = new2["params"]["_meta"]["antigravity"]["systemPrompt"]["append"]
    assert MACOS_MCP_SERVER_NAME in appended
    assert "Voice-control mode" in appended

    # Token from turn 2 must already be revoked after run_acp_turn exited
    revoked_token = servers2[0]["headers"][0]["value"].removeprefix("Bearer ")
    status, _, _ = await _post_json(
        servers2[0]["url"], {"jsonrpc": "2.0", "id": 1, "method": "ping"}, token=revoked_token
    )
    assert status == 401

    # 3) Resume turn also carries mcpServers
    log3 = tmp_path / "log3.jsonl"
    monkeypatch.setenv("FAKE_ACP_LOG", str(log3))
    monkeypatch.setenv("FAKE_ACP_LIST_ALL", "sess-prev")
    ctx3 = AgentContext(workspace=tmp_path)
    ctx3.metadata["_acp_session_id"] = "sess-prev"
    assert await run_acp_turn(ctx3, agent_def, "next step") == "ok"
    sent3 = [json.loads(line) for line in log3.read_text(encoding="utf-8").splitlines() if line.strip()]
    res3 = [m for m in sent3 if m.get("method") == "session/resume"][0]
    assert len(res3["params"]["mcpServers"]) == 1
    assert res3["params"]["mcpServers"][0]["name"] == MACOS_MCP_SERVER_NAME

    # Clean up shared loop server cleanly
    from crabagent.core.acp.macos_mcp import get_local_macos_mcp_server

    await get_local_macos_mcp_server().close()


async def test_bind_macos_mcp_yields_empty_without_bridge(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    monkeypatch.delenv("CRAB_COLLAB_BROWSER_PORT", raising=False)
    monkeypatch.delenv("CRAB_COLLAB_BROWSER_TOKEN", raising=False)
    ctx = AgentContext(workspace=tmp_path)
    async with bind_macos_mcp_for_turn(ctx) as servers:
        assert servers == []


def test_compact_observation_text_keeps_metadata_and_coord_hint():
    from crabagent.core.acp.macos_mcp import _to_mcp_content

    big_payload = {
        "ok": True,
        "windowId": 84218,
        "pid": 34774,
        "windowFrame": {"x": -1920, "y": 30, "width": 1920, "height": 1170},
        "nodes": [
            {"id": i, "role": "AXButton", "title": f"Button {i}", "frame": {"x": i * 10, "y": 20, "w": 80, "h": 24}}
            for i in range(250)
        ],
    }
    raw_text = json.dumps(big_payload, ensure_ascii=False, indent=2) + "\n\n坐标换算：global_x = -1920 + x。"
    assert len(raw_text) > 12000

    content = _to_mcp_content(
        [
            {"type": "text", "text": raw_text},
            {"type": "image_url", "image_url": {"url": f"data:image/jpeg;base64,{_PNG_B64}"}},
        ]
    )
    assert content[0]["type"] == "text"
    assert len(content[0]["text"]) <= 5800
    assert "84218" in content[0]["text"]
    assert "global_x = -1920 + x" in content[0]["text"]
    assert content[1]["type"] == "image"
    assert content[1]["mimeType"] == "image/jpeg"
