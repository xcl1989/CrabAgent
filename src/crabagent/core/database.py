from __future__ import annotations

import datetime
import logging
import time as _time
from collections.abc import AsyncGenerator
from uuid import uuid4

from sqlalchemy import JSON, Boolean, DateTime, Float, Integer, String, Text, UniqueConstraint, event, text
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column

from crabagent.core.config import settings

logger = logging.getLogger(__name__)


class Base(DeclarativeBase):
    pass


def utcnow() -> datetime.datetime:
    return datetime.datetime.now()


class WorkbenchRecord(Base):
    __tablename__ = "workbench_records"
    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False)
    app_id: Mapped[str] = mapped_column(String(32), nullable=False, index=True)
    revision: Mapped[int] = mapped_column(Integer, nullable=False, default=1)
    values_json: Mapped[list[str]] = mapped_column(JSON, nullable=False)
    archived: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)


class WorkbenchState(Base):
    """Private preferences and opt-in alert state, never exposed by /settings."""
    __tablename__ = "workbench_state"
    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    key: Mapped[str] = mapped_column(String(100), unique=True, nullable=False)
    value: Mapped[str] = mapped_column(Text, default="")


class WorkbenchSnapshot(Base):
    __tablename__ = "workbench_snapshots"
    app_id: Mapped[str] = mapped_column(String(32), primary_key=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False)
    version: Mapped[int] = mapped_column(Integer, nullable=False)
    checked_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=lambda: datetime.datetime(1970, 1, 1))
    data: Mapped[dict] = mapped_column(JSON, nullable=False)


class WorkbenchApp(Base):
    __tablename__ = "workbench_apps"
    id: Mapped[str] = mapped_column(String(32), primary_key=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    revision: Mapped[int] = mapped_column(Integer, nullable=False, default=1)
    data: Mapped[dict] = mapped_column(JSON, nullable=False)


class CollaborationProject(Base):
    __tablename__ = "collaboration_projects"
    __table_args__ = (UniqueConstraint("user_id", "workspace", name="uq_collaboration_project_workspace"),)

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    name: Mapped[str] = mapped_column(String(200), nullable=False)
    workspace: Mapped[str] = mapped_column(Text, nullable=False)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)


class CollaborationBinding(Base):
    __tablename__ = "collaboration_bindings"

    session_id: Mapped[str] = mapped_column(String(32), primary_key=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    project_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)


class CollaborationEntry(Base):
    __tablename__ = "collaboration_entries"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    project_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    session_id: Mapped[str] = mapped_column(String(32), nullable=False)
    branch_id: Mapped[str] = mapped_column(String(32), nullable=False, default="main")
    kind: Mapped[str] = mapped_column(String(20), nullable=False)
    content: Mapped[str] = mapped_column(Text, nullable=False)
    scope: Mapped[str] = mapped_column(Text, nullable=False, default="")
    state: Mapped[str] = mapped_column(String(20), nullable=False, default="active")
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)


class ProviderConfig(Base):
    __tablename__ = "provider_configs"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    name: Mapped[str] = mapped_column(String(100), unique=True, nullable=False)
    display_name: Mapped[str] = mapped_column(String(200), default="")
    provider_type: Mapped[str] = mapped_column(String(50), nullable=False)
    api_key: Mapped[str] = mapped_column(Text, nullable=False)
    base_url: Mapped[str] = mapped_column(Text, default="")
    is_default: Mapped[bool] = mapped_column(Boolean, default=False)
    enabled: Mapped[bool] = mapped_column(Boolean, default=True)
    extra: Mapped[str] = mapped_column(Text, default="{}")
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class BackgroundDelegation(Base):
    __tablename__ = "background_delegations"

    id: Mapped[str] = mapped_column(String(32), primary_key=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    session_id: Mapped[str] = mapped_column(String(32), nullable=False, index=True)
    branch_id: Mapped[str] = mapped_column(String(32), nullable=False)
    agent_name: Mapped[str] = mapped_column(String(100), nullable=False)
    task: Mapped[str] = mapped_column(Text, nullable=False)
    status: Mapped[str] = mapped_column(String(20), nullable=False)
    result: Mapped[str] = mapped_column(Text, default="")
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class BackgroundGroup(Base):
    __tablename__ = "background_groups"

    id: Mapped[str] = mapped_column(String(32), primary_key=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    session_id: Mapped[str] = mapped_column(String(32), nullable=False, index=True)
    branch_id: Mapped[str] = mapped_column(String(32), nullable=False)
    status: Mapped[str] = mapped_column(String(20), nullable=False)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class BackgroundDelivery(Base):
    """Opt-in UI-only outbox record and durable acknowledgement."""

    __tablename__ = "background_deliveries"
    group_id: Mapped[str] = mapped_column(String(32), primary_key=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    session_id: Mapped[str] = mapped_column(String(32), nullable=False, index=True)
    branch_id: Mapped[str] = mapped_column(String(32), nullable=False)
    status: Mapped[str] = mapped_column(String(20), nullable=False)
    terminal_status: Mapped[str] = mapped_column(String(20), nullable=False, default="")
    acknowledged_at: Mapped[datetime.datetime | None] = mapped_column(DateTime, nullable=True)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)


class BackgroundGroupSummary(Base):
    """Opt-in summary stored separately from conversation messages."""

    __tablename__ = "background_group_summaries"
    group_id: Mapped[str] = mapped_column(String(32), primary_key=True)
    status: Mapped[str] = mapped_column(String(20), nullable=False)
    text: Mapped[str] = mapped_column(Text, nullable=False, default="")


class BackgroundSemanticSummary(Base):
    """A frozen, explicitly authorized semantic summary request."""

    __tablename__ = "background_semantic_summaries"
    group_id: Mapped[str] = mapped_column(String(32), primary_key=True)
    status: Mapped[str] = mapped_column(String(20), nullable=False)
    snapshot: Mapped[str] = mapped_column(Text, nullable=False)
    text: Mapped[str] = mapped_column(Text, nullable=False, default="")
    run_id: Mapped[str] = mapped_column(String(32), nullable=False)


class BackgroundStartCommand(Base):
    """Durable start request forwarded to whichever process owns the executor.

    Payloads carry only non-secret execution parameters (workspace path, model
    and provider names, locale, agent name, task text, allowed tools); API keys
    are re-resolved from the provider store by the executing process.
    """

    __tablename__ = "background_start_commands"

    id: Mapped[str] = mapped_column(String(32), primary_key=True)
    kind: Mapped[str] = mapped_column(String(20), nullable=False)
    record_id: Mapped[str] = mapped_column(String(32), nullable=False, index=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False)
    session_id: Mapped[str] = mapped_column(String(32), nullable=False, index=True)
    branch_id: Mapped[str] = mapped_column(String(32), nullable=False)
    payload: Mapped[str] = mapped_column(Text, nullable=False, default="{}")
    status: Mapped[str] = mapped_column(String(20), nullable=False)
    note: Mapped[str] = mapped_column(Text, nullable=False, default="")
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class BackgroundGroupStep(Base):
    __tablename__ = "background_group_steps"

    group_id: Mapped[str] = mapped_column(String(32), primary_key=True)
    step_id: Mapped[str] = mapped_column(String(100), primary_key=True)
    agent_name: Mapped[str] = mapped_column(String(100), nullable=False)
    task: Mapped[str] = mapped_column(Text, nullable=False)
    depends_on: Mapped[list] = mapped_column(JSON, nullable=False)
    allowed_tools: Mapped[list] = mapped_column(JSON, nullable=False)
    status: Mapped[str] = mapped_column(String(20), nullable=False)
    job_id: Mapped[str] = mapped_column(String(32), default="")
    result: Mapped[str] = mapped_column(Text, default="")
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class User(Base):
    __tablename__ = "users"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    username: Mapped[str] = mapped_column(String(100), unique=True, nullable=False)
    password_hash: Mapped[str] = mapped_column(String(200), nullable=False)
    role: Mapped[str] = mapped_column(String(20), default="user")
    locale: Mapped[str] = mapped_column(String(10), default="en")
    token_version: Mapped[int] = mapped_column(Integer, default=0, server_default=text("0"))
    enabled: Mapped[bool] = mapped_column(Boolean, default=True)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)


class UserPreference(Base):
    """A user's privacy and product preferences."""

    __tablename__ = "user_preferences"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    key: Mapped[str] = mapped_column(String(100), nullable=False)
    value: Mapped[str] = mapped_column(Text, default="")
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class WorkspacePreference(Base):
    """A user's display preferences for a workspace without touching its sessions."""

    __tablename__ = "workspace_preferences"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    workspace: Mapped[str] = mapped_column(Text, nullable=False)
    hidden: Mapped[bool] = mapped_column(Boolean, default=False)
    pinned: Mapped[bool] = mapped_column(Boolean, default=False)
    sort_order: Mapped[int] = mapped_column(Integer, default=0)
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class Conversation(Base):
    __tablename__ = "conversations"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    session_id: Mapped[str] = mapped_column(String(32), unique=True, nullable=False, index=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    title: Mapped[str] = mapped_column(String(500), default="")
    workspace: Mapped[str] = mapped_column(Text, default="")
    model: Mapped[str] = mapped_column(String(200), default="")
    provider: Mapped[str] = mapped_column(String(100), default="")
    tokens: Mapped[int] = mapped_column(Integer, default=0)
    active_branch: Mapped[str] = mapped_column(String(32), default="main")
    agent: Mapped[str] = mapped_column(String(100), default="default")
    auto_titled: Mapped[bool] = mapped_column(Boolean, default=False)
    system_prompt: Mapped[str] = mapped_column(Text, default="")
    prompt_locale: Mapped[str] = mapped_column(String(10), default="")
    prompt_schema_version: Mapped[int] = mapped_column(Integer, default=0, server_default=text("0"))
    voice_app: Mapped[str] = mapped_column(String(255), default="", server_default="")
    voice_effort: Mapped[str] = mapped_column(String(32), default="", server_default="")
    voice_finished: Mapped[float] = mapped_column(Float, default=0, server_default="0")
    source: Mapped[str] = mapped_column(String(20), default="chat")  # chat | wechat | email | scheduled
    current_file: Mapped[str] = mapped_column(Text, default="")
    workspace_type: Mapped[str] = mapped_column(Text, default="")
    collaboration_disabled: Mapped[bool] = mapped_column(Boolean, default=False, server_default=text("0"))
    history_searchable: Mapped[bool] = mapped_column(Boolean, default=True)
    pinned: Mapped[bool] = mapped_column(Boolean, default=False, server_default=text("0"))
    archived: Mapped[bool] = mapped_column(Boolean, default=False, server_default=text("0"))
    # "" (legacy/unknown) | "auto" | "manual". Manual titles are never overwritten
    # by the automatic title middleware or first-message fallback.
    title_source: Mapped[str] = mapped_column(String(10), default="")
    # Runtime-owned state for the conversation's agent, as a JSON blob. ACP agents use it
    # to remember the external session id / option vocabulary so follow-up turns resume
    # instead of replaying a transcript. Opaque to everything else.
    agent_state: Mapped[str] = mapped_column(Text, default="")
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class Message(Base):
    __tablename__ = "messages"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    conversation_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    sequence: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    role: Mapped[str] = mapped_column(String(20), nullable=False)
    content: Mapped[str] = mapped_column(Text, default="")
    tool_calls: Mapped[str] = mapped_column(Text, nullable=True)
    tool_call_id: Mapped[str] = mapped_column(String(100), nullable=True)
    name: Mapped[str] = mapped_column(String(100), nullable=True)
    reasoning_content: Mapped[str] = mapped_column(Text, nullable=True)
    parent_id: Mapped[int | None] = mapped_column(Integer, nullable=True, default=None)
    branch_id: Mapped[str] = mapped_column(String(32), default="main")
    agent: Mapped[str] = mapped_column(String(100), default="default")
    compressed: Mapped[bool] = mapped_column(Boolean, default=False, server_default=text("0"))
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)


class Goal(Base):
    __tablename__ = "goals"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    session_id: Mapped[str] = mapped_column(String(32), nullable=False, index=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    objective: Mapped[str] = mapped_column(Text, nullable=False)
    execution_model: Mapped[str] = mapped_column(String(200), default="")
    execution_provider: Mapped[str] = mapped_column(String(100), default="")
    execution_agent: Mapped[str] = mapped_column(String(100), default="")
    reasoning_effort: Mapped[str] = mapped_column(String(50), default="")
    success_criteria: Mapped[list] = mapped_column(JSON, default=list)
    constraints: Mapped[list] = mapped_column(JSON, default=list)
    status: Mapped[str] = mapped_column(String(32), default="active", index=True)
    auto_continue: Mapped[bool] = mapped_column(Boolean, default=False)
    token_budget: Mapped[int | None] = mapped_column(Integer, nullable=True)
    tokens_used: Mapped[int] = mapped_column(Integer, default=0)
    max_auto_turns: Mapped[int | None] = mapped_column(Integer, nullable=True)
    auto_turns: Mapped[int] = mapped_column(Integer, default=0)
    completion_evidence: Mapped[str] = mapped_column(Text, default="")
    blocker: Mapped[str] = mapped_column(Text, default="")
    latest_checkpoint: Mapped[str] = mapped_column(Text, default="")
    next_step: Mapped[str] = mapped_column(Text, default="")
    stop_reason: Mapped[str] = mapped_column(String(200), default="")
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)
    closed_at: Mapped[datetime.datetime | None] = mapped_column(DateTime, nullable=True)


class GoalEvent(Base):
    __tablename__ = "goal_events"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    goal_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    event_type: Mapped[str] = mapped_column(String(32), nullable=False)
    detail: Mapped[str] = mapped_column(Text, default="")
    data: Mapped[dict | None] = mapped_column(JSON, nullable=True)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)


class GoalCheckpoint(Base):
    __tablename__ = "goal_checkpoints"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    goal_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    summary: Mapped[str] = mapped_column(Text, nullable=False)
    next_step: Mapped[str] = mapped_column(Text, default="")
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)


class Molt(Base):
    __tablename__ = "molts"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    molt_id: Mapped[str] = mapped_column(String(32), unique=True, nullable=False)
    session_id: Mapped[str] = mapped_column(String(32), nullable=False, index=True)
    branch_id: Mapped[str] = mapped_column(String(32), default="main")
    description: Mapped[str] = mapped_column(String(500), default="")
    method: Mapped[str] = mapped_column(String(10), default="git")
    file_count: Mapped[int] = mapped_column(Integer, default=0)
    workspace: Mapped[str] = mapped_column(Text, default="")
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)


class Todo(Base):
    __tablename__ = "todos"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    session_id: Mapped[str] = mapped_column(String(32), nullable=False, index=True)
    task: Mapped[str] = mapped_column(Text, nullable=False)
    done: Mapped[bool] = mapped_column(Boolean, default=False)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)


class McpServer(Base):
    __tablename__ = "mcp_servers"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    name: Mapped[str] = mapped_column(String(100), unique=True, nullable=False)
    display_name: Mapped[str] = mapped_column(String(200), default="")
    transport: Mapped[str] = mapped_column(String(20), nullable=False, default="stdio")
    command: Mapped[str] = mapped_column(Text, default="")
    args: Mapped[str] = mapped_column(Text, default="[]")
    url: Mapped[str] = mapped_column(Text, default="")
    env: Mapped[str] = mapped_column(Text, default="{}")
    headers: Mapped[str] = mapped_column(Text, default="{}")
    enabled: Mapped[bool] = mapped_column(Boolean, default=True)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class Task(Base):
    __tablename__ = "tasks"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, default=1, index=True)
    title: Mapped[str] = mapped_column(String(500), nullable=False)
    description: Mapped[str] = mapped_column(Text, default="")
    assignee: Mapped[str] = mapped_column(String(100), default="")
    deadline: Mapped[datetime.datetime | None] = mapped_column(DateTime, nullable=True)
    source: Mapped[str] = mapped_column(String(50), default="manual")
    source_ref: Mapped[str] = mapped_column(String(200), default="")
    source_session: Mapped[str] = mapped_column(String(32), default="")
    project: Mapped[str] = mapped_column(String(200), default="")
    status: Mapped[str] = mapped_column(String(20), default="pending")
    priority: Mapped[str] = mapped_column(String(10), default="medium")
    # ── Trusted work system fields ──────────────────────────────
    owner_type: Mapped[str] = mapped_column(String(20), default="human")  # human | agent
    owner_name: Mapped[str] = mapped_column(String(100), default="")
    workspace: Mapped[str] = mapped_column(Text, default="")
    goal_id: Mapped[int | None] = mapped_column(Integer, nullable=True)
    result_summary: Mapped[str] = mapped_column(Text, default="")
    warning_summary: Mapped[str] = mapped_column(Text, default="")
    verification_status: Mapped[str] = mapped_column(String(20), default="unverified")
    active_run_id: Mapped[int | None] = mapped_column(Integer, nullable=True)
    last_run_id: Mapped[int | None] = mapped_column(Integer, nullable=True)
    started_at: Mapped[datetime.datetime | None] = mapped_column(DateTime, nullable=True)
    completed_at: Mapped[datetime.datetime | None] = mapped_column(DateTime, nullable=True)
    result_viewed_at: Mapped[datetime.datetime | None] = mapped_column(DateTime, nullable=True)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class EmailConfig(Base):
    __tablename__ = "email_configs"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, unique=True, default=1)
    imap_host: Mapped[str] = mapped_column(String(200), default="")
    imap_port: Mapped[int] = mapped_column(Integer, default=993)
    imap_user: Mapped[str] = mapped_column(String(200), default="")
    imap_pass: Mapped[str] = mapped_column(Text, default="")
    smtp_host: Mapped[str] = mapped_column(String(200), default="")
    smtp_port: Mapped[int] = mapped_column(Integer, default=587)
    smtp_user: Mapped[str] = mapped_column(String(200), default="")
    smtp_pass: Mapped[str] = mapped_column(Text, default="")
    check_interval: Mapped[int] = mapped_column(Integer, default=300)
    enabled: Mapped[bool] = mapped_column(Boolean, default=False)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class AppSetting(Base):
    __tablename__ = "app_settings"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    key: Mapped[str] = mapped_column(String(100), unique=True, nullable=False)
    value: Mapped[str] = mapped_column(Text, default="")
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class ScheduledTask(Base):
    __tablename__ = "scheduled_tasks"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    name: Mapped[str] = mapped_column(String(200), nullable=False)
    prompt: Mapped[str] = mapped_column(Text, nullable=False)
    cron_expression: Mapped[str] = mapped_column(String(100), nullable=False)
    model: Mapped[str] = mapped_column(String(200), default="")
    enabled: Mapped[bool] = mapped_column(Boolean, default=True)
    next_run_at: Mapped[datetime.datetime | None] = mapped_column(DateTime, nullable=True)
    last_run_at: Mapped[datetime.datetime | None] = mapped_column(DateTime, nullable=True)
    last_status: Mapped[str] = mapped_column(String(20), default="")
    last_error: Mapped[str] = mapped_column(Text, default="")
    last_conversation_id: Mapped[str] = mapped_column(String(32), default="")
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class Notification(Base):
    __tablename__ = "notifications"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    title: Mapped[str] = mapped_column(String(500), nullable=False)
    body: Mapped[str] = mapped_column(Text, default="")
    conversation_id: Mapped[str] = mapped_column(String(32), default="")
    read: Mapped[bool] = mapped_column(Boolean, default=False)
    # ── Trusted work system: navigation envelope ──────────────────
    category: Mapped[str] = mapped_column(String(50), default="")  # task|request|run|chat|...
    severity: Mapped[str] = mapped_column(String(20), default="info")  # info|warning|error
    target_type: Mapped[str] = mapped_column(String(30), default="")  # session|task|task_request|artifact|run|task_list
    target_id: Mapped[str] = mapped_column(String(100), default="")
    task_id: Mapped[int | None] = mapped_column(Integer, nullable=True)
    action: Mapped[str] = mapped_column(String(50), default="")
    metadata_: Mapped[dict | None] = mapped_column("metadata", JSON, nullable=True)
    read_at: Mapped[datetime.datetime | None] = mapped_column(DateTime, nullable=True)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)


