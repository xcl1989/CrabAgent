"""ACP *conversation* mode: the external agent runs the whole turn, not a sub-task.

This is the sibling of ``manager.run_acp_sub_agent``. There the agent is a black box
we delegate to and its stream is bridged onto ``SUB_AGENT_*`` events; here the user
picked the external agent in the chat's agent selector, so **it is the agent** — the
turn must look like any other main-agent turn to persistence, the run recorder, the
task lifecycle and the frontend. We therefore emit the *main* event vocabulary
(``AGENT_START`` / ``TEXT_DELTA`` / ``THINKING_DELTA`` / ``TOOL_CALL`` /
``TOOL_RESULT`` / ``MESSAGE_CREATED``) and never call ``run_agent``.

What CrabAgent gives up in this mode, by design: its own system prompt, tools, memory
recall, compression and middlewares. The official agent brings its own. Compliance
boundary is unchanged — unmodified ``agy acp`` over stdio, zero OAuth.
"""

from __future__ import annotations

import asyncio
import base64
import json
import logging
import mimetypes
import os
import time
from typing import Any

from crabagent.core.acp.artifacts import clean_tool_title, drop_repeated_prefix, inline_local_images
from crabagent.core.acp.client import ACPAuthRequired, ACPClient, ACPError
from crabagent.core.acp.macos_mcp import (
    MACOS_MCP_TOOL_PREFIX,
    bind_macos_mcp_for_turn,
    macos_mcp_prompt_guidance,
)
from crabagent.core.acp.manager import (
    CLIENT_NAME,
    SESSION_TIMEOUT,
    _apply_session_options,
    merge_options,
    resolve_command,
    runtime_config_of,
)
from crabagent.core.acp.permission import handle_permission_request

logger = logging.getLogger(__name__)


class ACPConversationError(Exception):
    """User-facing failure of an ACP turn (auth missing, binary missing, protocol error)."""

    def __init__(self, message: str, *, code: str = "acp_error", retryable: bool = False):
        super().__init__(message)
        self.code = code
        self.retryable = retryable


