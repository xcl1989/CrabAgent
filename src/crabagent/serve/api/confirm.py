from __future__ import annotations

import asyncio
import datetime
import hashlib
import json
import logging
import uuid

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel

from crabagent.core.database import User, get_db
from crabagent.serve.deps import get_current_user

router = APIRouter(tags=["confirm"])

logger = logging.getLogger(__name__)

CONFIRM_TTL_SECONDS = 120

_pending_confirms: dict[str, tuple[asyncio.Future[bool], str, str, str, dict | None]] = {}
# confirm_id → (future, session_id, tool_name, args_summary, origin)
# ``origin`` is ``None`` for main-agent prompts and ``{"agent_name", "display_name",
# "sub_agent_id"}`` when a synchronous sub-agent bubbled the request up.


class ToolConfirmRequest(BaseModel):
    confirm_id: str
    approved: bool


async def request_confirmation(
    event_bus,
    session_id: str,
    tool_name: str,
    args: dict,
    user_id: int = 1,
    origin: dict | None = None,
) -> asyncio.Future[bool]:
    from crabagent.core.event import AgentEvent, EventType

    confirm_id = uuid.uuid4().hex[:12]
    loop = asyncio.get_running_loop()
    future: asyncio.Future[bool] = loop.create_future()
    setattr(future, "_confirm_id", confirm_id)

    full_args_json = json.dumps(args, ensure_ascii=False)
    args_summary = full_args_json[:200] + "..." if len(full_args_json) > 200 else full_args_json
    args_detail = full_args_json[:2000] + "..." if len(full_args_json) > 2000 else full_args_json

    script_approval = tool_name == "workbench_bash_source"
    personal_write = tool_name == "workbench_personal_write"
    if script_approval or personal_write:
        args_summary = args_detail = full_args_json

    # Build a concise human-readable description so mobile/desktop cards always
    # show what will actually run even before parsing display_payload.
    readable_desc = ""
    if isinstance(args, dict):
        for key in ("summary", "command", "CommandLine", "file_path", "path", "TargetFile", "url"):
            val = args.get(key)
            if val:
                readable_desc = str(val).strip()
                break
    if not readable_desc:
        readable_desc = args_detail
    if script_approval:
        readable_desc = "请展开详情审核完整 Bash 脚本。批准后将试读并保存，刷新时可重复运行。"
    if len(readable_desc) > 600:
        readable_desc = readable_desc[:600] + "..."

    safe_args: dict = {}
    if isinstance(args, dict):
        for k, v in args.items():
            text_v = v if isinstance(v, str) else json.dumps(v, ensure_ascii=False)
            compact = not (script_approval or personal_write) and len(text_v) > 1500
            safe_args[str(k)] = text_v[:1500] + "..." if compact else text_v

    _pending_confirms[confirm_id] = (future, session_id, tool_name, args_summary, origin)
    await _persist_confirmation(session_id, confirm_id, tool_name, args_summary, origin)
    display_tool = "个人应用变更" if personal_write else tool_name
    origin_label = f"（{origin['display_name']}）" if origin and origin.get("display_name") else ""

    # Trusted work system: also persist a TaskRequest so the approval
    # survives restarts. The live Future above is only a bridge.
    try:
        from crabagent.core.database import async_session_factory
        from crabagent.core.task.request_service import create_request, register_live_future

        async with async_session_factory() as db:
            await create_request(
                db,
                user_id=user_id,
                request_type="approval",
                request_key=confirm_id,
                title=f"确认执行 {display_tool}{origin_label}",
                session_id=session_id,
                operation=f"tool:{tool_name}",
                description=readable_desc,
                question="是否允许执行该操作？",
                risk_level="high",
                display_payload={
                    "args_summary": args_summary,
                    "args_detail": args_detail,
                    "args": safe_args,
                    **({"origin": origin} if origin else {}),
                },
                resource_version=hashlib.sha256(full_args_json.encode()).hexdigest(),
                expires_at=datetime.datetime.now() + datetime.timedelta(seconds=CONFIRM_TTL_SECONDS + 10),
            )
        register_live_future(confirm_id, future)
    except Exception:
        logger.exception("Failed to persist TaskRequest for confirm %s", confirm_id)

    # Push channel: creation-time push so chat-level approvals reach the
    # phone even without a task_id (no task_updated event will fire).
    # Deduped against the task_updated waiting_user push via _pushed_keys.
    try:
        import asyncio as _asyncio

        from crabagent.core.push import notify_request_created

        _asyncio.get_running_loop().create_task(
            notify_request_created(
                request_key=confirm_id,
                request_type="approval",
                title=f"确认执行 {display_tool}{origin_label}",
                body=(
                    "请在工作台对话中审阅完整脚本及持续授权。" if script_approval
                    else "请在对话中审核个人应用变更。" if personal_write else args_summary
                ),
                session_id=session_id,
            )
        )
    except Exception:
        logger.debug("confirm push hook failed (non-fatal)", exc_info=True)

    data = {
        "confirm_id": confirm_id,
        "tool_name": tool_name,
        "args_summary": args_summary,
    }
    if origin:
        data["origin"] = origin
    await event_bus.emit(AgentEvent(type=EventType.TOOL_CONFIRM_REQUEST, data=data))

    return future


