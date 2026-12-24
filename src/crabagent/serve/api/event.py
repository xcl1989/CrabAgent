from __future__ import annotations

import asyncio
import json
import logging
import time
import uuid

from fastapi import APIRouter, Query, Request
from fastapi.responses import StreamingResponse

from crabagent.core.event import AgentEvent, EventType

logger = logging.getLogger(__name__)

router = APIRouter(tags=["events"])


async def _check_device_not_revoked(db, payload: dict, user_id: int) -> bool:
    """Device-scoped JWTs must be rejected immediately once revoked."""
    from sqlalchemy import select

    from crabagent.core.database import PairedDevice
    from crabagent.serve.services.auth import token_device_id

    device_id = token_device_id(payload)
    if device_id is None:
        return True
    row = (await db.execute(select(PairedDevice).where(PairedDevice.id == device_id))).scalar_one_or_none()
    return bool(row and row.revoked_at is None and row.user_id == user_id)


async def _verify_sse_token(token: str, session_id: str):
    from crabagent.core.database import async_session_factory
    from crabagent.serve.services.auth import decode_access_token, get_user_by_id, is_session_token_current
    from crabagent.serve.services.conversation import get_conversation

    payload = decode_access_token(token)
    if not payload:
        return None
    try:
        user_id = int(payload["sub"])
    except (KeyError, ValueError):
        return None

    async with async_session_factory() as db:
        if not await _check_device_not_revoked(db, payload, user_id):
            return None
        user = await get_user_by_id(db, user_id)
        if not user or not user.enabled or not is_session_token_current(payload, user):
            return None
        conv = await get_conversation(db, session_id)
        if not conv or conv.user_id != user_id:
            return None
    return user


@router.get("/events")
async def event_stream(
    request: Request,
    session_id: str = Query(..., description="Session ID to subscribe to"),
    token: str = Query(..., description="JWT token for authentication"),
):
    user = await _verify_sse_token(token, session_id)
    if not user:
        from fastapi import HTTPException

        raise HTTPException(status_code=401, detail="Invalid token or unauthorized")

    critical_queue: asyncio.Queue[AgentEvent] = asyncio.Queue(maxsize=0)
    stream_queue: asyncio.Queue[AgentEvent] = asyncio.Queue(maxsize=500)
    queue_id = uuid.uuid4().hex

    if not hasattr(request.app.state, "event_queues"):
        request.app.state.event_queues = {}
    request.app.state.event_queues[queue_id] = (
        session_id,
        critical_queue,
        stream_queue,
        time.time(),
    )

    from crabagent.serve.api.prompt import _tasks

    async def generate():
        task = _tasks.get(session_id)
        yield AgentEvent(
            type=EventType.MESSAGE_CREATED,
            data={
                "connected": True,
                "session_id": session_id,
                "queue_id": queue_id,
                "running": bool(task and not task.done()),
            },
        ).to_sse()

        from crabagent.core.agent.agents import get_running_subs

        for sub_id, sub in get_running_subs(session_id).items():
            yield AgentEvent(
                type=EventType.SUB_AGENT_START,
                data={
                    "sub_agent_id": sub_id,
                    "agent_name": sub["agent_name"],
                    "display_name": sub["display_name"],
                    "task": sub["task"],
                },
            ).to_sse()

        # Re-emit any pending user_input requests so that page refresh
        # or SSE reconnect doesn't lose the input UI.
        try:
            from crabagent.serve.api.input import get_pending_for_session

            for pending in get_pending_for_session(session_id):
                yield AgentEvent(
                    type=EventType.USER_INPUT_REQUEST,
                    data=pending,
                ).to_sse()
        except Exception:
            logger.debug("Failed to re-emit pending inputs", exc_info=True)

        # Re-emit any pending tool_confirm requests (same reason).
        try:
            from crabagent.serve.api.confirm import get_pending_confirms_for_session

            for pending in get_pending_confirms_for_session(session_id):
                yield AgentEvent(
                    type=EventType.TOOL_CONFIRM_REQUEST,
                    data=pending,
                ).to_sse()
        except Exception:
            logger.debug("Failed to re-emit pending confirms", exc_info=True)

        deferred_stream_event = None
        # TEXT_DONE is a full replacement. The critical queue can overtake both
        # buffered and deferred deltas; never append those to a finalized bubble.
        finalized_at = float("-inf")
        try:
            while True:
                if await request.is_disconnected():
                    break
                # Check critical queue first (non-blocking), then buffered/ready stream events.
                event = None
                try:
                    event = critical_queue.get_nowait()
                except asyncio.QueueEmpty:
                    if deferred_stream_event is not None:
                        event = deferred_stream_event
                        deferred_stream_event = None
                    else:
                        try:
                            event = stream_queue.get_nowait()
                        except asyncio.QueueEmpty:
                            # Wait on BOTH queues concurrently so critical events
                            # (tool_confirm_request, user_input_request, memory_references)
                            # wake immediately even when the stream queue is idle.
                            crit_task = asyncio.create_task(critical_queue.get())
                            strm_task = asyncio.create_task(stream_queue.get())
                            try:
                                done, pending = await asyncio.wait(
                                    {crit_task, strm_task},
                                    timeout=15.0,
                                    return_when=asyncio.FIRST_COMPLETED,
                                )
                            except BaseException:
                                crit_task.cancel()
                                strm_task.cancel()
                                await asyncio.gather(crit_task, strm_task, return_exceptions=True)
                                raise

                            for task in pending:
                                task.cancel()
                            if pending:
                                await asyncio.gather(*pending, return_exceptions=True)

                            if crit_task in done and not crit_task.cancelled():
                                event = crit_task.result()
                                if strm_task in done and not strm_task.cancelled():
                                    deferred_stream_event = strm_task.result()
                            elif strm_task in done and not strm_task.cancelled():
                                event = strm_task.result()
                            else:
                                # Refresh this queue's liveness timestamp. SSE
                                # forwarders (prompt._sse_forward) garbage-collect
                                # entries idle for >60s, and keepalives are emitted
                                # here rather than through the forwarder — so a
                                # live-but-idle connection would otherwise be
                                # unsubscribed while staying open: the client
                                # looks connected yet receives no events until
                                # the run ends and a DB reload repaints it.
                                queues = getattr(request.app.state, "event_queues", {})
                                if queue_id in queues:
                                    queues[queue_id] = (
                                        session_id,
                                        critical_queue,
                                        stream_queue,
                                        time.time(),
                                    )
                                yield f"event: keepalive\ndata: {json.dumps({'ts': time.time()})}\n\n"
                                continue
                if isinstance(event, AgentEvent):
                    try:
                        if event.type == EventType.TEXT_DELTA and event.timestamp <= finalized_at:
                            continue
                        payload = event.to_sse()
                        if event.type == EventType.TEXT_DONE:
                            finalized_at = max(finalized_at, event.timestamp)
                        yield payload
                    except (TypeError, ValueError) as exc:
                        logger.error(
                            "SSE serialize error session=%s event=%s: %s",
                            session_id[:8],
                            event.type,
                            exc,
                        )
                elif isinstance(event, dict):
                    yield f"data: {json.dumps(event, ensure_ascii=False)}\n\n"
        finally:
            queues = getattr(request.app.state, "event_queues", {})
            queues.pop(queue_id, None)
            logger.info(
                "SSE disconnected session=%s queue=%s remaining_queues=%d",
                session_id[:8],
                queue_id[:8],
                len(queues),
            )

    return StreamingResponse(
        generate(),
        media_type="text/event-stream",
        headers={
            "Cache-Control": "no-cache",
            "Connection": "keep-alive",
            "X-Accel-Buffering": "no",
        },
    )