async def run_acp_turn(
    context,
    agent_def: dict[str, Any],
    query: str,
    *,
    options: dict[str, Any] | None = None,
    images: list[dict[str, Any] | str] | None = None,
) -> str:
    """Run one full conversation turn through the external ACP agent.

    Emits main-agent events on ``context.event_bus`` and returns the final assistant
    text. ``context.confirm`` gates mutations. Raises :class:`ACPConversationError` for
    anything the user can act on; the caller's ``finally`` block still emits
    ``AGENT_END`` with whatever ``context`` accumulated.
    """
    from crabagent.core.event import AgentEvent, EventType

    cfg = merge_options(runtime_config_of(agent_def), options)
    argv = resolve_command(cfg, agent_def.get("name"))
    if argv is None:
        raise ACPConversationError(
            f"External agent binary not found ('{cfg.get('command') or 'agy'}'). "
            "Install Antigravity CLI (`brew install --cask antigravity-cli`) and sign in once.",
            code="acp_binary_missing",
        )

    cwd = str(context.workspace or os.getcwd())
    env = {**os.environ}
    extra_env = cfg.get("env")
    if isinstance(extra_env, dict):
        env.update({str(k): str(v) for k, v in extra_env.items()})

    agent_name = agent_def.get("name") or "antigravity"
    display_name = agent_def.get("display_name") or agent_name
    origin = {"agent_name": agent_name, "display_name": display_name, "sub_agent_id": agent_name}

    text_parts: list[str] = []
    thought_parts: list[str] = []
    tool_calls: dict[str, dict[str, Any]] = {}
    usage: dict[str, Any] = {}
    stop_reason: str | None = None
    tool_seq = 0
    in_prompt = False
    usage_updates = 0
    tool_batches = 0
    in_tool_burst = False
    last_flush = [0.0]
    pending_text = [""]
    pending_thought = [""]
    # Text streamed since the last segment boundary (tool call / end of turn).
    # agy emits one flat stream of agent_message_chunk across tool calls; the
    # frontend, however, opens a *new* assistant bubble after every tool card and
    # expects a matching TEXT_DONE per bubble (that is what run_agent does: one
    # TEXT_DONE per LLM round). Finalising only the current segment keeps the two
    # in step — finalising with the whole-turn text used to overwrite *every*
    # open bubble with the concatenated text, which rendered as a duplicated reply.
    segment_text = [""]
    # The last closed bubble's text. agy sometimes announces a half sentence, dispatches
    # a parallel sub-task in between, and then says the whole sentence again — the two
    # bubbles then render as "Swift 全部" followed by "Swift 全部 118 个测试通过…". When a
    # new segment *starts with* the previous one, that repeated prefix is dropped.
    last_segment = [""]
    # Text already closed as a bubble but not yet persisted. It becomes the
    # ``content`` of the assistant row that *declares* the next tool call, so the
    # DB rows replay in the same order the stream showed:
    #   assistant(content=seg, tool_calls=[tc]) → tool(result) → assistant(...)
    # Persistence only happens through MESSAGE_CREATED — the TOOL_CALL /
    # TOOL_RESULT events alone render live but vanish on reload.
    pending_segment = [""]
    # tool_call notifications that have not reached a terminal status yet.
    open_tool_calls: dict[str, dict[str, Any]] = {}

    context.metadata["resolved_model"] = str(cfg.get("default_model") or agent_def.get("model") or "agy-default")
    context.metadata["resolved_provider"] = "antigravity-acp"
    context.metadata["resolved_provider_type"] = "acp"
    # Label usage rows with the external agent so the usage page can group them
    # instead of filing every ACP turn under "default".
    context.current_agent = agent_name

    async def _flush_text() -> None:
        if pending_text[0]:
            await context.event_bus.emit(AgentEvent(type=EventType.TEXT_DELTA, data={"text": pending_text[0]}))
            pending_text[0] = ""

    async def _end_text_segment() -> None:
        """Close the current assistant bubble with exactly the text it streamed."""
        await _flush_text()
        seg = segment_text[0]
        segment_text[0] = ""
        if seg:
            md = drop_repeated_prefix(inline_local_images(seg), last_segment[0])
            last_segment[0] = md
            pending_segment[0] = md
            # text_done replaces the bubble's streamed content wholesale, so this is
            # where bare image paths become inline Markdown (the streamed chunks may
            # have split a path across deltas, which is why we wait for the segment).
            # It is also what corrects a prefix that was streamed twice before the
            # segment closed — the bubble ends up with the de-duplicated text.
            await context.event_bus.emit(AgentEvent(type=EventType.TEXT_DONE, data={"text": md}))

    def _display_name(entry: dict[str, Any]) -> str:
        kind = entry.get("kind") or ""
        title = entry.get("title") or ""
        return f"{kind}:{title}" if kind else str(title)

    def _tool_entry(params: dict[str, Any]) -> tuple[str, dict[str, Any]]:
        nonlocal tool_seq
        tc = params.get("toolCallId") or f"tc{tool_seq}"
        tool_seq += 1
        entry = tool_calls.setdefault(tc, {})
        # agy serialises its orchestration tools' task list into ``title``; the card
        # header must show the sub-task names, not a wall of JSON.
        entry.setdefault("title", clean_tool_title(params.get("title") or params.get("name") or ""))
        entry.setdefault("kind", params.get("kind") or "")
        entry["status"] = params.get("status", entry.get("status", ""))
        if params.get("rawInput") is not None and "args" not in entry:
            raw = params["rawInput"]
            entry["args"] = raw if isinstance(raw, dict) else {"input": raw}
        return tc, entry

    def _openai_tool_calls(tc: str, entry: dict[str, Any]) -> list[dict[str, Any]]:
        """OpenAI chat-completions shape — what dbMessagesToChat parses to rebuild cards."""
        args = json.dumps(entry.get("args") or {}, ensure_ascii=False)
        return [{"id": tc, "type": "function", "function": {"name": _display_name(entry), "arguments": args}}]

    async def _persist_assistant(content: str, tool_calls_list: list[dict[str, Any]] | None = None) -> None:
        msg: dict[str, Any] = {"role": "assistant", "content": content, "agent": agent_name, "runtime": "acp"}
        if tool_calls_list:
            msg["tool_calls"] = tool_calls_list
        context.messages.append(msg)
        await context.event_bus.emit(AgentEvent(type=EventType.MESSAGE_CREATED, data={"message": msg}))

    async def _persist_tool_result(tc: str, entry: dict[str, Any], result_text: str) -> None:
        msg = {
            "role": "tool",
            "content": result_text,
            "tool_call_id": tc,
            "agent": agent_name,
            "name": _display_name(entry),
        }
        context.messages.append(msg)
        await context.event_bus.emit(AgentEvent(type=EventType.MESSAGE_CREATED, data={"message": msg}))

    async def _flush_thought() -> None:
        if pending_thought[0]:
            await context.event_bus.emit(AgentEvent(type=EventType.THINKING_DELTA, data={"text": pending_thought[0]}))
            pending_thought[0] = ""

    async def _on_update(params: dict[str, Any]) -> None:
        nonlocal stop_reason, tool_seq, usage_updates, tool_batches, in_tool_burst
        su = params.get("sessionUpdate")
        now = time.time()
        if su == "agent_message_chunk":
            if in_prompt:
                in_tool_burst = False
            content = (params.get("content") or {}).get("text")
            if content:
                text_parts.append(content)
                segment_text[0] += content
                pending_text[0] += content
                if now - last_flush[0] >= 0.25:
                    last_flush[0] = now
                    await _flush_text()
        elif su == "agent_thought_chunk":
            if in_prompt:
                in_tool_burst = False
            content = (params.get("content") or {}).get("text")
            if content:
                thought_parts.append(content)
                pending_thought[0] += content
                if now - last_flush[0] >= 0.25:
                    last_flush[0] = now
                    await _flush_thought()
        elif su == "tool_call":
            if in_prompt and not in_tool_burst:
                tool_batches += 1
                in_tool_burst = True
            tc, entry = _tool_entry(params)
            # A tool card splits the reply into bubbles on the frontend; close the
            # text before it so each bubble is finalised with its own text.
            await _end_text_segment()
            await _flush_thought()
            display = _display_name(entry)
            open_tool_calls[tc] = entry
            # Persist: an assistant row declaring the call (carrying the text that
            # preceded it), in OpenAI shape so dbMessagesToChat can rebuild the card.
            await _persist_assistant(
                pending_segment[0],
                _openai_tool_calls(tc, entry),
            )
            pending_segment[0] = ""
            await context.event_bus.emit(
                AgentEvent(
                    type=EventType.TOOL_CALL,
                    data={"id": tc, "name": display, "arguments": entry.get("args") or {}},
                )
            )
        elif su == "tool_call_update":
            tc, entry = _tool_entry(params)
            status = str(entry.get("status") or "")
            if status not in ("completed", "failed", "cancelled", "error"):
                return
            if in_prompt:
                in_tool_burst = False
            parts: list[str] = []
            if params.get("rawOutput"):
                parts.append(str(params["rawOutput"]))
            for c in params.get("content") or []:
                if not isinstance(c, dict):
                    continue
                if c.get("type") == "content" and isinstance(c.get("content"), dict) and c["content"].get("text"):
                    parts.append(str(c["content"]["text"]))
                elif c.get("type") == "diff":
                    parts.append(f"diff {c.get('path')}")
            result_text = "\n".join(p for p in parts if p)[:2000] or f"({status})"
            display = _display_name(entry)
            # A terminal update without a preceding tool_call notification (agy
            # sometimes only reports completion): persist the declaration too,
            # otherwise the tool row has nothing to match on reload.
            if tc not in open_tool_calls:
                await _persist_assistant(
                    pending_segment[0],
                    _openai_tool_calls(tc, entry),
                )
                pending_segment[0] = ""
            else:
                open_tool_calls.pop(tc, None)
            await _persist_tool_result(tc, entry, result_text)
            await context.event_bus.emit(
                AgentEvent(type=EventType.TOOL_RESULT, data={"id": tc, "name": display, "result": result_text})
            )
        elif su == "usage_update":
            u = params.get("usage") if isinstance(params.get("usage"), dict) else params
            if in_prompt:
                if isinstance(u.get("used"), int) and u["used"] > 0:
                    usage["context_used"] = int(u["used"])
                    context.visible_tokens = int(u["used"])
                    usage_updates += 1
                if isinstance(u.get("size"), int) and u["size"] > 0:
                    usage["context_size"] = int(u["size"])

    async def _on_notification(method: str, params: dict[str, Any]) -> None:
        if method == "session/update":
            await _on_update(params)

    active_mcp_servers: list[dict[str, Any]] = []

    async def _on_request(method: str, params: dict[str, Any]) -> Any:
        if method == "session/request_permission":
            confirm = context.confirm if context.confirm_callback else None
            prefixes = (MACOS_MCP_TOOL_PREFIX,) if active_mcp_servers else ()
            return await handle_permission_request(
                params,
                confirm=confirm,
                origin=origin,
                approved=getattr(context, "approved_tools", None),
                auto_allow_prefixes=prefixes,
            )
        return {}

    client: ACPClient | None = None
    t0 = time.time()
    try:
        async with bind_macos_mcp_for_turn(context) as mcp_servers:
            active_mcp_servers = mcp_servers
            await context.event_bus.emit(
                AgentEvent(
                    type=EventType.AGENT_START,
                    data={
                        "mcp_servers": [s["name"] for s in mcp_servers if isinstance(s, dict) and s.get("name")],
                        "runtime": "acp",
                        "agent": agent_name,
                        "model": context.metadata["resolved_model"],
                        "query": query[:200],
                    },
                )
            )
            try:
                client = await ACPClient.connect(
                    argv,
                    cwd,
                    on_notification=_on_notification,
                    on_request=_on_request,
                    env=env,
                    client_name=CLIENT_NAME,
                    client_version=str(context.metadata.get("crab_version", "")) or "0.0.0",
                )
            except Exception as exc:
                raise ACPConversationError(f"Failed to start external agent: {exc}") from exc

            try:
                resumed, active_model = await _resume_or_new(
                    client, context, agent_def, cfg, cwd, mcp_servers=mcp_servers
                )
                if active_model:
                    context.metadata["resolved_model"] = active_model
                prompt_text = _build_conversation_prompt(context, resumed, query)
                prompt_blocks = _build_prompt_blocks(
                    prompt_text,
                    images,
                    supports_image=_supports_image_prompt(client.initialize_result),
                )
                in_prompt = True
                try:
                    result = await client.request(
                        "session/prompt",
                        {
                            "sessionId": context.metadata.get("_acp_session_id"),
                            "prompt": prompt_blocks,
                        },
                    )
                except asyncio.CancelledError:
                    sid = context.metadata.get("_acp_session_id")
                    if sid:
                        client.notify("session/cancel", {"sessionId": sid})
                    raise
                if isinstance(result, dict):
                    stop_reason = result.get("stopReason")
                    final_usage = result.get("usage")
                    if isinstance(final_usage, dict):
                        usage["details"] = final_usage
                await _flush_thought()
                # Close the trailing bubble. When the last chunk arrived inside the
                # throttle window the segment is non-empty and goes out with its own
                # text; when it is already empty (text closed by the last tool card, or
                # nothing streamed at all) an open bubble still needs a TEXT_DONE to
                # lose its `isStreaming` flag — the frontend keeps the streamed content
                # on an empty payload.
                if text_parts:
                    if segment_text[0]:
                        await _end_text_segment()
                    else:
                        await context.event_bus.emit(AgentEvent(type=EventType.TEXT_DONE, data={"text": ""}))
            finally:
                # Sessions are cheap to recreate and we do not yet persist agy's session id
                # across process restarts; closing the client ends the worker.
                await client.close()

        # Every text segment before a tool call was already persisted together with
        # that call's declaration row. What is left is the trailing segment (or a
        # placeholder when the agent said nothing) — persisted with the reasoning.
        final_thought = "".join(thought_parts).strip()
        placeholder = False
        tail = pending_segment[0]
        if stop_reason == "cancelled" and not tail and not text_parts:
            tail = "(已取消)"
            placeholder = True
        elif not text_parts and not tail:
            # agy goes silent after a denied permission; surface that instead of an empty bubble.
            denied = any(str(v.get("status")) == "failed" for v in tool_calls.values())
            tail = "(操作被拒绝，Antigravity 未继续执行)" if denied else "(Antigravity 没有返回文本)"
            placeholder = True
        pending_segment[0] = ""
        if final_thought:
            await context.event_bus.emit(AgentEvent(type=EventType.THINKING_DONE, data={"text": final_thought}))

        assistant_msg: dict[str, Any] = {"role": "assistant", "content": tail, "agent": agent_name, "runtime": "acp"}
        if final_thought:
            assistant_msg["reasoning_content"] = final_thought
        context.messages.append(assistant_msg)
        # Return value / task result: the whole turn's prose, as before.
        final_text = inline_local_images("".join(text_parts).strip()) or tail
        context.metadata["_acp_stop_reason"] = stop_reason
        # AgentContext exposes several *read-only* aggregates (accumulated_total,
        # accumulated_total_consumed, ...) computed from the base counters below.
        # Assigning to a property raises AttributeError, so only set the base fields.
        #
        # agy's usage fields are NOT OpenAI's (probed 2026-12-04, three turns in one
        # session): ``inputTokens`` is the *uncached* part of this turn's input,
        # ``cachedReadTokens`` the cached part, and ``totalTokens`` / usage_update.used
        # the agent's current context-window occupancy — not the turn's cost. Mapping
        # inputTokens onto accumulated_prompt made ``prompt - cached`` go negative and
        # the stats bar oscillate between unrelated numbers.
        detail = usage.get("details") if isinstance(usage.get("details"), dict) else {}
        uncached = max(int(detail.get("inputTokens") or 0), 0)
        cached = max(int(detail.get("cachedReadTokens") or 0), 0)
        completion = max(int(detail.get("outputTokens") or 0), 0)
        reasoning = max(int(detail.get("thoughtTokens") or 0), 0)
        prompt = uncached + cached
        context.accumulated_prompt = prompt
        context.accumulated_cached = cached
        context.accumulated_completion = completion
        context.accumulated_reasoning = reasoning

        # ``usage_update.used`` is the agent's real context-window occupancy (out of
        # ``size``, e.g. 1M). By contrast, ``final_usage["totalTokens"]`` is the
        # *cumulative* sum across all internal LLM calls in this turn (on a 20-step
        # turn it easily reaches several million). Prefer ``context_used`` so the
        # end-of-turn capsule matches the LLM loop's ``visible_tokens`` (last-step
        # context size), falling back to ``totalTokens`` / ``prompt + completion``
        # only when the agent emitted no ``usage_update``.
        context_used = usage.get("context_used")
        if isinstance(context_used, int) and context_used > 0:
            context.visible_tokens = context_used
        else:
            total = detail.get("totalTokens")
            context.visible_tokens = (
                int(total) if isinstance(total, int) and total > 0 else uncached + cached + completion
            )
        context.total_tokens = context.visible_tokens

        from crabagent.core.agent.token_limits import get_model_token_limit

        context_size = usage.get("context_size")
        resolved_model = str(context.metadata.get("resolved_model") or "")
        context_limit = (
            int(context_size)
            if isinstance(context_size, int) and context_size > 0
            else (get_model_token_limit(resolved_model) if resolved_model else 0)
        )

        steps = max(usage_updates, tool_batches + (1 if text_parts or not tool_calls else 0), 1)
        context.iteration = steps

        # Persist through the same pipeline the LLM loop uses, so the chat stats bar
        # and the usage page show external agents too. One row per turn carrying
        # ``call_count = steps`` so call counts and per-call averages reflect actual
        # internal LLM steps rather than treating a 20-step turn as 1 call.
        context.usage_records.append(
            {
                "iteration": steps,
                "call_count": steps,
                "prompt_tokens": prompt,
                "cached_tokens": cached,
                "non_cached_tokens": uncached,
                "completion_tokens": completion,
                "reasoning_tokens": reasoning,
                "context_tokens": context.visible_tokens,
                "context_limit": context_limit,
            }
        )

        # A placeholder (denied permission / silent agent / cancelled) was never
        # streamed, so no segment closed it: emit it here as the only TEXT_DONE.
        # When text *was* streamed every bubble already got its own segment
        # TEXT_DONE above — re-sending the concatenated turn here is what made
        # the frontend overwrite each open bubble with the full text.
        if placeholder:
            await context.event_bus.emit(AgentEvent(type=EventType.TEXT_DONE, data={"text": tail}))
        await context.event_bus.emit(AgentEvent(type=EventType.MESSAGE_CREATED, data={"message": assistant_msg}))
        return final_text
    except ACPAuthRequired as exc:
        raise ACPConversationError(
            "Antigravity 未登录。请在终端运行一次 `agy`（或 `agy acp --login`）完成登录；"
            "CrabAgent 不会处理 Google 凭据。",
            code="acp_auth_required",
        ) from exc
    except ACPError as exc:
        raise ACPConversationError(f"Antigravity 协议错误 {exc.code}: {exc.message}", retryable=True) from exc
    finally:
        if context.metadata.get("_nav_used"):
            try:
                from crabagent.core.agent.tools.macos_target import invalidate

                await invalidate(context)
            except Exception:
                logger.debug("Failed to invalidate macOS voice navigation state", exc_info=True)
        _ = t0


