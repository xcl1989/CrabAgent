from __future__ import annotations

import json as _json
import logging
import time
from dataclasses import dataclass

from sqlalchemy import select

from crabagent.core.agent.reflect import (
    classify_task as _classify_task,
)
from crabagent.core.agent.reflect import (
    llm_reflect_lesson as _llm_reflect_lesson,
)
from crabagent.core.agent.reflect import (
    persist_lesson as _persist_lesson,
)
from crabagent.core.agent.reflect import (
    rule_extract_lesson as _rule_extract_lesson,
)
from crabagent.core.database import AgentProfile, async_session_factory

logger = logging.getLogger(__name__)

_registry_cache: list[dict] = []
_registry_loaded = False


async def load_agent_registry() -> list[dict]:
    global _registry_cache, _registry_loaded
    if _registry_loaded:
        return _registry_cache
    async with async_session_factory() as db:
        result = await db.execute(
            select(AgentProfile).where(AgentProfile.enabled.is_(True)).order_by(AgentProfile.name)
        )
        rows = result.scalars().all()
        _registry_cache = []
        for r in rows:
            tools_list = []
            if r.tools:
                try:
                    tools_list = _json.loads(r.tools)
                except Exception:
                    pass
            tool_perms = {}
            if r.tool_permissions:
                try:
                    tool_perms = _json.loads(r.tool_permissions)
                except Exception:
                    pass
            _registry_cache.append(
                {
                    "name": r.name,
                    "display_name": r.display_name or r.name,
                    "role": r.role,
                    "goal": r.goal,
                    "backstory": r.backstory or "",
                    "model": r.model or "",
                    "allow_delegation": r.allow_delegation,
                    "icon": r.icon or "",
                    "is_default": r.is_default,
                    "tools": tools_list,
                    "tool_permissions": tool_perms,
                    "runtime": r.runtime or "llm",
                    "runtime_config": r.runtime_config or "",
                    "enabled": bool(r.enabled),
                    "acp_check": r.acp_check or "",
                }
            )
    # One filter at the source: every consumer (team prompt, list_agents, CLI
    # completion, delegation) then agrees on who is a usable team member. An external
    # agent that is enabled but not verified is left out and never probed.
    from crabagent.core.acp.setup import gate as _acp_gate

    _registry_cache = [a for a in _registry_cache if not (a.get("runtime") == "acp" and _acp_gate(a))]
    _registry_loaded = True
    return _registry_cache


def invalidate_cache():
    global _registry_loaded
    _registry_loaded = False


# ── Sub-agent model map (cost control: parent provider|model → child provider|model)
# Loaded once from app_settings and cached; invalidated when settings change.
_sub_agent_model_map_cache: dict[str, str] | None = None


async def load_sub_agent_model_map() -> dict[str, str]:
    """Load the ``sub_agent_model_map`` JSON from app_settings (cached).

    Format: ``{"openai|gpt-4o": "openai|gpt-4o-mini", ...}``.
    Key   = parent agent's ``provider|model``.
    Value = the child agent's ``provider|model`` to switch to.
    """
    global _sub_agent_model_map_cache
    if _sub_agent_model_map_cache is not None:
        return _sub_agent_model_map_cache
    from crabagent.core.database import AppSetting

    try:
        async with async_session_factory() as db:
            result = await db.execute(
                select(AppSetting).where(AppSetting.key == "sub_agent_model_map")
            )
            row = result.scalar_one_or_none()
            raw = row.value if row else ""
        data = _json.loads(raw) if raw else {}
        _sub_agent_model_map_cache = data if isinstance(data, dict) else {}
    except Exception:
        logger.debug("Failed to load sub_agent_model_map", exc_info=True)
        _sub_agent_model_map_cache = {}
    return _sub_agent_model_map_cache


def invalidate_sub_agent_model_map() -> None:
    """Drop the cached map so the next delegation reloads it from DB."""
    global _sub_agent_model_map_cache
    _sub_agent_model_map_cache = None


def _resolve_sub_model_provider(
    model_map: dict[str, str],
    parent_model: str,
    parent_provider: str,
    agent_def_model: str,
) -> tuple[str, str]:
    """Resolve the (model, provider) a sub-agent should use.

    Priority:
      1. ``map[parent_provider|parent_model]`` → split into (provider, model).
      2. ``agent_def.model`` (sub-agent's own profile) → provider stays the parent's.
      3. Fallback to the parent's (model, provider).
    """
    parent_key = f"{parent_provider}|{parent_model}"
    mapped = model_map.get(parent_key)
    if mapped and "|" in mapped:
        child_provider, child_model = mapped.split("|", 1)
        if child_provider and child_model:
            return child_model, child_provider
    if agent_def_model:
        return agent_def_model, parent_provider
    return parent_model, parent_provider


async def get_agent(name: str) -> dict | None:
    agents = await load_agent_registry()
    for a in agents:
        if a["name"] == name:
            return a
    return None


_MEMORY_TOOLS = {"memory_save", "memory_recall", "memory_replace", "memory_list", "memory_forget"}
_SHARED_TOOLS = {"shared_get", "shared_put", "shared_list"}
# Tools withheld from sub-agents: delegation primitives would let a child
# spawn its own tree outside the parent's control. ``ask_question`` is NOT
# listed — it is an interactive channel, and sub-agents inherit the parent's
# ``ask_callback`` so questions surface in the parent UI (see ``spawn_sub_agent``).
_DELEGATION_TOOLS = {
    "delegate_task",
    "delegate_parallel",
    "list_agents",
    "handoff_to",
    "request_help",
}