class AgentProfile(Base):
    __tablename__ = "agent_profiles"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    name: Mapped[str] = mapped_column(String(100), unique=True, nullable=False)
    display_name: Mapped[str] = mapped_column(String(200), default="")
    role: Mapped[str] = mapped_column(String(500), nullable=False)
    goal: Mapped[str] = mapped_column(Text, nullable=False)
    backstory: Mapped[str] = mapped_column(Text, default="")
    model: Mapped[str] = mapped_column(String(200), default="")
    allow_delegation: Mapped[bool] = mapped_column(Boolean, default=True)
    enabled: Mapped[bool] = mapped_column(Boolean, default=True)
    icon: Mapped[str] = mapped_column(String(10), default="")
    is_default: Mapped[bool] = mapped_column(Boolean, default=False)
    tools: Mapped[str] = mapped_column(Text, default="")
    tool_permissions: Mapped[str] = mapped_column(Text, default="{}")
    # ``runtime`` selects the execution engine: ``llm`` (default, CrabAgent's own loop
    # with litellm) or ``acp`` (an external Agent Client Protocol server such as the
    # official ``agy acp``). ``runtime_config`` is a JSON blob for the latter
    # ({"command": "agy", "args": [...], "default_model": "...", "thinking_level": "..."}).
    runtime: Mapped[str] = mapped_column(String(20), default="llm")
    runtime_config: Mapped[str] = mapped_column(Text, default="")
    acp_check: Mapped[str] = mapped_column(Text, default="")
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class CalendarEvent(Base):
    """An event in the built-in calendar system.

    Events can originate from manual creation, Agent creation, iCal
    sync, or be dynamically derived from Task deadlines (those have
    ``type='task'`` and are not persisted — generated on the fly).
    """

    __tablename__ = "calendar_events"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, default=1, index=True)
    title: Mapped[str] = mapped_column(String(500), nullable=False)
    description: Mapped[str] = mapped_column(Text, default="")
    start_time: Mapped[datetime.datetime] = mapped_column(DateTime, nullable=False, index=True)
    end_time: Mapped[datetime.datetime | None] = mapped_column(DateTime, nullable=True)
    all_day: Mapped[bool] = mapped_column(Boolean, default=False)
    type: Mapped[str] = mapped_column(String(20), default="manual")  # manual | agent | external
    source: Mapped[str] = mapped_column(String(50), default="manual")  # manual | ical | agent | meeting
    linked_task_id: Mapped[int | None] = mapped_column(Integer, nullable=True)
    project: Mapped[str] = mapped_column(String(200), default="")
    location: Mapped[str] = mapped_column(String(500), default="")
    color: Mapped[str] = mapped_column(String(20), default="")
    reminder_minutes: Mapped[int] = mapped_column(Integer, default=15)
    reminder_sent: Mapped[bool] = mapped_column(Boolean, default=False)
    ical_uid: Mapped[str] = mapped_column(String(200), default="", index=True)
    ical_source_id: Mapped[int | None] = mapped_column(Integer, nullable=True)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class CalendarIcalSource(Base):
    """An external calendar subscription source.

    Supports two protocols:
    - ``ical``: static ICS URL (DingTalk, Feishu)
    - ``caldav``: CalDAV protocol (企业微信)
    """

    __tablename__ = "calendar_ical_sources"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, default=1)
    name: Mapped[str] = mapped_column(String(200), nullable=False)
    url: Mapped[str] = mapped_column(Text, nullable=False)
    source_type: Mapped[str] = mapped_column(String(20), default="ical")  # ical | caldav
    caldav_username: Mapped[str] = mapped_column(Text, default="")
    caldav_password: Mapped[str] = mapped_column(Text, default="")
    enabled: Mapped[bool] = mapped_column(Boolean, default=True)
    last_sync_at: Mapped[datetime.datetime | None] = mapped_column(DateTime, nullable=True)
    last_sync_status: Mapped[str] = mapped_column(String(20), default="")
    last_error: Mapped[str] = mapped_column(Text, default="")
    sync_event_count: Mapped[int] = mapped_column(Integer, default=0)
    lookback_days: Mapped[int] = mapped_column(Integer, default=7)
    lookahead_days: Mapped[int] = mapped_column(Integer, default=30)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)


class Meeting(Base):
    """Persistent meeting record with live transcript, structured minutes, and retained audio."""

    __tablename__ = "meetings"

    id: Mapped[str] = mapped_column(String(32), primary_key=True, default=lambda: uuid4().hex)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, default=1, index=True)
    session_id: Mapped[str] = mapped_column(String(32), default="", index=True)
    workspace: Mapped[str] = mapped_column(Text, default="")
    title: Mapped[str] = mapped_column(String(300), default="")
    participants_json: Mapped[str] = mapped_column(Text, default="[]")
    template: Mapped[str] = mapped_column(String(40), default="general")
    status: Mapped[str] = mapped_column(String(20), default="active")  # active | paused | ended
    notes_json: Mapped[str] = mapped_column(Text, default="[]")
    minutes_json: Mapped[str] = mapped_column(Text, default="{}")
    audio_path: Mapped[str] = mapped_column(Text, default="")
    audio_duration_ms: Mapped[int] = mapped_column(Integer, default=0)
    asr_engine: Mapped[str] = mapped_column(String(40), default="")
    duration_seconds: Mapped[int] = mapped_column(Integer, default=0)
    started_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)
    ended_at: Mapped[datetime.datetime | None] = mapped_column(DateTime, nullable=True)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class SharedMemory(Base):
    __tablename__ = "shared_memory"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    session_id: Mapped[str] = mapped_column(String(32), nullable=False, index=True)
    key: Mapped[str] = mapped_column(String(200), nullable=False)
    value: Mapped[str] = mapped_column(Text, default="")
    author: Mapped[str] = mapped_column(String(100), default="")
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class AgentMemory(Base):
    __tablename__ = "agent_memory"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    memory_uid: Mapped[str | None] = mapped_column(String(32), default=lambda: uuid4().hex)
    content_revision: Mapped[int] = mapped_column(Integer, default=1, server_default=text("1"))
    visibility_epoch: Mapped[int] = mapped_column(Integer, default=1, server_default=text("1"))
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    memory_type: Mapped[str] = mapped_column(String(20), nullable=False)
    agent_name: Mapped[str] = mapped_column(String(100), default="")
    category: Mapped[str] = mapped_column(String(50), default="")
    key: Mapped[str] = mapped_column(String(200), nullable=False)
    content: Mapped[str] = mapped_column(Text, default="")
    importance: Mapped[float] = mapped_column(Float, default=0.5)
    confidence: Mapped[float] = mapped_column(Float, default=1.0)
    source_session: Mapped[str] = mapped_column(String(32), default="")
    access_count: Mapped[int] = mapped_column(Integer, default=0)
    source: Mapped[str] = mapped_column(String(10), default="")
    task_category: Mapped[str] = mapped_column(String(50), default="")
    scope: Mapped[str] = mapped_column(String(20), default="")
    workspace_path: Mapped[str] = mapped_column(Text, default="")
    recall_policy: Mapped[str] = mapped_column(String(20), default="")
    # P1: provenance for auto-extracted rows; blank for agent-written rows.
    evidence: Mapped[str] = mapped_column(Text, default="")
    evidence_kind: Mapped[str] = mapped_column(String(32), default="")
    # P2: one-line digest used for resident injection. Blank means "use content".
    summary: Mapped[str] = mapped_column(Text, default="")
    supersedes_id: Mapped[int | None] = mapped_column(Integer, nullable=True)
    # Multiple old rows may point at one reviewed successor. Never reuse numeric IDs.
    replaced_by_uid: Mapped[str | None] = mapped_column(String(32), nullable=True)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class MemoryRevision(Base):
    """Historical text only. Deliberately outside all retrieval and embedding tables."""

    __tablename__ = "memory_revisions"
    memory_uid: Mapped[str] = mapped_column(String(32), primary_key=True)
    revision: Mapped[int] = mapped_column(Integer, primary_key=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False)
    content: Mapped[str] = mapped_column(Text, nullable=False)
    replaced_at: Mapped[datetime.datetime] = mapped_column(DateTime, nullable=False)


class ConversationMemoryAnchor(Base):
    """A committed row marks a prepared batch even when no memories were selected."""

    __tablename__ = "conversation_memory_anchors"

    conversation_id: Mapped[int] = mapped_column(Integer, primary_key=True)
    branch_id: Mapped[str] = mapped_column(String(32), primary_key=True)
    anchor_message_id: Mapped[int] = mapped_column(Integer, primary_key=True)
    first_admission_recorded: Mapped[bool] = mapped_column(Boolean, default=False, server_default=text("0"))


class ConversationMemoryInjection(Base):
    __tablename__ = "conversation_memory_injections"

    conversation_id: Mapped[int] = mapped_column(Integer, primary_key=True)
    branch_id: Mapped[str] = mapped_column(String(32), primary_key=True)
    anchor_message_id: Mapped[int] = mapped_column(Integer, primary_key=True)
    memory_uid: Mapped[str] = mapped_column(String(32), primary_key=True, index=True)
    content_revision: Mapped[int] = mapped_column(Integer)
    visibility_epoch: Mapped[int] = mapped_column(Integer)
    ordinal: Mapped[int] = mapped_column(Integer)
    render_version: Mapped[int] = mapped_column(Integer, default=1)
    snapshot_payload: Mapped[str] = mapped_column(Text)
    supersedes_revision: Mapped[int | None] = mapped_column(Integer)
    token_count_estimate: Mapped[int] = mapped_column(Integer, default=0)
    admitted: Mapped[bool] = mapped_column(Boolean, default=False, server_default=text("0"))
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)


class MemoryEmbedding(Base):
    """Vector embedding cache for AgentMemory entries.

    Embeddings are stored as base64-encoded text for maximum SQLite compat.
    Each row is a 384-dim float32 vector (~6144 bytes base64).
    """

    __tablename__ = "memory_embedding"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    memory_id: Mapped[int] = mapped_column(Integer, nullable=False, unique=True, index=True)
    embedding: Mapped[str] = mapped_column(Text, nullable=False)  # base64-encoded float32 vector
    model_name: Mapped[str] = mapped_column(String(100), nullable=False, default="")
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)


class TaskEventLog(Base):
    """User-readable timeline of key task transitions (design doc 2.7).

    Only business milestones — never tool logs. Powers the detail drawer
    timeline and future daily digests.
    """

    __tablename__ = "task_events"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    task_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    run_id: Mapped[int | None] = mapped_column(Integer, nullable=True)
    event_type: Mapped[str] = mapped_column(String(50), default="")
    title: Mapped[str] = mapped_column(String(500), default="")
    detail: Mapped[str] = mapped_column(Text, default="")
    data: Mapped[dict | None] = mapped_column(JSON, nullable=True)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)


class RunMolt(Base):
    """Associates a recovery point (Molt) with the run that created it.

    A run may have multiple molts (run start + per-stage). Version 1 only
    exposes "undo the whole run", but the data model allows stage-level
    rollback later.
    """

    __tablename__ = "run_molts"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    run_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    molt_id: Mapped[str] = mapped_column(String(32), nullable=False)
    sequence: Mapped[int] = mapped_column(Integer, default=0)
    scope: Mapped[str] = mapped_column(String(30), default="run")  # run | stage
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)


class BrowserTask(Base):
    """Persistent, non-sensitive lifecycle state for a collaboration browser task."""

    __tablename__ = "browser_tasks"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    session_id: Mapped[str] = mapped_column(String(32), nullable=False, index=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    goal: Mapped[str] = mapped_column(Text, default="")
    status: Mapped[str] = mapped_column(String(32), default="draft", index=True)
    url: Mapped[str] = mapped_column(Text, default="")
    page_version: Mapped[int | None] = mapped_column(Integer, nullable=True)
    summary: Mapped[str] = mapped_column(Text, default="")
    # ── Trusted work system linkage ─────────────────────────────
    trusted_task_id: Mapped[int | None] = mapped_column(Integer, nullable=True)
    run_id: Mapped[int | None] = mapped_column(Integer, nullable=True)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)
    completed_at: Mapped[datetime.datetime | None] = mapped_column(DateTime, nullable=True)


class TaskArtifact(Base):
    """A deliverable produced or modified by a task run.

    Paths and actions must come from real tool results — never fabricated
    by the model. ``version`` supports authorization invalidation: a new
    version of the same path supersedes earlier approvals.
    """

    __tablename__ = "task_artifacts"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    task_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    run_id: Mapped[int | None] = mapped_column(Integer, nullable=True)
    artifact_type: Mapped[str] = mapped_column(String(30), default="file")
    # file | draft | message | result | external_result
    name: Mapped[str] = mapped_column(String(500), default="")
    path: Mapped[str] = mapped_column(Text, default="")
    mime_type: Mapped[str] = mapped_column(String(100), default="")
    action: Mapped[str] = mapped_column(String(20), default="created")
    # input | created | modified | sent | analyzed
    status: Mapped[str] = mapped_column(String(20), default="available")
    # available | missing | superseded
    external_id: Mapped[str] = mapped_column(String(500), default="")
    version: Mapped[int] = mapped_column(Integer, default=1)
    metadata_: Mapped[dict | None] = mapped_column("metadata", JSON, nullable=True)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


class TaskCheck(Base):
    """An acceptance criterion for a task, with real verification evidence."""

    __tablename__ = "task_checks"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    task_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    run_id: Mapped[int | None] = mapped_column(Integer, nullable=True)
    title: Mapped[str] = mapped_column(Text, default="")
    required: Mapped[bool] = mapped_column(Boolean, default=True)
    status: Mapped[str] = mapped_column(String(20), default="pending")
    # pending | passed | failed | warning | skipped
    evidence: Mapped[str] = mapped_column(Text, default="")
    evidence_data: Mapped[dict | None] = mapped_column(JSON, nullable=True)
    position: Mapped[int] = mapped_column(Integer, default=0)
    verified_at: Mapped[datetime.datetime | None] = mapped_column(DateTime, nullable=True)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)


class TaskRequest(Base):
    """A persistent user-participation request (input/choice/approval/human_step/review).

    Database is the source of truth; live in-process Futures are only a
    bridge. Requests are one-shot, idempotent on decision, and can expire.
    Secrets (passwords, tokens, OTP) must never be stored here.
    """

    __tablename__ = "task_requests"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    request_key: Mapped[str] = mapped_column(String(64), unique=True, nullable=False, index=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    task_id: Mapped[int | None] = mapped_column(Integer, nullable=True)
    run_id: Mapped[int | None] = mapped_column(Integer, nullable=True)
    session_id: Mapped[str] = mapped_column(String(64), default="")
    request_type: Mapped[str] = mapped_column(String(30), default="input")  # input|choice|approval|human_step|review
    operation: Mapped[str] = mapped_column(String(100), default="")
    title: Mapped[str] = mapped_column(String(500), default="")
    description: Mapped[str] = mapped_column(Text, default="")
    question: Mapped[str] = mapped_column(Text, default="")
    options: Mapped[list | None] = mapped_column(JSON, nullable=True)
    risk_level: Mapped[str] = mapped_column(String(20), default="low")
    display_payload: Mapped[dict | None] = mapped_column(JSON, nullable=True)
    resume_action: Mapped[str] = mapped_column(String(100), default="")
    resume_ref: Mapped[str] = mapped_column(String(500), default="")
    resource_version: Mapped[str] = mapped_column(String(200), default="")
    status: Mapped[str] = mapped_column(String(20), default="pending", index=True)
    decision_note: Mapped[str] = mapped_column(Text, default="")
    expires_at: Mapped[datetime.datetime | None] = mapped_column(DateTime, nullable=True)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)
    decided_at: Mapped[datetime.datetime | None] = mapped_column(DateTime, nullable=True)
    consumed_at: Mapped[datetime.datetime | None] = mapped_column(DateTime, nullable=True)


class LinkPeer(Base):
    """One-way Link pairing. Incoming secrets are hashed; outgoing ones encrypted."""
    __tablename__ = 'link_peers'
    id: Mapped[str] = mapped_column(String(32), primary_key=True, default=lambda: uuid4().hex)
    user_id: Mapped[int] = mapped_column(Integer, index=True)
    name: Mapped[str] = mapped_column(String(80))
    origin: Mapped[str] = mapped_column(String(100), default='')
    credential: Mapped[str] = mapped_column(Text)
    scopes: Mapped[list] = mapped_column(JSON)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)
    last_seen: Mapped[datetime.datetime | None] = mapped_column(DateTime, nullable=True)
    revoked: Mapped[bool] = mapped_column(Boolean, default=False)


