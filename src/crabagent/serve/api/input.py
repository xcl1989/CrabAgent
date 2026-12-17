from __future__ import annotations

import asyncio
import datetime
import logging
import uuid

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel
from sqlalchemy.ext.asyncio import AsyncSession

from crabagent.core.database import User, get_db
from crabagent.core.event import AgentEvent, EventBus, EventType
from crabagent.serve.deps import get_current_user, get_owned_conversation

router = APIRouter(prefix="/sessions/{session_id}", tags=["input"])

logger = logging.getLogger(__name__)

INPUT_TTL_SECONDS = 300

# input_id → (future, event_data)
_pending_inputs: dict[str, tuple[asyncio.Future[str], dict]] = {}


async def _expire_persisted_request(request_key: str) -> None:
    """Best-effort: flip the persisted TaskRequest to ``expired``."""
    try:
        from crabagent.core.task.request_service import expire_request_by_key

        await expire_request_by_key(request_key)
    except Exception:
        logger.debug("Failed to expire TaskRequest %s (non-fatal)", request_key, exc_info=True)


async def request_user_input(
    event_bus: EventBus,
    session_id: str,
    question: str,
    options: list[str] | None = None,
    user_id: int = 1,
    multiple: bool = False,
    recommended: str | None = None,
    header: str | None = None,
    origin: dict | None = None,
) -> asyncio.Future[str]:
    input_id = uuid.uuid4().hex[:12]
    future: asyncio.Future[str] = asyncio.Future()
    setattr(future, "_input_id", input_id)

    # ``recommended`` must be one of the offered choices; otherwise it is
    # meaningless to the UI and misleading to the user.
    if recommended is not None and options and recommended not in options:
        recommended = None

    data: dict = {
        "input_id": input_id,
        "question": question,
        "session_id": session_id,
    }
    if options:
        data["options"] = options
    if multiple:
        data["multiple"] = True
    if recommended:
        data["recommended"] = recommended
    if header:
        data["header"] = header
    if origin:
        data["origin"] = origin

    _pending_inputs[input_id] = (future, dict(data))

    # Trusted work system: persist a TaskRequest so the question survives
    # restarts; the Future above is only a live bridge.
    try:
        from crabagent.core.database import async_session_factory
        from crabagent.core.task.request_service import create_request, register_live_future

        async with async_session_factory() as db:
            await create_request(
                db,
                user_id=user_id,
                request_type="choice" if options else "input",
                request_key=input_id,
                title=(f"{header} · " if header else "") + question[:200],
                session_id=session_id,
                question=question,
                options=options,
                risk_level="low",
                display_payload={
                    k: v
                    for k, v in (("recommended", recommended), ("header", header), ("origin", origin))
                    if v is not None
                },
                expires_at=datetime.datetime.now() + datetime.timedelta(seconds=INPUT_TTL_SECONDS + 10),
            )
        register_live_future(input_id, future)
    except Exception:
        logger.exception("Failed to persist TaskRequest for input %s", input_id)

    # Push channel: creation-time push so chat-level ask_question reaches the
    # phone even without a task_id (no task_updated event will fire).
    try:
        import asyncio as _asyncio

        from crabagent.core.push import notify_request_created

        _asyncio.get_running_loop().create_task(
            notify_request_created(
                request_key=input_id,
                request_type="choice" if options else "input",
                title=(f"{header} · " if header else "") + question[:200],
                body=question,
                session_id=session_id,
            )
        )
    except Exception:
        logger.debug("input push hook failed (non-fatal)", exc_info=True)

    await event_bus.emit(
        AgentEvent(
            type=EventType.USER_INPUT_REQUEST,
            data=data,
        )
    )
    return future


async def expire_pending_input(input_id: str, session_id: str, event_bus: EventBus) -> None:
    """Clean up a timed-out or cancelled input request and notify live UIs."""
    _pending_inputs.pop(input_id, None)
    # Keep the persisted TaskRequest in sync: otherwise it stays ``pending``
    # after the agent has already given up on it, and the desktop pet /
    # notification bell keep showing "等待你的选择" forever.
    await _expire_persisted_request(input_id)
    await event_bus.emit(
        AgentEvent(
            type=EventType.REQUEST_RESOLVED,
            data={
                "request_key": input_id,
                "request_type": "input",
                "status": "expired",
                "session_id": session_id,
            },
        )
    )


def pop_pending(input_id: str) -> asyncio.Future[str] | None:
    entry = _pending_inputs.pop(input_id, None)
    return entry[0] if entry else None


def get_pending_for_session(session_id: str) -> list[dict]:
    """Return all pending (unanswered) user_input requests for a session.

    Used by the SSE endpoint to re-emit pending requests on reconnect,
    so that page refresh doesn't lose the input UI.
    """
    result = []
    for input_id, (future, payload) in _pending_inputs.items():
        if payload.get("session_id") != session_id or future.done():
            continue
        result.append(dict(payload))
    return result


class UserInputRequest(BaseModel):
    input_id: str
    answer: str


@router.get("/pending-inputs")
async def list_pending_inputs(
    session_id: str,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    await get_owned_conversation(db, session_id, user)
    return {"inputs": get_pending_for_session(session_id)}


@router.post("/user-input")
async def submit_user_input(
    session_id: str,
    req: UserInputRequest,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    await get_owned_conversation(db, session_id, user)

    future = pop_pending(req.input_id)

    # Persistent decision first: records the answer exactly once and
    # resolves any live bridge Future.
    from crabagent.core.task.request_service import decide_request

    decided = None
    try:
        decided = await decide_request(db, req.input_id, user.id, "answer", answer=req.answer)
    except LookupError:
        pass

    if not future or future.done():
        if decided is None:
            raise HTTPException(status_code=404, detail="Input request not found or expired")
        if decided["status"] == "expired":
            raise HTTPException(status_code=409, detail="Input request expired")
        return {"status": "ok", "future_resolved": decided.get("future_resolved", False)}

    if not (decided and decided.get("future_resolved")) and not future.done():
        future.set_result(req.answer)
    return {"status": "ok"}
