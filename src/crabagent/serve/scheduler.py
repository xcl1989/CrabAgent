from __future__ import annotations

import asyncio
import datetime
import logging
import os
import time as _time_module
import traceback
from pathlib import Path

from apscheduler.schedulers.asyncio import AsyncIOScheduler
from apscheduler.triggers.cron import CronTrigger
from sqlalchemy import select

from crabagent.core.database import ScheduledTask, async_session_factory

logger = logging.getLogger(__name__)

_scheduler: SchedulerService | None = None


def get_scheduler() -> SchedulerService:
    global _scheduler
    if _scheduler is None:
        _scheduler = SchedulerService()
    return _scheduler


class SchedulerService:
    _EMAIL_POLL_JOB_ID = "email_poll"

    def __init__(self):
        self._scheduler = AsyncIOScheduler()
        self._job_ids: dict[int, str] = {}
        self._global_event_queues: dict | None = None
        self._email_polling_users: dict[int, int] = {}  # user_id -> interval_seconds
        self._processed_message_ids: set[str] = set()  # dedup across poll cycles
        self._poll_failures: dict[int, int] = {}  # user_id -> consecutive failure count
        self._wechat_loop = None  # WeChatMessageLoop instance (if running)
        self._own_pid: int = os.getpid()

    def set_global_event_queues(self, queues: dict) -> None:
        """Inject reference to the app's global SSE event queues for Web notifications."""
        self._global_event_queues = queues

    async def _acquire_process_lock(self, lock_name: str, ttl_seconds: int = 60) -> bool:
        """Try to acquire a cross-process lock via the shared database.

        Prevents duplicate execution when multiple CrabAgent server
        instances (e.g. desktop app + CLI server) share the same DB.

        Uses an atomic INSERT … ON CONFLICT to avoid race conditions.

        Returns True if the lock was acquired (or already held by
        this process), False if another live process holds it.
        """
        from sqlalchemy import text

        from crabagent.core.database import async_session_factory

        now = _time_module.time()
        key = f"_lock:{lock_name}"
        pid_prefix = f"{self._own_pid}:%"
        expiry = now - ttl_seconds
        value = f"{self._own_pid}:{now}"

        try:
            async with async_session_factory() as db:
                # Atomic upsert: only overwrite if WE hold the lock
                # or if the existing lock has expired.
                # app_settings.updated_at is NOT NULL — every raw write must set it.
                await db.execute(
                    text("""
                        INSERT INTO app_settings (key, value, updated_at)
                        VALUES (:key, :value, CURRENT_TIMESTAMP)
                        ON CONFLICT(key) DO UPDATE SET
                            value = :value2,
                            updated_at = CURRENT_TIMESTAMP
                        WHERE app_settings.value LIKE :pid_prefix
                           OR CAST(
                                SUBSTR(app_settings.value, INSTR(app_settings.value, ':') + 1)
                              AS REAL) < :expiry
                    """),
                    {
                        "key": key,
                        "value": value,
                        "value2": value,
                        "pid_prefix": pid_prefix,
                        "expiry": expiry,
                    },
                )
                await db.commit()

                # Verify we actually hold the lock
                result = await db.execute(
                    text("SELECT value FROM app_settings WHERE key = :key"),
                    {"key": key},
                )
                row = result.fetchone()
                if row and row[0] == value:
                    logger.debug("[Lock] Acquired '%s' for PID %d", lock_name, self._own_pid)
                    return True

                logger.debug(
                    "[Lock] '%s' held by another process, skipping",
                    lock_name,
                )
                return False
        except Exception as e:
            logger.warning("[Lock] Failed to acquire '%s': %s", lock_name, e)
            # On DB error, err on the side of allowing execution
            return True

    async def start(self):
        self._scheduler.start()
        tasks = await self._load_tasks()
        for task in tasks:
            await self.add_task(task)
        logger.info("Scheduler started with %d tasks", len(tasks))

        # Start email polling for all enabled configs
        await self.start_email_polling_all()

        # Start weekly memory quality decay job (Monday 03:00)
        self._start_memory_decay_job()

        # Start calendar jobs (iCal sync, morning brief, event reminders)
        self._start_calendar_jobs()

        # Start WeChat message loop if enabled and logged in
        await self.start_wechat_loop()

    async def shutdown(self):
        # Stop WeChat loop
        await self.stop_wechat_loop()
        self._scheduler.shutdown(wait=False)
        logger.info("Scheduler stopped")

    def start_workbench_refresh(self, app):
        from crabagent.serve.api.workbench import daily_job

        self._scheduler.add_job(
            daily_job, "cron", hour="8-23", minute="*/15", args=[app, self],
            id="workbench_daily", replace_existing=True, coalesce=True, max_instances=1,
        )

    async def _load_tasks(self) -> list[ScheduledTask]:
        async with async_session_factory() as db:
            result = await db.execute(select(ScheduledTask).where(ScheduledTask.enabled.is_(True)))
            return list(result.scalars().all())

    def _parse_cron(self, expression: str) -> CronTrigger:
        parts = expression.strip().split()
        if len(parts) != 5:
            raise ValueError(f"cron 表达式必须包含5个字段，当前: '{expression}'")
        return CronTrigger(
            minute=parts[0],
            hour=parts[1],
            day=parts[2],
            month=parts[3],
            day_of_week=parts[4],
            timezone=_get_local_tz(),
        )

    async def add_task(self, task: ScheduledTask) -> None:
        if not task.enabled:
            return
        self.remove_task(task.id)
        try:
            trigger = self._parse_cron(task.cron_expression)
        except Exception as e:
            logger.warning("Invalid cron for task #%d: %s", task.id, e)
            return
        job = self._scheduler.add_job(
            self._execute,
            trigger=trigger,
            args=[task.id],
            id=f"st_{task.id}",
            replace_existing=True,
        )
        self._job_ids[task.id] = job.id
        if job.next_run_time:
            next_run_naive = job.next_run_time.replace(tzinfo=None)
            async with async_session_factory() as db:
                result = await db.execute(select(ScheduledTask).where(ScheduledTask.id == task.id))
                t = result.scalar_one_or_none()
                if t:
                    t.next_run_at = next_run_naive
                    await db.commit()
        logger.info("Task #%d '%s' scheduled, next: %s", task.id, task.name, job.next_run_time)

    def remove_task(self, task_id: int) -> None:
        job_id = self._job_ids.pop(task_id, None)
        if job_id and self._scheduler.get_job(job_id):
            self._scheduler.remove_job(job_id)
            logger.info("Task #%d removed from scheduler", task_id)

    async def _execute(self, task_id: int):
        logger.info("[ST] _execute called, task_id=%d", task_id)

        async with async_session_factory() as db:
            result = await db.execute(select(ScheduledTask).where(ScheduledTask.id == task_id))
            task = result.scalar_one_or_none()
            if not task:
                logger.warning("[ST] Task #%d not found, skipping", task_id)
                return
            task_user_id = task.user_id
            task_name = task.name

        logger.info("[ST] Task #%d found: %s, user_id=%d", task_id, task_name, task_user_id)

        try:
            import asyncio

            logger.info("[ST] Task #%d: calling _run_agent", task_id)
            session_id = await asyncio.wait_for(self._run_agent(task), timeout=600)
            logger.info("[ST] Task #%d: _run_agent returned, session_id=%s", task_id, session_id)
        except TimeoutError:
            logger.error("[ST] Task #%d: _run_agent timed out (600s)", task_id)
        except Exception as e:
            logger.error("[ST] Task #%d: _run_agent failed: %s\n%s", task_id, e, traceback.format_exc())

        await self._refresh_next_run(task_id)

    async def _run_agent(self, task: ScheduledTask) -> str:
        from crabagent.core.agent.context import AgentContext
        from crabagent.core.agent.loop import run_agent
        from crabagent.core.agent.tools.registry import registry
        from crabagent.core.config import settings

        workspace = Path.cwd().resolve()
        default_model = settings.default_model
        # Check database settings override
        try:
            from sqlalchemy import select

            from crabagent.core.database import AppSetting, async_session_factory
            async with async_session_factory() as _sdb:
                _r = await _sdb.execute(select(AppSetting).where(AppSetting.key == "default_model"))
                _row = _r.scalar_one_or_none()
                if _row and _row.value:
                    default_model = _row.value
        except Exception:
            pass
        model = task.model or default_model
        system_prompt = f"你正在执行一个定时任务：{task.name}。请完成任务后输出简要的完成说明。工作目录: {workspace}"

        context = AgentContext(
            workspace=workspace,
            tool_registry=registry,
            max_iterations=settings.max_iterations,
            model=model or None,
            system_prompt=system_prompt,
        )

        from crabagent.core.agent.skill.loader import discover_skills, register_skill_tool

        skill_dirs = settings.skill_discovery_dirs()
        skills = discover_skills(skill_dirs)
        if skills:
            register_skill_tool(context.tool_registry, skills)

        from crabagent.core.molt.tools import register_molt_tools

        register_molt_tools(context.tool_registry)

        from crabagent.core.todo.tools import register_todo_tools

        register_todo_tools(context.tool_registry)

        from crabagent.core.task.tools import register_task_tools

        register_task_tools(context.tool_registry)

        from crabagent.core.meeting.tools import register_meeting_tools

        register_meeting_tools(context.tool_registry)

        from crabagent.core.mail.tools import register_mail_tools

        register_mail_tools(context.tool_registry)

        from crabagent.core.calendar.tools import register_calendar_tools

        register_calendar_tools(context.tool_registry)

        from crabagent.core.tool_loader import discover_and_register_tools

        discover_and_register_tools(context.tool_registry, workspace)

        try:
            from crabagent.core.mcp.client import MCPClientManager
            from crabagent.core.mcp.tools import register_mcp_tools

            mcp_manager = MCPClientManager()
            await mcp_manager.start_all()
            register_mcp_tools(context.tool_registry, mcp_manager)
            context.metadata["_mcp_manager"] = mcp_manager
        except Exception:
            pass

        # auto_approve_tools is no longer mutated globally.
        # The scheduler builds its own AgentContext without a confirm_callback,
        # so tools auto-execute.  Setting the global flag here was dangerous
        # because a CancelledError (BaseException, not caught by except Exception)
        # would leave it stuck at True forever, disabling confirmation cards in
        # the desktop UI.

        ctx_conv_id = _generate_session_id()
        context.metadata["session_id"] = ctx_conv_id
        context.metadata["branch_id"] = "main"

        conversation_id = await _create_conversation(task.user_id, task.name, str(workspace), model, ctx_conv_id)
        logger.info("[ST] conversation created, id=%d, session=%s", conversation_id, ctx_conv_id)
        context.metadata["_db_conversation_id"] = conversation_id

        from crabagent.serve.services.persistence import PersistenceListener

        persistence = PersistenceListener(conversation_id=conversation_id, branch_id="main")
        context.event_bus.subscribe(persistence.on_event)
        logger.info("[ST] PersistenceListener subscribed")

        from crabagent.serve.services.usage import UsagePersistenceListener

        usage = UsagePersistenceListener(context, task.user_id, ctx_conv_id)
        context.event_bus.subscribe(usage.on_event)

        from crabagent.core.agent.run_recorder import RunRecorder

        run_recorder = RunRecorder(user_id=task.user_id, session_id=ctx_conv_id, model=model)
        context.event_bus.subscribe(run_recorder.on_event)

        agent_error = None
        cancelled = False
        try:
            logger.info("[ST] calling run_agent, prompt=%.100s", task.prompt[:100])
            await run_agent(context, task.prompt)
            logger.info("[ST] run_agent finished, iterations=%d", context.iteration)
        except asyncio.CancelledError:
            # ``_execute`` wraps this coroutine in ``wait_for(timeout=600)``.
            # Mark the run cancelled so RunRecorder finalises its agent_runs
            # row instead of leaving a zombie ``running`` record behind.
            cancelled = True
            logger.warning("[ST] Task #%s run cancelled (timeout or shutdown)", task.id)
        except Exception as e:
            logger.error("[ST] run_agent error: %s", e)
            agent_error = e
        finally:
            # The chat entrypoint (prompt.py) emits AGENT_END after run_agent;
            # the scheduler path never did, so every scheduled run stayed
            # ``running`` in agent_runs until the next restart flagged it as
            # ``interrupted`` — surfacing as phantom "正在处理" items in the
            # attention summary. Emit the terminal event here so listeners
            # (RunRecorder, TaskLifecycleListener) can finalise the run.
            try:
                from crabagent.core.event import AgentEvent, EventType

                if agent_error is not None and not isinstance(agent_error, asyncio.CancelledError):
                    await context.event_bus.emit(
                        AgentEvent(type=EventType.AGENT_ERROR, data={"error": str(agent_error)[:500]})
                    )
                else:
                    await context.event_bus.emit(
                        AgentEvent(
                            type=EventType.AGENT_END,
                            data={
                                "tokens": context.accumulated_prompt + context.accumulated_completion,
                                "iterations": context.iteration,
                                "cancelled": cancelled,
                            },
                        )
                    )
            except Exception:
                logger.exception("[ST] failed to emit terminal agent event")
            await usage.flush()

        # Cancellation (600s timeout / shutdown) must still propagate to the
        # caller after the terminal event has been emitted, otherwise the
        # outer ``wait_for`` would treat the run as a normal return.
        if cancelled:
            raise asyncio.CancelledError

        await self._commit_task_status(task.id, ctx_conv_id, agent_error)

        if agent_error:
            try:
                await self._create_notification(
                    task.user_id, task.name,
                    f"执行失败: {str(agent_error)[:200]}", "",
                    category="scheduled_task",
                )
            except Exception:
                pass
        else:
            try:
                await self._create_notification(
                    task.user_id, task.name,
                    "任务执行完成", ctx_conv_id,
                    category="scheduled_task",
                )
            except Exception:
                pass

        browser_mgr = context.metadata.get("_browser_manager")
        if browser_mgr:
            try:
                await browser_mgr.close()
            except Exception:
                pass
        mcp_mgr = context.metadata.get("_mcp_manager")
        if mcp_mgr:
            try:
                import asyncio as _asyncio

                await _asyncio.wait_for(mcp_mgr.stop_all(), timeout=10)
            except Exception:
                pass
        # auto_approve_tools cleanup removed — see comment above.
        logger.info("[ST] cleanup done, returning session_id=%s", ctx_conv_id)

        return ctx_conv_id

    async def _commit_task_status(self, task_id: int, conversation_id: str, error: Exception | None):
        async with async_session_factory() as db:
            result = await db.execute(select(ScheduledTask).where(ScheduledTask.id == task_id))
            t = result.scalar_one_or_none()
            if not t:
                return
            if error:
                t.last_status = "error"
                t.last_error = str(error)[:500]
            else:
                t.last_status = "success"
                t.last_error = ""
            t.last_conversation_id = conversation_id
            t.last_run_at = utcnow()
            await db.commit()
            logger.info("[ST] Task #%d status committed: %s", task_id, t.last_status)

    async def _refresh_next_run(self, task_id: int):
        job_id = self._job_ids.get(task_id)
        if not job_id:
            return
        job = self._scheduler.get_job(job_id)
        if not job or not job.next_run_time:
            return
        next_run_naive = job.next_run_time.replace(tzinfo=None)
        async with async_session_factory() as db:
            result = await db.execute(select(ScheduledTask).where(ScheduledTask.id == task_id))
            t = result.scalar_one_or_none()
            if t:
                t.next_run_at = next_run_naive
                await db.commit()
        logger.info("[ST] Task #%d next_run_at refreshed to %s", task_id, next_run_naive)

    async def _create_notification(
        self,
        user_id: int,
        title: str,
        body: str,
        conversation_id: str,
        category: str = "",
    ):
        """Write a notification to DB and optionally push to WeChat.

        Args:
            category: "" (no WeChat push) | "scheduled_task" | "email" | "email_alert"
        """
        from crabagent.core.database import Notification

        logger.info(
            "[ST] _create_notification: user_id=%d, title=%s, conv=%s, cat=%s",
            user_id, title, conversation_id, category,
        )
        try:
            async with async_session_factory() as db:
                notif = Notification(
                    user_id=user_id,
                    title=title,
                    body=body,
                    conversation_id=conversation_id,
                )
                db.add(notif)
                await db.commit()
            logger.info("[ST] notification created successfully, id=%d", notif.id)
        except Exception as e:
            logger.error("[ST] _create_notification FAILED: %s", e, exc_info=True)

        # Push to WeChat if category is set
        if category:
            try:
                await self._push_to_wechat(category, title, body, conversation_id)
            except Exception as e:
                logger.warning("[Notify] WeChat push failed: category=%s, error=%s", category, e)
            # Parallel push channel (Bark/ntfy) — independent of WeChat login
            try:
                from crabagent.core.push import PushNotification

                push_text = body[:800]
                await PushNotification.send(f"🔔 {title}", push_text, category=category)
            except Exception as e:
                logger.warning("[Notify] Push channel failed: category=%s, error=%s", category, e)

    async def _push_to_wechat(
        self,
        category: str,
        title: str,
        body: str,
        conversation_id: str = "",
    ):
        """Check user config toggle, then push notification to WeChat.

        Also injects a context message into the WeChat conversation so
        the Agent can act on the notification (e.g. reply to an email).
        """
        from crabagent.core.wechat import WeChatNotification
        from crabagent.core.wechat.config import load_config

        cfg = await load_config()
        if not cfg.enabled or not cfg.bot_token:
            return

        # Check per-category toggle
        if category == "scheduled_task" and not cfg.notify_schedule_result:
            return
        if category == "email" and not cfg.notify_email_summary:
            return
        # "email_alert" has no toggle — always push if WeChat is logged in

        text = f"🔔 {title}"
        if body:
            text += f"\n\n{body[:800]}"

        success = await WeChatNotification.send(text)
        if success:
            logger.info("[Notify] WeChat push sent: category=%s, title=%s", category, title)
        else:
            logger.debug("[Notify] WeChat push skipped (not logged in or no target)")

        # Inject context message into WeChat conversation for Agent awareness
        if category == "email" and conversation_id:
            await self._inject_wechat_context(category, title, body, conversation_id)

    async def _inject_wechat_context(
        self,
        category: str,
        title: str,
        body: str,
        source_conversation_id: str,
    ):
        """Write a context message into the WeChat conversation.

        This ensures that when the user replies in WeChat (e.g. "回邮件"),
        the Agent has the email details in its conversation history.
        """
        from sqlalchemy import select

        from crabagent.core.database import Conversation, async_session_factory
        from crabagent.core.database import Message as DBMessage

        try:
            async with async_session_factory() as db:
                # Find the WeChat conversation
                stmt = (
                    select(Conversation)
                    .where(
                        Conversation.source == "wechat",
                        Conversation.user_id == 1,
                    )
                    .order_by(Conversation.updated_at.desc())
                    .limit(1)
                )
                result = await db.execute(stmt)
                conv = result.scalar_one_or_none()
                if not conv:
                    logger.debug("[Notify] No WeChat conversation found — skipping context inject")
                    return

                # Build a concise context message
                context_text = (
                    f"[系统通知] {title}\n\n{body[:500]}\n\n"
                    f"📧 相关会话ID: {source_conversation_id}"
                )

                # Get next sequence number
                max_seq = await db.execute(
                    select(DBMessage.id)
                    .where(DBMessage.conversation_id == conv.id, DBMessage.branch_id == "main")
                    .order_by(DBMessage.id.desc())
                    .limit(1)
                )
                last_msg = max_seq.scalar_one_or_none()
                seq = (last_msg or 0) + 1

                msg = DBMessage(
                    conversation_id=conv.id,
                    sequence=seq,
                    role="assistant",
                    content=context_text,
                    branch_id="main",
                    agent="notification",
                )
                db.add(msg)
                await db.commit()
                logger.info(
                    "[Notify] Context injected into WeChat conv %d (seq=%d)",
                    conv.id, seq,
                )
        except Exception as e:
            logger.warning("[Notify] Failed to inject WeChat context: %s", e)

    # ---- Email polling ----

    async def start_email_polling_all(self):
        """Load all enabled email configs and start interval polling."""
        from crabagent.core.database import EmailConfig

        async with async_session_factory() as db:
            result = await db.execute(
                select(EmailConfig).where(EmailConfig.enabled.is_(True))
            )
            configs = list(result.scalars().all())

        for cfg in configs:
            if cfg.imap_host:
                self.start_email_poll_for_user(cfg.user_id, cfg.check_interval)

    def start_email_poll_for_user(self, user_id: int, interval_seconds: int):
        """Start or restart email polling for a specific user."""
        # Ensure scheduler is running
        if not self._scheduler.running:
            self._scheduler.start()
        self._stop_email_poll_for_user(user_id)
        if interval_seconds < 30:
            interval_seconds = 30  # minimum 30s to avoid hammering IMAP

        job = self._scheduler.add_job(
            self._poll_emails,
            "interval",
            seconds=interval_seconds,
            args=[user_id],
            id=f"{self._EMAIL_POLL_JOB_ID}_{user_id}",
            replace_existing=True,
        )
        self._email_polling_users[user_id] = interval_seconds
        logger.info(
            "[EmailPoll] Started polling for user %d every %ds, next: %s",
            user_id, interval_seconds, job.next_run_time,
        )

    def stop_email_poll_for_user(self, user_id: int):
        """Stop email polling for a specific user."""
        self._stop_email_poll_for_user(user_id)

    def _stop_email_poll_for_user(self, user_id: int):
        job_id = f"{self._EMAIL_POLL_JOB_ID}_{user_id}"
        if self._scheduler.get_job(job_id):
            self._scheduler.remove_job(job_id)
        self._email_polling_users.pop(user_id, None)

    # ---- Memory quality decay ----

    _MEMORY_DECAY_JOB_ID = "memory_quality_decay"

    def _start_memory_decay_job(self):
        """Register the weekly memory quality decay cron job (Mon 03:00)."""
        if not self._scheduler.running:
            return
        try:
            from apscheduler.triggers.cron import CronTrigger

            trigger = CronTrigger(day_of_week="mon", hour=3, minute=0, timezone=_get_local_tz())
            self._scheduler.add_job(
                _memory_quality_decay,
                trigger=trigger,
                id=self._MEMORY_DECAY_JOB_ID,
                replace_existing=True,
            )
            logger.info("Memory quality decay job scheduled (Mon 03:00)")
        except Exception as e:
            logger.warning("Failed to schedule memory decay job: %s", e)

    # ---- Calendar (iCal sync + morning brief + event reminders) ----

    _ICAL_SYNC_JOB_ID = "calendar_ical_sync"
    _MORNING_BRIEF_JOB_ID = "calendar_morning_brief"
    _EVENT_REMINDER_JOB_ID = "calendar_event_reminder"

    def _start_calendar_jobs(self):
        """Register calendar-related cron jobs."""
        if not self._scheduler.running:
            return
        try:
            from apscheduler.triggers.cron import CronTrigger

            tz = _get_local_tz()

            # 1. iCal sync — every 30 minutes
            self._scheduler.add_job(
                _calendar_ical_sync,
                CronTrigger(minute="*/30", timezone=tz),
                id=self._ICAL_SYNC_JOB_ID,
                replace_existing=True,
            )
            logger.info("[Calendar] iCal sync job scheduled (every 30 min)")

            # 2. Morning brief — daily at 08:00 (actual time from settings)
            self._scheduler.add_job(
                _calendar_morning_brief,
                CronTrigger(hour=8, minute=0, timezone=tz),
                id=self._MORNING_BRIEF_JOB_ID,
                replace_existing=True,
            )
            logger.info("[Calendar] Morning brief job scheduled (08:00)")

            # 3. Event reminders — every 5 minutes
            self._scheduler.add_job(
                _calendar_event_reminder,
                CronTrigger(minute="*/5", timezone=tz),
                id=self._EVENT_REMINDER_JOB_ID,
                replace_existing=True,
            )
            logger.info("[Calendar] Event reminder job scheduled (every 5 min)")

        except Exception as e:
            logger.warning("[Calendar] Failed to schedule calendar jobs: %s", e)

    def reschedule_morning_brief(self, time_str: str):
        """Update the morning brief schedule when user changes the time."""
        if not self._scheduler.running:
            return
        try:
            from apscheduler.triggers.cron import CronTrigger

            parts = time_str.strip().split(":")
            hour, minute = int(parts[0]), int(parts[1])
            tz = _get_local_tz()
            self._scheduler.add_job(
                _calendar_morning_brief,
                CronTrigger(hour=hour, minute=minute, timezone=tz),
                id=self._MORNING_BRIEF_JOB_ID,
                replace_existing=True,
            )
            logger.info("[Calendar] Morning brief rescheduled to %s", time_str)
        except Exception as e:
            logger.warning("[Calendar] Failed to reschedule morning brief: %s", e)

    # ---- WeChat (iLink Bot) ----

    async def start_wechat_loop(self):
        """Start the WeChat message long-poll loop if enabled and logged in."""
        try:
            from crabagent.core.wechat import WeChatMessageLoop, get_authenticated_client
            from crabagent.core.wechat.config import load_config

            cfg = await load_config()
            if not cfg.enabled or not cfg.bot_token:
                logger.info("[WeChat] Not enabled or not logged in — skipping loop")
                return

            # Stop existing loop
            await self.stop_wechat_loop()

            client = await get_authenticated_client()
            if not client:
                logger.warning("[WeChat] Failed to create authenticated client")
                return

            loop = WeChatMessageLoop(client, on_connection_lost=self._rebuild_wechat_loop)
            self._wechat_loop = loop
            await loop.start()
            logger.info("[WeChat] Message loop started (account=%s)", cfg.account_id)
        except Exception as e:
            logger.error("[WeChat] Failed to start loop: %s", e)

    async def _rebuild_wechat_loop(self):
        """Self-heal: rebuild the WeChat loop with a fresh HTTP client.

        Called (in a background task) by the message loop itself after too
        many consecutive poll errors — typically caused by a degraded
        connection pool in a long-running process. Stopping and restarting
        recreates the underlying httpx client, which fixes it.
        """
        logger.warning("[WeChat] Self-heal triggered — rebuilding message loop")
        try:
            await self.stop_wechat_loop()
        except Exception as e:
            logger.error("[WeChat] Self-heal: failed to stop old loop: %s", e)
        try:
            await self.start_wechat_loop()
        except Exception as e:
            logger.error("[WeChat] Self-heal: failed to restart loop: %s", e)

    async def stop_wechat_loop(self):
        """Stop the WeChat message loop if running."""
        loop = self._wechat_loop
        if loop:
            await loop.stop()
        self._wechat_loop = None

    async def _poll_emails(self, user_id: int):
        """Called periodically: check new emails → match project → generate reply draft → notify."""
        # Prevent duplicate polling across multiple server instances
        if not await self._acquire_process_lock(f"email_poll_{user_id}", ttl_seconds=120):
            return
        from crabagent.core.mail.handler import check_new_emails

        logger.debug("[EmailPoll] Checking emails for user %d", user_id)
        try:
            emails = await check_new_emails(user_id, limit=10)
        except Exception as e:
            logger.error("[EmailPoll] Failed for user %d: %s", user_id, e)
            self._poll_failures[user_id] = self._poll_failures.get(user_id, 0) + 1
            fails = self._poll_failures[user_id]
            if fails == 5:
                await self._create_notification(
                    user_id,
                    "📬 Email Poll Failed",
                    (
                        f"Email polling has failed {fails} consecutive times."
                        f" Please check your email configuration.\n\nError: {e}"
                    ),
                    "",
                    category="email_alert",
                )
            return

        # Reset failure counter on success
        self._poll_failures[user_id] = 0

        if not emails:
            return

        # Dedup: skip emails already processed in earlier poll cycles
        new_emails = [e for e in emails if e.get("raw_message_id") not in self._processed_message_ids]
        if not new_emails:
            logger.debug("[EmailPoll] All %d emails already processed, skipping", len(emails))
            return

        logger.info("[EmailPoll] User %d has %d new emails (%d already seen)",
                     user_id, len(new_emails), len(emails) - len(new_emails))

        # Track processed message IDs (cap set size to avoid memory leak)
        for e in new_emails:
            if e.get("raw_message_id"):
                self._processed_message_ids.add(e["raw_message_id"])
        if len(self._processed_message_ids) > 1000:
            self._processed_message_ids = set(list(self._processed_message_ids)[-500:])

        # Load LLM params for matching & reply draft
        model, llm_params = await self._get_llm_params()

        # Load user locale for notification text
        locale = await self._get_user_locale(user_id)

        # Load projects once for all emails
        projects = await self._get_user_projects(user_id)

        for email in new_emails[:5]:
            subject = email.get("subject", "(no subject)")
            sender = email.get("from", "?")
            body = email.get("body", "")

            # 1. Match to project
            project_ctx = ""
            match_info = ""
            if projects:
                try:
                    from crabagent.core.mail.matcher import build_project_context, match_email_to_project

                    match = await match_email_to_project(
                        subject=subject,
                        body_snippet=body[:300],
                        sender=sender,
                        projects=projects,
                        model=model,
                        llm_params=llm_params if len(projects) > 2 else None,
                    )
                    if match:
                        match_info = _t("emailPoll.projectMatch", locale, project=match['project'], confidence=match['confidence'])
                        project_tasks = await self._get_project_tasks(user_id, match["project"])
                        project_ctx = build_project_context(match["project"], project_tasks)
                except Exception as e:
                    logger.warning("[EmailPoll] Project match failed: %s", e)

            # 2. Generate reply draft
            draft = ""
            try:
                draft = await self._generate_reply_draft(
                    to=sender,
                    original_subject=subject,
                    original_body=body[:1000],
                    project_context=project_ctx,
                    model=model,
                    llm_params=llm_params,
                )
            except Exception as e:
                logger.warning("[EmailPoll] Reply draft failed: %s", e)
                draft = _t("emailPoll.draftFailed", locale, error=str(e))

            # 3. Create a conversation for email detail view (BEFORE task extraction,
            #    so tasks can be linked to the conversation)
            email_conv_session_id = ""
            try:
                email_conv_session_id = _generate_session_id()
                conv_id = await _create_conversation(
                    user_id=user_id,
                    title=f"📧 {subject[:80]}",
                    workspace=str(Path.cwd().resolve()),
                    model=model,
                    session_id=email_conv_session_id,
                )
                # Store email content + draft reply as messages in this conversation
                from crabagent.core.database import Message as DbMessage

                async with async_session_factory() as _db:
                    email_msg = DbMessage(
                        conversation_id=conv_id,
                        sequence=0,
                        role="user",
                        content=_build_email_detail_content(subject, sender, body, match_info),
                        branch_id="main",
                    )
                    _db.add(email_msg)
                    if draft:
                        draft_msg = DbMessage(
                            conversation_id=conv_id,
                            sequence=1,
                            role="assistant",
                            content=f"📝 **回信草稿**\n\n{draft}\n\n_可以使用 `email_send` 发送草稿，或让我修改。_",
                            branch_id="main",
                        )
                        _db.add(draft_msg)
                    await _db.commit()
            except Exception as e:
                logger.warning("[EmailPoll] Failed to create email detail conversation: %s", e)
                email_conv_session_id = ""

            # 2.5 Extract tasks from email via LLM (with conversation session_id)
            created_tasks = []
            try:
                created_tasks = await self._extract_tasks_from_email(
                    user_id=user_id,
                    subject=subject,
                    body=body[:3000],
                    sender=sender,
                    project_context=project_ctx,
                    source_session=email_conv_session_id,
                    model=model,
                    llm_params=llm_params,
                )
            except Exception as e:
                logger.warning("[EmailPoll] Task extraction failed: %s", e)

            # 4. Build rich notification body
            notif_lines = [f"📧 **{subject}**", _t("emailPoll.from", locale, sender=sender)]
            if match_info:
                notif_lines.append(f"   {match_info}")
            # Original email preview
            body_preview = (body[:300] + "…") if len(body) > 300 else body
            notif_lines.append("")
            notif_lines.append("📄 **原文**")
            notif_lines.append(body_preview)
            if draft:
                notif_lines.append("")
                notif_lines.append(f"📝 **{_t('emailPoll.draftReply', locale)}**")
                notif_lines.append(draft)
            if created_tasks:
                notif_lines.append("")
                notif_lines.append(f"✅ **{len(created_tasks)} 个任务已自动创建:**")
                for ct in created_tasks:
                    prio_icon = {"high": "🔴", "medium": "🟡", "low": "🟢"}.get(ct.get("priority", "medium"), "🟡")
                    notif_lines.append(f"  {prio_icon} {ct['title']} (task #{ct['id']})")
                    if ct.get("deadline"):
                        notif_lines.append(f"     📅 {ct['deadline'][:10]}")
            notif_lines.append("")
            notif_lines.append(_t("emailPoll.actionHint", locale))

            body_text = "\n".join(notif_lines)
            try:
                title = _t("emailPoll.newEmail", locale, subject=subject[:80])
                await self._create_notification(user_id, title, body_text, email_conv_session_id, category="email")
            except Exception as e:
                logger.error("[EmailPoll] Notification failed for user %d: %s", user_id, e)

        # Summary if more than 5
        if len(new_emails) > 5:
            extra = _t("emailPoll.moreEmails", locale, count=len(new_emails) - 5)
            try:
                await self._create_notification(
                    user_id, _t("emailPoll.moreEmailsTitle", locale),
                    extra, "", category="email",
                )
            except Exception:
                pass

    async def _get_llm_params(self) -> tuple[str, dict]:
        """Get LLM model and params from default config or most recently used provider+model pair."""
        try:
            from sqlalchemy import select

            from crabagent.core.config import settings
            from crabagent.core.database import AppSetting, Conversation, async_session_factory
            from crabagent.core.provider_store import get_provider

            # Check database settings first (user-set via frontend), fall back to env/code default
            default_model = settings.default_model
            default_provider_name = ""
            async with async_session_factory() as db:
                for key in ("default_model", "default_model_provider"):
                    result = await db.execute(
                        select(AppSetting).where(AppSetting.key == key)
                    )
                    row = result.scalar_one_or_none()
                    if row and row.value:
                        if key == "default_model":
                            default_model = row.value
                        elif key == "default_model_provider":
                            default_provider_name = row.value

            # Get the most recently used provider+model from conversations
            async with async_session_factory() as db:
                result = await db.execute(
                    select(Conversation.model, Conversation.provider)
                    .where(Conversation.model.isnot(None), Conversation.model != "")
                    .order_by(Conversation.updated_at.desc())
                    .limit(1)
                )
                row = result.first()

            if not row or not row[0]:
                # Use default model + try saved provider
                if default_provider_name:
                    provider = await get_provider(default_provider_name)
                    if provider:
                        from crabagent.core.provider_store import resolve_litellm_params, resolve_model_for_provider

                        params = await resolve_litellm_params(provider)
                        return resolve_model_for_provider(provider, default_model), params
                return default_model, {}

            model = row[0]
            provider_name = row[1]

            # Try to get the matching provider first, fall back to default
            provider = None
            if provider_name:
                provider = await get_provider(provider_name)
            if not provider:
                from crabagent.core.provider_store import get_default_provider
                provider = await get_default_provider()
            if not provider:
                return model, {}

            from crabagent.core.provider_store import resolve_litellm_params, resolve_model_for_provider

            params = await resolve_litellm_params(provider)
            return resolve_model_for_provider(provider, model), params
        except Exception:
            from crabagent.core.config import settings
            return settings.default_model, {}

    async def _get_user_locale(self, user_id: int) -> str:
        """Get user's locale setting from database."""
        try:
            from sqlalchemy import select

            from crabagent.core.database import User, async_session_factory
            async with async_session_factory() as db:
                result = await db.execute(select(User).where(User.id == user_id))
                user = result.scalar_one_or_none()
                if user and user.locale:
                    return user.locale
        except Exception:
            pass
        from crabagent.core.config import settings
        return settings.language or "en"

    async def _get_user_projects(self, user_id: int) -> list[dict]:
        """Load user's projects for email matching."""
        try:
            from crabagent.core.database import async_session_factory
            from crabagent.core.task.store import list_projects

            async with async_session_factory() as db:
                return await list_projects(db, user_id)
        except Exception:
            return []

    async def _get_project_tasks(self, user_id: int, project: str) -> list[dict]:
        """Load tasks for a specific project."""
        try:
            from crabagent.core.database import async_session_factory
            from crabagent.core.task.store import list_tasks

            async with async_session_factory() as db:
                return await list_tasks(db, user_id, "all", project)
        except Exception:
            return []

    async def _generate_reply_draft(
        self,
        to: str,
        original_subject: str,
        original_body: str,
        project_context: str,
        model: str,
        llm_params: dict,
    ) -> str:
        """Generate a concise reply draft using LLM."""
        import litellm

        tone_guides = {
            "concise": "Keep the reply brief and to the point. 2-3 sentences max.",
            "detailed": "Provide a thorough reply with context and details.",
            "formal": "Use professional, formal language suitable for business communication.",
            "friendly": "Use a warm, casual tone.",
        }

        prompt = (
            "You are helping draft an email reply.\n\n"
            f"**Original email:**\n"
            f"  Subject: {original_subject[:200]}\n"
            f"  From: {to}\n"
            f"  Body:\n{original_body[:1000]}\n\n"
        )

        if project_context:
            prompt += f"**Project context (reference this naturally if relevant):**\n{project_context}\n\n"

        prompt += (
            f"**Tone:** {tone_guides['concise']}\n\n"
            "Generate a reply draft. Only output the reply body text, "
            "no subject line or metadata. Write in the same language as the original email."
        )

        response = await litellm.acompletion(
            model=model,
            messages=[{"role": "user", "content": prompt}],
            max_tokens=500,
            temperature=0.5,
            **llm_params,
        )
        return (response.choices[0].message.content or "").strip()

    async def _extract_tasks_from_email(
        self,
        user_id: int,
        subject: str,
        body: str,
        sender: str,
        project_context: str,
        source_session: str,
        model: str,
        llm_params: dict,
    ) -> list[dict]:
        """Use LLM to analyze email and auto-create tasks if action items detected.

        Returns list of created task dicts (empty list if no tasks detected).
        """
        import datetime
        import json

        import litellm

        prompt = (
            "You are an AI assistant that analyzes emails and extracts action items.\n\n"
            f"**Email:**\n"
            f"  Subject: {subject[:200]}\n"
            f"  From: {sender}\n"
            f"  Body:\n{body[:3000]}\n\n"
        )
        if project_context:
            prompt += f"**Project context:**\n{project_context}\n\n"

        today = datetime.datetime.now().strftime("%Y-%m-%d")
        prompt += (
            f"Today's date: {today}\n\n"
            "Analyze this email. If it contains any tasks, action items, to-dos, "
            "meeting arrangements, or things the recipient needs to do, extract them.\n\n"
            "For each action item, identify:\n"
            "- title (required, short description of the task)\n"
            "- description (optional, longer context from the email)\n"
            "- assignee (optional, who is responsible — default to the email recipient if unclear)\n"
            "- deadline (optional, date in YYYY-MM-DD format. If relative like 'next Friday' or 'tomorrow' or '4pm', compute from today)\n"
            "- priority (optional: high/medium/low. Default: medium)\n\n"
            "Be conservative: only extract items that are clearly actionable tasks or commitments. "
            "Ignore general information, newsletters, or automated notifications.\n\n"
            "If no action items found, set action_items to an empty array.\n\n"
            "Respond with JSON only, using this exact format:\n"
            "{\n"
            '  "summary": "Brief analysis of what needs to be done",\n'
            '  "action_items": [\n'
            "    {\n"
            '      "title": "...",\n'
            '      "description": "...",\n'
            '      "assignee": "...",\n'
            '      "deadline": "YYYY-MM-DD",\n'
            '      "priority": "medium"\n'
            "    }\n"
            "  ]\n"
            "}\n\n"
            "IMPORTANT: Output ONLY valid JSON, no other text."
        )

        try:
            response = await litellm.acompletion(
                model=model,
                messages=[{"role": "user", "content": prompt}],
                max_tokens=2000,
                temperature=0.1,
                **llm_params,
            )
            raw = response.choices[0].message.content or "{}"
        except Exception as e:
            logger.warning("[EmailPoll] Task extraction LLM call failed: %s", e)
            return []

        # Parse JSON
        try:
            cleaned = raw.strip()
            if cleaned.startswith("```"):
                start = cleaned.find("{")
                end = cleaned.rfind("}")
                if start >= 0 and end > start:
                    cleaned = cleaned[start: end + 1]
            data = json.loads(cleaned)
        except json.JSONDecodeError:
            logger.warning("[EmailPoll] Task extraction JSON parse failed: raw=%s", raw[:200])
            return []

        action_items = data.get("action_items", [])
        if not action_items:
            return []

        # Create tasks
        from crabagent.core.task.store import add_task as _add_task

        created_tasks = []
        async with async_session_factory() as db:
            for item in action_items:
                title = item.get("title", "").strip()
                if not title:
                    continue
                deadline = None
                dl_str = item.get("deadline", "")
                if dl_str:
                    try:
                        deadline = datetime.datetime.strptime(dl_str[:10], "%Y-%m-%d")
                    except ValueError:
                        pass
                try:
                    t = await _add_task(
                        db,
                        user_id=user_id,
                        title=title,
                        description=item.get("description", ""),
                        assignee=item.get("assignee", ""),
                        deadline=deadline,
                        source="email",
                        source_ref=subject[:100],
                        source_session=source_session,
                        project="",
                        priority=item.get("priority", "medium"),
                    )
                    created_tasks.append(t)
                    logger.info("[EmailPoll] Created task #%d from email '%s': %s", t["id"], subject[:50], title)
                except Exception as e:
                    logger.error("[EmailPoll] Failed to create task: %s", e)

        return created_tasks


