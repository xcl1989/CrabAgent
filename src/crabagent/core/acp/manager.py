"""Run an ACP-backed external agent (``agy acp``) as if it were a CrabAgent sub-agent.

This is the ``runtime="acp"`` branch of ``spawn_sub_agent``. It mirrors that function's
contract — same ``SUB_AGENT_*`` events on the parent bus, same return value — so the
frontend, ``delegate_parallel`` and ``run_pipeline`` never notice the difference. What
differs is who runs the loop: the official agent does, with its own tools, prompts and
context management. We only transport prompts, render the stream and gate permissions.
"""

from __future__ import annotations

import asyncio
import json
import logging
import os
import re
import shutil
import time
from pathlib import Path
from typing import Any
from urllib.parse import parse_qs, urlsplit

from crabagent.core.acp.artifacts import clean_tool_title
from crabagent.core.acp.client import ACPAuthRequired, ACPClient, ACPError
from crabagent.core.acp.permission import handle_permission_request

logger = logging.getLogger(__name__)

DEFAULT_COMMAND = "agy"
# GUI-launched processes (the packaged CrabAgent.app, launchd, cron) inherit a bare
# PATH of /usr/bin:/bin:/usr/sbin:/sbin, so `shutil.which("agy")` misses a Homebrew
# install. Fall back to the usual package-manager directories before giving up — the
# same advice Antigravity's docs give editors ("use the absolute path from `which agy`").
KNOWN_BIN_DIRS = (
    "/opt/homebrew/bin",
    "/usr/local/bin",
    os.path.expanduser("~/.local/bin"),
    os.path.expanduser("~/.npm-global/bin"),
)


def find_executable(command: str) -> str | None:
    """Absolute path of ``command`` on PATH or in ``KNOWN_BIN_DIRS``; ``None`` if absent."""
    if not command:
        return None
    if os.path.isabs(command) or os.sep in command:
        return command if os.path.exists(command) else None
    found = shutil.which(command)
    if found:
        return found
    for d in KNOWN_BIN_DIRS:
        candidate = os.path.join(d, command)
        if os.path.isfile(candidate) and os.access(candidate, os.X_OK):
            return candidate
    return None


# ``--sandbox`` keeps the agent's shell commands inside its terminal sandbox. Without it
# every command counts as "unsandboxed", and in ``default`` mode agy then refuses
# suspicious-looking ones outright instead of asking — read-only pipes such as
# ``find … | sort`` were being rejected with no permission card at all.
DEFAULT_ARGS = ("acp", "--stdio", "--process-per-session", "--sandbox")
# agy session modes offered over ACP. ``default`` asks the most; ``accept-edits`` and
# ``auto`` auto-approve progressively more (auto also clears sandboxed commands after its
# own review). Anything leaving the sandbox still comes to the user as a permission card.
ACP_SESSION_MODES = ("default", "accept-edits", "auto")
DEFAULT_SESSION_MODE = "default"
CLIENT_NAME = "crabagent"
CONNECT_TIMEOUT = 30.0
SESSION_TIMEOUT = 30.0


def runtime_config_of(agent_def: dict[str, Any]) -> dict[str, Any]:
    """Parse ``AgentProfile.runtime_config`` (JSON text) defensively."""
    raw = agent_def.get("runtime_config")
    if not raw:
        return {}
    if isinstance(raw, dict):
        return dict(raw)
    try:
        cfg = json.loads(raw)
    except (TypeError, ValueError):
        return {}
    return dict(cfg) if isinstance(cfg, dict) else {}


def resolve_command(cfg: dict[str, Any], agent_name: str | None = None) -> list[str] | None:
    """Return argv for the agent server, or ``None`` when the binary is missing.

    The bundled Antigravity agent's launch command is owned by the code, not by the
    stored profile: an upgrade that adds ``--sandbox`` must take effect on existing
    installs, whose ``runtime_config`` still holds the argv from an older version.
    Custom agents keep using their user-approved command and args.
    """
    from crabagent.core.acp.setup import PRESET_AGENT, launch_fields

    if agent_name == PRESET_AGENT:
        # Only the *arguments* are owned by the code; the command still comes from the
        # profile so tests can point the preset at a stand-in binary.
        fields = launch_fields(agent_name, cfg)
        command, args = fields["command"], fields["args"]
    else:
        command = str(cfg.get("command") or DEFAULT_COMMAND)
        args = cfg.get("args")
        if not isinstance(args, list) or not args:
            args = list(DEFAULT_ARGS)
    extra = cfg.get("extra_args")
    if isinstance(extra, list):
        args = list(args) + [str(a) for a in extra]
    exe = find_executable(command)
    if exe is None:
        return None
    return [exe, *[str(a) for a in args]]


