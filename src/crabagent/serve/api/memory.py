"""Memory management API — list, search, update, create, delete."""

from datetime import datetime
from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, Field
from sqlalchemy import delete, func, or_, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from crabagent.core.database import (
    AgentMemory,
    MemoryEmbedding,
    MemoryRevision,
    User,
    agent_memory_ensure_embedding,
    agent_memory_upsert,
    get_db,
)
from crabagent.serve.deps import get_current_user

router = APIRouter(prefix="/memory", tags=["memory"])


class CreateMemoryRequest(BaseModel):
    memory_type: str
    agent_name: str
    category: str
    key: str
    content: str
    importance: float = 0.5
    scope: str = ""
    workspace_path: str = ""
    recall_policy: str = ""


class MobileMemoryUpsert(BaseModel):
    client_id: str
    layer: str = "profile"
    key: str
    content: str
    updated_at: str = ""


class MemorySyncRequest(BaseModel):
    since: str | None = None
    upserts: list[MobileMemoryUpsert] = []
    deleted_keys: list[str] = []


class MemorySyncRemoteItem(BaseModel):
    id: int
    key: str
    category: str
    content: str
    updated_at: str


class MemorySyncConflict(BaseModel):
    client_id: str
    key: str
    desktop_id: int
    desktop_content: str
    desktop_updated_at: str


class MemorySyncResponse(BaseModel):
    server_time: str
    synced_ids: dict[str, int]
    remote_updates: list[MemorySyncRemoteItem]
    conflicts: list[MemorySyncConflict]