def _build_email_detail_content(subject: str, sender: str, body: str, match_info: str) -> str:
    """Build the email detail content stored in conversation for '查看详情'."""
    lines = [
        f"📧 **{subject}**",
        f"   来自：{sender}",
        "",
        "--- 邮件原文 ---",
        body[:5000],
    ]
    if match_info:
        lines.append("")
        lines.append(f"📁 {match_info}")
    return "\n".join(lines)


_EMAIL_POLL_I18N: dict[str, dict[str, str]] = {
    "en": {
        "emailPoll.newEmail": "📬 New Email: {subject}",
        "emailPoll.from": "   From: {sender}",
        "emailPoll.projectMatch": "📁 Project: {project} ({confidence})",
        "emailPoll.draftReply": "Draft reply",
        "emailPoll.draftFailed": "_(Draft generation failed: {error})_",
        "emailPoll.actionHint": "_Use `email_send` to send the draft, or ask me to revise it._",
        "emailPoll.moreEmailsTitle": "📬 More Emails",
        "emailPoll.moreEmails": "… and {count} more new email(s)",
    },
    "zh-CN": {
        "emailPoll.newEmail": "📬 新邮件：{subject}",
        "emailPoll.from": "   来自：{sender}",
        "emailPoll.projectMatch": "📁 关联项目：{project}（{confidence}）",
        "emailPoll.draftReply": "回信草稿",
        "emailPoll.draftFailed": "_(草稿生成失败：{error})_",
        "emailPoll.actionHint": "_可以使用 `email_send` 发送草稿，或让我修改。_",
        "emailPoll.moreEmailsTitle": "📬 更多邮件",
        "emailPoll.moreEmails": "…还有 {count} 封新邮件",
    },
}


