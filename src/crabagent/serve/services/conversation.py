from __future__ import annotations

import uuid

from sqlalchemy import delete, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from crabagent.core.database import Conversation


async def create_conversation(
    db: AsyncSession,
    user_id: int,
    workspace: str = "",
    model: str = "",
    title: str = "",
    *,
    source: str = "chat",
    voice_app: str = "",
    provider: str = "",
    agent: str = "default",
    voice_effort: str = "",
) -> Conversation:
    session_id = uuid.uuid4().hex[:16]
    conv = Conversation(
        session_id=session_id,
        user_id=user_id,
        title=title,
        source=source,
        voice_app=voice_app,
        provider=provider,
        agent=agent,
        voice_effort=voice_effort,
        # A title supplied at creation time is the user's own; keep automatic
        # writers from replacing it later.
        title_source="manual" if title else "",
        workspace=workspace,
        model=model,
    )
    db.add(conv)
    await db.commit()
    await db.refresh(conv)
    return conv


async def get_conversation(db: AsyncSession, session_id: str) -> Conversation | None:
    result = await db.execute(select(Conversation).where(Conversation.session_id == session_id))
    return result.scalar_one_or_none()


async def list_conversations(
    db: AsyncSession,
    user_id: int,
    limit: int = 30,
    workspace: str | None = None,
    *,
    offset: int = 0,
    include_archived: bool = False,
) -> list[Conversation]:
    """Pinned sessions first, then most recently updated.

    Archived sessions are hidden unless ``include_archived`` is set. CLI callers
    rely on the default, so archived sessions disappear there too with no code
    change on their side.
    """
    q = select(Conversation).where(Conversation.user_id == user_id)
    if workspace is not None:
        q = q.where(Conversation.workspace == workspace)
    if not include_archived:
        q = q.where(Conversation.archived.is_(False))
    stmt = q.order_by(Conversation.pinned.desc(), Conversation.updated_at.desc()).limit(limit)
    if offset:
        stmt = stmt.offset(offset)
    result = await db.execute(stmt)
    return list(result.scalars().all())


async def update_conversation(db: AsyncSession, session_id: str, **kwargs) -> Conversation | None:
    conv = await get_conversation(db, session_id)
    if not conv:
        return None
    # A manual title is sticky: automatic writers (title middleware, first
    # message fallback) must not replace what the user typed. Callers that set
    # title_source="manual" themselves are the explicit rename path and pass.
    if "title" in kwargs and kwargs.get("title_source") != "manual" and conv.title_source == "manual":
        kwargs = {k: v for k, v in kwargs.items() if k != "title"}
    for key, value in kwargs.items():
        if hasattr(conv, key):
            setattr(conv, key, value)
    await db.commit()
    await db.refresh(conv)
    return conv


async def delete_conversation(db: AsyncSession, session_id: str) -> bool:
    from crabagent.core.database import CollaborationBinding, CollaborationEntry, Message

    conv = await get_conversation(db, session_id)
    if not conv:
        return False
    await db.execute(delete(CollaborationBinding).where(CollaborationBinding.session_id == session_id))
    await db.execute(
        update(CollaborationEntry).where(
            CollaborationEntry.session_id == session_id, CollaborationEntry.kind == "claim",
            CollaborationEntry.state == "active",
        ).values(state="closed")
    )
    await db.execute(delete(Message).where(Message.conversation_id == conv.id))
    await db.execute(delete(Conversation).where(Conversation.session_id == session_id))
    await db.commit()
    return True
