import asyncio
from types import SimpleNamespace
from unittest.mock import AsyncMock

import pytest
from fastapi import HTTPException

from crabagent.core.agent.voice_control import VoiceControl
from crabagent.serve.api import prompt as api


async def test_cancel_and_manual_pause():
    gate = VoiceControl("one")
    gate.apply("hold", {})
    pending = asyncio.create_task(gate.dispatch())
    await asyncio.sleep(0)
    assert not pending.done()
    gate.apply("cancel", {})
    await asyncio.wait_for(pending, 1)
    assert gate.apply("speech", {}, "等一下。") == "paused"
    gate.apply("hold", {})
    assert gate.apply("cancel", {}) == "paused"
    assert not gate.ready.is_set()
    assert gate.apply("speech", {}, "继续！") == "running"
    await gate.dispatch()


async def test_correction_invalidates_pending_actions():
    gate = VoiceControl("one")
    meta = {}
    gate.apply("hold", meta)
    pending = asyncio.create_task(gate.dispatch())
    await asyncio.sleep(0)
    for text in ["不对，是第二个", "不要停止，只看今年"]:
        assert gate.apply("speech", meta, text) == "amended"
    with pytest.raises(RuntimeError, match="插话"):
        await asyncio.wait_for(pending, 1)
    assert meta["_pending_user_messages"] == ["不对，是第二个", "不要停止，只看今年"]
    assert gate.apply("speech", meta, "停止。") == "stop"


async def test_control_bound_to_owner_and_clip(monkeypatch):
    own = AsyncMock()
    monkeypatch.setattr(api, "get_owned_conversation", own)
    meta = {"_voice_control": VoiceControl("one"), "_accept_followups": True}
    monkeypatch.setitem(api._contexts, "s", SimpleNamespace(metadata=meta))
    task = asyncio.create_task(asyncio.sleep(30))
    monkeypatch.setitem(api._tasks, "s", task)
    try:
        with pytest.raises(HTTPException) as ex:
            await api.voice_control("s", api.VoiceCommand(clip="other", action="stop"), None, None)
        assert ex.value.status_code == 409
        own.assert_awaited_once()
        assert not task.cancelling()
        result = await api.voice_control("s", api.VoiceCommand(clip="one", action="hold"), None, None)
        assert result["status"] == "listening"
        assert not meta["_voice_control"].ready.is_set()
    finally:
        task.cancel()
        await asyncio.gather(task, return_exceptions=True)


async def test_real_loop_skips_old_batch_and_uses_correction(monkeypatch, tmp_path):
    from crabagent.core.agent import loop
    from crabagent.core.agent.context import AgentContext
    from crabagent.core.agent.tools.registry import ToolRegistry

    registry = ToolRegistry()
    context = AgentContext(workspace=tmp_path, tool_registry=registry, model="gpt-4o", max_iterations=4)
    gate = context.metadata["_voice_control"] = VoiceControl("original")
    calls = []
    requests = []

    @registry.register(name="example", description="example", parameters={"type": "object", "properties": {}})
    async def example():
        calls.append("started")
        gate.apply("hold", context.metadata)
        asyncio.get_running_loop().call_soon(gate.apply, "speech", context.metadata, "不对，打开第二个")
        return "ok"

    async def stream(first):
        tools = [
            SimpleNamespace(id=f"id{i}", index=i, function=SimpleNamespace(name="example", arguments="{}"))
            for i in range(2)
        ]
        delta = SimpleNamespace(
            content=None if first else "updated", tool_calls=tools if first else None, reasoning_content=None
        )
        yield SimpleNamespace(
            choices=[SimpleNamespace(delta=delta, finish_reason="tool_calls" if first else "stop")], usage=None
        )

    async def complete(**kwargs):
        requests.append(kwargs["messages"])
        return stream(len(requests) == 1)

    monkeypatch.setattr(
        loop,
        "_resolve_provider",
        AsyncMock(
            return_value=SimpleNamespace(name="mock", provider_type="openai", api_key="fake", base_url="", enabled=True)
        ),
    )
    monkeypatch.setattr(loop, "litellm", SimpleNamespace(acompletion=complete, exceptions=loop.litellm.exceptions))
    monkeypatch.setattr("crabagent.core.proxy.resolve_llm_proxy", AsyncMock(return_value=""))
    await asyncio.wait_for(loop.run_agent(context, "打开第一个"), 5)
    assert calls == ["started"]
    assert len(requests) == 2
    assert requests[1][-1]["content"] == "不对，打开第二个"
    assert [m["tool_call_id"] for m in requests[1] if m["role"] == "tool"] == ["id0", "id1"]


