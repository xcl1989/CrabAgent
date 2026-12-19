from __future__ import annotations

import asyncio
import json
import logging
from pathlib import Path

from fastapi import APIRouter, Depends, HTTPException, Query, Request, status
from fastapi.responses import PlainTextResponse
from pydantic import BaseModel
from sqlalchemy import select, text
from sqlalchemy.ext.asyncio import AsyncSession

from crabagent.core.database import BrowserTask, Conversation, Message, User, WorkspacePreference, get_db
from crabagent.serve.api.prompt import _tasks
from crabagent.serve.deps import get_current_user, get_owned_conversation
from crabagent.serve.services import conversation as conv_svc
from crabagent.serve.services.chat_prompt import get_chat_base_prompt
from crabagent.serve.services.message import get_messages, message_to_dict
from crabagent.serve.services.voice_session import (
    VoiceExecution,
    VoiceRoute,
    personal_workspace,
    resolve_execution,
    route_voice,
)

router = APIRouter(prefix="/sessions", tags=["sessions"])


class CreateSessionRequest(BaseModel):
    title: str = ""
    workspace: str = ""
    model: str = ""


class UpdateSessionRequest(BaseModel):
    title: str | None = None
    history_searchable: bool | None = None
    pinned: bool | None = None
    archived: bool | None = None


class DuplicateSessionRequest(BaseModel):
    # Copy the active branch's messages too. False = settings only.
    deep: bool = True


TITLE_MAX_LEN = 200


def _normalize_title(raw: str) -> str:
    title = (raw or "").strip()
    if not title:
        raise HTTPException(status_code=400, detail="Title cannot be empty")
    if len(title) > TITLE_MAX_LEN:
        raise HTTPException(status_code=400, detail=f"Title too long (max {TITLE_MAX_LEN} chars)")
    return title


class CompressSessionRequest(BaseModel):
    model: str = ""
    provider: str = ""


class CompressSessionResponse(BaseModel):
    summary: str
    model: str
    provider: str
    original_count: int


class SessionResponse(BaseModel):
    source: str = "chat"
    voice_app: str = ""
    session_id: str
    title: str
    workspace: str
    model: str
    provider: str = ""
    agent: str = "default"
    active_branch: str = "main"
    prompt_locale: str = ""
    history_searchable: bool = True
    collaboration_disabled: bool = False
    pinned: bool = False
    archived: bool = False
    title_source: str = ""
    created_at: str | None = None
    updated_at: str | None = None


def _conv_to_response(conv) -> SessionResponse:
    return SessionResponse(
        session_id=conv.session_id,
        source=getattr(conv, "source", None) or "chat",
        voice_app=getattr(conv, "voice_app", None) or "",
        title=conv.title,
        workspace=conv.workspace,
        model=conv.model,
        provider=getattr(conv, "provider", "") or "",
        agent=getattr(conv, "agent", None) or "default",
        active_branch=conv.active_branch or "main",
        prompt_locale=getattr(conv, "prompt_locale", "") or "",
        history_searchable=getattr(conv, "history_searchable", True),
        collaboration_disabled=getattr(conv, "collaboration_disabled", False),
        pinned=bool(getattr(conv, "pinned", False)),
        archived=bool(getattr(conv, "archived", False)),
        title_source=getattr(conv, "title_source", "") or "",
        created_at=conv.created_at.isoformat() if conv.created_at else None,
        updated_at=conv.updated_at.isoformat() if conv.updated_at else None,
    )


