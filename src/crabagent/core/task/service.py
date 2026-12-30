"""Trusted work system: Task ↔ AgentRun orchestration service.

Central place for state transitions between persistent tasks and their
execution runs. API layers, agent tools and the scheduler should go
through this service instead of hand-rolling status updates.
"""

from __future__ import annotations

import asyncio
import datetime
import logging

from sqlalchemy import select, update
from sqlalchemy.ext.asyncio import AsyncSession

from crabagent.core.database import AgentRun, Task, TaskEventLog
from crabagent.core.task.events import broadcast_task_event
from crabagent.core.task.status import CLOSED_TASK_STATUSES, TaskStatus
from crabagent.core.task.store import get_task as _get_task


async def record_task_event(
    db: AsyncSession,
    user_id: int,
    task_id: int,
    event_type: str,
    title: str,
    detail: str = "",
    run_id: int | None = None,
    data: dict | None = None,
) -> None:
    """Append a user-readable milestone to the task timeline (design 2.7)."""
    db.add(
        TaskEventLog(
            user_id=user_id,
            task_id=task_id,
            run_id=run_id,
            event_type=event_type,
            title=title[:500],
            detail=detail,
            data=data,
        )
    )
    await db.commit()


logger = logging.getLogger(__name__)

# AgentRun terminal statuses recognized by this service
RUN_STATUS_COMPLETED = "completed"
RUN_STATUS_FAILED = "failed"
RUN_STATUS_CANCELLED = "cancelled"
RUN_STATUS_INTERRUPTED = "interrupted"


async def start_agent_run(
    db: AsyncSession,
    task_id: int,
    user_id: int,
    agent_name: str = "main",
    session_id: str = "",
    model: str = "",
    workspace: str = "",
    phase: str = "",
    task_summary: str = "",
) -> tuple[dict, int]:
    """Mark a task as in_progress and create a linked AgentRun.

    Returns (updated task dict, run_id). Raises LookupError when the task
    does not exist for this user.
    """
    task = await _get_task(db, task_id, user_id)
    if not task:
        raise LookupError(f"Task {task_id} not found")
    if workspace and task["workspace"] and workspace != task["workspace"]:
        raise ValueError("Task belongs to another workspace")
    if workspace and not task["workspace"] and task["source_session"] != session_id:
        raise ValueError("Cannot infer workspace from another session")

    run = AgentRun(
        user_id=user_id,
        agent_name=agent_name,
        model=model,
        session_id=session_id,
        task_summary=(task_summary or task["title"])[:200],
        task_id=task_id,
        workspace=workspace or task.get("workspace", ""),
        phase=phase[:200],
        status="running",
        started_at=datetime.datetime.now().timestamp(),
    )
    db.add(run)
    await db.flush()

    now = datetime.datetime.now()
    values = {
        "status": TaskStatus.IN_PROGRESS.value,
        "active_run_id": run.id,
        "last_run_id": run.id,
        "completed_at": None,
        "result_summary": "",
        "verification_status": "unverified",
        "warning_summary": "",
        "updated_at": now,
    }
    if not task.get("started_at"):
        values["started_at"] = now
    # Claim in the same transaction as the run insert. A losing contender
    # must not leave a running orphan behind.
    claim = await db.execute(
        update(Task)
        .where(
            Task.id == task_id,
            Task.user_id == user_id,
            Task.active_run_id.is_(None),
            Task.status == task["status"],
            Task.updated_at == datetime.datetime.fromisoformat(task["updated_at"]),
        )
        .values(**values)
    )
    if claim.rowcount != 1:
        await db.rollback()
        raise ValueError("Task is already running or changed; refresh before retrying")
    await db.commit()
    await db.refresh(run)

    updated = await _get_task(db, task_id, user_id)
    assert updated is not None
    broadcast_task_event("task_updated", {"task_id": task_id, "status": updated["status"], "run_id": run.id})
    return updated, run.id


def _card_summary(text: str) -> str:
    """Keep the event bounded without leaving a partial table row in the card."""
    if len(text) <= 4000:
        return text
    excerpt = text[:3950]
    boundary = excerpt.rfind("\n")
    if boundary > 0:
        excerpt = excerpt[:boundary]
    return excerpt.rstrip() + "\n\n… 摘要已截短，请查看对话原文。"


async def owns_active_run(db: AsyncSession, task_id: int, user_id: int, run_id: int) -> bool:
    """Conditional write lock, including SQLite; caller owns the transaction."""
    result = await db.execute(
        update(Task)
        .where(Task.id == task_id, Task.user_id == user_id, Task.active_run_id == run_id)
        .values(active_run_id=run_id, updated_at=Task.updated_at)
    )
    return result.rowcount == 1


