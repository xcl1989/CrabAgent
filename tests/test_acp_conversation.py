"""ACP conversation mode: the external agent owns the whole turn and speaks the *main*
event vocabulary so persistence / run recorder / frontend work unchanged."""

from __future__ import annotations

import json
import sys
from pathlib import Path

import pytest

FAKE_AGENT = str(Path(__file__).parent / "fake_acp_agent.py")


class _Bus:
    def __init__(self):
        self.events = []

    async def emit(self, event):
        self.events.append(event)

    def types(self):
        return [e.type.value for e in self.events]


def _Ctx(workspace: Path, confirm_result: bool | None = None):
    """A *real* AgentContext (so read-only properties behave as in production) with a
    recording event bus. ``confirm_result=None`` means "no interactive channel"."""
    from crabagent.core.agent.context import AgentContext

    ctx = AgentContext(workspace=workspace)
    ctx.event_bus = _Bus()
    ctx.metadata = {"user_id": 0, "session_id": ""}
    ctx.confirm_callback = (lambda *a, **k: None) if confirm_result is not None else None
    ctx._confirm_result = confirm_result
    ctx.confirmed = []

    async def _confirm(tool_name, args, *extra):
        ctx.confirmed.append(args)
        return bool(confirm_result)

    ctx.confirm = _confirm
    return ctx


def _agent_def(**cfg) -> dict:
    base = {
        "name": "antigravity",
        "display_name": "Antigravity",
        "role": "External coding agent",
        "goal": "g",
        "model": "gemini-b",
        "runtime": "acp",
        "runtime_config": json.dumps({"command": sys.executable, "args": [FAKE_AGENT], **cfg}),
    }
    return base


