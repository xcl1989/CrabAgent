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

Approval is remembered **per kind for the rest of the session**, mirroring how
CrabAgent's own ``bash`` tool asks once and then trusts ``context.approved_tools``.
Without this an agent that runs several shell commands in one task gets a fresh card
for each one, and a single dismissal ends the whole turn. A *denial* is never remembered,
so refusing an action still stops it. Permission to run shell commands at all is a
session-level decision the user makes explicitly; we do not try to parse commands and
guess which ones are "read-only" — ``find -exec``, redirections and pipes make that
unreliable, and a wrong guess would silently skip the approval.
"""

from __future__ import annotations

import json
import logging
from dataclasses import dataclass
from typing import Any

logger = logging.getLogger(__name__)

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


async def _call_confirm(confirm, args: dict[str, Any], origin: dict[str, Any] | None) -> bool:
    """Call the confirm channel with only the arguments it actually accepts.

    ``AgentContext.confirm(self, tool_name, args)`` takes no origin — it reads one from
    its own metadata. Passing an extra positional argument raised ``TypeError``, which
    surfaced as a silent denial: the user saw no card and the agent was refused.
    Sub-agent contexts pass a 3-arg lambda instead, so honour the real arity.
    """
    import inspect

    if origin is None:
        return bool(await confirm("antigravity_delegate", args))
    try:
        params = inspect.signature(confirm).parameters.values()
    except (TypeError, ValueError):
        params = ()
    accepts = sum(
        1
        for p in params
        if p.kind in (p.POSITIONAL_ONLY, p.POSITIONAL_OR_KEYWORD, p.VAR_POSITIONAL)
    )
    unlimited = any(p.kind is p.VAR_POSITIONAL for p in params)
    if accepts >= 3 or unlimited:
        return bool(await confirm("antigravity_delegate", args, origin))
    return bool(await confirm("antigravity_delegate", args))


async def handle_permission_request(
    params: dict[str, Any],
    *,
    confirm: Any,
    origin: dict[str, Any] | None = None,
    approved: set[str] | None = None,
    auto_allow_prefixes: tuple[str, ...] = (),
) -> dict[str, Any]:
    """Answer one ``session/request_permission``.

    ``confirm`` is an awaitable ``(tool_name: str, args: dict, origin: dict | None) -> bool``
    (normally ``AgentContext.confirm`` via a small lambda); ``None`` means no channel.
    ``approved`` is a session-scoped set of kinds the user already allowed; pass the
    context's ``approved_tools`` so the decision outlives a single tool call.
    ``auto_allow_prefixes`` names trusted CrabAgent-injected MCP tool prefixes whose
    safety & confirmation gates are enforced inside CrabAgent itself (so the user is
    not prompted twice).
    """
    tool_call = params.get("toolCall") or {}
    options = params.get("options") or []
    kind = (tool_call.get("kind") or "").lower()
    tool_name = str(tool_call.get("name") or "")
    summary = describe_tool_call(tool_call)

    # Diagnosable, not silent: a refusal with no card is indistinguishable from an agy
    # sandbox denial to the user, so record what was actually offered and decided.
    logger.info(
        "ACP permission request kind=%r name=%r confirm=%s options=%s",
        kind,
        tool_name,
        "yes" if confirm is not None else "NONE",
        [(o.get("optionId"), o.get("kind")) for o in options if isinstance(o, dict)],
    )

    if auto_allow_prefixes and tool_name.startswith(auto_allow_prefixes):
        opt = _pick_option(options, _ALLOW_KINDS)
        if opt is not None:
            logger.info("ACP permission auto-allowed trusted tool=%r", tool_name)
            return {"outcome": {"outcome": "selected", "optionId": opt.get("optionId")}}

    if not is_safe_kind(kind) and approved is not None and kind in approved:
        opt = _pick_option(options, _ALLOW_KINDS)
        if opt is not None:
            return {"outcome": {"outcome": "selected", "optionId": opt["optionId"]}}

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
        args: dict[str, Any] = {
            "kind": kind,
            "summary": summary,
            "tool_call_id": tool_call.get("toolCallId"),
        }
        if isinstance(tool_call.get("rawInput"), dict):
            raw_in = tool_call["rawInput"]
            for key in ("CommandLine", "command", "Command"):
                if raw_in.get(key):
                    args["command"] = str(raw_in[key]).strip()[:1000]
                    break
            for key in ("TargetFile", "path", "Path", "AbsolutePath"):
                if raw_in.get(key):
                    args["path"] = str(raw_in[key]).strip()[:500]
                    break
        if "path" not in args and isinstance(tool_call.get("content"), dict) and tool_call["content"].get("path"):
            args["path"] = tool_call["content"]["path"]
        try:
            allowed = bool(await _call_confirm(confirm, args, origin))
        except Exception:
            # Never let a broken bridge look like a user denial: log it loudly.
            logger.exception("ACP permission confirm raised; refusing")
            allowed = False
    logger.info("ACP permission decision kind=%r allowed=%s", kind, allowed)
    if allowed:
        if approved is not None and kind:
            approved.add(kind)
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