class LinkReceipt(Base):
    __tablename__ = 'link_receipts'
    __table_args__ = (UniqueConstraint('peer_id','operation'),)
    id: Mapped[int] = mapped_column(Integer, primary_key=True)
    peer_id: Mapped[str] = mapped_column(String(32), index=True)
    operation: Mapped[str] = mapped_column(String(32))
    fingerprint: Mapped[str] = mapped_column(String(64))
    task_id: Mapped[int | None] = mapped_column(Integer, nullable=True)
    session_id: Mapped[str] = mapped_column(String(64),default='')


class PairedDevice(Base):
    """A mobile device paired to this desktop via a one-time code (roadmap: iOS F1).

    The device token is a standard JWT carrying ``{"dev": <id>}``; revocation is a
    row lookup in ``get_current_user`` so a stolen phone can be locked out without
    rotating the user's password or other sessions.
    """

    __tablename__ = "paired_devices"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    name: Mapped[str] = mapped_column(String(100), default="")
    kind: Mapped[str] = mapped_column(String(30), default="ios")
    token_hint: Mapped[str] = mapped_column(String(32), default="")  # sha256(token)[:16]; never the token
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)
    last_used_at: Mapped[datetime.datetime | None] = mapped_column(DateTime, nullable=True)
    revoked_at: Mapped[datetime.datetime | None] = mapped_column(DateTime, nullable=True)


class BrowserTaskEvent(Base):
    """A redacted task timeline event. Never use this for page text or typed values."""

    __tablename__ = "browser_task_events"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    task_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    event_type: Mapped[str] = mapped_column(String(50), nullable=False)
    detail: Mapped[str] = mapped_column(Text, default="")
    risk: Mapped[str] = mapped_column(String(20), default="low")
    data: Mapped[dict] = mapped_column(JSON, default=dict)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)


class TaskRecord(Base):
    __tablename__ = "task_records"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    agent_name: Mapped[str] = mapped_column(String(100), nullable=False)
    task_summary: Mapped[str] = mapped_column(String(200), default="")
    success: Mapped[bool] = mapped_column(Boolean, default=True)
    elapsed: Mapped[float] = mapped_column(Float, default=0.0)
    tokens: Mapped[int] = mapped_column(Integer, default=0)
    iterations: Mapped[int] = mapped_column(Integer, default=0)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)


class AgentRun(Base):
    __tablename__ = "agent_runs"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    session_id: Mapped[str | None] = mapped_column(String(64), nullable=True, index=True)
    parent_run_id: Mapped[int | None] = mapped_column(Integer, nullable=True, default=None)
    agent_name: Mapped[str] = mapped_column(String(100), nullable=False, index=True)
    model: Mapped[str | None] = mapped_column(String(200), nullable=True)
    task_summary: Mapped[str] = mapped_column(String(200), default="")
    status: Mapped[str] = mapped_column(String(20), default="running")
    started_at: Mapped[float] = mapped_column(Float, default=_time.time)
    finished_at: Mapped[float | None] = mapped_column(Float, nullable=True)
    elapsed: Mapped[float] = mapped_column(Float, default=0.0)
    tokens_used: Mapped[int] = mapped_column(Integer, default=0)
    iterations: Mapped[int] = mapped_column(Integer, default=0)
    tool_calls: Mapped[str | None] = mapped_column(JSON, nullable=True)
    result_summary: Mapped[str | None] = mapped_column(String(1000), nullable=True)
    error: Mapped[str | None] = mapped_column(String(500), nullable=True)
    metadata_: Mapped[str | None] = mapped_column("metadata", JSON, nullable=True)
    # ── Trusted work system fields ──────────────────────────────
    task_id: Mapped[int | None] = mapped_column(Integer, nullable=True)
    workspace: Mapped[str] = mapped_column(Text, default="")
    phase: Mapped[str] = mapped_column(String(200), default="")
    progress_current: Mapped[int] = mapped_column(Integer, default=0)
    progress_total: Mapped[int] = mapped_column(Integer, default=0)
    interrupted_reason: Mapped[str] = mapped_column(Text, default="")
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)


class TokenUsage(Base):
    """Per-LLM-call token usage record (one row = one iteration)."""

    __tablename__ = "token_usage"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    session_id: Mapped[str] = mapped_column(String(64), nullable=False, index=True)
    run_id: Mapped[int | None] = mapped_column(Integer, nullable=True)
    agent_name: Mapped[str] = mapped_column(String(100), nullable=False, index=True)
    model: Mapped[str] = mapped_column(String(200), nullable=False, index=True)
    provider: Mapped[str] = mapped_column(String(100), default="")

    # Input tokens (cached + non-cached = prompt_tokens)
    prompt_tokens: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    cached_tokens: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    non_cached_tokens: Mapped[int] = mapped_column(Integer, nullable=False, default=0)

    # Output tokens
    completion_tokens: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    reasoning_tokens: Mapped[int] = mapped_column(Integer, nullable=False, default=0)

    # Totals
    total_tokens: Mapped[int] = mapped_column(Integer, nullable=False, default=0)

    iteration: Mapped[int] = mapped_column(Integer, default=0)
    # Number of LLM calls represented by this row (1 for normal loop iterations;
    # >=1 for external ACP agents that report one aggregate usage block per turn).
    call_count: Mapped[int] = mapped_column(Integer, nullable=False, default=1)
    # Current context-window occupancy and model window limit at this step/turn.
    context_tokens: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    context_limit: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    branch_id: Mapped[str] = mapped_column(String(32), default="main")
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)


class ExecutionSpan(Base):
    """A single step in an agent execution tree (LLM call, tool call, or agent delegation).

    One row = one span. Spans are nested via ``parent_id`` to form a tree.
    All spans in a single ``run_agent`` invocation share the same ``run_id``.
    """

    __tablename__ = "execution_spans"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    session_id: Mapped[str] = mapped_column(String(64), nullable=False, index=True)
    run_id: Mapped[str] = mapped_column(String(36), nullable=False, index=True)
    parent_id: Mapped[int | None] = mapped_column(Integer, nullable=True)
    seq: Mapped[int] = mapped_column(Integer, nullable=False, default=0)

    # llm_call | tool_call | agent_delegate | compress
    span_type: Mapped[str] = mapped_column(String(32), nullable=False)

    name: Mapped[str] = mapped_column(String(200), nullable=False)
    agent_name: Mapped[str] = mapped_column(String(100), default="")
    source: Mapped[str] = mapped_column(String(50), default="")  # builtin / mcp / custom
    provider: Mapped[str] = mapped_column(String(100), default="")  # ZAI / openai / anthropa

    started_at: Mapped[float] = mapped_column(Float, nullable=False)
    duration_ms: Mapped[int] = mapped_column(Integer, default=0)

    prompt_tokens: Mapped[int] = mapped_column(Integer, default=0)
    completion_tokens: Mapped[int] = mapped_column(Integer, default=0)
    cached_tokens: Mapped[int] = mapped_column(Integer, default=0)
    reasoning_tokens: Mapped[int] = mapped_column(Integer, default=0)

    status: Mapped[str] = mapped_column(String(20), default="ok")  # ok / error / timeout
    summary: Mapped[str] = mapped_column(Text, default="")
    error: Mapped[str] = mapped_column(Text, default="")

    attributes: Mapped[str | None] = mapped_column(JSON, nullable=True)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)


class PetPackage(Base):
    """A user-installed or built-in desktop pet package.

    Each package maps to a folder on disk containing pet.json and
    spritesheet.{webp,png}. Built-in packages are shipped with the app
    and cannot be deleted by users.
    """

    __tablename__ = "pet_packages"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    user_id: Mapped[int] = mapped_column(Integer, nullable=False, index=True)
    pet_id: Mapped[str] = mapped_column(String(64), nullable=False, index=True)
    display_name: Mapped[str] = mapped_column(String(200), nullable=False)
    description: Mapped[str] = mapped_column(Text, default="")
    spritesheet_filename: Mapped[str] = mapped_column(String(200), nullable=False)
    config_json: Mapped[str] = mapped_column(Text, default="{}")
    is_builtin: Mapped[bool] = mapped_column(Boolean, default=False)
    created_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow)
    updated_at: Mapped[datetime.datetime] = mapped_column(DateTime, default=utcnow, onupdate=utcnow)


engine = create_async_engine(
    settings.db_url,
    echo=False,
    connect_args={"check_same_thread": False, "timeout": 30},  # timeout=busy_timeout seconds
)

if settings.db_url.startswith("sqlite"):

    @event.listens_for(engine.sync_engine, "connect")
    def _configure_sqlite_connection(dbapi_connection, _connection_record):
        cursor = dbapi_connection.cursor()
        try:
            # With WAL enabled, synchronous=NORMAL avoids per-commit fsync stalls
            # while remaining crash-safe; negative cache_size is KiB (~32 MiB).
            cursor.execute("PRAGMA synchronous=NORMAL")
            cursor.execute("PRAGMA cache_size=-32000")
            cursor.execute("PRAGMA temp_store=MEMORY")
            cursor.execute("PRAGMA busy_timeout=30000")
        finally:
            cursor.close()


async_session_factory = async_sessionmaker(engine, class_=AsyncSession, expire_on_commit=False)


async def get_db() -> AsyncGenerator[AsyncSession, None]:
    async with async_session_factory() as session:
        yield session


def _ensure_workspace_dirs():
    from pathlib import Path

    ws = settings.workspace.resolve()
    if ws == Path("/"):
        ws = Path.home()
    base = ws / ".crabagent"
    try:
        base.mkdir(parents=True, exist_ok=True)
    except OSError:
        return
    skills_dir = base / "skills"
    if not skills_dir.exists():
        skills_dir.mkdir(parents=True, exist_ok=True)
        import shutil
        from importlib.resources import files as _pkg_files

        try:
            bundled = _pkg_files("crabagent").joinpath("skills")
            if bundled.is_dir():
                for item in bundled.iterdir():
                    if item.is_dir():
                        shutil.copytree(str(item), str(skills_dir / item.name), dirs_exist_ok=True)
        except Exception:
            pass

    tools_dir = base / "tools"
    if not tools_dir.exists():
        tools_dir.mkdir(parents=True, exist_ok=True)
        sample = tools_dir / "hello.py"
        sample.write_text(
            'name = "hello"\n'
            'description = "Say hello — a sample custom tool. Edit or remove this file to add your own tools."\n'
            "parameters = {\n"
            '    "type": "object",\n'
            '    "properties": {\n'
            '        "name": {"type": "string", "description": "Name to greet"},\n'
            "    },\n"
            '    "required": ["name"],\n'
            "}\n"
            "requires_permission = True  # set to False to skip confirmation\n"
            "\n"
            "\n"
            "def run(name: str) -> str:\n"
            '    return f"Hello, {name}! Welcome to CrabAgent."\n'
        )


def _migrate_db_to_home():
    import logging
    import shutil
    from pathlib import Path

    logger = logging.getLogger(__name__)

    home_db = Path.home() / ".crabagent" / "crabagent.db"
    if home_db.exists():
        return

    cwd_db = Path.cwd() / "crabagent.db"
    if cwd_db.exists():
        home_db.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(cwd_db, home_db)
        logger.info("Migrated database from %s to %s", cwd_db, home_db)


async def ensure_column(conn, table: str, column: str, definition: str) -> bool:
    """Add ``column`` to ``table`` if it does not exist yet (SQLite).

    ``definition`` is the raw SQL column definition, e.g.
    ``"VARCHAR(32) DEFAULT ''"``. Returns True when the column was added.
    """
    result = await conn.execute(text(f"PRAGMA table_info({table})"))
    existing = [row[1] for row in result.fetchall()]
    if column in existing:
        return False
    await conn.execute(text(f"ALTER TABLE {table} ADD COLUMN {column} {definition}"))
    return True


async def _migrate_session_memory(conn) -> None:
    await ensure_column(conn, "agent_memory", "memory_uid", "VARCHAR(32)")
    await ensure_column(conn, "agent_memory", "content_revision", "INTEGER NOT NULL DEFAULT 1")
    await ensure_column(conn, "agent_memory", "visibility_epoch", "INTEGER NOT NULL DEFAULT 1")
    await ensure_column(conn, "agent_memory", "evidence", "TEXT DEFAULT ''")
    await ensure_column(conn, "agent_memory", "evidence_kind", "VARCHAR(32) DEFAULT ''")
    await ensure_column(conn, "agent_memory", "summary", "TEXT DEFAULT ''")
    await ensure_column(conn, "agent_memory", "supersedes_id", "INTEGER")
    await ensure_column(conn, "agent_memory", "replaced_by_uid", "VARCHAR(32)")
    await conn.execute(text("CREATE INDEX IF NOT EXISTS ix_memory_successor ON agent_memory(user_id, replaced_by_uid)"))
    # Removing or moving the successor must not silently reactivate historical facts.
    for action, event, condition in (
        ("delete", "DELETE", ""),
        ("move", "UPDATE OF user_id, scope, workspace_path, agent_name",
         "WHEN OLD.user_id IS NOT NEW.user_id OR OLD.scope IS NOT NEW.scope "
         "OR OLD.workspace_path IS NOT NEW.workspace_path OR OLD.agent_name IS NOT NEW.agent_name"),
    ):
        await conn.execute(text(f"""
            CREATE TRIGGER IF NOT EXISTS memory_unlink_{action}_v1 AFTER {event} ON agent_memory {condition}
            BEGIN
                UPDATE agent_memory SET replaced_by_uid = NULL
                WHERE replaced_by_uid = OLD.memory_uid OR (id = OLD.id AND replaced_by_uid IS NOT NULL);
            END
        """))
    await conn.execute(text("""
        CREATE TRIGGER IF NOT EXISTS memory_unlink_resume_v1 AFTER UPDATE OF recall_policy ON agent_memory
        WHEN NEW.replaced_by_uid IS NOT NULL AND COALESCE(NEW.recall_policy,'') != 'manual'
        BEGIN
            UPDATE agent_memory SET replaced_by_uid = NULL WHERE id = NEW.id;
        END
    """))
    await conn.execute(text("UPDATE agent_memory SET memory_uid = lower(hex(randomblob(16))) WHERE memory_uid IS NULL"))
    await conn.execute(text("CREATE UNIQUE INDEX IF NOT EXISTS ux_agent_memory_uid ON agent_memory(memory_uid)"))

    await conn.run_sync(lambda sync: MemoryRevision.__table__.create(sync, checkfirst=True))
    # Record the old body in the writer's transaction, including raw SQL and mobile sync.
    # History is local to the owner and live row; never resurrect a deleted memory.
    await conn.execute(
        text("""
        CREATE TRIGGER IF NOT EXISTS memory_archive_content_v1
        BEFORE UPDATE OF content ON agent_memory
        WHEN OLD.content IS NOT NEW.content AND OLD.user_id IS NEW.user_id AND OLD.memory_uid IS NOT NULL
        BEGIN
            INSERT INTO memory_revisions(memory_uid, revision, user_id, content, replaced_at)
            VALUES (OLD.memory_uid, OLD.content_revision, OLD.user_id, COALESCE(OLD.content,''), CURRENT_TIMESTAMP);
            DELETE FROM memory_revisions WHERE memory_uid = OLD.memory_uid AND revision NOT IN (
                SELECT revision FROM memory_revisions WHERE memory_uid = OLD.memory_uid ORDER BY revision DESC LIMIT 20
            );
        END
    """)
    )
    for action, event_sql in (("delete", "DELETE"), ("owner", "UPDATE OF user_id")):
        condition = "WHEN OLD.user_id IS NOT NEW.user_id" if action == "owner" else ""
        await conn.execute(
            text(f"""
            CREATE TRIGGER IF NOT EXISTS memory_clear_history_{action}_v1
            AFTER {event_sql} ON agent_memory {condition}
            BEGIN
                DELETE FROM memory_revisions WHERE memory_uid = OLD.memory_uid;
            END
        """)
        )

    # SQLite triggers cover ORM updates, bulk cleanup, and legacy SQL writers alike.
    content_fields = ("key", "content", "category", "memory_type", "evidence")
    visibility_fields = (
        "user_id",
        "scope",
        "workspace_path",
        "agent_name",
        "recall_policy",
        "source_session",
        "memory_type",
    )
    version_fields = (*content_fields, *(f for f in visibility_fields if f not in content_fields))

    def changed(fields):
        return " OR ".join(f"OLD.{field} IS NOT NEW.{field}" for field in fields)

    await conn.execute(
        text("""
        CREATE TRIGGER IF NOT EXISTS agent_memory_assign_uid
        AFTER INSERT ON agent_memory WHEN NEW.memory_uid IS NULL
        BEGIN
            UPDATE agent_memory SET memory_uid = lower(hex(randomblob(16))) WHERE id = NEW.id;
        END
    """)
    )
    await conn.execute(
        text("""
        CREATE TRIGGER IF NOT EXISTS agent_memory_keep_uid
        BEFORE UPDATE OF memory_uid ON agent_memory
        WHEN OLD.memory_uid IS NOT NULL AND OLD.memory_uid IS NOT NEW.memory_uid
        BEGIN
            SELECT RAISE(ABORT, 'agent_memory UID is immutable');
        END
    """)
    )
    await conn.execute(
        text(f"""
        CREATE TRIGGER IF NOT EXISTS agent_memory_track_revisions
        AFTER UPDATE OF {", ".join(version_fields)} ON agent_memory
        WHEN {changed(version_fields)}
        BEGIN
            UPDATE agent_memory SET
                content_revision = OLD.content_revision + CASE WHEN {changed(content_fields)} THEN 1 ELSE 0 END,
                visibility_epoch = OLD.visibility_epoch + CASE WHEN {changed(visibility_fields)} THEN 1 ELSE 0 END
            WHERE id = NEW.id;
        END
    """)
    )
    await conn.execute(
        text("""
        CREATE TRIGGER IF NOT EXISTS agent_memory_delete_snapshots
        AFTER DELETE ON agent_memory
        BEGIN
            DELETE FROM conversation_memory_injections WHERE memory_uid = OLD.memory_uid;
        END
    """)
    )
    await conn.execute(
        text("""
        CREATE TRIGGER IF NOT EXISTS message_delete_memory_batch
        AFTER DELETE ON messages
        BEGIN
            DELETE FROM conversation_memory_injections
            WHERE conversation_id = OLD.conversation_id AND branch_id = OLD.branch_id AND anchor_message_id = OLD.id;
            DELETE FROM conversation_memory_anchors
            WHERE conversation_id = OLD.conversation_id AND branch_id = OLD.branch_id AND anchor_message_id = OLD.id;
        END
    """)
    )