@router.post("/sync", response_model=MemorySyncResponse)
async def sync_memories(
    req: MemorySyncRequest,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> MemorySyncResponse:
    """Bidirectional incremental memory sync for the iOS companion (Phase 4.2).

    Only touches ``scope == 'global'`` entries. When desktop holds a different
    value updated after ``since``, returns a conflict so the phone puts it in
    the user's pending inbox rather than silently overwriting.
    """
    shared = (AgentMemory.scope == "global", func.coalesce(AgentMemory.workspace_path, "") == "")
    since_dt: datetime | None = None
    if req.since:
        try:
            since_dt = datetime.fromisoformat(req.since.replace("Z", "+00:00")).replace(tzinfo=None)
        except ValueError:
            since_dt = None

    synced_ids: dict[str, int] = {}
    conflicts: list[MemorySyncConflict] = []
    touched_keys: set[str] = set()
    to_embed: list[tuple[int, str, str]] = []

    for item in req.upserts:
        key = item.key.strip()
        content = item.content.strip()
        if not key or not content:
            continue
        touched_keys.add(key)
        existing = (
            await db.execute(
                select(AgentMemory).where(
                    AgentMemory.user_id == user.id,
                    AgentMemory.key == key,
                    *shared,
                )
            )
        ).scalars().first()

        has_conflict = (
            existing is not None
            and existing.content != content
            and since_dt is not None
            and existing.updated_at is not None
            and existing.updated_at > since_dt
        )
        if has_conflict:
            conflicts.append(
                MemorySyncConflict(
                    client_id=item.client_id,
                    key=key,
                    desktop_id=existing.id,
                    desktop_content=existing.content,
                    desktop_updated_at=existing.updated_at.isoformat(),
                )
            )
            continue

        if existing:
            if existing.content != content:
                await db.execute(delete(MemoryEmbedding).where(MemoryEmbedding.memory_id == existing.id))
                existing.content = content
                existing.updated_at = datetime.utcnow()
                to_embed.append((existing.id, existing.key, content))
            synced_ids[item.client_id] = existing.id
        else:
            row = AgentMemory(
                user_id=user.id,
                memory_type="user_profile",
                agent_name="mobile_sync",
                category=item.layer or "profile",
                key=key,
                content=content,
                importance=0.7,
                confidence=1.0,
                source="mobile_sync",
                scope="global",
                workspace_path="",
            )
            db.add(row)
            await db.flush()
            synced_ids[item.client_id] = row.id
            to_embed.append((row.id, row.key, content))

    if req.deleted_keys:
        for dkey in req.deleted_keys:
            rows = (
                await db.execute(
                    select(AgentMemory).where(
                        AgentMemory.user_id == user.id,
                        AgentMemory.key == dkey,
                        *shared,
                        AgentMemory.source == "mobile_sync",
                    )
                )
            ).scalars().all()
            for r in rows:
                await db.execute(delete(MemoryEmbedding).where(MemoryEmbedding.memory_id == r.id))
                await db.delete(r)

    await db.commit()

    for mem_id, mem_key, mem_content in to_embed:
        try:
            await agent_memory_ensure_embedding(mem_id, mem_key, mem_content)
        except Exception:
            pass

    stmt = select(AgentMemory).where(
        AgentMemory.user_id == user.id,
        *shared,
    )
    if since_dt is not None:
        stmt = stmt.where(AgentMemory.updated_at > since_dt)
    stmt = stmt.order_by(AgentMemory.updated_at.desc()).limit(100)
    remote_rows = (await db.execute(stmt)).scalars().all()
    remote_updates = [
        MemorySyncRemoteItem(
            id=r.id,
            key=r.key,
            category=r.category or "profile",
            content=r.content,
            updated_at=r.updated_at.isoformat() if r.updated_at else "",
        )
        for r in remote_rows
        if r.key not in touched_keys
    ]

    return MemorySyncResponse(
        server_time=datetime.utcnow().isoformat() + "Z",
        synced_ids=synced_ids,
        remote_updates=remote_updates,
        conflicts=conflicts,
    )


def _memory_to_dict(m: AgentMemory) -> dict:
    return {
        "id": m.id,
        "memory_uid": m.memory_uid,
        "revision": m.content_revision,
        "epoch": m.visibility_epoch,
        "memory_type": m.memory_type,
        "agent_name": m.agent_name,
        "category": m.category,
        "key": m.key,
        "content": m.content,
        "summary": m.summary or "",
        "importance": m.importance,
        "confidence": m.confidence,
        "access_count": m.access_count,
        "scope": getattr(m, "scope", "") or "",
        "workspace_path": getattr(m, "workspace_path", "") or "",
        "recall_policy": getattr(m, "recall_policy", "") or "",
        "updated_at": m.updated_at.isoformat() if m.updated_at else "",
    }


@router.get("")
async def list_memories(
    memory_type: str = Query("", description="Filter by memory type"),
    category: str = Query("", description="Filter by category"),
    agent_name: str = Query("", description="Filter by agent name"),
    workspace: str = Query("", description="Filter by workspace path"),
    scope: str = Query("", description="Filter by scope"),
    recall_policy: str = Query("", description="Filter by recall policy"),
    limit: int = Query(50, ge=1, le=500, description="Max results"),
    q: str = Query("", description="Search in content"),
    offset: Annotated[int, Query(ge=0)] = 0,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """List all memories with optional filters. Returns full content."""
    query = select(AgentMemory).where(AgentMemory.user_id == user.id)

    if memory_type:
        types = [t.strip() for t in memory_type.split(",") if t.strip()]
        if len(types) == 1:
            query = query.where(AgentMemory.memory_type == types[0])
        elif types:
            query = query.where(AgentMemory.memory_type.in_(types))
    if category:
        query = query.where(AgentMemory.category == category)
    if agent_name:
        query = query.where(AgentMemory.agent_name == agent_name)
    if workspace:
        query = query.where(AgentMemory.workspace_path == workspace)
    if scope:
        query = query.where(AgentMemory.scope == scope)
    if recall_policy:
        query = query.where(AgentMemory.recall_policy == recall_policy)

    if q:
        query = query.where(or_(
            AgentMemory.content.icontains(q, autoescape=True),
            AgentMemory.key.icontains(q, autoescape=True),
        ))
    query = query.order_by(AgentMemory.updated_at.desc(), AgentMemory.id.desc()).offset(offset).limit(limit)

    result = await db.execute(query)
    items = [_memory_to_dict(r) for r in result.scalars().all()]

    return items


class MemoryStamp(BaseModel):
    uid: str = Field(min_length=1, max_length=32)
    revision: int = Field(ge=1)
    epoch: int = Field(ge=1)


class ContentChange(MemoryStamp):
    content: str | None = None
    restore: int | None = Field(default=None, ge=1)


def _matches(stamp: MemoryStamp, user_id: int):
    return (
        AgentMemory.user_id == user_id,
        AgentMemory.memory_uid == stamp.uid,
        AgentMemory.content_revision == stamp.revision,
        AgentMemory.visibility_epoch == stamp.epoch,
    )


@router.get("/history/{uid}")
async def memory_history(uid: str, user: User = Depends(get_current_user), db: AsyncSession = Depends(get_db)):
    row = await db.scalar(select(AgentMemory).where(AgentMemory.user_id == user.id, AgentMemory.memory_uid == uid))
    if not row:
        raise HTTPException(404, "Memory not found")
    from crabagent.core.memory_review import same_scope, suggestions

    links = await db.scalars(select(AgentMemory).where(
        *same_scope(row), or_(AgentMemory.replaced_by_uid == uid,
                              AgentMemory.memory_uid == (row.replaced_by_uid or ""))
    ).order_by(AgentMemory.id))
    related = [{"id": link.id, "key": link.key, "direction": "successor" if link.memory_uid == row.replaced_by_uid else "previous"}
               for link in links]
    matches = await suggestions(db, row)
    past = await db.scalars(
        select(MemoryRevision)
        .where(MemoryRevision.user_id == user.id, MemoryRevision.memory_uid == uid)
        .order_by(MemoryRevision.revision.desc())
        .limit(20)
    )
    return {
        "current": _memory_to_dict(row),
        "relations": related,
        "suggestions": [{"entry": _memory_to_dict(r), "similarity": round(score, 4) if score is not None else None}
                        for r, score in matches],
        "history": [
            {"revision": r.revision, "content": r.content, "replaced_at": r.replaced_at.isoformat() + "Z"} for r in past
        ],
    }


@router.post("/content")
async def change_content(
    req: ContentChange, user: User = Depends(get_current_user), db: AsyncSession = Depends(get_db)
):
    if (req.content is None) == (req.restore is None):
        raise HTTPException(422, "Choose either content or a history revision")
    body = req.content
    if req.restore is not None:
        body = await db.scalar(
            select(MemoryRevision.content).where(
                MemoryRevision.user_id == user.id,
                MemoryRevision.memory_uid == req.uid,
                MemoryRevision.revision == req.restore,
            )
        )
        if body is None:
            raise HTTPException(404, "Revision unavailable")
    if not body or not body.strip():
        raise HTTPException(422, "Empty content")
    result = await db.execute(
        update(AgentMemory)
        .where(*_matches(req, user.id), AgentMemory.content != body)
        .values(content=body, summary="")
        .returning(AgentMemory.id, AgentMemory.key)
    )
    changed = result.first()
    if not changed:
        raise HTTPException(409, "Memory changed or identical")
    await db.execute(delete(MemoryEmbedding).where(MemoryEmbedding.memory_id == changed.id))
    await db.commit()
    try:
        await agent_memory_ensure_embedding(changed.id, changed.key, body)
    except Exception:
        pass  # Startup backfill retries missing vectors.
    return {"status": "updated"}


class ConflictChoice(BaseModel):
    keep: MemoryStamp
    pause: MemoryStamp


@router.post("/resolve-conflict")
async def resolve_conflict(
    req: ConflictChoice, user: User = Depends(get_current_user), db: AsyncSession = Depends(get_db)
):
    """Resolve a reviewed pair, never infer precedence from timestamps or cosine scores."""
    from sqlalchemy import func
    from sqlalchemy.orm import aliased

    if req.keep.uid == req.pause.uid:
        raise HTTPException(422, "Choose two different memories")
    kept = aliased(AgentMemory)
    active = ("", "query_only", "always")
    # Check both versions in one statement. Global authors need not be the same agent.
    valid = (
        select(kept.id)
        .where(
            kept.user_id == user.id,
            kept.memory_uid == req.keep.uid,
            kept.content_revision == req.keep.revision,
            kept.visibility_epoch == req.keep.epoch,
            func.coalesce(kept.recall_policy, "").in_(active),
            func.coalesce(kept.scope, "") == func.coalesce(AgentMemory.scope, ""),
            func.coalesce(kept.workspace_path, "") == func.coalesce(AgentMemory.workspace_path, ""),
            kept.replaced_by_uid.is_(None),
            or_(kept.scope.in_(("global", "workspace")),
                func.coalesce(kept.agent_name, "") == func.coalesce(AgentMemory.agent_name, "")),
        )
        .correlate(AgentMemory)
        .exists()
    )
    result = await db.execute(
        update(AgentMemory)
        .where(*_matches(req.pause, user.id), valid, func.coalesce(AgentMemory.recall_policy, "").in_(active))
        .values(recall_policy="manual", replaced_by_uid=req.keep.uid)
        .execution_options(synchronize_session=False)
    )
    if result.rowcount != 1:
        raise HTTPException(409, "Pair changed or scopes differ")
    await db.commit()
    return {"status": "paused"}


class RecallPreviewRequest(BaseModel):
    query: str = Field(min_length=1, max_length=2048)
    workspace: str = Field(default="", max_length=4096)
    agent: str = Field(default="default", min_length=1, max_length=128)


@router.post("/preview")
async def preview_memory(
    req: RecallPreviewRequest, user: User = Depends(get_current_user), db: AsyncSession = Depends(get_db)
):
    """Preview a new conversation, not a replay of an existing conversation."""
    from crabagent.core.agent.session_memory import SessionMemory
    from crabagent.core.config import settings

    memory = SessionMemory(user.id, 0, "main", req.workspace)
    trace = {}
    selected = await memory.fresh_turn(db, req.query, req.agent, trace=trace)
    return {
        "enabled": bool(settings.memory_auto_recall and settings.memory_max_inject > 0),
        "items": [dict(id=row.id, key=row.key, summary=row.summary or "", **trace[row.id]) for row, _ in selected],
    }


@router.get("/quality")
async def memory_quality_report(user: User = Depends(get_current_user)):
    """Read-only triage list for auto-extracted memories. Never mutates rows."""
    from crabagent.core.memory_quality import build_report

    return await build_report(user.id)


@router.post("/semantic-consolidate")
async def semantic_consolidate_memories(user: User = Depends(get_current_user)):
    from crabagent.core.memory_consolidation_tasks import start

    return start(user.id)


@router.get("/semantic-consolidate/status")
async def semantic_consolidation_status(user: User = Depends(get_current_user)):
    from crabagent.core.memory_consolidation_tasks import status

    return status(user.id)


@router.get("/archives/list")
async def memory_archives(user: User = Depends(get_current_user)):
    from crabagent.core.memory_compaction import list_archives

    return list_archives(user.id)


@router.get("/archives/{name}/entries")
async def memory_archive_entries(name: str, user: User = Depends(get_current_user)):
    from crabagent.core.memory_compaction import read_archive

    try:
        data = read_archive(user.id, name)
        return [{"id": row["id"], "key": row["key"], "content": row["content"]}
                for row in data["memories"] if row.get("user_id") == user.id]
    except (ValueError, OSError):
        raise HTTPException(status_code=404, detail="Archive not found") from None


@router.post("/archives/{name}/restore/{memory_id}")
async def memory_archive_restore(name: str, memory_id: int, user: User = Depends(get_current_user)):
    from crabagent.core.memory_compaction import restore_archived_memory

    try:
        return {"status": await restore_archived_memory(user.id, name, memory_id)}
    except (ValueError, OSError):
        raise HTTPException(status_code=404, detail="Archive or memory not found") from None


@router.get("/{key:path}")
async def get_memory(
    key: str,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Get a single memory by key."""
    result = await db.execute(
        select(AgentMemory).where(
            AgentMemory.user_id == user.id,
            AgentMemory.key == key,
        )
    )
    rows = result.scalars().all()
    if len(rows) > 1:
        raise HTTPException(status_code=409, detail="Ambiguous memory key")
    m = rows[0] if rows else None
    if not m:
        raise HTTPException(status_code=404, detail="Memory not found")
    return _memory_to_dict(m)


@router.post("")
async def create_memory(
    req: CreateMemoryRequest,
    user: User = Depends(get_current_user),
):
    """Create a new memory entry."""
    if req.scope == "global" and req.workspace_path:
        raise HTTPException(status_code=422, detail="Global memory cannot have a workspace")
    await agent_memory_upsert(
        user_id=user.id,
        memory_type=req.memory_type,
        agent_name=req.agent_name,
        category=req.category,
        key=req.key,
        content=req.content,
        importance=req.importance,
        confidence=1.0,
        source="user",
        scope=req.scope,
        workspace_path=req.workspace_path,
        recall_policy=req.recall_policy,
    )
    return {"status": "created", "key": req.key}


@router.patch("/{key:path}")
async def update_memory(
    key: str,
    content: str = Query("", description="New content"),
    memory_id: int | None = Query(None),
    importance: float = Query(None, ge=0.0, le=1.0),
    scope: str = Query("", description="New scope"),
    workspace_path: str = Query("", description="New workspace path"),
    recall_policy: str = Query("", description="New recall policy"),
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Update a memory entry's fields."""
    stmt = select(AgentMemory).where(AgentMemory.user_id == user.id, AgentMemory.key == key)
    if memory_id is not None:
        stmt = stmt.where(AgentMemory.id == memory_id)
    result = await db.execute(stmt)
    rows = result.scalars().all()
    if len(rows) > 1:
        raise HTTPException(status_code=409, detail="Ambiguous memory key")
    m = rows[0] if rows else None
    if not m:
        raise HTTPException(status_code=404, detail="Memory not found")

    if workspace_path and (scope or m.scope) == "global":
        raise HTTPException(status_code=422, detail="Global memory cannot have a workspace")
    if scope == "global":
        m.workspace_path = ""
    content_changed = bool(content and content != m.content)
    if content_changed:
        await db.execute(delete(MemoryEmbedding).where(MemoryEmbedding.memory_id == m.id))
        m.content = content
        m.summary = ""  # The previous digest describes a different revision.
    if importance is not None:
        m.importance = importance
    if scope:
        m.scope = scope
    if workspace_path:
        m.workspace_path = workspace_path
    if recall_policy:
        m.recall_policy = recall_policy
    m.updated_at = datetime.utcnow()
    updated_id, updated_key, updated_content = m.id, m.key, m.content
    await db.commit()

    if content_changed:
        try:
            await agent_memory_ensure_embedding(updated_id, updated_key, updated_content)
        except Exception:
            pass

    return {"status": "updated", "key": key}


@router.delete("/{key:path}")
async def delete_memory(
    key: str,
    memory_id: int | None = Query(None),
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Delete a memory entry."""
    stmt = select(AgentMemory).where(AgentMemory.user_id == user.id, AgentMemory.key == key)
    if memory_id is not None:
        stmt = stmt.where(AgentMemory.id == memory_id)
    rows = (await db.execute(stmt)).scalars().all()
    if len(rows) > 1:
        raise HTTPException(status_code=409, detail="Ambiguous memory key")
    if not rows:
        raise HTTPException(status_code=404, detail="Memory not found")
    await db.execute(delete(MemoryEmbedding).where(MemoryEmbedding.memory_id == rows[0].id))
    await db.delete(rows[0])
    await db.commit()
    return {"status": "deleted", "key": key}
