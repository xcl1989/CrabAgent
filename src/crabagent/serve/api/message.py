from __future__ import annotations

import json
import re
from pathlib import Path

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy import case, func, select, tuple_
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


# Multimodal prompts start with a text block followed by potentially huge
# data URLs. Decode only the first string from a bounded projection.
_TEXT_BLOCK = re.compile(r'^\[\s*\{\s*"type"\s*:\s*"text"\s*,\s*"text"\s*:\s*')
_VISUAL_MARKER = re.compile(r"Visual output returned by tool `[^`\n]+`\. Inspect it directly\.")


def _question_preview(prefix: str) -> str | None:
    """None means a visual reply envelope; an empty string is a genuine image prompt."""
    if prefix.startswith("[{"):
        try:
            block, end = json.JSONDecoder().raw_decode(prefix, 1)
        except ValueError:
            # A long user caption may run past the projection limit.
            match = _TEXT_BLOCK.match(prefix)
            if match:
                prefix = prefix[match.end():].lstrip('"')
            elif '"image_url"' in prefix:
                return ""
        else:
            if isinstance(block, dict) and block.get("type") == "text":
                caption = block.get("text")
                prefix_tail = prefix[end:]
                prefix = caption if isinstance(caption, str) else ""
                # Match the visual transport contract, not JSON key order.
                # Older envelopes lack visual_call_id; both have an image block.
                if _VISUAL_MARKER.fullmatch(prefix) and re.match(
                    r'\s*,\s*\{\s*"type"\s*:\s*"image_url"', prefix_tail
                ):
                    return None
            elif isinstance(block, dict) and block.get("type") == "image_url":
                return ""
    text = " ".join(prefix.split())
    text = re.split(r"data:image/[^;]+;base64,", text, maxsplit=1, flags=re.I)[0]
    return text[:100] + ("…" if len(text) > 100 else "")


@router.get("/sessions/{session_id}/outline")
async def question_outline(
    session_id: str,
    since: int | None = None,
    branch: str | None = None,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Only navigation metadata, including questions in compressed history."""
    conv = await get_owned_conversation(db, session_id, user)
    branch_id = branch or conv.active_branch or "main"
    # Bound every projection: no full replies, tool payloads or inline image
    # data cross the database boundary. Stats can end with a large file diff.
    prefix = func.substr(Message.content, 1, 512)
    size = case(
        (Message.role == "assistant", func.length(func.substr(Message.content, 1, 6000))),
        (
            Message.role == "tool",
            case(
                (prefix.like("[{%"), 0),
                (prefix.ilike("%data:image/%"), 0),
                else_=func.length(func.substr(Message.content, 1, 4000)),
            ),
        ),
        else_=0,
    )
    stmt = select(
        Message.id,
        Message.sequence,
        Message.role,
        Message.created_at,
        case((Message.role.in_(("user", "stats")), prefix), else_=None),
        size,
    ).where(
        Message.conversation_id == conv.id,
        Message.branch_id == branch_id,
        Message.role.in_(("user", "assistant", "tool", "stats")),
    )
    if since is not None:
        stmt = stmt.where(Message.sequence >= since)
    rows = await db.execute(stmt.order_by(Message.sequence, Message.id))
    points = []
    for mid, seq, role, created, text, length in rows:
        if role == "user":
            preview = _question_preview(text or "")
            if preview is None:
                # Each envelope is one visual result, possibly containing multiple
                # images. Its tool call is already counted by the tool/stats row.
                if points:
                    points[-1]["visual_outputs"] += 1
            else:
                points.append(
                    dict(
                        id=mid,
                        sequence=seq,
                        created_at=created,
                        preview=preview,
                        reply_chars=0,
                        visual_outputs=0,
                        tool_calls=0,
                        result_chars=0,
                        iterations=0,
                    )
                )
        elif points:
            turn = points[-1]
            if role == "assistant":
                turn["reply_chars"] += length or 0
                turn["iterations"] += 1
            elif role == "tool":
                turn["tool_calls"] += 1
                turn["result_chars"] += length or 0
            elif role == "stats" and text:
                # Read numeric fields even when the trailing molt_changes was truncated.
                values = dict(re.findall(r'"(iterations|tool_count|elapsed_seconds)"\s*:\s*(\d+(?:\.\d+)?)', text))
                for field, key in (("iterations", "iterations"), ("tool_count", "tool_calls")):
                    if field in values and values[field].isdigit() and len(values[field]) < 10:
                        turn[key] = max(turn[key], int(values[field]))
                if "elapsed_seconds" in values and len(values["elapsed_seconds"]) < 24:
                    turn["elapsed"] = round(float(values["elapsed_seconds"]), 1)
    return points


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