def build_prompt(agent_def: dict[str, Any], task: str, shared_context: str, history_lines: list[str]) -> str:
    """Compose the user turn. The agent's own system prompt stays untouched; we can
    only *append* via ``session/new`` ``_meta`` (see ``_session_meta``)."""
    parts: list[str] = []
    role = (agent_def.get("role") or "").strip()
    goal = (agent_def.get("goal") or "").strip()
    if role or goal:
        parts.append(
            f'## Role\nYou are acting as a sub-agent named "{agent_def.get("display_name") or agent_def.get("name")}".'
        )
        if role:
            parts.append(f"Role: {role}")
        if goal:
            parts.append(f"Goal: {goal}")
    if history_lines:
        parts.append("## Previous Conversation Context\n" + "\n".join(history_lines))
    if shared_context:
        parts.append(shared_context)
    parts.append(f"## Your Task\n{task.strip()}")
    return "\n\n".join(parts)


def _session_meta(agent_def: dict[str, Any]) -> dict[str, Any]:
    """Use the agent's official ``systemPrompt.append`` extension to pin the role."""
    role = (agent_def.get("role") or "").strip()
    goal = (agent_def.get("goal") or "").strip()
    if not role and not goal:
        return {}
    text = (
        f'You are running inside CrabAgent as the sub-agent "{agent_def.get("display_name") or agent_def.get("name")}".'
    )
    if role:
        text += f" Role: {role}."
    if goal:
        text += f" Goal: {goal}."
    return {"_meta": {"antigravity": {"systemPrompt": {"append": text}}}}


_THOUGHT_SUFFIXES = ("low", "medium", "high", "xhigh", "max")


def split_model_spec(spec: str) -> tuple[str, str]:
    """``gemini-4-neon-high`` → ``("gemini-4-neon", "high")``; plain names → ``(name, "")``.

    ``agy models`` lists suffixed ids, while ``session/new`` ``configOptions`` wants the
    bare model plus a separate ``thought_level``. Accept either in the profile.
    """
    spec = spec.strip()
    for suf in _THOUGHT_SUFFIXES:
        if spec.endswith("-" + suf):
            return spec[: -len(suf) - 1], suf
    return spec, ""


async def _apply_session_options(
    client: ACPClient,
    agy_session_id: str | None,
    sid_resp: Any,
    cfg: dict[str, Any],
    agent_def: dict[str, Any],
) -> str:
    """Apply model / thinking level / mode through ``session/set_config_option``.

    ``session/new`` returns ``configOptions`` with ids ``model``, ``thought_level`` and
    ``mode`` (Antigravity 1.5.x). We only send values the server listed, so an unknown
    model never aborts the turn.

    Returns the effective active model name (preferring what was actually set or
    advertised by the agent over a generic fallback).

    The session mode is the profile's ``session_mode`` (default ``default``) — never a
    per-call override, since it decides how much the agent does without asking. The user
    picks it on the Agents page. Commands that leave agy's sandbox still arrive here as
    ``session/request_permission`` and go to the user regardless of mode.
    """
    fallback_model = effective_model(cfg, agent_def)
    if not agy_session_id or not isinstance(sid_resp, dict):
        return fallback_model
    options = {
        str(o.get("id") or o.get("category")): o for o in sid_resp.get("configOptions") or [] if isinstance(o, dict)
    }

    active_model = ""
    if "model" in options:
        active_model = str(options["model"].get("currentValue") or "").strip()
    if not active_model and isinstance(sid_resp.get("models"), dict):
        raw_current = str(sid_resp["models"].get("currentModelId") or "").strip()
        if raw_current:
            active_model = split_model_spec(raw_current)[0]

    def _allowed(opt: dict[str, Any]) -> set[str]:
        return {str(o.get("value") or o.get("id") or "") for o in opt.get("options") or [] if isinstance(o, dict)}

    def _config_id(opt: dict[str, Any]) -> Any:
        return opt.get("id") or opt.get("category")

    wanted_model, wanted_level = split_model_spec(str(cfg.get("default_model") or agent_def.get("model") or ""))
    wanted_level = (cfg.get("thinking_level") or wanted_level or "").strip().lower()
    plan: list[tuple[str, str]] = []
    if wanted_model and "model" in options and wanted_model in _allowed(options["model"]):
        plan.append(("model", wanted_model))
    if wanted_level and "thought_level" in options and wanted_level in _allowed(options["thought_level"]):
        plan.append(("thought_level", wanted_level))
    wanted_mode = str(cfg.get("session_mode") or DEFAULT_SESSION_MODE).strip().lower()
    if wanted_mode in ACP_SESSION_MODES and "mode" in options and wanted_mode in _allowed(options["mode"]):
        plan.append(("mode", wanted_mode))

    for key, value in plan:
        try:
            await client.request(
                "session/set_config_option",
                {"sessionId": agy_session_id, "configId": _config_id(options[key]), "value": value},
                timeout=SESSION_TIMEOUT,
            )
            if key == "model":
                active_model = value
        except ACPError as exc:
            logger.debug("ACP set_config_option %s=%s ignored: %s", key, value, exc.message)

    return active_model or fallback_model