def get_memory_tools() -> set[str]:
    return _MEMORY_TOOLS


def get_shared_tools() -> set[str]:
    return _SHARED_TOOLS


def get_delegation_tools() -> set[str]:
    return _DELEGATION_TOOLS


def _translate_agent_field(agent_name: str, field: str, original: str, locale: str) -> str:
    """Return translated agent field if available, otherwise the original."""
    from crabagent.core.i18n import t

    key = f"agents.{agent_name}.{field}"
    translated = t(key, locale)
    # t() returns the key itself when translation is not found.
    # In that case, fall back to the original value from agent_def.
    if translated == key:
        return original
    return translated or original


def build_agent_switch_msg(
    agent_def: dict, locale: str = "en", extra_lines: list[str] | None = None
) -> dict:
    from crabagent.core.i18n import t

    agent_name = agent_def["name"]
    icon = agent_def.get("icon", "")
    _d = _translate_agent_field(agent_name, "display_name", agent_def["display_name"], locale)
    _r = _translate_agent_field(agent_name, "role", agent_def.get("role", ""), locale)
    _g = _translate_agent_field(agent_name, "goal", agent_def["goal"], locale)
    _b = _translate_agent_field(agent_name, "backstory", agent_def.get("backstory", ""), locale)
    lines = [
        t("agent_switch.header", locale, icon=icon, display_name=_d),
        t("agent_switch.role", locale, role=_r),
        t("agent_switch.goal", locale, goal=_g),
    ]
    if _b:
        lines.append(t("agent_switch.backstory", locale, backstory=_b))
    # Dynamic capability hints (desktop control, browser control) so the model
    # knows its real toolset instead of inferring it from the role wording.
    lines.extend(extra_lines or [])
    lines.append(t("agent_switch.footer", locale))
    return {"role": "user", "content": "\n".join(lines), "agent": agent_name}


# Tool-name prefixes that indicate desktop/GUI control capability.
_MACOS_TOOL_PREFIX = "macos_"
_BROWSER_COMPUTER_TOOLS = {"computer_observe", "computer_act"}


def capability_hint_lines(tool_names, locale: str = "en") -> list[str]:
    """Return localized capability hints for the desktop-control tools present
    in ``tool_names``.

    Injected into agent-switch messages and sub-agent system prompts so the
    model is told what it can actually do (e.g. operate local app windows),
    instead of having to guess from a long tool list plus a narrow role text.
    Without this, models tend to refuse GUI tasks ("not my role") even when
    the tools are available.
    """
    from crabagent.core.i18n import t

    names = set(tool_names or [])
    lines: list[str] = []
    if any(n.startswith(_MACOS_TOOL_PREFIX) for n in names):
        lines.append(t("agent_switch.capability_macos", locale))
    if _BROWSER_COMPUTER_TOOLS & names:
        lines.append(t("agent_switch.capability_browser", locale))
    return lines


def _build_system_prompt(
    agent_def: dict,
    has_shared: bool = False,
    can_request_help: bool = False,
    locale: str = "en",
    extra_lines: list[str] | None = None,
) -> str:
    from crabagent.core.i18n import t

    agent_name = agent_def["name"]
    _r = _translate_agent_field(agent_name, "role", agent_def.get("role", ""), locale)
    _g = _translate_agent_field(agent_name, "goal", agent_def.get("goal", ""), locale)
    _b = _translate_agent_field(agent_name, "backstory", agent_def.get("backstory", ""), locale)
    parts = [
        t("agent_system.role", locale, role=_r),
        t("agent_system.goal", locale, goal=_g),
    ]
    if _b:
        parts.append(t("agent_system.backstory", locale, backstory=_b))
    # Capability hints keep the model aligned with its real toolset.
    parts.extend(extra_lines or [])
    parts.append(t("agent_system.task_instruction", locale))
    if has_shared:
        parts.append(t("agent_system.shared_instruction", locale))
    if can_request_help:
        parts.append(t("agent_system.help_instruction", locale))
    return "\n".join(parts)


def _load_list(locale: str, key: str) -> list[str]:
    """Load a list translation by dot-notation key, falling back to English."""
    from crabagent.core.i18n import _load

    for loc in (locale, "en"):
        data = _load(loc)
        parts = key.split(".")
        node = data
        for p in parts:
            if isinstance(node, dict):
                node = node.get(p)
            else:
                node = None
                break
        if isinstance(node, list):
            return node
    return []


