"""ReflectMiddleware — auto-extract lessons & user preferences after each run.

Fires on ``on_conversation_end``. Rule-based lessons are extracted synchronously
(near-free). Two LLM calls (lesson + user preference extraction) are dispatched
as a background task via ``asyncio.create_task`` so they never block the UI.

1. One technical lesson (:func:`llm_reflect_lesson`)
2. Up to 3 user preferences (:func:`llm_extract_user_preferences`)

Persisted to ``AgentMemory`` with ``source = "llm"``. Skipped when:
- ``settings.memory_auto_extract`` is False
- :func:`_has_signal` returns ``False`` (no substantive activity detected)
- no user_id in context metadata
- no provider configured
"""

from __future__ import annotations

import asyncio
import logging
import re
from typing import TYPE_CHECKING

from crabagent.core.agent.reflect import (
    classify_task,
    llm_extract_user_preferences,
    llm_reflect_lesson,
    persist_lesson,
    persist_preferences,
    rule_extract_lesson,
)

if TYPE_CHECKING:
    pass

logger = logging.getLogger(__name__)


class ReflectMiddleware:
    name = "reflect"

    async def on_conversation_start(self, context) -> None:  # noqa: ARG002
        return None

    async def before_llm_call(self, context, messages: list[dict]) -> list[dict]:  # noqa: ARG002
        return messages

    async def on_conversation_end(self, context) -> None:
        from crabagent.core.config import settings

        if not getattr(settings, "memory_auto_extract", True):
            return

        user_id = context.metadata.get("user_id", 0)
        if not user_id:
            return

        lesson_signal = _has_signal(context)
        pref_signal = lesson_signal or _has_preference_signal(context.messages)
        if not pref_signal:
            logger.debug("ReflectMiddleware skipped: no signal detected (iter=%d)", context.iteration)
            return

        model = context.metadata.get("_resolved_model") or context.model or ""
        if not model:
            return
        if "/" not in model:
            model = f"openai/{model}"

        provider_name = context.provider_name
        agent_name = context.current_agent or "default"
        session_id = context.metadata.get("session_id", "")
        workspace_path = context.metadata.get("workspace_path") or str(getattr(context, "workspace", "") or "")
        # The task that just finished is the LAST user turn. Using the first
        # one paired an early request with a late answer in long sessions.
        task = _last_user_message(context.messages) or _first_user_message(context.messages)
        if not task:
            return
        task_category = classify_task(task)
        last_assistant_text = _last_assistant_text(context.messages)

        stats = {
            "iterations": context.iteration,
            "max_iterations": context.max_iterations,
            "tokens": context.total_tokens,
            "elapsed": 0.0,
        }
        elapsed_cached = context.metadata.get("_run_elapsed")
        if isinstance(elapsed_cached, (int, float)):
            stats["elapsed"] = float(elapsed_cached)

        # 1. Rule-based lesson (synchronous — no LLM call, near-free)
        if lesson_signal:
            rule_lesson = rule_extract_lesson(
                agent_name=agent_name,
                iterations=context.iteration,
                max_iterations=context.max_iterations,
                task=task,
                result=last_assistant_text,
                task_category=task_category,
            )
            if rule_lesson:
                try:
                    await persist_lesson(
                        user_id=user_id,
                        agent_name=agent_name,
                        lesson=rule_lesson,
                        source_session=session_id,
                        workspace_path=workspace_path,
                    )
                except Exception:
                    logger.debug("Failed to persist rule lesson", exc_info=True)

        # 2+3. LLM lesson + user preferences → fire-and-forget in background
        conversation_text = _format_for_preference_extraction(context.messages)
        asyncio.create_task(
            self._reflect_in_background(
                user_id=user_id,
                agent_name=agent_name,
                session_id=session_id,
                task=task,
                last_assistant_text=last_assistant_text,
                task_category=task_category,
                stats=stats,
                model=model,
                provider_name=provider_name,
                conversation_text=conversation_text,
                workspace_path=workspace_path,
                user_turns=_user_turn_texts(context.messages),
                extract_lesson=lesson_signal,
                extract_prefs=pref_signal,
            )
        )

    async def _reflect_in_background(
        self,
        user_id: int,
        agent_name: str,
        session_id: str,
        task: str,
        last_assistant_text: str,
        task_category: str,
        stats: dict,
        model: str,
        provider_name: str | None,
        conversation_text: str,
        workspace_path: str,
        user_turns: list[str] | None = None,
        *,
        extract_lesson: bool = True,
        extract_prefs: bool = True,
    ):
        """Background task: LLM lesson + preference extraction run concurrently."""

        async def _extract_lesson():
            try:
                # Load existing lessons for this agent to avoid duplicates
                existing_lessons = []
                try:
                    from crabagent.core.database import agent_memory_get_by_agent

                    existing_lessons = await agent_memory_get_by_agent(
                        user_id,
                        agent_name,
                        limit=30,
                        workspace_path=workspace_path,
                    )
                except Exception:
                    pass

                llm_lesson = await llm_reflect_lesson(
                    agent_name=agent_name,
                    task=task,
                    result=last_assistant_text,
                    task_category=task_category,
                    stats=stats,
                    model=model,
                    provider_name=provider_name,
                    existing_lessons=existing_lessons,
                )
                if llm_lesson:
                    await persist_lesson(
                        user_id=user_id,
                        agent_name=agent_name,
                        lesson=llm_lesson,
                        source_session=session_id,
                        workspace_path=workspace_path,
                    )
            except Exception:
                logger.debug("Background lesson extraction failed", exc_info=True)

        async def _extract_prefs():
            try:
                prefs = await llm_extract_user_preferences(
                    conversation_text=conversation_text,
                    model=model,
                    provider_name=provider_name,
                    max_prefs=3,
                    user_turns=user_turns,
                )
                if prefs:
                    saved = await persist_preferences(
                        user_id=user_id,
                        preferences=prefs,
                        source_session=session_id,
                        workspace_path=workspace_path,
                        model=model,
                        provider_name=provider_name,
                    )
                    if saved:
                        logger.info(
                            "ReflectMiddleware persisted %d user preferences for user=%d",
                            saved,
                            user_id,
                        )
            except Exception:
                logger.debug("Background preference extraction failed", exc_info=True)

        tasks = []
        if extract_lesson:
            tasks.append(_extract_lesson())
        if extract_prefs:
            tasks.append(_extract_prefs())
        if tasks:
            await asyncio.gather(*tasks)


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------