async def finish_agent_run(
    db: AsyncSession,
    run_id: int,
    user_id: int,
    run_status: str,
    result_summary: str = "",
    error: str = "",
    tokens_used: int = 0,
    iterations: int = 0,
) -> dict | None:
    """Finalize a run and propagate the outcome to its task.

    Phase 1 mapping (until the Phase 3 completion service lands):

    - completed → done (record result_summary)
    - failed    → failed
    - cancelled → cancelled (skipped when the task already reached a
      better terminal state such as done)
    - interrupted → partial when there is a usable result_summary,
      otherwise failed

    Returns the updated task dict, or None when the run/task is missing.
    """
    result = await db.execute(select(AgentRun).where(AgentRun.id == run_id, AgentRun.user_id == user_id))
    run = result.scalar_one_or_none()
    if not run or not run.task_id:
        return None

    task = await _get_task(db, run.task_id, user_id)
    if not task:
        return None

    # Acquire the task write fence before mutating either the run or checks.
    # No intermediate commit is allowed before the verdict is persisted.
    if run.status != "running":
        return task
    if not await owns_active_run(db, run.task_id, user_id, run_id):
        # Retire orphaned runs without changing the new owner or its results.
        await db.execute(
            update(AgentRun)
            .where(AgentRun.id == run_id, AgentRun.user_id == user_id, AgentRun.status == "running")
            .values(
                status=RUN_STATUS_INTERRUPTED,
                finished_at=datetime.datetime.now().timestamp(),
                interrupted_reason="任务已由其他运行接管",
            )
        )
        await db.commit()
        return await _get_task(db, run.task_id, user_id)
    await db.refresh(run)
    if run.status != "running":
        return await _get_task(db, run.task_id, user_id)
    task = await _get_task(db, run.task_id, user_id)
    now = datetime.datetime.now()
    run.status = run_status
    run.finished_at = now.timestamp()
    run.elapsed = max(0.0, now.timestamp() - (run.started_at or now.timestamp()))
    run.tokens_used = tokens_used
    run.iterations = iterations
    if result_summary:
        run.result_summary = result_summary[:1000]
    if error:
        run.error = error[:500]

    task_values: dict = {"active_run_id": None, "updated_at": now}

    # An explicit stop/wait during this turn takes precedence over prose.
    if task["status"] not in (TaskStatus.IN_PROGRESS.value, TaskStatus.DONE.value):
        await db.execute(
            update(Task)
            .where(Task.id == run.task_id, Task.user_id == user_id, Task.active_run_id == run_id)
            .values(active_run_id=None, updated_at=now)
        )
        await db.commit()
        return await _get_task(db, run.task_id, user_id)

    if run_status == RUN_STATUS_COMPLETED:
        # Trusted completion: verify artifacts + checks, then judge the
        # final task status (never trust "run ended" as "task done").
        task_row_result = await db.execute(select(Task).where(Task.id == run.task_id))
        task_row = task_row_result.scalar_one_or_none()
        if task_row:
            from crabagent.core.task.completion import applicable_checks, judge_task, refresh_auto_checks

            await refresh_auto_checks(
                db, run.task_id, user_id, workspace=run.workspace or task_row.workspace, run_id=run_id, commit=False
            )
            task_row.active_run_id = None
            task_row.updated_at = now
            summary_fresh = bool(result_summary.strip()) and result_summary != task_row.result_summary
            task_row.result_summary = result_summary if result_summary.strip() else ""
            await db.flush()
            verdict = await judge_task(db, run.task_id, user_id, run_id=run_id, commit=False)
            logger.info("Task %s completion verdict: %s", run.task_id, verdict)
            final_task = await _get_task(db, run.task_id, user_id)

            # Duplicate-card guard: when this run changed nothing (the task
            # already sat in the same closed state before it started — e.g. a
            # follow-up Q&A run linked to a finished task), re-judging yields
            # an identical verdict. Broadcasting again would emit a second
            # identical result card for the same completion episode.
            if (
                task.get("status") == final_task["status"]
                and not summary_fresh
                and final_task["status"] in CLOSED_TASK_STATUSES
            ):
                await db.commit()
                return final_task

            # Rich card payload: available artifact names + required check counts.
            import os as _os

            from crabagent.core.database import TaskArtifact

            artifacts = (
                (
                    await db.execute(
                        select(TaskArtifact).where(
                            TaskArtifact.task_id == run.task_id,
                            TaskArtifact.run_id == run_id,
                            TaskArtifact.status == "available",
                        )
                    )
                )
                .scalars()
                .all()
            )
            artifact_files = [a.name or _os.path.basename(a.path) for a in artifacts if a.path]
            all_checks = await applicable_checks(db, run.task_id, run_id)
            required_checks = [c for c in all_checks if c.required]

            status_labels = {
                "done": "完成",
                "partial": "部分完成",
                "failed": "失败",
                "waiting_user": "等待用户",
            }
            await record_task_event(
                db,
                user_id,
                run.task_id,
                verdict["status"],
                f"任务{status_labels.get(verdict['status'], verdict['status'])}",
                detail=(final_task.get("result_summary") or final_task.get("warning_summary") or "")[:500],
                run_id=run_id,
                data={
                    "verification_status": verdict["verification_status"],
                    "artifacts": verdict["available_artifacts"],
                },
            )
            broadcast_task_event(
                "task_updated",
                {
                    "task_id": run.task_id,
                    "status": verdict["status"],
                    "run_id": run_id,
                    "session_id": run.session_id or "",
                    "verification_status": verdict["verification_status"],
                    "title": final_task["title"],
                    "result_summary": _card_summary(final_task.get("result_summary") or ""),
                    "warning_summary": (final_task.get("warning_summary") or "")[:300],
                    "files": artifact_files,
                    "checks": (
                        {
                            "passed": sum(1 for c in required_checks if c.status == "passed"),
                            "total": len(required_checks),
                        }
                        if required_checks
                        else None
                    ),
                },
            )
            return final_task
    elif run_status == RUN_STATUS_FAILED:
        task_values["status"] = TaskStatus.FAILED.value
        task_values["completed_at"] = now
        if error:
            task_values["warning_summary"] = error[:1000]
    elif run_status == RUN_STATUS_CANCELLED:
        if task["status"] not in (TaskStatus.DONE.value, TaskStatus.CANCELLED.value):
            task_values["status"] = TaskStatus.CANCELLED.value
    elif run_status == RUN_STATUS_INTERRUPTED:
        task_values["status"] = (
            TaskStatus.PARTIAL.value if (task.get("result_summary") or result_summary) else TaskStatus.FAILED.value
        )
        task_values["warning_summary"] = "执行被中断：" + (error or "进程退出")[:500]

    task_result = await db.execute(select(Task).where(Task.id == run.task_id))
    task_row = task_result.scalar_one_or_none()
    if task_row:
        for k, v in task_values.items():
            setattr(task_row, k, v)
    await db.flush()
    final_task = await _get_task(db, run.task_id, user_id)
    await db.commit()
    if final_task:
        # Same duplicate-card guard as the verdict path: skip the broadcast
        # when the run left an already-closed task unchanged.
        unchanged_closed = final_task["status"] == task.get("status") and final_task["status"] in CLOSED_TASK_STATUSES
        if not unchanged_closed:
            broadcast_task_event(
                "task_updated",
                {
                    "task_id": run.task_id,
                    "status": final_task["status"],
                    "run_id": run_id,
                    "session_id": run.session_id or final_task.get("source_session") or "",
                    "title": final_task["title"],
                    "result_summary": _card_summary(final_task.get("result_summary") or ""),
                    "warning_summary": (final_task.get("warning_summary") or "")[:300],
                    "verification_status": final_task.get("verification_status") or "unverified",
                },
            )
    return final_task