async def build_team_prompt(locale: str = "en") -> str:
    from crabagent.core.i18n import t

    agents = await load_agent_registry()
    if not agents:
        return ""
    lines = [
        t("team_prompt.title", locale),
        "",
        t("team_prompt.intro", locale),
        "",
        t("team_prompt.available_agents", locale),
        "",
    ]
    for a in agents:
        perms = a.get("tool_permissions", {})
        denied = [k for k, v in perms.items() if v == "deny"]
        perm_info = ""
        if denied:
            denied_str = ", ".join(denied)
            perm_info = " " + t("team_prompt.restricted", locale, tools=denied_str)
        # Use translated agent fields when available (fall back to original if no i18n entry)
        agent_name = a["name"]
        _dk = f"agents.{agent_name}.display_name"
        _rk = f"agents.{agent_name}.role"
        _gk = f"agents.{agent_name}.goal"
        _dt = t(_dk, locale)
        _rt = t(_rk, locale)
        _gt = t(_gk, locale)
        display_name = _dt if _dt != _dk else a["display_name"]
        role = _rt if _rt != _rk else a["role"]
        goal = _gt if _gt != _gk else a["goal"]
        lines.append(f"- **{display_name}** (`{agent_name}`): {role}. {goal}{perm_info}")
    lines.extend(
        [
            "",
            t("team_prompt.delegation_tools", locale),
            "",
        ]
    )
    for key in ("list_agents", "plan_task", "delegate_task", "delegate_parallel", "handoff_to", "run_pipeline"):
        lines.append(f"- {t(f'team_prompt.tools.{key}', locale)}")
    lines.extend(
        [
            "",
            t("team_prompt.shared_workspace", locale),
            "",
        ]
    )
    for key in ("shared_put", "shared_get", "shared_list"):
        lines.append(f"- {t(f'team_prompt.shared.{key}', locale)}")
    lines.extend(
        [
            "",
            t("team_prompt.when_to_delegate", locale),
            "",
        ]
    )
    when_list = _load_list(locale, "team_prompt.when")
    for item in when_list:
        lines.append(f"- {item}")
    lines.append("")
    return "\n".join(lines)


async def _load_shared_context(session_id: str, locale: str = "en") -> str:
    from crabagent.core.i18n import t

    if not session_id:
        return ""
    from crabagent.core.database import shared_memory_get_all

    items = await shared_memory_get_all(session_id)
    if not items:
        return ""
    lines = [t("shared_context.title", locale), ""]
    for item in items:
        author_tag = f" (by {item['author']})" if item["author"] else ""
        lines.append(f"### {item['key']}{author_tag}")
        lines.append(item["value"])
        lines.append("")
    return "\n".join(lines)


async def build_memory_prompt(
    user_id: int,
    query: str = "",
    locale: str = "en",
    workspace_path: str = "",
) -> str:
    if not user_id:
        return ""
    from crabagent.core.config import settings
    from crabagent.core.database import agent_memory_search_vector
    from crabagent.core.i18n import t

    parts: list[str] = []

    # Every memory is recalled on relevance only. A fixed "team knowledge"
    # block used to be injected on every CLI turn; it was removed because it
    # crowded the prompt with entries unrelated to the task at hand.
    parts.append(t("memory_prompt.save_instruction", locale))

    # Query-aware recall. Searches both lessons and user_preferences by
    # keyword/vector; injects top-K relevant to the current user message.
    max_inject = int(getattr(settings, "memory_max_inject", 5))
    if query and getattr(settings, "memory_auto_recall", True) and max_inject > 0:
        try:
            # Prefer vector search; falls back to LIKE automatically
            related = await agent_memory_search_vector(
                user_id,
                query[:200],
                memory_type="",
                limit=max_inject,
                fallback=True,
                visible_only=True,
                workspace_path=workspace_path,
                min_similarity=float(getattr(settings, "memory_vector_threshold", 0.58)),
            )
        except Exception:
            related = []
        if related:
            # Prefer user_preferences first (they shape behaviour), then lessons
            prefs = [m for m in related if m.get("memory_type") == "user_preference"]
            lessons = [m for m in related if m.get("memory_type") != "user_preference"]
            ordered = prefs[:3] + lessons[: max_inject - len(prefs[:3])]
            if ordered:
                lines = ["## Related Memories (auto-recalled)", ""]
                for m in ordered:
                    mtype = m.get("memory_type", "lesson")
                    agent_tag = f" [{m.get('agent_name')}]" if m.get("agent_name") else ""
                    sim_tag = ""
                    if "_similarity" in m:
                        sim_tag = f", sim={m['_similarity']:.2f}"
                    lines.append(
                        f"- **{m['key']}** ({mtype}{agent_tag}, "
                        f"imp={m.get('importance', 0.5):.1f}{sim_tag}): {m['content']}"
                    )
                lines.append("")
                parts.append("\n".join(lines))

    return "\n\n".join(parts) if parts else ""