OPTION_KEYS = frozenset({"model", "thinking_level", "default_model"})  # session_mode is profile-only


def merge_options(cfg: dict[str, Any], options: dict[str, Any] | None) -> dict[str, Any]:
    """Overlay per-call ``options`` onto the profile's ``runtime_config``.

    Only ``model`` / ``default_model`` / ``thinking_level`` are honoured — a caller must
    not be able to swap the command or argv at call time. ``model`` is an alias for
    ``default_model`` so the main agent can write ``options={"model": ...}``.
    """
    if not options:
        return cfg
    merged = dict(cfg)
    model = str(options.get("model") or options.get("default_model") or "").strip()
    level = str(options.get("thinking_level") or "").strip().lower()
    if model:
        merged["default_model"] = model
    if level:
        merged["thinking_level"] = level
    return merged


def effective_model(cfg: dict[str, Any], agent_def: dict[str, Any]) -> str:
    """The model spec that will actually be requested (for event metadata)."""
    return str(cfg.get("default_model") or agent_def.get("model") or "").strip()


async def run_acp_sub_agent(
    agent_name: str,
    task: str,
    parent_context,
    agent_def: dict[str, Any],
    *,
    sub_id: str,
    session_id: str,
    pipeline_run_id: int | None = None,
    pipeline_step_id: str | None = None,
    structured_result: bool = False,
    include_history: bool = False,
    options: dict[str, Any] | None = None,
):
    """Execute one ACP turn and bridge its stream onto the parent event bus.

    Returns ``str`` (or ``BackgroundAgentResult`` when ``structured_result``), exactly
    like ``spawn_sub_agent``. Raises on failure so the caller's error path stays unified.
    """
    from crabagent.core.event import AgentEvent, EventType

    cfg = merge_options(runtime_config_of(agent_def), options)
    argv = resolve_command(cfg, agent_name)
    if argv is None:
        raise RuntimeError(
            f"External agent binary not found ('{cfg.get('command') or DEFAULT_COMMAND}'). "
            "Install Antigravity CLI (`brew install --cask antigravity-cli`) and sign in once."
        )

    cwd = str(parent_context.workspace or Path.cwd())
    env = {**os.environ}
    for k in ("CRAB_ACP_EXTRA_ENV",):
        env.pop(k, None)
    extra_env = cfg.get("env")
    if isinstance(extra_env, dict):
        env.update({str(k): str(v) for k, v in extra_env.items()})

    display_name = agent_def.get("display_name") or agent_name
    parent_user_id = parent_context.metadata.get("user_id", 0)
    origin = {
        "agent_name": agent_name,
        "display_name": display_name,
        "sub_agent_id": sub_id,
    }
    # ── collect the final answer and a tool-call digest ────────────────────
    text_parts: list[str] = []
    tool_calls: dict[str, dict[str, Any]] = {}
    usage: dict[str, Any] = {}
    stop_reason: str | None = None
    detail_lines: list[str] = []
    last_flush = [0.0]
    pending_delta = [""]
    in_prompt = False
    usage_updates = 0
    tool_batches = 0
    in_tool_burst = False
    actual_model = effective_model(cfg, agent_def)

    async def _flush_text(role: str) -> None:
        if pending_delta[0]:
            await parent_context.event_bus.emit(
                AgentEvent(
                    type=EventType.SUB_AGENT_TEXT_DELTA,
                    data={"sub_agent_id": sub_id, "agent_name": agent_name, "text": pending_delta[0], "role": role},
                )
            )
            pending_delta[0] = ""

    async def _on_update(params: dict[str, Any]) -> None:
        nonlocal stop_reason, usage_updates, tool_batches, in_tool_burst
        su = params.get("sessionUpdate")
        if su == "agent_message_chunk":
            if in_prompt:
                in_tool_burst = False
            content = (params.get("content") or {}).get("text")
            if content:
                text_parts.append(content)
                pending_delta[0] += content
                now = time.time()
                if now - last_flush[0] >= 0.3:
                    last_flush[0] = now
                    await _flush_text("")
        elif su == "agent_thought_chunk":
            if in_prompt:
                in_tool_burst = False
            content = (params.get("content") or {}).get("text")
            if content:
                pending_delta[0] += content
                now = time.time()
                if now - last_flush[0] >= 0.3:
                    last_flush[0] = now
                    await _flush_text("thinking")
        elif su == "tool_call":
            if in_prompt and not in_tool_burst:
                tool_batches += 1
                in_tool_burst = True
            tc = params.get("toolCallId") or ""
            title = clean_tool_title(params.get("title") or params.get("name") or "")
            kind = params.get("kind") or ""
            raw = params.get("rawInput") or {}
            tool_calls[tc] = {"title": title, "kind": kind, "status": params.get("status", "")}
            detail_lines.append(f"→ [{kind}] {title}({json.dumps(raw, ensure_ascii=False)[:120]})")
            await parent_context.event_bus.emit(
                AgentEvent(
                    type=EventType.SUB_AGENT_TOOL_CALL,
                    data={
                        "sub_agent_id": sub_id,
                        "agent_name": agent_name,
                        "name": f"{kind}:{title}" if kind else title,
                        "arguments": raw if isinstance(raw, dict) else {"input": raw},
                        "id": tc,
                    },
                )
            )
        elif su == "tool_call_update":
            tc = params.get("toolCallId") or ""
            status = str(params.get("status") or "")
            entry = tool_calls.setdefault(
                tc,
                {
                    "title": clean_tool_title(params.get("title") or params.get("name") or ""),
                    "kind": params.get("kind") or "",
                },
            )
            entry["status"] = status
            # Antigravity emits in_progress → pending → in_progress → completed/failed.
            # Only surface terminal states; intermediate ones carry no result yet.
            if status not in ("completed", "failed", "cancelled", "error"):
                return
            if in_prompt:
                in_tool_burst = False
            summary_parts: list[str] = []
            if params.get("rawOutput"):
                summary_parts.append(str(params["rawOutput"]))
            for c in params.get("content") or []:
                if not isinstance(c, dict):
                    continue
                ctype = c.get("type")
                if ctype == "content" and isinstance(c.get("content"), dict) and c["content"].get("text"):
                    summary_parts.append(str(c["content"]["text"]))
                elif ctype == "diff":
                    summary_parts.append(f"diff {c.get('path')}")
                elif ctype == "terminal":
                    summary_parts.append(str(c.get("terminalOutput") or "")[:500])
            summary = "\n".join(p for p in summary_parts if p)
            label = f"[{entry.get('kind')}] {entry.get('title')}".strip(" []") or tc
            detail_lines.append(f"← {label} [{status}]{' ' + summary[:200] if summary else ''}")
            await parent_context.event_bus.emit(
                AgentEvent(
                    type=EventType.SUB_AGENT_TOOL_RESULT,
                    data={
                        "sub_agent_id": sub_id,
                        "agent_name": agent_name,
                        "name": label,
                        "result": summary[:500] if summary else f"({status})",
                        "status": status,
                    },
                )
            )
        elif su == "usage_update":
            # Antigravity flattens {used, size}; the spec nests them under "usage".
            u = params.get("usage") if isinstance(params.get("usage"), dict) else params
            if in_prompt:
                if isinstance(u.get("used"), int):
                    usage["used"] = u["used"]
                    usage_updates += 1
                if isinstance(u.get("size"), int):
                    usage["size"] = u["size"]
        elif su == "plan":
            entries = params.get("entries") or []
            lines = [f"- [{e.get('priority', '')}] {e.get('content', '')}" for e in entries if isinstance(e, dict)]
            if lines:
                detail_lines.append("plan:\n" + "\n".join(lines))
                await parent_context.event_bus.emit(
                    AgentEvent(
                        type=EventType.SUB_AGENT_TEXT_DELTA,
                        data={
                            "sub_agent_id": sub_id,
                            "agent_name": agent_name,
                            "text": "\n".join(lines) + "\n",
                            "role": "thinking",
                        },
                    )
                )

    async def _on_notification(method: str, params: dict[str, Any]) -> None:
        if method == "session/update":
            await _on_update(params)

    async def _confirm_proxy(tool_name: str, args: dict, *extra) -> bool:
        return await parent_context.confirm(tool_name, args)

    async def _on_request(method: str, params: dict[str, Any]) -> Any:
        if method == "session/request_permission":
            return await handle_permission_request(
                params,
                confirm=_confirm_proxy if parent_context.confirm_callback else None,
                origin=origin,
                # getattr: a context without the field must still get an answer, never hang.
                approved=getattr(parent_context, "approved_tools", None),
            )
        # Unknown reverse requests (fs/read_text_file etc.): we advertise no such
        # capability, so answer with an empty result rather than stall the turn.
        return {}

    await parent_context.event_bus.emit(
        AgentEvent(
            type=EventType.SUB_AGENT_START,
            data={
                "sub_agent_id": sub_id,
                "agent_name": agent_name,
                "display_name": display_name,
                "task": task[:200],
                "model": effective_model(cfg, agent_def),
                "session_id": session_id,
                "pipeline_run_id": pipeline_run_id,
                "pipeline_step_id": pipeline_step_id,
                "runtime": "acp",
            },
        )
    )

    delegate_span = None
    try:
        from crabagent.core.observability.spans import start_span

        delegate_span = start_span(parent_context, "agent_delegate", agent_name)
    except Exception:
        logger.debug("ACP: span tracking unavailable", exc_info=True)
    t0 = time.time()
    client: ACPClient | None = None
    try:
        try:
            client = await ACPClient.connect(
                argv,
                cwd,
                on_notification=_on_notification,
                on_request=_on_request,
                env=env,
                client_name=CLIENT_NAME,
                client_version=str(parent_context.metadata.get("crab_version", "")) or "0.0.0",
            )
        except Exception as exc:
            raise RuntimeError(f"Failed to start external agent: {exc}") from exc

        try:
            new_params: dict[str, Any] = {"cwd": cwd, "mcpServers": []}
            new_params.update(_session_meta(agent_def))
            sid_resp = await client.request("session/new", new_params, timeout=SESSION_TIMEOUT)
            agy_session_id = sid_resp.get("sessionId") if isinstance(sid_resp, dict) else None

            actual_model = (
                await _apply_session_options(client, agy_session_id, sid_resp, cfg, agent_def) or actual_model
            )

            history_lines: list[str] = []
            if include_history and parent_context.messages:
                for msg in parent_context.messages[-20:]:
                    role = msg.get("role", "")
                    content = msg.get("content") or ""
                    if isinstance(content, list):
                        content = " ".join(c.get("text", "") for c in content if isinstance(c, dict))
                    if role == "user" and content:
                        history_lines.append(f"User: {content[:500]}")
                    elif role == "assistant" and content:
                        history_lines.append(f"Assistant: {content[:500]}")
            shared_context = ""
            try:
                from crabagent.core.agent.agents import _load_shared_context

                shared_context = await _load_shared_context(session_id, locale=parent_context.locale or "en") or ""
            except Exception:
                shared_context = ""
            prompt_text = build_prompt(agent_def, task, shared_context, history_lines)

            await _flush_text("")
            in_prompt = True
            result = await client.request(
                "session/prompt",
                {
                    "sessionId": agy_session_id,
                    "prompt": [{"type": "text", "text": prompt_text}],
                },
            )
            if isinstance(result, dict):
                stop_reason = result.get("stopReason")
                final_usage = result.get("usage")
                if isinstance(final_usage, dict):
                    usage["details"] = final_usage
            await _flush_text("")
        finally:
            await client.close()

        # agy's ``totalTokens`` is context-window occupancy, not the cost of this call.
        # Record what the call actually consumed, and hand it to the parent's usage
        # pipeline so external agents appear in the stats bar and the usage page.
        _detail = usage.get("details") if isinstance(usage.get("details"), dict) else {}
        _uncached = max(int(_detail.get("inputTokens") or 0), 0)
        _cached = max(int(_detail.get("cachedReadTokens") or 0), 0)
        _completion = max(int(_detail.get("outputTokens") or 0), 0)
        _reasoning = max(int(_detail.get("thoughtTokens") or 0), 0)
        if _detail:
            # ``tokens`` on the end-of-turn event is the agent's context-window
            # occupancy (agy's ``totalTokens``), not the turn's cost. The usage row
            # below carries the full breakdown for the stats bar and usage page.
            _occupancy = _detail.get("totalTokens")
            usage["used"] = (
                int(_occupancy) if isinstance(_occupancy, int) and _occupancy > 0 else _uncached + _cached + _completion
            )
        # else: no final breakdown was sent (older agents) — keep whatever the
        # streamed usage_update reported rather than inventing a number.
        steps = max(usage_updates, tool_batches + (1 if text_parts or not tool_calls else 0), 1)
        if _detail:
            try:
                parent_context.usage_records.append(
                    {
                        "agent_name": agent_name,
                        "model": actual_model or "agy-default",
                        "provider": "antigravity-acp",
                        "iteration": steps,
                        "call_count": steps,
                        "prompt_tokens": _uncached + _cached,
                        "cached_tokens": _cached,
                        "non_cached_tokens": _uncached,
                        "completion_tokens": _completion,
                        "reasoning_tokens": _reasoning,
                    }
                )
            except Exception:
                logger.debug("Could not attach ACP usage record to parent context", exc_info=True)

        elapsed = round(time.time() - t0, 1)
        final_text = "".join(text_parts).strip()
        if not final_text:
            final_text = "(external agent produced no text output)"
        else:
            # Bare image paths → Markdown, so the parent agent can quote them as-is
            # and a bubble renders the picture inline instead of a bare path.
            from crabagent.core.acp.artifacts import inline_local_images

            final_text = inline_local_images(final_text)

        if session_id and final_text and parent_user_id:
            try:
                from crabagent.core.database import shared_memory_put

                await shared_memory_put(session_id, f"findings:{agent_name}", final_text[:2000], author=agent_name)
            except Exception:
                logger.debug("Failed to auto-save shared memory for %s", agent_name)

        if parent_user_id:
            try:
                from crabagent.core.database import task_record_create

                await task_record_create(
                    user_id=parent_user_id,
                    agent_name=agent_name,
                    task_summary=task[:200],
                    success=stop_reason != "cancelled",
                    elapsed=elapsed,
                    tokens=int(usage.get("used") or 0),
                    iterations=steps,
                )
            except Exception:
                logger.debug("Failed to record task for %s", agent_name)

        await parent_context.event_bus.emit(
            AgentEvent(
                type=EventType.SUB_AGENT_END,
                data={
                    "sub_agent_id": sub_id,
                    "agent_name": agent_name,
                    "display_name": display_name,
                    "elapsed": elapsed,
                    "tokens": int(usage.get("used") or 0),
                    "iterations": steps,
                    "result": final_text,
                    "task": task[:200],
                    "model": actual_model,
                    "stop_reason": stop_reason,
                    "runtime": "acp",
                },
            )
        )

        detail_str = final_text + ("\n" + "\n".join(detail_lines) if detail_lines else "")
        sub_content = json.dumps(
            {
                "text": final_text,
                "detail": detail_str,
                "agent_name": agent_name,
                "display_name": display_name,
                "elapsed": elapsed,
                "tokens": int(usage.get("used") or 0),
                "iterations": steps,
                "task": task[:200],
                "model": actual_model,
                "runtime": "acp",
            },
            ensure_ascii=False,
        )
        pending = parent_context.metadata.setdefault("_pending_sub_agent_messages", [])
        pending.append({"role": "sub_agent", "content": sub_content, "name": agent_name})

        if stop_reason == "cancelled":
            raise RuntimeError("External agent turn was cancelled")
        if structured_result:
            from crabagent.core.agent.agents import BackgroundAgentResult

            return BackgroundAgentResult("succeeded", final_text)
        return final_text
    except ACPAuthRequired as exc:
        elapsed = round(time.time() - t0, 1)
        error = (
            "Antigravity is not signed in. Run `agy` once in a terminal (or `agy acp --login`) "
            "to authenticate; CrabAgent never handles Google credentials itself."
        )
        await parent_context.event_bus.emit(
            AgentEvent(
                type=EventType.SUB_AGENT_ERROR,
                data={"sub_agent_id": sub_id, "agent_name": agent_name, "error": error, "runtime": "acp"},
            )
        )
        if structured_result:
            from crabagent.core.agent.agents import BackgroundAgentResult

            return BackgroundAgentResult("failed", f"Error: {error} ({exc.message})")
        raise RuntimeError(error) from exc
    except ACPError as exc:
        elapsed = round(time.time() - t0, 1)
        error = f"External agent error {exc.code}: {exc.message}"
        await parent_context.event_bus.emit(
            AgentEvent(
                type=EventType.SUB_AGENT_ERROR,
                data={"sub_agent_id": sub_id, "agent_name": agent_name, "error": error, "runtime": "acp"},
            )
        )
        if structured_result:
            from crabagent.core.agent.agents import BackgroundAgentResult

            return BackgroundAgentResult("failed", f"Error: {error}")
        raise RuntimeError(error) from exc
    finally:
        if delegate_span is not None:
            try:
                from crabagent.core.observability.spans import end_span

                end_span(delegate_span, runtime="acp", stop_reason=stop_reason)
            except Exception:
                pass


