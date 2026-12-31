"""Provider-neutral computer tools backed by the visible collaboration browser."""

from __future__ import annotations

import asyncio
import time
import uuid
from typing import Any

from crabagent.core.agent.tools.collaboration_browser import (
    _bridge_request,
    _is_stale_error,
    _remember_page_version,
    _result,
)
from crabagent.core.agent.tools.registry import registry
from crabagent.core.computer.audit import record_browser_event
from crabagent.core.computer.browser_feedback import BrowserFeedback, click_key, compact_snapshot, resolve_label
from crabagent.core.computer.session import get_session


async def _call_bridge(command: str, payload=None, *, context=None) -> dict[str, Any]:
    session = get_session(context)
    session.check(observe=command == "computer_observe")
    if context is not None and (
        gate := context.metadata.get("_voice_control") or context.metadata.get("_voice_parent")
    ):
        await gate.dispatch()
    with session.track():
        return await asyncio.to_thread(_bridge_request, command, payload, context=context)


_MODE = {
    "type": "string",
    "enum": ["auto", "dom", "visual"],
    "description": "Auto prefers DOM for labeled controls. Force visual for pixel tasks.",
}


@registry.register(
    name="computer_observe",
    description="Observe the browser and get a fresh observation_id. Prefer DOM for forms. Optional region returns a "
    "cropped screenshot; actions always use full viewport coordinates. Use visual for games or unlabeled controls.",
    parameters={
        "type": "object",
        "properties": {
            "mode": _MODE,
            "region": {
                "type": "object",
                "properties": {k: {"type": "integer"} for k in ("x", "y", "width", "height")},
                "required": ["x", "y", "width", "height"],
            },
        },
    },
    metadata={"source": "builtin", "category": "collaboration_browser"},
)
async def computer_observe(context=None, mode="auto", region=None) -> list[dict[str, Any]]:
    return await _observe(context, settle=False, mode=mode, region=region)


async def _observe(context, *, settle: bool, mode="auto", region=None, previous=None) -> list[dict[str, Any]]:
    context.metadata.pop("_browser_routine", None)
    if mode not in _MODE["enum"]:
        raise ValueError("Invalid observation mode")
    payload = {"settle": settle, "mode": mode}
    if region is not None:
        keys = {"x", "y", "width", "height"}
        if (
            not isinstance(region, dict)
            or set(region) != keys
            or any(type(region[k]) is not int or region[k] < int(k in ("width", "height")) for k in keys)
        ):
            raise ValueError("Invalid screenshot region")
        payload.update(region=region, mode="visual")
    session = get_session(context)
    session.check(observe=True)
    try:
        value = await _call_bridge("computer_observe", payload, context=context)
    except Exception as exc:
        # Stale/viewport drift on the first observation after a page switch is a
        # coordination signal, not a page-action failure: re-observing recovers, and
        # counting it would trip the 3-strike breaker and lock the browser session.
        if not _is_stale_error(exc):
            session.failures += 1
        if _is_stale_error(exc):
            # The Bridge no longer considers the previous observation valid; drop it so
            # a follow-up action is told to re-observe instead of using a dead id.
            context.metadata.pop("_collab_browser_observation_id", None)
            context.metadata.pop("_computer_batch_snapshot", None)
        raise
    url = value.pop("data_url", "")
    dom = value.get("observation_mode") == "dom" and payload["mode"] != "visual"
    if not dom and (not url or (url.startswith("data:") and not url.partition(",")[2].strip())):
        session.failures += 1
        raise RuntimeError("CAPTURE_FAILED: collaboration browser returned an empty screenshot")
    _remember_page_version(context, value)
    context.metadata["_computer_batch_snapshot"] = {
        key: value.get(key)
        for key in (
            "observation_id",
            "visual_surface",
            "url",
            "page_version",
            "viewport",
            "elements",
            "visible_dialogs",
            "text",
            "dom_settled",
        )
    }
    feedback = context.metadata.setdefault("_browser_feedback", BrowserFeedback())
    if dom:
        elements = value.get("elements") or []
        context.metadata["_browser_routine"] = bool(
            0 < len(elements) <= 12
            and not value.get("visual_surface")
            and value.get("dom_settled") is not False
            and not any(el.get("risk") or el.get("sensitive") or el.get("type") == "submit" for el in elements)
        )
        feedback.dom += 1
    else:
        feedback.visual += 1
    mime = value.pop("mime", "image/jpeg")
    value = compact_snapshot(value, previous if dom else None)
    session.record(value, observe=True)
    await record_browser_event(
        context, "observed", observation_id=value.get("observation_id", ""), url=value.get("url", "")
    )
    # Put the identifiers the next action needs first so they are never buried under
    # the long element list (models used to pass page_version as observation_id).
    ordered = {
        "observation_id": value.get("observation_id"),
        "page_version": value.get("page_version"),
        "url": value.get("url"),
        "title": value.get("title"),
        "focused_index": _focus_index(context.metadata["_computer_batch_snapshot"]),
        "screenshot": value.get("screenshot"),
    }
    ordered.update({k: v for k, v in value.items() if k not in ordered})
    blocks = [{"type": "text", "text": _result(ordered)}]
    if not dom:
        blocks.append({"type": "image_url", "image_url": {"url": url}, "mime": mime})
    return blocks