@router.get("", response_model=list[SessionResponse])
async def list_sessions(
    workspace: str | None = Query(None, description="Filter by workspace path"),
    browser_only: bool = Query(False, description="Only sessions with collaboration browser tasks"),
    include_archived: bool = Query(False, description="Include archived sessions in the list"),
    limit: int = Query(50, ge=1, le=200, description="Max sessions to return"),
    offset: int = Query(0, ge=0, description="Pagination offset"),
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    convs = await conv_svc.list_conversations(
        db, user.id, limit=limit, offset=offset, workspace=workspace, include_archived=include_archived
    )
    if browser_only:
        task_sessions = await db.execute(
            select(BrowserTask.session_id).where(BrowserTask.user_id == user.id).distinct()
        )
        allowed_ids = set(task_sessions.scalars())
        convs = [conv for conv in convs if conv.session_id in allowed_ids]
    return [_conv_to_response(c) for c in convs]


class SearchResultItem(BaseModel):
    session_id: str
    title: str
    snippet: str
    role: str
    updated_at: str | None = None


@router.post("/{session_id}/compress", response_model=CompressSessionResponse)
async def compress_session(
    session_id: str,
    req: CompressSessionRequest,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
    request: Request = None,  # type: ignore[assignment]
):
    """Persist a user-triggered compression using the normal compression pipeline."""
    if session_id in _tasks and not _tasks[session_id].done():
        raise HTTPException(status_code=409, detail="Session is already processing a prompt")

    conv = await get_owned_conversation(db, session_id, user)
    branch_id = conv.active_branch or "main"
    records = await get_messages(db, conv.id, branch_id=branch_id)
    records = [msg for msg in records if msg.role not in ("stats",)]
    if len(records) < 2:
        raise HTTPException(status_code=400, detail="Not enough messages to compress")

    from crabagent.core.agent.compress import compress_context
    from crabagent.core.agent.context import AgentContext
    from crabagent.core.agent.loop import _litellm_params, _resolve_provider
    from crabagent.core.config import settings
    from crabagent.core.proxy import resolve_llm_proxy
    from crabagent.serve.services.persistence import PersistenceListener

    provider_name = req.provider or conv.provider or None
    provider = await _resolve_provider(provider_name)
    proxy = await resolve_llm_proxy(provider)
    model_name = req.model or conv.model or settings.default_model
    model = model_name
    if "/" not in model:
        if provider.provider_type == "chatgpt":
            model = f"chatgpt/{model}"
        elif provider.provider_type != "gemini-subscription":
            # gemini-subscription keeps the bare slug: it bypasses litellm.
            model = f"openai/{model}"

    workspace = (Path(conv.workspace).expanduser() if conv.workspace else Path.cwd()).resolve()
    locale = getattr(user, "locale", None) or settings.language or "en"
    base_prompt = await get_chat_base_prompt(conv, workspace, locale)

    # Manual compression must use the same context slicing, summarization,
    # persistence, and failure handling as automatic compression.
    context = AgentContext(
        workspace=workspace,
        messages=[message_to_dict(msg) for msg in records],
        system_prompt=base_prompt,
        locale=locale,
    )
    persistence = PersistenceListener(conversation_id=conv.id, branch_id=branch_id)
    context.metadata["_persistence"] = persistence
    # compress_context dispatches on resolved_provider_type (gemini bypasses litellm).
    context.metadata["resolved_provider_type"] = provider.provider_type
    context.metadata["session_id"] = session_id

    # Forward manual compression events (COMPRESS_START / COMPRESS_DELTA /
    # CONTEXT_COMPRESSED) to live session SSE subscribers so the UI shows progress.
    import time as _time

    from crabagent.core.event import EventType

    async def _forward_compress_event(event):
        if request is None:
            return
        queues = getattr(request.app.state, "event_queues", {})
        now = _time.time()
        is_crit = event.type in (EventType.COMPRESS_START, EventType.CONTEXT_COMPRESSED, EventType.AGENT_ERROR)
        for qid, entry in list(queues.items()):
            if not isinstance(entry, tuple) or len(entry) < 4 or entry[0] != session_id:
                continue
            sid, critical_q, stream_q, _ts = entry
            if is_crit:
                critical_q.put_nowait(event)
            else:
                try:
                    stream_q.put_nowait(event)
                except asyncio.QueueFull:
                    pass
            queues[qid] = (sid, critical_q, stream_q, now)

    context.event_bus.subscribe(_forward_compress_event)
    await compress_context(context, _litellm_params(provider, proxy, session_id=session_id), model)

    summary_message = next((msg for msg in context.messages if msg.get("role") == "compress"), None)
    if not summary_message:
        raise HTTPException(status_code=502, detail="Context compression failed; original messages were kept")

    # The next prompt restores this value into AgentContext before checking the
    # automatic compression threshold. The manual summary replaces that context,
    # so retaining the pre-compression token count would trigger a needless
    # second compression on the next turn.
    conv.tokens = 0
    await db.commit()
    summary = summary_message["content"]

    return CompressSessionResponse(
        summary=summary,
        model=model_name,
        provider=provider.name,
        original_count=len(records),
    )


@router.get("/search", response_model=list[SearchResultItem])
async def search_sessions(
    q: str = Query(..., min_length=1, description="Search keyword"),
    workspace: str | None = Query(None, description="Filter by workspace path"),
    limit: int = Query(20, ge=1, le=100),
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Full-text search across session titles and message content.

    Uses jieba-tokenized FTS5 (messages_fts_cjk) for Chinese + English,
    with LIKE fallback for edge cases.
    """
    seen = set()
    items = []

    # Tokenize query with jieba off the event loop for CJK-aware FTS5 search
    from crabagent.core.fts import segment as _segment

    tokenized_q = (await asyncio.to_thread(_segment, q)).strip() or q
    # Use prefix matching (*) so partial token search works
    # e.g. "项目" → "项目*" matches token "项目管理"
    fts_query = " ".join(t + "*" for t in tokenized_q.split()) if tokenized_q else tokenized_q

    # 1) FTS5-CJK search (jieba-tokenized, handles Chinese + English)
    ws_filter = "AND c.workspace = :workspace" if workspace else ""
    cjk_sql = text(f"""
        SELECT c.session_id, c.title, m.content, m.role, c.updated_at
        FROM messages_fts_cjk
        JOIN messages m ON messages_fts_cjk.rowid = m.id
        JOIN conversations c ON m.conversation_id = c.id
        WHERE messages_fts_cjk MATCH :q
          AND c.user_id = :user_id
          AND c.history_searchable = 1
          {ws_filter}
          AND m.role IN ('user', 'assistant')
          AND m.compressed = 0
        ORDER BY rank
        LIMIT :lim
    """)
    cjk_params: dict = {"q": fts_query, "user_id": user.id, "lim": limit}
    if workspace:
        cjk_params["workspace"] = workspace
    try:
        result = await db.execute(cjk_sql, cjk_params)
        cjk_rows = result.fetchall()
    except Exception:
        cjk_rows = []

    # 2) LIKE fallback only when FTS5 didn't already fill `limit` distinct sessions
    cjk_distinct_sessions = len({row[0] for row in cjk_rows})
    like_rows = []
    if cjk_distinct_sessions < limit:
        like_sql = text(f"""
            SELECT c.session_id, c.title, m.content, m.role, c.updated_at
            FROM messages m
            JOIN conversations c ON m.conversation_id = c.id
            WHERE c.user_id = :user_id
              AND c.history_searchable = 1
              AND m.content LIKE :like_q
              {ws_filter}
              AND m.role IN ('user', 'assistant')
              AND m.compressed = 0
            ORDER BY c.updated_at DESC
            LIMIT :lim
        """)
        like_params: dict = {"like_q": f"%{q}%", "user_id": user.id, "lim": limit}
        if workspace:
            like_params["workspace"] = workspace
        try:
            result = await db.execute(like_sql, like_params)
            like_rows = result.fetchall()
        except Exception:
            like_rows = []

    # 3) Merge: FTS5 first (ranked), then LIKE (deduplicated)
    for row in cjk_rows + like_rows:
        if len(items) >= limit:
            break
        session_id = row[0]
        if session_id in seen:
            continue
        seen.add(session_id)
        content = row[2] or ""
        role = row[3] or "user"
        # Extract plain text from possible JSON content_blocks
        plain = content
        if content.startswith("[") and content.endswith("]"):
            try:
                import json as _j

                blocks = _j.loads(content)
                texts = []
                for b in blocks:
                    if isinstance(b, dict) and b.get("type") == "text":
                        texts.append(b.get("text", ""))
                plain = " ".join(texts)
            except Exception:
                pass
        # Build snippet around match
        idx = plain.lower().find(q.lower())
        if idx >= 0:
            start = max(0, idx - 40)
            end = min(len(plain), idx + len(q) + 40)
            snippet = ("…" if start > 0 else "") + plain[start:end] + ("…" if end < len(plain) else "")
        else:
            snippet = plain[:100]
        items.append(
            SearchResultItem(
                session_id=session_id,
                title=row[1] or "",
                snippet=snippet,
                role=role,
                updated_at=str(row[4]) if row[4] else None,
            )
        )

    # Also search titles directly (supplements FTS5 results)
    title_sql = text(f"""
        SELECT session_id, title, updated_at FROM conversations
        WHERE user_id = :user_id
          AND history_searchable = 1
          AND title LIKE :like_q
          {"AND workspace = :workspace" if workspace else ""}
        ORDER BY updated_at DESC
        LIMIT :lim
    """)
    title_params: dict = {"like_q": f"%{q}%", "user_id": user.id, "lim": limit}
    if workspace:
        title_params["workspace"] = workspace
    result = await db.execute(title_sql, title_params)
    for row in result.fetchall():
        if row[0] not in seen:
            items.append(
                SearchResultItem(
                    session_id=row[0],
                    title=row[1] or "",
                    snippet="",
                    role="",
                    updated_at=str(row[2]) if row[2] else None,
                )
            )

    return items[:limit]


class WorkspaceInfo(BaseModel):
    workspace: str
    session_count: int
    last_active: str | None = None
    hidden: bool = False
    pinned: bool = False
    sort_order: int = 0


class UpdateWorkspacePreferenceRequest(BaseModel):
    hidden: bool | None = None
    pinned: bool | None = None
    sort_order: int | None = None
    current_workspace: str = ""


class ReorderWorkspacesRequest(BaseModel):
    workspaces: list[str]


async def _workspace_infos(db: AsyncSession, user_id: int) -> list[WorkspaceInfo]:
    result = await db.execute(
        select(Conversation.workspace, Conversation.session_id, Conversation.updated_at)
        .where(Conversation.user_id == user_id, Conversation.workspace != "")
        .order_by(Conversation.updated_at.desc())
    )
    preferences = await db.execute(select(WorkspacePreference).where(WorkspacePreference.user_id == user_id))
    by_workspace = {pref.workspace: pref for pref in preferences.scalars()}
    seen: dict[str, WorkspaceInfo] = {}
    default_order: dict[str, int] = {}
    for workspace, _, updated_at in result.fetchall():
        if workspace in seen:
            seen[workspace].session_count += 1
            continue
        default_order[workspace] = len(default_order)
        pref = by_workspace.get(workspace)
        seen[workspace] = WorkspaceInfo(
            workspace=workspace,
            session_count=1,
            last_active=updated_at.isoformat() if updated_at else None,
            hidden=pref.hidden if pref else False,
            pinned=pref.pinned if pref else False,
            sort_order=pref.sort_order if pref else 0,
        )
    return sorted(
        seen.values(),
        key=lambda ws: (
            not ws.pinned,
            ws.sort_order if ws.workspace in by_workspace else 100000 + default_order[ws.workspace],
        ),
    )


@router.get("/workspaces", response_model=list[WorkspaceInfo])
async def list_workspaces(
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    return await _workspace_infos(db, user.id)


@router.patch("/workspace-preferences/{workspace:path}", response_model=WorkspaceInfo)
async def update_workspace_preference(
    workspace: str,
    req: UpdateWorkspacePreferenceRequest,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    if not workspace:
        raise HTTPException(status_code=400, detail="Workspace is required")
    current_workspace = req.current_workspace or str(Path.cwd().resolve())
    if req.hidden and workspace == current_workspace:
        raise HTTPException(status_code=400, detail="The current workspace cannot be hidden")

    result = await db.execute(
        select(WorkspacePreference).where(
            WorkspacePreference.user_id == user.id,
            WorkspacePreference.workspace == workspace,
        )
    )
    preference = result.scalar_one_or_none()
    if preference is None:
        preference = WorkspacePreference(user_id=user.id, workspace=workspace)
        db.add(preference)
    for field in ("hidden", "pinned", "sort_order"):
        value = getattr(req, field)
        if value is not None:
            setattr(preference, field, value)
    await db.commit()

    for item in await _workspace_infos(db, user.id):
        if item.workspace == workspace:
            return item
    raise HTTPException(status_code=404, detail="Workspace not found")


@router.put("/workspace-preferences/reorder", response_model=list[WorkspaceInfo])
async def reorder_workspaces(
    req: ReorderWorkspacesRequest,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    existing = {item.workspace for item in await _workspace_infos(db, user.id)}
    if len(req.workspaces) != len(set(req.workspaces)) or not set(req.workspaces).issubset(existing):
        raise HTTPException(status_code=400, detail="Invalid workspace order")

    preferences = await db.execute(select(WorkspacePreference).where(WorkspacePreference.user_id == user.id))
    by_workspace = {pref.workspace: pref for pref in preferences.scalars()}
    for index, workspace in enumerate(req.workspaces):
        preference = by_workspace.get(workspace)
        if preference is None:
            preference = WorkspacePreference(user_id=user.id, workspace=workspace)
            db.add(preference)
        preference.sort_order = index
    await db.commit()
    return await _workspace_infos(db, user.id)


@router.get("/current-workspace")
async def get_current_workspace():
    return {"workspace": str(Path.cwd().resolve())}


@router.get("/project-memory")
async def get_project_memory(
    user: User = Depends(get_current_user),
    workspace: str = Query("", description="Workspace path. Defaults to CWD."),
):
    """Return aggregated project memory for the given workspace."""
    ws = Path(workspace).resolve() if workspace else Path.cwd().resolve()
    from crabagent.core.project_memory import load_project_memory

    pm = await load_project_memory(user.id, ws)
    if pm is None:
        return {
            "workspace": str(ws),
            "tech_stack": [],
            "recent_lessons": [],
            "lesson_count": 0,
            "last_active": "",
        }
    return {
        "workspace": pm.workspace,
        "tech_stack": pm.tech_stack,
        "recent_lessons": pm.recent_lessons,
        "lesson_count": pm.lesson_count,
        "last_active": pm.last_active,
    }


async def _bind_session_in_own_session(user_id: int, session_id: str, what: str) -> None:
    """Bind a fresh conversation to its workspace project on a *separate* DB session.

    ``ensure_session_binding`` takes over the session it is given — it ``rollback()``s
    and then runs ``BEGIN IMMEDIATE`` to grab SQLite's writer lock. A rollback expires
    every object in that session regardless of ``expire_on_commit``, so running it on
    the request's own session left the cached ``User`` detached *and* expired, and the
    next request that hit the user cache died with ``DetachedInstanceError``.
    """
    from crabagent.core.collaboration.auto_binding import ensure_session_binding
    from crabagent.core.database import async_session_factory

    try:
        async with async_session_factory() as binding_db:
            await ensure_session_binding(binding_db, user_id, session_id)
    except Exception:
        logging.getLogger(__name__).exception("Could not bind %s; retry on first prompt", what)


@router.post("", response_model=SessionResponse, status_code=status.HTTP_201_CREATED)
async def create_session(
    req: CreateSessionRequest,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    conv = await conv_svc.create_conversation(
        db,
        user_id=user.id,
        workspace=req.workspace,
        model=req.model,
        title=req.title,
    )
    response = _conv_to_response(conv)
    if conv.workspace:
        await _bind_session_in_own_session(user.id, response.session_id, "new project session")
    return response


@router.post("/voice-route")
async def voice_route(req: VoiceRoute, user: User = Depends(get_current_user), db: AsyncSession = Depends(get_db)):
    conv, created = await route_voice(db, user.id, req)
    task = _tasks.get(conv.session_id)
    if task and not task.done():
        raise HTTPException(409, "目标会话正在执行，请稍后再试")
    choice = VoiceExecution(model=conv.model, provider=conv.provider, agent=conv.agent, effort=conv.voice_effort or "")
    if not created:
        if req.strategy == "current":
            choice = req.execution
        else:
            is_acp = False
            if choice.agent and choice.agent != "default":
                from crabagent.core.agent.agents import get_agent

                profile = await get_agent(choice.agent)
                is_acp = bool(profile and profile.get("runtime", "llm") == "acp")
            if not is_acp and (not choice.model or not choice.provider):
                raise HTTPException(409, "原会话的模型配置缺失，请说“新任务”重新开始")
        choice = await resolve_execution(choice)
    return {
        "execution": choice,
        "session": _conv_to_response(conv),
        "created": created,
        "personal": conv.workspace == str(personal_workspace(user.id)),
    }


@router.get("/{session_id}", response_model=SessionResponse)
async def get_session(
    session_id: str,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    conv = await get_owned_conversation(db, session_id, user)
    return _conv_to_response(conv)


@router.patch("/{session_id}", response_model=SessionResponse)
async def update_session(
    session_id: str,
    req: UpdateSessionRequest,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    await get_owned_conversation(db, session_id, user)
    updates = {k: v for k, v in req.model_dump().items() if v is not None}
    if "title" in updates:
        updates["title"] = _normalize_title(updates["title"])
        # Manual titles are sticky; update_conversation lets this rename through.
        updates["title_source"] = "manual"
        updates["auto_titled"] = True
    conv = await conv_svc.update_conversation(db, session_id, **updates)
    if conv is None:
        raise HTTPException(status_code=404, detail="Session not found")
    return _conv_to_response(conv)


@router.post("/{session_id}/duplicate", response_model=SessionResponse, status_code=status.HTTP_201_CREATED)
async def duplicate_session(
    session_id: str,
    req: DuplicateSessionRequest | None = None,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Copy a session: settings always, active-branch messages when ``deep``."""
    conv = await get_owned_conversation(db, session_id, user)
    from crabagent.serve.services.session_copy import duplicate_conversation

    new_conv = await duplicate_conversation(db, conv, user.id, deep=(req.deep if req else True))
    response = _conv_to_response(new_conv)
    if new_conv.workspace:
        await _bind_session_in_own_session(user.id, response.session_id, "duplicated session")
    return response


@router.delete("/{session_id}", status_code=status.HTTP_204_NO_CONTENT)
async def delete_session(
    session_id: str,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    await get_owned_conversation(db, session_id, user)
    await conv_svc.delete_conversation(db, session_id)


@router.get("/{session_id}/report", response_class=PlainTextResponse)
async def get_session_report(
    session_id: str,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    conv = await get_owned_conversation(db, session_id, user)
    result = await db.execute(select(Message).where(Message.conversation_id == conv.id).order_by(Message.id))
    msgs = result.scalars().all()

    lines = [f"# {conv.title or 'Conversation Report'}\n"]
    lines.append(f"Session: {session_id}")
    lines.append(f"Created: {conv.created_at.isoformat() if conv.created_at else 'N/A'}\n")

    user_msgs = [m for m in msgs if m.role == "user"]
    assistant_msgs = [m for m in msgs if m.role == "assistant"]
    sub_agent_msgs = [m for m in msgs if m.role == "sub_agent"]

    for m in user_msgs:
        lines.append(f"## User\n\n{m.content or ''}\n")

    for m in sub_agent_msgs:
        try:
            data = json.loads(m.content)
            name = data.get("display_name") or data.get("agent_name") or m.name or "Agent"
            text = data.get("text", m.content)
            elapsed = data.get("elapsed")
            tokens = data.get("tokens")
            iterations = data.get("iterations")
            meta = []
            if elapsed is not None:
                meta.append(f"{elapsed}s")
            if tokens is not None:
                meta.append(f"{tokens} tokens")
            if iterations is not None:
                meta.append(f"{iterations} steps")
            meta_str = f" ({', '.join(meta)})" if meta else ""
            lines.append(f"### {name}{meta_str}\n\n{text}\n")
        except (json.JSONDecodeError, TypeError):
            lines.append(f"### {m.name or 'Agent'}\n\n{m.content or ''}\n")

    for m in assistant_msgs:
        if m.content:
            lines.append(f"## Assistant\n\n{m.content}\n")

    lines.append("---\n")
    lines.append("*Generated by CrabAgent*")
    return "\n".join(lines)


class AgentSwitchRequest(BaseModel):
    agent: str


@router.post("/{session_id}/agent")
async def switch_agent(
    session_id: str,
    req: AgentSwitchRequest,
    db: AsyncSession = Depends(get_db),
    user: User = Depends(get_current_user),
):
    conv = await conv_svc.get_conversation(db, session_id)
    if not conv or conv.user_id != user.id:
        from fastapi import HTTPException

        raise HTTPException(status_code=404, detail="Session not found")

    await conv_svc.update_conversation(db, session_id, agent=req.agent)

    # NOTE: agent_switch is NOT persisted here anymore — it's deferred to the next
    # user prompt (prompt.py) to avoid interleaving with in-flight tool_calls/tool
    # responses. The prompt handler compares the last active agent from message
    # history with the current effective_agent and only inserts a switch message
    # when the agent actually changed, placing it before the user's new message.

    return {"status": "ok", "session_id": session_id, "agent": req.agent}


@router.post("/{session_id}/reset-system-prompt")
async def reset_system_prompt(
    session_id: str,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Clear the cached system prompt so it gets rebuilt with the current locale on next message."""
    conv = await get_owned_conversation(db, session_id, user)
    if conv.system_prompt:
        conv.system_prompt = ""
        conv.prompt_locale = ""
        conv.prompt_schema_version = 0
        await db.commit()
    return {"status": "ok", "session_id": session_id}
