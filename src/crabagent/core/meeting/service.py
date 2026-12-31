"""Meeting domain logic: provider-safe LLM synthesis, transcript import, and export."""

from __future__ import annotations

import datetime
import json
import logging
import re
import uuid
from pathlib import Path
from typing import Any

logger = logging.getLogger(__name__)

MEETING_TEMPLATES: dict[str, str] = {
    "general": "通用会议纪要：聚焦核心议题、明确决策、可执行行动项与待确认风险。",
    "weekly": "周会同步：突出本周进展、下周计划、阻塞项与跨团队协作事项。",
    "review": "需求/方案评审：突出评审结论、采纳方案、被否决项及理由、遗留技术/产品问题。",
    "one_on_one": "1v1 沟通：突出目标进展、反馈与诉求、后续支持与个人行动项。",
    "retro": "复盘会议：突出亮点（Keep）、问题（Problem）、根因分析与改进举措（Try）。",
}

ALLOWED_AUDIO_EXTENSIONS = {".wav", ".m4a", ".mp3", ".webm", ".ogg", ".flac"}


def meetings_audio_root() -> Path:
    """Base directory for retained meeting audio recordings."""
    root = Path.home() / ".crabagent" / "meetings"
    root.mkdir(parents=True, exist_ok=True)
    return root


def safe_meeting_audio_path(meeting_id: str, candidate: str) -> Path | None:
    """Validate that an audio path belongs strictly to this meeting under ~/.crabagent/meetings."""
    if not candidate or not re.fullmatch(r"[a-f0-9]{16,32}", meeting_id or ""):
        return None
    try:
        base = (meetings_audio_root() / meeting_id).resolve()
        target = Path(candidate).expanduser().resolve()
        if not target.is_relative_to(base):
            return None
        if target.suffix.lower() not in ALLOWED_AUDIO_EXTENSIONS:
            return None
        return target
    except Exception:
        return None


def _strip_json_fences(raw: str) -> str:
    cleaned = (raw or "").strip()
    if cleaned.startswith("```"):
        cleaned = re.sub(r"^```[a-zA-Z0-9_-]*\s*", "", cleaned)
        cleaned = re.sub(r"\s*```$", "", cleaned).strip()
    start = cleaned.find("{")
    if start < 0:
        return cleaned
    end = cleaned.rfind("}")
    if end > start:
        return cleaned[start : end + 1]
    return cleaned[start:]


def _repair_json_text(text: str) -> str:
    """Repair common LLM JSON glitches: unescaped inner quotes, raw newlines, trailing commas, truncation."""
    n = len(text)
    out: list[str] = []
    stack: list[str] = []  # tracks '{' and '['
    in_str = False
    i = 0

    def _next_non_ws(pos: int) -> tuple[int, str]:
        while pos < n and text[pos] in " \t\r\n":
            pos += 1
        return (pos, text[pos]) if pos < n else (n, "")

    while i < n:
        ch = text[i]
        if not in_str:
            if ch == '"':
                in_str = True
                out.append(ch)
            elif ch in "{[":
                stack.append(ch)
                out.append(ch)
            elif ch in "}]":
                if stack and ((ch == "}" and stack[-1] == "{") or (ch == "]" and stack[-1] == "[")):
                    stack.pop()
                out.append(ch)
            else:
                out.append(ch)
            i += 1
            continue

        # Inside a JSON string
        if ch == "\\":
            if i + 1 < n:
                nxt = text[i + 1]
                if nxt in '"\\/bfnrtu':
                    out.append(ch)
                    out.append(nxt)
                    i += 2
                    continue
                # Invalid escape sequence -> escape the backslash
                out.append("\\\\")
                i += 1
                continue
            out.append("\\\\")
            i += 1
            continue

        if ch == "\n":
            out.append("\\n")
            i += 1
            continue
        if ch == "\r":
            out.append("\\r")
            i += 1
            continue
        if ch == "\t":
            out.append("\\t")
            i += 1
            continue

        if ch == '"':
            j, nxt = _next_non_ws(i + 1)
            is_closing = False
            if nxt in ("", "}", "]"):
                is_closing = True
            elif nxt == ":":
                # Closing a key inside an object
                is_closing = bool(stack and stack[-1] == "{")
            elif nxt == ",":
                # Closing a value only if what follows ',' starts a valid next JSON token
                _, after_comma = _next_non_ws(j + 1)
                if stack and stack[-1] == "{":
                    is_closing = after_comma in ('"', "}", "")
                elif stack and stack[-1] == "[":
                    is_closing = after_comma in ('"', "{", "[", "]", "-", "t", "f", "n", "") or after_comma.isdigit()
                else:
                    is_closing = True

            if is_closing:
                in_str = False
                out.append('"')
            else:
                out.append('\\"')
            i += 1
            continue

        out.append(ch)
        i += 1

    if in_str:
        out.append('"')

    repaired = "".join(out)
    # Remove trailing commas before closing brackets/braces or end of truncated input
    repaired = re.sub(r",\s*([}\]])", r"\1", repaired)
    repaired = re.sub(r",\s*$", "", repaired)

    # Close any unclosed brackets/braces from max_tokens truncation
    while stack:
        top = stack.pop()
        repaired += "}" if top == "{" else "]"
    repaired = re.sub(r",\s*([}\]])", r"\1", repaired)
    return repaired


