"""Mobile → desktop handoff (roadmap: iOS F1).

The phone hands a piece of work to the desktop. We create a conversation bound
to the configured default workspace, drop any attachments into a per-handoff
folder the agent can read with its normal tools, create a linked task, and
start the agent on the message. The phone then follows progress through the
regular task / task-request / SSE endpoints — nothing here is phone-specific
after creation.

Two request shapes are accepted:
- ``application/json``  — text only (``{"message": ..., "title": ...}``)
- ``multipart/form-data`` — text plus up to 5 attachments
"""

from __future__ import annotations

import re
from datetime import datetime
from pathlib import Path

from fastapi import APIRouter, Depends, HTTPException, Request, UploadFile
from pydantic import BaseModel, ValidationError

from crabagent.core.database import User, get_db
from crabagent.core.task.status import TaskStatus
from crabagent.serve.api.pairing import load_link_config
from crabagent.serve.api.prompt import PromptRequest, _start_prompt
from crabagent.serve.deps import get_current_user

router = APIRouter(prefix="/handoff", tags=["handoff"])

MAX_ATTACHMENTS = 5
MAX_BYTES = 20 * 1024 * 1024
SAFE_NAME = re.compile(r"[^A-Za-z0-9._\-\u4e00-\u9fff]+")


class HandoffResponse(BaseModel):
    task_id: int
    run_id: int
    session_id: str
    status: str
    workspace: str


class HandoffJSON(BaseModel):
    message: str = ""
    title: str = ""
    # Reuse an existing desktop conversation so one phone chat maps to one
    # desktop session instead of piling up a new session per handoff.
    session_id: str = ""
    # Phase 2: optional workspace override (must match default or a known user
    # workspace), desktop agent profile (e.g. "coder", "antigravity"), and model.
    workspace: str = ""
    agent_name: str = ""
    model: str = ""


def _safe_name(name: str) -> str:
    base = Path(name or "").name.strip()
    cleaned = SAFE_NAME.sub("_", base).strip("._") or "attachment"
    return cleaned[-120:]


async def _resolve_workspace(db, user: User, requested: str = "") -> str:
    from sqlalchemy import select

    from crabagent.core.database import Conversation

    cfg = await load_link_config(db)
    requested = (requested or "").strip()
    if requested:
        candidate = Path(requested).expanduser()
        if not candidate.is_dir():
            raise HTTPException(status_code=400, detail=f"指定的工作区不存在：{requested}")
        resolved = str(candidate.resolve())
        allowed: set[str] = set()
        if cfg.default_workspace:
            dp = Path(cfg.default_workspace).expanduser()
            if dp.is_dir():
                allowed.add(str(dp.resolve()))
        rows = (
            await db.execute(
                select(Conversation.workspace)
                .where(Conversation.user_id == user.id, Conversation.workspace != "")
                .distinct()
            )
        ).scalars().all()
        for ws in rows:
            if ws:
                p = Path(ws).expanduser()
                if p.is_dir():
                    allowed.add(str(p.resolve()))
        if resolved not in allowed:
            raise HTTPException(status_code=403, detail="该目录不在允许的桌面工作区列表中")
        return resolved

    if not cfg.default_workspace:
        raise HTTPException(
            status_code=400,
            detail="尚未设置默认工作区：请在桌面 CrabAgent 设置 →「手机联动」里选择一个。",
        )
    path = Path(cfg.default_workspace).expanduser()
    if not path.is_dir():
        raise HTTPException(status_code=400, detail=f"默认工作区不存在：{cfg.default_workspace}")
    return str(path.resolve())


async def _resolve_agent(db, user: User, requested: str = "") -> str:
    """Validate optional desktop agent_name; default to 'main'."""
    name = (requested or "").strip()
    if not name or name == "main":
        return "main"
    from sqlalchemy import select

    from crabagent.core.database import AgentProfile

    profile = (
        await db.execute(select(AgentProfile).where(AgentProfile.name == name, AgentProfile.user_id == user.id))
    ).scalar_one_or_none()
    if not profile or not profile.enabled:
        raise HTTPException(status_code=400, detail=f"桌面 Agent「{name}」不可用或未启用")
    if (profile.runtime or "llm") == "acp":
        try:
            from crabagent.core.acp.setup import evaluate_availability

            avail = evaluate_availability(profile)
            if avail != "ready":
                raise HTTPException(
                    status_code=400,
                    detail=f"外部 Agent「{profile.display_name}」尚未就绪（状态：{avail}），请先在桌面端完成连接检查。",
                )
        except HTTPException:
            raise
        except Exception:
            pass
    return profile.name