class TaskLifecycleLinker:
    """One execution unit, one task. A session is never proof of ownership."""

    def __init__(self, user_id: int, session_id: str, *, workspace: str = "") -> None:
        self.tool_lock = asyncio.Lock()
        self.workspace = workspace
        self.task_id: int | None = None
        self._user_id = user_id
        self._session_id = session_id
        self.run_ids: list[int] = []
        self._last_reply: str = ""
        self._reply_from_messages: str = ""
        self._tool_message_pending = False

    async def attach_handoff(self, db: AsyncSession, task_id: int, run_id: int) -> None:
        """Only trusted server handoffs supply the exact pre-created pair."""
        match = await db.scalar(
            select(Task.id)
            .join(AgentRun, AgentRun.task_id == Task.id)
            .where(
                Task.id == task_id,
                Task.user_id == self._user_id,
                Task.active_run_id == run_id,
                Task.source_session == self._session_id,
                Task.source.in_(("mobile", "link")),
                Task.workspace == self.workspace,
                AgentRun.user_id == self._user_id,
                AgentRun.id == run_id,
                AgentRun.status == "running",
                AgentRun.session_id == self._session_id,
                AgentRun.workspace == self.workspace,
            )
        )
        if match is None or self.run_ids:
            raise ValueError("Invalid or stale handoff")
        self.task_id = task_id
        self.run_ids.append(run_id)

    async def _start_linked_run(self, task_id: int, title: str = "") -> None:
        from crabagent.core.database import async_session_factory

        async with async_session_factory() as db:
            _, task_run_id = await start_agent_run(
                db,
                task_id,
                self._user_id,
                agent_name="main",
                session_id=self._session_id,
                task_summary=title,
                **({"workspace": self.workspace} if self.workspace else {}),
            )
        self.run_ids.append(task_run_id)

    async def handle_event(self, event, link_run=None, unlink_run=None) -> None:
        from crabagent.core.event import EventType

        if event.type == EventType.TEXT_DONE:
            # TEXT_DONE is a fallback for producers without persisted messages.
            # Tool-declaring messages are followed by TEXT_DONE in the native loop;
            # that text is progress, not a final result.
            if not self._reply_from_messages and not self._tool_message_pending:
                text = event.data.get("text")
                if isinstance(text, str) and text:
                    self._last_reply = "\n\n".join(filter(None, (self._last_reply, text)))

        elif event.type in (EventType.TOOL_CALL, EventType.TOOL_RESULT):
            # Everything before a tool invocation is intermediate progress.
            self._last_reply = ""
            self._reply_from_messages = ""
            self._tool_message_pending = False

        elif event.type == EventType.MESSAGE_CREATED:
            msg = event.data.get("message") or {}
            if isinstance(msg, dict) and msg.get("role") == "assistant":
                if msg.get("tool_calls"):
                    self._last_reply = ""
                    self._reply_from_messages = ""
                    self._tool_message_pending = True
                else:
                    self._tool_message_pending = False
                    content = msg.get("content")
                    if isinstance(content, str) and content:
                        self._reply_from_messages = "\n\n".join(filter(None, (self._reply_from_messages, content)))
                        self._last_reply = self._reply_from_messages
                    elif not self._reply_from_messages:
                        self._last_reply = ""

        elif event.type == EventType.AGENT_START:
            self._last_reply = ""
            self._reply_from_messages = ""
            self._tool_message_pending = False
            # Never infer ownership from other tasks in this conversation.
        elif event.type == EventType.TASK_CREATED or (
            event.type == EventType.TASK_UPDATED and event.data.get("status") == TaskStatus.IN_PROGRESS.value
        ):
            task_id = int(event.data.get("task_id") or 0)
            if (
                not task_id
                or self.task_id is not None
                or self.run_ids
                or event.data.get("run_id")
                or event.data.get("execute_now") is False
            ):
                return
            # Reserve before the first await: task tools may emit concurrently.
            self.task_id = task_id
            try:
                await self._start_linked_run(task_id, str(event.data.get("title") or ""))
                if link_run:
                    link_run(self.run_ids[-1])
            except Exception:
                if not self.run_ids:
                    self.task_id = None
                logger.exception("Task binding failed for %s", task_id)

        elif self.run_ids and event.type in (
            EventType.AGENT_END,
            EventType.AGENT_ERROR,
            EventType.BUDGET_EXHAUSTED,
        ):
            run_ids = self.run_ids[:]
            self.run_ids.clear()
            for run_id in run_ids:
                if unlink_run:
                    unlink_run(run_id)
            if event.type == EventType.AGENT_END:
                cancelled = bool(event.data.get("cancelled"))
                run_status = RUN_STATUS_CANCELLED if cancelled else RUN_STATUS_COMPLETED
                err = "user stopped the session" if cancelled else ""
                # Never consult conversation history here: the latest stored
                # assistant row may belong to an earlier turn.
                summary = "" if cancelled else self._last_reply
            elif event.type == EventType.AGENT_ERROR:
                run_status, summary, err = "failed", "", str(event.data.get("error", ""))
            else:  # BUDGET_EXHAUSTED
                run_status = "interrupted"
                summary = ""
                err = "budget exhausted: " + str(event.data.get("reason", ""))
            try:
                from crabagent.core.database import async_session_factory

                async with async_session_factory() as db:
                    for run_id in run_ids:
                        await finish_agent_run(
                            db,
                            run_id=run_id,
                            user_id=self._user_id,
                            run_status=run_status,
                            result_summary=_card_summary(summary),
                            error=err[:500],
                        )
            except Exception:
                logger.warning("task lifecycle finish failed (non-fatal)", exc_info=True)
            self._last_reply = ""
            self._reply_from_messages = ""
            self._tool_message_pending = False


