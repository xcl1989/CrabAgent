from __future__ import annotations

import asyncio
import logging
import os
import time

from fastapi import APIRouter, Depends, HTTPException, Query, Request, Response
from pydantic import BaseModel
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from crabagent.core.agent.agents import invalidate_cache
from crabagent.core.database import (
    AgentProfile,
    AgentRun,
    Conversation,
    User,
    agent_memory_delete,
    agent_memory_get_by_agent,
    get_db,
    run_record_get,
    run_record_growth,
    run_record_list,
    task_record_stats,
)
from crabagent.serve.deps import get_current_user

router = APIRouter(prefix="/agents", tags=["agents"])
logger = logging.getLogger(__name__)

DEFAULT_AGENT_NAMES = {"researcher", "analyst", "coder", "writer"}


class AgentProfileResponse(BaseModel):
    id: int
    name: str
    display_name: str
    role: str
    goal: str
    backstory: str
    model: str
    allow_delegation: bool
    enabled: bool
    icon: str
    is_default: bool
    tools: list[str]
    tool_permissions: dict[str, str]
    created_at: str
    # ``runtime`` = "llm" (default) | "acp" (external Agent Client Protocol agent).
    # For ACP agents ``model`` is the default model spec and ``runtime_config`` carries
    # command/args/thinking_level; tool_permissions do not apply.
    runtime: str = "llm"
    runtime_config: dict = {}
    # External agents only: why the agent can or cannot run right now, and the launch
    # details the user approved (never env values). ``is_preset`` marks the bundled
    # Antigravity entry, which cannot be deleted or have its command edited.
    availability: str | None = None
    is_preset: bool = False
    # Launch details for the review panel (resolved argv; env values are never exposed)
    # plus the fingerprint a connection check must be confirmed against.
    launch: dict | None = None


class CreateAgentRequest(BaseModel):
    name: str
    display_name: str
    role: str
    goal: str
    backstory: str = ""
    model: str = ""
    icon: str = "🤖"
    allow_delegation: bool = True
    tool_permissions: dict[str, str] | None = None
    runtime: str = "llm"
    # Custom external agents only: {"command": "/abs/path", "args": [...]}.
    runtime_config: dict | None = None


class UpdateAgentRequest(BaseModel):
    display_name: str | None = None
    role: str | None = None
    goal: str | None = None
    backstory: str | None = None
    model: str | None = None
    icon: str | None = None
    allow_delegation: bool | None = None
    enabled: bool | None = None
    tool_permissions: dict[str, str] | None = None
    # Partial override for ACP agents. Only default_model / thinking_level / env are
    # merged; command and args stay as seeded so the UI cannot redirect the binary.
    runtime_config: dict | None = None


def _parse_json_dict(raw: str | None) -> dict:
    if not raw:
        return {}
    try:
        import json as _json

        value = _json.loads(raw)
        return value if isinstance(value, dict) else {}
    except Exception:
        return {}


def _parse_json_list(raw: str | None) -> list:
    if not raw:
        return []
    try:
        import json as _json

        value = _json.loads(raw)
        return value if isinstance(value, list) else []
    except Exception:
        return []


PRESET_EXTERNAL_AGENTS = {"antigravity"}
ACP_RUNTIME_CONFIG_EDITABLE = {"default_model", "thinking_level", "env", "session_mode"}


def _agent_state(a: AgentProfile) -> AgentProfileResponse:
    """Build the response, decorating external agents with their availability."""
    resp = _to_response(a)
    if (a.runtime or "llm") == "acp":
        from crabagent.core.acp.manager import runtime_config_of
        from crabagent.core.acp.setup import PRESET_AGENT, describe

        state = describe(
            a.name,
            runtime_config_of({"runtime_config": a.runtime_config}),
            enabled=bool(a.enabled),
            checked=a.acp_check,
        )
        resp.availability = state["availability"]
        resp.is_preset = a.name == PRESET_AGENT
        resp.launch = {
            "argv": state["argv"],
            "identity": state["identity"],
            "check_status": state["check_status"],
            "trusted": state["trusted"],
            "command": resp.runtime_config.get("command", "agy" if resp.is_preset else ""),
            "session_mode": resp.runtime_config.get("session_mode", ""),
        }
        # ``env`` can carry tokens; never echo its values back to the browser.
        if "env" in resp.runtime_config:
            resp.runtime_config["env"] = {k: "" for k in resp.runtime_config["env"]}
    return resp