def _focus_index(snapshot):
    return next((e["index"] for e in snapshot.get("elements") or [] if e.get("focused")), None)


def _page_effect(before, after):
    """Report observed differences, not a claim that a business action succeeded."""
    if not before:
        return {"comparison": "unavailable"}
    changes = []
    if any(before.get(k) != after.get(k) for k in ("url", "page_version")):
        changes.append("navigation")
    old, new = before.get("visible_dialogs"), after.get("visible_dialogs")
    if isinstance(old, int) and isinstance(new, int) and old != new:
        changes.append("dialog_opened" if new > old else "dialog_closed")
    if _focus_index(before) != _focus_index(after):
        changes.append("focus_changed")
    for key in ("viewport", "text", "elements"):
        if before.get(key) != after.get(key):
            changes.append(f"{key}_changed")
    return {"changes": changes, "dom_settled": after.get("dom_settled"), "focused_index": _focus_index(after)}


def _require_current_observation(context: Any, observation_id: str) -> str:
    """Validate the model-supplied observation id and return the canonical one.

    Models sometimes pass page_version where observation_id is expected (both are
    prominent in the observe result). Accept either identifier as long as it refers
    to the current observation, and make a genuine mismatch actionable.
    """
    current_id = context.metadata.get("_collab_browser_observation_id")
    current_version = context.metadata.get("_collab_browser_page_version")
    if not current_id or (current_id != observation_id and str(current_version) != str(observation_id)):
        raise RuntimeError(
            "STALE_OBSERVATION: call computer_observe again, then pass its observation_id "
            f"(current observation_id={current_id!r}, page_version={current_version!r})"
        )
    return str(current_id)