async def cancel_task(
    db: AsyncSession,
    task_id: int,
    user_id: int,
    reason: str = "",
) -> dict | None:
    """Cancel a task; its active run (if any) is finalized as cancelled."""
    task = await _get_task(db, task_id, user_id)
    if not task:
        return None

    active_run_id = task.get("active_run_id")
    if active_run_id:
        if not await owns_active_run(db, task_id, user_id, active_run_id):
            return await _get_task(db, task_id, user_id)
        result = await db.execute(
            select(AgentRun).where(
                AgentRun.id == active_run_id, AgentRun.task_id == task_id, AgentRun.user_id == user_id
            )
        )
        run = result.scalar_one_or_none()
        if run and run.status == "running":
            now = datetime.datetime.now()
            run.status = RUN_STATUS_CANCELLED
            run.finished_at = now.timestamp()
            run.interrupted_reason = reason[:500] or "user cancelled"

    cancelled = await db.execute(
        update(Task)
        .where(
            Task.id == task_id,
            Task.user_id == user_id,
            Task.active_run_id == active_run_id,
            Task.status == task["status"],
        )
        .values(status=TaskStatus.CANCELLED.value, active_run_id=None, updated_at=datetime.datetime.now())
    )
    if not cancelled.rowcount:
        await db.rollback()
        return await _get_task(db, task_id, user_id)
    await db.commit()
    updated = await _get_task(db, task_id, user_id)
    if updated:
        await record_task_event(db, user_id, task_id, "cancelled", "任务已取消", detail=reason[:500])
        broadcast_task_event(
            "task_updated",
            {
                "task_id": task_id,
                "status": updated["status"],
                "title": updated["title"],
                "session_id": updated.get("source_session") or "",
            },
        )
    return updated