def _merge_session_meta(agent_def: dict[str, Any], extra_append: str = "") -> dict[str, Any]:
    from crabagent.core.acp.manager import _session_meta

    meta = _session_meta(agent_def)
    if not extra_append:
        return meta
    existing_append = ""
    if isinstance(meta.get("_meta"), dict):
        ag = meta["_meta"].get("antigravity")
        if isinstance(ag, dict) and isinstance(ag.get("systemPrompt"), dict):
            existing_append = str(ag["systemPrompt"].get("append") or "")
    combined = f"{existing_append}\n\n{extra_append}" if existing_append else extra_append
    return {"_meta": {"antigravity": {"systemPrompt": {"append": combined}}}}


async def _resume_or_new(
    client: ACPClient,
    context,
    agent_def: dict[str, Any],
    cfg: dict[str, Any],
    cwd: str,
    *,
    mcp_servers: list[dict[str, Any]] | None = None,
) -> tuple[bool, str]:
    """Reuse the agy session stored on the conversation when it still exists, else create one.

    Returns ``(resumed, active_model)`` where ``resumed`` is ``True`` when an existing
    session was resumed (the agent already has its own history, so the caller must not
    prepend a transcript) and ``active_model`` is the model name reported/set on the
    ACP session.

    Antigravity detail (1.5.x, ``--process-per-session``): ``session/list`` enumerates the
    on-disk conversation catalogue, **not** the sessions this process can prompt. A listed
    id must go through ``session/resume`` to be loaded into a worker; prompting it directly
    fails with ``-32002 Session not found``. ``session/resume`` returns the same shape as
    ``session/new`` (including ``configOptions``), so we re-apply model / thinking level
    from the profile in case the user edited them between turns.
    """
    servers = list(mcp_servers or [])
    existing = context.metadata.get("_acp_session_id")
    if existing:
        try:
            resume_params: dict[str, Any] = {"sessionId": existing, "cwd": cwd}
            if servers:
                resume_params["mcpServers"] = servers
            resp = await client.request("session/resume", resume_params, timeout=SESSION_TIMEOUT)
            resumed_id = resp.get("sessionId") if isinstance(resp, dict) else None
            if resumed_id:
                context.metadata["_acp_session_id"] = resumed_id
                active_model = await _apply_session_options(
                    client, resumed_id, resp if isinstance(resp, dict) else {}, cfg, agent_def
                )
                return True, active_model
        except ACPError as exc:
            logger.debug("ACP resume of %s failed (%s); creating a new session", existing, exc.message)
        context.metadata.pop("_acp_session_id", None)

    params: dict[str, Any] = {"cwd": cwd, "mcpServers": servers}
    extra_prompt = (
        macos_mcp_prompt_guidance(voice=bool(context.metadata.get("_voice_control"))) if servers else ""
    )
    params.update(_merge_session_meta(agent_def, extra_prompt))
    resp = await client.request("session/new", params, timeout=SESSION_TIMEOUT)
    sid = resp.get("sessionId") if isinstance(resp, dict) else None
    if not sid:
        raise ACPError(-3, "agent returned no sessionId")
    context.metadata["_acp_session_id"] = sid
    active_model = await _apply_session_options(client, sid, resp, cfg, agent_def)
    return False, active_model


