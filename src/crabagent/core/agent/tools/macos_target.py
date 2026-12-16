"""Opt-in external voice navigation. Supports AX press and verified local OCR coordinate click."""

import asyncio
import os
import re
import time
import uuid

KEY = "_macos_target_snapshot"
REGIONS = ["bottom_right", "bottom", "window"]


def navigation():
    return os.getenv("CRAB_MACOS_TARGET_NAVIGATION") == "1"


def enabled(context):
    return bool(
        context
        and context.metadata.get("_voice_control")
        and (navigation() or os.getenv("CRAB_MACOS_TARGET_PREVIEW") == "1")
    )


def prepare(context, command, payload):
    if not enabled(context):
        return payload
    gate = context.metadata["_voice_control"]
    gate.target_epoch += 1
    context.metadata.pop(KEY, None)
    if command in {"macos_observe", "macos_capture", "macos_observe_visual", "macos_act"}:
        context.metadata["_nav_used"] = True
        return {
            **payload,
            "targetPreview": 1,
            "targetEpoch": gate.target_epoch,
            "navClip": gate.clip,
            "navPrefetch": os.getenv("CRAB_MACOS_TARGET_PREFETCH") == "1",
        }
    return payload


def remember(context, value):
    frame_id = value.pop("navID", None)
    protocol = value.pop("navProtocol", None)
    if not enabled(context):
        return value
    meta = context.metadata
    gate = meta["_voice_control"]
    stamp = meta["_macos_batch_observation"]
    if (
        value.pop("targetPreview", None) != 1
        or value.pop("targetEpoch", None) != gate.target_epoch
        or gate.stale
        or not gate.ready.is_set()
        or not value.get("windowFrame")
        or (value.get("windowId"), value.get("pid")) != stamp[:2]
    ):
        return value
    if protocol != 2:
        frame_id = None
    if navigation() and not frame_id:
        return value
    token = uuid.uuid4().hex
    meta[KEY] = (token, gate, gate.target_epoch, stamp, value["windowFrame"], frame_id, navigation())
    return {"observation_id": token, **value}


def current(context):
    if not enabled(context):
        return None
    meta = context.metadata
    snapshot = meta.get(KEY)
    gate = meta["_voice_control"]
    if (
        snapshot
        and snapshot[6] == navigation()
        and snapshot[1] is gate
        and snapshot[2] == gate.target_epoch
        and not gate.stale
        and gate.ready.is_set()
        and snapshot[3] == meta.get("_macos_batch_observation")
    ):
        return snapshot
    return None


def extend_tools(tools, context):
    if not current(context):
        return
    for tool in tools or []:
        fn = tool.get("function", {})
        if fn.get("name") != "macos_act":
            continue
        fn["description"] += (
            " click_target 优先用 AX 或局部 OCR 精确定位并点击页码或可见文本"
            "（自动拦截删除/支付/提交/发送/确认等高风险操作）。"
            if navigation()
            else " click_target 仅预览，不点击。"
        )
        fn["description"] += (
            "必须传最新 observation_id，单步，无坐标。区域可用 [x,y,w,h] 千分比；"
            "对无 AX 树的页面（如默认 Chrome）定位 text 时，请把 region 缩小到目标附近子区域以启用局部 OCR。"
            "context 为同行可见精确文本。页码需 expect.page_selected 与目标相同。"
        )
        props = fn["parameters"]["properties"]
        props["observation_id"] = {"type": "string"}
        step = props["steps"]["items"]["properties"]
        step["type"]["enum"].append("click_target")
        step["target"] = {
            "type": "object",
            "additionalProperties": False,
            "required": ["kind", "text", "region"],
            "properties": {
                "kind": {"type": "string", "enum": ["page_number", "text"]},
                "text": {"type": "string", "maxLength": 100},
                "context": {"type": "string", "maxLength": 100},
                "region": {
                    "oneOf": [
                        {"type": "string", "enum": REGIONS.copy()},
                        {
                            "type": "array",
                            "minItems": 4,
                            "maxItems": 4,
                            "items": {"type": "integer", "minimum": 0, "maximum": 1000},
                        },
                    ]
                },
            },
        }
        step["expect"] = {
            "type": "object",
            "additionalProperties": False,
            "required": ["kind", "value"],
            "properties": {"kind": {"type": "string", "enum": ["page_selected"]}, "value": {"type": "string"}},
        }
        step["intent"] = {"type": "string", "maxLength": 200}


def valid_region(region):
    if region in REGIONS:
        return True
    if not isinstance(region, list) or len(region) != 4 or not all(type(n) is int and 0 <= n <= 1000 for n in region):
        return False
    x, y, w, h = region
    return w > 0 and h > 0 and x + w <= 1000 and y + h <= 1000


def validate(step):
    target = step.get("target")
    if (
        set(step) - {"type", "target", "expect", "intent"}
        or step.get("type") != "click_target"
        or not isinstance(target, dict)
        or set(target) - {"context"} != {"kind", "text", "region"}
        or not valid_region(target["region"])
        or not isinstance(step.get("intent", ""), str)
        or len(step.get("intent", "")) > 200
    ):
        raise ValueError("Invalid target preview")
    if "context" in target:
        row = target["context"]
        if target["kind"] != "text" or not isinstance(row, str) or not row.isprintable() or not 1 <= len(row) <= 100:
            raise ValueError("Invalid row context")
    text = target["text"]
    if not isinstance(text, str) or not 1 <= len(text) <= 100 or text != text.strip() or not text.isprintable():
        raise ValueError("Invalid target text")
    if target["kind"] == "page_number":
        if not re.fullmatch("[1-9][0-9]{0,5}", text) or step.get("expect") != {"kind": "page_selected", "value": text}:
            raise ValueError("Page target and expectation must agree")
    elif target["kind"] != "text" or "expect" in step or text.isdecimal():
        raise ValueError("Invalid text target")
    return dict(target)