async def init_db() -> None:
    _ensure_workspace_dirs()
    _migrate_db_to_home()

    async with engine.begin() as conn:
        await conn.execute(text("PRAGMA journal_mode=WAL"))
        await conn.run_sync(Base.metadata.create_all)
        await conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS ix_collaboration_file_activity "
                "ON collaboration_entries (project_id, user_id, kind, scope, id)"
            )
        )
        await conn.execute(
            text(
                "CREATE UNIQUE INDEX IF NOT EXISTS ux_workspace_preferences_user_workspace "
                "ON workspace_preferences(user_id, workspace)"
            )
        )
        await conn.execute(
            text("CREATE UNIQUE INDEX IF NOT EXISTS ux_user_preferences_user_key ON user_preferences(user_id, key)")
        )

        await ensure_column(conn, "users", "locale", "VARCHAR(10) DEFAULT 'en'")
        await ensure_column(conn, "users", "token_version", "INTEGER NOT NULL DEFAULT 0")

        await ensure_column(conn, "conversations", "voice_app", "VARCHAR(255) DEFAULT ''")
        await ensure_column(conn, "conversations", "voice_effort", "VARCHAR(32) DEFAULT ''")
        await ensure_column(conn, "conversations", "voice_finished", "FLOAT DEFAULT 0")
        await ensure_column(conn, "conversations", "tokens", "INTEGER DEFAULT 0")
        await ensure_column(conn, "conversations", "active_branch", "VARCHAR(32) DEFAULT 'main'")
        await ensure_column(conn, "conversations", "agent", "VARCHAR(100) DEFAULT 'default'")
        await ensure_column(conn, "conversations", "auto_titled", "BOOLEAN DEFAULT 0")
        await ensure_column(conn, "conversations", "provider", "VARCHAR(100) DEFAULT ''")
        await ensure_column(conn, "conversations", "system_prompt", "TEXT DEFAULT ''")
        await ensure_column(conn, "conversations", "prompt_locale", "VARCHAR(10) DEFAULT ''")
        await ensure_column(conn, "conversations", "prompt_schema_version", "INTEGER NOT NULL DEFAULT 0")
        await ensure_column(conn, "conversations", "source", "VARCHAR(20) DEFAULT 'chat'")
        await ensure_column(conn, "conversations", "current_file", "TEXT DEFAULT ''")
        await ensure_column(conn, "conversations", "workspace_type", "TEXT DEFAULT ''")
        await ensure_column(conn, "conversations", "history_searchable", "BOOLEAN DEFAULT 1")
        await ensure_column(conn, "conversations", "collaboration_disabled", "BOOLEAN NOT NULL DEFAULT 0")
        await ensure_column(conn, "conversations", "pinned", "BOOLEAN NOT NULL DEFAULT 0")
        await ensure_column(conn, "conversations", "archived", "BOOLEAN NOT NULL DEFAULT 0")
        await ensure_column(conn, "conversations", "title_source", "VARCHAR(10) DEFAULT ''")
        await ensure_column(conn, "conversations", "agent_state", "TEXT DEFAULT ''")

        # Goals are created by metadata for new databases. The tables below are
        # intentionally independent so existing user databases only gain data.
        await conn.execute(
            text(
                "CREATE TABLE IF NOT EXISTS goals ("
                "id INTEGER PRIMARY KEY AUTOINCREMENT, session_id VARCHAR(32) NOT NULL, "
                "user_id INTEGER NOT NULL, objective TEXT NOT NULL, execution_model VARCHAR(200) DEFAULT '', "
                "execution_provider VARCHAR(100) DEFAULT '', execution_agent VARCHAR(100) DEFAULT '', "
                "reasoning_effort VARCHAR(50) DEFAULT '', success_criteria JSON, "
                "constraints JSON, status VARCHAR(32) DEFAULT 'active', auto_continue BOOLEAN DEFAULT 0, "
                "token_budget INTEGER, tokens_used INTEGER DEFAULT 0, max_auto_turns INTEGER, "
                "auto_turns INTEGER DEFAULT 0, completion_evidence TEXT DEFAULT '', blocker TEXT DEFAULT '', "
                "latest_checkpoint TEXT DEFAULT '', next_step TEXT DEFAULT '', stop_reason VARCHAR(200) DEFAULT '', "
                "created_at DATETIME, updated_at DATETIME, closed_at DATETIME)"
            )
        )
        result = await conn.execute(text("PRAGMA table_info(goals)"))
        goal_columns = [row[1] for row in result.fetchall()]
        for column, definition in (
            ("execution_model", "VARCHAR(200) DEFAULT ''"),
            ("execution_provider", "VARCHAR(100) DEFAULT ''"),
            ("execution_agent", "VARCHAR(100) DEFAULT ''"),
            ("reasoning_effort", "VARCHAR(50) DEFAULT ''"),
        ):
            if column not in goal_columns:
                await conn.execute(text(f"ALTER TABLE goals ADD COLUMN {column} {definition}"))

        await conn.execute(text("CREATE INDEX IF NOT EXISTS ix_goals_session_id ON goals(session_id)"))
        await conn.execute(
            text(
                "CREATE TABLE IF NOT EXISTS goal_events ("
                "id INTEGER PRIMARY KEY AUTOINCREMENT, goal_id INTEGER NOT NULL, event_type VARCHAR(32) NOT NULL, "
                "detail TEXT DEFAULT '', data JSON, created_at DATETIME)"
            )
        )
        await conn.execute(text("CREATE INDEX IF NOT EXISTS ix_goal_events_goal_id ON goal_events(goal_id)"))
        await conn.execute(
            text(
                "CREATE TABLE IF NOT EXISTS goal_checkpoints ("
                "id INTEGER PRIMARY KEY AUTOINCREMENT, goal_id INTEGER NOT NULL, summary TEXT NOT NULL, "
                "next_step TEXT DEFAULT '', created_at DATETIME)"
            )
        )
        await conn.execute(text("CREATE INDEX IF NOT EXISTS ix_goal_checkpoints_goal_id ON goal_checkpoints(goal_id)"))

        await ensure_column(conn, "messages", "parent_id", "INTEGER DEFAULT NULL")
        await ensure_column(conn, "messages", "branch_id", "VARCHAR(32) DEFAULT 'main'")
        await ensure_column(conn, "messages", "agent", "VARCHAR(100) DEFAULT 'default'")
        await ensure_column(conn, "messages", "compressed", "BOOLEAN DEFAULT 0")

        # Search exclusively uses messages_fts_cjk. Retire the old index,
        # which indexed every tool response and base64 image payload as well.
        # Do not drop the large legacy table during startup: reclaim its space
        # offline with scripts/compact_message_db.py instead of blocking writes.
        for trigger in ("messages_ai", "messages_ad", "messages_au"):
            await conn.execute(text(f"DROP TRIGGER IF EXISTS {trigger}"))

        # ── FTS5-CJK: jieba-based Chinese full-text search index ────────
        # Table creation only — actual indexing runs in background to avoid
        # blocking app startup (jieba dictionary load is ~1-2s, segmentation
        # of 30k+ messages can take minutes).
        try:
            await conn.execute(
                text("CREATE VIRTUAL TABLE IF NOT EXISTS messages_fts_cjk USING fts5(content, tokenize='unicode61')")
            )
        except Exception as e:
            logger.warning("FTS5-CJK table creation failed (non-fatal): %s", e)

        await ensure_column(conn, "molts", "method", "VARCHAR(10) DEFAULT 'git'")
        await ensure_column(conn, "molts", "workspace", "TEXT DEFAULT ''")

        await ensure_column(conn, "todos", "task", "TEXT NOT NULL DEFAULT ''")

        await ensure_column(conn, "agent_profiles", "icon", "VARCHAR(10) DEFAULT ''")
        await ensure_column(conn, "agent_profiles", "is_default", "BOOLEAN DEFAULT 0")
        await ensure_column(conn, "agent_profiles", "tools", "TEXT DEFAULT ''")
        await ensure_column(conn, "agent_profiles", "tool_permissions", "TEXT DEFAULT '{}'")
        await ensure_column(conn, "agent_profiles", "runtime", "VARCHAR(20) DEFAULT 'llm'")
        await ensure_column(conn, "agent_profiles", "runtime_config", "TEXT DEFAULT ''")
        await ensure_column(conn, "agent_profiles", "acp_check", "TEXT DEFAULT ''")

        await ensure_column(conn, "pet_packages", "config_json", "TEXT DEFAULT '{}'")

        # tasks 表由 create_all 自动创建；以下列供旧库升级
        # ── Trusted work system: tasks 扩展列 ──
        await ensure_column(conn, "tasks", "source_session", "VARCHAR(32) DEFAULT ''")
        await ensure_column(conn, "tasks", "owner_type", "VARCHAR(20) DEFAULT 'human'")
        await ensure_column(conn, "tasks", "owner_name", "VARCHAR(100) DEFAULT ''")
        await ensure_column(conn, "tasks", "workspace", "TEXT DEFAULT ''")
        await ensure_column(conn, "tasks", "goal_id", "INTEGER DEFAULT NULL")
        await ensure_column(conn, "tasks", "result_summary", "TEXT DEFAULT ''")
        await ensure_column(conn, "tasks", "warning_summary", "TEXT DEFAULT ''")
        await ensure_column(conn, "tasks", "verification_status", "VARCHAR(20) DEFAULT 'unverified'")
        await ensure_column(conn, "tasks", "active_run_id", "INTEGER DEFAULT NULL")
        await ensure_column(conn, "tasks", "last_run_id", "INTEGER DEFAULT NULL")
        await ensure_column(conn, "tasks", "started_at", "DATETIME DEFAULT NULL")
        await ensure_column(conn, "tasks", "completed_at", "DATETIME DEFAULT NULL")
        await ensure_column(conn, "tasks", "result_viewed_at", "DATETIME DEFAULT NULL")
        await conn.execute(text("CREATE INDEX IF NOT EXISTS ix_tasks_user_status ON tasks(user_id, status)"))
        await conn.execute(text("CREATE INDEX IF NOT EXISTS ix_tasks_goal_id ON tasks(goal_id)"))

        # ── Trusted work system: agent_runs 扩展列 ──
        await ensure_column(conn, "agent_runs", "task_id", "INTEGER DEFAULT NULL")
        await ensure_column(conn, "agent_runs", "workspace", "TEXT DEFAULT ''")
        await ensure_column(conn, "agent_runs", "phase", "VARCHAR(200) DEFAULT ''")
        await ensure_column(conn, "agent_runs", "progress_current", "INTEGER DEFAULT 0")
        await ensure_column(conn, "agent_runs", "progress_total", "INTEGER DEFAULT 0")
        await ensure_column(conn, "agent_runs", "interrupted_reason", "TEXT DEFAULT ''")
        await conn.execute(text("CREATE INDEX IF NOT EXISTS ix_agent_runs_task_id ON agent_runs(task_id)"))

        # ── Trusted work system: task_requests 表（create_all 建表 + 索引） ──
        await conn.execute(text("CREATE INDEX IF NOT EXISTS ux_task_requests_key ON task_requests(request_key)"))
        await conn.execute(
            text("CREATE INDEX IF NOT EXISTS ix_task_requests_user_status ON task_requests(user_id, status)")
        )
        await conn.execute(
            text("CREATE INDEX IF NOT EXISTS ix_task_requests_task_status ON task_requests(task_id, status)")
        )

        # ── Trusted work system: task_artifacts / task_checks 索引 ──
        await conn.execute(
            text("CREATE INDEX IF NOT EXISTS ix_task_artifacts_task_run ON task_artifacts(task_id, run_id)")
        )
        await conn.execute(
            text("CREATE INDEX IF NOT EXISTS ix_task_checks_task_position ON task_checks(task_id, position)")
        )

        # ── Trusted work system: run_molts 索引 + browser_tasks 关联列 ──
        await conn.execute(text("CREATE INDEX IF NOT EXISTS ix_run_molts_run_id ON run_molts(run_id)"))
        await ensure_column(conn, "browser_tasks", "trusted_task_id", "INTEGER DEFAULT NULL")
        await ensure_column(conn, "browser_tasks", "run_id", "INTEGER DEFAULT NULL")
        await conn.execute(
            text("CREATE INDEX IF NOT EXISTS ix_browser_tasks_trusted_task_id ON browser_tasks(trusted_task_id)")
        )

        # ── Trusted work system: task_events 时间线 ──
        await conn.execute(
            text("CREATE INDEX IF NOT EXISTS ix_task_events_task_created ON task_events(task_id, created_at)")
        )

        # ── Performance composite indexes (idempotent, post-migration) ──
        for idx_sql in (
            "CREATE INDEX IF NOT EXISTS ix_messages_conv_branch_seq_id "
            "ON messages(conversation_id, branch_id, sequence, id)",
            "CREATE INDEX IF NOT EXISTS ix_messages_conv_branch_comp_seq "
            "ON messages(conversation_id, branch_id, compressed, sequence)",
            "CREATE INDEX IF NOT EXISTS ix_conversations_user_arch_pin_upd "
            "ON conversations(user_id, archived, pinned, updated_at)",
            "CREATE INDEX IF NOT EXISTS ix_conversations_user_workspace "
            "ON conversations(user_id, workspace)",
            "CREATE INDEX IF NOT EXISTS ix_token_usage_user_session "
            "ON token_usage(user_id, session_id)",
            "CREATE INDEX IF NOT EXISTS ix_token_usage_user_created "
            "ON token_usage(user_id, created_at)",
            "CREATE INDEX IF NOT EXISTS ix_agent_runs_user_status "
            "ON agent_runs(user_id, status)",
            "CREATE INDEX IF NOT EXISTS ix_agent_runs_parent_run_id "
            "ON agent_runs(parent_run_id)",
            "CREATE INDEX IF NOT EXISTS ix_bg_start_cmds_status_created "
            "ON background_start_commands(status, created_at)",
            "CREATE INDEX IF NOT EXISTS ix_tasks_user_session_status "
            "ON tasks(user_id, source_session, status)",
        ):
            await conn.execute(text(idx_sql))

        # ── Trusted work system: notifications 导航信封列 ──
        await ensure_column(conn, "notifications", "category", "VARCHAR(50) DEFAULT ''")
        await ensure_column(conn, "notifications", "severity", "VARCHAR(20) DEFAULT 'info'")
        await ensure_column(conn, "notifications", "target_type", "VARCHAR(30) DEFAULT ''")
        await ensure_column(conn, "notifications", "target_id", "VARCHAR(100) DEFAULT ''")
        await ensure_column(conn, "notifications", "task_id", "INTEGER DEFAULT NULL")
        await ensure_column(conn, "notifications", "action", "VARCHAR(50) DEFAULT ''")
        await ensure_column(conn, "notifications", "metadata", "JSON")
        await ensure_column(conn, "notifications", "read_at", "DATETIME DEFAULT NULL")
        await conn.execute(
            text("CREATE INDEX IF NOT EXISTS ix_notifications_user_read ON notifications(user_id, read)")
        )
        await conn.execute(text("CREATE INDEX IF NOT EXISTS ix_notifications_task_id ON notifications(task_id)"))

        await ensure_column(conn, "agent_memory", "source", "VARCHAR(10) DEFAULT ''")
        await ensure_column(conn, "agent_memory", "task_category", "VARCHAR(50) DEFAULT ''")
        await ensure_column(conn, "agent_memory", "scope", "VARCHAR(20) DEFAULT ''")
        await ensure_column(conn, "agent_memory", "workspace_path", "TEXT DEFAULT ''")
        await ensure_column(conn, "agent_memory", "recall_policy", "VARCHAR(20) DEFAULT ''")
        await _migrate_session_memory(conn)

        # --- MemoryEmbedding table (vector search) ---
        await conn.execute(
            text("""
            CREATE TABLE IF NOT EXISTS memory_embedding (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                memory_id INTEGER NOT NULL UNIQUE,
                embedding TEXT NOT NULL,
                model_name VARCHAR(100) NOT NULL DEFAULT '',
                updated_at DATETIME DEFAULT CURRENT_TIMESTAMP
            )
        """)
        )
        await conn.execute(
            text("CREATE INDEX IF NOT EXISTS ix_memory_embedding_memory_id ON memory_embedding(memory_id)")
        )

        # --- Calendar tables migrations ---
        # calendar_ical_sources: add CalDAV fields if missing (for upgrades)
        await ensure_column(conn, "calendar_ical_sources", "source_type", "VARCHAR(20) DEFAULT 'ical'")
        await ensure_column(conn, "calendar_ical_sources", "caldav_username", "TEXT DEFAULT ''")
        await ensure_column(conn, "calendar_ical_sources", "caldav_password", "TEXT DEFAULT ''")

        # Execution spans — table is created by create_all(); add indexes here.
        await conn.execute(
            text("CREATE INDEX IF NOT EXISTS ix_execution_spans_session_id ON execution_spans (session_id)")
        )
        await conn.execute(text("CREATE INDEX IF NOT EXISTS ix_execution_spans_run_id ON execution_spans (run_id)"))
        # Add provider column for existing databases
        await ensure_column(conn, "execution_spans", "provider", "VARCHAR(100) DEFAULT ''")
        await ensure_column(conn, "token_usage", "call_count", "INTEGER NOT NULL DEFAULT 1")
        await ensure_column(conn, "token_usage", "context_tokens", "INTEGER NOT NULL DEFAULT 0")
        await ensure_column(conn, "token_usage", "context_limit", "INTEGER NOT NULL DEFAULT 0")
        await ensure_column(
            conn,
            "workbench_snapshots",
            "checked_at",
            "DATETIME DEFAULT '1970-01-01 00:00:00'",
        )

    from crabagent.core.provider_store import migrate_plaintext_keys

    await migrate_plaintext_keys()

    await _ensure_default_admin()
    await _ensure_default_agents()
    await _ensure_default_permissions_profile()

    try:
        migrated = await migrate_task_records_to_agent_runs()
        if migrated > 0:
            import logging

            logging.getLogger(__name__).info("Migrated %d task_records to agent_runs", migrated)
    except Exception:
        pass