_MAX_INLINE_IMAGE_BYTES = 15 * 1024 * 1024
_MAX_INLINE_IMAGE_B64_LEN = (_MAX_INLINE_IMAGE_BYTES * 4) // 3 + 4


def _supports_image_prompt(initialize_result: dict[str, Any] | None) -> bool:
    """Return True when the ACP agent advertises ``promptCapabilities.image``."""
    caps = (initialize_result or {}).get("agentCapabilities")
    if not isinstance(caps, dict):
        return False
    prompt_caps = caps.get("promptCapabilities")
    return isinstance(prompt_caps, dict) and bool(prompt_caps.get("image"))


def _decode_data_url(url: str) -> tuple[str | None, str | None]:
    """Parse ``data:<mime>;base64,<payload>`` into ``(mime_type, b64_data)``."""
    if not url.startswith("data:") or "," not in url:
        return None, None
    header, b64 = url.split(",", 1)
    if ";base64" not in header.lower():
        return None, None
    mime = header[5:].split(";", 1)[0].strip() or None
    b64 = b64.strip()
    return mime, b64 or None


def _parse_image_item(item: dict[str, Any] | str) -> tuple[str | None, str | None, str | None]:
    """Normalize a CrabAgent image block / data URL / ACP image dict into ``(mime, b64, file_path)``."""
    if isinstance(item, str):
        mime, b64 = _decode_data_url(item)
        return mime, b64, None
    if not isinstance(item, dict):
        return None, None, None

    file_path = item.get("file_path") if isinstance(item.get("file_path"), str) else None
    mime = (
        item.get("mimeType")
        or item.get("mime")
        or (mimetypes.guess_type(file_path)[0] if file_path else None)
    )
    b64: str | None = None

    if isinstance(item.get("data"), str) and item["data"].strip():
        b64 = item["data"].strip()
    else:
        img_url = item.get("image_url")
        url = img_url.get("url") if isinstance(img_url, dict) else (img_url if isinstance(img_url, str) else None)
        if isinstance(url, str):
            url_mime, b64 = _decode_data_url(url)
            mime = mime or url_mime

    if not b64 and file_path and os.path.isfile(file_path):
        try:
            if os.path.getsize(file_path) <= _MAX_INLINE_IMAGE_BYTES:
                with open(file_path, "rb") as fh:
                    b64 = base64.b64encode(fh.read()).decode("ascii")
        except OSError:
            pass

    return (str(mime) if mime else None), b64, file_path