def _t(key: str, locale: str, **kwargs) -> str:
    """Simple i18n for email poll notifications."""
    lang = locale if locale in _EMAIL_POLL_I18N else "en"
    template = _EMAIL_POLL_I18N[lang].get(key) or _EMAIL_POLL_I18N["en"].get(key) or key
    return template.format_map(kwargs)


def utcnow():
    from datetime import datetime

    return datetime.now()


def _get_local_tz():
    try:
        import tzlocal

        return tzlocal.get_localzone()
    except Exception:
        from datetime import datetime

        return datetime.now().astimezone().tzinfo


def _generate_session_id() -> str:
    import secrets

    return secrets.token_hex(16)


async def _create_conversation(user_id: int, title: str, workspace: str, model: str, session_id: str) -> int:
    from crabagent.core.database import Conversation

    async with async_session_factory() as db:
        conv = Conversation(
            session_id=session_id,
            user_id=user_id,
            title=title[:500],
            workspace=workspace,
            model=model,
        )
        db.add(conv)
        await db.commit()
        await db.refresh(conv)
        return conv.id


async def _memory_quality_decay():
    """Weekly job: decay importance of unused memories, delete garbage.

    Rules:
    1. access_count=0 AND age > 30 days → importance -= 0.1 (min 0.3)
    2. importance < 0.2 AND age > 60 days → DELETE
    """
    import datetime

    from sqlalchemy import delete as sa_delete
    from sqlalchemy import select

    from crabagent.core.database import AgentMemory, async_session_factory

    logger.info("[MemoryDecay] Starting weekly quality decay...")
    now = datetime.datetime.now()
    cutoff_30 = now - datetime.timedelta(days=30)
    cutoff_60 = now - datetime.timedelta(days=60)

    async with async_session_factory() as db:
        # Phase 1: Decay unused memories
        result = await db.execute(
            select(AgentMemory).where(
                AgentMemory.access_count == 0,
                AgentMemory.created_at < cutoff_30,
                AgentMemory.importance > 0.3,
            )
        )
        decayed = 0
        for mem in result.scalars().all():
            mem.importance = max(0.3, mem.importance - 0.1)
            decayed += 1
        await db.commit()

        # Phase 2: Delete garbage
        delete_result = await db.execute(
            sa_delete(AgentMemory).where(
                AgentMemory.importance < 0.2,
                AgentMemory.created_at < cutoff_60,
            )
        )
        deleted = delete_result.rowcount
        await db.commit()

    logger.info("[MemoryDecay] Complete: decayed=%d, deleted=%d", decayed, deleted)