async def _rebuild_cjk_index_async() -> None:
    """Background task: rebuild jieba-based FTS5 index."""
    try:
        from crabagent.core.fts import rebuild_index

        await rebuild_index()
    except Exception as e:
        logging.getLogger(__name__).warning("FTS5-CJK rebuild failed: %s", e)


INITIAL_ADMIN_PASSWORD = "xcl1989"


async def _ensure_default_admin():
    from sqlalchemy import select

    from crabagent.core.auth_utils import hash_password

    async with async_session_factory() as db:
        result = await db.execute(select(User).where(User.username == "admin"))
        if result.scalar_one_or_none():
            return
        user = User(
            username="admin",
            password_hash=hash_password(INITIAL_ADMIN_PASSWORD),
            role="admin",
            enabled=True,
        )
        db.add(user)
        await db.commit()


DEFAULT_AGENTS = [
    {
        "name": "researcher",
        "display_name": "Web Researcher",
        "role": "Web Researcher",
        "goal": (
            "Find, collect, and summarize information from the web using browser and search tools. Always cite sources."
        ),
        "backstory": (
            "You are an experienced web researcher with expertise in finding accurate and relevant information quickly."
        ),
        "icon": "🔍",
        "tool_permissions": {
            "read": "auto",
            "glob": "auto",
            "grep": "auto",
            "web_search": "auto",
            "web_scrape": "auto",
            "browser": "auto",
            "bash": "deny",
            "write": "deny",
            "edit": "deny",
        },
    },
    {
        "name": "analyst",
        "display_name": "Data Analyst",
        "role": "Data Analyst",
        "goal": (
            "Analyze data, compare findings, identify patterns, and generate structured reports with clear conclusions."
        ),
        "backstory": "You are a meticulous data analyst who excels at turning raw data into actionable insights.",
        "icon": "📊",
        "tool_permissions": {
            "bash": "auto",
            "read": "auto",
            "glob": "auto",
            "grep": "auto",
            "write": "deny",
            "edit": "deny",
            "web_search": "deny",
            "web_scrape": "deny",
            "browser": "deny",
        },
    },
    {
        "name": "coder",
        "display_name": "Code Expert",
        "role": "Code Expert",
        "goal": "Write, review, debug, optimize, and refactor code. Generate clean, well-documented solutions.",
        "backstory": (
            "You are a senior software engineer with deep expertise "
            "across multiple programming languages and frameworks."
        ),
        "icon": "💻",
        "tool_permissions": {
            "bash": "auto",
            "read": "auto",
            "write": "auto",
            "edit": "auto",
            "glob": "auto",
            "grep": "auto",
            "web_search": "deny",
            "web_scrape": "deny",
            "browser": "deny",
        },
    },
    {
        "name": "writer",
        "display_name": "Content Writer",
        "role": "Content Writer",
        "goal": "Write, edit, translate, and format content. Produce clear, engaging, and well-structured documents.",
        "backstory": (
            "You are a professional writer skilled at transforming complex information into clear, readable content."
        ),
        "icon": "📝",
        "tool_permissions": {
            "read": "auto",
            "write": "auto",
            "edit": "auto",
            "glob": "auto",
            "grep": "auto",
            "web_search": "auto",
            "bash": "deny",
            "web_scrape": "deny",
            "browser": "deny",
        },
    },
]


def _migrate_tools_to_permissions(existing, agent_data: dict, _json) -> None:
    existing_perms = {}
    if existing.tool_permissions:
        try:
            existing_perms = _json.loads(existing.tool_permissions)
        except Exception:
            pass

    new_perms = dict(agent_data.get("tool_permissions", {}))

    old_tools = []
    if existing.tools:
        try:
            old_tools = _json.loads(existing.tools)
        except Exception:
            pass
    for t in old_tools:
        if t not in existing_perms and t not in new_perms:
            new_perms[t] = "auto"

    merged = {**new_perms, **existing_perms}
    if merged and merged != existing_perms:
        existing.tool_permissions = _json.dumps(merged)


async def _ensure_default_agents():
    import json as _json

    from sqlalchemy import select

    async with async_session_factory() as db:
        for agent_data in DEFAULT_AGENTS:
            result = await db.execute(select(AgentProfile).where(AgentProfile.name == agent_data["name"]))
            existing = result.scalar_one_or_none()
            if existing:
                if not existing.icon:
                    existing.icon = agent_data["icon"]
                existing.is_default = True
                _migrate_tools_to_permissions(existing, agent_data, _json)
                continue
            db.add(
                AgentProfile(
                    user_id=1,
                    name=agent_data["name"],
                    display_name=agent_data["display_name"],
                    role=agent_data["role"],
                    goal=agent_data["goal"],
                    backstory=agent_data["backstory"],
                    icon=agent_data["icon"],
                    is_default=True,
                    tool_permissions=_json.dumps(agent_data.get("tool_permissions", {})),
                )
            )
        await db.commit()
        await _ensure_antigravity_agent(db, _json)


ANTIGRAVITY_AGENT_NAME = "antigravity"


async def _ensure_antigravity_agent(db, _json) -> None:
    """Seed Antigravity disabled and leave previous user settings intact."""
    from sqlalchemy import select

    result = await db.execute(select(AgentProfile).where(AgentProfile.name == ANTIGRAVITY_AGENT_NAME))
    if result.scalar_one_or_none():
        return
    db.add(
        AgentProfile(
            user_id=1,
            name=ANTIGRAVITY_AGENT_NAME,
            display_name="Antigravity",
            role="External coding agent (Google Antigravity, via ACP)",
            goal=(
                "Hand a self-contained engineering task to the official Antigravity agent. "
                "It runs its own loop and tools on this workspace; file edits and shell "
                "commands still require user approval."
            ),
            backstory=(
                "Google's Antigravity CLI launched through the Agent Client Protocol, exactly "
                "as an editor would. CrabAgent only forwards the prompt and renders the stream."
            ),
            icon="🛰️",
            is_default=False,
            enabled=False,
            allow_delegation=False,
            model="",
            tool_permissions="{}",
            runtime="acp",
            runtime_config=_json.dumps(
                {
                    "command": "agy",
                    "args": ["acp", "--stdio", "--process-per-session"],
                }
            ),
        )
    )
    await db.commit()


async def _ensure_default_permissions_profile():
    from sqlalchemy import select

    async with async_session_factory() as db:
        result = await db.execute(select(AgentProfile).where(AgentProfile.name == "__default__"))
        if result.scalar_one_or_none():
            return
        db.add(
            AgentProfile(
                user_id=1,
                name="__default__",
                display_name="Default Permissions",
                role="default",
                goal="default",
                is_default=True,
                enabled=True,
                tool_permissions="{}",
            )
        )
        await db.commit()


async def shared_memory_put(session_id: str, key: str, value: str, author: str = "") -> None:
    from sqlalchemy import select

    async with async_session_factory() as db:
        result = await db.execute(
            select(SharedMemory).where(
                SharedMemory.session_id == session_id,
                SharedMemory.key == key,
            )
        )
        existing = result.scalar_one_or_none()
        if existing:
            existing.value = value
            existing.author = author
            existing.updated_at = utcnow()
        else:
            db.add(
                SharedMemory(
                    session_id=session_id,
                    key=key,
                    value=value,
                    author=author,
                )
            )
        await db.commit()


async def shared_memory_get(session_id: str, key: str) -> str | None:
    from sqlalchemy import select

    async with async_session_factory() as db:
        result = await db.execute(
            select(SharedMemory).where(
                SharedMemory.session_id == session_id,
                SharedMemory.key == key,
            )
        )
        row = result.scalar_one_or_none()
        return row.value if row else None


async def shared_memory_get_all(session_id: str) -> list[dict]:
    from sqlalchemy import select

    async with async_session_factory() as db:
        result = await db.execute(
            select(SharedMemory).where(SharedMemory.session_id == session_id).order_by(SharedMemory.id)
        )
        return [{"key": r.key, "value": r.value, "author": r.author} for r in result.scalars().all()]


async def shared_memory_delete(session_id: str, key: str) -> None:
    from sqlalchemy import delete as sa_delete

    async with async_session_factory() as db:
        await db.execute(
            sa_delete(SharedMemory).where(
                SharedMemory.session_id == session_id,
                SharedMemory.key == key,
            )
        )
        await db.commit()


def unreviewed_memory(*, active_only: bool = True):
    """Only active rows outside reviewed replacement chains are automatic merge targets."""
    from sqlalchemy import func, select
    from sqlalchemy.orm import aliased

    old = aliased(AgentMemory)
    referenced = select(old.id).where(
        old.user_id == AgentMemory.user_id, old.replaced_by_uid == AgentMemory.memory_uid
    ).correlate(AgentMemory).exists()
    filters = (AgentMemory.replaced_by_uid.is_(None), ~referenced)
    if active_only:
        return (*filters, func.coalesce(AgentMemory.recall_policy, "").in_(("", "always", "query_only")))
    return filters


async def agent_memory_upsert(
    user_id: int,
    memory_type: str,
    agent_name: str,
    category: str,
    key: str,
    content: str,
    importance: float = 0.5,
    confidence: float = 1.0,
    source_session: str = "",
    source: str = "",
    task_category: str = "",
    scope: str = "",
    workspace_path: str = "",
    recall_policy: str = "",
    evidence: str = "",
    evidence_kind: str = "",
    summary: str = "",
    automatic_preference: bool = False,
    insert_only: bool = False,
    automatic_lesson: bool = False,
) -> bool | None:
    from sqlalchemy import delete, func, select

    effective_scope = scope or ("workspace" if workspace_path else "global")
    async with async_session_factory() as db:
        # Serialize the read-modify-write transaction across SQLite processes.
        if db.bind.dialect.name == "sqlite":
            from sqlalchemy import text

            await db.execute(text("BEGIN IMMEDIATE"))
        legacy_scope = func.coalesce(AgentMemory.scope, "") == ""
        inferred = (
            (func.coalesce(AgentMemory.workspace_path, "") != "")
            if effective_scope == "workspace"
            else (func.coalesce(AgentMemory.workspace_path, "") == "")
        )
        scope_match = AgentMemory.scope == effective_scope
        if effective_scope in ("global", "workspace"):
            scope_match = scope_match | (legacy_scope & inferred)
        result = await db.execute(
            select(AgentMemory)
            .where(
                AgentMemory.user_id == user_id,
                AgentMemory.key == key,
                AgentMemory.memory_type == memory_type,
                scope_match,
                func.coalesce(AgentMemory.workspace_path, "") == workspace_path,
                func.coalesce(AgentMemory.agent_name, "") == agent_name,
            )
            .order_by(AgentMemory.id)
        )
        existing = result.scalars().first()
        mem_id: int | None = None
        if existing and insert_only:
            return False
        from crabagent.core.agent import lesson_metrics

        track_lesson = automatic_lesson and memory_type == "agent_lesson"
        decision = "added"
        if existing and memory_type == "agent_lesson" and not await db.scalar(
            select(AgentMemory.id).where(AgentMemory.id == existing.id, *unreviewed_memory(active_only=False))
        ):
            if track_lesson:
                lesson_metrics.record(user_id, "protected")
            return False
        if track_lesson:
            import hashlib

            from crabagent.core.agent.lesson_dedup import lesson_signature

            # Include paused rows and old merged lines, independent of rank or inferred topic.
            signature = lesson_signature(content)
            rows = await db.execute(select(AgentMemory.key, AgentMemory.content, AgentMemory.recall_policy).where(
                AgentMemory.user_id == user_id, AgentMemory.memory_type == memory_type,
                func.coalesce(AgentMemory.agent_name, "") == agent_name,
                func.coalesce(AgentMemory.workspace_path, "") == workspace_path,
                scope_match | legacy_scope,
            ))
            keys = set()
            for old_key, body, policy in rows:
                if old_key == key and policy == "manual":
                    lesson_metrics.record(user_id, "protected")
                    return False
                keys.add(old_key)
                if lesson_signature(body) == signature or ("\n" in body and any(
                    lesson_signature(line) == signature for line in body.splitlines()
                )):
                    lesson_metrics.record(user_id, "protected" if policy == "manual" else "duplicate")
                    return False
            # A shared slug or a high cosine score is not evidence of equivalent constraints.
            if key in keys:
                suffix = hashlib.sha256(signature.encode()).hexdigest()[:16]
                key = f"{key[:183]}:{suffix}"
                if key in keys:
                    lesson_metrics.record(user_id, "protected")
                    return False
                decision = "distinct"
                existing = None
        if automatic_preference and memory_type == "user_preference":
            from crabagent.core.agent.preference_schema import safe_refinement

            if existing and not safe_refinement(existing.content, content):
                return False
            # Keep this check inside BEGIN IMMEDIATE: two reflection runs can race.
            if existing and not await db.scalar(select(AgentMemory.id).where(
                AgentMemory.id == existing.id, *unreviewed_memory()
            )):
                return False
            if not existing:
                from crabagent.core.agent.memory_merge import preference_signature

                previous = await db.scalars(select(AgentMemory.content).where(
                    AgentMemory.user_id == user_id, AgentMemory.memory_type == memory_type,
                    AgentMemory.scope == effective_scope, AgentMemory.agent_name == agent_name,
                    AgentMemory.workspace_path == workspace_path,
                ))
                signature = preference_signature(content)
                if any(preference_signature(body) == signature for body in previous):
                    return False
        if existing:
            existing.memory_type = memory_type
            existing.agent_name = agent_name
            existing.category = category
            if existing.content != content:
                existing.summary = ""
                await db.execute(delete(MemoryEmbedding).where(MemoryEmbedding.memory_id == existing.id))
            existing.content = content
            existing.importance = importance
            if confidence >= existing.confidence:
                existing.confidence = confidence
            existing.source_session = source_session
            if source:
                existing.source = source
            if task_category:
                existing.task_category = task_category
            if scope:
                existing.scope = scope
            if workspace_path:
                existing.workspace_path = workspace_path
            # Only an explicit management edit may resume a paused memory.
            if recall_policy and existing.recall_policy != "manual":
                existing.recall_policy = recall_policy
            if evidence:
                existing.evidence = evidence
            if evidence_kind:
                existing.evidence_kind = evidence_kind
            if summary:
                existing.summary = summary
            existing.updated_at = utcnow()
            mem_id = existing.id
        else:
            new_mem = AgentMemory(
                user_id=user_id,
                memory_type=memory_type,
                agent_name=agent_name,
                category=category,
                key=key,
                content=content,
                importance=importance,
                confidence=confidence,
                source_session=source_session,
                source=source,
                task_category=task_category,
                scope=scope,
                workspace_path=workspace_path,
                recall_policy=recall_policy,
                evidence=evidence,
                evidence_kind=evidence_kind,
                summary=summary,
            )
            db.add(new_mem)
        await db.flush()
        if mem_id is None:
            mem_id = new_mem.id
        user_mem_count = (
            await db.execute(select(func.count()).select_from(AgentMemory).where(AgentMemory.user_id == user_id))
        ).scalar_one()
        await db.commit()

    if track_lesson:
        lesson_metrics.record(user_id, decision)

    # Compaction runs asynchronously in the background when the user hits the
    # high-water mark so multi-round semantic consolidation never stalls a turn.
    try:
        from crabagent.core.memory_compaction import DEFAULT_HIGH_WATER, schedule_compaction

        if user_mem_count >= DEFAULT_HIGH_WATER:
            schedule_compaction(user_id, protected_id=mem_id)
    except Exception:
        logger.exception("Failed to schedule memory compaction for user %s", user_id)

    # Best-effort embedding generation (non-blocking)
    if mem_id is not None:
        try:
            await agent_memory_ensure_embedding(mem_id, key, content)
        except Exception:
            pass  # embedding failure must not block upsert


async def agent_memory_get_by_type(
    user_id: int,
    memory_type: str,
    limit: int = 15,
    *,
    scope: str = "",
    workspace_path: str = "",
    recall_policy: str = "",
) -> list[dict]:
    from sqlalchemy import and_, func, or_, select

    stmt = select(AgentMemory).where(AgentMemory.user_id == user_id, AgentMemory.memory_type == memory_type)
    legacy_scope = and_(func.coalesce(AgentMemory.scope, "") == "", func.coalesce(AgentMemory.agent_name, "") == "")
    if scope == "global":
        stmt = stmt.where(or_(AgentMemory.scope == scope, legacy_scope), func.coalesce(AgentMemory.workspace_path, "") == "")
    elif scope == "workspace":
        if not workspace_path:
            return []
        stmt = stmt.where(
            or_(AgentMemory.scope == scope, legacy_scope),
            AgentMemory.workspace_path == workspace_path,
        )
    elif scope:
        stmt = stmt.where(AgentMemory.scope == scope)
    if recall_policy:
        stmt = stmt.where(
            or_(
                AgentMemory.recall_policy == recall_policy,
                AgentMemory.recall_policy == "",
                AgentMemory.recall_policy.is_(None),
            )
        )

    async with async_session_factory() as db:
        result = await db.execute(stmt.order_by(AgentMemory.importance.desc()).limit(limit))
        return [
            {
                "id": r.id,
                "memory_type": r.memory_type,
                "agent_name": r.agent_name,
                "category": r.category,
                "key": r.key,
                "content": r.content,
                "importance": r.importance,
                "confidence": r.confidence,
                "access_count": r.access_count,
                "scope": r.scope or "",
                "workspace_path": r.workspace_path or "",
                "recall_policy": r.recall_policy or "",
            }
            for r in result.scalars().all()
        ]


async def agent_memory_get_by_agent(
    user_id: int,
    agent_name: str,
    limit: int = 5,
    *,
    workspace_path: str | None = None,
) -> list[dict]:
    from sqlalchemy import select

    async with async_session_factory() as db:
        result = await db.execute(
            select(AgentMemory)
            .where(
                AgentMemory.user_id == user_id,
                AgentMemory.memory_type.in_(("agent_lesson", "lesson")),
                *unreviewed_memory(),
                AgentMemory.agent_name == agent_name,
                *([_memory_visible(workspace_path, agent_name)] if workspace_path is not None else []),
            )
            .order_by(AgentMemory.importance.desc())
            .limit(limit)
        )
        return [
            {
                "id": r.id,
                "key": r.key,
                "content": r.content,
                "category": r.category,
                "importance": r.importance,
                "source": r.source or "",
                "task_category": r.task_category or "",
                "access_count": r.access_count or 0,
                "created_at": r.created_at,
            }
            for r in result.scalars().all()
        ]