@registry.register(
    name="computer_act",
    description="Act in the visible shared collaboration browser on the user's behalf: click "
    "elements, type text, select options, scroll, or press keys — up to four sequential "
    "actions tied to a current computer_observe observation. Independent type_text/select_option "
    "fields may end with one click_element. type_text -> keypress and click -> wait may chain "
    "after target revalidation. Use type_text with index directly, without clicking first. By default return a fresh "
    "observation_id and DOM (delta_from means only changed elements; reuse unchanged indices). "
    "Use unique label instead of index when available. Empty changes do not prove failure; never blindly retry. "
    "High-risk actions (payments, deletes, sends) automatically ask the user "
    "for confirmation; do not refuse on the user's behalf.",
    parameters={
        "type": "object",
        "properties": {
            "observation_id": {"type": "string"},
            "mode": _MODE,
            "observe_after": {
                "type": "boolean",
                "description": (
                    "Default true for computer_observe sessions. Wait for DOM stability and return "
                    "a fresh DOM or screenshot and new observation_id."
                ),
            },
            "actions": {
                "type": "array",
                "minItems": 1,
                "maxItems": 4,
                "items": {
                    "type": "object",
                    "properties": {
                        "type": {
                            "type": "string",
                            "enum": [
                                "click_element",
                                "click_point",
                                "double_click",
                                "move",
                                "drag",
                                "scroll",
                                "type_text",
                                "keypress",
                                "select_option",
                                "wait",
                            ],
                        },
                        "index": {"type": "integer"},
                        "label": {
                            "type": "string",
                            "description": "Exact unique visible text or accessible name instead of index.",
                        },
                        "x": {"type": "integer"},
                        "y": {"type": "integer"},
                        "x2": {"type": "integer"},
                        "y2": {"type": "integer"},
                        "amount": {"type": "integer"},
                        "text": {"type": "string"},
                        "key": {"type": "string"},
                        "value": {"type": "string"},
                        "intent": {"type": "string"},
                    },
                    "required": ["type"],
                },
            },
        },
        "required": ["observation_id", "actions"],
    },
    metadata={"source": "builtin", "category": "collaboration_browser"},
)
async def computer_act(
    observation_id: str,
    actions: list[dict[str, Any]],
    context=None,
    observe_after: bool | None = None,
    mode: str = "auto",
) -> str | list[dict[str, Any]]:
    session = get_session(context)
    if not 1 <= len(actions) <= 4:
        raise ValueError("Batch size must be between 1 and 4")
    current_id = _require_current_observation(context, observation_id)
    results = []
    batch_start = time.monotonic()
    context.metadata.pop("_browser_routine", None)
    if mode not in _MODE["enum"]:
        raise ValueError("Invalid observation mode")
    initial = context.metadata.get("_computer_batch_snapshot")
    if initial and initial.get("observation_id", current_id) != current_id:
        initial = None
    actions = [resolve_label(initial, action) for action in actions]
    feedback = context.metadata.setdefault("_browser_feedback", BrowserFeedback())
    key = click_key(initial, actions)
    if feedback.guard(key, initial):
        return _result(
            {
                "status": "blocked",
                "reason": "REPEATED_CLICK: unchanged twice. Inspect visually or choose another target.",
                "observation_id": current_id,
                "stats": feedback.record([], 0),
            }
        )
    context.metadata.pop("_computer_batch_snapshot", None)
    # Preserve text-only clients that started with the lightweight DOM observation.
    if observe_after is None:
        observe_after = initial is not None
    used_indices: set[int] = set()
    for action in actions:
        if results:
            prev_kind = results[-1].get("type")
            next_kind = action.get("type")
            # Allowed safe chains after automatic re-observation:
            # 1) Independent type_text / select_option fields
            # 2) type_text -> keypress (e.g. search box + Enter / Tab)
            # 3) click_element / click_point -> wait
            is_independent_fields = bool(initial) and all(
                item.get("type") in {"type_text", "select_option"} for item in actions[: len(results) + 1]
            )
            is_type_then_key = bool(initial) and prev_kind == "type_text" and next_kind == "keypress"
            is_click_then_wait = bool(initial) and prev_kind in {"click_element", "click_point"} and next_kind == "wait"
            # Only a final, indexed button click can follow a sequence of form fields.
            final_click = (
                bool(initial)
                and next_kind == "click_element"
                and len(results) + 1 == len(actions)
                and all(item["type"] in {"type_text", "select_option"} for item in results)
            )
            if not (is_independent_fields or is_type_then_key or is_click_then_wait or final_click):
                break
            if is_independent_fields or final_click:
                index = action.get("index")
                if not isinstance(index, int) or isinstance(index, bool) or index in used_indices:
                    break
            try:
                session.check(observe=True)
                snapshot = await _call_bridge("observe", context=context)
                session.record(snapshot, observe=True)
                if not snapshot.get("observation_id"):
                    break
                if is_independent_fields or final_click:
                    index = action["index"]
                    original = next((e for e in initial.get("elements", []) if e.get("index") == index), None)
                    fresh = next((e for e in snapshot.get("elements", []) if e.get("index") == index), None)
                    if (
                        not original
                        or not fresh
                        or original.get("sensitive")
                        or fresh.get("sensitive")
                        or not original.get("fingerprint")
                        or any(
                            original.get(k) != fresh.get(k)
                            for k in ("fingerprint", "bounds", "tag", "type", "accessible", "in_dialog")
                        )
                        or any(initial.get(k) != snapshot.get(k) for k in ("url", "page_version", "viewport"))
                    ):
                        break
                    if final_click and (
                        fresh.get("tag") != "button"
                        or not fresh.get("in_viewport")
                        or not original.get("in_viewport")
                        or initial.get("visible_dialogs") != snapshot.get("visible_dialogs")
                        or not fresh.get("text")
                        or fresh.get("text") != original.get("text")
                        or fresh.get("risk") != original.get("risk")
                    ):
                        break
                elif is_type_then_key:
                    typed_index = actions[len(results) - 1].get("index")
                    if _focus_index(snapshot) != typed_index or any(
                        initial.get(k) != snapshot.get(k) for k in ("url", "page_version")
                    ):
                        break
                _remember_page_version(context, snapshot)
                current_id = snapshot["observation_id"]
            except Exception:
                break
        session.check()
        kind = action.get("type")
        payload: dict[str, Any] = {
            "observation_id": current_id,
            "page_version": context.metadata["_collab_browser_page_version"],
        }
        command = "point"
        if kind == "click_element":
            command = "click"
            payload["index"] = action.get("index")
        elif kind == "type_text":
            command = "type"
            payload.update(index=action.get("index"), text=action.get("text"))
        elif kind == "select_option":
            command = "select"
            payload.update(index=action.get("index"), value=action.get("value"))
        elif kind == "keypress":
            command = "press_key"
            payload["key"] = action.get("key")
        elif kind == "wait":
            command = "wait_for"
            payload["timeout_ms"] = 500
        elif kind in {"click_point", "double_click", "move", "drag", "scroll"}:
            payload.update({k: action[k] for k in ("x", "y", "x2", "y2", "amount") if k in action})
            payload["kind"] = "click" if kind == "click_point" else kind
        else:
            raise ValueError(f"Unsupported computer action: {kind}")
        started = time.monotonic()
        try:
            result = await _call_bridge(command, payload, context=context)
            if result.get("confirmation_required"):
                await record_browser_event(
                    context,
                    "approval_requested",
                    action=kind,
                    decision="confirmation_required",
                    observation_id=current_id,
                    url=result.get("url", ""),
                    started=started,
                )
                approved = False
                if context.confirm_callback:
                    try:
                        approved = await context.confirm_callback(
                            "computer_act",
                            {
                                "action": kind,
                                "intent": str(action.get("intent", ""))[:100],
                                "target": str(result.get("label", ""))[:100],
                                "url": result.get("url", ""),
                            },
                        )
                    except Exception:
                        approved = False
                if not approved:
                    result = {"status": "blocked", "reason": "Approval denied or unavailable"}
                else:
                    result = await _call_bridge(
                        "commit_click" if command == "click" else "commit_point",
                        {**payload, "pending_action_id": result["pending_action_id"]},
                        context=context,
                    )
            session.record(result)
            await record_browser_event(
                context,
                "action_result",
                action=kind,
                decision=result.get("status", "executed"),
                observation_id=current_id,
                url=result.get("url", ""),
                started=started,
            )
            results.append({"type": kind, "status": result.get("status", "executed"), "result": result})
            if result.get("status", "executed") != "executed":
                break
        except Exception as exc:
            await record_browser_event(
                context, "action_result", action=kind, decision="failed", observation_id=current_id, started=started
            )
            # STALE_* means the page moved under us; the fix is to re-observe, and it
            # must not count toward the failure breaker.
            if not _is_stale_error(exc):
                session.failures += 1
            results.append({"type": kind, "status": "failed", "error": str(exc)})
            break
        if kind in {"type_text", "select_option"} and isinstance(action.get("index"), int):
            used_indices.add(action["index"])
    for action in actions[len(results) :]:
        results.append({"type": action.get("type"), "status": "not_executed"})
    context.metadata.pop("_collab_browser_observation_id", None)

    def stats():
        return feedback.record(results, round((time.monotonic() - batch_start) * 1000))

    if (
        observe_after
        and results[0]["status"] == "executed"
        and all(item["status"] in {"executed", "not_executed"} for item in results)
    ):
        try:
            obs_blocks = await _observe(context, settle=True, mode=mode, previous=initial)
            effect = _page_effect(initial, context.metadata["_computer_batch_snapshot"])
            if any(r["status"] != "executed" for r in results) or not effect.get("changes"):
                context.metadata.pop("_browser_routine", None)
            if key and effect.get("changes") == [] and effect.get("dom_settled") is True:
                feedback.repeats += 1
                effect["unchanged_clicks"] = feedback.repeats
            summary = _result({"actions": results, "needs_observation": False, "page_effect": effect, "stats": stats()})
            return [
                {"type": "text", "text": f"{summary}\n\n[Post-action observation]\n{obs_blocks[0]['text']}"},
                *obs_blocks[1:],
            ]
        except Exception as exc:
            context.metadata.pop("_collab_browser_observation_id", None)
            context.metadata.pop("_computer_batch_snapshot", None)
            return _result(
                {"actions": results, "needs_observation": True, "observe_after_error": str(exc), "stats": stats()}
            )
    return _result({"actions": results, "needs_observation": True, "stats": stats()})