async def mark_result_viewed(db: AsyncSession, task_id: int, user_id: int) -> dict | None:
    """Record when the user actually opened the task's result."""
    result = await db.execute(select(Task).where(Task.id == task_id, Task.user_id == user_id))
    task = result.scalar_one_or_none()
    if not task:
        return None
    task.result_viewed_at = datetime.datetime.now()
    await db.commit()
    from crabagent.core.task.store import _task_to_dict

    return _task_to_dict(task)


async def list_task_events(db: AsyncSession, task_id: int, user_id: int, limit: int = 50) -> list[dict]:
    """User-readable task timeline, newest first."""
    result = await db.execute(
        select(TaskEventLog)
        .where(TaskEventLog.task_id == task_id, TaskEventLog.user_id == user_id)
        .order_by(TaskEventLog.id.desc())
        .limit(limit)
    )
    return [
        {
            "id": e.id,
            "event_type": e.event_type,
            "title": e.title,
            "detail": e.detail,
            "run_id": e.run_id,
            "created_at": e.created_at.isoformat() if e.created_at else None,
        }
        for e in result.scalars().all()
    ]


async def list_task_runs(db: AsyncSession, task_id: int, user_id: int) -> list[dict]:
    """List all runs belonging to a task, newest first."""
    result = await db.execute(
        select(AgentRun).where(AgentRun.task_id == task_id, AgentRun.user_id == user_id).order_by(AgentRun.id.desc())
    )
    from crabagent.core.database import _run_to_dict

    return [_run_to_dict(r) for r in result.scalars().all()]


async def fail_open_tasks_for_session(db, user_id: int, session_id: str, reason: str = "") -> int:
    """Mark still-open agent tasks of a session as failed.

    Called when an agent run dies without a terminal event (missing provider,
    crash before the first iteration). Returns the number of rows updated.
    """
    from crabagent.core.task.status import OPEN_TASK_STATUSES

    result = await db.execute(
        select(Task).where(
            Task.user_id == user_id,
            Task.source_session == session_id,
            Task.owner_type == "agent",
            Task.status.in_(list(OPEN_TASK_STATUSES)),
        )
    )
    rows = result.scalars().all()
    now = datetime.datetime.now()
    for row in rows:
        row.status = TaskStatus.FAILED.value
        row.active_run_id = None
        row.completed_at = now
        row.updated_at = now
        row.warning_summary = (reason or "Agent 未能启动或异常终止，任务未执行。")[:500]
    await db.commit()
    for row in rows:
        broadcast_task_event(
            "task_updated",
            {"task_id": row.id, "status": TaskStatus.FAILED.value, "run_id": None},
        )
    return len(rows)