# ── Model catalogue (for list_agents / UI) ─────────────────────────────────

_MODELS_CACHE: dict[str, Any] = {"at": 0.0, "value": None}
MODELS_CACHE_TTL = 600.0


async def list_available_models(command: str = DEFAULT_COMMAND) -> dict[str, Any] | None:
    """Return ``{"models": [...], "thinking_levels": [...]}`` for the account, or ``None``.

    Uses the official ``<command> models`` listing (a local quota query, no prompt
    tokens) and caches it for ``MODELS_CACHE_TTL``. Rows look like
    ``gemini-4-carbon-high\\tGemini 4 Carbon (High)``; we reduce them to bare model
    ids (what ``session/set_config_option`` expects) plus the observed levels.
    """
    import time as _time

    now = _time.time()
    if _MODELS_CACHE["value"] is not None and now - _MODELS_CACHE["at"] < MODELS_CACHE_TTL:
        return _MODELS_CACHE["value"]
    exe = find_executable(command)
    if exe is None:
        return None
    try:
        proc = await asyncio.create_subprocess_exec(
            exe,
            "models",
            stdin=asyncio.subprocess.DEVNULL,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.DEVNULL,
        )
        out, _ = await asyncio.wait_for(proc.communicate(), timeout=30)
    except Exception:
        logger.debug("ACP: %s models failed", command, exc_info=True)
        return None
    if proc.returncode != 0:
        return None
    models: dict[str, str] = {}
    levels: set[str] = set()
    for line in out.decode("utf-8", errors="replace").splitlines():
        parts = line.split("\t", 1)
        if len(parts) != 2 or not parts[0].strip():
            continue
        model_id, label = parts[0].strip(), parts[1].strip()
        bare, level = split_model_spec(model_id)
        models.setdefault(bare, label.rsplit(" (", 1)[0].strip())
        if level:
            levels.add(level)
    level_order = [lv for lv in _THOUGHT_SUFFIXES if lv in levels]
    value = {
        "models": [{"id": mid, "name": name} for mid, name in models.items()],
        "thinking_levels": level_order,
    }
    _MODELS_CACHE.update(at=now, value=value)
    return value


