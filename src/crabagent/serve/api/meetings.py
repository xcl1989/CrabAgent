"""Meeting REST API: persistence, live transcript updates, structured minutes, audio retention, and follow-ups."""

from __future__ import annotations

import datetime
import json
import logging
import mimetypes
import shutil
from pathlib import Path
from typing import Any
from uuid import uuid4

from fastapi import APIRouter, Depends, File, Form, Header, HTTPException, Query, UploadFile
from fastapi.responses import FileResponse
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from crabagent.core.database import Meeting, User, agent_memory_upsert, get_db, utcnow
from crabagent.core.meeting.service import (
    ALLOWED_AUDIO_EXTENSIONS,
    MEETING_TEMPLATES,
    analyze_meeting,
    ask_meeting_copilot,
    export_meeting_markdown,
    meetings_audio_root,
    parse_imported_transcript,
    repair_minutes_dict,
    safe_filename_slug,
    safe_meeting_audio_path,
)
from crabagent.core.task.store import add_task
from crabagent.serve.deps import get_current_user

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/meetings", tags=["meetings"])

MAX_AUDIO_UPLOAD_BYTES = 300 * 1024 * 1024  # 300 MB


def _json_loads(raw: str | None, fallback: Any) -> Any:
    if not raw:
        return fallback
    try:
        return json.loads(raw)
    except Exception:
        return fallback


def _meeting_to_dict(m: Meeting, *, include_body: bool = True) -> dict[str, Any]:
    participants = _json_loads(m.participants_json, [])
    notes = _json_loads(m.notes_json, [])
    minutes = repair_minutes_dict(_json_loads(m.minutes_json, {}))
    audio_file = safe_meeting_audio_path(m.id, m.audio_path) if m.audio_path else None
    has_audio = bool(audio_file and audio_file.is_file())
    audio_size = audio_file.stat().st_size if has_audio and audio_file else 0

    data: dict[str, Any] = {
        "id": m.id,
        "session_id": m.session_id or "",
        "workspace": m.workspace or "",
        "title": m.title or "",
        "participants": participants if isinstance(participants, list) else [],
        "template": m.template or "general",
        "status": m.status or "active",
        "note_count": len(notes) if isinstance(notes, list) else 0,
        "has_minutes": bool(
            isinstance(minutes, dict)
            and (minutes.get("summary") or minutes.get("action_items") or minutes.get("decisions"))
        ),
        "has_audio": has_audio,
        "audio_size_bytes": audio_size,
        "audio_duration_ms": m.audio_duration_ms or 0,
        "asr_engine": m.asr_engine or "",
        "duration_seconds": m.duration_seconds or 0,
        "started_at": m.started_at.isoformat() if m.started_at else "",
        "ended_at": m.ended_at.isoformat() if m.ended_at else None,
        "created_at": m.created_at.isoformat() if m.created_at else "",
        "updated_at": m.updated_at.isoformat() if m.updated_at else "",
    }
    if include_body:
        data["notes"] = notes if isinstance(notes, list) else []
        data["minutes"] = minutes if isinstance(minutes, dict) else {}
    return data


async def _get_owned_meeting(db: AsyncSession, meeting_id: str, user: User) -> Meeting:
    meeting = await db.get(Meeting, meeting_id)
    if not meeting:
        raise HTTPException(status_code=404, detail="Meeting not found")
    if meeting.user_id != user.id:
        raise HTTPException(status_code=403, detail="Not your meeting")
    return meeting


class MeetingCreateRequest(BaseModel):
    title: str = ""
    session_id: str = ""
    workspace: str = ""
    participants: list[str] = Field(default_factory=list)
    template: str = "general"


class MeetingUpdateRequest(BaseModel):
    title: str | None = None
    participants: list[str] | None = None
    template: str | None = None
    status: str | None = None
    notes: list[dict[str, Any]] | None = None
    minutes: dict[str, Any] | None = None
    audio_path: str | None = None
    audio_duration_ms: int | None = None
    asr_engine: str | None = None
    duration_seconds: int | None = None


class MeetingImportRequest(BaseModel):
    text: str


class MeetingAnalyzeRequest(BaseModel):
    mode: str = "full"  # full | incremental
    provider: str | None = None
    model: str | None = None