async def inject_agent_lessons(
    system_prompt: str,
    user_id: int,
    agent_name: str,
    task_hint: str = "",
    workspace_path: str = "",
) -> str:
    """Append a '## Your Past Experiences' block to ``system_prompt`` if the
    agent has previously persisted lessons.

    Used by both sub-agent delegation (agents.py) and the main agent
    (prompt.py). When ``task_hint`` is given, we additionally query for
    lessons whose content/key matches the hint.

    P3: Supports cross-agent lesson sharing — if own lessons < limit,
    supplements with high-quality lessons from other agents.
    """

    if not user_id or not agent_name:
        return system_prompt
    from crabagent.core.database import (
        agent_memory_get_by_agent,
        agent_memory_search_vector,
    )

    lessons: list[dict] = []
    try:
        lessons = await agent_memory_get_by_agent(user_id, agent_name, limit=5, workspace_path=workspace_path)
    except Exception:
        logger.debug("Failed to load agent lessons for %s", agent_name, exc_info=True)

    if task_hint and len(lessons) < 7:
        try:
            from crabagent.core.config import settings as _cfg

            similar = await agent_memory_search_vector(
                user_id,
                task_hint[:120],
                memory_type="agent_lesson",
                limit=3,
                fallback=True,
                visible_only=True,
                workspace_path=workspace_path,
                agent_name=agent_name,
                min_similarity=float(getattr(_cfg, "memory_vector_threshold", 0.58)),
            )
            existing_keys = {item["key"] for item in lessons}
            for s in similar:
                if s["key"] not in existing_keys and s.get("agent_name") == agent_name:
                    lessons.append(s)
                    existing_keys.add(s["key"])
        except Exception:
            pass

    # P3: Cross-agent sharing — supplement with high-quality general lessons
    if len(lessons) < 5:
        try:
            from crabagent.core.config import settings as _cfg

            existing_keys = {item["key"] for item in lessons}
            general = await agent_memory_search_vector(
                user_id,
                task_hint or "general best practices",
                memory_type="agent_lesson",
                limit=8,
                fallback=True,
                visible_only=True,
                workspace_path=workspace_path,
                agent_name=agent_name,
                min_similarity=float(getattr(_cfg, "memory_vector_threshold", 0.58)),
            )
            for g in general:
                if g["key"] in existing_keys:
                    continue
                if g.get("agent_name") in (agent_name, "", None):
                    continue  # skip own or already-loaded
                if g.get("importance", 0) >= 0.7 and g.get("_similarity", 0) >= 0.4:
                    lessons.append(g)
                    existing_keys.add(g["key"])
                    if len(lessons) >= 7:
                        break
        except Exception:
            pass

    if not lessons:
        return system_prompt

    by_cat: dict[str, list[str]] = {}
    for lesson in lessons:
        cat = lesson.get("category", "effective_strategy") or "effective_strategy"
        source = lesson.get("source", "")
        tag = "⚠️" if cat == "failed_approach" else ("🧠" if source == "llm" else "📋")
        by_cat.setdefault(cat, []).append(f"{tag} {lesson['content']}")

    lines = [system_prompt or "", "\n\n## Your Past Experiences\n"]
    lines.append("Use these to guide your approach. Avoid repeating past mistakes.\n")
    if "failed_approach" in by_cat:
        lines.append("### Pitfalls to Avoid")
        for item in by_cat["failed_approach"]:
            lines.append(f"- {item}")
        lines.append("")
    if "effective_strategy" in by_cat:
        lines.append("### What Worked Before")
        for item in by_cat["effective_strategy"]:
            lines.append(f"- {item}")
        lines.append("")
    return "\n".join(lines)


_running_sub_agents: dict[str, dict] = {}
_COMPLETED_TTL = 30 * 60


def get_running_subs(session_id: str) -> dict[str, dict]:
    now = time.time()
    result = {}
    for k, v in _running_sub_agents.items():
        completed_at = v.get("completed_at")
        if completed_at and now - completed_at > _COMPLETED_TTL:
            continue
        if v.get("session_id") == session_id and not completed_at:
            result[k] = v
    return result


def get_all_session_subs(session_id: str) -> dict[str, dict]:
    now = time.time()
    result = {}
    expired = []
    for k, v in _running_sub_agents.items():
        completed_at = v.get("completed_at")
        if completed_at and now - completed_at > _COMPLETED_TTL:
            expired.append(k)
            continue
        if v.get("session_id") == session_id:
            result[k] = v
    for k in expired:
        _running_sub_agents.pop(k, None)
    return result


async def _persist_sub_agent_usage(sub_context, parent_context, agent_name: str) -> None:
    """Persist the child context's per-call usage independently of the parent run."""
    if not sub_context.usage_records:
        return

    user_id = parent_context.metadata.get("user_id", 0)
    session_id = parent_context.metadata.get("session_id", "")
    if not user_id or not session_id:
        return

    from crabagent.core.database import token_usage_batch_create

    model = sub_context.metadata.get("resolved_model", sub_context.model or "")
    provider = sub_context.metadata.get("resolved_provider", sub_context.provider_name or "")
    branch_id = parent_context.metadata.get("branch_id", "main")
    records = [
        {
            "user_id": user_id,
            "session_id": session_id,
            "agent_name": agent_name,
            "model": model,
            "provider": provider,
            "branch_id": branch_id,
            **record,
        }
        for record in sub_context.usage_records
    ]
    await token_usage_batch_create(records)



@dataclass(frozen=True)
class BackgroundAgentResult:
    status: str
    result: str