# ── Account quota ──────────────────────────────────────────────────────────────

_USAGE_CACHE: dict[str, dict[str, Any]] = {}
USAGE_CACHE_TTL = 60.0


def parse_usage_output(text: str) -> list[dict[str, Any]]:
    """Parse the TSV printed by ``<command> usage`` into window dicts.

    Rows look like::

        Gemini Models\tWeekly Limit Remaining\t98%\t2026-12-11T02:38:30Z
        Claude and GPT models\tFive Hour Limit Remaining\t100%\t1970-01-01T00:00:00Z

    ``1970-01-01`` means "no reset scheduled" (the window is untouched / not
    applicable for the account); it is surfaced as ``None``.
    """
    windows: list[dict[str, Any]] = []
    for line in text.splitlines():
        parts = [p.strip() for p in line.split("\t")]
        if len(parts) < 3 or not parts[0]:
            continue
        pool, label, pct = parts[0], parts[1], parts[2]
        reset = parts[3] if len(parts) > 3 else ""
        try:
            remaining = int(pct.rstrip("%").strip())
        except ValueError:
            continue
        if label.lower().endswith("used"):
            remaining = 100 - remaining
        kind = "weekly" if "week" in label.lower() else "five_hour" if "hour" in label.lower() else "other"
        windows.append(
            {
                "pool": pool,
                "label": label,
                "kind": kind,
                "remaining_percent": max(0, min(100, remaining)),
                "resets_at": None if reset.startswith("1970-") or not reset else reset,
            }
        )
    return windows