def _extract_json_block(raw: str) -> dict[str, Any]:
    cleaned = _strip_json_fences(raw)
    if not cleaned:
        return {}
    try:
        data = json.loads(cleaned)
        return data if isinstance(data, dict) else {}
    except json.JSONDecodeError:
        pass

    repaired = _repair_json_text(cleaned)
    data = json.loads(repaired)
    return data if isinstance(data, dict) else {}


def _looks_like_minutes_json(text: str) -> bool:
    s = (text or "").strip()
    if not s:
        return False
    if s.startswith("```"):
        s = _strip_json_fences(s)
    return s.startswith("{") and '"summary"' in s and any(
        k in s for k in ('"decisions"', '"action_items"', '"open_questions"', '"highlights"')
    )


def repair_minutes_dict(minutes: dict[str, Any] | None) -> dict[str, Any]:
    """Auto-recover minutes whose `summary` accidentally holds a raw/broken JSON blob."""
    if not isinstance(minutes, dict):
        return {}
    summary = minutes.get("summary")
    if (
        isinstance(summary, str)
        and _looks_like_minutes_json(summary)
        and not minutes.get("decisions")
        and not minutes.get("action_items")
    ):
        try:
            recovered = _extract_json_block(summary)
            if recovered and isinstance(recovered.get("summary"), str):
                normalized = normalize_minutes(recovered, existing=minutes)
                if minutes.get("updated_at"):
                    normalized["updated_at"] = minutes["updated_at"]
                return normalized
        except Exception:
            pass
    return minutes


async def call_meeting_llm(
    messages: list[dict[str, str]],
    *,
    provider_name: str | None = None,
    model_name: str | None = None,
    session_id: str | None = None,
    max_tokens: int = 3500,
    temperature: float = 0.2,
) -> str:
    """Call configured LLM following CrabAgent's provider routing rules (incl. chatgpt OAuth)."""
    import litellm

    from crabagent.core.agent.loop import _subscription_login_error
    from crabagent.core.provider_store import (
        get_default_provider,
        get_provider,
        resolve_litellm_params,
        resolve_model_for_provider,
    )

    provider = await get_provider(provider_name) if provider_name else None
    if not provider or not provider.enabled:
        provider = await get_default_provider()
    if not provider or not provider.enabled:
        raise ValueError("未配置可用的模型供应商，请先在设置中配置供应商。")

    if provider.provider_type == "gemini-subscription":
        raise ValueError("当前所选供应商已下线，请切换为其他模型供应商。")

    if login_error := _subscription_login_error(provider):
        raise ValueError(login_error)

    model = resolve_model_for_provider(provider, model_name or provider.default_model or "gpt-4o")
    params = await resolve_litellm_params(provider, session_id=session_id or f"meeting-{uuid.uuid4().hex[:12]}")

    kwargs: dict[str, Any] = {
        "model": model,
        "messages": messages,
        **params,
    }
    if provider.provider_type != "chatgpt":
        kwargs["max_tokens"] = max_tokens
        kwargs["temperature"] = temperature

    response = await litellm.acompletion(**kwargs)
    content = response.choices[0].message.content if response and response.choices else ""
    return (content or "").strip()