async def agent_memory_get_by_workspace(
    user_id: int,
    workspace: str,
    memory_types: tuple[str, ...] = ("agent_lesson", "user_preference"),
    limit: int = 5,
) -> list[dict]:
    """Return the most recent lessons/preferences linked to a workspace.

    Uses a JOIN through ``source_session`` → ``conversations(session_id)``
    so that only memories created while working in *workspace* are returned.
    Ordered by ``importance DESC`` then ``created_at DESC``.
    """
    from sqlalchemy import select

    async with async_session_factory() as db:
        result = await db.execute(
            select(AgentMemory)
            .join(Conversation, AgentMemory.source_session == Conversation.session_id)
            .where(
                AgentMemory.user_id == user_id,
                Conversation.workspace == workspace,
                AgentMemory.memory_type.in_(memory_types),
                AgentMemory.source_session != "",  # only lessons linked to a session
            )
            .order_by(AgentMemory.importance.desc(), AgentMemory.created_at.desc())
            .limit(limit)
        )
        return [
            {
                "id": r.id,
                "memory_type": r.memory_type,
                "agent_name": r.agent_name,
                "category": r.category,
                "content": r.content,
                "importance": r.importance,
                "confidence": r.confidence,
                "created_at": r.created_at,
            }
            for r in result.scalars().all()
        ]


def _memory_visible(workspace_path: str, agent_name: str):
    from sqlalchemy import and_, func, or_

    scope = func.coalesce(AgentMemory.scope, "")
    workspace = func.coalesce(AgentMemory.workspace_path, "")
    agent = func.coalesce(AgentMemory.agent_name, "")
    # Legacy rows with an explicit role are not shared memories. Require
    # that role, and keep any recorded workspace restriction intact.
    legacy_role = and_(scope == "", agent != "", agent == agent_name, or_(workspace == "", workspace == workspace_path))
    unowned = and_(scope == "", agent == "")
    global_memory = and_(or_(scope == "global", unowned), workspace == "")
    project_memory = and_(or_(scope == "workspace", unowned), workspace == workspace_path, workspace != "")
    agent_memory = and_(scope == "agent", workspace == workspace_path, agent == agent_name)
    return or_(global_memory, project_memory, agent_memory, legacy_role)


async def agent_memory_search(
    user_id: int,
    query: str,
    memory_type: str = "",
    limit: int = 5,
    scope: str = "",
    workspace_path: str = "",
    visible_only: bool = False,
    agent_name: str = "",
) -> list[dict]:
    from sqlalchemy import or_, select

    async with async_session_factory() as db:
        conditions = [AgentMemory.user_id == user_id]
        if memory_type:
            conditions.append(AgentMemory.memory_type == memory_type)
        if visible_only:
            conditions.append(_memory_visible(workspace_path, agent_name))
        if scope:
            conditions.append(AgentMemory.scope == scope)
        if workspace_path and not visible_only:
            conditions.append(AgentMemory.workspace_path == workspace_path)
        terms = [t for t in query.split() if len(t) >= 2]
        term_filters = []
        if terms:
            for term in terms:
                like = f"%{term}%"
                term_filters.append(AgentMemory.key.like(like))
                term_filters.append(AgentMemory.content.like(like))
        else:
            like = f"%{query}%"
            term_filters.append(AgentMemory.key.like(like))
            term_filters.append(AgentMemory.content.like(like))
        term_filters.append(AgentMemory.category == query)
        conditions.append(or_(*term_filters))
        result = await db.execute(
            select(AgentMemory).where(*conditions).order_by(AgentMemory.importance.desc()).limit(limit)
        )
        rows = result.scalars().all()
        for r in rows:
            r.access_count += 1
        await db.commit()
        return [
            {
                "id": r.id,
                "memory_type": r.memory_type,
                "agent_name": r.agent_name,
                "category": r.category,
                "key": r.key,
                "content": r.content,
                "importance": r.importance,
                "confidence": r.confidence,
                "scope": r.scope or "",
                "workspace_path": r.workspace_path or "",
                "recall_policy": r.recall_policy or "",
            }
            for r in rows
        ]


# ---------------------------------------------------------------------------
# Semantic (vector) search
# ---------------------------------------------------------------------------


async def agent_memory_search_vector(
    user_id: int,
    query: str,
    memory_type: str = "",
    limit: int = 5,
    fallback: bool = True,
    scope: str = "",
    workspace_path: str = "",
    visible_only: bool = False,
    agent_name: str = "",
    min_similarity: float | None = None,
) -> list[dict]:
    """Semantic vector search over AgentMemory.

    Encodes *query* with sentence-transformers, loads all embeddings for
    the user, and returns the top-K by cosine similarity combined with
    importance weight.

    Falls back to :func:`agent_memory_search` (LIKE) when:
    - sentence-transformers is not installed
    - no embeddings exist yet
    - encoding fails for any reason
    """
    from crabagent.core.memory_embed import cosine_similarity, decode_embedding, encode_query, get_model_name

    query_vec = await encode_query(query)
    if query_vec is None:
        if fallback:
            return await agent_memory_search(
                user_id,
                query,
                memory_type=memory_type,
                limit=limit,
                scope=scope,
                workspace_path=workspace_path,
                visible_only=visible_only,
                agent_name=agent_name,
            )
        return []

    import base64

    from sqlalchemy import select

    # Rebuild a bounded batch of missing embeddings on demand.
    async with async_session_factory() as db:
        missing_stmt = (
            select(AgentMemory)
            .outerjoin(MemoryEmbedding, MemoryEmbedding.memory_id == AgentMemory.id)
            .where(AgentMemory.user_id == user_id, MemoryEmbedding.memory_id.is_(None))
        )
        if memory_type:
            missing_stmt = missing_stmt.where(AgentMemory.memory_type == memory_type)
        if visible_only:
            missing_stmt = missing_stmt.where(_memory_visible(workspace_path, agent_name))
        if scope:
            missing_stmt = missing_stmt.where(AgentMemory.scope == scope)
        if workspace_path and not visible_only:
            missing_stmt = missing_stmt.where(AgentMemory.workspace_path == workspace_path)
        missing_rows = (
            (await db.execute(missing_stmt.order_by(AgentMemory.updated_at.desc()).limit(10))).scalars().all()
        )
        missing_data = [(row.id, row.key, row.content) for row in missing_rows]
    for memory_id, key, content in missing_data:
        try:
            await agent_memory_ensure_embedding(memory_id, key, content)
        except Exception:
            logger.warning("Failed to rebuild embedding for memory %s", memory_id, exc_info=True)

    async with async_session_factory() as db:
        stmt = (
            select(MemoryEmbedding, AgentMemory)
            .join(AgentMemory, MemoryEmbedding.memory_id == AgentMemory.id)
            .where(AgentMemory.user_id == user_id)
        )
        if memory_type:
            stmt = stmt.where(AgentMemory.memory_type == memory_type)
        if visible_only:
            stmt = stmt.where(_memory_visible(workspace_path, agent_name))
        if scope:
            stmt = stmt.where(AgentMemory.scope == scope)
        if workspace_path and not visible_only:
            stmt = stmt.where(AgentMemory.workspace_path == workspace_path)

        result = await db.execute(stmt)
        rows = result.all()

    if not rows:
        if fallback:
            return await agent_memory_search(
                user_id,
                query,
                memory_type=memory_type,
                limit=limit,
                scope=scope,
                workspace_path=workspace_path,
                visible_only=visible_only,
                agent_name=agent_name,
            )
        return []

    # Score each memory: similarity * 0.7 + importance * 0.3 (offloaded from event loop)
    import asyncio as _asyncio

    current_model = get_model_name()

    def _score_search_rows():
        scored_items: list[tuple[float, float, AgentMemory]] = []
        for emb_row, mem_row in rows:
            if emb_row.model_name and emb_row.model_name not in (current_model, "test"):
                continue
            try:
                vec_bytes = base64.b64decode(emb_row.embedding)
                vec = decode_embedding(vec_bytes)
                if len(vec) != len(query_vec):
                    continue
                sim = cosine_similarity(query_vec, vec)
            except Exception:
                continue
            if min_similarity is not None and sim < min_similarity:
                continue
            score = sim * 0.7 + mem_row.importance * 0.3
            scored_items.append((score, sim, mem_row))
        scored_items.sort(key=lambda x: x[0], reverse=True)
        return scored_items

    scored = await _asyncio.to_thread(_score_search_rows)

    # Increment access_count for top results in one bulk UPDATE and build output
    top_scored = scored[:limit]
    top_ids = [mem.id for _score, _sim, mem in top_scored]
    if top_ids:
        try:
            from sqlalchemy import update as _sa_update

            async with async_session_factory() as db:
                await db.execute(
                    _sa_update(AgentMemory)
                    .where(AgentMemory.id.in_(top_ids))
                    .values(access_count=AgentMemory.access_count + 1)
                )
                await db.commit()
        except Exception:
            pass

    output: list[dict] = []
    for _score, sim, mem in top_scored:
        output.append(
            {
                "id": mem.id,
                "memory_type": mem.memory_type,
                "agent_name": mem.agent_name,
                "category": mem.category,
                "key": mem.key,
                "content": mem.content,
                "importance": mem.importance,
                "confidence": mem.confidence,
                "access_count": mem.access_count,
                "scope": mem.scope or "",
                "workspace_path": mem.workspace_path or "",
                "recall_policy": mem.recall_policy or "",
                "_similarity": round(sim, 4),
            }
        )

    # Include keyword matches without an embedding (or filling remaining slots)
    # without displacing high-similarity vector hits.
    if fallback:
        keyword = await agent_memory_search(
            user_id,
            query,
            memory_type=memory_type,
            limit=limit,
            scope=scope,
            workspace_path=workspace_path,
            visible_only=visible_only,
            agent_name=agent_name,
        )
        seen = {item["id"] for item in output}
        missing = [item for item in keyword if item["id"] not in seen]
        output = (output + missing)[:limit]
    return output


async def agent_memory_vector_candidates(
    query: str,
    limit: int,
    *,
    visible=None,
) -> list[dict]:
    """Return ``[{memory_uid, key, similarity}]`` for the most similar memories.

    *visible* is an optional SQLAlchemy visibility predicate (the tuple built
    by ``SessionMemory._visible``); when omitted every memory of the user is
    considered.  Encodes the query once and scores embeddings in memory —
    a few hundred vectors of 384 dims is sub-millisecond, so no ANN index is
    needed at this scale.  Returns ``[]`` when no embeddings exist or the
    model is unavailable; callers must treat that as "keyword only".
    """
    import base64

    from sqlalchemy import func, select

    from crabagent.core.memory_embed import cosine_similarity, decode_embedding, encode_query, get_model_name

    query_vec = await encode_query(query)
    if query_vec is None:
        return []
    current_model = get_model_name()
    async with async_session_factory() as db:
        stmt = (
            select(MemoryEmbedding, AgentMemory)
            .join(AgentMemory, MemoryEmbedding.memory_id == AgentMemory.id)
            .where(
                AgentMemory.memory_uid.is_not(None),
                func.coalesce(AgentMemory.recall_policy, "").in_(("", "always", "query_only")),
            )
        )
        if visible is not None:
            stmt = stmt.where(*visible)
        rows = (await db.execute(stmt)).all()
    import asyncio as _asyncio

    def _score_candidate_rows():
        scored_items: list[tuple[float, AgentMemory]] = []
        for emb_row, mem in rows:
            if emb_row.model_name and emb_row.model_name not in (current_model, "test"):
                continue
            try:
                vec = decode_embedding(base64.b64decode(emb_row.embedding))
                if len(vec) != len(query_vec):
                    continue
                sim = cosine_similarity(query_vec, vec)
            except Exception:
                continue
            scored_items.append((sim, mem))
        scored_items.sort(key=lambda item: item[0], reverse=True)
        return scored_items

    scored = await _asyncio.to_thread(_score_candidate_rows)
    return [
        {"memory_uid": mem.memory_uid, "key": mem.key, "similarity": round(sim, 4)}
        for sim, mem in scored[: max(0, limit)]
    ]


async def agent_memory_backfill_embeddings(
    user_id: int | None = None,
    *,
    batch_size: int = 64,
    max_rows: int = 2000,
) -> int:
    """Generate embeddings for memories lacking a current-model vector.

    Covers both rows without a ``MemoryEmbedding`` and rows embedded by an older
    model after ``CRAB_MEMORY_EMBEDDING_MODEL`` changes. Uses batched encoding
    when available for 5-10x faster startup backfills.
    """
    import base64

    from sqlalchemy import or_, select

    from crabagent.core import memory_embed

    current_model = memory_embed.get_model_name()
    use_batch = memory_embed.encode is memory_embed._DEFAULT_ENCODE
    total = 0
    while total < max_rows:
        async with async_session_factory() as db:
            stmt = (
                select(AgentMemory)
                .outerjoin(MemoryEmbedding, MemoryEmbedding.memory_id == AgentMemory.id)
                .where(
                    or_(
                        MemoryEmbedding.memory_id.is_(None),
                        MemoryEmbedding.model_name != current_model,
                    )
                )
            )
            if user_id is not None:
                stmt = stmt.where(AgentMemory.user_id == user_id)
            rows = (await db.execute(stmt.order_by(AgentMemory.updated_at.desc()).limit(batch_size))).scalars().all()
            pending = [(row.id, row.key, row.content) for row in rows]
        if not pending:
            break
        if use_batch:
            texts = [f"{key}: {content}" for _, key, content in pending]
            blobs = await memory_embed.encode_batch(texts)
            if blobs is None:
                break
            async with async_session_factory() as db:
                for (memory_id, key, content), blob in zip(pending, blobs, strict=False):
                    current = await db.get(AgentMemory, memory_id)
                    if current is None or current.key != key or current.content != content:
                        continue
                    b64_str = base64.b64encode(blob).decode("ascii")
                    existing = (
                        await db.execute(select(MemoryEmbedding).where(MemoryEmbedding.memory_id == memory_id))
                    ).scalar_one_or_none()
                    if existing:
                        existing.embedding = b64_str
                        existing.model_name = current_model
                        existing.updated_at = utcnow()
                    else:
                        db.add(
                            MemoryEmbedding(
                                memory_id=memory_id,
                                embedding=b64_str,
                                model_name=current_model,
                            )
                        )
                    total += 1
                await db.commit()
        else:
            for memory_id, key, content in pending:
                await agent_memory_ensure_embedding(memory_id, key, content)
                total += 1
        if len(pending) < batch_size:
            break
    return total


async def agent_memory_ensure_embedding(memory_id: int, key: str, content: str) -> None:
    """Generate and persist an embedding for a memory entry (best-effort).

    Called after ``agent_memory_upsert`` to keep the embedding table in sync.
    """
    from crabagent.core.memory_embed import encode, get_model_name

    current_model = get_model_name()
    text = f"{key}: {content}"
    blob = await encode(text)
    if blob is None:
        return

    import base64

    from sqlalchemy import select

    b64_str = base64.b64encode(blob).decode("ascii")

    async with async_session_factory() as db:
        current = await db.get(AgentMemory, memory_id)
        if current is None or current.key != key or current.content != content:
            return
        result = await db.execute(select(MemoryEmbedding).where(MemoryEmbedding.memory_id == memory_id))
        existing = result.scalar_one_or_none()
        if existing:
            existing.embedding = b64_str
            existing.model_name = current_model
            existing.updated_at = utcnow()
        else:
            db.add(
                MemoryEmbedding(
                    memory_id=memory_id,
                    embedding=b64_str,
                    model_name=current_model,
                )
            )
        await db.commit()


async def agent_memory_list_all(
    user_id: int,
    memory_type: str = "",
    category: str = "",
    *,
    visible_only: bool = False,
    workspace_path: str = "",
    agent_name: str = "",
) -> list[dict]:
    from sqlalchemy import select

    async with async_session_factory() as db:
        conditions = [AgentMemory.user_id == user_id]
        if visible_only:
            conditions.append(_memory_visible(workspace_path, agent_name))
        if memory_type:
            conditions.append(AgentMemory.memory_type == memory_type)
        if category:
            conditions.append(AgentMemory.category == category)
        result = await db.execute(select(AgentMemory).where(*conditions).order_by(AgentMemory.importance.desc()))
        return [
            {
                "id": r.id,
                "memory_type": r.memory_type,
                "agent_name": r.agent_name,
                "category": r.category,
                "key": r.key,
                "content": r.content[:200],
                "importance": r.importance,
                "confidence": r.confidence,
                "access_count": r.access_count,
                "updated_at": r.updated_at.isoformat() if r.updated_at else "",
            }
            for r in result.scalars().all()
        ]


async def agent_memory_delete(
    user_id: int,
    key: str,
    *,
    memory_id: int | None = None,
    visible_only: bool = False,
    workspace_path: str = "",
    agent_name: str = "",
) -> bool:
    from sqlalchemy import delete as sa_delete
    from sqlalchemy import select

    async with async_session_factory() as db:
        stmt = select(AgentMemory).where(AgentMemory.user_id == user_id, AgentMemory.key == key)
        if memory_id is not None:
            stmt = stmt.where(AgentMemory.id == memory_id)
        if visible_only:
            stmt = stmt.where(_memory_visible(workspace_path, agent_name))
        result = await db.execute(stmt)
        rows = result.scalars().all()
        if len(rows) != 1:
            return False
        await db.execute(sa_delete(MemoryEmbedding).where(MemoryEmbedding.memory_id == rows[0].id))
        await db.execute(sa_delete(AgentMemory).where(AgentMemory.id == rows[0].id))
        await db.commit()
        return True


async def agent_memory_clear(user_id: int) -> int:
    from sqlalchemy import delete as sa_delete
    from sqlalchemy import func, select

    async with async_session_factory() as db:
        count_result = await db.execute(
            select(func.count()).select_from(AgentMemory).where(AgentMemory.user_id == user_id)
        )
        count = count_result.scalar() or 0
        ids = select(AgentMemory.id).where(AgentMemory.user_id == user_id)
        await db.execute(sa_delete(MemoryEmbedding).where(MemoryEmbedding.memory_id.in_(ids)))
        await db.execute(sa_delete(AgentMemory).where(AgentMemory.user_id == user_id))
        await db.commit()
        return count