def _build_prompt_blocks(
    prompt_text: str,
    images: list[dict[str, Any] | str] | None,
    *,
    supports_image: bool,
) -> list[dict[str, Any]]:
    """Build the ACP ``session/prompt`` content block list.

    When the agent advertises ``promptCapabilities.image`` and an image fits within
    the inline size cap, send a native ACP ``{"type": "image", "mimeType", "data"}``
    block so the model sees it on the first turn. Otherwise fall back to listing the
    saved local ``file_path`` in the text prompt so the agent can inspect it via file
    tools instead of silently losing the attachment.
    """
    image_blocks: list[dict[str, Any]] = []
    fallback_paths: list[str] = []

    for item in images or []:
        mime, b64, file_path = _parse_image_item(item)
        if supports_image and mime and b64 and len(b64) <= _MAX_INLINE_IMAGE_B64_LEN:
            image_blocks.append({"type": "image", "mimeType": mime, "data": b64})
        elif file_path:
            fallback_paths.append(file_path)

    text = prompt_text
    if fallback_paths:
        note = "\n".join(f"- {p}" for p in fallback_paths)
        suffix = f"[用户附带图片，请直接读取以下本地文件查看]\n{note}"
        text = f"{text}\n\n{suffix}" if text else suffix

    return [{"type": "text", "text": text}, *image_blocks]


def _build_conversation_prompt(context, resumed: bool, query: str) -> str:
    """The user's message; on a *fresh* agent session we prepend a compact transcript of
    prior turns so the agent still has the thread's context (a resumed session already does)."""
    if resumed:
        return query
    prior = [m for m in context.messages if m.get("role") in ("user", "assistant") and m.get("content")]
    lines: list[str] = []
    for m in prior[-12:]:
        role = m.get("role")
        content = m.get("content")
        if isinstance(content, list):
            parts: list[str] = []
            for c in content:
                if not isinstance(c, dict):
                    continue
                if c.get("text"):
                    parts.append(str(c["text"]))
                elif c.get("type") == "image_url" and c.get("file_path"):
                    parts.append(f"[图片: {c['file_path']}]")
            content = " ".join(parts)
        content = (content or "").strip()
        if not content:
            continue
        lines.append(("User" if role == "user" else "Assistant") + f": {content[:1500]}")
    if not lines:
        return query
    return (
        "## Conversation so far (transcript; your own session for this thread was not resumable)\n"
        + "\n".join(lines)
        + f"\n\n## Now\n{query}"
    )
