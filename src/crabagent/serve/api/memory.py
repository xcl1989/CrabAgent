"""Memory management API — list, search, update, create, delete."""

from datetime import datetime

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel
from sqlalchemy import delete, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from crabagent.core.database import (
    AgentMemory,
    MemoryEmbedding,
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
                    AgentMemory.scope == "global",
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
                        AgentMemory.scope == "global",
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
        AgentMemory.scope == "global",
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
        "memory_type": m.memory_type,
        "agent_name": m.agent_name,
        "category": m.category,
        "key": m.key,
        "content": m.content,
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
    query = query.order_by(AgentMemory.updated_at.desc()).limit(limit)

    result = await db.execute(query)
    items = [_memory_to_dict(r) for r in result.scalars().all()]

    return items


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

    content_changed = bool(content and content != m.content)
    if content_changed:
        await db.execute(delete(MemoryEmbedding).where(MemoryEmbedding.memory_id == m.id))
        m.content = content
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
