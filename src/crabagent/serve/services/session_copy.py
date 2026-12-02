"""Duplicate a conversation, optionally carrying over its active branch.

Used by ``POST /sessions/{id}/duplicate``. The copy keeps the session-level
settings (model, agent, workspace, system prompt ...) and, with ``deep=True``,
clones every message of the *active* branch into a fresh ``main`` branch so the
user can continue from the same context without touching the original session.
"""

from __future__ import annotations

import uuid

from sqlalchemy import select, text
from sqlalchemy.ext.asyncio import AsyncSession

from crabagent.core.database import Conversation, ConversationMemoryAnchor, ConversationMemoryInjection, Message

_COPY_SUFFIX = {"zh": "副本", "zh-CN": "副本", "zh-TW": "副本", "en": "copy"}


def _copy_suffix(locale: str) -> str:
    base = (locale or "").lower()
    for key, suffix in _COPY_SUFFIX.items():
        if base == key.lower() or base.startswith(key.lower() + "-"):
            return suffix
    return "copy"


async def copy_memory_batches(
    db: AsyncSession,
    source_conversation_id: int,
    source_branch: str,
    dest_conversation_id: int,
    dest_branch: str,
    copied_users: dict[int, Message],
) -> None:
    """Clone memory anchor/injection rows for the copied user messages.

    ``copied_users`` maps old user-message ids to the new ``Message`` rows
    (already flushed so ``.id`` is populated). Works both within one
    conversation (branch fork) and across conversations (session duplicate).
    """
    anchor_ids = list(copied_users)
    for offset in range(0, len(anchor_ids), 500):
        chunk = anchor_ids[offset : offset + 500]
        anchor = ConversationMemoryAnchor
        batches = (
            await db.scalars(
                select(anchor).where(
                    anchor.conversation_id == source_conversation_id,
                    anchor.branch_id == source_branch,
                    anchor.anchor_message_id.in_(chunk),
                )
            )
        ).all()
        for batch in batches:
            db.add(
                anchor(
                    conversation_id=dest_conversation_id,
                    branch_id=dest_branch,
                    anchor_message_id=copied_users[batch.anchor_message_id].id,
                    # Unsent prepared batches close empty in a copy; they cannot be replayed.
                    first_admission_recorded=True,
                )
            )
        admitted_ids = [batch.anchor_message_id for batch in batches if batch.first_admission_recorded]
        if not admitted_ids:
            continue
        snapshot = ConversationMemoryInjection
        rows = (
            await db.scalars(
                select(snapshot).where(
                    snapshot.conversation_id == source_conversation_id,
                    snapshot.branch_id == source_branch,
                    snapshot.anchor_message_id.in_(admitted_ids),
                    snapshot.admitted.is_(True),
                )
            )
        ).all()
        for row in rows:
            db.add(
                snapshot(
                    conversation_id=dest_conversation_id,
                    branch_id=dest_branch,
                    anchor_message_id=copied_users[row.anchor_message_id].id,
                    memory_uid=row.memory_uid,
                    content_revision=row.content_revision,
                    visibility_epoch=row.visibility_epoch,
                    ordinal=row.ordinal,
                    render_version=row.render_version,
                    snapshot_payload=row.snapshot_payload,
                    supersedes_revision=row.supersedes_revision,
                    token_count_estimate=row.token_count_estimate,
                    created_at=row.created_at,
                    admitted=True,
                )
            )


async def duplicate_conversation(
    db: AsyncSession,
    src: Conversation,
    user_id: int,
    *,
    deep: bool = True,
) -> Conversation:
    """Create a copy of ``src`` owned by ``user_id`` and return the new row.

    Only the active branch is cloned; the copy starts on a fresh ``main``
    branch with ``pinned``/``archived`` reset and a manual "(copy)" title.
    """
    if db.bind.dialect.name == "sqlite":
        await db.execute(text("BEGIN IMMEDIATE"))

    suffix = _copy_suffix(src.prompt_locale)
    base_title = (src.title or "").strip()
    new_title = f"{base_title} ({suffix})"[:200] if base_title else f"({suffix})"

    new = Conversation(
        session_id=uuid.uuid4().hex[:16],
        user_id=user_id,
        title=new_title,
        title_source="manual",
        pinned=False,
        archived=False,
        workspace=src.workspace,
        model=src.model,
        provider=src.provider,
        agent=src.agent,
        system_prompt=src.system_prompt,
        prompt_locale=src.prompt_locale,
        history_searchable=src.history_searchable,
        workspace_type=src.workspace_type,
        current_file=src.current_file,
        active_branch="main",
    )
    db.add(new)
    await db.flush()

    if not deep:
        await db.commit()
        await db.refresh(new)
        return new

    src_branch = src.active_branch or "main"
    msgs = (
        await db.scalars(
            select(Message)
            .where(Message.conversation_id == src.id, Message.branch_id == src_branch)
            .order_by(Message.sequence, Message.id)
        )
    ).all()

    id_map: dict[int, int] = {}
    pending: list[tuple[Message, Message]] = []
    for seq, msg in enumerate(msgs, start=1):
        nm = Message(
            conversation_id=new.id,
            sequence=seq,
            role=msg.role,
            content=msg.content,
            tool_calls=msg.tool_calls,
            tool_call_id=msg.tool_call_id,
            name=msg.name,
            reasoning_content=msg.reasoning_content,
            parent_id=None,  # rebuilt below once ids exist
            branch_id="main",
            agent=msg.agent,
            compressed=msg.compressed,
            created_at=msg.created_at,
        )
        db.add(nm)
        pending.append((msg, nm))

    await db.flush()
    for old, nm in pending:
        id_map[old.id] = nm.id
    for old, nm in pending:
        if old.parent_id is not None and old.parent_id in id_map:
            nm.parent_id = id_map[old.parent_id]

    copied_users = {old.id: nm for old, nm in pending if old.role == "user"}
    await copy_memory_batches(db, src.id, src_branch, new.id, "main", copied_users)

    await db.commit()
    await db.refresh(new)
    return new