class MeetingAskRequest(BaseModel):
    question: str
    provider: str | None = None
    model: str | None = None


class MeetingCreateTasksRequest(BaseModel):
    item_ids: list[str] | None = None


class MeetingExportRequest(BaseModel):
    format: str = "md"  # md | docx


class MeetingMemoryRequest(BaseModel):
    decisions: list[str] | None = None


@router.get("")
async def list_meetings(
    session_id: str | None = Query(None),
    workspace: str | None = Query(None),
    limit: int = Query(50, ge=1, le=200),
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    stmt = select(Meeting).where(Meeting.user_id == user.id)
    if session_id:
        stmt = stmt.where(Meeting.session_id == session_id)
    if workspace:
        stmt = stmt.where(Meeting.workspace == workspace)
    stmt = stmt.order_by(Meeting.updated_at.desc()).limit(limit)
    rows = (await db.scalars(stmt)).all()
    return {
        "meetings": [_meeting_to_dict(m, include_body=False) for m in rows],
        "templates": list(MEETING_TEMPLATES.keys()),
    }


@router.post("")
async def create_meeting(
    req: MeetingCreateRequest,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    tpl = req.template if req.template in MEETING_TEMPLATES else "general"
    meeting = Meeting(
        id=uuid4().hex,
        user_id=user.id,
        session_id=(req.session_id or "")[:32],
        workspace=req.workspace or "",
        title=(req.title or "").strip()[:300],
        participants_json=json.dumps([p.strip() for p in req.participants if p.strip()], ensure_ascii=False),
        template=tpl,
        status="active",
        notes_json="[]",
        minutes_json="{}",
    )
    db.add(meeting)
    await db.commit()
    await db.refresh(meeting)
    return _meeting_to_dict(meeting)


@router.get("/{meeting_id}")
async def get_meeting(
    meeting_id: str,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    meeting = await _get_owned_meeting(db, meeting_id, user)
    return _meeting_to_dict(meeting)


@router.patch("/{meeting_id}")
async def update_meeting(
    meeting_id: str,
    req: MeetingUpdateRequest,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    meeting = await _get_owned_meeting(db, meeting_id, user)
    if req.title is not None:
        meeting.title = req.title.strip()[:300]
    if req.participants is not None:
        meeting.participants_json = json.dumps(
            [p.strip() for p in req.participants if p.strip()], ensure_ascii=False
        )
    if req.template is not None and req.template in MEETING_TEMPLATES:
        meeting.template = req.template
    if req.status is not None and req.status in ("active", "paused", "ended"):
        meeting.status = req.status
        if req.status == "ended" and meeting.ended_at is None:
            meeting.ended_at = utcnow()
        elif req.status == "active":
            meeting.ended_at = None
    if req.notes is not None:
        meeting.notes_json = json.dumps(req.notes, ensure_ascii=False)
    if req.minutes is not None:
        meeting.minutes_json = json.dumps(req.minutes, ensure_ascii=False)
    if req.audio_path is not None:
        if req.audio_path == "":
            meeting.audio_path = ""
        else:
            valid = safe_meeting_audio_path(meeting.id, req.audio_path)
            if not valid:
                raise HTTPException(status_code=400, detail="Invalid meeting audio path")
            meeting.audio_path = str(valid)
    if req.audio_duration_ms is not None and req.audio_duration_ms >= 0:
        meeting.audio_duration_ms = req.audio_duration_ms
    if req.asr_engine is not None:
        meeting.asr_engine = req.asr_engine[:40]
    if req.duration_seconds is not None and req.duration_seconds >= 0:
        meeting.duration_seconds = req.duration_seconds

    meeting.updated_at = utcnow()
    await db.commit()
    await db.refresh(meeting)
    return _meeting_to_dict(meeting)


@router.delete("/{meeting_id}")
async def delete_meeting(
    meeting_id: str,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    meeting = await _get_owned_meeting(db, meeting_id, user)
    audio_dir = (meetings_audio_root() / meeting.id).resolve()
    await db.delete(meeting)
    await db.commit()
    try:
        if audio_dir.is_dir() and audio_dir.is_relative_to(meetings_audio_root().resolve()):
            shutil.rmtree(audio_dir, ignore_errors=True)
    except Exception:
        logger.debug("Failed to clean audio directory for meeting %s", meeting_id)
    return {"deleted": True, "id": meeting_id}


@router.post("/{meeting_id}/import")
async def import_transcript(
    meeting_id: str,
    req: MeetingImportRequest,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    meeting = await _get_owned_meeting(db, meeting_id, user)
    imported = parse_imported_transcript(req.text)
    if not imported:
        raise HTTPException(status_code=400, detail="导入内容为空，请粘贴有效的会议记录或逐字稿。")
    existing = _json_loads(meeting.notes_json, [])
    if not isinstance(existing, list):
        existing = []
    merged = existing + imported
    meeting.notes_json = json.dumps(merged, ensure_ascii=False)
    meeting.updated_at = utcnow()
    await db.commit()
    await db.refresh(meeting)
    return {"imported_count": len(imported), "meeting": _meeting_to_dict(meeting)}


@router.post("/{meeting_id}/analyze")
async def analyze_meeting_endpoint(
    meeting_id: str,
    req: MeetingAnalyzeRequest,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    meeting = await _get_owned_meeting(db, meeting_id, user)
    notes = _json_loads(meeting.notes_json, [])
    participants = _json_loads(meeting.participants_json, [])
    existing_minutes = _json_loads(meeting.minutes_json, {})
    try:
        minutes = await analyze_meeting(
            notes if isinstance(notes, list) else [],
            title=meeting.title or "",
            participants=participants if isinstance(participants, list) else [],
            template=meeting.template or "general",
            mode=req.mode if req.mode in ("full", "incremental") else "full",
            existing_minutes=existing_minutes if isinstance(existing_minutes, dict) else None,
            provider_name=req.provider,
            model_name=req.model,
            session_id=meeting.session_id or None,
        )
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from None
    except Exception as exc:
        logger.exception("Failed to analyze meeting %s", meeting_id)
        raise HTTPException(status_code=500, detail=f"纪要生成失败：{exc}") from None

    meeting.minutes_json = json.dumps(minutes, ensure_ascii=False)
    meeting.updated_at = utcnow()
    await db.commit()
    await db.refresh(meeting)
    return {"minutes": minutes, "meeting": _meeting_to_dict(meeting)}


@router.post("/{meeting_id}/ask")
async def ask_copilot_endpoint(
    meeting_id: str,
    req: MeetingAskRequest,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    meeting = await _get_owned_meeting(db, meeting_id, user)
    notes = _json_loads(meeting.notes_json, [])
    minutes = _json_loads(meeting.minutes_json, {})
    try:
        answer = await ask_meeting_copilot(
            notes if isinstance(notes, list) else [],
            req.question,
            title=meeting.title or "",
            minutes=minutes if isinstance(minutes, dict) else None,
            provider_name=req.provider,
            model_name=req.model,
            session_id=meeting.session_id or None,
        )
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from None
    except Exception as exc:
        logger.exception("Meeting copilot failed for %s", meeting_id)
        raise HTTPException(status_code=500, detail=f"会中助手回答失败：{exc}") from None
    return {"answer": answer}


@router.post("/{meeting_id}/tasks")
async def create_tasks_from_meeting(
    meeting_id: str,
    req: MeetingCreateTasksRequest,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    meeting = await _get_owned_meeting(db, meeting_id, user)
    minutes = repair_minutes_dict(_json_loads(meeting.minutes_json, {}))
    items = minutes.get("action_items", []) if isinstance(minutes, dict) else []
    if not isinstance(items, list) or not items:
        raise HTTPException(status_code=400, detail="当前纪要中没有可创建的行动项。")

    target_ids = set(req.item_ids) if req.item_ids is not None else None
    created: list[dict[str, Any]] = []
    today = datetime.datetime.now().strftime("%Y-%m-%d")

    for item in items:
        if not isinstance(item, dict):
            continue
        item_id = str(item.get("id", ""))
        if item.get("task_id"):
            continue
        if target_ids is not None:
            if item_id not in target_ids:
                continue
        elif not item.get("checked", True):
            continue

        title = str(item.get("title", "")).strip()
        if not title:
            continue

        deadline = None
        dl = str(item.get("deadline", "")).strip()
        if dl:
            try:
                deadline = datetime.datetime.strptime(dl[:10], "%Y-%m-%d")
            except ValueError:
                pass

        task = await add_task(
            db,
            user_id=user.id,
            title=title,
            description=str(item.get("description", "")).strip(),
            assignee=str(item.get("assignee", "")).strip(),
            deadline=deadline,
            source="meeting",
            source_ref=meeting.title or f"meeting:{meeting.id[:8]} ({today})",
            source_session=meeting.session_id or "",
            workspace=meeting.workspace or "",
            priority=str(item.get("priority", "medium")),
        )
        item["task_id"] = task["id"]
        created.append(task)

    minutes["action_items"] = items
    meeting.minutes_json = json.dumps(minutes, ensure_ascii=False)
    meeting.updated_at = utcnow()
    await db.commit()
    await db.refresh(meeting)
    return {"created": created, "meeting": _meeting_to_dict(meeting)}


@router.post("/{meeting_id}/memories")
async def save_decisions_to_memory(
    meeting_id: str,
    req: MeetingMemoryRequest,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    meeting = await _get_owned_meeting(db, meeting_id, user)
    minutes = repair_minutes_dict(_json_loads(meeting.minutes_json, {}))
    decisions = (
        req.decisions
        if req.decisions is not None
        else (minutes.get("decisions", []) if isinstance(minutes, dict) else [])
    )
    cleaned = [str(d).strip() for d in (decisions or []) if str(d).strip()]
    if not cleaned:
        raise HTTPException(status_code=400, detail="没有可保存的关键决策。")

    date_str = (meeting.started_at or utcnow()).strftime("%Y-%m-%d")
    title = meeting.title or "会议决策"
    key = f"meeting:{date_str}:{safe_filename_slug(title)}"
    content = f"会议《{title}》（{date_str}）关键决策：\n" + "\n".join(f"- {d}" for d in cleaned)
    summary = f"{title}：{cleaned[0][:72]}"

    await agent_memory_upsert(
        user_id=user.id,
        memory_type="decision",
        agent_name="default",
        category="meeting",
        key=key,
        content=content,
        importance=0.75,
        source_session=meeting.session_id or "",
        source="meeting",
        scope="workspace" if meeting.workspace else "global",
        workspace_path=meeting.workspace or "",
        summary=summary,
    )
    return {"saved": len(cleaned), "key": key}


@router.post("/{meeting_id}/export")
async def export_meeting(
    meeting_id: str,
    req: MeetingExportRequest,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    meeting = await _get_owned_meeting(db, meeting_id, user)
    notes = _json_loads(meeting.notes_json, [])
    minutes = repair_minutes_dict(_json_loads(meeting.minutes_json, {}))
    participants = _json_loads(meeting.participants_json, [])
    started_str = (meeting.started_at or utcnow()).strftime("%Y-%m-%d %H:%M")
    date_prefix = (meeting.started_at or utcnow()).strftime("%Y-%m-%d")
    slug = safe_filename_slug(meeting.title or "meeting")

    md_text = export_meeting_markdown(
        title=meeting.title or "会议纪要",
        started_at=started_str,
        duration_seconds=meeting.duration_seconds or 0,
        participants=participants if isinstance(participants, list) else [],
        minutes=minutes if isinstance(minutes, dict) else {},
        notes=notes if isinstance(notes, list) else [],
    )

    if meeting.workspace and Path(meeting.workspace).expanduser().is_dir():
        out_dir = Path(meeting.workspace).expanduser().resolve() / "meetings"
    else:
        out_dir = (meetings_audio_root() / meeting.id).resolve()
    out_dir.mkdir(parents=True, exist_ok=True)

    fmt = (req.format or "md").lower()
    if fmt == "md":
        out_path = out_dir / f"{date_prefix}-{slug}.md"
        out_path.write_text(md_text, encoding="utf-8")
        return {"format": "md", "path": str(out_path), "content": md_text}

    if fmt == "docx":
        from crabagent.core.office.manager import OfficeManager

        out_path = out_dir / f"{date_prefix}-{slug}.docx"
        mgr = OfficeManager()
        if not mgr.is_available:
            raise HTTPException(status_code=503, detail="当前环境未检测到 OfficeCLI，请先导出 Markdown。")
        await mgr.create(str(out_path))
        commands: list[dict[str, Any]] = [
            {
                "command": "add",
                "parent": "/body",
                "type": "paragraph",
                "props": {"text": meeting.title or "会议纪要", "style": "Heading1"},
            },
            {
                "command": "add",
                "parent": "/body",
                "type": "paragraph",
                "props": {
                    "text": f"日期：{started_str}"
                    + (f"  |  参会人：{', '.join(participants)}" if participants else ""),
                },
            },
        ]
        def _p(text: str, style: str | None = None) -> dict[str, Any]:
            props = {"text": text, "style": style} if style else {"text": text}
            return {"command": "add", "parent": "/body", "type": "paragraph", "props": props}

        if minutes.get("summary"):
            commands.append(_p("核心摘要", "Heading2"))
            commands.append(_p(str(minutes["summary"])))
        if minutes.get("decisions"):
            commands.append(_p("关键决策", "Heading2"))
            for d in minutes["decisions"]:
                commands.append(_p(f"• {d}"))
        if minutes.get("action_items"):
            commands.append(_p("行动项", "Heading2"))
            for item in minutes["action_items"]:
                meta = " / ".join(filter(None, [item.get("assignee"), item.get("deadline"), item.get("priority")]))
                line = f"• {item.get('title', '')}" + (f"（{meta}）" if meta else "")
                commands.append(_p(line))
        if minutes.get("open_questions"):
            commands.append(_p("待确认问题", "Heading2"))
            for q in minutes["open_questions"]:
                commands.append(_p(f"• {q}"))
        await mgr.batch(str(out_path), commands)
        return {"format": "docx", "path": str(out_path)}

    raise HTTPException(status_code=400, detail="Unsupported export format")


@router.post("/{meeting_id}/audio")
async def upload_meeting_audio(
    meeting_id: str,
    file: UploadFile = File(...),
    duration_ms: int = Form(0),
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Persist raw meeting audio uploaded by browser MediaRecorder or user import."""
    meeting = await _get_owned_meeting(db, meeting_id, user)
    ext = Path(file.filename or "recording.webm").suffix.lower() or ".webm"
    if ext not in ALLOWED_AUDIO_EXTENSIONS:
        raise HTTPException(status_code=400, detail=f"不支持的音频格式：{ext}")

    target_dir = (meetings_audio_root() / meeting.id).resolve()
    target_dir.mkdir(parents=True, exist_ok=True)
    target = (target_dir / f"recording{ext}").resolve()

    total = 0
    with target.open("wb") as out:
        while chunk := await file.read(1024 * 1024):
            total += len(chunk)
            if total > MAX_AUDIO_UPLOAD_BYTES:
                out.close()
                target.unlink(missing_ok=True)
                raise HTTPException(status_code=413, detail="音频文件超过 300MB 限制")
            out.write(chunk)

    meeting.audio_path = str(target)
    if duration_ms > 0:
        meeting.audio_duration_ms = duration_ms
    meeting.updated_at = utcnow()
    await db.commit()
    await db.refresh(meeting)
    return _meeting_to_dict(meeting)


@router.get("/{meeting_id}/audio")
async def stream_meeting_audio(
    meeting_id: str,
    token: str | None = Query(None, description="JWT token for HTML5 audio src auth"),
    authorization: str | None = Header(None),
    db: AsyncSession = Depends(get_db),
):
    """Stream retained meeting audio with HTTP Range support for seeking."""
    raw_token = token
    if not raw_token and authorization and authorization.lower().startswith("bearer "):
        raw_token = authorization.split(" ", 1)[1].strip()
    if not raw_token:
        raise HTTPException(status_code=401, detail="Not authenticated")

    user = await get_current_user(token=raw_token, db=db)
    meeting = await _get_owned_meeting(db, meeting_id, user)
    audio_file = safe_meeting_audio_path(meeting.id, meeting.audio_path) if meeting.audio_path else None
    if not audio_file or not audio_file.is_file():
        raise HTTPException(status_code=404, detail="Meeting audio not found")

    media_type, _ = mimetypes.guess_type(str(audio_file))
    return FileResponse(
        path=str(audio_file),
        media_type=media_type or "audio/wav",
        filename=audio_file.name,
        headers={"Cache-Control": "private, no-store"},
    )