# ---------------------------------------------------------------------------
# Calendar jobs
# ---------------------------------------------------------------------------


async def _calendar_ical_sync():
    """Sync all enabled iCal sources every 30 minutes."""
    # Prevent duplicate sync across multiple server instances
    sched = get_scheduler()
    if not await sched._acquire_process_lock("ical_sync", ttl_seconds=120):
        return

    from sqlalchemy import select

    from crabagent.core.calendar.ical_sync import sync_all_sources
    from crabagent.core.database import CalendarIcalSource

    try:
        async with async_session_factory() as db:
            result = await db.execute(
                select(CalendarIcalSource).where(CalendarIcalSource.enabled.is_(True))
            )
            sources = list(result.scalars().all())
            if not sources:
                return

            stats = await sync_all_sources(db)
            if stats["synced"] > 0 or stats["errors"]:
                logger.info(
                    "[Calendar] iCal sync: %d events, %d errors",
                    stats["synced"],
                    len(stats["errors"]),
                )
    except Exception as e:
        logger.error("[Calendar] iCal sync job failed: %s", e)


async def _calendar_morning_brief():
    """Generate and push a daily morning brief (events + tasks + free time)."""
    # Prevent duplicate execution across multiple server instances
    sched = get_scheduler()
    if not await sched._acquire_process_lock("morning_brief", ttl_seconds=300):
        return


    from crabagent.core.calendar.store import get_today_overview, load_calendar_settings

    try:
        async with async_session_factory() as db:
            # Check if morning brief is enabled
            cfg = await load_calendar_settings(db)
            if not cfg.get("morning_brief_enabled"):
                return

            channel = cfg.get("morning_brief_channel", "wechat")

            # Get today's overview
            overview = await get_today_overview(db, user_id=1)

            if overview["timed_events"] == 0 and not overview["due_tasks"]:
                logger.info("[Calendar] Morning brief: nothing scheduled today, skipping")
                return

            # Build brief text
            lines = [f"📅 今日晨报 ({overview['date']})\n"]
            lines.append(f"📊 {overview['summary']}\n")

            timed = [e for e in overview["events"] if not e.get("all_day")]
            all_day = [e for e in overview["events"] if e.get("all_day")]

            if timed:
                lines.append("🕐 日程:")
                for e in timed:
                    time_str = ""
                    if e["start_time"]:
                        try:
                            dt = datetime.datetime.fromisoformat(e["start_time"])
                            time_str = f"{dt.strftime('%H:%M')}"
                            if e.get("end_time"):
                                dt2 = datetime.datetime.fromisoformat(e["end_time"])
                                time_str += f"-{dt2.strftime('%H:%M')}"
                        except Exception:
                            pass
                    loc = f" 📍{e['location']}" if e.get("location") else ""
                    lines.append(f"  {time_str} {e['title']}{loc}")
                lines.append("")

            if all_day:
                lines.append("📌 全天/截止:")
                for e in all_day:
                    lines.append(f"  {e['title']}")
                lines.append("")

            if overview["free_slots"]:
                lines.append("🟢 空闲时段:")
                for slot in overview["free_slots"]:
                    try:
                        s = datetime.datetime.fromisoformat(slot["start"])
                        en = datetime.datetime.fromisoformat(slot["end"])
                        dur = slot.get("duration_min", 0)
                        hours = dur // 60
                        mins = dur % 60
                        dur_str = f"{hours}h{mins}m" if hours else f"{mins}m"
                        lines.append(f"  {s.strftime('%H:%M')}-{en.strftime('%H:%M')} ({dur_str})")
                    except Exception:
                        pass

            brief_text = "\n".join(lines)

            # Push via WeChat
            if channel in ("wechat", "both"):
                try:
                    from crabagent.core.wechat import WeChatNotification

                    notif = WeChatNotification()
                    await notif.send(brief_text)
                    logger.info("[Calendar] Morning brief pushed to WeChat (%d chars)", len(brief_text))
                except Exception as e:
                    logger.warning("[Calendar] Morning brief WeChat push failed: %s", e)

            # Push via Bark/ntfy (independent of the wechat/email channel choice)
            try:
                from crabagent.core.push import PushNotification

                await PushNotification.send("📅 今日早报", brief_text[:1500], category="schedule_brief")
            except Exception as e:
                logger.warning("[Calendar] Morning brief push failed: %s", e)

            # Push via email
            if channel in ("email", "both"):
                try:
                    from crabagent.core.mail.tools import _get_email_config
                    from crabagent.core.mail.utils import send_email

                    email_cfg = await _get_email_config(db, user_id=1)
                    if email_cfg and email_cfg.get("smtp_host"):
                        await send_email(
                            smtp_host=email_cfg["smtp_host"],
                            smtp_port=email_cfg.get("smtp_port", 587),
                            smtp_user=email_cfg["smtp_user"],
                            smtp_pass=email_cfg["smtp_pass"],
                            to=email_cfg["smtp_user"],
                            subject=f"📅 今日晨报 {overview['date']}",
                            body=brief_text,
                        )
                        logger.info("[Calendar] Morning brief sent via email")
                except Exception as e:
                    logger.warning("[Calendar] Morning brief email failed: %s", e)

    except Exception as e:
        logger.error("[Calendar] Morning brief job failed: %s", e)