async def test_conversation_turn_emits_main_events(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    monkeypatch.setenv(
        "FAKE_ACP_SCRIPT",
        json.dumps(
            [
                {"notify": "agent_thought_chunk", "text": "let me think"},
                {"notify": "tool_call", "title": "view", "kind": "read", "toolCallId": "t1"},
                {
                    "notify": "tool_call_update",
                    "toolCallId": "t1",
                    "status": "completed",
                    "content": [{"type": "content", "content": {"type": "text", "text": "body"}}],
                },
                {"notify": "agent_message_chunk", "text": "Hello "},
                {"notify": "agent_message_chunk", "text": "world"},
            ]
        ),
    )
    monkeypatch.setenv("FAKE_ACP_LOG", str(tmp_path / "log"))
    ctx = _Ctx(tmp_path)
    from crabagent.core.acp.conversation import run_acp_turn

    out = await run_acp_turn(ctx, _agent_def(), "say hi")
    assert out == "Hello world"
    types = ctx.event_bus.types()
    assert types[0] == "agent_start"
    assert "thinking_delta" in types and "text_delta" in types
    assert "tool_call" in types and "tool_result" in types
    assert types[-1] == "message_created"
    assert types.count("text_done") == 1, types
    assert not any(t.startswith("sub_agent") for t in types), types

    msg = ctx.event_bus.events[-1].data["message"]
    assert msg["role"] == "assistant" and msg["content"] == "Hello world"
    assert msg["reasoning_content"] == "let me think"
    assert msg["runtime"] == "acp" and msg["agent"] == "antigravity"
    assert ctx.messages[-1] is msg  # appended for follow-up turns
    assert ctx.metadata["_acp_session_id"] == "fake-session-1"
    assert ctx.metadata["resolved_provider_type"] == "acp"
    # Token accounting goes through the base counters; the read-only aggregates follow.
    assert ctx.accumulated_prompt == 100 and ctx.accumulated_completion == 20
    assert ctx.accumulated_total == 120
    assert ctx.accumulated_total_consumed == 120
    assert ctx.visible_tokens == 0 or ctx.visible_tokens == ctx.accumulated_total

    # Model/mode are applied on the fresh session.
    sent = [json.loads(line) for line in open(tmp_path / "log", encoding="utf-8") if line.strip()]
    cfgs = {
        m["params"]["configId"]: m["params"]["value"] for m in sent if m.get("method") == "session/set_config_option"
    }
    assert cfgs == {"model": "gemini-b", "mode": "default"}
    prompt = [m for m in sent if m.get("method") == "session/prompt"][0]
    assert prompt["params"]["prompt"][0]["text"] == "say hi"  # no transcript on first turn


async def test_text_across_tool_call_closes_each_segment_once(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    """Regression: the reply used to render twice at the end of a streamed turn.

    agy streams one flat sequence of ``agent_message_chunk`` across tool calls, but
    the frontend opens a new assistant bubble after every tool card and expects one
    ``text_done`` per bubble. We used to emit a single ``text_done`` with the whole
    concatenated turn, which the frontend applied to *every* open bubble — both then
    showed the full text until a reload replaced them with the DB copy.
    """
    monkeypatch.setenv(
        "FAKE_ACP_SCRIPT",
        json.dumps(
            [
                {"notify": "agent_message_chunk", "text": "calling the tool..."},
                {"notify": "tool_call", "title": "generate_image", "kind": "other", "toolCallId": "t1"},
                {
                    "notify": "tool_call_update",
                    "toolCallId": "t1",
                    "status": "completed",
                    "content": [{"type": "content", "content": {"type": "text", "text": "done"}}],
                },
                {"notify": "agent_message_chunk", "text": "image "},
                {"notify": "agent_message_chunk", "text": "ready"},
            ]
        ),
    )
    monkeypatch.setenv("FAKE_ACP_LOG", str(tmp_path / "log"))
    ctx = _Ctx(tmp_path)
    from crabagent.core.acp.conversation import run_acp_turn

    out = await run_acp_turn(ctx, _agent_def(), "make one")
    assert out == "calling the tool...image ready"

    events = ctx.event_bus.events
    done = [e.data["text"] for e in events if e.type.value == "text_done"]
    # One per bubble, each carrying only its own segment — never the concatenated turn.
    assert done == ["calling the tool...", "image ready"], done
    assert all(d != out for d in done)
    # The first segment is closed *before* the tool card that splits the bubbles.
    order = [e.type.value for e in events]
    assert order.index("text_done") < order.index("tool_call")
    assert order[-1] == "message_created"
    # DB copy replays the same shape the stream showed: one assistant row per
    # text segment, the first one declaring the tool call, then the tool result.
    rows = ctx.messages
    assert [m["role"] for m in rows] == ["assistant", "tool", "assistant"]
    assert rows[0]["content"] == "calling the tool..." and rows[0]["tool_calls"][0]["id"] == "t1"
    assert rows[1]["tool_call_id"] == "t1" and rows[1]["name"] == "other:generate_image"
    assert rows[2]["content"] == "image ready"


async def test_generated_image_path_renders_inline(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    """The image tool reports its output as a bare path; the streamed bubble and the
    persisted message both carry it as Markdown so the chat shows the picture."""
    img = tmp_path / ".gemini" / "brain" / "sid" / "earth.jpg"
    img.parent.mkdir(parents=True)
    img.write_bytes(b"\xff\xd8\xff")
    monkeypatch.setenv(
        "FAKE_ACP_SCRIPT",
        json.dumps([{"notify": "agent_message_chunk", "text": f"路径：{img}"}]),
    )
    monkeypatch.setenv("FAKE_ACP_LOG", str(tmp_path / "log"))
    ctx = _Ctx(tmp_path)
    from crabagent.core.acp.conversation import run_acp_turn

    out = await run_acp_turn(ctx, _agent_def(), "make one")
    assert f"![earth.jpg]({img})" in out
    done = [e.data["text"] for e in ctx.event_bus.events if e.type.value == "text_done"]
    assert done and f"![earth.jpg]({img})" in done[-1]
    assert ctx.messages[-1]["content"] == out


async def test_tool_calls_are_persisted_for_reload(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    """Regression: tool cards were visible while streaming but gone after a reload.

    TOOL_CALL / TOOL_RESULT events render live only; persistence happens through
    MESSAGE_CREATED. The turn is now written as one assistant row per text segment
    (declaring the calls made right after it) followed by one ``role=tool`` row per
    call — the same shape run_agent produces, so ``dbMessagesToChat`` rebuilds the
    cards. Mirrors a real quota-check turn: text, three consecutive calls, text.
    """
    monkeypatch.setenv(
        "FAKE_ACP_SCRIPT",
        json.dumps(
            [
                {"notify": "agent_message_chunk", "text": "Subscription endpoints are deprecated."},
                {
                    "notify": "tool_call",
                    "title": "File",
                    "kind": "read",
                    "toolCallId": "c1",
                    "rawInput": {"AbsolutePath": "/x/SKILL.md"},
                },
                {
                    "notify": "tool_call_update",
                    "toolCallId": "c1",
                    "status": "completed",
                    "content": [{"type": "content", "content": {"type": "text", "text": "guide body"}}],
                },
                {
                    "notify": "tool_call",
                    "title": "search",
                    "kind": "search",
                    "toolCallId": "c2",
                    "rawInput": {"query": "quota"},
                },
                {
                    "notify": "tool_call",
                    "title": "search",
                    "kind": "search",
                    "toolCallId": "c3",
                    "rawInput": {"query": "limit"},
                },
                {
                    "notify": "tool_call_update",
                    "toolCallId": "c2",
                    "status": "completed",
                    "rawOutput": "3 images / hour",
                },
                {"notify": "tool_call_update", "toolCallId": "c3", "status": "failed", "rawOutput": "nothing found"},
                {"notify": "agent_message_chunk", "text": "每小时 3 张。"},
            ]
        ),
    )
    monkeypatch.setenv("FAKE_ACP_LOG", str(tmp_path / "log"))
    ctx = _Ctx(tmp_path)
    from crabagent.core.acp.conversation import run_acp_turn

    out = await run_acp_turn(ctx, _agent_def(), "quota?")
    assert out == "Subscription endpoints are deprecated.每小时 3 张。"

    rows = ctx.messages
    # c2/c3 are issued together: both declarations arrive, then both results — the
    # same order the live stream showed the cards. dbMessagesToChat matches result
    # rows to declarations by tool_call_id, so this replays correctly.
    assert [(m["role"], m.get("tool_call_id")) for m in rows] == [
        ("assistant", None),
        ("tool", "c1"),
        ("assistant", None),
        ("assistant", None),
        ("tool", "c2"),
        ("tool", "c3"),
        ("assistant", None),
    ]
    # Each declaration row carries exactly one call, in OpenAI shape.
    decl = [m for m in rows if m["role"] == "assistant" and m.get("tool_calls")]
    assert [[tc["id"] for tc in m["tool_calls"]] for m in decl] == [["c1"], ["c2"], ["c3"]]
    assert decl[0]["content"] == "Subscription endpoints are deprecated."
    assert decl[1]["content"] == "" and decl[2]["content"] == ""  # no text between the calls
    assert json.loads(decl[1]["tool_calls"][0]["function"]["arguments"]) == {"query": "quota"}
    assert decl[1]["tool_calls"][0]["function"]["name"] == "search:search"
    # Result rows name the tool and keep the terminal payload.
    tools = {m["tool_call_id"]: m for m in rows if m["role"] == "tool"}
    assert tools["c1"]["name"] == "read:File" and tools["c1"]["content"] == "guide body"
    assert tools["c2"]["content"] == "3 images / hour"
    assert tools["c3"]["content"] == "nothing found"
    assert rows[-1]["content"] == "每小时 3 张。"
    # Every row was announced for persistence, in order.
    created = [e.data["message"] for e in ctx.event_bus.events if e.type.value == "message_created"]
    assert created == rows


async def test_terminal_update_without_tool_call_still_persists_declaration(tmp_path: Path, monkeypatch):
    """agy may report only the completion of a call; the tool row needs a matching
    declaration or dbMessagesToChat cannot rebuild the card."""
    monkeypatch.setenv(
        "FAKE_ACP_SCRIPT",
        json.dumps(
            [{"notify": "tool_call_update", "toolCallId": "z1", "status": "completed", "title": "view", "kind": "read"}]
        ),
    )
    monkeypatch.setenv("FAKE_ACP_LOG", str(tmp_path / "log"))
    ctx = _Ctx(tmp_path)
    from crabagent.core.acp.conversation import run_acp_turn

    await run_acp_turn(ctx, _agent_def(), "go")
    roles = [(m["role"], m.get("tool_call_id")) for m in ctx.messages]
    assert roles == [("assistant", None), ("tool", "z1"), ("assistant", None)]
    assert ctx.messages[0]["tool_calls"][0]["id"] == "z1"


async def test_usage_maps_agy_semantics_not_openai(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    """agy's usage fields are not OpenAI's (probed against the real agent):

    inputTokens        = this turn's *uncached* input
    cachedReadTokens   = this turn's cached input
    totalTokens / used = the agent's current context-window occupancy

    Mapping inputTokens onto accumulated_prompt (as if it were prompt_tokens) made
    ``prompt - cached`` negative and the stats bar jump between unrelated numbers.
    """
    monkeypatch.setenv(
        "FAKE_ACP_USAGE",
        json.dumps(
            {
                "inputTokens": 2162,
                "outputTokens": 22,
                "cachedReadTokens": 13573,
                "thoughtTokens": 20,
                "totalTokens": 15757,
            }
        ),
    )
    monkeypatch.setenv(
        "FAKE_ACP_SCRIPT",
        json.dumps(
            [
                {"notify": "usage_update", "usage": {"used": 15757, "size": 1048576}},
                {"notify": "agent_message_chunk", "text": "two"},
            ]
        ),
    )
    monkeypatch.setenv("FAKE_ACP_LOG", str(tmp_path / "log"))
    ctx = _Ctx(tmp_path)
    from crabagent.core.acp.conversation import run_acp_turn

    await run_acp_turn(ctx, _agent_def(), "say two")
    assert ctx.accumulated_prompt == 2162 + 13573
    assert ctx.accumulated_cached == 13573
    assert ctx.accumulated_non_cached == 2162  # never negative
    assert ctx.accumulated_completion == 22
    assert ctx.accumulated_total_consumed == 2162 + 22
    # The capsule shows the agent's context-window occupancy — "how full is the
    # window", which is what a reader wants at the end of a turn. Spend lives in the
    # chat stats bar (fed by token_usage), not here.
    assert ctx.visible_tokens == 15757


async def test_usage_falls_back_when_agy_omits_cached_and_total(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    monkeypatch.setenv("FAKE_ACP_USAGE", json.dumps({"inputTokens": 40, "outputTokens": 5}))
    monkeypatch.setenv("FAKE_ACP_SCRIPT", json.dumps([{"notify": "agent_message_chunk", "text": "x"}]))
    monkeypatch.setenv("FAKE_ACP_LOG", str(tmp_path / "log"))
    ctx = _Ctx(tmp_path)
    from crabagent.core.acp.conversation import run_acp_turn

    await run_acp_turn(ctx, _agent_def(), "x")
    assert ctx.accumulated_prompt == 40 and ctx.accumulated_cached == 0
    # agy sent no occupancy, so fall back to this turn's input + output.
    assert ctx.visible_tokens == 45


async def test_json_tool_title_shows_subtask_names(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    """Regression: an orchestration tool's ``title`` is its serialised task list, and
    the card header read ``tool [{"status":"done","title":"Reproduce web``."""
    monkeypatch.setenv(
        "FAKE_ACP_SCRIPT",
        json.dumps(
            [
                {
                    "notify": "tool_call",
                    "title": '[{"status":"done","title":"Reproduce web crash"},{"status":"pending","title":"Fix it"}]',
                    "kind": "other",
                    "toolCallId": "m1",
                    "rawInput": [{"title": "Reproduce web crash"}],
                },
                {"notify": "tool_call_update", "toolCallId": "m1", "status": "completed", "content": []},
            ]
        ),
    )
    monkeypatch.setenv("FAKE_ACP_LOG", str(tmp_path / "log"))
    ctx = _Ctx(tmp_path)
    from crabagent.core.acp.conversation import run_acp_turn

    await run_acp_turn(ctx, _agent_def(), "go")
    calls = [e.data for e in ctx.event_bus.events if e.type.value == "tool_call"]
    assert calls[0]["name"] == "other:Reproduce web crash / Fix it"
    # The persisted declaration and result rows carry the same clean name, so the
    # card reads the same after a reload.
    decl = ctx.messages[0]["tool_calls"][0]
    assert decl["function"]["name"] == "other:Reproduce web crash / Fix it"
    assert ctx.messages[1]["name"] == "other:Reproduce web crash / Fix it"


async def test_half_sentence_repeated_across_tool_call_is_not_duplicated(tmp_path, monkeypatch):
    """Regression: agy announces a half sentence, dispatches a sub-task, then says the
    whole sentence again — the chat showed "Swift 全部" and then "Swift 全部 118 个…".

    The second bubble already contains everything the first one said, so its repeated
    prefix is dropped from the segment's ``text_done`` (which replaces the bubble's
    streamed content) and from the persisted row.
    """
    monkeypatch.setenv(
        "FAKE_ACP_SCRIPT",
        json.dumps(
            [
                {"notify": "agent_message_chunk", "text": "Swift 全部"},
                {"notify": "tool_call", "title": "Wait for swift tests", "kind": "other", "toolCallId": "w1"},
                {"notify": "tool_call_update", "toolCallId": "w1", "status": "completed", "content": []},
                {"notify": "agent_message_chunk", "text": "Swift 全部 118 个测试通过，完成后安装到手机。"},
            ]
        ),
    )
    monkeypatch.setenv("FAKE_ACP_LOG", str(tmp_path / "log"))
    ctx = _Ctx(tmp_path)
    from crabagent.core.acp.conversation import run_acp_turn

    await run_acp_turn(ctx, _agent_def(), "build")
    done = [e.data["text"] for e in ctx.event_bus.events if e.type.value == "text_done"]
    assert done == ["Swift 全部", "118 个测试通过，完成后安装到手机。"]
    bubbles = [m["content"] for m in ctx.messages if m["role"] == "assistant" and m["content"]]
    assert bubbles == ["Swift 全部", "118 个测试通过，完成后安装到手机。"]
    # Distinct bubbles are untouched: only a segment that *starts with* the previous
    # one is trimmed (checked by the artifact-level tests).


async def test_placeholder_reply_is_streamed_when_nothing_was_sent(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    """A denied permission makes agy end the turn silently; the placeholder must still
    reach the frontend via text_done (there was no chunk to carry it)."""
    monkeypatch.setenv(
        "FAKE_ACP_SCRIPT",
        json.dumps(
            [
                {"permission": {"kind": "execute", "title": "bash", "rawInput": {"CommandLine": "rm -rf x"}}},
            ]
        ),
    )
    monkeypatch.setenv("FAKE_ACP_LOG", str(tmp_path / "log"))
    ctx = _Ctx(tmp_path, confirm_result=False)
    from crabagent.core.acp.conversation import run_acp_turn

    out = await run_acp_turn(ctx, _agent_def(), "delete it")
    done = [e.data["text"] for e in ctx.event_bus.events if e.type.value == "text_done"]
    assert done == [out] and "拒绝" in out


async def test_conversation_denied_permission_yields_honest_empty(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    monkeypatch.setenv(
        "FAKE_ACP_SCRIPT",
        json.dumps(
            [
                {"permission": {"kind": "execute", "title": "bash", "rawInput": {"CommandLine": "rm -rf x"}}},
            ]
        ),
    )
    monkeypatch.setenv("FAKE_ACP_LOG", str(tmp_path / "log"))
    ctx = _Ctx(tmp_path, confirm_result=False)
    from crabagent.core.acp.conversation import run_acp_turn

    out = await run_acp_turn(ctx, _agent_def(), "delete it")
    assert "拒绝" in out
    assert ctx.confirmed and "rm -rf x" in ctx.confirmed[0]["summary"]


async def test_conversation_without_channel_denies_mutation(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    monkeypatch.setenv(
        "FAKE_ACP_SCRIPT",
        json.dumps(
            [
                {"permission": {"kind": "edit", "title": "write"}},
            ]
        ),
    )
    monkeypatch.setenv("FAKE_ACP_LOG", str(tmp_path / "log"))
    ctx = _Ctx(tmp_path, confirm_result=None)  # no interactive channel
    from crabagent.core.acp.conversation import run_acp_turn

    await run_acp_turn(ctx, _agent_def(), "edit")
    sent = [json.loads(line) for line in open(tmp_path / "log", encoding="utf-8") if line.strip()]
    replies = [m for m in sent if m.get("id") == 100]
    assert replies and replies[0]["result"]["outcome"]["optionId"] == "reject"


async def test_conversation_resume_reloads_session_without_transcript(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    """A stored session id the agent still knows is resumed: no session/new, no transcript,
    and the profile's model / mode are re-applied from the resume response's options."""
    monkeypatch.setenv("FAKE_ACP_SCRIPT", json.dumps([{"notify": "agent_message_chunk", "text": "42"}]))
    monkeypatch.setenv("FAKE_ACP_LOG", str(tmp_path / "log"))
    monkeypatch.setenv("FAKE_ACP_LIST_ALL", "sess-prev")  # agent still has this conversation
    ctx = _Ctx(tmp_path)
    ctx.metadata["_acp_session_id"] = "sess-prev"
    ctx.messages = [{"role": "user", "content": "remember 42"}, {"role": "assistant", "content": "ok"}]
    from crabagent.core.acp.conversation import run_acp_turn

    out = await run_acp_turn(ctx, _agent_def(), "what was the number?")
    assert out == "42"
    sent = [json.loads(line) for line in open(tmp_path / "log", encoding="utf-8") if line.strip()]
    assert not any(m.get("method") == "session/new" for m in sent)
    resume = [m for m in sent if m.get("method") == "session/resume"]
    assert resume and resume[0]["params"]["sessionId"] == "sess-prev"
    prompt = [m for m in sent if m.get("method") == "session/prompt"][0]
    assert prompt["params"]["prompt"][0]["text"] == "what was the number?"  # no transcript prefix
    assert prompt["params"]["sessionId"] == "sess-prev"
    cfgs = {
        m["params"]["configId"]: m["params"]["value"] for m in sent if m.get("method") == "session/set_config_option"
    }
    assert cfgs == {"model": "gemini-b", "mode": "default"}


async def test_conversation_stale_session_falls_back_with_transcript(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    """resume fails with -32002 for a dropped session → fresh session + transcript prefix."""
    monkeypatch.setenv("FAKE_ACP_SCRIPT", json.dumps([{"notify": "agent_message_chunk", "text": "ok"}]))
    monkeypatch.setenv("FAKE_ACP_LOG", str(tmp_path / "log"))
    ctx = _Ctx(tmp_path)
    ctx.metadata["_acp_session_id"] = "sess-gone"  # fake never created it → resume -32002
    ctx.messages = [{"role": "user", "content": "earlier question"}, {"role": "assistant", "content": "earlier answer"}]
    from crabagent.core.acp.conversation import run_acp_turn

    await run_acp_turn(ctx, _agent_def(), "follow up")
    sent = [json.loads(line) for line in open(tmp_path / "log", encoding="utf-8") if line.strip()]
    assert any(m.get("method") == "session/resume" for m in sent)  # tried first
    assert any(m.get("method") == "session/new" for m in sent)  # then fell back
    prompt = [m for m in sent if m.get("method") == "session/prompt"][0]["params"]["prompt"][0]["text"]
    assert prompt.startswith("## Conversation so far")
    assert "User: earlier question" in prompt and "## Now\nfollow up" in prompt
    assert ctx.metadata["_acp_session_id"] == "fake-session-1"


async def test_conversation_options_override_profile(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    monkeypatch.setenv("FAKE_ACP_SCRIPT", json.dumps([{"notify": "agent_message_chunk", "text": "ok"}]))
    monkeypatch.setenv("FAKE_ACP_LOG", str(tmp_path / "log"))
    ctx = _Ctx(tmp_path)
    from crabagent.core.acp.conversation import run_acp_turn

    await run_acp_turn(ctx, _agent_def(), "t", options={"model": "gemini-a", "thinking_level": "high"})
    sent = [json.loads(line) for line in open(tmp_path / "log", encoding="utf-8") if line.strip()]
    cfgs = {
        m["params"]["configId"]: m["params"]["value"] for m in sent if m.get("method") == "session/set_config_option"
    }
    assert cfgs["model"] == "gemini-a" and cfgs["thought_level"] == "high"
    assert ctx.metadata["resolved_model"] == "gemini-a"


async def test_conversation_auth_required_is_typed_error(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    monkeypatch.setenv("FAKE_ACP_AUTH_REQUIRED", "1")
    monkeypatch.setenv("FAKE_ACP_LOG", str(tmp_path / "log"))
    ctx = _Ctx(tmp_path)
    from crabagent.core.acp.conversation import ACPConversationError, run_acp_turn

    with pytest.raises(ACPConversationError) as exc:
        await run_acp_turn(ctx, _agent_def(), "t")
    assert exc.value.code == "acp_auth_required"
    assert "agy" in str(exc.value)


async def test_conversation_missing_binary(tmp_path: Path):
    ctx = _Ctx(tmp_path)
    from crabagent.core.acp.conversation import ACPConversationError, run_acp_turn

    bad = _agent_def()
    bad["runtime_config"] = json.dumps({"command": "/nonexistent/agy"})
    with pytest.raises(ACPConversationError) as exc:
        await run_acp_turn(ctx, bad, "t")
    assert exc.value.code == "acp_binary_missing"


async def test_turn_records_what_it_consumed_not_context_occupancy(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    """``totalTokens`` is agy's context-window occupancy, not the turn's cost.

    A long thread plus a few large files read into context pushed this number past
    800k for a turn that really spent a few thousand tokens; it was being shown as
    the turn's usage and written to ``agent_runs.tokens_used``.
    """
    monkeypatch.setenv("FAKE_ACP_SCRIPT", json.dumps([{"notify": "agent_message_chunk", "text": "done"}]))
    # Occupancy is huge; the turn's actual work is 100 input + 20 output.
    monkeypatch.setenv(
        "FAKE_ACP_USAGE",
        json.dumps({"inputTokens": 100, "outputTokens": 20, "totalTokens": 815_510, "cachedReadTokens": 0}),
    )
    from crabagent.core.acp.conversation import run_acp_turn

    ctx = _Ctx(tmp_path)
    await run_acp_turn(ctx, _agent_def(), "list the ios directory")

    # cachedReadTokens is 0 here, so the charged total equals prompt + completion.
    # agy reported a 815k occupancy but the turn only read 100 tokens in; the capsule
    # reflects the occupancy agy sent, not the (tiny) cost of this turn.
    assert ctx.visible_tokens == 815_510

    assert ctx.accumulated_prompt == 100
    assert ctx.accumulated_completion == 20

    # A usage row is produced for the same persistence pipeline the LLM loop uses.
    assert len(ctx.usage_records) == 1
    record = ctx.usage_records[0]
    assert record["prompt_tokens"] == 100
    assert record["cached_tokens"] == 0
    assert record["completion_tokens"] == 20

    # Labelled so the usage page can group external agents.
    assert ctx.current_agent == "antigravity"
    assert ctx.metadata["resolved_provider"] == "antigravity-acp"


async def test_cached_input_counts_once(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    """``inputTokens`` excludes the cached part; prompt = uncached + cached."""
    monkeypatch.setenv("FAKE_ACP_SCRIPT", "[]")
    monkeypatch.setenv(
        "FAKE_ACP_USAGE",
        json.dumps({"inputTokens": 40, "cachedReadTokens": 60, "outputTokens": 10, "totalTokens": 500}),
    )
    from crabagent.core.acp.conversation import run_acp_turn

    ctx = _Ctx(tmp_path)
    await run_acp_turn(ctx, _agent_def(), "hi")

    assert ctx.usage_records[0]["prompt_tokens"] == 100
    assert ctx.usage_records[0]["cached_tokens"] == 60
    assert ctx.usage_records[0]["non_cached_tokens"] == 40
    # The capsule shows the occupancy agy sent (500), not the turn's cost.
    assert ctx.visible_tokens == 500


async def test_multi_step_turn_uses_context_occupancy_and_counts_internal_steps(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
):
    """On a multi-step ACP turn, ``final_usage.totalTokens`` is cumulative across all
    internal LLM calls (easily exceeding the 1M context window), whereas ``usage_update.used``
    is the real context-window occupancy. We must:
    - keep ``visible_tokens`` at the last ``usage_update.used`` (not 4.4M),
    - set ``context.iteration`` and ``call_count`` to the actual step count,
    - resolve the real model advertised by ``session/new`` instead of ``agy-default``.
    """
    monkeypatch.setenv(
        "FAKE_ACP_SCRIPT",
        json.dumps(
            [
                {"notify": "tool_call", "title": "read", "kind": "read", "toolCallId": "c1"},
                {"notify": "tool_call", "title": "search", "kind": "search", "toolCallId": "c2"},
                {"notify": "usage_update", "usage": {"used": 120_000, "size": 1_048_576}},
                {"notify": "tool_call_update", "toolCallId": "c1", "status": "completed", "rawOutput": "ok"},
                {"notify": "tool_call_update", "toolCallId": "c2", "status": "completed", "rawOutput": "ok"},
                {"notify": "tool_call", "title": "edit", "kind": "read", "toolCallId": "c3"},
                {"notify": "usage_update", "usage": {"used": 165_000, "size": 1_048_576}},
                {"notify": "tool_call_update", "toolCallId": "c3", "status": "completed", "rawOutput": "ok"},
                {"notify": "agent_message_chunk", "text": "All fixed."},
                {"notify": "usage_update", "usage": {"used": 180_000, "size": 1_048_576}},
            ]
        ),
    )
    monkeypatch.setenv(
        "FAKE_ACP_USAGE",
        json.dumps(
            {
                "inputTokens": 51_889,
                "cachedReadTokens": 4_376_772,
                "outputTokens": 15_697,
                "thoughtTokens": 5_620,
                "totalTokens": 4_444_358,
            }
        ),
    )
    monkeypatch.setenv("FAKE_ACP_LOG", str(tmp_path / "log"))
    from crabagent.core.acp.conversation import run_acp_turn

    # Unconfigured model on the profile → must resolve to fake agent's currentValue ("gemini-a").
    agent = _agent_def()
    agent["model"] = ""
    ctx = _Ctx(tmp_path)
    await run_acp_turn(ctx, agent, "fix bugs")

    assert ctx.metadata["resolved_model"] == "gemini-a"
    assert ctx.visible_tokens == 180_000
    assert ctx.iteration == 3
    assert len(ctx.usage_records) == 1
    rec = ctx.usage_records[0]
    assert rec["iteration"] == 3
    assert rec["call_count"] == 3
    assert rec["prompt_tokens"] == 51_889 + 4_376_772
    assert rec["cached_tokens"] == 4_376_772
    assert rec["non_cached_tokens"] == 51_889
    assert rec["completion_tokens"] == 15_697
    assert rec["reasoning_tokens"] == 5_620
    # No empty-record ITERATION_END spam on usage_update
    assert "iteration_end" not in ctx.event_bus.types()


async def test_attached_images_forwarded_as_acp_image_blocks(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    """When the agent advertises ``promptCapabilities.image``, attached images are sent as
    native ACP ``{"type": "image", "mimeType", "data"}`` blocks alongside the text prompt."""
    import base64

    disk_img = tmp_path / "shot.jpg"
    disk_img.write_bytes(b"\xff\xd8\xff\xe0test")
    disk_b64 = base64.b64encode(b"\xff\xd8\xff\xe0test").decode("ascii")
    inline_b64 = base64.b64encode(b"\x89PNG\r\n\x1a\n").decode("ascii")

    monkeypatch.setenv("FAKE_ACP_SCRIPT", json.dumps([{"notify": "agent_message_chunk", "text": "看到了"}]))
    monkeypatch.setenv("FAKE_ACP_LOG", str(tmp_path / "log"))
    monkeypatch.setenv("FAKE_ACP_IMAGE_CAP", "1")
    from crabagent.core.acp.conversation import run_acp_turn

    ctx = _Ctx(tmp_path)
    out = await run_acp_turn(
        ctx,
        _agent_def(),
        "看看这两张图",
        images=[
            {
                "type": "image_url",
                "image_url": {"url": f"data:image/png;base64,{inline_b64}"},
                "file_path": "/tmp/a.png",
                "mime": "image/png",
            },
            {
                "type": "image_url",
                "file_path": str(disk_img),
            },
        ],
    )
    assert out == "看到了"
    sent = [json.loads(line) for line in open(tmp_path / "log", encoding="utf-8") if line.strip()]
    prompt = [m for m in sent if m.get("method") == "session/prompt"][0]["params"]["prompt"]
    assert prompt == [
        {"type": "text", "text": "看看这两张图"},
        {"type": "image", "mimeType": "image/png", "data": inline_b64},
        {"type": "image", "mimeType": "image/jpeg", "data": disk_b64},
    ]


async def test_attached_images_fall_back_to_file_paths_when_unsupported(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
):
    """Agents without ``promptCapabilities.image`` receive saved local paths in the text
    prompt so they can inspect the image via file tools instead of losing the attachment."""
    monkeypatch.setenv("FAKE_ACP_SCRIPT", json.dumps([{"notify": "agent_message_chunk", "text": "ok"}]))
    monkeypatch.setenv("FAKE_ACP_LOG", str(tmp_path / "log"))
    monkeypatch.setenv("FAKE_ACP_IMAGE_CAP", "0")
    from crabagent.core.acp.conversation import run_acp_turn

    ctx = _Ctx(tmp_path)
    await run_acp_turn(
        ctx,
        _agent_def(),
        "这个关闭好像有问题",
        images=[
            {
                "type": "image_url",
                "image_url": {"url": "data:image/jpeg;base64,/9j/4AAQ"},
                "file_path": "/tmp/crabagent_images/shot.jpeg",
                "mime": "image/jpeg",
            }
        ],
    )
    sent = [json.loads(line) for line in open(tmp_path / "log", encoding="utf-8") if line.strip()]
    prompt = [m for m in sent if m.get("method") == "session/prompt"][0]["params"]["prompt"]
    assert len(prompt) == 1
    assert prompt[0]["type"] == "text"
    assert "这个关闭好像有问题" in prompt[0]["text"]
    assert "/tmp/crabagent_images/shot.jpeg" in prompt[0]["text"]


def test_transcript_replay_preserves_prior_image_paths():
    """When a prior turn cannot be resumed, replayed multimodal user messages keep their
    saved image paths so the fresh ACP session still knows where to find earlier screenshots."""
    from crabagent.core.acp.conversation import _build_conversation_prompt

    class _FakeCtx:
        messages = [
            {
                "role": "user",
                "content": [
                    {"type": "text", "text": "看下这个弹窗"},
                    {"type": "image_url", "file_path": "/tmp/crabagent_images/abc.jpeg"},
                ],
            },
            {"role": "assistant", "content": "好的"},
        ]

    replayed = _build_conversation_prompt(_FakeCtx(), resumed=False, query="继续")
    assert "看下这个弹窗" in replayed
    assert "[图片: /tmp/crabagent_images/abc.jpeg]" in replayed
    assert "## Now\n继续" in replayed
