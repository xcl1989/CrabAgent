import asyncio
import json
import time
from types import SimpleNamespace
from unittest.mock import AsyncMock

import pytest

from crabagent.core.event import AgentEvent, EventType
from crabagent.serve.api import event as event_api
from crabagent.serve.api import prompt as prompt_api


@pytest.mark.asyncio
@pytest.mark.parametrize("done", [False, True, None])
async def test_connection_snapshot_reports_running_without_waiting_for_output(monkeypatch, done):
    monkeypatch.setattr(event_api, "_verify_sse_token", AsyncMock(return_value=SimpleNamespace(id=1)))
    tasks = {} if done is None else {"session": SimpleNamespace(done=lambda: done)}
    monkeypatch.setattr(prompt_api, "_tasks", tasks)
    request = SimpleNamespace(
        app=SimpleNamespace(state=SimpleNamespace(event_queues={})),
        is_disconnected=AsyncMock(return_value=False),
    )
    response = await event_api.event_stream(request, session_id="session", token="test")
    iterator = response.body_iterator
    first = await anext(iterator)
    payload = json.loads(first.removeprefix("data: ").strip())
    assert payload["data"]["connected"] is True
    assert payload["data"]["running"] is (done is False)
    await iterator.aclose()


@pytest.mark.asyncio
async def test_critical_event_wakes_immediately_when_stream_queue_idle(monkeypatch):
    monkeypatch.setattr(event_api, "_verify_sse_token", AsyncMock(return_value=SimpleNamespace(id=1)))
    monkeypatch.setattr(prompt_api, "_tasks", {})
    event_queues = {}
    request = SimpleNamespace(
        app=SimpleNamespace(state=SimpleNamespace(event_queues=event_queues)),
        is_disconnected=AsyncMock(return_value=False),
    )
    response = await event_api.event_stream(request, session_id="session", token="test")
    iterator = response.body_iterator
    # Consume initial connected snapshot
    await anext(iterator)

    assert len(event_queues) == 1
    _sid, critical_q, _stream_q, _ts = next(iter(event_queues.values()))

    # Start waiting for next SSE item while stream_q is completely silent
    next_task = asyncio.create_task(anext(iterator))
    await asyncio.sleep(0.02)

    t0 = time.monotonic()
    await critical_q.put(
        AgentEvent(
            type=EventType.TOOL_CONFIRM_REQUEST,
            data={"confirm_id": "c1", "tool_name": "bash"},
        )
    )
    raw = await asyncio.wait_for(next_task, timeout=0.5)
    elapsed = time.monotonic() - t0
    assert elapsed < 0.3
    payload = json.loads(raw.removeprefix("data: ").strip())
    assert payload["type"] == EventType.TOOL_CONFIRM_REQUEST.value
    assert payload["data"]["confirm_id"] == "c1"
    await iterator.aclose()


@pytest.mark.asyncio
async def test_critical_and_stream_events_both_delivered_without_loss(monkeypatch):
    monkeypatch.setattr(event_api, "_verify_sse_token", AsyncMock(return_value=SimpleNamespace(id=1)))
    monkeypatch.setattr(prompt_api, "_tasks", {})
    event_queues = {}
    request = SimpleNamespace(
        app=SimpleNamespace(state=SimpleNamespace(event_queues=event_queues)),
        is_disconnected=AsyncMock(return_value=False),
    )
    response = await event_api.event_stream(request, session_id="session", token="test")
    iterator = response.body_iterator
    await anext(iterator)

    _sid, critical_q, stream_q, _ts = next(iter(event_queues.values()))
    next_task = asyncio.create_task(anext(iterator))
    await asyncio.sleep(0.02)

    # Enqueue both in the same tick before yielding control
    critical_q.put_nowait(AgentEvent(type=EventType.USER_INPUT_REQUEST, data={"input_id": "i1"}))
    stream_q.put_nowait(AgentEvent(type=EventType.TEXT_DELTA, data={"text": "hello"}))

    first = json.loads((await asyncio.wait_for(next_task, timeout=0.5)).removeprefix("data: ").strip())
    second = json.loads((await asyncio.wait_for(anext(iterator), timeout=0.5)).removeprefix("data: ").strip())

    assert first["type"] == EventType.USER_INPUT_REQUEST.value
    assert second["type"] == EventType.TEXT_DELTA.value
    assert second["data"]["text"] == "hello"
    await iterator.aclose()


@pytest.mark.asyncio
@pytest.mark.parametrize("waiting", [False, True])
async def test_text_done_supersedes_queued_and_deferred_deltas(monkeypatch, waiting):
    monkeypatch.setattr(event_api, "_verify_sse_token", AsyncMock(return_value=SimpleNamespace(id=1)))
    monkeypatch.setattr(prompt_api, "_tasks", {})
    queues = {}
    request = SimpleNamespace(
        app=SimpleNamespace(state=SimpleNamespace(event_queues=queues)),
        is_disconnected=AsyncMock(return_value=False),
    )
    response = await event_api.event_stream(request, session_id="session", token="test")
    iterator = response.body_iterator
    await anext(iterator)
    _, critical, stream, _ = next(iter(queues.values()))
    first = asyncio.create_task(anext(iterator))
    try:
        if waiting:
            await asyncio.sleep(0.02)  # Both queue readers are waiting: one delta may be deferred.
        tail = "-10-27 09:16）\n2. 第二个看板\n\n如需打开，告诉我即可。"
        full = "1. 第一个看板（2026" + tail
        stream.put_nowait(AgentEvent(type=EventType.TEXT_DELTA, data={"text": tail}, timestamp=10))
        stream.put_nowait(AgentEvent(type=EventType.TEXT_DELTA, data={"text": "旧片段"}, timestamp=11))
        critical.put_nowait(AgentEvent(type=EventType.TEXT_DONE, data={"text": full}, timestamp=12))
        # Never deduplicate by string matching: identical text in a later segment is legitimate.
        stream.put_nowait(AgentEvent(type=EventType.TEXT_DELTA, data={"text": tail}, timestamp=13))
        done = json.loads((await asyncio.wait_for(first, 1)).removeprefix("data: "))
        following = json.loads((await asyncio.wait_for(anext(iterator), 1)).removeprefix("data: "))
        assert done["data"]["text"] == full
        assert following["timestamp"] == 13
        assert following["data"]["text"] == tail
    finally:
        await iterator.aclose()
