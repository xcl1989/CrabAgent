from __future__ import annotations

from pathlib import Path

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy import select, tuple_
from sqlalchemy.ext.asyncio import AsyncSession

from crabagent.core.agent.session_memory import SessionMemory
from crabagent.core.database import Conversation, Message, User, get_db
from crabagent.serve.deps import get_current_user, get_owned_conversation
from crabagent.serve.services.message import (
    _strip_base64_images,
    _try_inline_image,
    get_messages,
    message_to_response,
)

router = APIRouter(tags=["messages"])


@router.get("/sessions/{session_id}/messages")
async def list_messages(
    session_id: str,
    limit: int | None = Query(None, ge=1, le=1000),
    offset: int = Query(0, ge=0),
    branch: str | None = Query(None),
    include_compressed: bool = Query(False),
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    conv = await get_owned_conversation(db, session_id, user)
    branch_id = branch or conv.active_branch or "main"
    msgs = await get_messages(
        db, conv.id, limit=limit, offset=offset, branch_id=branch_id,
        include_compressed=include_compressed,
    )
    # Filter out internal messages from frontend display
    msgs = [m for m in msgs if m.role not in ("agent_switch", "experience")]
    return await _display_messages(db, user, conv, branch_id, msgs)


def _page_query(conversation_id: int, branch: str, cursor: tuple[int, int] | None, forward: bool, limit: int):
    stmt = select(Message).where(
        Message.conversation_id == conversation_id,
        Message.branch_id == branch,
        Message.role.not_in(("agent_switch", "experience")),
    )
    if cursor is not None:
        key = tuple_(Message.sequence, Message.id)
        stmt = stmt.where(key > cursor if forward else key < cursor)
    order = (Message.sequence, Message.id) if forward else (Message.sequence.desc(), Message.id.desc())
    return stmt.order_by(*order).limit(limit + 1)


@router.get("/sessions/{session_id}/message-page")
async def message_page(
    session_id: str,
    limit: int = Query(100, ge=1, le=100),
    before: str | None = None,
    after: str | None = None,
    branch: str | None = None,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Display history, including compressed rows. Cursors are exclusive sequence:id pairs."""
    conv = await get_owned_conversation(db, session_id, user)
    branch_id = branch or conv.active_branch or "main"
    if before is not None and after is not None:
        raise HTTPException(422, "Choose before or after")
    raw = before if before is not None else after
    cursor = None
    if raw is not None:
        try:
            seq, mid = map(int, raw.split(":"))
            if not (-(2**63) <= seq < 2**63 and 0 <= mid < 2**63):
                raise ValueError
            cursor = (seq, mid)
        except ValueError as exc:
            raise HTTPException(422, "Invalid message cursor") from exc
    stmt = _page_query(conv.id, branch_id, cursor, after is not None, limit)
    rows = list((await db.scalars(stmt)).all())
    msgs = rows[:limit]
    if after is None:
        msgs.reverse()
    return {
        "messages": await _display_messages(db, user, conv, branch_id, msgs),
        "has_more": len(rows) > limit,
        "branch": branch_id,
    }


async def _display_messages(db: AsyncSession, user: User, conv: Conversation, branch_id: str, msgs: list[Message]):
    # Strip base64 image data for fast list loading; frontend fetches images
    # lazily via /messages/{message_id}/images
    memory = SessionMemory(user.id, conv.id, branch_id, str(Path(conv.workspace or Path.cwd()).expanduser().resolve()))
    receipts = await memory.receipts(db, {m.id for m in msgs if m.role == "user"}, conv.agent or "default")
    result = []
    for message in msgs:
        item = message_to_response(message, strip_images=True)
        if keys := receipts.get(message.id):
            item["memory_references"] = keys
        result.append(item)
    return result


@router.get("/sessions/{session_id}/messages/{message_id}/images")
async def get_message_images(
    session_id: str,
    message_id: int,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Return base64 image data for a single message (lazy-loaded by frontend)."""
    conv = await get_owned_conversation(db, session_id, user)

    stmt = select(Message).where(
        Message.id == message_id,
        Message.conversation_id == conv.id,
    )
    result = await db.execute(stmt)
    msg = result.scalar_one_or_none()
    if msg is None:
        raise HTTPException(status_code=404, detail="Message not found")

    images: list[str] = []

    if msg.content:
        _, extracted = _strip_base64_images(msg.content)
        images.extend(extracted)

    # Screenshot role: content is a file path
    if msg.role == "screenshot" and msg.content:
        data_url = _try_inline_image(msg.content)
        if data_url:
            images.append(data_url)

    return {"images": images}
