"""Route desktop voice commands without changing the visible chat or project."""

from __future__ import annotations

import time
from pathlib import Path
from typing import Literal

from fastapi import HTTPException
from pydantic import BaseModel, Field
from sqlalchemy import select

from crabagent.core.database import Conversation
from crabagent.serve.services.conversation import create_conversation


class VoiceExecution(BaseModel):
    provider: str = Field(default="", max_length=100)
    model: str = Field(default="", max_length=200)
    agent: str = Field(default="default", min_length=1, max_length=100)
    effort: str = Field(default="", max_length=32)


class VoiceRoute(BaseModel):
    execution: VoiceExecution = Field(default_factory=VoiceExecution)
    strategy: Literal["smart", "new", "recent", "current"] = "smart"
    space: Literal["personal", "fixed", "follow"] = "personal"
    workspace: str = ""
    current: str = ""
    app: str = Field(default="", max_length=255, pattern=r"^[a-zA-Z0-9_.-]*$")
    minutes: int = Field(default=15, ge=1, le=1440)
    explicit: bool = False
    title: str = Field(default="", max_length=80)


def personal_workspace(user_id: int) -> Path:
    name = "个人助手" if user_id == 1 else f"个人助手-{user_id}"
    return Path.home() / "Documents" / "CrabAgent" / name


def prepare_personal(user_id: int) -> Path:
    root = personal_workspace(user_id)
    for folder in (root, root / "成果", root / "附件", root / ".crabagent", root / ".crabagent" / "tmp"):
        if folder.is_symlink():
            raise HTTPException(409, "个人助手路径为符号链接，请检查工作空间")
        folder.mkdir(parents=True, exist_ok=True, mode=0o700)
    rules = root / "AGENTS.md"
    try:
        with rules.open("x", encoding="utf8") as out:
            out.write(
                "# 个人助手\n除非用户指定其他位置，交付文件存入 成果/YYYY-MM-DD/，按本地日期建目录。"
                "附件放入 附件/，临时脚本和中间文件放入 .crabagent/tmp/。不要覆盖同名成果。\n"
            )
    except FileExistsError:
        pass
    return root


async def resolve_execution(config: VoiceExecution) -> VoiceExecution:
    """Pin the model/provider pair before creating a conversation. Never try another provider."""
    from crabagent.core.agent.agents import get_agent
    from crabagent.core.agent.loop import _get_default_model_settings, _resolve_provider, _subscription_login_error
    from crabagent.core.config import settings
    from crabagent.serve.api.provider import get_provider_models

    if config.agent != "default":
        profile = await get_agent(config.agent)
        if not profile or config.agent == "__default__":
            raise HTTPException(409, "语音 Agent 不可用，请在设置 → 语音助手重新选择 Agent")
        runtime = profile.get("runtime", "llm")
        if runtime == "acp":
            from crabagent.core.acp.manager import list_available_models, runtime_config_of
            from crabagent.core.acp.setup import gate as acp_gate

            check_profile = profile if "name" in profile else {**profile, "name": config.agent}
            blocked = acp_gate(check_profile)
            if blocked:
                raise HTTPException(409, f"语音 Agent {config.agent} 不可用：{blocked}")
            cfg = runtime_config_of(profile)
            command = str(cfg.get("command") or "agy")
            catalogue = await list_available_models(command)
            if catalogue is None:
                raise HTTPException(409, f"无法获取 {config.agent} 的模型列表，请检查外部 Agent 登录状态")
            acp_models = catalogue.get("models") or []
            acp_levels = catalogue.get("thinking_levels") or []
            chosen_model = config.model or str(cfg.get("default_model") or profile.get("model") or "")
            if chosen_model and acp_models and not any(m.get("id") == chosen_model for m in acp_models):
                raise HTTPException(409, f"{config.agent} 中找不到 {chosen_model}，请在语音助手中重选或说“新任务”")
            chosen_effort = config.effort or ""
            if chosen_effort and acp_levels and chosen_effort not in acp_levels:
                raise HTTPException(409, f"{chosen_model or config.agent} 不支持推理强度 {chosen_effort}，请重新选择")
            return VoiceExecution(model=chosen_model, provider="", effort=chosen_effort, agent=config.agent)
        if runtime != "llm":
            raise HTTPException(409, "语音 Agent 不可用，请在设置 → 语音助手重新选择内置 Agent")
    model, name = config.model, config.provider
    if not model and not name:
        saved, provider_name = await _get_default_model_settings()
        model, name = saved or settings.default_model, provider_name or ""
    elif not model or not name:
        raise HTTPException(409, "语音模型配置不完整，请同时选择供应商和模型")
    try:
        provider = await _resolve_provider(name or None)
    except ValueError as exc:
        raise HTTPException(409, f"供应商 {name or '系统默认'} 不可用，请检查语音助手设置") from exc
    if provider.provider_type == "gemini-subscription" or _subscription_login_error(provider):
        raise HTTPException(409, f"供应商 {provider.name} 未登录或已停用，请检查供应商设置")
    try:
        models = await get_provider_models(provider.name)
    except Exception as exc:
        raise HTTPException(409, f"无法获取 {provider.name} 的模型列表，未切换供应商") from exc
    entry = next((m for m in models if m["id"] == model), None)
    if not entry:
        raise HTTPException(409, f"{provider.name} 中找不到 {model}，请在语音助手中重选或说“新任务”")
    levels = entry.get("reasoning_efforts", ["low", "medium", "high"])
    if provider.provider_type == "opencode-go":
        levels = []
    if config.effort and config.effort not in levels:
        raise HTTPException(409, f"{model} 不支持推理强度 {config.effort}，请重新选择")
    return VoiceExecution(model=model, provider=provider.name, effort=config.effort, agent=config.agent)


