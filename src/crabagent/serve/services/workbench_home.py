"""Read-only built-in daily workspace. Never dispatch model-provided tool names."""

import logging
from datetime import datetime, timedelta
from uuid import uuid4

from fastapi import HTTPException
from sqlalchemy import func, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from crabagent.core.database import CalendarEvent, Conversation, Task, Todo, WorkbenchApp, WorkbenchSnapshot
from crabagent.core.task.status import OPEN_TASK_STATUSES
from crabagent.serve.services.workbench import output

HOME = {"kind": "daily", "title": "我的智能工作首页", "refreshSeconds": 300, "sources": ["calendar", "tasks", "todos"]}
LIMIT = 12
logger = logging.getLogger(__name__)


async def create_home(db: AsyncSession, uid: int):
    candidates = await db.scalars(
        select(WorkbenchApp)
        .join(WorkbenchSnapshot, WorkbenchSnapshot.app_id == WorkbenchApp.id)
        .where(WorkbenchApp.user_id == uid, WorkbenchSnapshot.user_id == uid)
    )
    for existing in candidates:
        if existing.data.get("kind") == "daily":
            return output(existing)
    return await create_live(db, uid, HOME.copy())


async def create_live(db: AsyncSession, uid: int, config: dict):
    row = WorkbenchApp(id=uuid4().hex, user_id=uid, revision=1, data=config)
    db.add(row)
    db.add(WorkbenchSnapshot(app_id=row.id, user_id=uid, version=0, data={}))
    await db.commit()
    return output(row)


async def update_live(
    db: AsyncSession,
    uid: int,
    app_id: str,
    revision: int,
    config: dict,
    reset_snapshot: bool = False,
) -> dict:
    result = await db.execute(
        update(WorkbenchApp)
        .where(
            WorkbenchApp.id == app_id,
            WorkbenchApp.user_id == uid,
            WorkbenchApp.revision == revision,
        )
        .execution_options(synchronize_session=False)
        .values(data=config, revision=WorkbenchApp.revision + 1)
    )
    if result.rowcount != 1:
        exists = await db.scalar(select(WorkbenchApp.id).where(WorkbenchApp.id == app_id, WorkbenchApp.user_id == uid))
        await db.rollback()
        raise HTTPException(
            status_code=409 if exists else 404,
            detail="Revision conflict" if exists else "Application not found",
        )
    if reset_snapshot:
        await db.execute(
            update(WorkbenchSnapshot)
            .where(WorkbenchSnapshot.app_id == app_id, WorkbenchSnapshot.user_id == uid)
            .execution_options(synchronize_session=False)
            .values(version=0, data={}, checked_at=datetime(1970, 1, 1))
        )
    await db.commit()
    return {"id": app_id, "revision": revision + 1, **config}


async def collect(db: AsyncSession, uid: int, now: datetime, limit: int = LIMIT):
    start = now.replace(hour=0, minute=0, second=0, microsecond=0)
    end = start + timedelta(days=1)
    tasks = select(Task.title, Task.deadline, Task.priority, Task.status).where(
        Task.user_id == uid, Task.status.in_(OPEN_TASK_STATUSES)
    )
    events = select(CalendarEvent.title, CalendarEvent.start_time, CalendarEvent.end_time, CalendarEvent.all_day).where(
        CalendarEvent.user_id == uid,
        CalendarEvent.start_time < end,
        (CalendarEvent.start_time >= start) | (CalendarEvent.end_time > start),
    )
    todos = (
        select(Todo.task)
        .join(Conversation, Conversation.session_id == Todo.session_id)
        .where(Conversation.user_id == uid, Todo.done.is_(False))
    )

    async def count(stmt):
        return await db.scalar(select(func.count()).select_from(stmt.subquery()))

    def stamp(t):
        return t.strftime("%Y-%m-%d %H:%M") if t else None

    return {
        "day": start.date().isoformat(),
        "limit": limit,
        "counts": {
            "tasks": await count(tasks),
            "overdue": await count(tasks.where(Task.deadline < now)),
            "events": await count(events),
            "todos": await count(todos),
        },
        "tasks": [
            {
                "title": t.title[:160],
                "due": stamp(t.deadline),
                "overdue": bool(t.deadline and t.deadline < now),
                "priority": t.priority,
                "status": t.status,
            }
            for t in await db.execute(tasks.order_by(Task.deadline.asc().nulls_last(), Task.id.desc()).limit(limit))
        ],
        "events": [
            {"title": e.title[:160], "start": stamp(e.start_time), "end": stamp(e.end_time), "allDay": e.all_day}
            for e in await db.execute(events.order_by(CalendarEvent.start_time, CalendarEvent.id).limit(limit))
        ],
        "todos": [text[:160] for text in await db.scalars(todos.order_by(Todo.id.desc()).limit(limit))],
    }


async def cached(db: AsyncSession, uid: int, app_id: str):
    row = await db.scalar(
        select(WorkbenchSnapshot).where(WorkbenchSnapshot.app_id == app_id, WorkbenchSnapshot.user_id == uid)
    )
    if row is None:
        raise HTTPException(404, "工作首页不存在")
    return {"dataRevision": row.version, **row.data}


async def refresh(db: AsyncSession, uid: int, app_id: str, fetch=None, *, max_age: int | None = None):
    row = await db.scalar(
        select(WorkbenchSnapshot).where(WorkbenchSnapshot.app_id == app_id, WorkbenchSnapshot.user_id == uid)
    )
    if row is None:
        raise HTTPException(404, "工作首页不存在")
    previous = {"dataRevision": row.version, **row.data}
    now = datetime.now()
    if (
        max_age is not None
        and row.version > 0
        and isinstance(row.data.get("content"), dict)
        and row.checked_at is not None
        and (now - row.checked_at).total_seconds() < max_age
    ):
        return {**previous, "cached": True}
    try:
        content = await (fetch or collect)(db, uid, now)
        version = previous["dataRevision"] + int(previous.get("content") != content)
        data = {"content": content, "updatedAt": now.astimezone().isoformat(timespec="microseconds")}
        # A slower poll must not overwrite a newer snapshot from another tab.
        result = await db.execute(
            update(WorkbenchSnapshot)
            .where(
                WorkbenchSnapshot.app_id == app_id,
                WorkbenchSnapshot.user_id == uid,
                WorkbenchSnapshot.version == previous["dataRevision"],
                WorkbenchSnapshot.checked_at < now,
            )
            .values(data=data, version=version, checked_at=now)
        )
        await db.commit()
        if not result.rowcount:
            db.expire_all()
            return await cached(db, uid, app_id)
        return {"dataRevision": version, **data}
    except Exception:
        await db.rollback()
        logger.exception("Daily workspace refresh failed")
        if not previous["dataRevision"]:
            raise HTTPException(503, "暂时无法读取工作数据，请重试") from None
        return {**previous, "stale": True}