async def _verify_global_token(token: str):
    from crabagent.core.database import async_session_factory
    from crabagent.serve.services.auth import decode_access_token, get_user_by_id, is_session_token_current

    payload = decode_access_token(token)
    if not payload:
        return None
    try:
        user_id = int(payload["sub"])
    except (KeyError, ValueError):
        return None

    async with async_session_factory() as db:
        if not await _check_device_not_revoked(db, payload, user_id):
            return None
        user = await get_user_by_id(db, user_id)
        if not user or not user.enabled or not is_session_token_current(payload, user):
            return None
    return user


@router.get("/events/global")
async def global_event_stream(
    request: Request,
    token: str = Query(..., description="JWT token for authentication"),
):
    user = await _verify_global_token(token)
    if not user:
        from fastapi import HTTPException

        raise HTTPException(status_code=401, detail="Invalid token or unauthorized")

    queue: asyncio.Queue[AgentEvent] = asyncio.Queue(maxsize=500)
    queue_id = uuid.uuid4().hex

    if not hasattr(request.app.state, "global_event_queues"):
        request.app.state.global_event_queues = {}
    request.app.state.global_event_queues[queue_id] = (queue, time.time())

    async def generate():
        try:
            while True:
                if await request.is_disconnected():
                    break
                try:
                    event = await asyncio.wait_for(queue.get(), timeout=30.0)
                    gqueues = getattr(request.app.state, "global_event_queues", {})
                    if queue_id in gqueues:
                        gqueues[queue_id] = (queue, time.time())
                    yield event.to_sse()
                except TimeoutError:
                    # Refresh liveness timestamp: forwarders GC global entries
                    # idle for >120s, and these keepalives never pass through
                    # them — without the refresh a live connection would be
                    # unsubscribed while staying open.
                    gqueues = getattr(request.app.state, "global_event_queues", {})
                    if queue_id in gqueues:
                        gqueues[queue_id] = (queue, time.time())
                    yield f"event: keepalive\ndata: {json.dumps({'ts': time.time()})}\n\n"
        finally:
            queues = getattr(request.app.state, "global_event_queues", {})
            queues.pop(queue_id, None)

    return StreamingResponse(
        generate(),
        media_type="text/event-stream",
        headers={
            "Cache-Control": "no-cache",
            "Connection": "keep-alive",
            "X-Accel-Buffering": "no",
        },
    )