async def _run_handoff(
    *,
    request: Request,
    message: str,
    title: str,
    files: list[UploadFile],
    user: User,
    db,
    session_id: str = "",
    workspace: str = "",
    agent_name: str = "",
    model: str = "",
) -> HandoffResponse:
    from crabagent.core.task import service as task_service
    from crabagent.core.task.store import add_task
    from crabagent.serve.services.conversation import create_conversation

    message = (message or "").strip()
    files = files or []
    if not message and not files:
        raise HTTPException(status_code=400, detail="请提供要交办的内容或附件")
    if len(files) > MAX_ATTACHMENTS:
        raise HTTPException(status_code=400, detail=f"一次最多带 {MAX_ATTACHMENTS} 个附件")
    resolved_workspace = await _resolve_workspace(db, user, requested=workspace)
    resolved_agent = await _resolve_agent(db, user, requested=agent_name)

    # --- 1. Conversation bound to the workspace -----------------------------
    display_title = (title or "").strip()[:80] or (message.splitlines()[0][:60] if message else "来自手机的文件")
    conv = None
    if session_id:
        from crabagent.serve.services import conversation as conv_svc

        existing = await conv_svc.get_conversation(db, session_id)
        if existing and existing.user_id == user.id:
            conv = existing
    if conv is None:
        conv = await create_conversation(db, user.id, workspace=resolved_workspace, title=display_title)

    # --- 2. Attachments into the workspace so normal tools can read them ----
    inbox_name = datetime.now().strftime("%Y%m%d-%H%M%S") + "-" + conv.session_id[-4:]
    inbox = Path(resolved_workspace) / "来自手机" / inbox_name
    attachment_lines: list[str] = []
    if files:
        inbox.mkdir(parents=True, exist_ok=True)
        for upload in files:
            data = await upload.read()
            if len(data) > MAX_BYTES:
                raise HTTPException(status_code=413, detail=f"附件 {upload.filename} 超过 20 MB")
            name = _safe_name(upload.filename or "attachment")
            try:
                (inbox / name).write_bytes(data)
            except OSError as exc:
                raise HTTPException(status_code=500, detail=f"无法保存附件：{exc}") from exc
            attachment_lines.append(f"- {name}（已保存到工作区的 来自手机/{inbox.name}/ 目录）")

    # --- 3. Linked task --------------------------------------------------------
    task = await add_task(
        db,
        user_id=user.id,
        title=display_title,
        description=message[:4000],
        source="mobile",
        source_session=conv.session_id,
        workspace=resolved_workspace,
        owner_type="agent",
        owner_name=resolved_agent,
    )
    assert task is not None
    _, run_id = await task_service.start_agent_run(
        db, task["id"], user.id, agent_name=resolved_agent, session_id=conv.session_id, workspace=resolved_workspace
    )

    # --- 4. Start the agent on the composed message -----------------------------
    parts = [message] if message else []
    if attachment_lines:
        parts.append("附件：\n" + "\n".join(attachment_lines))
    parts.append("（这条任务来自手机转交。完成后请给出简洁结果，用户会在手机上查看。）")
    composed = "\n\n".join(parts)
    req = PromptRequest(
        message=composed,
        work_mode=True,
        agent=(None if resolved_agent == "main" else resolved_agent),
        model=(model.strip() or None),
    )
    try:
        await _start_prompt(conv.session_id, req, request, user, db)
    except HTTPException as exc:
        # The task row exists but nothing is running; mark it so the phone
        # does not show a permanently "in progress" item.
        from sqlalchemy import select

        from crabagent.core.database import Task

        stmt = select(Task).where(Task.id == task["id"], Task.user_id == user.id)
        row = (await db.execute(stmt)).scalar_one_or_none()
        if row:
            row.status = TaskStatus.FAILED.value
            row.warning_summary = f"桌面未能启动：{exc.detail}"
            row.active_run_id = None
            await db.commit()
        raise

    return HandoffResponse(
        task_id=task["id"],
        run_id=run_id,
        session_id=conv.session_id,
        status="started",
        workspace=resolved_workspace,
    )


@router.post("", response_model=HandoffResponse)
async def create_handoff(
    request: Request,
    user: User = Depends(get_current_user),
    db=Depends(get_db),
) -> HandoffResponse:
    """Text-only (JSON) or text + attachments (multipart). Branch on content type."""

    content_type = request.headers.get("content-type", "")
    if content_type.startswith("application/json"):
        try:
            body = HandoffJSON.model_validate_json(await request.body())
        except ValidationError as exc:
            raise HTTPException(status_code=422, detail=exc.errors()) from exc
        return await _run_handoff(
            request=request,
            message=body.message,
            title=body.title,
            files=[],
            user=user,
            db=db,
            session_id=body.session_id,
            workspace=body.workspace,
            agent_name=body.agent_name,
            model=body.model,
        )
    if content_type.startswith("multipart/form-data"):
        form = await request.form()
        files: list[UploadFile] = []
        for key, value in form.multi_items():
            if key == "files" and isinstance(value, UploadFile):
                files.append(value)
        message = str(form.get("message") or "")
        title = str(form.get("title") or "")
        session_id = str(form.get("session_id") or "")
        workspace = str(form.get("workspace") or "")
        agent_name = str(form.get("agent_name") or "")
        model = str(form.get("model") or "")
        return await _run_handoff(
            request=request,
            message=message,
            title=title,
            files=files,
            user=user,
            db=db,
            session_id=session_id,
            workspace=workspace,
            agent_name=agent_name,
            model=model,
        )
    raise HTTPException(status_code=415, detail="请使用 application/json 或 multipart/form-data")