async def _spawn_acp_sub_agent(
    agent_name: str,
    task: str,
    parent_context,
    agent_def: dict,
    *,
    include_history: bool = False,
    pipeline_run_id: int | None = None,
    pipeline_step_id: str | None = None,
    background: bool = False,
    structured_result: bool = False,
    options: dict | None = None,
) -> str | BackgroundAgentResult:
    """``runtime="acp"`` branch of ``spawn_sub_agent``.

    The external agent needs an interactive channel for its permission prompts, so
    background execution is refused outright (nobody may be watching to approve a
    shell command). Depth still increments conceptually; the agent cannot delegate
    further because it never receives CrabAgent's delegation tools.
    ``options`` overrides model / thinking_level for this call only.
    """
    from crabagent.core.agent.agents import _running_sub_agents

    if background:
        error = f"Error: external agent '{agent_name}' cannot run in the background (permission prompts need a user)"
        return BackgroundAgentResult("failed", error)

    depth = parent_context.metadata.get("_sub_agent_depth", 0)
    if depth >= 1:
        error = "Error: cannot delegate (maximum nesting depth reached)"
        return BackgroundAgentResult("failed", error) if structured_result else error

    import uuid as _uuid

    sub_id = f"{agent_name}_{_uuid.uuid4().hex[:8]}"
    session_id = parent_context.metadata.get("session_id", "")
    display_name = agent_def.get("display_name") or agent_name

    _running_sub_agents[sub_id] = {
        "session_id": session_id,
        "agent_name": agent_name,
        "display_name": display_name,
        "task": task[:200],
        "started_at": time.time(),
        "runtime": "acp",
    }
    try:
        from crabagent.core.acp.manager import run_acp_sub_agent

        outcome = await run_acp_sub_agent(
            agent_name,
            task,
            parent_context,
            agent_def,
            sub_id=sub_id,
            session_id=session_id,
            pipeline_run_id=pipeline_run_id,
            pipeline_step_id=pipeline_step_id,
            structured_result=structured_result,
            include_history=include_history,
            options=options,
        )
        failed = isinstance(outcome, BackgroundAgentResult) and outcome.status != "succeeded"
        _running_sub_agents[sub_id].update({"status": "failed" if failed else "done"})
        return outcome
    except Exception as exc:
        logger.exception("External agent %s failed", agent_name)
        _running_sub_agents[sub_id].update({"status": "failed"})
        error = f"Error: {exc}"
        if structured_result:
            return BackgroundAgentResult("failed", error)
        return error