def _to_response(a: AgentProfile) -> AgentProfileResponse:
    return AgentProfileResponse(
        id=a.id,
        name=a.name,
        display_name=a.display_name or a.name,
        role=a.role,
        goal=a.goal,
        backstory=a.backstory or "",
        model=a.model or "",
        allow_delegation=a.allow_delegation,
        enabled=a.enabled,
        icon=a.icon or "",
        is_default=a.is_default or False,
        tools=_parse_json_list(a.tools),
        tool_permissions={k: str(v) for k, v in _parse_json_dict(a.tool_permissions).items()},
        created_at=a.created_at.isoformat() if a.created_at else "",
        runtime=getattr(a, "runtime", None) or "llm",
        runtime_config=_parse_json_dict(getattr(a, "runtime_config", None)),
    )


@router.get("", response_model=list[AgentProfileResponse])
async def list_agent_profiles(user: User = Depends(get_current_user), db: AsyncSession = Depends(get_db)):
    result = await db.execute(
        select(AgentProfile).where(AgentProfile.name != "__default__").order_by(AgentProfile.name)
    )
    return [_agent_state(r) for r in result.scalars().all()]


def _require_custom_acp_admin(user: User) -> HTTPException | None:
    """Registering a custom ACP launch command runs a program as the service user.

    Only host administrators (the initial ``admin`` account and the CLI's admin
    account, which shares that machine) may do this. Preset agents need no such check.
    """
    if user.id == 1 or user.role == "admin":
        return None
    return HTTPException(status_code=403, detail="Only an administrator can register a custom external agent")


def _validated_custom_acp_config(config: dict | None) -> dict:
    """Absolute executable + list of string args. No shell, no PATH lookup."""
    config = config if isinstance(config, dict) else {}
    command = config.get("command")
    args = config.get("args", [])
    if not isinstance(command, str) or not os.path.isabs(command) or not command.strip():
        raise HTTPException(status_code=400, detail="External agent 'command' must be an absolute executable path")
    if not isinstance(args, list) or not all(isinstance(a, str) for a in args):
        raise HTTPException(status_code=400, detail="External agent 'args' must be a list of strings")
    return {"command": command, "args": args}


class CheckAcpResponse(AgentProfileResponse):
    verification_url: str | None = None
    account_check: str | None = None


class CheckAcpRequest(BaseModel):
    # Fingerprint the client saw when it asked to check, so a config edited in
    # another tab cannot be confirmed under stale details.
    identity: str | None = None