async def agent_memory_replace(
    user_id: int,
    key: str,
    old_text: str,
    new_text: str,
    *,
    memory_id: int | None = None,
    visible_only: bool = False,
    workspace_path: str = "",
    agent_name: str = "",
) -> bool:
    from sqlalchemy import select

    async with async_session_factory() as db:
        stmt = select(AgentMemory).where(AgentMemory.user_id == user_id, AgentMemory.key == key)
        if memory_id is not None:
            stmt = stmt.where(AgentMemory.id == memory_id)
        if visible_only:
            stmt = stmt.where(_memory_visible(workspace_path, agent_name))
        result = await db.execute(stmt)
        rows = result.scalars().all()
        if len(rows) != 1:
            return False
        row = rows[0]
        if old_text not in row.content:
            return False
        from sqlalchemy import delete

        await db.execute(delete(MemoryEmbedding).where(MemoryEmbedding.memory_id == row.id))
        row.content = row.content.replace(old_text, new_text, 1)
        row.updated_at = utcnow()
        updated_id, updated_key, updated_content = row.id, row.key, row.content
        await db.commit()
    try:
        await agent_memory_ensure_embedding(updated_id, updated_key, updated_content)
    except Exception:
        pass
    return True


async def task_record_create(
    user_id: int,
    agent_name: str,
    task_summary: str = "",
    success: bool = True,
    elapsed: float = 0.0,
    tokens: int = 0,
    iterations: int = 0,
) -> None:
    async with async_session_factory() as db:
        db.add(
            TaskRecord(
                user_id=user_id,
                agent_name=agent_name,
                task_summary=task_summary[:200],
                success=success,
                elapsed=elapsed,
                tokens=tokens,
                iterations=iterations,
            )
        )
        await db.commit()


async def task_record_stats(user_id: int, agent_name: str) -> dict:
    from sqlalchemy import func, select

    async with async_session_factory() as db:
        total = await db.execute(
            select(func.count())
            .select_from(TaskRecord)
            .where(
                TaskRecord.user_id == user_id,
                TaskRecord.agent_name == agent_name,
            )
        )
        total_count = total.scalar() or 0
        success_count_result = await db.execute(
            select(func.count())
            .select_from(TaskRecord)
            .where(
                TaskRecord.user_id == user_id,
                TaskRecord.agent_name == agent_name,
                TaskRecord.success.is_(True),
            )
        )
        success_count = success_count_result.scalar() or 0
        avg_elapsed_result = await db.execute(
            select(func.avg(TaskRecord.elapsed))
            .select_from(TaskRecord)
            .where(
                TaskRecord.user_id == user_id,
                TaskRecord.agent_name == agent_name,
            )
        )
        avg_elapsed = avg_elapsed_result.scalar() or 0.0
        avg_tokens_result = await db.execute(
            select(func.avg(TaskRecord.tokens))
            .select_from(TaskRecord)
            .where(
                TaskRecord.user_id == user_id,
                TaskRecord.agent_name == agent_name,
            )
        )
        avg_tokens = avg_tokens_result.scalar() or 0
        return {
            "total": total_count,
            "success_rate": round(success_count / total_count * 100, 1) if total_count else 0,
            "avg_elapsed": round(avg_elapsed, 1),
            "avg_tokens": int(avg_tokens),
        }


async def run_record_create(
    user_id: int,
    agent_name: str,
    model: str = "",
    session_id: str = "",
    parent_run_id: int | None = None,
    task_summary: str = "",
    metadata: dict | None = None,
    task_id: int | None = None,
    workspace: str = "",
    phase: str = "",
) -> int:
    async with async_session_factory() as db:
        run = AgentRun(
            user_id=user_id,
            agent_name=agent_name,
            model=model,
            session_id=session_id,
            parent_run_id=parent_run_id,
            task_summary=task_summary[:200],
            metadata_=metadata,
            started_at=_time.time(),
            task_id=task_id,
            workspace=workspace,
            phase=phase[:200],
        )
        db.add(run)
        await db.commit()
        await db.refresh(run)
        return run.id


async def run_record_update(run_id: int, **kwargs) -> None:
    from sqlalchemy import update as sa_update

    async with async_session_factory() as db:
        await db.execute(sa_update(AgentRun).where(AgentRun.id == run_id).values(**kwargs))
        await db.commit()


async def run_record_finalize(
    run_id: int,
    status: str,
    elapsed: float,
    tokens_used: int = 0,
    iterations: int = 0,
    tool_calls: list[dict] | None = None,
    result_summary: str = "",
    error: str = "",
    model: str = "",
) -> None:
    from sqlalchemy import update as sa_update

    async with async_session_factory() as db:
        values = {
            "status": status,
            "elapsed": elapsed,
            "tokens_used": tokens_used,
            "iterations": iterations,
            "finished_at": _time.time(),
        }
        if model:
            values["model"] = model
        if tool_calls:
            values["tool_calls"] = tool_calls
        if result_summary:
            values["result_summary"] = result_summary[:1000]
        if error:
            values["error"] = error[:500]
        stmt = sa_update(AgentRun).where(AgentRun.id == run_id).values(**values)
        await db.execute(stmt)
        await db.commit()


async def run_record_get(run_id: int) -> dict | None:
    from sqlalchemy import select

    async with async_session_factory() as db:
        result = await db.execute(select(AgentRun).where(AgentRun.id == run_id))
        run = result.scalar_one_or_none()
        if not run:
            return None
        return _run_to_dict(run)


async def run_record_list(
    user_id: int,
    agent_name: str = "",
    status: str = "",
    session_id: str = "",
    limit: int = 20,
    offset: int = 0,
) -> list[dict]:
    from sqlalchemy import select

    conditions = [AgentRun.user_id == user_id]
    if agent_name:
        conditions.append(AgentRun.agent_name == agent_name)
    if status:
        conditions.append(AgentRun.status == status)
    if session_id:
        conditions.append(AgentRun.session_id == session_id)
    async with async_session_factory() as db:
        result = await db.execute(
            select(AgentRun).where(*conditions).order_by(AgentRun.id.desc()).offset(offset).limit(limit)
        )
        return [_run_to_dict(r) for r in result.scalars().all()]


async def run_record_growth(
    user_id: int,
    agent_name: str,
    days: int = 30,
) -> list[dict]:
    from sqlalchemy import select

    async with async_session_factory() as db:
        cutoff = _time.time() - days * 86400
        result = await db.execute(
            select(AgentRun)
            .where(
                AgentRun.user_id == user_id,
                AgentRun.agent_name == agent_name,
                AgentRun.started_at >= cutoff,
            )
            .order_by(AgentRun.started_at.asc())
        )
        rows = result.scalars().all()
        by_date: dict[str, dict] = {}
        for row in rows:
            dt = datetime.datetime.fromtimestamp(row.started_at)
            date_key = dt.strftime("%Y-%m-%d")
            if date_key not in by_date:
                by_date[date_key] = {
                    "date": date_key,
                    "total": 0,
                    "success_count": 0,
                    "avg_elapsed": 0.0,
                    "avg_tokens": 0,
                    "elapsed_sum": 0.0,
                    "tokens_sum": 0,
                }
            entry = by_date[date_key]
            entry["total"] += 1
            if row.status == "completed":
                entry["success_count"] += 1
            entry["elapsed_sum"] += row.elapsed or 0
            entry["tokens_sum"] += row.tokens_used or 0
        growth = []
        for k, v in by_date.items():
            total = v["total"]
            v["success_rate"] = round(v["success_count"] / total * 100, 1) if total else 0
            v["avg_elapsed"] = round(v["elapsed_sum"] / total, 1) if total else 0
            v["avg_tokens"] = int(v["tokens_sum"] / total) if total else 0
            del v["elapsed_sum"]
            del v["tokens_sum"]
            growth.append(v)
        return growth


async def migrate_task_records_to_agent_runs() -> int:
    from sqlalchemy import func, select

    async with async_session_factory() as db:
        existing = await db.execute(select(func.count()).select_from(AgentRun))
        if (existing.scalar() or 0) > 0:
            return 0
        records_result = await db.execute(select(TaskRecord).order_by(TaskRecord.id))
        records = records_result.scalars().all()
        count = 0
        for r in records:
            db.add(
                AgentRun(
                    user_id=r.user_id,
                    agent_name=r.agent_name,
                    task_summary=r.task_summary,
                    status="completed" if r.success else "failed",
                    elapsed=r.elapsed,
                    tokens_used=r.tokens,
                    iterations=r.iterations,
                    finished_at=r.created_at.timestamp(),
                    started_at=r.created_at.timestamp() - (r.elapsed or 0),
                    created_at=r.created_at,
                )
            )
            count += 1
        await db.commit()
        return count


def _run_to_dict(run) -> dict:
    return {
        "id": run.id,
        "user_id": run.user_id,
        "session_id": run.session_id,
        "parent_run_id": run.parent_run_id,
        "agent_name": run.agent_name,
        "model": run.model,
        "task_summary": run.task_summary,
        "status": run.status,
        "started_at": run.started_at,
        "finished_at": run.finished_at,
        "elapsed": run.elapsed,
        "tokens_used": run.tokens_used,
        "iterations": run.iterations,
        "tool_calls": run.tool_calls,
        "tool_calls_count": len(run.tool_calls) if run.tool_calls else 0,
        "result_summary": run.result_summary,
        "error": run.error,
        "metadata": run.metadata_,
        "task_id": run.task_id,
        "workspace": run.workspace,
        "phase": run.phase,
        "progress_current": run.progress_current,
        "progress_total": run.progress_total,
        "interrupted_reason": run.interrupted_reason,
        "created_at": run.created_at.isoformat() if run.created_at else "",
    }


# ---------------------------------------------------------------------------
# Token usage CRUD + aggregation queries
# ---------------------------------------------------------------------------


async def token_usage_batch_create(records: list[dict]) -> None:
    """Batch insert token usage records."""
    if not records:
        return
    async with async_session_factory() as db:
        for r in records:
            prompt = r.get("prompt_tokens", 0)
            cached = r.get("cached_tokens", 0)
            completion = r.get("completion_tokens", 0)
            db.add(
                TokenUsage(
                    user_id=r["user_id"],
                    session_id=r.get("session_id", ""),
                    run_id=r.get("run_id"),
                    agent_name=r.get("agent_name", "main"),
                    model=r.get("model", ""),
                    provider=r.get("provider", ""),
                    prompt_tokens=prompt,
                    cached_tokens=cached,
                    non_cached_tokens=prompt - cached,
                    completion_tokens=completion,
                    reasoning_tokens=r.get("reasoning_tokens", 0),
                    total_tokens=prompt + completion,
                    iteration=r.get("iteration", 0),
                    call_count=max(int(r.get("call_count") or 1), 1),
                    context_tokens=max(int(r.get("context_tokens") or 0), 0),
                    context_limit=max(int(r.get("context_limit") or 0), 0),
                    branch_id=r.get("branch_id", "main"),
                )
            )
        await db.commit()


def _usage_to_dict(u: TokenUsage) -> dict:
    return {
        "id": u.id,
        "session_id": u.session_id,
        "run_id": u.run_id,
        "agent_name": u.agent_name,
        "model": u.model,
        "provider": u.provider,
        "prompt_tokens": u.prompt_tokens,
        "cached_tokens": u.cached_tokens,
        "non_cached_tokens": u.non_cached_tokens,
        "completion_tokens": u.completion_tokens,
        "reasoning_tokens": u.reasoning_tokens,
        "total_tokens": u.total_tokens,
        "iteration": u.iteration,
        "call_count": u.call_count or 1,
        "branch_id": u.branch_id,
        "created_at": u.created_at.isoformat() if u.created_at else "",
    }


async def _resolve_session_ids_by_workspace(user_id: int, workspace: str) -> set[str] | None:
    """Return session_ids for a workspace, or None if no filter needed."""
    if not workspace:
        return None
    from sqlalchemy import select

    async with async_session_factory() as db:
        result = await db.execute(
            select(Conversation.session_id).where(Conversation.user_id == user_id, Conversation.workspace == workspace)
        )
        return {r[0] for r in result.fetchall()}


def _usage_window(days: int):
    if days >= 365:  # API sentinel for all history
        return []
    now = datetime.datetime.now()
    start = now.replace(hour=0, minute=0, second=0, microsecond=0) if days <= 1 else now - datetime.timedelta(days=days)
    return [TokenUsage.created_at >= start]


async def token_usage_overview(user_id: int, days: int = 30, workspace: str = "") -> dict:
    """Aggregate overview: totals, by_agent, by_model, trend (daily or hourly)."""
    from sqlalchemy import func, select

    hourly = days <= 1  # hourly buckets for "today"
    # Resolve workspace → session_ids filter
    ws_session_ids = await _resolve_session_ids_by_workspace(user_id, workspace)

    async with async_session_factory() as db:
        # Build base conditions
        conds = [TokenUsage.user_id == user_id, *_usage_window(days)]
        if ws_session_ids is not None:
            if not ws_session_ids:
                # No sessions match this workspace → empty result
                return _empty_overview()
            conds.append(TokenUsage.session_id.in_(ws_session_ids))

        calls_expr = func.coalesce(func.sum(func.coalesce(TokenUsage.call_count, 1)), 0)

        # Totals
        totals_result = await db.execute(
            select(
                func.sum(TokenUsage.prompt_tokens).label("prompt"),
                func.sum(TokenUsage.cached_tokens).label("cached"),
                func.sum(TokenUsage.non_cached_tokens).label("non_cached"),
                func.sum(TokenUsage.completion_tokens).label("completion"),
                func.sum(TokenUsage.reasoning_tokens).label("reasoning"),
                func.sum(TokenUsage.total_tokens).label("total"),
                calls_expr.label("calls"),
            ).where(*conds)
        )
        row = totals_result.one()
        total_prompt = row.prompt or 0
        total_cached = row.cached or 0
        total_completion = row.completion or 0
        total_total = row.total or 0

        # Today's tokens (independent of range filter)
        today_start = datetime.datetime.now().replace(hour=0, minute=0, second=0, microsecond=0)
        today_conds = [TokenUsage.user_id == user_id, TokenUsage.created_at >= today_start]
        if ws_session_ids is not None:
            today_conds.append(TokenUsage.session_id.in_(ws_session_ids))
        today_result = await db.execute(select(func.sum(TokenUsage.total_tokens).label("total")).where(*today_conds))
        today_total = today_result.scalar() or 0

        # Sessions count
        sessions_result = await db.execute(select(func.count(func.distinct(TokenUsage.session_id))).where(*conds))
        sessions_count = sessions_result.scalar() or 0

        # By agent
        agent_result = await db.execute(
            select(
                TokenUsage.agent_name,
                func.sum(TokenUsage.total_tokens).label("total"),
                func.sum(TokenUsage.prompt_tokens).label("prompt"),
                func.sum(TokenUsage.cached_tokens).label("cached"),
                func.sum(TokenUsage.completion_tokens).label("completion"),
                calls_expr.label("calls"),
            )
            .where(*conds)
            .group_by(TokenUsage.agent_name)
            .order_by(func.sum(TokenUsage.total_tokens).desc())
        )
        by_agent = [
            {
                "agent_name": r[0],
                "total_tokens": r[1] or 0,
                "prompt_tokens": r[2] or 0,
                "cached_tokens": r[3] or 0,
                "completion_tokens": r[4] or 0,
                "calls": r[5] or 0,
            }
            for r in agent_result.fetchall()
        ]

        # By model
        model_result = await db.execute(
            select(
                TokenUsage.model,
                func.sum(TokenUsage.total_tokens).label("total"),
                func.sum(TokenUsage.prompt_tokens).label("prompt"),
                func.sum(TokenUsage.cached_tokens).label("cached"),
                func.sum(TokenUsage.completion_tokens).label("completion"),
                calls_expr.label("calls"),
            )
            .where(*conds)
            .group_by(TokenUsage.model)
            .order_by(func.sum(TokenUsage.total_tokens).desc())
        )
        by_model = [
            {
                "model": r[0],
                "total_tokens": r[1] or 0,
                "prompt_tokens": r[2] or 0,
                "cached_tokens": r[3] or 0,
                "completion_tokens": r[4] or 0,
                "calls": r[5] or 0,
            }
            for r in model_result.fetchall()
        ]

        # Trend (daily or hourly)
        trend_result = await db.execute(select(TokenUsage).where(*conds).order_by(TokenUsage.created_at.asc()))
        rows = trend_result.scalars().all()
        trend: dict[str, dict] = {}
        for r in rows:
            if not r.created_at:
                continue
            if hourly:
                bucket = r.created_at.strftime("%H:00")
            else:
                bucket = r.created_at.strftime("%Y-%m-%d")
            if bucket not in trend:
                trend[bucket] = {
                    "date" if not hourly else "hour": bucket,
                    "prompt_tokens": 0,
                    "cached_tokens": 0,
                    "non_cached_tokens": 0,
                    "completion_tokens": 0,
                    "reasoning_tokens": 0,
                    "total_tokens": 0,
                }
            e = trend[bucket]
            e["prompt_tokens"] += r.prompt_tokens
            e["cached_tokens"] += r.cached_tokens
            e["non_cached_tokens"] += r.non_cached_tokens
            e["completion_tokens"] += r.completion_tokens
            e["reasoning_tokens"] += r.reasoning_tokens
            e["total_tokens"] += r.total_tokens

        # Fill missing hours for hourly view (0-23)
        if hourly:
            now_hour = datetime.datetime.now().hour
            for h in range(0, now_hour + 1):
                key = f"{h:02d}:00"
                if key not in trend:
                    trend[key] = {
                        "hour": key,
                        "prompt_tokens": 0,
                        "cached_tokens": 0,
                        "non_cached_tokens": 0,
                        "completion_tokens": 0,
                        "reasoning_tokens": 0,
                        "total_tokens": 0,
                    }

        trend_list = sorted(trend.values(), key=lambda x: list(x.values())[0])

        return {
            "total_tokens": total_total,
            "prompt_tokens": total_prompt,
            "cached_tokens": total_cached,
            "non_cached_tokens": (row.non_cached or 0),
            "completion_tokens": total_completion,
            "reasoning_tokens": (row.reasoning or 0),
            "cache_hit_rate": round(total_cached / total_prompt, 4) if total_prompt > 0 else 0,
            "total_calls": row.calls or 0,
            "today_tokens": today_total,
            "sessions_count": sessions_count,
            "by_agent": by_agent,
            "by_model": by_model,
            "hourly": hourly,
            "trend": trend_list,
            "daily": trend_list,  # backward compat
        }


