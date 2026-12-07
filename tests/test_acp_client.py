"""Tests for the ACP client/manager using a fake ``agy acp`` subprocess.

No network, no Google account: ``tests/fake_acp_agent.py`` speaks the same JSON-RPC.
"""

from __future__ import annotations

import asyncio
import json
import os
import sys
from pathlib import Path

import pytest

from crabagent.core.acp import permission as perm_mod
from crabagent.core.acp.client import ACPAuthRequired, ACPClient, ACPError

FAKE_AGENT = str(Path(__file__).parent / "fake_acp_agent.py")


def _env(tmp_path: Path, script: list[dict] | None = None, **extra: str) -> dict[str, str]:
    env = {
        **os.environ,
        "FAKE_ACP_SCRIPT": json.dumps(script or []),
        "FAKE_ACP_LOG": str(tmp_path / "acp.log"),
    }
    env.update(extra)
    return env


async def _sent(env: dict[str, str]) -> list[dict]:
    with open(env["FAKE_ACP_LOG"], encoding="utf-8") as fh:
        return [json.loads(line) for line in fh if line.strip()]


# ── client ──────────────────────────────────────────────────────────────────


async def test_initialize_handshake(tmp_path: Path):
    client = await ACPClient.connect([sys.executable, FAKE_AGENT], str(tmp_path), env=_env(tmp_path))
    try:
        info = await client.request("initialize", {"protocolVersion": 1, "clientCapabilities": {}})
        assert info["protocolVersion"] == 1
        assert info["agentInfo"]["name"] == "Fake ACP Server"
        # connect() already performed one initialize; the fake server answers both.
        sent = await _sent(_env(tmp_path))
        assert sent[0]["method"] == "initialize"
        assert sent[0]["params"]["clientCapabilities"]["terminal"] is False
    finally:
        await client.close()


async def test_permission_round_trip_during_prompt(tmp_path: Path):
    """A request with an id from the agent must be served, not treated as a response."""
    answered: list[dict] = []

    async def on_request(method, params):
        assert method == "session/request_permission"
        answered.append(params)
        return {"outcome": {"outcome": "selected", "optionId": "reject"}}

    script = [
        {"permission": {"kind": "execute", "title": "bash", "toolCallId": "tc9"}},
        {"notify": "agent_message_chunk", "text": "after permission"},
    ]
    client = await ACPClient.connect(
        [sys.executable, FAKE_AGENT], str(tmp_path), env=_env(tmp_path, script), on_request=on_request
    )
    try:
        result = await asyncio.wait_for(client.request("session/prompt", {"sessionId": "s", "prompt": []}), timeout=10)
        assert result["stopReason"] == "end_turn"
    finally:
        await client.close()
    assert answered and answered[0]["toolCall"]["toolCallId"] == "tc9"
    replies = [m for m in await _sent(_env(tmp_path, script)) if m.get("id") == 100]
    assert replies and replies[0]["result"]["outcome"]["optionId"] == "reject"


async def test_auth_required_is_typed(tmp_path: Path):
    with pytest.raises(ACPAuthRequired):
        client = await ACPClient.connect(
            [sys.executable, FAKE_AGENT], str(tmp_path), env=_env(tmp_path, FAKE_ACP_AUTH_REQUIRED="1")
        )
        try:
            await client.request("session/new", {"cwd": str(tmp_path)}, timeout=5)
        finally:
            await client.close()


async def test_request_timeout_raises(tmp_path: Path):
    env = _env(tmp_path, [{"sleep": 1.5}])
    client = await ACPClient.connect([sys.executable, FAKE_AGENT], str(tmp_path), env=env)
    try:
        with pytest.raises(ACPError) as exc:
            await client.request("session/prompt", {"sessionId": "s", "prompt": []}, timeout=0.2)
        assert "timed out" in str(exc.value)
    finally:
        await client.close()


async def test_process_exit_fails_pending_requests(tmp_path: Path):
    client = await ACPClient.connect([sys.executable, FAKE_AGENT], str(tmp_path), env=_env(tmp_path))
    fut = asyncio.ensure_future(client.request("unknown/forever", {}, timeout=5))
    await asyncio.sleep(0.05)
    client.process.kill()
    with pytest.raises(ACPError):
        await fut
    await client.close()