@router.post("/{agent_name}/acp/check", response_model=CheckAcpResponse)
async def check_acp_agent(
    agent_name: str,
    req: CheckAcpRequest,
    response: Response,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Run one explicit connection check for an external agent and record the result.

    Checks the agent in an empty directory, and for Antigravity reads account status
    via the official CLI (no prompt or credentials handled here). The result is bound
    to the launch identity so
    any later change to the command or the binary invalidates it.
    """
    from crabagent.core.acp.manager import DEFAULT_COMMAND, query_account_status, runtime_config_of
    from crabagent.core.acp.setup import PRESET_AGENT, check_connection, launch_identity, parse_check

    result = await db.execute(select(AgentProfile).where(AgentProfile.name == agent_name))
    profile = result.scalar_one_or_none()
    if not profile or (profile.runtime or "llm") != "acp":
        raise HTTPException(status_code=404, detail="Not an external (ACP) agent")
    if profile.name != PRESET_AGENT:
        _denied = _require_custom_acp_admin(user)
        if _denied:
            raise _denied
    if not profile.enabled:
        raise HTTPException(status_code=409, detail="Enable the agent before checking its connection")

    config = runtime_config_of({"runtime_config": profile.runtime_config})
    launch = launch_identity(profile.name, config)
    if launch is None:
        raise HTTPException(status_code=409, detail="Agent binary not found. Install it on the host running CrabAgent.")
    argv, identity = launch
    if req.identity is not None and req.identity != identity:
        raise HTTPException(status_code=409, detail="Launch configuration changed. Review it, then check again.")

    account_check = verification_url = None
    if profile.name == PRESET_AGENT and (config.get("command") or DEFAULT_COMMAND) == DEFAULT_COMMAND:
        status, (usage, required, verification_url) = await asyncio.gather(
            check_connection(argv),
            query_account_status(argv[0], refresh=True, include_verification_url=user.id == 1 or user.role == "admin"),
        )
        if required:
            status = account_check = "verification_required"
        elif status == "ready":
            account_check = "verified" if usage is not None else "unavailable"
            if usage is None and parse_check(profile.acp_check) == ("verification_required", identity):
                status = "verification_required"
    else:
        status = await check_connection(argv)
    profile.acp_check = f"{status}:{identity}"
    await db.commit()
    await db.refresh(profile)
    invalidate_cache()
    response.headers["Cache-Control"] = "no-store"
    return CheckAcpResponse(
        **_agent_state(profile).model_dump(), verification_url=verification_url, account_check=account_check
    )


@router.post("", response_model=AgentProfileResponse, status_code=201)
async def create_agent_profile(
    req: CreateAgentRequest,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    name = req.name.strip().lower().replace(" ", "_")
    if not name:
        raise HTTPException(status_code=400, detail="Agent name is required")
    if len(name) > 100:
        raise HTTPException(status_code=400, detail="Agent name too long")

    existing = await db.execute(select(AgentProfile).where(AgentProfile.name == name))
    if existing.scalar_one_or_none():
        raise HTTPException(status_code=409, detail=f"Agent '{name}' already exists")

    import json as _json

    runtime = req.runtime if req.runtime in ("llm", "acp") else "llm"
    runtime_config = ""
    if runtime == "acp":
        _denied = _require_custom_acp_admin(user)
        if _denied:
            raise _denied
        runtime_config = _json.dumps(_validated_custom_acp_config(req.runtime_config))
        if name in PRESET_EXTERNAL_AGENTS:
            raise HTTPException(status_code=409, detail="That name is reserved for the bundled agent")

    profile = AgentProfile(
        user_id=user.id,
        name=name,
        display_name=req.display_name,
        role=req.role,
        goal=req.goal,
        backstory=req.backstory,
        model=req.model,
        icon=req.icon,
        # External agents run their own loop; CrabAgent tool permissions do not apply.
        allow_delegation=req.allow_delegation if runtime == "llm" else False,
        is_default=False,
        tool_permissions=_json.dumps(req.tool_permissions) if req.tool_permissions else "{}",
        runtime=runtime,
        runtime_config=runtime_config,
    )
    db.add(profile)
    await db.commit()
    await db.refresh(profile)
    invalidate_cache()
    return _agent_state(profile)


@router.patch("/{agent_name}", response_model=AgentProfileResponse)
async def update_agent_profile(
    agent_name: str,
    req: UpdateAgentRequest,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    result = await db.execute(select(AgentProfile).where(AgentProfile.name == agent_name))
    profile = result.scalar_one_or_none()
    if not profile:
        raise HTTPException(status_code=404, detail="Agent not found")

    if req.display_name is not None:
        profile.display_name = req.display_name
    if req.role is not None:
        profile.role = req.role
    if req.goal is not None:
        profile.goal = req.goal
    if req.backstory is not None:
        profile.backstory = req.backstory
    if req.model is not None:
        profile.model = req.model
    if req.icon is not None:
        profile.icon = req.icon
    if req.allow_delegation is not None:
        profile.allow_delegation = req.allow_delegation
    if req.enabled is not None:
        profile.enabled = req.enabled
    if req.tool_permissions is not None:
        import json as _json

        profile.tool_permissions = _json.dumps(req.tool_permissions)
    if req.runtime_config is not None and (getattr(profile, "runtime", None) or "llm") == "acp":
        import json as _json

        merged = _parse_json_dict(getattr(profile, "runtime_config", None))
        for key in ACP_RUNTIME_CONFIG_EDITABLE:
            if key in req.runtime_config:
                value = req.runtime_config[key]
                if key == "session_mode":
                    from crabagent.core.acp.manager import ACP_SESSION_MODES

                    value = str(value or "").strip().lower()
                    if value not in ACP_SESSION_MODES:
                        raise HTTPException(
                            status_code=400, detail=f"session_mode must be one of {', '.join(ACP_SESSION_MODES)}"
                        )
                    merged["session_mode"] = value
                    continue
                if value in ("", None) and key != "env":
                    merged.pop(key, None)
                else:
                    merged[key] = value
        profile.runtime_config = _json.dumps(merged)

    # Disabling an external agent, or editing something that changes how it behaves
    # unattended (env, session mode), drops the recorded check so it must be re-verified
    # before running again. Default model / thinking level edits keep the existing check.
    # (Command and args cannot be edited through this endpoint; the preset's are fixed.)
    _runtime = getattr(profile, "runtime", None) or "llm"
    _behaviour_keys = {"env", "session_mode"} & set(req.runtime_config or {})
    if _runtime == "acp" and (req.enabled is False or _behaviour_keys):
        profile.acp_check = ""

    await db.commit()
    await db.refresh(profile)
    invalidate_cache()
    return _agent_state(profile)


@router.delete("/{agent_name}")
async def delete_agent_profile(
    agent_name: str,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    result = await db.execute(select(AgentProfile).where(AgentProfile.name == agent_name))
    profile = result.scalar_one_or_none()
    if not profile:
        raise HTTPException(status_code=404, detail="Agent not found")
    if profile.is_default:
        raise HTTPException(status_code=403, detail="Default agents cannot be deleted. Disable them instead.")
    if profile.name in PRESET_EXTERNAL_AGENTS:
        raise HTTPException(status_code=403, detail="The bundled external agent cannot be deleted. Disable it instead.")

    from sqlalchemy import delete

    await db.execute(delete(AgentProfile).where(AgentProfile.name == agent_name))
    await db.commit()
    invalidate_cache()
    return {"status": "deleted", "name": agent_name}


@router.get("/tools")
async def list_tools():
    from crabagent.core.agent.tools.registry import registry as _registry

    return _registry.tool_info_list()


class DefaultToolPermissionsRequest(BaseModel):
    tool_permissions: dict[str, str]


@router.get("/default-tool-permissions")
async def get_default_tool_permissions(
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    import json as _json

    result = await db.execute(select(AgentProfile).where(AgentProfile.name == "__default__"))
    profile = result.scalar_one_or_none()
    if not profile:
        return {"tool_permissions": {}}
    tp = {}
    if profile.tool_permissions:
        try:
            tp = _json.loads(profile.tool_permissions)
        except Exception:
            pass
    return {"tool_permissions": tp}


@router.put("/default-tool-permissions")
async def set_default_tool_permissions(
    req: DefaultToolPermissionsRequest,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    import json as _json

    result = await db.execute(select(AgentProfile).where(AgentProfile.name == "__default__"))
    profile = result.scalar_one_or_none()
    if not profile:
        profile = AgentProfile(
            user_id=user.id,
            name="__default__",
            display_name="Default Permissions",
            role="default",
            goal="default",
            is_default=True,
            enabled=True,
        )
        db.add(profile)
    profile.tool_permissions = _json.dumps(req.tool_permissions)
    await db.commit()
    invalidate_cache()
    return {"tool_permissions": req.tool_permissions}


_SUMMARY_PRIORITY = {"waiting": 0, "error": 1, "working": 2, "thinking": 3, "completed": 4, "idle": 5}
_SUMMARY_TRANSIENT_SECONDS = 6.0


_ACP_KIND_LABELS: dict[str, str] = {
    "execute": "正在执行命令",
    "read": "正在查看文件",
    "edit": "正在修改文件",
    "write": "正在修改文件",
    "delete": "正在删除文件",
    "move": "正在移动文件",
    "search": "正在搜索资料",
    "fetch": "正在获取网页",
    "think": "正在整理思路",
}

_BUILTIN_TOOL_LABELS: dict[str, str] = {
    "bash": "正在执行命令",
    "sandbox": "正在执行命令",
    "read": "正在查看文件",
    "glob": "正在查看文件",
    "grep": "正在查看文件",
    "write": "正在修改文件",
    "edit": "正在修改文件",
    "web_search": "正在搜索资料",
    "web_fetch": "正在浏览网页",
    "web_scrape": "正在浏览网页",
    "browser": "正在操作浏览器",
    "computer_observe": "正在操作共享浏览器",
    "computer_act": "正在操作共享浏览器",
    "office_read": "正在查看文档",
    "office_query": "正在查看文档",
    "office_render": "正在查看文档",
    "office_help": "正在查看文档",
    "office_create": "正在编辑文档",
    "office_edit": "正在编辑文档",
    "office_batch_edit": "正在编辑文档",
    "delegate_task": "正在协作处理子任务",
    "spawn_sub_agent": "正在协作处理子任务",
}

_MAX_TOOL_LABEL_CHARS = 18


def _normalize_monitor_tool_name(raw_tool_name: str) -> str:
    """Return a concise tool key for monitor/pet animation without raw command payloads."""
    cleaned = " ".join((raw_tool_name or "").split())
    if not cleaned:
        return ""
    kind, sep, _ = cleaned.partition(":")
    if sep:
        kind_lower = kind.strip().lower()
        if kind_lower in _ACP_KIND_LABELS or kind_lower == "other":
            return kind_lower
    return cleaned if len(cleaned) <= 48 else cleaned[:48]


def _format_working_tool_message(raw_tool_name: str) -> str:
    """Convert raw built-in/ACP/MCP tool names into concise, pet-friendly status copy."""
    cleaned = " ".join((raw_tool_name or "").split())
    if not cleaned:
        return "1 个会话正在执行任务"

    kind, sep, rest = cleaned.partition(":")
    if sep:
        kind_lower = kind.strip().lower()
        if kind_lower in _ACP_KIND_LABELS:
            return _ACP_KIND_LABELS[kind_lower]
        if kind_lower == "other":
            cleaned = rest.strip()
            if not cleaned:
                return "正在处理任务"

    lower = cleaned.lower()
    if lower in _BUILTIN_TOOL_LABELS:
        return _BUILTIN_TOOL_LABELS[lower]
    if lower.startswith("browser_"):
        return "正在操作浏览器"
    if lower.startswith("macos_"):
        return "正在操作桌面应用"
    if lower.startswith("memory_"):
        return "正在整理记忆"
    if lower.startswith("office_"):
        return "正在处理文档"
    if lower.startswith("schedule"):
        return "正在处理定时任务"
    if lower.startswith("skill"):
        return "正在执行技能"
    if lower.startswith("mcp__"):
        short = cleaned.split("__")[-1].strip()
        if short:
            if len(short) > _MAX_TOOL_LABEL_CHARS:
                short = short[: _MAX_TOOL_LABEL_CHARS - 1] + "…"
            return f"正在调用 {short}"
        return "正在调用扩展工具"

    # Guard against raw shell commands, file paths, or serialized payloads leaking into the pet bubble.
    if any(ch in cleaned for ch in ("/", "\\", "=", "{", "[")) or " -" in cleaned:
        return "正在处理任务"
    if len(cleaned) > _MAX_TOOL_LABEL_CHARS:
        cleaned = cleaned[: _MAX_TOOL_LABEL_CHARS - 1] + "…"
    return f"正在使用 {cleaned}"


def _summary_message(status: str, count: int, target: dict | None) -> str:
    if status == "waiting":
        kind = target.get("request_type") if target else ""
        if kind == "input":
            return "需要你补充一点信息" if count == 1 else f"{count} 个会话等待你的输入"
        return "需要你确认" if count == 1 else f"{count} 个会话等待你的确认"
    if status == "error":
        return "有 1 个任务遇到了问题" if count == 1 else f"有 {count} 个任务遇到了问题"
    if status == "working":
        tool_name = (target or {}).get("tool_name", "")
        if count == 1 and tool_name:
            return _format_working_tool_message(tool_name)
        return "1 个会话正在执行任务" if count == 1 else f"{count} 个会话正在执行任务"
    if status == "thinking":
        return "正在整理思路" if count == 1 else f"{count} 个会话正在整理思路"
    if status == "completed":
        return "任务完成，做得漂亮！"
    return "随时可以开始"


@router.get("/monitor/summary")
async def monitor_summary(
    request: Request,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Return the highest-priority, actionable state across a user's sessions."""
    now = time.time()
    active_agents = getattr(request.app.state, "active_agents", {})
    attention = getattr(request.app.state, "agent_attention", {})
    session_ids = [sid for sid, info in active_agents.items() if info.get("user_id") == user.id]

    from crabagent.serve.api.confirm import get_pending_confirms_for_session
    from crabagent.serve.api.input import get_pending_for_session

    candidates: list[dict] = []
    for session_id in session_ids:
        info = active_agents[session_id]
        pending_input = get_pending_for_session(session_id)
        pending_confirm = get_pending_confirms_for_session(session_id)
        request_type = "input" if pending_input else "confirm" if pending_confirm else ""
        fallback_status = "working" if info.get("status") == "running" else "thinking"
        status = "waiting" if request_type else info.get("pet_status", fallback_status)
        # Once a short tool finishes, its visual grace period may expire before
        # another agent event arrives. Normalize it here so the pet resumes
        # thinking instead of remaining in a work pose indefinitely.
        if status == "working" and not info.get("pet_tool_active", False) and now >= info.get("pet_tool_min_until", 0):
            status = "thinking"
            info["pet_status"] = status
            info["updated_at"] = now
        if status == "waiting" and not request_type:
            status = "thinking"
        if status not in _SUMMARY_PRIORITY:
            status = "thinking"
        candidates.append(
            {
                "status": status,
                "session_id": session_id,
                "updated_at": info.get("waiting_since") or info.get("updated_at") or info.get("started_at", now),
                "request_type": request_type or None,
                "tool_name": info.get("tool_name", ""),
            }
        )

    # Completed and errored sessions are intentionally short-lived feedback states.
    for session_id, info in list(attention.items()):
        if info.get("user_id") != user.id:
            continue
        if now - info.get("updated_at", 0) > _SUMMARY_TRANSIENT_SECONDS:
            attention.pop(session_id, None)
            continue
        candidates.append(
            {
                "status": info.get("status", "completed"),
                "session_id": session_id,
                "updated_at": info.get("updated_at", now),
                "request_type": None,
                "tool_name": "",
            }
        )

    if not candidates:
        return {
            "status": "idle",
            "priority": _SUMMARY_PRIORITY["idle"],
            "count": 0,
            "message": _summary_message("idle", 0, None),
            "target": None,
            "updated_at": now,
        }

    highest_priority = min(_SUMMARY_PRIORITY[item["status"]] for item in candidates)
    matching = [item for item in candidates if _SUMMARY_PRIORITY[item["status"]] == highest_priority]
    # Resolve ties to the longest-waiting or most recently changed actionable session.
    target = sorted(matching, key=lambda item: item["updated_at"])[0]
    rows = await db.execute(
        select(Conversation.session_id, Conversation.title).where(Conversation.session_id == target["session_id"])
    )
    row = rows.first()
    target_data = {
        "session_id": target["session_id"],
        "title": row[1] if row and row[1] else "未命名会话",
        "request_type": target["request_type"],
    }
    raw_tool_name = target["tool_name"]
    normalized_tool_name = _normalize_monitor_tool_name(raw_tool_name)
    if normalized_tool_name:
        target_data["tool_name"] = normalized_tool_name
    status = target["status"]
    return {
        "status": status,
        "priority": highest_priority,
        "count": len(matching),
        "message": _summary_message(status, len(matching), {**target_data, "tool_name": raw_tool_name}),
        "target": target_data,
        "updated_at": max(item["updated_at"] for item in matching),
    }


@router.get("/monitor")
async def monitor_agents(
    request: Request,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    logger.debug("monitor_agents ENTER")
    active_agents = getattr(request.app.state, "active_agents", {})
    result = []
    now = time.time()

    from crabagent.core.agent.agents import get_all_session_subs

    # Batch-fetch workspace + title for all active sessions (single query)
    sids = [sid for sid, info in active_agents.items() if info.get("user_id") == user.id]
    session_meta: dict[str, dict] = {}
    if sids:
        from crabagent.core.database import Conversation

        rows = await db.execute(
            select(Conversation.session_id, Conversation.workspace, Conversation.title).where(
                Conversation.session_id.in_(sids)
            )
        )
        for row in rows.fetchall():
            session_meta[row[0]] = {"workspace": row[1] or "", "title": row[2] or ""}

    for sid, info in active_agents.items():
        if info.get("user_id") != user.id:
            continue
        meta = session_meta.get(sid, {})
        result.append(
            {
                "session_id": sid,
                "model": info.get("model", ""),
                "status": info.get("status", "unknown"),
                "started_at": info.get("started_at", 0),
                "elapsed": round(now - info.get("started_at", now), 1),
                "workspace": meta.get("workspace", ""),
                "title": meta.get("title", ""),
            }
        )

        for sub_id, sub_info in get_all_session_subs(sid).items():
            sub_status = sub_info.get("status", "running")
            if sub_info.get("completed_at"):
                sub_elapsed = sub_info.get("elapsed", 0)
            else:
                sub_elapsed = round(now - sub_info.get("started_at", now), 1)
            result.append(
                {
                    "session_id": sub_id,
                    "model": sub_info.get("agent_name", ""),
                    "status": sub_status,
                    "started_at": sub_info.get("started_at", 0),
                    "elapsed": sub_elapsed,
                }
            )

    logger.debug("monitor_agents EXIT %d agents", len(result))
    return result


@router.get("/memory")
async def list_agent_memory(
    agent_name: str = Query(..., description="Agent name"),
    limit: int = Query(20, ge=1, le=100),
    user: User = Depends(get_current_user),
):
    memories = await agent_memory_get_by_agent(user.id, agent_name, limit=limit)
    return [
        {
            "key": m["key"],
            "category": m["category"],
            "source": m["source"],
            "content": m["content"],
            "importance": m["importance"],
            "task_category": m["task_category"],
            "access_count": m["access_count"],
            "created_at": m["created_at"].isoformat() if m["created_at"] else None,
        }
        for m in memories
    ]


@router.delete("/memory/{key:path}")
async def delete_agent_memory(
    key: str,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    deleted = await agent_memory_delete(user.id, key)
    if not deleted:
        raise HTTPException(status_code=404, detail="Memory record not found")
    return {"status": "deleted", "key": key}


@router.get("/stats")
async def list_agent_stats(
    agent_name: str = Query(..., description="Agent name"),
    user: User = Depends(get_current_user),
):
    stats = await task_record_stats(user.id, agent_name=agent_name)
    return stats


@router.get("/acp/models")
async def acp_model_catalogue(agent: str = "antigravity", user: User = Depends(get_current_user)):
    """Models / thinking levels the external ACP agent's account can use.

    Backs the chat header's model + effort pickers when an ACP agent is selected. The
    listing comes from the official CLI (``agy models``), cached server-side, and costs
    no prompt tokens. Returns ``{"models": [], "thinking_levels": []}`` plus
    ``available: false`` when the binary or login is missing so the UI can explain.
    """
    from crabagent.core.acp.manager import (
        DEFAULT_COMMAND,
        list_available_models,
        query_account_status,
        query_account_usage,
        runtime_config_of,
    )
    from crabagent.core.agent.agents import get_agent

    result = await get_agent(agent)
    if not result or result.get("runtime") != "acp":
        raise HTTPException(status_code=404, detail="Not an external (ACP) agent")
    cfg = runtime_config_of(result)
    command = str(cfg.get("command") or "agy")
    catalogue = await list_available_models(command)
    required = False
    if agent == "antigravity" and command == DEFAULT_COMMAND:
        usage, required, _ = await query_account_status(command)
    else:
        usage = await query_account_usage(command) if catalogue else None
    if catalogue is None:
        return {
            "available": False,
            "models": [],
            "thinking_levels": [],
            "usage": None,
            "verification_required": required,
        }

    return {
        "available": True,
        "models": catalogue["models"],
        "thinking_levels": catalogue["thinking_levels"],
        "default_model": str(cfg.get("default_model") or result.get("model") or ""),
        "default_thinking_level": str(cfg.get("thinking_level") or ""),
        "usage": usage,
        "verification_required": required,
    }


@router.get("/acp/usage")
async def acp_account_usage(agent: str = "antigravity", user: User = Depends(get_current_user)):
    """Remaining quota of the external ACP agent's signed-in account.

    Comes from the official CLI (``agy usage``), parsed and cached server-side;
    CrabAgent never calls a Google endpoint itself. ``available: false`` means the
    binary is missing or not signed in — the UI says so instead of showing zeros.
    """
    from crabagent.core.acp.manager import query_account_usage, runtime_config_of
    from crabagent.core.agent.agents import get_agent

    result = await get_agent(agent)
    if not result or result.get("runtime") != "acp":
        raise HTTPException(status_code=404, detail="Not an external (ACP) agent")
    cfg = runtime_config_of(result)
    usage = await query_account_usage(str(cfg.get("command") or "agy"))
    if usage is None:
        return {"available": False, "windows": []}
    return {"available": True, **usage}


@router.get("/learning-agents")
async def list_learning_agents(
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    from sqlalchemy import distinct

    from crabagent.core.database import AgentMemory, TaskRecord

    mem_result = await db.execute(select(distinct(AgentMemory.agent_name)).where(AgentMemory.user_id == user.id))
    task_result = await db.execute(select(distinct(TaskRecord.agent_name)).where(TaskRecord.user_id == user.id))
    agent_names = set(mem_result.scalars().all()) | set(task_result.scalars().all())
    return sorted(agent_names)


@router.get("/runs")
async def list_agent_runs(
    agent_name: str | None = Query(None, description="Filter by agent name"),
    status: str | None = Query(None, description="Filter by status (running/completed/failed)"),
    session_id: str | None = Query(None, description="Filter by session ID"),
    limit: int = Query(20, ge=1, le=100),
    offset: int = Query(0, ge=0),
    user: User = Depends(get_current_user),
):
    runs = await run_record_list(
        user_id=user.id,
        agent_name=agent_name or "",
        status=status or "",
        session_id=session_id or "",
        limit=limit,
        offset=offset,
    )
    return runs


@router.get("/runs/{run_id}")
async def get_agent_run(
    run_id: int,
    user: User = Depends(get_current_user),
):
    run = await run_record_get(run_id)
    if not run:
        raise HTTPException(status_code=404, detail="Run not found")
    if run.get("user_id") != user.id:
        raise HTTPException(status_code=403, detail="Access denied")
    return run


@router.get("/pipelines/history")
async def get_pipeline_history(
    limit: int = Query(10, ge=1, le=50),
    user: User = Depends(get_current_user),
):
    from crabagent.core.database import _run_to_dict, async_session_factory

    async with async_session_factory() as db:
        pipelines = (
            (
                await db.execute(
                    select(AgentRun)
                    .where(AgentRun.user_id == user.id, AgentRun.agent_name == "pipeline")
                    .order_by(AgentRun.id.desc())
                    .limit(limit)
                )
            )
            .scalars()
            .all()
        )
        result = []
        for p in pipelines:
            pd = _run_to_dict(p)
            steps = (
                (await db.execute(select(AgentRun).where(AgentRun.parent_run_id == p.id).order_by(AgentRun.id.asc())))
                .scalars()
                .all()
            )
            pd["steps"] = [_run_to_dict(s) for s in steps]
            result.append(pd)
        return result


@router.get("/{agent_name}/growth")
async def get_agent_growth(
    agent_name: str,
    days: int = Query(30, ge=1, le=365),
    user: User = Depends(get_current_user),
):
    data = await run_record_growth(user.id, agent_name, days=days)
    return data