def _empty_overview() -> dict:
    return {
        "total_tokens": 0,
        "prompt_tokens": 0,
        "cached_tokens": 0,
        "non_cached_tokens": 0,
        "completion_tokens": 0,
        "reasoning_tokens": 0,
        "cache_hit_rate": 0,
        "total_calls": 0,
        "today_tokens": 0,
        "sessions_count": 0,
        "by_agent": [],
        "by_model": [],
        "hourly": False,
        "trend": [],
        "daily": [],
    }


async def token_usage_sessions(
    user_id: int,
    limit: int = 20,
    offset: int = 0,
    days: int = 30,
    workspace: str = "",
    search: str = "",
    sort: str = "total",
) -> tuple[list[dict], int]:
    """Per-session aggregated token usage."""
    from sqlalchemy import func, select

    ws_session_ids = await _resolve_session_ids_by_workspace(user_id, workspace)

    async with async_session_factory() as db:
        conds = [TokenUsage.user_id == user_id, *_usage_window(days)]
        if ws_session_ids is not None:
            if not ws_session_ids:
                return [], 0
            conds.append(TokenUsage.session_id.in_(ws_session_ids))

        if query := search.strip():
            matching_titles = select(Conversation.session_id).where(
                Conversation.user_id == user_id, Conversation.title.icontains(query, autoescape=True)
            )
            conds.append(
                TokenUsage.session_id.icontains(query, autoescape=True) | TokenUsage.session_id.in_(matching_titles)
            )

        # Apply ranking before pagination, with a deterministic tie-breaker.
        total = func.sum(TokenUsage.total_tokens)
        ranking = {
            "recent": func.max(TokenUsage.created_at),
            "calls": func.sum(func.coalesce(TokenUsage.call_count, 1)),
            "cache": func.coalesce(
                func.sum(TokenUsage.cached_tokens) / func.nullif(func.sum(TokenUsage.prompt_tokens), 0), 0
            ),
        }.get(sort, total)

        result = await db.execute(
            select(
                TokenUsage.session_id,
                func.sum(TokenUsage.total_tokens).label("total"),
                func.sum(TokenUsage.prompt_tokens).label("prompt"),
                func.sum(TokenUsage.cached_tokens).label("cached"),
                func.sum(TokenUsage.non_cached_tokens).label("non_cached"),
                func.sum(TokenUsage.completion_tokens).label("completion"),
                func.sum(TokenUsage.reasoning_tokens).label("reasoning"),
                func.coalesce(func.sum(func.coalesce(TokenUsage.call_count, 1)), 0).label("calls"),
                func.max(TokenUsage.created_at).label("last_active"),
                func.min(TokenUsage.created_at).label("created"),
            )
            .where(*conds)
            .group_by(TokenUsage.session_id)
            .order_by(ranking.desc(), TokenUsage.session_id)
            .offset(offset)
            .limit(limit)
        )
        rows = result.fetchall()

        # Get session titles
        session_ids = [r[0] for r in rows]
        titles: dict[str, str] = {}
        if session_ids:
            conv_result = await db.execute(
                select(Conversation.session_id, Conversation.title).where(
                    Conversation.session_id.in_(session_ids), Conversation.user_id == user_id
                )
            )
            for cid, title in conv_result.fetchall():
                titles[cid] = title or ""

        sessions = [
            {
                "session_id": r[0],
                "title": titles.get(r[0], ""),
                "total_tokens": r[1] or 0,
                "prompt_tokens": r[2] or 0,
                "cached_tokens": r[3] or 0,
                "non_cached_tokens": r[4] or 0,
                "completion_tokens": r[5] or 0,
                "reasoning_tokens": r[6] or 0,
                "cache_hit_rate": round((r[3] or 0) / (r[2] or 1), 4),
                "calls": r[7] or 0,
                "last_active": r[8].isoformat() if r[8] else "",
                "created_at": r[9].isoformat() if r[9] else "",
            }
            for r in rows
        ]

        # Total count
        count_result = await db.execute(select(func.count(func.distinct(TokenUsage.session_id))).where(*conds))
        total = count_result.scalar() or 0

        return sessions, total


async def token_usage_workspaces(user_id: int) -> list[dict]:
    """List workspaces that have token usage data, with aggregated stats."""
    from sqlalchemy import func, select

    async with async_session_factory() as db:
        result = await db.execute(
            select(
                Conversation.workspace,
                func.sum(TokenUsage.total_tokens).label("total"),
                func.coalesce(func.sum(func.coalesce(TokenUsage.call_count, 1)), 0).label("calls"),
            )
            .join(TokenUsage, TokenUsage.session_id == Conversation.session_id)
            .where(TokenUsage.user_id == user_id, Conversation.workspace != "")
            .group_by(Conversation.workspace)
            .order_by(func.sum(TokenUsage.total_tokens).desc())
        )
        return [{"workspace": r[0], "total_tokens": r[1] or 0, "calls": r[2] or 0} for r in result.fetchall()]


async def token_usage_session_detail(user_id: int, session_id: str, days: int = 365) -> dict | None:
    """Detailed token usage for a single session."""
    from sqlalchemy import select

    async with async_session_factory() as db:
        result = await db.execute(
            select(TokenUsage)
            .where(TokenUsage.user_id == user_id, TokenUsage.session_id == session_id, *_usage_window(days))
            .order_by(TokenUsage.id.asc())
        )
        rows = result.scalars().all()
        if not rows:
            return None

        # Totals
        total_prompt = sum(r.prompt_tokens for r in rows)
        total_cached = sum(r.cached_tokens for r in rows)
        total_non_cached = sum(r.non_cached_tokens for r in rows)
        total_completion = sum(r.completion_tokens for r in rows)
        total_reasoning = sum(r.reasoning_tokens for r in rows)
        total_tokens = sum(r.total_tokens for r in rows)

        # By agent
        agent_map: dict[str, dict] = {}
        for r in rows:
            if r.agent_name not in agent_map:
                agent_map[r.agent_name] = {
                    "agent_name": r.agent_name,
                    "prompt_tokens": 0,
                    "cached_tokens": 0,
                    "completion_tokens": 0,
                    "total_tokens": 0,
                    "calls": 0,
                }
            e = agent_map[r.agent_name]
            e["prompt_tokens"] += r.prompt_tokens
            e["cached_tokens"] += r.cached_tokens
            e["completion_tokens"] += r.completion_tokens
            e["total_tokens"] += r.total_tokens
            e["calls"] += r.call_count or 1

        # By model
        model_map: dict[str, dict] = {}
        for r in rows:
            if r.model not in model_map:
                model_map[r.model] = {
                    "model": r.model,
                    "prompt_tokens": 0,
                    "cached_tokens": 0,
                    "completion_tokens": 0,
                    "total_tokens": 0,
                    "calls": 0,
                }
            e = model_map[r.model]
            e["prompt_tokens"] += r.prompt_tokens
            e["cached_tokens"] += r.cached_tokens
            e["completion_tokens"] += r.completion_tokens
            e["total_tokens"] += r.total_tokens
            e["calls"] += r.call_count or 1

        return {
            "session_id": session_id,
            "total": {
                "prompt_tokens": total_prompt,
                "cached_tokens": total_cached,
                "non_cached_tokens": total_non_cached,
                "completion_tokens": total_completion,
                "reasoning_tokens": total_reasoning,
                "total_tokens": total_tokens,
                "cache_hit_rate": round(total_cached / total_prompt, 4) if total_prompt > 0 else 0,
                "calls": sum((r.call_count or 1) for r in rows),
            },
            "by_agent": list(agent_map.values()),
            "by_model": list(model_map.values()),
            "records": [_usage_to_dict(r) for r in rows],
        }


async def token_usage_session_summary(user_id: int, session_id: str) -> dict:
    """Lightweight per-session summary for the chat UI stats bar.

    Aggregates token_usage (input cached/non-cached, output, calls) plus
    cumulative wall time from main agent_runs (parent_run_id IS NULL, so
    sub-agent runs are not double counted).
    Returns zeroed fields instead of 404 when there is no data yet.
    """
    import json

    from sqlalchemy import func, select

    async with async_session_factory() as db:
        agg = await db.execute(
            select(
                func.coalesce(func.sum(func.coalesce(TokenUsage.call_count, 1)), 0),
                func.coalesce(func.sum(TokenUsage.prompt_tokens), 0),
                func.coalesce(func.sum(TokenUsage.cached_tokens), 0),
                func.coalesce(func.sum(TokenUsage.non_cached_tokens), 0),
                func.coalesce(func.sum(TokenUsage.completion_tokens), 0),
                func.coalesce(func.sum(TokenUsage.reasoning_tokens), 0),
                func.coalesce(func.sum(TokenUsage.total_tokens), 0),
                func.min(TokenUsage.created_at),
                func.max(TokenUsage.created_at),
            ).where(TokenUsage.user_id == user_id, TokenUsage.session_id == session_id)
        )
        (
            calls,
            prompt_tokens,
            cached_tokens,
            non_cached_tokens,
            completion_tokens,
            reasoning_tokens,
            total_tokens,
            first_call_at,
            last_call_at,
        ) = agg.one()

        run_agg = await db.execute(
            select(
                func.count(AgentRun.id),
                func.coalesce(func.sum(AgentRun.elapsed), 0),
            ).where(
                AgentRun.user_id == user_id,
                AgentRun.session_id == session_id,
                AgentRun.parent_run_id.is_(None),
            )
        )
        turns, elapsed = run_agg.one()

        latest_usage = (
            await db.execute(
                select(TokenUsage)
                .where(TokenUsage.user_id == user_id, TokenUsage.session_id == session_id)
                .order_by(TokenUsage.id.desc())
                .limit(1)
            )
        ).scalar_one_or_none()

        conv_row = (
            await db.execute(
                select(Conversation.id, Conversation.tokens, Conversation.model)
                .where(Conversation.user_id == user_id, Conversation.session_id == session_id)
                .limit(1)
            )
        ).one_or_none()

        context_tokens = 0
        context_limit = 0
        compressed_after_usage = False
        if conv_row is not None and (conv_row.tokens or 0) == 0 and latest_usage is not None:
            latest_compress_at = (
                await db.execute(
                    select(Message.created_at)
                    .where(Message.conversation_id == conv_row.id, Message.role == "compress")
                    .order_by(Message.id.desc())
                    .limit(1)
                )
            ).scalar_one_or_none()
            if (
                latest_compress_at is not None
                and latest_usage.created_at is not None
                and latest_compress_at >= latest_usage.created_at
            ):
                compressed_after_usage = True

        if latest_usage is not None and not compressed_after_usage:
            if (latest_usage.context_tokens or 0) > 0:
                context_tokens = int(latest_usage.context_tokens)
            elif (latest_usage.call_count or 1) <= 1:
                context_tokens = max(
                    int(latest_usage.prompt_tokens or 0)
                    + int(latest_usage.completion_tokens or 0)
                    - int(latest_usage.reasoning_tokens or 0),
                    0,
                )
            elif conv_row is not None:
                # Legacy multi-step ACP row (call_count > 1) stored cumulative turn tokens
                # in TokenUsage; recover the real context occupancy from the latest stats row.
                stats_content = (
                    await db.execute(
                        select(Message.content)
                        .where(Message.conversation_id == conv_row.id, Message.role == "stats")
                        .order_by(Message.id.desc())
                        .limit(1)
                    )
                ).scalar_one_or_none()
                if stats_content:
                    try:
                        parsed_stats = json.loads(stats_content)
                        if isinstance(parsed_stats, dict) and isinstance(parsed_stats.get("tokens"), int):
                            context_tokens = max(int(parsed_stats["tokens"]), 0)
                    except Exception:
                        pass
                if context_tokens == 0 and (conv_row.tokens or 0) > 0:
                    context_tokens = int(conv_row.tokens)

        if latest_usage is not None and (latest_usage.context_limit or 0) > 0:
            context_limit = int(latest_usage.context_limit)
        else:
            model_for_limit = (
                (latest_usage.model if latest_usage is not None and latest_usage.model else "")
                or (conv_row.model if conv_row is not None and conv_row.model else "")
            )
            if model_for_limit:
                from crabagent.core.agent.token_limits import get_model_token_limit

                context_limit = int(get_model_token_limit(model_for_limit))

    prompt_tokens = int(prompt_tokens or 0)
    cached_tokens = int(cached_tokens or 0)
    return {
        "session_id": session_id,
        "total_tokens": int(total_tokens or 0),
        "prompt_tokens": prompt_tokens,
        "cached_tokens": cached_tokens,
        "non_cached_tokens": int(non_cached_tokens or 0),
        "completion_tokens": int(completion_tokens or 0),
        "reasoning_tokens": int(reasoning_tokens or 0),
        "cache_hit_rate": round(cached_tokens / prompt_tokens, 4) if prompt_tokens > 0 else 0,
        "context_tokens": context_tokens,
        "context_limit": context_limit,
        "context_usage_rate": round(context_tokens / context_limit, 4) if context_limit > 0 else 0,
        "calls": int(calls or 0),
        "turns": int(turns or 0),
        "elapsed": round(float(elapsed or 0), 1),
        "first_call_at": first_call_at.isoformat() if first_call_at else "",
        "last_call_at": last_call_at.isoformat() if last_call_at else "",
    }


# ── Execution span persistence and queries ──


async def execution_span_batch_create(session_id: str, run_id: str, spans: list[dict]) -> None:
    """Batch insert execution spans for a single run.

    In-memory spans use ``_id`` (a per-run counter starting from 1) as the
    identity, and ``parent_id`` references that counter.  The database uses an
    auto-increment primary key, so we must remap ``_id`` → DB ``id`` and fix
    ``parent_id`` references accordingly.
    """
    if not spans:
        return
    # Build the mapping: in-memory _id → database row id
    id_map: dict[int | None, int | None] = {None: None}
    async with async_session_factory() as db:
        for s in spans:
            row = ExecutionSpan(
                session_id=session_id,
                run_id=run_id,
                parent_id=None,  # will be updated after flush
                seq=s.get("seq", 0),
                span_type=s.get("span_type", "llm_call"),
                name=s.get("name", ""),
                agent_name=s.get("agent_name", ""),
                source=s.get("source", ""),
                provider=s.get("provider", ""),
                started_at=s.get("started_at", _time.time()),
                duration_ms=s.get("duration_ms", 0),
                prompt_tokens=s.get("prompt_tokens", 0),
                completion_tokens=s.get("completion_tokens", 0),
                cached_tokens=s.get("cached_tokens", 0),
                reasoning_tokens=s.get("reasoning_tokens", 0),
                status=s.get("status", "ok"),
                summary=s.get("summary", ""),
                error=s.get("error", ""),
            )
            db.add(row)
            await db.flush()
            mem_id = s.get("_id")
            id_map[mem_id] = row.id

        # Second pass: fix parent_id references using the id_map
        for s in spans:
            mem_id = s.get("_id")
            db_id = id_map.get(mem_id)
            if db_id is None:
                continue
            parent_mem_id = s.get("parent_id")
            db_parent_id = id_map.get(parent_mem_id)
            if db_parent_id is not None:
                from sqlalchemy import update

                await db.execute(update(ExecutionSpan).where(ExecutionSpan.id == db_id).values(parent_id=db_parent_id))

        await db.commit()


def _span_to_dict(s: ExecutionSpan) -> dict:
    return {
        "id": s.id,
        "session_id": s.session_id,
        "run_id": s.run_id,
        "parent_id": s.parent_id,
        "seq": s.seq,
        "span_type": s.span_type,
        "name": s.name,
        "agent_name": s.agent_name,
        "source": s.source,
        "provider": s.provider,
        "started_at": s.started_at,
        "duration_ms": s.duration_ms,
        "prompt_tokens": s.prompt_tokens,
        "completion_tokens": s.completion_tokens,
        "cached_tokens": s.cached_tokens,
        "reasoning_tokens": s.reasoning_tokens,
        "status": s.status,
        "summary": s.summary,
        "error": s.error,
        "attributes": s.attributes,
        "created_at": s.created_at.isoformat() if s.created_at else "",
    }


async def get_spans_by_session(session_id: str) -> list[dict]:
    """Return all spans for a session, ordered by start time."""
    from sqlalchemy import select

    async with async_session_factory() as db:
        result = await db.execute(
            select(ExecutionSpan)
            .where(ExecutionSpan.session_id == session_id)
            .order_by(ExecutionSpan.started_at, ExecutionSpan.id)
        )
        return [_span_to_dict(s) for s in result.scalars().all()]


async def get_spans_by_run(session_id: str, run_id: str) -> list[dict]:
    """Return all spans for a specific run."""
    from sqlalchemy import select

    async with async_session_factory() as db:
        result = await db.execute(
            select(ExecutionSpan)
            .where(
                ExecutionSpan.session_id == session_id,
                ExecutionSpan.run_id == run_id,
            )
            .order_by(ExecutionSpan.started_at, ExecutionSpan.id)
        )
        return [_span_to_dict(s) for s in result.scalars().all()]


async def get_session_runs(session_id: str) -> list[dict]:
    """Return a summary of each run in the session (one row per run_id)."""
    from sqlalchemy import func, select

    async with async_session_factory() as db:
        result = await db.execute(
            select(
                ExecutionSpan.run_id,
                func.count(ExecutionSpan.id).label("span_count"),
                func.sum(ExecutionSpan.prompt_tokens).label("prompt_tokens"),
                func.sum(ExecutionSpan.completion_tokens).label("completion_tokens"),
                func.min(ExecutionSpan.started_at).label("started_at"),
                func.max(ExecutionSpan.started_at + ExecutionSpan.duration_ms / 1000.0).label("ended_at"),
                func.min(ExecutionSpan.agent_name).label("agent_name"),
            )
            .where(ExecutionSpan.session_id == session_id)
            .group_by(ExecutionSpan.run_id)
            .order_by(func.min(ExecutionSpan.started_at).desc())
        )
        runs = []
        for row in result.fetchall():
            runs.append(
                {
                    "run_id": row.run_id,
                    "span_count": row.span_count,
                    "prompt_tokens": row.prompt_tokens or 0,
                    "completion_tokens": row.completion_tokens or 0,
                    "total_tokens": (row.prompt_tokens or 0) + (row.completion_tokens or 0),
                    "started_at": row.started_at,
                    "ended_at": row.ended_at,
                    "agent_name": row.agent_name or "",
                }
            )
        return runs