def format_notes_for_prompt(notes: list[dict[str, Any]]) -> tuple[str, str]:
    """Split user manual notes (higher priority) and speech transcript lines."""
    transcript_lines: list[str] = []
    manual_lines: list[str] = []
    for n in notes:
        content = str(n.get("content", "")).strip()
        if not content:
            continue
        ts = str(n.get("timestamp", "")).strip()
        speaker = str(n.get("speaker", "")).strip() or ("我" if n.get("channel") == "me" else "对方")
        tag = str(n.get("tag", "")).strip()
        tag_prefix = f"[{tag}] " if tag else ""
        line = f"[{ts}] {speaker}: {tag_prefix}{content}" if ts else f"{speaker}: {tag_prefix}{content}"
        if n.get("channel") == "note" or n.get("source") == "manual":
            manual_lines.append(line)
        transcript_lines.append(line)
    return "\n".join(transcript_lines), "\n".join(manual_lines)


def normalize_minutes(raw: dict[str, Any], existing: dict[str, Any] | None = None) -> dict[str, Any]:
    """Normalize LLM output into stable structured minutes while preserving checked/task_id states."""
    prev_items = (existing or {}).get("action_items", []) if isinstance(existing, dict) else []
    prev_by_title: dict[str, dict[str, Any]] = {}
    for item in prev_items:
        if isinstance(item, dict) and item.get("title"):
            prev_by_title[str(item["title"]).strip().lower()] = item

    def _str_list(key: str) -> list[str]:
        val = raw.get(key)
        if not isinstance(val, list):
            return []
        return [str(x).strip() for x in val if str(x).strip()]

    items: list[dict[str, Any]] = []
    raw_items = raw.get("action_items")
    if isinstance(raw_items, list):
        for item in raw_items:
            if not isinstance(item, dict):
                continue
            title = str(item.get("title", "")).strip()
            if not title:
                continue
            prev = prev_by_title.get(title.lower(), {})
            prio = str(item.get("priority", "medium")).lower().strip()
            if prio not in ("high", "medium", "low"):
                prio = "medium"
            items.append(
                {
                    "id": str(item.get("id") or prev.get("id") or uuid.uuid4().hex[:10]),
                    "title": title,
                    "description": str(item.get("description", "")).strip(),
                    "assignee": str(item.get("assignee", "")).strip(),
                    "deadline": str(item.get("deadline", "")).strip()[:10],
                    "priority": prio,
                    "checked": bool(prev.get("checked", True)),
                    "task_id": prev.get("task_id"),
                }
            )

    return {
        "summary": str(raw.get("summary", "")).strip(),
        "decisions": _str_list("decisions"),
        "action_items": items,
        "open_questions": _str_list("open_questions"),
        "highlights": _str_list("highlights"),
        "updated_at": datetime.datetime.now(datetime.UTC).isoformat(),
    }