# ── permission policy ───────────────────────────────────────────────────────


async def test_permission_policy_auto_allows_read():
    decision = await perm_mod.handle_permission_request(
        {
            "toolCall": {"kind": "read", "title": "read file"},
            "options": [{"optionId": "a", "kind": "allow"}, {"optionId": "r", "kind": "reject"}],
        },
        confirm=None,
    )
    assert decision["outcome"]["optionId"] == "a"


async def test_permission_policy_denies_mutation_without_channel():
    decision = await perm_mod.handle_permission_request(
        {
            "toolCall": {"kind": "edit", "title": "write"},
            "options": [{"optionId": "a", "kind": "allow"}, {"optionId": "r", "kind": "reject"}],
        },
        confirm=None,
    )
    assert decision["outcome"]["optionId"] == "r"


async def test_permission_policy_asks_user_for_execute():
    asked: list[dict] = []

    async def confirm(tool_name, args, *extra):
        asked.append({"tool_name": tool_name, "args": args})
        return True

    decision = await perm_mod.handle_permission_request(
        {
            "toolCall": {"kind": "execute", "title": "bash", "content": {"command": "rm -rf /tmp/x"}},
            "options": [{"optionId": "ok", "kind": "allow_once"}, {"optionId": "r", "kind": "reject"}],
        },
        confirm=confirm,
    )
    assert decision["outcome"]["optionId"] == "ok"
    assert asked and "rm -rf /tmp/x" in asked[0]["args"]["summary"]


# ── manager (full sub-agent run) ────────────────────────────────────────────


class _FakeBus:
    def __init__(self):
        self.events: list = []

    async def emit(self, event):
        self.events.append(event)


class _FakeContext:
    def __init__(self, workspace: Path, confirm_result: bool | None = None):
        from crabagent.core.event import AgentEvent, EventType  # noqa: F401

        self.workspace = workspace
        self.event_bus = _FakeBus()
        self.metadata = {"user_id": 0, "session_id": ""}
        self.messages: list[dict] = []
        self.locale = "en"
        self.confirm_callback = (lambda *a, **k: None) if confirm_result is not None else None
        self._confirm_result = confirm_result
        self.confirmed: list[dict] = []
        self.spans: list[dict] = []
        self._span_counter = 0
        self.current_agent = "default"
        self.approved_tools: set[str] = set()
        self.usage_records: list[dict] = []

    async def confirm(self, tool_name, args, *extra):
        self.confirmed.append(args)
        return bool(self._confirm_result)


def _agent_def(command: str = sys.executable, **cfg) -> dict:
    args = [FAKE_AGENT]
    base = {
        "name": "antigravity",
        "display_name": "Antigravity",
        "role": "External coding agent",
        "goal": "Do the task",
        "model": "gemini-b",
        "runtime": "acp",
        "runtime_config": json.dumps({"command": command, "args": args, **cfg}),
    }
    return base


