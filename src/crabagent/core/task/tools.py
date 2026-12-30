from __future__ import annotations

from functools import wraps


def _serialize_binding(handler):
    """Parallel task tools must check and assign this turn's owner in order."""

    @wraps(handler)
    async def call(*args, **kwargs):
        context = kwargs.get("context")
        binding = context.metadata.get("_task_binding") if context else None
        if binding is None:
            return await handler(*args, **kwargs)
        async with binding.tool_lock:
            return await handler(*args, **kwargs)

    return call


def register_task_tools(registry):
    @registry.register(
        name="task_add",
        description=(
            "Add a persistent cross-session work commitment. PROACTIVELY create a task "
            "(without being asked) whenever the work has a concrete deliverable, needs to "
            "wait for the user, runs in the background or across sessions, or the user "
            "explicitly asks to track it. Do not use this for short steps in the current "
            "execution (use todo_add) or for simple Q&A / one-off queries. "
            "Set execute_now=false for registration only, including future work. For an existing "
            "deliverable use task_update(status=in_progress) before execution, never for a progress query."
        ),
        parameters={
            "type": "object",
            "properties": {
                "execute_now": {
                    "type": "boolean",
                    "description": "Bind this turn to the deliverable. False for tracking only.",
                },
                "title": {"type": "string", "description": "Task title"},
                "description": {
                    "type": "string",
                    "description": "Optional detailed description",
                },
                "assignee": {
                    "type": "string",
                    "description": "Who is responsible (name or username)",
                },
                "deadline": {
                    "type": "string",
                    "description": "Deadline in YYYY-MM-DD or YYYY-MM-DD HH:MM format",
                },
                "project": {
                    "type": "string",
                    "description": "Associated project name",
                },
                "priority": {
                    "type": "string",
                    "enum": ["high", "medium", "low"],
                    "description": "Priority level",
                },
            },
            "required": ["title"],
        },
    )
    @_serialize_binding
    async def task_add(
        title: str,
        description: str = "",
        assignee: str = "",
        deadline: str = "",
        project: str = "",
        priority: str = "medium",
        context=None,
        execute_now: bool = True,
    ) -> str:
        import datetime

        from crabagent.core.database import async_session_factory
        from crabagent.core.task.store import add_task as _add

        deadline_dt = None
        if deadline:
            try:
                deadline_dt = datetime.datetime.strptime(deadline, "%Y-%m-%d")
            except ValueError:
                try:
                    deadline_dt = datetime.datetime.strptime(deadline, "%Y-%m-%d %H:%M")
                except ValueError:
                    pass

        user_id = 1
        source_session = ""
        if context:
            user_id = int(context.metadata.get("user_id", context.metadata.get("uid", 1)))
            source_session = str(context.metadata.get("session_id") or "")

        async with async_session_factory() as db:
            binding = context.metadata.get("_task_binding") if context else None
            if execute_now and binding and binding.task_id is not None:
                return f"当前交付已绑定任务 #{binding.task_id}，请复用该任务；其他事项仅可登记（execute_now=false）。"
            goal_id = context.metadata.get("goal_id") if context else None
            if goal_id is not None:
                from crabagent.core.goals.service import get_current_goal

                goal = await get_current_goal(db, source_session)
                if not goal or goal.user_id != user_id or goal.id != goal_id:
                    goal_id = None
            t = await _add(
                db,
                user_id=user_id,
                title=title,
                description=description,
                assignee=assignee,
                deadline=deadline_dt,
                source="agent",
                source_session=source_session,
                workspace=str(getattr(context, "workspace", "") or ""),
                goal_id=goal_id,
                project=project,
                priority=priority,
                owner_type="agent",
                owner_name=assignee or "CrabAgent",
            )

        # Trusted work system: notify listeners (chat card + global SSE).
        try:
            from crabagent.core.event import AgentEvent, EventType
            from crabagent.core.task.events import broadcast_task_event

            payload = {
                "task_id": t["id"],
                "title": title,
                "deadline": deadline or "",
                "project": project,
                "session_id": source_session,
                "execute_now": execute_now,
            }
            broadcast_task_event("task_created", payload)
            if context is not None and getattr(context, "event_bus", None) is not None:
                await context.event_bus.emit(AgentEvent(type=EventType.TASK_CREATED, data=payload))
        except Exception:
            pass
        if execute_now and binding and (binding.task_id != t["id"] or not binding.run_ids):
            return f"任务 #{t['id']} 已登记，但未取得执行权，请刷新任务状态后再继续。"
        parts = [f"✅ Task created: **{title}** (id={t['id']})"]
        if assignee:
            parts.append(f"👤 {assignee}")
        if deadline:
            parts.append(f"📅 {deadline}")
        if project:
            parts.append(f"📁 {project}")
        if priority != "medium":
            parts.append(f"🏷️ {priority}")
        return " | ".join(parts)

    @registry.register(
        name="task_list",
        description=(
            "List persistent cross-session tasks. Use when the user asks 'what do I need to do', "
            "'show my tasks', 'what's pending', or 'show overdue tasks'. "
            "This lists tracked work commitments, not the current execution checklist (use todo_list for that). "
            "Supports filtering by status and project."
        ),
        parameters={
            "type": "object",
            "properties": {
                "status": {
                    "type": "string",
                    "enum": ["all", "pending", "done", "overdue"],
                    "description": "Filter: pending (default), all, done, or overdue",
                },
                "project": {
                    "type": "string",
                    "description": "Filter by project name",
                },
            },
        },
    )
    async def task_list(status: str = "pending", project: str = "", context=None) -> str:
        from crabagent.core.database import async_session_factory
        from crabagent.core.task.store import list_tasks as _list

        user_id = 1
        if context:
            user_id = int(context.metadata.get("user_id", context.metadata.get("uid", 1)))

        async with async_session_factory() as db:
            items = await _list(db, user_id, status, project)

        if not items:
            if project:
                return f"📋 No {status} tasks found for project **{project}**."
            return f"📋 No {status} tasks found."

        header = "📋 Tasks:\n"
        lines = []
        for t in items:
            mark = "✅" if t["status"] == "done" else "⬜"
            pri = {"high": "🔴", "medium": "🟡", "low": "🟢"}.get(t["priority"], "")
            deadline = ""
            if t["deadline"]:
                deadline = f" 📅{t['deadline'][:10]}"
            project_tag = f" [{t['project']}]" if t["project"] else ""
            lines.append(f"  {t['id']}. {mark} {pri} **{t['title']}**{project_tag}{deadline}")
            if t["assignee"]:
                lines.append(f"     👤 {t['assignee']}")
            if t["description"]:
                desc = t["description"][:80]
                lines.append(f"     {desc}{'…' if len(t['description']) > 80 else ''}")
        return header + "\n".join(lines)

    @registry.register(
        name="task_done",
        description=(
            "Mark a persistent task as completed. Use when the user says something is done, completed, or finished."
        ),
        parameters={
            "type": "object",
            "properties": {
                "id": {"type": "integer", "description": "The task ID"},
            },
            "required": ["id"],
        },
    )
    @_serialize_binding
    async def task_done(id: int, context=None) -> str:
        from crabagent.core.database import async_session_factory
        from crabagent.core.task.store import update_task as _update

        user_id = 1
        if context:
            user_id = int(context.metadata.get("user_id", context.metadata.get("uid", 1)))

        async with async_session_factory() as db:
            binding = context.metadata.get("_task_binding") if context else None
            if binding is not None:
                from crabagent.core.task.store import get_task

                target = await get_task(db, id, user_id)
                if binding.task_id == id and target and target["active_run_id"] not in binding.run_ids:
                    return "执行已失效，不能覆盖当前任务。"
                if target and target["active_run_id"]:
                    if target["active_run_id"] not in binding.run_ids:
                        return "任务正在其他运行中，不能代为完成。"
                    return f"✅ Completion request recorded for **{target['title']}** (id={id}). 等待本次运行验收。"
            t = await _update(db, id, user_id, status="done")
        if t:
            if t.get("active_run_id"):
                # Trusted completion: the task is still being executed in this
                # turn. A mid-work "done" must not show a premature unverified
                # card — the completion service verifies artifacts/checks and
                # judges the final status when the run ends.
                return (
                    f"✅ Completion request recorded for **{t['title']}** (id={id}). "
                    "The task will be verified and finally judged when this run ends — "
                    "finish all deliverables before ending your reply."
                )
            try:
                from crabagent.core.task.events import broadcast_task_event

                broadcast_task_event(
                    "task_updated",
                    {
                        "task_id": id,
                        "status": "done",
                        "title": t["title"],
                        "session_id": t.get("source_session") or "",
                        "result_summary": t.get("result_summary") or "",
                        "warning_summary": t.get("warning_summary") or "",
                        "verification_status": t.get("verification_status") or "unverified",
                    },
                )
            except Exception:
                pass
            return f"✅ Task **{t['title']}** (id={id}) marked as done."
        return f"❌ Task {id} not found."

    @registry.register(
        name="task_update",
        description=(
            "Update a persistent task's fields. "
            "Use to change title, description, assignee, deadline, priority, status, or project. "
            "When the user requests a revision to a deliverable from an existing completed task, "
            "reuse that task and set it to in_progress before editing; do not create a duplicate task. "
            "Statuses: pending (not started), in_progress (working), waiting_user (needs the user), "
            "done (finished), partial (usable result but incomplete), failed (no usable result), cancelled."
        ),
        parameters={
            "type": "object",
            "properties": {
                "id": {"type": "integer", "description": "The task ID"},
                "title": {"type": "string", "description": "New title"},
                "description": {"type": "string", "description": "New description"},
                "assignee": {"type": "string", "description": "New assignee"},
                "deadline": {
                    "type": "string",
                    "description": "New deadline in YYYY-MM-DD format",
                },
                "status": {
                    "type": "string",
                    "enum": ["pending", "in_progress", "waiting_user", "done", "partial", "failed", "cancelled"],
                    "description": "New status",
                },
                "priority": {
                    "type": "string",
                    "enum": ["high", "medium", "low"],
                    "description": "New priority",
                },
                "project": {"type": "string", "description": "New project"},
            },
            "required": ["id"],
        },
    )
    @_serialize_binding
    async def task_update(
        id: int,
        title: str = "",
        description: str = "",
        assignee: str = "",
        deadline: str = "",
        status: str = "",
        priority: str = "",
        project: str = "",
        context=None,
    ) -> str:
        import datetime

        from crabagent.core.database import async_session_factory
        from crabagent.core.task.store import update_task as _update

        user_id = 1
        if context:
            user_id = int(context.metadata.get("user_id", context.metadata.get("uid", 1)))

        kwargs = {}
        if title:
            kwargs["title"] = title
        if description:
            kwargs["description"] = description
        if assignee:
            kwargs["assignee"] = assignee
        if deadline:
            for fmt in ("%Y-%m-%d %H:%M", "%Y-%m-%dT%H:%M", "%Y-%m-%d"):
                try:
                    kwargs["deadline"] = datetime.datetime.strptime(deadline[:16], fmt)
                    break
                except ValueError:
                    continue
        if status:
            kwargs["status"] = status
        if priority:
            kwargs["priority"] = priority
        if project:
            kwargs["project"] = project

        async with async_session_factory() as db:
            binding = context.metadata.get("_task_binding") if context else None
            if status and context:
                if binding is not None:
                    from crabagent.core.task.store import get_task

                    existing = await get_task(db, id, user_id)
                    if binding.task_id == id and existing and existing["active_run_id"] not in binding.run_ids:
                        return "执行已失效，不能覆盖当前任务。"
                    if existing and existing["active_run_id"] and existing["active_run_id"] not in binding.run_ids:
                        return "任务正在其他运行中，不能替换其状态。"
                    if existing and existing["active_run_id"] and status == "done":
                        kwargs.pop("status")
                        if not kwargs:
                            return "✅ 已记录完成请求，等待本次运行验收。"
                    if (
                        status == "in_progress"
                        and existing
                        and (
                            binding.task_id not in (None, id)
                            or (existing["workspace"] and existing["workspace"] != binding.workspace)
                            or (
                                not existing["workspace"]
                                and existing["source_session"] != context.metadata.get("session_id")
                            )
                        )
                    ):
                        return "无法接续：请检查当前工作区、执行中的任务和目标任务。"
            t = await _update(db, id, user_id, **kwargs)
        if t:
            if kwargs.get("status"):
                if t.get("active_run_id") and kwargs["status"] == "done":
                    # Mid-run terminal status: defer card/judgment to run end
                    # (the completion service verifies and broadcasts then).
                    changed = ", ".join(kwargs.keys())
                    return (
                        f"✅ Task **{t['title']}** (id={id}) updated: {changed}. "
                        "Status will be re-verified and finally judged when this run ends."
                    )
                try:
                    from crabagent.core.event import AgentEvent, EventType
                    from crabagent.core.task.events import broadcast_task_event

                    payload = {
                        "task_id": id,
                        "status": kwargs["status"],
                        "title": t["title"],
                        "session_id": t.get("source_session") or "",
                        "result_summary": t.get("result_summary") or "",
                        "warning_summary": t.get("warning_summary") or "",
                        "verification_status": t.get("verification_status") or "unverified",
                    }
                    broadcast_task_event("task_updated", payload)
                    if context is not None and getattr(context, "event_bus", None) is not None:
                        await context.event_bus.emit(AgentEvent(type=EventType.TASK_UPDATED, data=payload))
                except Exception:
                    pass
            if status == "in_progress" and binding and (binding.task_id != id or not binding.run_ids):
                return f"任务 #{id} 状态已更新，但未取得执行权，请刷新后再继续。"
            changed = ", ".join(kwargs.keys())
            return f"✅ Task **{t['title']}** (id={id}) updated: {changed}."
        return f"❌ Task {id} not found."

    @registry.register(
        name="task_delete",
        description="Delete a persistent task. Use when the user wants to remove or discard a task.",
        parameters={
            "type": "object",
            "properties": {
                "id": {"type": "integer", "description": "The task ID"},
            },
            "required": ["id"],
        },
    )
    async def task_delete(id: int, context=None) -> str:
        from crabagent.core.database import async_session_factory
        from crabagent.core.task.store import delete_task as _delete

        user_id = 1
        if context:
            user_id = int(context.metadata.get("user_id", context.metadata.get("uid", 1)))

        async with async_session_factory() as db:
            ok = await _delete(db, id, user_id)
        return f"🗑️ Task {id} deleted." if ok else f"❌ Task {id} not found."