async def spawn_sub_agent(
    agent_name: str,
    task: str,
    parent_context,
    include_history: bool = False,
    max_depth: int = 1,
    pipeline_run_id: int | None = None,
    pipeline_step_id: str | None = None,
    background: bool = False,
    structured_result: bool = False,
    options: dict | None = None,
) -> str | BackgroundAgentResult:
    """Spawn a sub-agent.

    ``options`` is a per-call override bag. For ``runtime="acp"`` agents it accepts
    ``model`` and ``thinking_level``; LLM sub-agents ignore it (their model comes from
    the profile / cost-control map).
    """
    from crabagent.core.agent.context import AgentContext
    from crabagent.core.agent.loop import run_agent
    from crabagent.core.agent.tools.registry import ToolRegistry
    from crabagent.core.event import AgentEvent, EventType

    agent_def = await get_agent(agent_name)
    if not agent_def:
        error = f"Error: agent '{agent_name}' not found"
        return BackgroundAgentResult("failed", error) if background or structured_result else error

    if agent_def.get("runtime") == "acp":
        if background:
            # Unconditional: nobody may be watching to approve a shell command.
            return await _spawn_acp_sub_agent(
                agent_name, task, parent_context, agent_def, background=True, structured_result=structured_result
            )
        from crabagent.core.acp.setup import gate as acp_gate

        blocked = acp_gate(agent_def)
        if blocked:
            return BackgroundAgentResult("failed", f"Error: {blocked}") if structured_result else f"Error: {blocked}"
        return await _spawn_acp_sub_agent(
            agent_name,
            task,
            parent_context,
            agent_def,
            include_history=include_history,
            pipeline_run_id=pipeline_run_id,
            pipeline_step_id=pipeline_step_id,
            background=background,
            structured_result=structured_result,
            options=options,
        )

    sub_registry = ToolRegistry()

    agent_tool_perms = agent_def.get("tool_permissions", {})
    current_depth = parent_context.metadata.get("_sub_agent_depth", 0)
    has_shared = False
    can_request_help = False

    # Derive from the unpruned pool when the parent was narrowed by its own agent
    # profile — otherwise the parent's deny list would silently strip tools the
    # sub-agent is explicitly allowed to use.
    base_registry = parent_context.base_tool_registry or parent_context.tool_registry

    for name, tool in base_registry._tools.items():
        if name in _DELEGATION_TOOLS:
            continue
        # Background jobs cannot request interactive confirmation. Recheck the
        # current profile here in case it changed after the job was queued.
        if background and (agent_tool_perms.get(name, "auto") != "auto" or tool.requires_permission):
            continue
        if name in _MEMORY_TOOLS:
            sub_registry._tools[name] = tool
            continue
        if agent_tool_perms.get(name) == "deny":
            continue
        sub_registry._tools[name] = tool

    has_shared = bool(_SHARED_TOOLS & set(sub_registry._tools.keys()))

    if agent_def.get("allow_delegation") and current_depth < max_depth:
        parent_tools = base_registry._tools
        if "request_help" in parent_tools:
            sub_registry._tools["request_help"] = parent_tools["request_help"]
            can_request_help = True

    sub_locale = parent_context.metadata.get("locale", parent_context.locale or "en")
    # Resolve sub-agent model+provider via the cost-control map
    # (parent provider|model → child provider|model), then fall back to the
    # sub-agent's own profile, then to the parent.
    try:
        _model_map = await load_sub_agent_model_map()
    except Exception:
        _model_map = {}
    _sub_model, _sub_provider = _resolve_sub_model_provider(
        _model_map,
        parent_model=parent_context.model or "",
        parent_provider=parent_context.provider_name or "",
        agent_def_model=agent_def.get("model") or "",
    )
    import uuid as _uuid

    sub_id = f"{agent_name}_{_uuid.uuid4().hex[:8]}"

    sub_context = AgentContext(
        workspace=parent_context.workspace,
        tool_registry=sub_registry,
        max_iterations=min(parent_context.max_iterations, 50),
        model=_sub_model,
        provider_name=_sub_provider,
        current_agent=agent_name,
        system_prompt=_build_system_prompt(
            agent_def,
            has_shared=has_shared,
            can_request_help=can_request_help,
            locale=sub_locale,
            extra_lines=capability_hint_lines(set(sub_registry._tools.keys()), sub_locale),
        ),
    )

    sub_context.tool_permissions = agent_tool_perms
    # Carry the unpruned pool forward so a second-level delegation is not limited
    # by this sub-agent's own deny list either.
    sub_context.base_tool_registry = base_registry
    sub_context.metadata["_sub_agent_name"] = agent_name
    sub_context.metadata["_sub_agent_depth"] = current_depth + 1
    sub_context.locale = sub_locale
    sub_context.metadata["locale"] = sub_locale

    # Interactive channel inheritance (permission bubbling). A synchronous
    # sub-agent runs while the parent is still waiting on it, so the parent's
    # confirm/ask callbacks can surface prompts in the parent UI. The origin
    # label tells the user which sub-agent is asking. Background sub-agents
    # keep ``None``: their tool pool already excludes confirmation-gated
    # tools (see the registry filter above), and nobody may be watching the
    # parent conversation when they run.
    sub_context.metadata["_agent_origin"] = {
        "agent_name": agent_name,
        "display_name": agent_def["display_name"],
        "sub_agent_id": sub_id,
    }
    if not background:
        gate = parent_context.metadata.get("_voice_control") or parent_context.metadata.get("_voice_parent")
        if gate:
            sub_context.metadata["_voice_parent"] = gate
        sub_context.confirm_callback = parent_context.confirm_callback
        sub_context.ask_callback = parent_context.ask_callback

    parent_user_id = parent_context.metadata.get("user_id", 0)
    if parent_user_id:
        sub_context.metadata["user_id"] = parent_user_id

    session_id = parent_context.metadata.get("session_id", "")
    if session_id:
        sub_context.metadata["session_id"] = session_id

    task_category = _classify_task(task)
    if parent_user_id:
        try:
            sub_context.system_prompt = await inject_agent_lessons(
                sub_context.system_prompt,
                user_id=parent_user_id,
                agent_name=agent_name,
                task_hint=task_category,
                workspace_path=str(parent_context.workspace or ""),
            )
        except Exception:
            logger.debug("Failed to inject lessons for sub-agent %s", agent_name, exc_info=True)

    shared_context = await _load_shared_context(session_id, locale=sub_locale)

    if include_history and parent_context.messages:
        recent = parent_context.messages[-20:]
        history_lines = ["## Previous Conversation Context", ""]
        for msg in recent:
            role = msg.get("role", "")
            content = msg.get("content") or ""
            if role == "user" and content:
                history_lines.append(f"User: {content[:500]}")
            elif role == "assistant" and content:
                history_lines.append(f"Assistant: {content[:500]}")
        history_text = "\n".join(history_lines)
        prompt_parts = [history_text]
        if shared_context:
            prompt_parts.append(shared_context)
        prompt_parts.append(f"## Your Task\n{task}")
        sub_context.messages = [{"role": "user", "content": "\n\n".join(prompt_parts)}]
    else:
        if shared_context:
            sub_context.messages = [{"role": "user", "content": f"{shared_context}\n\n## Your Task\n{task}"}]

    await parent_context.event_bus.emit(
        AgentEvent(
            type=EventType.SUB_AGENT_START,
            data={
                "sub_agent_id": sub_id,
                "agent_name": agent_name,
                "display_name": agent_def["display_name"],
                "task": task[:200],
                "model": sub_context.model or parent_context.model,
                "session_id": session_id,
                "pipeline_run_id": pipeline_run_id,
                "pipeline_step_id": pipeline_step_id,
            },
        )
    )

    if not background:
        _running_sub_agents[sub_id] = {
            "session_id": session_id,
            "agent_name": agent_name,
            "display_name": agent_def["display_name"],
            "task": task[:200],
            "started_at": time.time(),
        }

    _last_text_flush = [0.0]
    _text_buffer = [""]
    _detail_lines: list[str] = []

    _background_errors = []

    async def _bridge_events(event: AgentEvent):
        if (background or structured_result) and event.type == EventType.AGENT_ERROR:
            _background_errors.append(str(event.data.get("error", "Agent failed")))
        if event.type in (EventType.TEXT_DELTA,):
            _text_buffer[0] += event.data.get("text", "")
            now = time.time()
            if now - _last_text_flush[0] >= 0.3:
                _last_text_flush[0] = now
                await parent_context.event_bus.emit(
                    AgentEvent(
                        type=EventType.SUB_AGENT_TEXT_DELTA,
                        data={
                            "sub_agent_id": sub_id,
                            "agent_name": agent_name,
                            "text": _text_buffer[0],
                            "role": event.data.get("role", ""),
                        },
                    )
                )
                _text_buffer[0] = ""
        elif event.type in (EventType.TOOL_CALL,):
            tc_name = event.data.get("name", "")
            tc_args = _json.dumps(event.data.get("arguments", {}), ensure_ascii=False)
            _detail_lines.append(f"→ {tc_name}({tc_args[:120]})")
            await parent_context.event_bus.emit(
                AgentEvent(
                    type=EventType.SUB_AGENT_TOOL_CALL,
                    data={
                        "sub_agent_id": sub_id,
                        "agent_name": agent_name,
                        "name": tc_name,
                        "arguments": event.data.get("arguments", {}),
                        "id": event.data.get("id", ""),
                    },
                )
            )
        elif event.type in (EventType.TOOL_RESULT,):
            tr_name = event.data.get("name", "")
            tr_result = str(event.data.get("result", ""))
            _detail_lines.append(f"← {tr_name}: {tr_result[:200]}{'...' if len(tr_result) > 200 else ''}")
            await parent_context.event_bus.emit(
                AgentEvent(
                    type=EventType.SUB_AGENT_TOOL_RESULT,
                    data={
                        "sub_agent_id": sub_id,
                        "agent_name": agent_name,
                        "name": tr_name,
                        "result": tr_result[:500],
                    },
                )
            )
        elif event.type in (EventType.THINKING_DELTA,):
            _text_buffer[0] += event.data.get("text", "")
            now = time.time()
            if now - _last_text_flush[0] >= 0.3:
                _last_text_flush[0] = now
                await parent_context.event_bus.emit(
                    AgentEvent(
                        type=EventType.SUB_AGENT_TEXT_DELTA,
                        data={
                            "sub_agent_id": sub_id,
                            "agent_name": agent_name,
                            "text": _text_buffer[0],
                            "role": "thinking",
                        },
                    )
                )
                _text_buffer[0] = ""
        elif event.type in (EventType.THINKING_DONE,):
            pass
        elif event.type in (EventType.AGENT_ERROR,):
            await parent_context.event_bus.emit(
                AgentEvent(
                    type=EventType.SUB_AGENT_ERROR,
                    data={
                        "sub_agent_id": sub_id,
                        "agent_name": agent_name,
                        "error": event.data.get("error", "unknown error"),
                    },
                )
            )

    sub_context.event_bus.subscribe(_bridge_events)

    # ── Execution span: track sub-agent delegation on the parent context ──
    from crabagent.core.observability.spans import end_span, start_span

    _delegate_span = start_span(parent_context, "agent_delegate", agent_name)

    # Propagate the parent's span collection so sub-agent spans nest under the delegate span
    sub_context.spans = parent_context.spans
    sub_context._span_counter = parent_context._span_counter
    _saved_root_parent = None

    try:
        t0 = time.time()
        await run_agent(sub_context, task)
        elapsed = round(time.time() - t0, 1)
        if _background_errors:
            raise RuntimeError(_background_errors[-1])
        if (background or structured_result) and sub_context.budget_exhausted:
            raise RuntimeError("Agent iteration budget exhausted")

        if _text_buffer[0]:
            await parent_context.event_bus.emit(
                AgentEvent(
                    type=EventType.SUB_AGENT_TEXT_DELTA,
                    data={
                        "sub_agent_id": sub_id,
                        "agent_name": agent_name,
                        "text": _text_buffer[0],
                        "role": "",
                    },
                )
            )
            _text_buffer[0] = ""

        last_text = ""
        for msg in reversed(sub_context.messages):
            if msg.get("role") == "assistant" and msg.get("content"):
                last_text = msg["content"]
                break

        if session_id and last_text and not background:
            summary = last_text[:2000]
            try:
                from crabagent.core.database import shared_memory_put

                await shared_memory_put(
                    session_id,
                    f"findings:{agent_name}",
                    summary,
                    author=agent_name,
                )
            except Exception:
                logger.debug(
                    "Failed to auto-save shared memory for %s",
                    agent_name,
                )

        if parent_user_id and not background:
            try:
                from crabagent.core.database import agent_memory_get_by_agent, task_record_create

                workspace_str = str(parent_context.workspace)
                stats = {
                    "iterations": sub_context.iteration,
                    "max_iterations": sub_context.max_iterations,
                    "tokens": sub_context.accumulated_total,
                    "elapsed": elapsed,
                }

                rule_lesson = _rule_extract_lesson(
                    agent_name=agent_name,
                    iterations=sub_context.iteration,
                    max_iterations=sub_context.max_iterations,
                    task=task,
                    result=last_text,
                    task_category=task_category,
                )
                if rule_lesson:
                    await _persist_lesson(
                        user_id=parent_user_id,
                        agent_name=agent_name,
                        lesson=rule_lesson,
                        source_session=session_id,
                        workspace_path=workspace_str,
                    )

                reflect_model = sub_context.model or agent_def.get("model") or parent_context.model or ""
                reflect_provider = sub_context.provider_name or parent_context.provider_name
                if reflect_model:
                    existing_lessons = []
                    try:
                        existing_lessons = await agent_memory_get_by_agent(
                            parent_user_id,
                            agent_name,
                            limit=30,
                            workspace_path=workspace_str,
                        )
                    except Exception:
                        pass
                    llm_lesson = await _llm_reflect_lesson(
                        agent_name=agent_name,
                        task=task,
                        result=last_text,
                        task_category=task_category,
                        stats=stats,
                        model=reflect_model,
                        provider_name=reflect_provider,
                        existing_lessons=existing_lessons,
                    )
                    if llm_lesson:
                        await _persist_lesson(
                            user_id=parent_user_id,
                            agent_name=agent_name,
                            lesson=llm_lesson,
                            source_session=session_id,
                            workspace_path=workspace_str,
                        )

                await task_record_create(
                    user_id=parent_user_id,
                    agent_name=agent_name,
                    task_summary=task[:200],
                    success=True,
                    elapsed=elapsed,
                    tokens=sub_context.accumulated_total,
                    iterations=sub_context.iteration,
                )
            except Exception:
                logger.debug("Failed to extract lesson for %s", agent_name)

        await parent_context.event_bus.emit(
            AgentEvent(
                type=EventType.SUB_AGENT_END,
                data={
                    "sub_agent_id": sub_id,
                    "agent_name": agent_name,
                    "display_name": agent_def["display_name"],
                    "elapsed": elapsed,
                    "tokens": sub_context.accumulated_total,
                    "iterations": sub_context.iteration,
                    "result": last_text,
                    "task": task[:200],
                    "model": sub_context.model or parent_context.model or "",
                },
            )
        )

        if sub_id in _running_sub_agents:
            _running_sub_agents[sub_id].update(
                {
                    "status": "done",
                    "elapsed": elapsed,
                    "tokens": sub_context.accumulated_total,
                    "iterations": sub_context.iteration,
                }
            )

        detail_str = last_text
        if _detail_lines:
            detail_str = last_text + "\n" + "\n".join(_detail_lines)

        sub_content = _json.dumps(
            {
                "text": last_text,
                "detail": detail_str,
                "agent_name": agent_name,
                "display_name": agent_def["display_name"],
                "elapsed": elapsed,
                "tokens": sub_context.accumulated_total,
                "iterations": sub_context.iteration,
                "task": task[:200],
                "model": sub_context.model or parent_context.model or "",
            },
            ensure_ascii=False,
        )

        if not background:
            pending = parent_context.metadata.setdefault("_pending_sub_agent_messages", [])
            pending.append({"role": "sub_agent", "content": sub_content, "name": agent_name})

        if background or structured_result:
            return BackgroundAgentResult("succeeded" if last_text else "failed",
                                         last_text or "(sub-agent produced no output)")
        return last_text or "(sub-agent produced no output)"
    except Exception as e:
        logger.exception("Sub-agent %s failed", agent_name)
        error_elapsed = round(time.time() - t0, 1)

        if parent_context.metadata.get("user_id", 0) and not background:
            try:
                from crabagent.core.database import task_record_create

                await task_record_create(
                    user_id=parent_context.metadata["user_id"],
                    agent_name=agent_name,
                    task_summary=task[:200],
                    success=False,
                    elapsed=error_elapsed,
                )
            except Exception:
                pass

            try:
                from crabagent.core.database import agent_memory_get_by_agent

                workspace_str = str(parent_context.workspace)
                reflect_model = sub_context.model or agent_def.get("model") or parent_context.model or ""
                reflect_provider = sub_context.provider_name or parent_context.provider_name
                error_stats = {
                    "iterations": sub_context.iteration,
                    "tokens": sub_context.accumulated_total,
                    "elapsed": error_elapsed,
                }
                if reflect_model:
                    existing_lessons = []
                    try:
                        existing_lessons = await agent_memory_get_by_agent(
                            parent_user_id,
                            agent_name,
                            limit=30,
                            workspace_path=workspace_str,
                        )
                    except Exception:
                        pass
                    llm_lesson = await _llm_reflect_lesson(
                        agent_name=agent_name,
                        task=task,
                        result="",
                        task_category=task_category,
                        stats=error_stats,
                        model=reflect_model,
                        provider_name=reflect_provider,
                        error_msg=str(e),
                        existing_lessons=existing_lessons,
                    )
                    if llm_lesson:
                        await _persist_lesson(
                            user_id=parent_user_id,
                            agent_name=agent_name,
                            lesson=llm_lesson,
                            source_session=session_id,
                            workspace_path=workspace_str,
                        )
            except Exception:
                pass
        await parent_context.event_bus.emit(
            AgentEvent(
                type=EventType.SUB_AGENT_ERROR,
                data={
                    "sub_agent_id": sub_id,
                    "agent_name": agent_name,
                    "error": str(e),
                },
            )
        )
        if sub_id in _running_sub_agents:
            _running_sub_agents[sub_id].update({"status": "error"})
        error = f"Error: sub-agent '{agent_name}' failed: {e}"
        return BackgroundAgentResult("failed", error) if background or structured_result else error
    finally:
        try:
            await _persist_sub_agent_usage(sub_context, parent_context, agent_name)
        except Exception:
            logger.debug("Failed to write token usage for sub-agent %s", agent_name, exc_info=True)

        # ── Finalise delegate span ──
        end_span(_delegate_span)
        parent_context._span_counter = sub_context._span_counter

        if sub_id in _running_sub_agents:
            _running_sub_agents[sub_id]["completed_at"] = time.time()
        browser_mgr = sub_context.metadata.get("_browser_manager")
        if browser_mgr:
            try:
                await browser_mgr.close()
            except Exception:
                pass
        mcp_mgr = sub_context.metadata.get("_mcp_manager")
        if mcp_mgr:
            try:
                await mcp_mgr.stop_all()
            except Exception:
                pass