async def test_run_acp_sub_agent_streams_and_returns(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    monkeypatch.setenv(
        "FAKE_ACP_SCRIPT",
        json.dumps(
            [
                {"notify": "agent_thought_chunk", "text": "thinking..."},
                {"notify": "tool_call", "title": "view", "kind": "read", "toolCallId": "t1"},
                {
                    "notify": "tool_call_update",
                    "toolCallId": "t1",
                    "status": "completed",
                    "content": [{"type": "content", "content": {"type": "text", "text": "file body"}}],
                },
                {"notify": "usage_update", "usage": {"used": 321, "size": 1048576}},
                {"notify": "agent_message_chunk", "text": "All "},
                {"notify": "agent_message_chunk", "text": "done."},
            ]
        ),
    )
    monkeypatch.setenv("FAKE_ACP_LOG", str(tmp_path / "log"))
    ctx = _FakeContext(tmp_path)
    from crabagent.core.acp.manager import run_acp_sub_agent

    result = await run_acp_sub_agent(
        "antigravity", "summarize repo", ctx, _agent_def(), sub_id="antigravity_x", session_id=""
    )
    assert result == "All done."

    types = [e.type.value for e in ctx.event_bus.events]
    assert types[0] == "sub_agent_start"
    assert "sub_agent_text_delta" in types
    assert "sub_agent_tool_call" in types
    assert "sub_agent_tool_result" in types
    assert types[-1] == "sub_agent_end"
    # Intermediate in_progress updates are not surfaced; one terminal result per tool call.
    assert types.count("sub_agent_tool_result") == 1
    tool_res = next(e.data for e in ctx.event_bus.events if e.type.value == "sub_agent_tool_result")
    assert tool_res["status"] == "completed" and "file body" in tool_res["result"]
    end = ctx.event_bus.events[-1].data
    # 120 = the final usage breakdown (100 input + 20 output). The streamed
    # usage_update value (321) is context occupancy and is no longer reported as cost.
    assert end["runtime"] == "acp" and end["tokens"] == 120 and end["result"] == "All done."

    # Model + mode go through session/set_config_option with server-listed values.
    # No session_mode configured → "default", the mode that asks the most.
    sent = await _sent({"FAKE_ACP_LOG": str(tmp_path / "log")})
    set_cfg = {
        m["params"]["configId"]: m["params"]["value"] for m in sent if m.get("method") == "session/set_config_option"
    }
    assert set_cfg.get("model") == "gemini-b"
    assert set_cfg.get("mode") == "default"
    assert "thought_level" not in set_cfg  # not configured → keep server default
    new_msg = [m for m in sent if m.get("method") == "session/new"][0]
    assert new_msg["params"]["_meta"]["antigravity"]["systemPrompt"]["append"].startswith(
        "You are running inside CrabAgent"
    )
    prompt = [m for m in sent if m.get("method") == "session/prompt"][0]
    assert "## Your Task\nsummarize repo" in prompt["params"]["prompt"][0]["text"]


async def test_sub_agent_tool_call_cleans_json_title(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    """Regression: agy's orchestration tools serialise the task list into ``title``; the
    sub-agent card must show the sub-task names, not ``[{"status":"done",...``."""
    monkeypatch.setenv(
        "FAKE_ACP_SCRIPT",
        json.dumps(
            [
                {
                    "notify": "tool_call",
                    "title": '[{"status":"done","title":"Reproduce web crash"},{"status":"pending","title":"Fix it"}]',
                    "kind": "other",
                    "toolCallId": "m1",
                },
                {"notify": "tool_call_update", "toolCallId": "m1", "status": "completed", "content": []},
            ]
        ),
    )
    monkeypatch.setenv("FAKE_ACP_LOG", str(tmp_path / "log"))
    ctx = _FakeContext(tmp_path)
    from crabagent.core.acp.manager import run_acp_sub_agent

    await run_acp_sub_agent("antigravity", "go", ctx, _agent_def(), sub_id="antigravity_x", session_id="")
    call = next(e.data for e in ctx.event_bus.events if e.type.value == "sub_agent_tool_call")
    assert call["name"] == "other:Reproduce web crash / Fix it"


async def test_run_acp_sub_agent_bubbles_permission_to_user(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    monkeypatch.setenv(
        "FAKE_ACP_SCRIPT",
        json.dumps(
            [
                {"permission": {"kind": "execute", "title": "bash", "rawInput": {"command": "make test"}}},
                {"notify": "agent_message_chunk", "text": "ran tests"},
            ]
        ),
    )
    monkeypatch.setenv("FAKE_ACP_LOG", str(tmp_path / "log"))
    ctx = _FakeContext(tmp_path, confirm_result=True)
    from crabagent.core.acp.manager import run_acp_sub_agent

    result = await run_acp_sub_agent(
        "antigravity", "run tests", ctx, _agent_def(), sub_id="antigravity_y", session_id=""
    )
    assert result == "ran tests"
    assert ctx.confirmed and ctx.confirmed[0]["kind"] == "execute" and "make test" in ctx.confirmed[0]["summary"]
    sent = await _sent({"FAKE_ACP_LOG": str(tmp_path / "log")})
    replies = [m for m in sent if m.get("id") == 100]
    assert replies and replies[0]["result"]["outcome"]["optionId"] == "allow"


async def test_run_acp_sub_agent_denies_mutation_when_user_rejects(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    monkeypatch.setenv(
        "FAKE_ACP_SCRIPT",
        json.dumps(
            [
                {"permission": {"kind": "edit", "title": "write file"}},
                {"notify": "agent_message_chunk", "text": "ok I won't"},
            ]
        ),
    )
    monkeypatch.setenv("FAKE_ACP_LOG", str(tmp_path / "log"))
    ctx = _FakeContext(tmp_path, confirm_result=False)
    from crabagent.core.acp.manager import run_acp_sub_agent

    result = await run_acp_sub_agent("antigravity", "edit", ctx, _agent_def(), sub_id="antigravity_z", session_id="")
    assert result == "ok I won't"
    sent = await _sent({"FAKE_ACP_LOG": str(tmp_path / "log")})
    replies = [m for m in sent if m.get("id") == 100]
    assert replies and replies[0]["result"]["outcome"]["optionId"] == "reject"


async def test_run_acp_sub_agent_missing_binary_raises(tmp_path: Path):
    ctx = _FakeContext(tmp_path)
    from crabagent.core.acp.manager import run_acp_sub_agent

    with pytest.raises(RuntimeError, match="binary not found"):
        await run_acp_sub_agent(
            "antigravity", "x", ctx, _agent_def(command="/nonexistent/agy"), sub_id="s", session_id=""
        )


async def test_session_mode_comes_from_profile_not_per_call(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    """The profile's session_mode is what gets sent; a per-call option cannot switch it."""
    from crabagent.core.acp import manager as mgr
    from crabagent.core.acp.manager import DEFAULT_ARGS, merge_options

    assert "--sandbox" in DEFAULT_ARGS, "commands must run inside agy's terminal sandbox"

    monkeypatch.setenv("FAKE_ACP_SCRIPT", json.dumps([{"notify": "agent_message_chunk", "text": "ok"}]))
    monkeypatch.setenv("FAKE_ACP_LOG", str(tmp_path / "log"))
    ctx = _FakeContext(tmp_path)
    agent_def = _agent_def(session_mode="accept-edits")
    await mgr.run_acp_sub_agent(
        "antigravity", "t", ctx, agent_def, sub_id="s", session_id="", options={"session_mode": "auto"}
    )
    sent = await _sent({"FAKE_ACP_LOG": str(tmp_path / "log")})
    cfgs = [
        (m["params"]["configId"], m["params"]["value"]) for m in sent if m.get("method") == "session/set_config_option"
    ]
    assert ("mode", "accept-edits") in cfgs
    assert ("mode", "auto") not in cfgs
    # merge_options only honours model / thinking level, so the mode can't be smuggled in.
    assert "session_mode" not in merge_options({}, {"session_mode": "auto", "model": "gemini-a"})


async def test_spawn_sub_agent_dispatches_acp_runtime(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    """spawn_sub_agent routes runtime=acp profiles to the ACP branch."""
    from crabagent.core.agent import agents as agents_mod

    called: dict = {}

    async def fake_run(agent_name, task, parent_context, agent_def, **kw):
        called["args"] = (agent_name, task, agent_def["runtime"], kw)
        return "acp says hi"

    monkeypatch.setattr(agents_mod, "get_agent", lambda name: _coro(_ready_acp_profile(name)))
    from crabagent.core.acp import manager as mgr

    monkeypatch.setattr(mgr, "run_acp_sub_agent", fake_run)
    ctx = _FakeContext(tmp_path)
    out = await agents_mod.spawn_sub_agent("antigravity", "do it", ctx)
    assert out == "acp says hi"
    assert called["args"][2] == "acp" and called["args"][3]["sub_id"].startswith("antigravity_")


async def test_spawn_sub_agent_refuses_background_for_acp(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    from crabagent.core.agent import agents as agents_mod

    async def fake_run(*a, **k):
        raise AssertionError("must not run")

    monkeypatch.setattr(agents_mod, "get_agent", lambda name: _coro(_ready_acp_profile(name)))
    from crabagent.core.acp import manager as mgr

    monkeypatch.setattr(mgr, "run_acp_sub_agent", fake_run)
    ctx = _FakeContext(tmp_path)
    out = await agents_mod.spawn_sub_agent("antigravity", "bg", ctx, background=True)
    assert isinstance(out, agents_mod.BackgroundAgentResult) and out.status == "failed" and "background" in out.result


async def _coro(value):
    return value


def _ready_acp_profile(name: str) -> dict:
    """A profile whose recorded check matches its launch identity (i.e. runnable)."""
    from crabagent.core.acp.setup import launch_identity

    config = {"command": sys.executable, "args": [FAKE_AGENT]}
    identity = launch_identity(name, config)
    assert identity is not None, "test fake agent must resolve to a real executable"
    return {
        "name": name,
        "display_name": "AG",
        "runtime": "acp",
        "enabled": True,
        "acp_check": f"ready:{identity[1]}",
        "runtime_config": json.dumps(config),
    }


def test_unwrap_update_handles_both_shapes():
    from crabagent.core.acp.client import unwrap_update

    nested = {"sessionId": "s", "update": {"sessionUpdate": "agent_message_chunk", "content": {"text": "hi"}}}
    assert unwrap_update(nested) == {
        "sessionId": "s",
        "sessionUpdate": "agent_message_chunk",
        "content": {"text": "hi"},
    }
    flat = {"sessionId": "s", "sessionUpdate": "agent_message_chunk", "content": {"text": "hi"}}
    assert unwrap_update(flat) == flat


def test_split_model_spec():
    from crabagent.core.acp.manager import split_model_spec

    assert split_model_spec("gemini-4-neon-high") == ("gemini-4-neon", "high")
    assert split_model_spec("gemini-4-carbon-xhigh") == ("gemini-4-carbon", "xhigh")
    assert split_model_spec("gemini-4-neon") == ("gemini-4-neon", "")
    assert split_model_spec("claude-sonnet-5-5") == ("claude-sonnet-5-5", "")


async def test_mode_pinned_even_without_model(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    """Safety: mode=default is always sent when the server offers it, even with no model pref."""
    monkeypatch.setenv("FAKE_ACP_SCRIPT", json.dumps([{"notify": "agent_message_chunk", "text": "ok"}]))
    monkeypatch.setenv("FAKE_ACP_LOG", str(tmp_path / "log"))
    ctx = _FakeContext(tmp_path)
    from crabagent.core.acp.manager import run_acp_sub_agent

    agent_def = _agent_def()
    agent_def["model"] = ""
    await run_acp_sub_agent("antigravity", "t", ctx, agent_def, sub_id="s", session_id="")
    sent = await _sent({"FAKE_ACP_LOG": str(tmp_path / "log")})
    cfgs = [
        (m["params"]["configId"], m["params"]["value"]) for m in sent if m.get("method") == "session/set_config_option"
    ]
    assert ("mode", "default") in cfgs
    assert all(cid != "model" for cid, _ in cfgs)


def test_describe_tool_call_reads_antigravity_raw_input():
    from crabagent.core.acp.permission import describe_tool_call

    tc = {
        "toolCallId": "call_1",
        "name": "run_command",
        "title": "ls -la",
        "kind": "execute",
        "status": "pending",
        "rawInput": {"CommandLine": "ls -la && ls -la src/", "WaitMsBeforeAsync": 5000},
    }
    s = describe_tool_call(tc)
    assert s.startswith("[execute] ls -la")
    assert "ls -la && ls -la src/" in s
    assert "WaitMsBeforeAsync" not in s  # the command is shown, not the raw blob

    edit_tc = {"kind": "edit", "title": "view_file", "rawInput": {"TargetFile": "/tmp/x.py"}}
    assert "/tmp/x.py" in describe_tool_call(edit_tc)


# ── per-call options: model / thinking_level ────────────────────────────────


def test_merge_options_only_accepts_model_fields():
    from crabagent.core.acp.manager import merge_options

    base = {"command": "agy", "args": ["acp"], "default_model": "gemini-4-neon", "thinking_level": "high"}
    merged = merge_options(
        base, {"model": "gemini-4-carbon", "thinking_level": "low", "command": "evil", "args": ["x"]}
    )
    assert merged["default_model"] == "gemini-4-carbon"
    assert merged["thinking_level"] == "low"
    assert merged["command"] == "agy" and merged["args"] == ["acp"]  # untouched
    assert base["default_model"] == "gemini-4-neon"  # input not mutated
    assert merge_options(base, None) is base
    assert merge_options(base, {}) is base


async def test_run_acp_sub_agent_applies_call_options(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    monkeypatch.setenv("FAKE_ACP_SCRIPT", json.dumps([{"notify": "agent_message_chunk", "text": "ok"}]))
    monkeypatch.setenv("FAKE_ACP_LOG", str(tmp_path / "log"))
    ctx = _FakeContext(tmp_path)
    from crabagent.core.acp.manager import run_acp_sub_agent

    agent_def = _agent_def()  # profile model = gemini-b
    await run_acp_sub_agent(
        "antigravity",
        "t",
        ctx,
        agent_def,
        sub_id="s",
        session_id="",
        options={"model": "gemini-a", "thinking_level": "high"},
    )
    sent = await _sent({"FAKE_ACP_LOG": str(tmp_path / "log")})
    cfgs = {
        m["params"]["configId"]: m["params"]["value"] for m in sent if m.get("method") == "session/set_config_option"
    }
    assert cfgs["model"] == "gemini-a"  # call option beats profile
    assert cfgs["thought_level"] == "high"
    assert cfgs["mode"] == "default"
    start = ctx.event_bus.events[0].data
    assert start["model"] == "gemini-a"  # metadata reflects the effective model


async def test_delegate_task_passes_options_to_spawn(monkeypatch: pytest.MonkeyPatch):
    from crabagent.core.agent import agents as agents_mod
    from crabagent.core.agent.tools.agent import delegate_task

    captured: dict = {}

    async def fake_spawn(agent_name, task, parent_context, **kw):
        captured.update(kw)
        return "done"

    monkeypatch.setattr(agents_mod, "spawn_sub_agent", fake_spawn)
    ctx = _FakeContext(Path("."))
    assert await delegate_task("antigravity", "t", {"model": "gemini-4-carbon"}, ctx) == "done"
    assert captured["options"] == {"model": "gemini-4-carbon"}
    await delegate_task("antigravity", "t", None, ctx)
    assert captured["options"] is None


async def test_list_agents_shows_acp_catalogue(monkeypatch: pytest.MonkeyPatch):
    from crabagent.core.acp import manager as mgr
    from crabagent.core.agent import agents as agents_mod
    from crabagent.core.agent.tools import agent as agent_tools

    async def fake_registry():
        return [
            {"name": "coder", "display_name": "Code Expert", "role": "r", "goal": "g", "runtime": "llm"},
            {
                "name": "antigravity",
                "display_name": "Antigravity",
                "role": "External",
                "goal": "g",
                "runtime": "acp",
                "runtime_config": '{"command": "agy"}',
                "model": "",
            },
        ]

    async def fake_models(command="agy"):
        assert command == "agy"
        return {"models": [{"id": "gemini-4-carbon", "name": "Gemini 4 Carbon"}], "thinking_levels": ["low", "high"]}

    monkeypatch.setattr(agents_mod, "load_agent_registry", fake_registry)
    monkeypatch.setattr(mgr, "list_available_models", fake_models)
    out = await agent_tools.list_agents()
    assert "Type: External agent" in out
    assert "Models: gemini-4-carbon" in out
    assert "Thinking levels: low, high" in out
    assert "options=" in out
    coder_section = out.split("**Code Expert**")[1].split("**")[0]
    assert "Models:" not in coder_section


def test_find_executable_falls_back_to_known_bin_dirs(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    """Packaged app has PATH=/usr/bin:/bin:... — a Homebrew binary must still be found."""
    from crabagent.core.acp import manager as mgr

    fake_bin = tmp_path / "bin"
    fake_bin.mkdir()
    agy = fake_bin / "agy"
    agy.write_text("#!/bin/sh\n")
    agy.chmod(0o755)
    monkeypatch.setattr(mgr.shutil, "which", lambda c: None)
    monkeypatch.setattr(mgr, "KNOWN_BIN_DIRS", (str(fake_bin),))
    assert mgr.find_executable("agy") == str(agy)
    assert mgr.resolve_command({"command": "agy", "args": ["acp"]}) == [str(agy), "acp"]
    # Missing everywhere → None, and an explicit path is honoured without the fallback.
    assert mgr.find_executable("definitely-not-here") is None
    assert mgr.resolve_command({"command": "/nope/agy"}) is None
    assert mgr.find_executable(str(agy)) == str(agy)


async def test_permission_bridge_honours_confirm_arity():
    """A bound ``AgentContext.confirm`` takes no origin; passing one raised TypeError.

    That exception was swallowed into a denial, so the user saw no approval card while
    the agent was refused — the exact failure seen with Antigravity in chat mode.
    """
    from crabagent.core.agent.context import AgentContext

    params = {
        "toolCall": {
            "toolCallId": "tc",
            "kind": "execute",
            "title": "find",
            "rawInput": {"CommandLine": "find ios | sort"},
        },
        "options": [{"optionId": "allow", "kind": "allow_once"}, {"optionId": "deny", "kind": "reject_once"}],
    }

    # 1) Chat mode: bound method (2 positional) with an origin supplied by the bridge.
    ctx = AgentContext(workspace=Path("."))
    asked: list[tuple] = []

    async def cb(tool_name, args, origin=None):
        asked.append(origin)
        return True

    ctx.confirm_callback = cb
    decision = await perm_mod.handle_permission_request(
        params, confirm=ctx.confirm, origin={"agent_name": "antigravity"}, approved=set()
    )
    assert decision["outcome"]["optionId"] == "allow"
    assert asked == [None]  # AgentContext.confirm passes no origin; it reads its own metadata

    # 2) Sub-agent mode: a 3-arg lambda does receive the origin.
    origins: list = []

    async def three(tool_name, args, origin=None):
        origins.append(origin)
        return True

    decision = await perm_mod.handle_permission_request(
        params, confirm=three, origin={"agent_name": "x"}, approved=set()
    )
    assert decision["outcome"]["optionId"] == "allow" and origins == [{"agent_name": "x"}]

    # 3) A strict 2-arg callable is still called with two arguments.
    async def strict(tool_name, args):
        return True

    decision = await perm_mod.handle_permission_request(params, confirm=strict, approved=set())
    assert decision["outcome"]["optionId"] == "allow"


async def test_sub_agent_end_event_reports_context_occupancy(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    """The end-of-turn event's ``tokens`` is context occupancy; the usage row has cost.

    Two different questions: "how full is the window" (capsule / event) versus "what
    did this spend" (the usage record the stats bar adds up).
    """
    monkeypatch.setenv("FAKE_ACP_SCRIPT", json.dumps([{"notify": "agent_message_chunk", "text": "ok"}]))
    monkeypatch.setenv(
        "FAKE_ACP_USAGE",
        json.dumps({"inputTokens": 300, "outputTokens": 50, "totalTokens": 700_000}),
    )
    monkeypatch.setenv("FAKE_ACP_LOG", str(tmp_path / "log"))
    from crabagent.core.acp.manager import run_acp_sub_agent

    ctx = _FakeContext(tmp_path)
    await run_acp_sub_agent("antigravity", "t", ctx, _agent_def(), sub_id="s", session_id="")

    end = next(e.data for e in ctx.event_bus.events if e.type.value == "sub_agent_end")
    assert end["tokens"] == 700_000, "event carries context occupancy"

    # ...while the usage row records what the call actually consumed, attributed to
    # the external agent itself rather than the parent LLM agent.
    assert len(ctx.usage_records) == 1
    record = ctx.usage_records[0]
    assert record["agent_name"] == "antigravity"
    assert record["model"] == "gemini-b"
    assert record["provider"] == "antigravity-acp"
    assert record["call_count"] >= 1
    assert record["prompt_tokens"] == 300
    assert record["completion_tokens"] == 50
    assert record["non_cached_tokens"] == 300