async def route_voice(db, user_id: int, req: VoiceRoute):
    owned = select(Conversation).where(Conversation.user_id == user_id, Conversation.archived.is_(False))
    if req.strategy == "recent":
        recent = await db.scalar(
            owned.where(Conversation.source == "voice", Conversation.voice_finished > 0)
            .order_by(Conversation.voice_finished.desc())
            .limit(1)
        )
        if recent:
            if not Path(recent.workspace).is_dir():
                raise HTTPException(409, "原任务工作空间已不可用")
            return recent, False
        if req.explicit:
            raise HTTPException(409, "没有可继续的语音任务，请说“新任务”")
    current = None
    if req.strategy == "current" or req.space == "follow":
        if req.current:
            current = await db.scalar(owned.where(Conversation.session_id == req.current))
            if not current:
                raise HTTPException(409, "主窗口会话不可用")
    if req.strategy == "current":
        if not current:
            raise HTTPException(409, "请先打开主窗口会话")
        return current, False

    root = personal_workspace(user_id)
    if req.space == "fixed":
        if not req.workspace or not await db.scalar(
            select(Conversation.id)
            .where(Conversation.user_id == user_id, Conversation.workspace == req.workspace)
            .limit(1)
        ):
            raise HTTPException(409, "指定工作空间已不可用，请重新选择")
        root = Path(req.workspace)
    elif req.space == "follow":
        root = Path(current.workspace if current else req.workspace) if current or req.workspace else Path.cwd()
        if (
            not current
            and root.resolve() != Path.cwd().resolve()
            and not await db.scalar(
                select(Conversation.id).where(Conversation.user_id == user_id, Conversation.workspace == str(root))
            )
        ):
            raise HTTPException(409, "请先打开该工作空间")
    root = root.expanduser().absolute()
    candidate = None
    if req.strategy == "smart" and req.app:
        query = owned.where(
            Conversation.source == "voice",
            Conversation.voice_app == req.app,
            Conversation.workspace == str(root),
            Conversation.voice_finished >= time.time() - req.minutes * 60,
        )
        candidate = await db.scalar(query.order_by(Conversation.voice_finished.desc()).limit(1))
    if root == personal_workspace(user_id):
        try:
            prepare_personal(user_id)
        except OSError as exc:
            raise HTTPException(409, "无法准备个人助手目录，请检查文稿目录权限") from exc
    if not root.is_dir():
        raise HTTPException(409, "语音工作空间不存在，请检查目录")
    if candidate:
        return candidate, False
    choice = await resolve_execution(req.execution)
    session = await create_conversation(
        db,
        user_id,
        workspace=str(root),
        title=req.title,
        source="voice",
        voice_app=req.app,
        model=choice.model,
        provider=choice.provider,
        agent=choice.agent,
        voice_effort=choice.effort,
    )
    return session, True