async def preview(context, payload, token, step, bridge, ttl):
    target = validate(step)
    snapshot = current(context)
    if not snapshot or snapshot[0] != token:
        raise RuntimeError("STALE_OBSERVATION: preview unavailable; observe again")
    # Locate on the original frame. Do not enter the activation or input retry flow.
    gate = snapshot[1]
    context.metadata.pop(KEY, None)
    binding = {
        **payload,
        "expectedFrame": snapshot[4],
        "previewEpoch": snapshot[2],
        "navID": snapshot[5],
        "navClip": gate.clip,
    }
    try:
        result = await bridge("macos_observe", {**binding, "previewQuery": target}, context)
    except RuntimeError:
        result = {}
    if not result.get("ok"):
        return {
            "ok": False,
            "execution": "not_executed",
            "attempts": 0,
            "verification": "not_checked",
            "needs_observation": True,
            "message": "定位中止或观察失效，请重新观察，禁止自动改用坐标。",
        }
    if (
        not enabled(context)
        or context.metadata.get("_voice_control") is not gate
        or gate.stale
        or not gate.ready.is_set()
        or gate.target_epoch != snapshot[2]
        or context.metadata.get("_macos_batch_observation") != snapshot[3]
        or time.monotonic() - snapshot[3][2] > ttl
    ):
        raise RuntimeError("STALE_OBSERVATION: discarded preview")
    count = result.get("candidateCount")
    if result.get("ok") is not True or result.get("previewEpoch") != snapshot[2] or type(count) is not int or count < 0:
        raise RuntimeError("STALE_OBSERVATION: AX preview unavailable")
    if (
        navigation()
        and snapshot[6]
        and count == 1
        and result.get("canCommit") is True
        and result.get("source") in {"ax", "ocr"}
        and context.metadata.get("_voice_window") == snapshot[3][:2]
    ):
        commit_payload = {**binding, "navQuery": target, "targetEpoch": snapshot[2], "som": True}
        candidates = result.get("candidates")
        if isinstance(candidates, list) and candidates and isinstance(candidates[0], dict):
            commit_payload["navPoint"] = candidates[0]
        # This bridge call is deliberately not retried even on a lost reply.
        try:
            reply = await bridge("macos_nav_commit", commit_payload, context)
        except asyncio.CancelledError:
            raise
        except Exception:
            reply = {}
        if reply.get("ok") is not True or reply.get("execution") not in ("not_executed", "executed", "unknown"):
            return {
                "ok": False,
                "execution": "unknown",
                "verification": "unverified",
                "needs_observation": True,
                "message": "结果未知，只读复核，不要重试。",
            }
        if (
            gate.stale
            or not gate.ready.is_set()
            or gate.target_epoch != snapshot[2]
            or not enabled(context)
            or not navigation()
        ):
            reply.pop("postObservation", None)
            reply.pop("evidence", None)
            reply["verification"] = "unverified"
        if reply.get("verification") == "verified":
            evidence = reply.get("evidence") or {}
            if target["kind"] == "page_number":
                if evidence.get("selected_page") != target["text"] or evidence.get("list_ready") is not True:
                    reply["verification"] = "unverified"
            else:
                matched = (
                    evidence.get("target_heading") == target["text"]
                    or evidence.get("report_heading") == target["text"]
                    or evidence.get("target_selected") == target["text"]
                )
                if not matched:
                    reply["verification"] = "unverified"
        if reply.get("verification") != "verified":
            if reply.get("execution") == "executed" and reply.get("postObservation"):
                if reply.get("verification") == "unchanged":
                    reply["message"] = "已点击目标但画面未变化，请看最新截图确认，不要盲目重试。"
                elif reply.get("source") == "ocr":
                    reply["message"] = (
                        "已通过视觉定位点击目标并附带最新截图，"
                        "请看图确认结果（如仍在加载请用 wait 后再观察）。"
                    )
                else:
                    reply["message"] = "已点击目标且页面已变化，请看最新截图确认结果。"
            else:
                reply["message"] = "结果未确认，只读复核，禁止再次派发。"
        reply["needs_observation"] = not bool(reply.get("postObservation"))
        return reply
    blocked = result.get("blocked")
    if blocked == "high_risk":
        verification = "not_checked"
        message = "高风险操作已拦截，click_target 不会自动提交。"
    elif not navigation() and count == 1:
        verification = "not_checked"
        message = "只读预览，未点击，禁止自动改用坐标。"
    else:
        verification = "ambiguous"
        message = "目标不唯一、不可见或未命中，未点击；请结合候选/局部图重新定位或缩小 region。"
    out = {
        "ok": True,
        "execution": "not_executed",
        "verification": verification,
        "source": result.get("source", "ax"),
        "candidates": result.get("candidates", [])[:5],
        "detail": result.get("detail"),
        "attempts": 0,
        "preview_only": True,
        "candidate_count": count,
        "needs_observation": True,
        "message": message,
    }
    if blocked:
        out["blocked"] = blocked
    return out


async def invalidate(context):
    from crabagent.core.agent.tools.collaboration_browser import _bridge_request

    context.metadata.pop(KEY, None)
    try:
        await asyncio.wait_for(asyncio.to_thread(_bridge_request, "macos_nav_cancel", {}, context=context), timeout=0.2)
    except Exception:
        # The epoch has already changed locally. Do not block a stop on bridge loss.
        pass