# Track which task deadlines have been sent a reminder (in-memory, survives scheduler lifetime)
_task_reminded: set[int] = set()


_calendar_reminder_running = False  # Module-level sentinel to prevent duplicate execution


async def _calendar_event_reminder():
    """Check for events and task deadlines that need reminders (every 5 minutes).

    Sends notifications via:
      1. WeChat (if connected)
      2. Web (global SSE queue → frontend toast)
    """
    global _calendar_reminder_running
    if _calendar_reminder_running:
        logger.warning("[Calendar] Reminder job already running, skipping duplicate")
        return
    _calendar_reminder_running = True
    try:
        await _calendar_event_reminder_impl()
    finally:
        _calendar_reminder_running = False


async def _calendar_event_reminder_impl():
    """Actual reminder logic, extracted for re-entrancy guard."""
    # Prevent duplicate execution across multiple server instances
    sched = get_scheduler()
    if not await sched._acquire_process_lock("event_reminder", ttl_seconds=60):
        return
    import datetime

    from sqlalchemy import select

    from crabagent.core.calendar.store import load_calendar_settings
    from crabagent.core.database import CalendarEvent, Task

    try:
        async with async_session_factory() as db:
            cfg = await load_calendar_settings(db)
            if not cfg.get("event_reminder_enabled", True):
                return

            now = datetime.datetime.now()
            check_until = now + datetime.timedelta(minutes=30)

            # ── 1. CalendarEvent reminders ──
            result = await db.execute(
                select(CalendarEvent).where(
                    CalendarEvent.reminder_sent == False,  # noqa: E712
                    CalendarEvent.reminder_minutes > 0,
                    CalendarEvent.start_time > now,
                    CalendarEvent.start_time <= check_until,
                )
            )
            cal_events = list(result.scalars().all())

            # ── 2. Task deadline reminders ──
            from crabagent.core.task.status import OPEN_TASK_STATUSES

            task_result = await db.execute(
                select(Task).where(
                    Task.deadline.isnot(None),
                    Task.deadline > now,
                    Task.deadline <= check_until,
                    Task.status.in_(OPEN_TASK_STATUSES),
                )
            )
            tasks = list(task_result.scalars().all())

            if not cal_events and not tasks:
                return

            # Build list of (kind, id, text, time_str, title)
            reminders: list[tuple[str, str, str, str, str]] = []

            for event in cal_events:
                should_remind_at = event.start_time - datetime.timedelta(minutes=event.reminder_minutes)
                if now < should_remind_at:
                    continue
                time_str = event.start_time.strftime("%H:%M")
                text = f"⏰ 即将开始：{event.title}\n⏱️ {time_str}"
                if event.location:
                    text += f"\n📍 {event.location}"
                reminders.append(("event", str(event.id), text, time_str, event.title))
                event.reminder_sent = True

            for task in tasks:
                tid = task.id if isinstance(task.id, int) else 0
                if tid and tid in _task_reminded:
                    continue
                should_remind_at = task.deadline - datetime.timedelta(minutes=15)
                if now < should_remind_at:
                    continue
                time_str = task.deadline.strftime("%H:%M")
                text = f"⏰ 任务截止：{task.title}\n⏱️ {time_str}"
                if task.project:
                    text += f"\n📁 {task.project}"
                reminders.append(("task", str(task.id), text, time_str, task.title))
                if tid:
                    _task_reminded.add(tid)

            if not reminders:
                return

            # ── 3. Push notifications ──
            for kind, item_id, text, time_str, title in reminders:
                # 3a. WeChat
                try:
                    from crabagent.core.wechat import WeChatNotification

                    notif = WeChatNotification()
                    await notif.send(text)
                except Exception:
                    pass

                # 3a-2. Bark/ntfy push
                try:
                    from crabagent.core.push import PushNotification

                    await PushNotification.send(title or "⏰ 提醒", text[:800], category="reminder")
                except Exception:
                    pass

                # 3b. Web notification (global SSE)
                try:
                    sched = get_scheduler()
                    queues = getattr(sched, "_global_event_queues", None)
                    if queues:
                        from crabagent.core.event import AgentEvent, EventType

                        event = AgentEvent(
                            type=EventType.NOTIFICATION,
                            data={
                                "kind": kind,
                                "id": item_id,
                                "title": title,
                                "time": time_str,
                                "text": text,
                            },
                        )
                        dead_queues: list[str] = []
                        for qid, (q, _ts) in list(queues.items()):
                            try:
                                q.put_nowait(event)
                            except asyncio.QueueFull:
                                dead_queues.append(qid)
                        for qid in dead_queues:
                            queues.pop(qid, None)
                except Exception:
                    pass

            await db.commit()
            ev_count = sum(1 for r in reminders if r[0] == "event")
            tk_count = sum(1 for r in reminders if r[0] == "task")
            logger.info("[Calendar] Sent %d reminders (%d events, %d tasks)", len(reminders), ev_count, tk_count)

    except Exception as e:
        logger.error("[Calendar] Event reminder job failed: %s", e)