def _first_user_message(messages: list[dict]) -> str:
    for msg in messages:
        if msg.get("role") != "user":
            continue
        content = msg.get("content")
        if isinstance(content, str):
            return content
        if isinstance(content, list):
            for block in content:
                if isinstance(block, dict) and block.get("type") == "text":
                    return block.get("text", "")
    return ""


def _last_user_message(messages: list[dict]) -> str:
    for msg in reversed(messages):
        if msg.get("role") != "user":
            continue
        content = msg.get("content")
        if isinstance(content, str) and content.strip():
            return content
        if isinstance(content, list):
            for block in content:
                if isinstance(block, dict) and block.get("type") == "text" and (block.get("text") or "").strip():
                    return block["text"]
    return ""


def _user_turn_texts(messages: list[dict]) -> list[str]:
    """Verbatim user-authored text, used to verify extracted evidence quotes."""
    turns: list[str] = []
    for msg in messages:
        if msg.get("role") != "user":
            continue
        content = msg.get("content")
        if isinstance(content, str) and content.strip():
            turns.append(content)
        elif isinstance(content, list):
            for block in content:
                if isinstance(block, dict) and block.get("type") == "text" and (block.get("text") or "").strip():
                    turns.append(block["text"])
    return turns


def _last_assistant_text(messages: list[dict]) -> str:
    for msg in reversed(messages):
        if msg.get("role") != "assistant":
            continue
        content = msg.get("content")
        if isinstance(content, str) and content.strip():
            return content
    return ""


# ---------------------------------------------------------------------------
# Signal detection — replaces the old ``iteration >= 3`` gate
# ---------------------------------------------------------------------------

_WRITE_TOOLS = frozenset({
    "write", "edit", "delete", "create_tool", "update_tool", "delete_tool",
    "bash",
})

_DELEGATE_TOOLS = frozenset({
    "delegate_task", "delegate_parallel", "run_pipeline", "handoff_to",
})

_READ_TOOLS = frozenset({
    "read", "grep", "glob", "web_search", "web_scrape",
    "browser_navigate",
})