async def analyze_meeting(
    notes: list[dict[str, Any]],
    *,
    title: str = "",
    participants: list[str] | None = None,
    template: str = "general",
    mode: str = "full",
    existing_minutes: dict[str, Any] | None = None,
    provider_name: str | None = None,
    model_name: str | None = None,
    session_id: str | None = None,
) -> dict[str, Any]:
    """Generate or incrementally update structured meeting minutes."""
    transcript_text, manual_text = format_notes_for_prompt(notes)
    if not transcript_text:
        raise ValueError("当前会议记录为空，请先录音转写、手动记要点或导入逐字稿。")

    today = datetime.datetime.now().strftime("%Y-%m-%d")
    tpl_hint = MEETING_TEMPLATES.get(template, MEETING_TEMPLATES["general"])
    part_str = "、".join(participants or []) or "未指定"
    mode_hint = (
        "当前为【会中增量刷新】模式：请结合已有纪要与最新记录进行融合更新，保留仍有效的决策/行动项并补充最新变化。"
        if mode == "incremental" and existing_minutes
        else "当前为【完整纪要生成】模式：请对整场会议做系统化提炼。"
    )

    existing_minutes = repair_minutes_dict(existing_minutes) if existing_minutes else None
    existing_block = ""
    if mode == "incremental" and existing_minutes:
        existing_block = f"\n\n## 已有纪要草稿\n{json.dumps(existing_minutes, ensure_ascii=False)}"

    manual_block = ""
    if manual_text:
        manual_block = (
            f"\n\n## 用户手动速记（高权重骨架，优先尊重并结合语音细节展开）\n{manual_text}"
        )

    user_prompt = (
        f"会议标题：{title or '未命名会议'}\n"
        f"日期：{today}\n"
        f"参会人：{part_str}\n"
        f"模板要求：{tpl_hint}\n"
        f"{mode_hint}"
        f"{existing_block}"
        f"{manual_block}\n\n"
        f"## 完整会议记录（时间轴）\n{transcript_text}\n\n"
        "请严格输出合法 JSON（不要包含任何额外解释文字；"
        '字符串正文内如需引号请使用中文引号「」或“”，切勿使用未转义的英文双引号 "），格式如下：\n'
        "{\n"
        '  "summary": "2-4 句高信息密度的会议核心摘要",\n'
        '  "decisions": ["已明确拍板的决策 1", "..."],\n'
        '  "action_items": [\n'
        "    {\n"
        '      "title": "明确可执行的行动项标题",\n'
        '      "description": "补充上下文或验收标准",\n'
        '      "assignee": "负责人（无法确定则留空）",\n'
        '      "deadline": "YYYY-MM-DD（如提及相对时间如本周五请按今日日期换算，未提及留空）",\n'
        '      "priority": "high | medium | low"\n'
        "    }\n"
        "  ],\n"
        '  "open_questions": ["尚未达成一致或待确认的问题 1", "..."],\n'
        '  "highlights": ["关键讨论要点 1", "..."]\n'
        "}"
    )

    raw = await call_meeting_llm(
        [
            {
                "role": "system",
                "content": (
                    "你是专业的中文会议纪要专家。请将实时语音转写和用户手记提炼为准确、克制、可执行的"
                    "结构化会议纪要。自动修正口语重复和明显同音错别字，不要编造会议中未提及的事实。"
                ),
            },
            {"role": "user", "content": user_prompt},
        ],
        provider_name=provider_name,
        model_name=model_name,
        session_id=session_id,
        max_tokens=3500,
        temperature=0.15,
    )

    try:
        parsed = _extract_json_block(raw)
    except json.JSONDecodeError:
        logger.warning("Meeting analysis returned non-JSON; falling back to raw summary")
        parsed = {"summary": raw[:2000], "decisions": [], "action_items": [], "open_questions": [], "highlights": []}

    return normalize_minutes(parsed, existing=existing_minutes)


async def ask_meeting_copilot(
    notes: list[dict[str, Any]],
    question: str,
    *,
    title: str = "",
    minutes: dict[str, Any] | None = None,
    provider_name: str | None = None,
    model_name: str | None = None,
    session_id: str | None = None,
) -> str:
    """Answer an in-meeting copilot question grounded in the transcript without polluting main chat."""
    q = (question or "").strip()
    if not q:
        raise ValueError("请输入你想向会中助手提问的问题。")
    transcript_text, _ = format_notes_for_prompt(notes[-120:])
    if not transcript_text:
        raise ValueError("当前会议尚无记录，开始录音或记下要点后再提问。")

    minutes_ctx = ""
    if minutes and minutes.get("summary"):
        minutes_ctx = f"\n\n## 当前纪要摘要\n{json.dumps(minutes, ensure_ascii=False)[:3000]}"

    answer = await call_meeting_llm(
        [
            {
                "role": "system",
                "content": (
                    "你是正在陪跑线上会议的实时 AI 助手。回答必须简洁、直击重点（适合开会时一眼扫完），"
                    "严格基于会议记录内容，不要编造未说过的事实。"
                ),
            },
            {
                "role": "user",
                "content": (
                    f"会议：{title or '进行中的会议'}{minutes_ctx}\n\n"
                    f"## 近期会议记录\n{transcript_text}\n\n"
                    f"## 用户提问\n{q}"
                ),
            },
        ],
        provider_name=provider_name,
        model_name=model_name,
        session_id=session_id,
        max_tokens=1500,
        temperature=0.2,
    )
    return answer


_LINE_TS_SPEAKER_RE = re.compile(
    r"^(?:\[(?P<ts>\d{1,2}:\d{2}(?::\d{2})?)\]\s*)?"
    r"(?:(?P<speaker>[^:\n：]{1,24})\s*[:：]\s+)?(?P<content>.+)$"
)