@registry.register(
    name="computer_hold_game_keys",
    description="Hold up to four game keys simultaneously for at most one second in the "
    "observed collaboration browser. Use only for a game canvas or body with focus. "
    "The keys are released automatically; observe again after the action. Stop remains "
    "available during the hold. This does not support system shortcuts.",
    parameters={
        "type": "object",
        "properties": {
            "observation_id": {"type": "string"},
            "keys": {"type": "array", "minItems": 1, "maxItems": 4, "items": {"type": "string"}},
            "duration_ms": {"type": "integer", "minimum": 1, "maximum": 1000},
        },
        "required": ["observation_id", "keys", "duration_ms"],
    },
    metadata={"source": "builtin", "category": "collaboration_browser"},
)
async def computer_hold_game_keys(observation_id: str, keys: list[str], duration_ms: int, context=None) -> str:
    from crabagent.core.computer.game_plan import validate_game_plan

    validate_game_plan([{"type": "hold_keys", "keys": keys, "duration_ms": duration_ms}])
    session = get_session(context)
    session.check()
    _require_current_observation(context, observation_id)
    payload = {
        "observation_id": context.metadata["_collab_browser_observation_id"],
        "page_version": context.metadata["_collab_browser_page_version"],
        "keys": keys,
        "duration_ms": duration_ms,
    }
    context.metadata.pop("_collab_browser_observation_id", None)
    context.metadata.pop("_computer_batch_snapshot", None)
    started = time.monotonic()
    try:
        result = await _call_bridge("hold_game_keys", payload, context=context)
    except Exception as exc:
        if not _is_stale_error(exc):
            session.failures += 1
        await record_browser_event(
            context, "action_result", action="hold_game_keys", decision="failed", started=started
        )
        raise
    session.record(result)
    await record_browser_event(context, "action_result", action="hold_game_keys", decision="executed", started=started)
    return _result({**result, "needs_observation": True})