_KEY_WORDS = frozenset({
    "重构", "分析", "设计", "实现", "调试",
    "refactor", "analyze", "design", "implement", "debug",
})


def _count_tool_calls_by_type(messages: list[dict], tool_set: frozenset) -> int:
    """Count how many times tools from *tool_set* were called."""
    count = 0
    for msg in messages:
        if msg.get("role") != "assistant":
            continue
        for tc in (msg.get("tool_calls") or []):
            func = tc.get("function", {})
            if func.get("name") in tool_set:
                count += 1
    return count


_PREFERENCE_SIGNAL_RE = re.compile(
    r"(以后|今后|永远|总是|每次都|不要再|别再|请始终|一律|记住|默认用|偏好|习惯用|喜欢用|讨厌|别用|不要用"
    r"|简洁一点|简洁点|简短一点|简短点|别写太长|不要太长|直接给结论"
    r"|from\s+now\s+on|going\s+forward|please\s+remember|don['’]t\s+use|do\s+not\s+use"
    r"|stop\s+using|\b(always|never|prefer)\b)",
    re.IGNORECASE,
)


def _has_preference_signal(messages: list[dict]) -> bool:
    """Detect explicit user preference/rule cues in chat-only turns.

    Lightweight regex pre-filter so plain Q&A turns where the user states a
    standing rule ("以后回复简洁点") can still trigger preference extraction
    without running technical lesson reflection. Persistence remains gated by
    ``preference_schema.validate`` (verbatim user quote + closed vocabulary).
    """
    user_texts = _user_turn_texts(messages[-10:])
    if not user_texts:
        return False
    combined = "\n".join(user_texts)
    if len(combined.encode("utf-8")) < 12:
        return False
    return bool(_PREFERENCE_SIGNAL_RE.search(combined))


def _has_signal(context) -> bool:
    """Signal-based gate — returns ``True`` if the conversation shows
    enough substance to warrant reflection.

    Checks five dimensions (any one can trigger):
      1. Write/deletion tools called → high-value change
      2. Agent delegation → multi-agent orchestration
      3. Dense read operations (≥3) → deep research
      4. Raw iteration count (≥5) → length-based fallback
      5. First user message contains key action verbs → semantic hint
    """
    messages = context.messages

    write_count = _count_tool_calls_by_type(messages, _WRITE_TOOLS)
    delegate_count = _count_tool_calls_by_type(messages, _DELEGATE_TOOLS)
    read_count = _count_tool_calls_by_type(messages, _READ_TOOLS)

    # 1. Multiple write tools (≥2) → substantial code change
    if write_count >= 2:
        return True

    # 2. Agent delegation → multi-agent orchestration
    if delegate_count >= 1:
        return True

    # 3. Very dense reads (≥6) → deep research session
    if read_count >= 6:
        return True

    # 4. Long sessions only (≥8 iterations)
    if context.iteration >= 8:
        return True

    return False


def _format_for_preference_extraction(messages: list[dict]) -> str:
    """Render the conversation as a compact transcript for preference mining.

    Caps at the last 20 messages and 4000 chars to keep the LLM call cheap.
    Tool calls and tool results are summarised to one-liners.
    """

    lines: list[str] = []
    for msg in messages[-20:]:
        role = msg.get("role", "?")
        content = msg.get("content")
        if isinstance(content, list):
            parts: list[str] = []
            for block in content:
                if isinstance(block, dict) and block.get("type") == "text":
                    parts.append(block.get("text", ""))
            content = " ".join(parts)
        if not isinstance(content, str):
            content = ""
        content = content.strip()
        if not content:
            if msg.get("tool_calls"):
                names = [tc.get("function", {}).get("name", "?") for tc in msg["tool_calls"]]
                content = f"[tool calls: {', '.join(names)}]"
            else:
                continue
        if role == "tool":
            content = f"[tool result] {content[:200]}"
        display = content[:400] if len(content) > 400 else content
        lines.append(f"{role}: {display}")
    text = "\n".join(lines)
    if len(text) > 4000:
        text = text[:4000] + "...[truncated]"
    return text


__all__ = ["ReflectMiddleware", "_has_signal", "_has_preference_signal", "_count_tool_calls_by_type"]