def _account_verification(stderr: str) -> tuple[bool, str | None]:
    """Trust only the verification URL printed by the official CLI, not arbitrary stderr links."""
    heading = "Please verify your account in your browser to continue:"
    if heading not in stderr and "Verify your account to continue." not in stderr:
        return False, None
    match = re.search(rf"(?m)^{re.escape(heading)}[ \t]*\r?\n[ \t]*(https://[^\s]+)[ \t]*\r?$", stderr)
    if match is None:
        return True, None
    url = match[1]
    if not url.isascii() or "\\" in url or len(url) > 8192:
        return True, None
    try:
        link = urlsplit(url)
        if (link.scheme, link.netloc, link.path, link.fragment) != (
            "https",
            "accounts.google.com",
            "/v3/signin/continue",
            "",
        ):
            return True, None
        params = parse_qs(link.query, keep_blank_values=True)
        destinations = params.get("continue", [])
        if destinations != ["https://developers.google.com/gemini-code-assist/auth/auth_success_gemini"]:
            return True, None
    except ValueError:
        return True, None
    return True, url


async def query_account_status(
    command: str = DEFAULT_COMMAND, *, refresh: bool = False, include_verification_url: bool = False
) -> tuple[dict[str, Any] | None, bool, str | None]:
    """Read quota or a verification challenge using the official CLI; never persist the URL."""
    exe = find_executable(command)
    if exe is None:
        return None, False, None
    cache_key = os.path.realpath(exe)
    cached = _USAGE_CACHE.get(cache_key)
    if not refresh and cached is not None and time.time() - cached["fetched_at"] < USAGE_CACHE_TTL:
        return cached, False, None
    try:
        proc = await asyncio.create_subprocess_exec(
            exe,
            "usage",
            stdin=asyncio.subprocess.DEVNULL,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
        )
        try:
            out, err = await asyncio.wait_for(proc.communicate(), timeout=20)
        finally:
            if proc.returncode is None:
                try:
                    proc.kill()
                except ProcessLookupError:
                    pass
                await proc.communicate()
    except (OSError, TimeoutError):
        logger.debug("ACP: %s usage failed", command, exc_info=True)
        return None, False, None
    if proc.returncode != 0:
        _USAGE_CACHE.pop(cache_key, None)
        required, url = _account_verification(err.decode("utf-8", errors="replace"))
        return None, required, url if include_verification_url else None
    value = {"windows": parse_usage_output(out.decode("utf-8", errors="replace")), "fetched_at": time.time()}
    _USAGE_CACHE[cache_key] = value
    return value, False, None


async def query_account_usage(command: str = DEFAULT_COMMAND) -> dict[str, Any] | None:
    """Remaining quota for the CLI's signed-in account, without verification details."""
    usage, _, _ = await query_account_status(command)
    return usage
