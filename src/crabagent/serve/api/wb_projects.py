"""Interactive tasks are queried separately; never add descriptions to AI snapshots."""

from datetime import datetime
from typing import Literal

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import Field
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from crabagent.core.database import Task, User, WorkbenchApp, get_db
from crabagent.core.task import store
from crabagent.core.task.status import OPEN_TASK_STATUSES, TASK_STATUS_VALUES
from crabagent.serve.deps import get_current_user
from crabagent.serve.services.workbench_sources import Strict

router = APIRouter(prefix="/{app_id}/projects")


async def owner(app_id: str, user: User = Depends(get_current_user), db: AsyncSession = Depends(get_db)):
    app = await db.get(WorkbenchApp, app_id)
    if (
        not app
        or app.user_id != user.id
        or app.data.get("kind") != "live"
        or not any(b.get("kind") == "projects" and b.get("source") == "tasks" for b in app.data.get("bindings", []))
    ):
        raise HTTPException(404, "项目任务组件不存在")
    return user.id


@router.get("")
async def overview(
    project: str | None = None,
    status: str = "open",
    priority: str = "",
    q: str = Query("", max_length=200),
    page: int = Query(1, ge=1, le=1000000),
    uid: int = Depends(owner),
    db: AsyncSession = Depends(get_db),
):
    now = datetime.now()
    visible = Task.user_id == uid
    projects = await db.execute(
        select(Task.project, func.count()).where(visible).group_by(Task.project).order_by(Task.project)
    )
    terms = [visible]
    if project is not None:
        terms.append(Task.project == project)
    if priority:
        terms.append(Task.priority == priority)
    if q.strip():
        terms.append(
            Task.title.icontains(q.strip(), autoescape=True) | Task.assignee.icontains(q.strip(), autoescape=True)
        )
    opened = Task.status.in_(OPEN_TASK_STATUSES)
    late = opened & (Task.deadline < now)
    counts = (
        await db.execute(
            select(
                func.count(),
                func.count().filter(opened),
                func.count().filter(late),
                func.count().filter(Task.status == "done"),
            ).where(*terms)
        )
    ).one()
    if status == "open":
        terms.append(opened)
    elif status == "overdue":
        terms.append(late)
    elif status in TASK_STATUS_VALUES:
        terms.append(Task.status == status)
    elif status != "all":
        raise HTTPException(422, "未知任务状态")
    total = await db.scalar(select(func.count()).select_from(Task).where(*terms))
    size = 10
    page = min(page, max(1, (total + size - 1) // size))
    rows = await db.execute(
        select(
            Task.id,
            Task.title,
            Task.priority,
            Task.status,
            Task.assignee,
            Task.project,
            Task.deadline,
            late.label("overdue"),
        )
        .where(*terms)
        .order_by(late.desc().nulls_last(), Task.deadline.asc().nulls_last(), Task.id.desc())
        .offset((page - 1) * size)
        .limit(size)
    )
    return {
        "projects": [{"name": name, "count": n} for name, n in projects],
        "counts": dict(zip(("all", "open", "overdue", "done"), counts)),
        "total": total,
        "page": page,
        "size": size,
        "rows": [dict(r) for r in rows.mappings()],
    }


class Progress(Strict):
    status: Literal["pending", "in_progress", "done"]
    version: str = Field(min_length=1, max_length=40)


@router.patch("/{task_id}")
async def progress(task_id: int, change: Progress, uid: int = Depends(owner), db: AsyncSession = Depends(get_db)):
    task = await db.get(Task, task_id)
    if not task or task.user_id != uid:
        raise HTTPException(404, "任务不存在")
    if task.owner_type != "human" or task.active_run_id is not None or task.status not in OPEN_TASK_STATUSES:
        raise HTTPException(409, "仅可更新未关闭且未由智能体执行的人工任务")
    if change.version != task.updated_at.isoformat() or not await store.update_task(
        db, task_id, uid, status=change.status, expected_updated_at=task.updated_at
    ):
        raise HTTPException(409, "任务已变化，请重新打开详情")
    return {"ok": True}