async def _persist_confirmation(
    session_id: str, confirm_id: str, tool_name: str, args_summary: str, origin: dict | None = None
) -> None:
    """Store the card so session reloads do not depend on the SSE connection."""
    from sqlalchemy import func, select

    from crabagent.core.database import Conversation, Message, async_session_factory

    async with async_session_factory() as db:
        result = await db.execute(select(Conversation).where(Conversation.session_id == session_id))
        conversation = result.scalar_one_or_none()
        if not conversation:
            return
        max_sequence = await db.scalar(
            select(func.max(Message.sequence)).where(Message.conversation_id == conversation.id)
        )
        payload = {"args_summary": args_summary, "status": "pending"}
        if origin:
            payload["origin"] = origin
        db.add(
            Message(
                conversation_id=conversation.id,
                sequence=(max_sequence or 0) + 1,
                role="tool_confirm",
                content=json.dumps(payload, ensure_ascii=False),
                name=tool_name,
                tool_call_id=confirm_id,
                branch_id=conversation.active_branch or "main",
            )
        )
        await db.commit()


async def _resolve_persisted_confirmation(confirm_id: str, approved: bool) -> None:
    """Keep completed confirmation cards as an audit trail in session history."""
    from sqlalchemy import select

    from crabagent.core.database import Message, async_session_factory

    async with async_session_factory() as db:
        result = await db.execute(
            select(Message).where(Message.role == "tool_confirm", Message.tool_call_id == confirm_id)
        )
        message = result.scalar_one_or_none()
        if not message:
            return
        try:
            payload = json.loads(message.content or "{}")
        except json.JSONDecodeError:
            payload = {}
        payload["status"] = "approved" if approved else "denied"
        message.content = json.dumps(payload, ensure_ascii=False)
        await db.commit()


async def expire_pending_confirm(confirm_id: str, session_id: str, event_bus) -> None:
    """Clean up a timed-out/cancelled confirmation so reloads do not show ghost cards."""
    from crabagent.core.event import AgentEvent, EventType

    _pending_confirms.pop(confirm_id, None)
    try:
        await _resolve_persisted_confirmation(confirm_id, approved=False)
    except Exception:
        logger.debug("Failed to resolve expired confirmation %s", confirm_id, exc_info=True)
    # Keep the persisted TaskRequest in sync so attention consumers do not
    # report an approval the agent has already abandoned.
    try:
        from crabagent.core.task.request_service import expire_request_by_key

        await expire_request_by_key(confirm_id)
    except Exception:
        logger.debug("Failed to expire TaskRequest %s (non-fatal)", confirm_id, exc_info=True)
    await event_bus.emit(
        AgentEvent(
            type=EventType.REQUEST_RESOLVED,
            data={
                "request_key": confirm_id,
                "request_type": "approval",
                "status": "expired",
                "session_id": session_id,
            },
        )
    )


def pop_pending(confirm_id: str) -> asyncio.Future[bool] | None:
    entry = _pending_confirms.pop(confirm_id, None)
    return entry[0] if entry else None


def get_pending_confirms_for_session(session_id: str) -> list[dict]:
    """Return all pending (unanswered) tool_confirm requests for a session."""
    result = []
    for confirm_id, (_future, sid, tool_name, args_summary, origin) in _pending_confirms.items():
        if sid != session_id or _future.done():
            continue
        item = {
            "confirm_id": confirm_id,
            "tool_name": tool_name,
            "args_summary": args_summary,
        }
        if origin:
            item["origin"] = origin
        result.append(item)
    return result


@router.get("/sessions/{session_id}/pending-confirms")
async def list_pending_confirms(
    session_id: str,
    user: User = Depends(get_current_user),
    db=Depends(get_db),
):
    from crabagent.serve.services.conversation import get_conversation

    conv = await get_conversation(db, session_id)
    if not conv or conv.user_id != user.id:
        raise HTTPException(status_code=403, detail="Not your session")
    return {"confirms": get_pending_confirms_for_session(session_id)}


@router.post("/sessions/{session_id}/tool-confirm")
async def confirm_tool(
    session_id: str,
    req: ToolConfirmRequest,
    user: User = Depends(get_current_user),
    db=Depends(get_db),
):
    from crabagent.serve.services.conversation import get_conversation

    conv = await get_conversation(db, session_id)
    if not conv or conv.user_id != user.id:
        raise HTTPException(status_code=403, detail="Not your session")

    entry = _pending_confirms.get(req.confirm_id)
    if entry and entry[1] != session_id:
        raise HTTPException(403, "Not your confirmation")
    future = pop_pending(req.confirm_id)
    if not future or future.done():
        # Fall back to the persistent TaskRequest (restart-safe decisions).
        from crabagent.core.task.request_service import decide_request

        try:
            payload = await decide_request(db, req.confirm_id, user.id, "approve" if req.approved else "reject")
        except LookupError:
            raise HTTPException(status_code=409, detail="Confirmation request expired; please rerun the operation")
        if payload["status"] != ("approved" if req.approved else "rejected"):
            raise HTTPException(status_code=409, detail="Confirmation request expired; please rerun the operation")
        return {"status": "ok", "future_resolved": payload.get("future_resolved", False)}

    # Live bridge: the persistent service records the decision exactly once
    # and resolves the Future through the live-future registry.
    from crabagent.core.task.request_service import decide_request

    decided = None
    try:
        decided = await decide_request(db, req.confirm_id, user.id, "approve" if req.approved else "reject")
    except LookupError:
        pass  # no persistent row (legacy path); resolve the Future below

    if decided and decided["status"] != ("approved" if req.approved else "rejected"):
        raise HTTPException(409, "Approval already resolved or expired")
    await _resolve_persisted_confirmation(req.confirm_id, req.approved)
    if decided is None and not future.done():
        future.set_result(req.approved)
    return {"status": "ok"}
