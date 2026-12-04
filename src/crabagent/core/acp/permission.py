"""Permission policy bridging ACP ``session/request_permission`` to the user.

The agent asks before it runs commands or edits files. Each request carries the tool
call (with a ``kind``) and the ``options`` the server supports (typically
``allow`` / ``allow_always`` / ``reject`` / and maybe ``allow_once``).

Policy:

* ``read`` / ``search`` / ``think`` / other non-mutating kinds → auto-allow. Asking the
  user "may the agent read a file?" is noise, and a pending prompt blocks the whole turn.
* ``edit`` / ``delete`` / ``execute`` / unknown kinds → go through ``AgentContext.confirm``,
  which shows the same approval card as any other CrabAgent tool (phone push included).
  When no interactive channel exists (CLI without TTY, scheduler) the policy **denies**
  mutating actions rather than silently letting a black-box agent write to the workspace.
"""

from __future__ import annotations

import json
from dataclasses import dataclass
from typing import Any

SAFE_KINDS: frozenset[str] = frozenset({"read", "search", "think"})

# option.kind values we look for, in order of preference.
_ALLOW_KINDS = ("allow_once", "allow", "allow_always")
_REJECT_KINDS = ("reject_once", "reject")


@dataclass(frozen=True)
class PermissionDecision:
    option_kind: str
    auto: bool  # decided without asking the user


def _pick_option(options: list[dict[str, Any]], kinds: tuple[str, ...]) -> dict[str, Any] | None:
    for kind in kinds:
        for opt in options:
            if str(opt.get("kind", "")).lower() == kind:
                return opt
    return None


def is_safe_kind(kind: str | None) -> bool:
    return (kind or "").lower() in SAFE_KINDS


def describe_tool_call(tool_call: dict[str, Any]) -> str:
    """One-line human summary for the approval card.

    Antigravity sends ``rawInput`` (e.g. ``{"CommandLine": "ls -la"}`` or ``{"TargetFile": ...}``);
    the ACP spec uses ``content``. Read both so the card always shows what will run.
    """
    kind = tool_call.get("kind") or "unknown"
    title = tool_call.get("title") or tool_call.get("name") or ""
    parts = [f"[{kind}]"]
    if title:
        parts.append(str(title))
    detail = ""
    raw = tool_call.get("rawInput")
    if isinstance(raw, dict):
        for key in ("CommandLine", "command", "Command", "TargetFile", "path", "Path", "AbsolutePath"):
            if raw.get(key):
                detail = str(raw[key])
                break
        if not detail and raw:
            try:
                detail = json.dumps(raw, ensure_ascii=False)
            except Exception:
                detail = ""
    content = tool_call.get("content")
    if not detail and isinstance(content, list):
        texts = [
            str(c.get("content", {}).get("text", ""))
            for c in content
            if isinstance(c, dict) and c.get("type") == "content"
        ]
        detail = " ".join(t for t in texts if t)
    elif not detail and isinstance(content, dict):
        detail = str(content.get("path") or content.get("command") or "")
    if detail:
        parts.append(detail.strip()[:200])
    return " ".join(parts)


async def handle_permission_request(
    params: dict[str, Any],
    *,
    confirm: Any,
    origin: dict[str, Any] | None = None,
) -> dict[str, Any]:
    """Answer one ``session/request_permission``.

    ``confirm`` is an awaitable ``(tool_name: str, args: dict, origin: dict | None) -> bool``
    (normally ``AgentContext.confirm`` via a small lambda); ``None`` means no channel.
    """
    tool_call = params.get("toolCall") or {}
    options = params.get("options") or []
    kind = (tool_call.get("kind") or "").lower()
    summary = describe_tool_call(tool_call)

    if is_safe_kind(kind):
        opt = _pick_option(options, _ALLOW_KINDS)
        if opt is None:
            # Server offered no allow option for a read-only call: reject rather than
            # answer with a kind the server does not know.
            opt = _pick_option(options, _REJECT_KINDS)
        if opt is None:
            return {"outcome": {"outcome": "selected", "optionId": None}}
        return {"outcome": {"outcome": "selected", "optionId": opt.get("optionId")}}

    allowed = False
    if confirm is not None:
        args = {
            "kind": kind,
            "summary": summary,
            "tool_call_id": tool_call.get("toolCallId"),
        }
        if isinstance(tool_call.get("content"), dict) and tool_call["content"].get("path"):
            args["path"] = tool_call["content"]["path"]
        try:
            if origin is not None:
                allowed = bool(await confirm("antigravity_delegate", args, origin))
            else:
                allowed = bool(await confirm("antigravity_delegate", args))
        except Exception:
            allowed = False
    if allowed:
        opt = _pick_option(options, ("allow_once", "allow", "allow_always"))
    else:
        opt = _pick_option(options, _REJECT_KINDS)
    if opt is None:
        # Unknown option vocabulary: fall back to the first option if it is not a reject.
        opt = options[0] if options else None
    return {"outcome": {"outcome": "selected", "optionId": opt.get("optionId") if opt else None}}


def handle_unknown_request(method: str) -> dict[str, Any]:
    """Best-effort answers for reverse requests we do not implement."""
    return {}