def parse_imported_transcript(raw_text: str) -> list[dict[str, Any]]:
    """Parse pasted or imported meeting transcript lines into structured note entries."""
    now_ts = datetime.datetime.now().strftime("%H:%M")
    entries: list[dict[str, Any]] = []
    for raw_line in (raw_text or "").splitlines():
        line = raw_line.strip()
        if not line:
            continue
        m = _LINE_TS_SPEAKER_RE.match(line)
        if not m:
            continue
        ts = m.group("ts") or now_ts
        speaker = (m.group("speaker") or "").strip()
        content = (m.group("content") or "").strip()
        if not content:
            continue
        # Guard against colons inside plain sentences (e.g. URLs or long clauses)
        if speaker and ("http" in speaker.lower() or len(speaker) > 16):
            content = f"{speaker}: {content}"
            speaker = ""
        channel = "me" if speaker in ("我", "Me", "me") else ("other" if speaker else "note")
        entries.append(
            {
                "id": f"imp-{uuid.uuid4().hex[:10]}",
                "timestamp": ts,
                "offset_ms": 0,
                "speaker": speaker or "导入记录",
                "channel": channel,
                "content": content,
                "tag": "",
                "source": "import",
            }
        )
    return entries


def export_meeting_markdown(
    *,
    title: str,
    started_at: str,
    duration_seconds: int,
    participants: list[str],
    minutes: dict[str, Any],
    notes: list[dict[str, Any]],
) -> str:
    """Render structured meeting minutes + transcript appendix to clean Markdown."""
    dur_min = max(1, round(duration_seconds / 60)) if duration_seconds > 0 else 0
    lines: list[str] = [
        f"# {title or '会议纪要'}",
        "",
        f"- **日期时间**：{started_at}",
    ]
    if dur_min:
        lines.append(f"- **会议时长**：约 {dur_min} 分钟")
    if participants:
        lines.append(f"- **参会人**：{', '.join(participants)}")
    lines.append("")

    if minutes.get("summary"):
        lines.extend(["## 核心摘要", "", str(minutes["summary"]), ""])

    decisions = minutes.get("decisions") or []
    if decisions:
        lines.append("## 关键决策")
        lines.append("")
        for d in decisions:
            lines.append(f"- {d}")
        lines.append("")

    action_items = minutes.get("action_items") or []
    if action_items:
        lines.append("## 行动项（Action Items）")
        lines.append("")
        lines.append("| 状态 | 事项 | 负责人 | 截止日期 | 优先级 |")
        lines.append("| --- | --- | --- | --- | --- |")
        for item in action_items:
            mark = "✅" if item.get("task_id") else "⬜"
            t = str(item.get("title", "")).replace("|", "\\|")
            desc = str(item.get("description", "")).replace("|", "\\|")
            cell = f"**{t}**" + (f"<br/>{desc}" if desc else "")
            assignee = str(item.get("assignee", "") or "-").replace("|", "\\|")
            deadline = str(item.get("deadline", "") or "-")
            prio = str(item.get("priority", "medium"))
            lines.append(f"| {mark} | {cell} | {assignee} | {deadline} | {prio} |")
        lines.append("")

    questions = minutes.get("open_questions") or []
    if questions:
        lines.append("## 待确认问题")
        lines.append("")
        for q in questions:
            lines.append(f"- {q}")
        lines.append("")

    highlights = minutes.get("highlights") or []
    if highlights:
        lines.append("## 关键讨论要点")
        lines.append("")
        for h in highlights:
            lines.append(f"- {h}")
        lines.append("")

    if notes:
        lines.append("## 会议记录原文")
        lines.append("")
        for n in notes:
            ts = n.get("timestamp", "")
            spk = n.get("speaker", "") or ("我" if n.get("channel") == "me" else "对方")
            tag = f" `#{n['tag']}`" if n.get("tag") else ""
            lines.append(f"- `[{ts}]` **{spk}**{tag}：{n.get('content', '')}")
        lines.append("")

    return "\n".join(lines).strip() + "\n"


def safe_filename_slug(title: str) -> str:
    slug = re.sub(r"[^\w\u4e00-\u9fff-]+", "-", (title or "meeting").strip()).strip("-")
    return (slug[:48] or "meeting")