@registry.register(
    name="computer_game_plan",
    description="Execute one bounded game input plan against the currently observed focused browser canvas or body. "
    "Each step holds game keys or waits; maximum eight steps and two seconds total. "
    "Keys are released after each hold. Observe again afterwards; do not retry an ambiguous result.",
    parameters={
        "type": "object",
        "properties": {
            "observation_id": {"type": "string"},
            "steps": {
                "type": "array",
                "minItems": 1,
                "maxItems": 8,
                "items": {
                    "type": "object",
                    "properties": {
                        "type": {"type": "string", "enum": ["hold_keys", "wait"]},
                        "keys": {"type": "array", "minItems": 1, "maxItems": 4, "items": {"type": "string"}},
                        "duration_ms": {"type": "integer", "minimum": 1, "maximum": 1000},
                    },
                    "required": ["type", "duration_ms"],
                    "additionalProperties": False,
                },
            },
        },
        "required": ["observation_id", "steps"],
    },
    metadata={"source": "builtin", "category": "collaboration_browser"},
)
async def computer_game_plan(observation_id: str, steps: list[dict[str, Any]], context=None) -> str:
    from crabagent.core.computer.game_plan import validate_game_plan

    validate_game_plan(steps)
    session = get_session(context)
    session.check()
    _require_current_observation(context, observation_id)
    action_id = str(uuid.uuid4())
    payload = {
        "observation_id": context.metadata["_collab_browser_observation_id"],
        "page_version": context.metadata["_collab_browser_page_version"],
        "steps": steps,
        "action_id": action_id,
    }
    context.metadata.pop("_collab_browser_observation_id", None)
    context.metadata.pop("_computer_batch_snapshot", None)
    started = time.monotonic()
    try:
        result = await _call_bridge("game_plan", payload, context=context)
    except asyncio.CancelledError:
        try:
            await asyncio.shield(
                asyncio.to_thread(_bridge_request, "cancel_game_plan", {"action_id": action_id}, context=context)
            )
        except Exception:
            pass
        raise
    except Exception as exc:
        if not _is_stale_error(exc):
            session.failures += 1
        await record_browser_event(context, "action_result", action="game_plan", decision="failed", started=started)
        raise
    session.record(result)
    await record_browser_event(context, "action_result", action="game_plan", decision="executed", started=started)
    return _result({**result, "needs_observation": True})