async def test_voice_batches_must_yield_between_steps():
    from crabagent.core.agent.tools.macos_computer import macos_act

    context = SimpleNamespace(metadata={"_voice_control": VoiceControl("one")})
    with pytest.raises(ValueError, match="分步执行"):
        await macos_act(1, 2, [{"type": "click"}, {"type": "click"}], context)


@pytest.mark.parametrize(
    "age,changed,moved,should_send",
    [
        (32, False, False, True),
        (45, False, False, True),
        (45, True, False, False),
        (45, False, True, False),
        (95, False, False, False),
    ],
)
async def test_expired_drag_rechecks_before_acting(monkeypatch, age, changed, moved, should_send):
    from crabagent.core.agent.tools import macos_computer as mac

    ctx = SimpleNamespace(metadata={}, confirm_callback=None)
    calls = []
    clock = [100.0]
    monkeypatch.setattr(mac, "time", SimpleNamespace(monotonic=lambda: clock[0]))
    monkeypatch.setattr(mac, "record_browser_event", AsyncMock())

    async def bridge(command, payload, context=None):
        calls.append(command)
        if command == "macos_capture":
            return {
                "ok": True,
                "windowId": 7,
                "pid": 42,
                "windowFrame": {"x": int(moved and len(calls) > 1), "y": 0, "width": 500, "height": 400},
                "dataUrl": "data:image/jpeg;base64," + ("AQ==" if changed and len(calls) > 1 else "AA=="),
            }
        assert payload["pid"] == 42 and payload["coordSpace"] == "window"
        return {"ok": True}

    monkeypatch.setattr(mac, "_call_bridge", bridge)
    await mac.macos_capture(7, context=ctx)
    clock[0] += age
    result = await mac.registry.get("macos_drag").handler(
        window_id=7, x=1, y=2, x2=3, y2=4, coord_space="window", context=ctx
    )
    assert calls == ["macos_capture", "macos_capture"] + (["macos_drag"] if should_send else [])
    if not should_send:
        assert "NOT_EXECUTED" in result[0]["text"]
        assert result[1]["type"] == "image_url"


@pytest.mark.parametrize("initial", ["hold", "pause", "resume"])
async def test_stop_cancels_real_paused_task(monkeypatch, initial):
    gate = VoiceControl("original")
    meta = {"_voice_control": gate, "_accept_followups": True}
    gate.apply(initial, meta)
    task = asyncio.create_task(gate.wait() if initial != "resume" else asyncio.sleep(10))
    await asyncio.sleep(0)
    monkeypatch.setattr(api, "get_owned_conversation", AsyncMock())
    monkeypatch.setattr("crabagent.core.goals.service.get_current_goal", AsyncMock(return_value=None))
    monkeypatch.setitem(api._contexts, "s", SimpleNamespace(metadata=meta))
    monkeypatch.setitem(api._tasks, "s", task)
    response = await api.voice_control("s", api.VoiceCommand(clip="original", action="stop"), None, None)
    assert response["status"] == "aborted"
    with pytest.raises(asyncio.CancelledError):
        await asyncio.wait_for(task, 1)
