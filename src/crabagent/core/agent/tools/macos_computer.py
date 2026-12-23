"""Provider-neutral macOS computer-use tools backed by the Electron helper.

These mirror the browser computer tools but target allowlisted local macOS app
windows. All safety enforcement (opt-in, allowlist, frontmost check, secure-input
and lock-screen refusal) lives in the Electron main process and the Swift helper;
this module only validates budgets, audits, and relays typed requests.
"""

from __future__ import annotations

import asyncio
import base64
import hashlib
import io
import time
import uuid
from typing import Any

from PIL import Image

from crabagent.core.agent.tools import macos_target
from crabagent.core.agent.tools.collaboration_browser import _bridge_request, _result
from crabagent.core.agent.tools.registry import registry
from crabagent.core.computer.audit import record_browser_event
from crabagent.core.computer.game_plan import validate_game_plan
from crabagent.core.computer.session import get_session

_OBSERVATION_TTL = 30
# Slow model turns can outlast the layout snapshot. Only window-level input
# may use this grace period, after rechecking the live window/PID pair.
_WINDOW_INPUT_TTL = 90
# Marker stored as the 4th tuple element after a coordinate action consumed the layout.
_COORDINATE_SPENT = "coordinate_spent"
# Cross-turn visual checkpoint cache keyed by (session_id, branch_id).
# Allows a follow-up user turn to verify the window image is unchanged and act immediately
# without throwing a jarring STALE_OBSERVATION error on every new turn.
_SESSION_VISUAL_TTL = 300.0
_SESSION_VISUAL_MAX = 32
_SESSION_VISUAL_CACHE: dict[
    tuple[str, str], tuple[int, int, float, dict[str, Any], bytes, bytes | None, bool, bool]
] = {}


def _session_cache_key(context: Any) -> tuple[str, str] | None:
    if context is None:
        return None
    meta = getattr(context, "metadata", None)
    if not isinstance(meta, dict):
        return None
    sid = meta.get("session_id")
    if not isinstance(sid, str) or not sid:
        return None
    return (sid, str(meta.get("branch_id") or "main"))


def _image_thumb(data_url: str) -> bytes | None:
    """Downsample a data URL image to 96x60 grayscale bytes (mirrors Swift framesMatch)."""
    try:
        b64 = data_url.partition(",")[2]
        if not b64:
            return None
        raw = base64.b64decode(b64)
        with Image.open(io.BytesIO(raw)) as img:
            return img.convert("L").resize((96, 60), Image.Resampling.BILINEAR).tobytes()
    except Exception:
        return None


def _visual_frames_match(
    digest_a: bytes, thumb_a: bytes | None, digest_b: bytes, thumb_b: bytes | None
) -> bool:
    if digest_a == digest_b:
        return True
    if thumb_a is not None and thumb_b is not None and len(thumb_a) == len(thumb_b) and thumb_a:
        mean_diff = sum(abs(a - b) for a, b in zip(thumb_a, thumb_b)) / len(thumb_a)
        return mean_diff < 3.0
    return False


def _save_session_visual(
    context: Any,
    window_id: int,
    pid: int,
    ts: float,
    frame: dict[str, Any],
    digest: bytes,
    thumb: bytes | None,
    visual: bool,
    som: bool,
) -> None:
    key = _session_cache_key(context)
    if not key:
        return
    _SESSION_VISUAL_CACHE[key] = (window_id, pid, ts, frame, digest, thumb, visual, som)
    if len(_SESSION_VISUAL_CACHE) > _SESSION_VISUAL_MAX:
        oldest = min(_SESSION_VISUAL_CACHE, key=lambda k: _SESSION_VISUAL_CACHE[k][2])
        _SESSION_VISUAL_CACHE.pop(oldest, None)


def _clear_observation(context: Any) -> None:
    context.metadata.pop(macos_target.KEY, None)
    context.metadata.pop("_macos_visual_check", None)
    context.metadata.pop("_macos_batch_observation", None)
    context.metadata.pop("_macos_press_targets", None)


_LOCK_PUSH_DEDUP_SEC = 600.0
_LOCK_PUSH_RECENT: dict[str, float] = {}


def _schedule_lock_screen_push(context: Any, command: str) -> None:
    """Fire-and-forget mobile push when a macOS desktop tool hits a locked screen."""
    meta = getattr(context, "metadata", None) if context is not None else None
    session_id = str(meta.get("session_id") or "") if isinstance(meta, dict) else ""
    dedup_key = session_id or "_global_lock"
    now = time.monotonic()
    last = _LOCK_PUSH_RECENT.get(dedup_key)
    if last is not None and (now - last) < _LOCK_PUSH_DEDUP_SEC:
        return
    _LOCK_PUSH_RECENT[dedup_key] = now
    if len(_LOCK_PUSH_RECENT) > 128:
        cutoff = now - _LOCK_PUSH_DEDUP_SEC
        for key in [k for k, ts in _LOCK_PUSH_RECENT.items() if ts < cutoff]:
            _LOCK_PUSH_RECENT.pop(key, None)

    async def _send() -> None:
        try:
            from crabagent.core.push import PushNotification, load_config

            cfg = await load_config()
            url = f"{cfg.deep_link_base.rstrip('/')}/#/m" if cfg.deep_link_base else ""
            await PushNotification.send(
                "🔒 Mac 已锁屏，桌面任务已挂起",
                f"执行 {command} 时检测到 Mac 已锁屏，解锁后即可继续。",
                url=url,
                category="task_waiting",
            )
        except Exception:
            pass

    try:
        loop = asyncio.get_running_loop()
        loop.create_task(_send())
    except RuntimeError:
        pass


async def _call_bridge(command: str, payload: dict[str, Any], context: Any) -> dict[str, Any]:
    session = get_session(context)
    session.check(observe=command in {"macos_windows", "macos_observe", "macos_observe_visual", "macos_capture"})
    if context is not None and (
        gate := context.metadata.get("_voice_control") or context.metadata.get("_voice_parent")
    ):
        await gate.dispatch()
    if command == "macos_nav_commit":
        gate = context.metadata["_voice_control"]
        if gate.target_epoch != payload["previewEpoch"] or not macos_target.navigation():
            raise RuntimeError("STALE_OBSERVATION: navigation cancelled")
    elif "previewQuery" not in payload:
        payload = macos_target.prepare(context, command, payload)
    with session.track():
        value = await asyncio.to_thread(_bridge_request, command, payload, context=context)
    if isinstance(value, dict) and value.get("ok") is False:
        err = str(value.get("error") or "")
        err_lower = err.lower()
        if "session is locked" in err_lower:
            _schedule_lock_screen_push(context, command)
            return {
                **value,
                "status": "waiting_unlock",
                "retryable": False,
                "error": (
                    "SESSION_LOCKED: Mac 当前处于锁屏状态，无法执行原生桌面操作（已通知用户解锁）。"
                    "请勿重复重试 macos_* 工具；如果任务可通过 CLI / API / 协作浏览器完成请优先改道，"
                    "否则请向用户说明任务已挂起等待解锁。"
                ),
            }
        if "CURTAIN_APP_DENIED" in err:
            return {
                **value,
                "status": "blocked",
                "retryable": False,
                "error": f"{err}（隐私挂机模式下禁止操控该高敏系统应用）",
            }
    return value


def _extract_press_targets(nodes: list[dict[str, Any]]) -> dict[str, dict[str, Any]]:
    targets: dict[str, dict[str, Any]] = {}
    for node in nodes:
        signature = node.pop("_pressSignature", None)
        if isinstance(signature, dict):
            ref = uuid.uuid4().hex
            targets[ref] = signature
            node["element_ref"] = ref
    return targets


def _format_visual_observation(
    value: dict[str, Any], window_id: int, started: float, context: Any, *, prefix_text: str = ""
) -> list[dict[str, Any]]:
    data_url = value.pop("dataUrl", "")
    pid = value.get("pid")
    if not (
        value.get("ok", True) is True
        and isinstance(data_url, str)
        and data_url.partition(",")[2]
        and type(pid) is int
        and pid > 0
    ):
        raise RuntimeError(str(value.get("error") or "CAPTURE_FAILED: missing window PID or screenshot"))
    nodes = value.get("nodes")
    targets = _extract_press_targets(nodes) if isinstance(nodes, list) else {}
    stamp = (window_id, pid, time.monotonic())
    context.metadata["_macos_batch_observation"] = stamp
    context.metadata.pop("_macos_press_targets", None)
    context.metadata.pop("_macos_visual_check", None)
    frame = value.get("windowFrame")
    if frame and value.get("windowId") == window_id:
        digest = hashlib.sha256(data_url.encode()).digest()
        thumb = _image_thumb(data_url)
        visual = value.get("backend") == "macos-visual"
        som_flag = bool(value.get("somCount"))
        context.metadata["_macos_visual_check"] = (stamp, frame, digest, visual, som_flag, thumb)
        _save_session_visual(context, window_id, pid, stamp[2], frame, digest, thumb, visual, som_flag)
    if targets:
        context.metadata["_macos_press_targets"] = targets
    text = _result(macos_target.remember(context, value))
    if isinstance(value, dict) and "windowFrame" in value:
        frame = value["windowFrame"] or {}
        ox, oy = frame.get("x", 0), frame.get("y", 0)
        text += (
            "\n\n[坐标说明] 截图 1 像素 == 窗口 1 逻辑点。推荐在 macos_act / macos_click 中传 "
            'coord_space="window" 直接使用截图像素坐标（或用 coord_space="normalized" 传 0..1000 归一化坐标）；'
            f'若使用默认 global 坐标：global_x = {ox} + 像素x，global_y = {oy} + 像素y。'
        )
    if prefix_text:
        text = f"{prefix_text}\n\n[Post-action observation]\n{text}"
    return [
        {"type": "text", "text": text},
        {"type": "image_url", "image_url": {"url": data_url}, "mime": "image/jpeg"},
    ]


@registry.register(
    name="macos_activate",
    description="Bring a local macOS app to the front or launch it by bundle ID, so its windows "
    "can be inspected and operated on the user's behalf. First-time control of a new app asks "
    "the user for consent automatically. Use macos_windows afterwards to find the window.",
    parameters={
        "type": "object",
        "properties": {"bundle_id": {"type": "string"}},
        "required": ["bundle_id"],
    },
    metadata={"source": "builtin", "category": "computer"},
)
async def macos_activate(bundle_id: str, context=None) -> str:
    session = get_session(context)
    session.check()
    started = time.monotonic()
    _clear_observation(context)
    try:
        value = await _input_with_allow_flow(
            "macos_activate", {"bundleId": bundle_id}, context, "macos_activate", started
        )
    except Exception as exc:
        if not _is_stale_error(exc):
            session.failures += 1
        await record_browser_event(
            context, "action_result", action="macos_activate", decision="failed", started=started
        )
        raise RuntimeError(str(exc)) from exc
    session.record(value)
    await record_browser_event(context, "action_result", action="macos_activate", decision="executed", url="")
    return _result(value)


@registry.register(
    name="macos_windows",
    description="List on-screen macOS app windows (windowId, pid, bundleId, title, bounds). "
    "Start here to operate a local app on the user's behalf: pick a window, then macos_observe "
    "it before acting.",
    parameters={"type": "object", "properties": {}},
    metadata={"source": "builtin", "category": "computer"},
)
async def macos_windows(context=None) -> str:
    session = get_session(context)
    session.check(observe=True)
    value = await _call_bridge("macos_windows", {}, context)
    session.record(value, observe=True)
    await record_browser_event(
        context, "observed", action="macos_windows", decision="executed", url="", observation_id=""
    )
    return _result(value)


@registry.register(
    name="macos_observe",
    description="Inspect a local macOS app window's accessibility tree (roles, labels, values, "
    "frames) to plan clicks or typing on the user's behalf. Set with_screenshot=true to get a "
    "fused screenshot with Set-of-Mark (SoM) numbered boxes + AX tree in one call. Prefer "
    "macos_press_element or macos_act when a node has an element_ref or relativeFrame. macOS "
    "accessibility permission must be granted on this machine.",
    parameters={
        "type": "object",
        "properties": {
            "window_id": {"type": "integer"},
            "pid": {"type": "integer"},
            "with_screenshot": {
                "type": "boolean",
                "description": "When true, also capture the window with Set-of-Mark numbered badges in one call.",
            },
            "som": {
                "type": "boolean",
                "description": (
                    "When with_screenshot=true, draw numbered Set-of-Mark boxes on "
                    "interactive controls (default true)."
                ),
            },
        },
        "required": ["window_id", "pid"],
    },
    metadata={"source": "builtin", "category": "computer"},
)
async def macos_observe(
    window_id: int,
    pid: int,
    context=None,
    with_screenshot: bool = False,
    som: bool = True,
) -> str | list[dict[str, Any]]:
    session = get_session(context)
    session.check(observe=True)
    started = time.monotonic()
    _clear_observation(context)
    if with_screenshot:
        try:
            value = await _call_bridge("macos_observe_visual", {"windowId": window_id, "som": som}, context)
        except Exception as exc:
            if not _is_stale_error(exc):
                session.failures += 1
            await record_browser_event(
                context, "action_result", action="macos_observe_visual", decision="failed", started=started
            )
            raise RuntimeError(str(exc)) from exc
        if value.get("ok") is not True:
            if not _is_stale_error(RuntimeError(str(value.get("error", "")))):
                session.failures += 1
            raise RuntimeError(str(value.get("error") or "CAPTURE_FAILED: visual observe failed"))
        session.record(value, observe=True)
        await record_browser_event(context, "observed", action="macos_observe_visual", decision="executed", url="")
        return _format_visual_observation(value, window_id, started, context)
    try:
        value = await _call_bridge("macos_observe", {"windowId": window_id, "pid": pid}, context)
    except Exception as exc:
        if not _is_stale_error(exc):
            session.failures += 1
        await record_browser_event(context, "action_result", action="macos_observe", decision="failed", started=started)
        raise RuntimeError(str(exc)) from exc
    if value.get("ok") is not True or not isinstance(value.get("nodes"), list):
        # Window vanished, permission missing, app not running: coordination state, not a
        # page-action failure. Counting it would trip the breaker while the model recovers.
        if not _is_stale_error(RuntimeError(str(value.get("error", "")))):
            session.failures += 1
        return _result(value)
    targets = _extract_press_targets(value["nodes"])
    session.record(value, observe=True)
    context.metadata["_macos_batch_observation"] = (window_id, pid, time.monotonic())
    context.metadata["_macos_press_targets"] = targets
    await record_browser_event(context, "observed", action="macos_observe", decision="executed", url="")
    return _result(macos_target.remember(context, value))


@registry.register(
    name="macos_capture",
    description="Screenshot one local macOS app window (JPEG) to check UI state before or after "
    "acting on the user's behalf. Set som=true to overlay Set-of-Mark numbered boxes and return "
    "interactive AX nodes alongside the image. Requires Screen Recording permission.",
    parameters={
        "type": "object",
        "properties": {
            "window_id": {"type": "integer"},
            "som": {"type": "boolean", "description": "Overlay numbered Set-of-Mark boxes on interactive elements."},
        },
        "required": ["window_id"],
    },
    metadata={"source": "builtin", "category": "computer"},
)
async def macos_capture(window_id: int, context=None, som: bool = False) -> list[dict[str, Any]]:
    session = get_session(context)
    session.check(observe=True)
    started = time.monotonic()
    _clear_observation(context)
    payload: dict[str, Any] = {"windowId": window_id}
    if som:
        payload["som"] = True
    try:
        value = await _call_bridge("macos_capture", payload, context)
    except Exception as exc:
        if not _is_stale_error(exc):
            session.failures += 1
        await record_browser_event(context, "action_result", action="macos_capture", decision="failed", started=started)
        raise RuntimeError(str(exc)) from exc
    try:
        blocks = _format_visual_observation(value, window_id, started, context)
    except RuntimeError:
        if not _is_stale_error(RuntimeError(str(value.get("error", "")))):
            session.failures += 1
        raise
    session.record(value, observe=True)
    await record_browser_event(context, "observed", action="macos_capture", decision="executed", url="")
    return blocks


def _is_stale_error(exc: BaseException) -> bool:
    """Stale/coordination signals are recovered by re-observing, not page-action failures."""
    msg = str(exc)
    return any(
        tag in msg
        for tag in (
            "STALE_OBSERVATION",
            "WINDOW_NOT_FRONTMOST",
            "WINDOW_NOT_FOUND",
            "APP_NOT_ALLOWLISTED",
            "USER_TAKEOVER",
            "SESSION_LOCKED",
            "session is locked",
            "secure input is active",
            "CURTAIN_APP_DENIED",
            "BACKGROUND_AX_UNSUPPORTED",
        )
    )


async def _refresh_coordinates(
    context, window_id, pid, *, has_coord: bool = True, auto_observe_missing: bool = False
):
    """Reuse expired or cross-turn observations when live capture proves the window is unchanged.

    When ``auto_observe_missing=True`` (used by ``macos_act``), a missing or spent observation
    silently captures a fresh screenshot instead of failing with a red ``STALE_OBSERVATION`` error.
    """
    meta = context.metadata
    old = meta.get("_macos_batch_observation")
    now = time.monotonic()

    # Fast path: current turn already has a fresh observation for this window.
    if (
        old
        and old[:2] == (window_id, pid)
        and now - old[2] <= _OBSERVATION_TTL
        and (not has_coord or len(old) == 3)
    ):
        return None

    # 1. Same-turn expired observation (within 90s) with matching visual checkpoint.
    if old and old[:2] == (window_id, pid) and len(old) == 3 and now - old[2] > _OBSERVATION_TTL:
        saved = meta.get("_macos_visual_check")
        if saved and saved[0] == old:
            frame, digest, visual, som = saved[1], saved[2], saved[3], saved[4]
            thumb = saved[5] if len(saved) > 5 else None
            command = "macos_observe_visual" if visual else "macos_capture"
            value = await _call_bridge(command, {"windowId": window_id, "som": som}, context)
            if (
                meta.get("_macos_batch_observation") != old
                or value.get("pid") != pid
                or value.get("windowId") != window_id
            ):
                raise RuntimeError("STALE_OBSERVATION: observation or window identity changed; action not sent")
            if not value.get("ok") or not isinstance(value.get("dataUrl"), str) or not value["dataUrl"]:
                raise RuntimeError("STALE_OBSERVATION: cannot verify the target image; action not sent")
            get_session(context).record(value, observe=True)
            await record_browser_event(context, "observed", action=command, decision="executed", url="")
            if meta.get("_macos_batch_observation") != old:
                raise RuntimeError("STALE_OBSERVATION: concurrent observation; action not sent")
            new_url = value["dataUrl"]
            new_digest = hashlib.sha256(new_url.encode()).digest()
            new_thumb = _image_thumb(new_url)
            if (
                time.monotonic() - old[2] <= 90
                and value.get("windowFrame") == frame
                and _visual_frames_match(digest, thumb, new_digest, new_thumb)
            ):
                # Do not renew element references: their lifetime is independent of image matching.
                meta.pop("_macos_press_targets", None)
                fresh_stamp = (window_id, pid, time.monotonic())
                meta["_macos_batch_observation"] = fresh_stamp
                meta["_macos_visual_check"] = (fresh_stamp, frame, new_digest, visual, som, new_thumb)
                _save_session_visual(context, window_id, pid, fresh_stamp[2], frame, new_digest, new_thumb, visual, som)
                return None
            return _format_visual_observation(
                value,
                window_id,
                time.monotonic(),
                context,
                prefix_text="NOT_EXECUTED: 已更新快照，未执行旧坐标。请直接依据下图重新定位，无需重复截图。",
            )

    # 2. Cross-turn visual checkpoint (new user turn in the same session/branch).
    if old is None and (cache_key := _session_cache_key(context)):
        cached = _SESSION_VISUAL_CACHE.get(cache_key)
        if cached and cached[0] == window_id and cached[1] == pid and now - cached[2] <= _SESSION_VISUAL_TTL:
            _, _, _, frame, digest, thumb, visual, som = cached
            command = "macos_observe_visual" if visual else "macos_capture"
            value = await _call_bridge(command, {"windowId": window_id, "som": som}, context)
            if (
                value.get("ok")
                and value.get("pid") == pid
                and value.get("windowId") == window_id
                and value.get("dataUrl")
            ):
                get_session(context).record(value, observe=True)
                await record_browser_event(context, "observed", action=command, decision="executed", url="")
                new_url = value["dataUrl"]
                new_digest = hashlib.sha256(new_url.encode()).digest()
                new_thumb = _image_thumb(new_url)
                new_frame = value.get("windowFrame") or frame
                if not has_coord or (
                    value.get("windowFrame") == frame
                    and _visual_frames_match(digest, thumb, new_digest, new_thumb)
                ):
                    meta.pop("_macos_press_targets", None)
                    fresh_stamp = (window_id, pid, time.monotonic())
                    meta["_macos_batch_observation"] = fresh_stamp
                    meta["_macos_visual_check"] = (fresh_stamp, new_frame, new_digest, visual, som, new_thumb)
                    _save_session_visual(
                        context, window_id, pid, fresh_stamp[2], new_frame, new_digest, new_thumb, visual, som
                    )
                    return None
                return _format_visual_observation(
                    value,
                    window_id,
                    time.monotonic(),
                    context,
                    prefix_text=(
                        "NOT_EXECUTED: 页面自上次观察后已变化，已自动获取最新画面。"
                        "请直接依据下图确认坐标后再执行，无需重复观察。"
                    ),
                )

    # 3. Graceful auto-observe when macos_act is called with no fresh observation yet.
    if auto_observe_missing:
        value = await _call_bridge("macos_observe_visual", {"windowId": window_id, "som": True}, context)
        if value.get("ok") and value.get("pid") == pid and value.get("windowId") == window_id and value.get("dataUrl"):
            get_session(context).record(value, observe=True)
            await record_browser_event(context, "observed", action="macos_observe_visual", decision="executed", url="")
            if not has_coord:
                new_url = value["dataUrl"]
                fresh_stamp = (window_id, pid, time.monotonic())
                meta["_macos_batch_observation"] = fresh_stamp
                if frame := value.get("windowFrame"):
                    new_digest = hashlib.sha256(new_url.encode()).digest()
                    new_thumb = _image_thumb(new_url)
                    som_flag = bool(value.get("somCount"))
                    meta["_macos_visual_check"] = (fresh_stamp, frame, new_digest, True, som_flag, new_thumb)
                    _save_session_visual(
                        context, window_id, pid, fresh_stamp[2], frame, new_digest, new_thumb, True, som_flag
                    )
                return None
            return _format_visual_observation(
                value,
                window_id,
                time.monotonic(),
                context,
                prefix_text=(
                    "NOT_EXECUTED: 当前窗口尚无最新画面，已自动为您截取最新截图与控件标注。"
                    "请直接依据下图坐标再次调用 macos_act，无需单独调用观察工具。"
                ),
            )

    return None


async def _window_input_payload(context, window_id: int, pid: int | None = None) -> dict[str, Any]:
    """Revalidate a slow turn without renewing coordinates, AX refs or the original timestamp."""
    get_session(context).check()
    meta = context.metadata
    stamp = meta.get("_macos_batch_observation")
    if (
        stamp
        and stamp[0] == window_id
        and (pid is None or stamp[1] == pid)
        and _OBSERVATION_TTL < time.monotonic() - stamp[2] <= _WINDOW_INPUT_TTL
        and not meta.get("_voice_control")
        and not meta.get("_voice_parent")
    ):
        live = await _call_bridge("macos_windows", {}, context)
        get_session(context).check()
        if (
            live.get("ok") is True
            and meta.get("_macos_batch_observation") == stamp
            and time.monotonic() - stamp[2] <= _WINDOW_INPUT_TTL
            and any(
                w.get("windowId") == window_id and w.get("pid") == stamp[1]
                for w in live.get("windows") or []
                if isinstance(w, dict)
            )
        ):
            return {"windowId": window_id, "pid": stamp[1]}
        raise RuntimeError("STALE_OBSERVATION: window revalidation failed; action not sent")
    return _input_preconditions(context, window_id, pid, consume=False)


def _input_preconditions(
    context: Any, window_id: int, pid: int | None = None, *, consume: bool = True
) -> dict[str, Any]:
    """Validate the pending observation for an input action.

    ``consume`` controls whether a successful validation invalidates the observation:

    - Coordinate actions (click / drag / move) change the layout, so the observation is
      consumed and the model must look again before the next coordinate action.
    - Typing, key presses and scrolling do not depend on element coordinates. They keep
      the observation alive (within the TTL) so "click the field, then type" works
      without a re-observe between every keystroke. The Bridge/helper still enforce the
      allowlist, frontmost window and secure-input checks on every call.
    """
    get_session(context).check()
    observed = context.metadata.get("_macos_batch_observation")
    if not observed:
        raise RuntimeError(
            "STALE_OBSERVATION: observe or capture the target window again (no observation for this window yet)"
        )
    if observed[0] != window_id or (pid is not None and observed[1] != pid):
        raise RuntimeError(
            "STALE_OBSERVATION: observe or capture the target window again "
            f"(observation is for window {observed[0]} pid {observed[1]}, "
            f"action targets window {window_id} pid {pid})"
        )
    if time.monotonic() - observed[2] > _OBSERVATION_TTL:
        raise RuntimeError(
            "STALE_OBSERVATION: observe or capture the target window again "
            f"(observation is {int(time.monotonic() - observed[2])}s old, TTL {_OBSERVATION_TTL}s)"
        )
    if consume:
        if len(observed) > 3 and observed[3] == _COORDINATE_SPENT:
            # The previous coordinate action already spent the full observation; only
            # non-coordinate actions (type / key / scroll) may continue on it.
            raise RuntimeError(
                "STALE_OBSERVATION: observe or capture the target window again "
                "(a coordinate action already ran; the layout may have changed)"
            )
        # Keep a window-level observation (window / pid / time + marker) so a follow-up
        # type / key / scroll — which does not depend on element coordinates — still
        # works without a re-observe: "click the field, then type" is the common flow.
        context.metadata.pop("_macos_press_targets", None)
        context.metadata["_macos_batch_observation"] = (window_id, observed[1], observed[2], _COORDINATE_SPENT)
    return {"windowId": window_id, "pid": observed[1]}


async def _input_with_allow_flow(
    command: str, payload: dict[str, Any], context: Any, action: str, started: float
) -> dict[str, Any]:
    """Run one input action with automatic soft-failure recovery.

    - APP_NOT_ALLOWLISTED: ask the user to allow the app once.
    - WINDOW_NOT_FRONTMOST: the target app lost focus between observation and
      action. Auto-activate the target app, but require a new observation.
    """
    value = await _call_bridge(command, payload, context)
    error = str(value.get("error", "")) if isinstance(value, dict) else ""

    if "APP_NOT_ALLOWLISTED:" in error:
        bundle_id = error.split("APP_NOT_ALLOWLISTED:")[-1].strip().split()[0]
        approved = False
        if getattr(context, "confirm_callback", None):
            try:
                approved = await context.confirm_callback(
                    "macos_allow_app",
                    {"bundleId": bundle_id, "intent": "AI 请求获得对该应用窗口的键鼠控制权限"},
                )
            except Exception:
                approved = False
        if not approved:
            await record_browser_event(
                context,
                "action_result",
                action=action,
                decision="blocked",
                observation_id="",
                url="",
                started=started,
            )
            return {"ok": False, "error": f"用户未允许控制 {bundle_id}", "status": "blocked"}
        await _call_bridge("macos_allow_app", {"bundleId": bundle_id}, context)
        if command == "macos_activate":
            return await _call_bridge(command, payload, context)
        return {"ok": False, "status": "not_executed", "needs_observation": True}

    if "WINDOW_NOT_FRONTMOST:" in error and command != "macos_activate":
        bundle_id = (
            error.split("WINDOW_NOT_FRONTMOST:")[-1].strip().split()[0]
            if (error.split("WINDOW_NOT_FRONTMOST:")[-1].strip())
            else ""
        )
        if bundle_id:
            # Activation goes through the same gated flow (consent applies if the
            # bundle was never allowlisted). performActivate also restores/minimizes
            # window creation, so a miniaturized window comes back on screen.
            activated = await _input_with_allow_flow(
                "macos_activate", {"bundleId": bundle_id}, context, "macos_activate", started
            )
            if isinstance(activated, dict) and activated.get("ok"):
                return {"ok": False, "status": "not_executed", "needs_observation": True}

    return value


@registry.register(
    name="macos_click",
    description="Click inside a local macOS app window (buttons, links, list rows) to carry out "
    "actions the user requested, e.g. operating a chat app to send a message. Supports "
    'coord_space="window" (direct screenshot pixel coords), "normalized" (0..1000), or default '
    '"global" screen points. Prefer macos_act for multi-step sequences with automatic post-action '
    "screenshots. The app must be allowlisted and frontmost — first-time control of a new app asks "
    "the user to confirm automatically.",
    parameters={
        "type": "object",
        "properties": {
            "window_id": {"type": "integer"},
            "pid": {"type": "integer"},
            "x": {"type": "integer"},
            "y": {"type": "integer"},
            "coord_space": {"type": "string", "enum": ["global", "window", "normalized"]},
        },
        "required": ["window_id", "pid", "x", "y"],
    },
    metadata={"source": "builtin", "category": "computer"},
)
async def macos_click(
    window_id: int, pid: int, x: int, y: int, context=None, coord_space: str = "global"
) -> str | list[dict[str, Any]]:
    session = get_session(context)
    started = time.monotonic()
    if refreshed := await _refresh_coordinates(context, window_id, pid):
        return refreshed
    payload = _input_preconditions(context, window_id, pid)
    payload.update(x=x, y=y)
    if coord_space and coord_space != "global":
        payload["coordSpace"] = coord_space
    try:
        value = await _input_with_allow_flow("macos_click", payload, context, "macos_click", started)
    except Exception as exc:
        if not _is_stale_error(exc):
            session.failures += 1
        await record_browser_event(context, "action_result", action="macos_click", decision="failed", started=started)
        raise RuntimeError(str(exc)) from exc
    session.record(value)
    await record_browser_event(context, "action_result", action="macos_click", decision="executed", url="")
    return _result(value)


def _register_input_tool(
    name: str,
    description: str,
    properties: dict[str, Any],
    required: list[str],
    payload_builder,
) -> None:
    """Register a mouse/keyboard input tool sharing the standard macos flow.

    payload_builder(params, context) returns the bridge payload (windowId included
    by the caller's _input_preconditions call inside the builder).
    """

    async def _tool(context=None, **params: Any) -> str | list[dict[str, Any]]:
        session = get_session(context)
        started = time.monotonic()
        if name != "macos_press_element":
            observed = context.metadata.get("_macos_batch_observation")
            if "pid" not in params and observed and observed[0] == params.get("window_id"):
                params["pid"] = observed[1]
            if refreshed := await _refresh_coordinates(context, params.get("window_id"), params.get("pid")):
                return refreshed
        payload = payload_builder(params, context)
        try:
            value = await _input_with_allow_flow(name, payload, context, name, started)
        except Exception as exc:
            if not _is_stale_error(exc):
                session.failures += 1
            await record_browser_event(context, "action_result", action=name, decision="failed", started=started)
            raise RuntimeError(str(exc)) from exc
        decision = value.get("status", "executed" if value.get("ok") is True else "failed")
        session.record({**value, "status": decision})
        await record_browser_event(context, "action_result", action=name, decision=decision, started=started)
        return _result(value)

    _tool.__name__ = name
    registry.register(
        name=name,
        description=description,
        parameters={"type": "object", "properties": properties, "required": required},
        metadata={"source": "builtin", "category": "computer"},
    )(_tool)


def _press_payload(params: dict[str, Any], context: Any) -> dict[str, Any]:
    targets = context.metadata.get("_macos_press_targets", {})
    signature = targets.get(params["element_ref"])
    payload = _input_preconditions(context, params["window_id"], params["pid"])
    if not signature:
        raise RuntimeError("STALE_OBSERVATION: use an element_ref from a fresh macos_observe")
    out: dict[str, Any] = {**payload, "signature": signature}
    if params.get("background") is True:
        out["background"] = True
    return out


_register_input_tool(
    "macos_press_element",
    "Press an enabled native control using an element_ref from macos_observe. "
    "The reference is single-use and valid for 30 seconds in the same window and PID. "
    "Set background=true to press native controls without stealing window focus or moving the mouse; "
    "if the app does not support background AXPress, retry in the foreground. "
    "If not executed or the outcome is unknown, observe again before taking further action.",
    {
        "window_id": {"type": "integer"},
        "pid": {"type": "integer"},
        "element_ref": {"type": "string"},
        "background": {
            "type": "boolean",
            "description": "When true, invoke AXPress without bringing the window to front or moving the mouse.",
        },
    },
    ["window_id", "pid", "element_ref"],
    _press_payload,
)


_COORD_POINT = {
    "window_id": {"type": "integer"},
    "pid": {"type": "integer"},
    "x": {"type": "integer"},
    "y": {"type": "integer"},
    "coord_space": {"type": "string", "enum": ["global", "window", "normalized"]},
}
_POINT_REQUIRED = ["window_id", "pid", "x", "y"]

_GLOBAL_POINTS_NOTE = (
    ' Coordinates default to GLOBAL screen points; pass coord_space="window" for direct '
    'screenshot pixel coords or "normalized" for 0..1000 window-relative coords. The app must '
    "be allowlisted and frontmost — first-time control asks the user to confirm automatically."
)


def _point_payload_builder():
    def build(params: dict[str, Any], context: Any) -> dict[str, Any]:
        payload = _input_preconditions(context, params["window_id"], params["pid"])
        payload.update(pid=params["pid"], x=params["x"], y=params["y"])
        if params.get("coord_space") and params["coord_space"] != "global":
            payload["coordSpace"] = params["coord_space"]
        return payload

    return build


def _drag_payload_builder():
    def build(params: dict[str, Any], context: Any) -> dict[str, Any]:
        payload = _input_preconditions(context, params["window_id"], params["pid"])
        payload.update(
            pid=params["pid"],
            x=params["x"],
            y=params["y"],
            x2=params["x2"],
            y2=params["y2"],
        )
        if params.get("button") and params["button"] != "left":
            payload["button"] = params["button"]
        if params.get("coord_space") and params["coord_space"] != "global":
            payload["coordSpace"] = params["coord_space"]
        return payload

    return build


_register_input_tool(
    "macos_double_click",
    "Double-click inside a local macOS app window (open files, select words, zoom) to "
    "carry out actions the user requested." + _GLOBAL_POINTS_NOTE,
    _COORD_POINT,
    _POINT_REQUIRED,
    _point_payload_builder(),
)

_register_input_tool(
    "macos_right_click",
    "Right-click inside a local macOS app window to open context menus on the user's behalf." + _GLOBAL_POINTS_NOTE,
    _COORD_POINT,
    _POINT_REQUIRED,
    _point_payload_builder(),
)

_register_input_tool(
    "macos_move",
    "Move the mouse cursor inside a local macOS app window without clicking, to trigger "
    "hover states, tooltips or menus on the user's behalf." + _GLOBAL_POINTS_NOTE,
    _COORD_POINT,
    _POINT_REQUIRED,
    _point_payload_builder(),
)

_register_input_tool(
    "macos_drag",
    "Drag inside a local macOS app window: press at (x, y), move along an interpolated "
    "path and release at (x2, y2) — for moving windows/items, selecting text, sliders "
    "and canvas drawing." + _GLOBAL_POINTS_NOTE,
    {
        "window_id": {"type": "integer"},
        "pid": {"type": "integer"},
        "x": {"type": "integer"},
        "y": {"type": "integer"},
        "x2": {"type": "integer"},
        "y2": {"type": "integer"},
        "coord_space": {"type": "string", "enum": ["global", "window", "normalized"]},
        "button": {"type": "string", "enum": ["left", "right", "middle"]},
    },
    ["window_id", "pid", "x", "y", "x2", "y2"],
    _drag_payload_builder(),
)


@registry.register(
    name="macos_type",
    description="Type Unicode text into a local macOS app window on the user's behalf, e.g. "
    "composing a message in a chat app (max 10000 bytes). Observe the window first with "
    "macos_observe or macos_capture. Typing does not consume the observation, so it can "
    "directly follow macos_click on an input field (and macos_key / macos_scroll) without "
    "re-observing; only further coordinate clicks need a fresh observation.",
    parameters={
        "type": "object",
        "properties": {
            "window_id": {"type": "integer"},
            "text": {"type": "string"},
        },
        "required": ["window_id", "text"],
    },
    metadata={"source": "builtin", "category": "computer"},
)
async def macos_type(window_id: int, text: str, context=None) -> str:
    # Typing does not depend on element coordinates, so it keeps the observation alive
    # (see _input_preconditions): "click the field, then type" must not require a
    # re-observe between the two steps.
    payload = await _window_input_payload(context, window_id)
    return _result(await _type_input(payload, text, context))


async def _type_input(payload: dict[str, Any], text: str, context: Any) -> dict[str, Any]:
    session = get_session(context)
    started = time.monotonic()
    payload["text"] = text[:10_000]
    try:
        value = await _input_with_allow_flow("macos_type", payload, context, "macos_type", started)
    except Exception as exc:
        if not _is_stale_error(exc):
            session.failures += 1
        await record_browser_event(context, "action_result", action="macos_type", decision="failed", started=started)
        raise RuntimeError(str(exc)) from exc
    session.record(value)
    await record_browser_event(context, "action_result", action="macos_type", decision="executed", url="")
    return value


@registry.register(
    name="macos_key",
    description="Press a named key or modifier combo in a local macOS app window on the "
    'user\'s behalf, e.g. "return" to send a composed message, "cmd+c"/"cmd+v" for '
    'copy/paste, "shift+down" to extend a text selection. Supported modifiers: cmd, '
    "ctrl, alt, shift. Cmd+Tab and Cmd+Q are refused by design.",
    parameters={
        "type": "object",
        "properties": {
            "window_id": {"type": "integer"},
            "key": {"type": "string"},
        },
        "required": ["window_id", "key"],
    },
    metadata={"source": "builtin", "category": "computer"},
)
async def macos_key(window_id: int, key: str, context=None) -> str:
    session = get_session(context)
    started = time.monotonic()
    # Key presses do not depend on element coordinates; keep the observation alive.
    payload = await _window_input_payload(context, window_id)
    payload["key"] = key
    try:
        value = await _input_with_allow_flow("macos_key", payload, context, "macos_key", started)
    except Exception as exc:
        if not _is_stale_error(exc):
            session.failures += 1
        await record_browser_event(context, "action_result", action="macos_key", decision="failed", started=started)
        raise RuntimeError(str(exc)) from exc
    session.record(value)
    await record_browser_event(context, "action_result", action="macos_key", decision="executed", url="")
    return _result(value)


@registry.register(
    name="macos_hold_game_keys",
    description="Hold 1-4 game keys in a focused local macOS window for 1-1000 ms. "
    "Requires a fresh observation of the same window and PID. Releases are best effort; "
    "process crashes and system failures cannot guarantee key-up.",
    parameters={
        "type": "object",
        "properties": {
            "window_id": {"type": "integer"},
            "pid": {"type": "integer"},
            "keys": {"type": "array", "items": {"type": "string"}},
            "duration_ms": {"type": "integer"},
        },
        "required": ["window_id", "pid", "keys", "duration_ms"],
    },
    metadata={"source": "builtin", "category": "computer"},
)
async def macos_hold_game_keys(window_id: int, pid: int, keys: list[str], duration_ms: int, context=None) -> str:
    validate_game_plan([{"type": "hold_keys", "keys": keys, "duration_ms": duration_ms}])
    if type(window_id) is not int or window_id <= 0 or type(pid) is not int or pid <= 0:
        raise ValueError("window_id and pid must be positive integers")
    session = get_session(context)
    observation = context.metadata.get("_macos_batch_observation")
    if not observation or observation[:2] != (window_id, pid) or time.monotonic() - observation[2] > _OBSERVATION_TTL:
        raise RuntimeError("STALE_OBSERVATION: observe the target window and pid first")
    started = time.monotonic()
    payload = _input_preconditions(context, window_id)
    action_id = str(uuid.uuid4())
    payload.update(pid=pid, keys=keys, duration_ms=duration_ms, action_id=action_id)
    try:
        # Do not auto-activate or retry: an ambiguous result may already have injected keys.
        value = await _call_bridge("macos_hold_game_keys", payload, context)
    except asyncio.CancelledError:
        try:
            await asyncio.shield(
                asyncio.to_thread(_bridge_request, "macos_cancel_game_keys", {"action_id": action_id}, context=context)
            )
        except Exception:
            pass
        raise
    except Exception as exc:
        if not _is_stale_error(exc):
            session.failures += 1
        await record_browser_event(
            context, "action_result", action="macos_hold_game_keys", decision="failed", started=started
        )
        raise
    if not value.get("ok"):
        if not _is_stale_error(RuntimeError(str(value.get("error", "")))):
            session.failures += 1
    else:
        session.record(value)
    await record_browser_event(
        context,
        "action_result",
        action="macos_hold_game_keys",
        decision="executed" if value.get("ok") else "failed",
        started=started,
    )
    return _result(value)


@registry.register(
    name="macos_game_plan",
    description="Execute a bounded sequence of game key holds and waits in one focused macOS "
    "window. Requires a fresh observation of the same window and PID. Key releases are best "
    "effort and cannot be guaranteed after process or system failure. Requires bridge support.",
    parameters={
        "type": "object",
        "properties": {
            "window_id": {"type": "integer"},
            "pid": {"type": "integer"},
            "steps": {"type": "array", "items": {"type": "object"}},
        },
        "required": ["window_id", "pid", "steps"],
    },
    metadata={"source": "builtin", "category": "computer"},
)
async def macos_game_plan(window_id: int, pid: int, steps: list[dict[str, Any]], context=None) -> str:
    plan = validate_game_plan(steps)
    if type(window_id) is not int or window_id <= 0 or type(pid) is not int or pid <= 0:
        raise ValueError("window_id and pid must be positive integers")
    session = get_session(context)
    observation = context.metadata.get("_macos_batch_observation")
    if not observation or observation[:2] != (window_id, pid) or time.monotonic() - observation[2] > _OBSERVATION_TTL:
        raise RuntimeError("STALE_OBSERVATION: observe the target window and pid first")
    started = time.monotonic()
    payload = _input_preconditions(context, window_id)
    action_id = str(uuid.uuid4())
    normalized = [
        {
            "type": step.kind,
            "duration_ms": step.duration_ms,
            **({"keys": list(step.keys)} if step.kind == "hold_keys" else {}),
        }
        for step in plan.steps
    ]
    payload.update(pid=pid, steps=normalized, action_id=action_id)
    try:
        # Never retry: the helper may have already posted input.
        value = await _call_bridge("macos_game_plan", payload, context)
    except asyncio.CancelledError:
        try:
            await asyncio.shield(
                asyncio.to_thread(_bridge_request, "macos_cancel_game_keys", {"action_id": action_id}, context=context)
            )
        except Exception:
            pass
        raise
    except Exception as exc:
        if not _is_stale_error(exc):
            session.failures += 1
        await record_browser_event(
            context, "action_result", action="macos_game_plan", decision="failed", started=started
        )
        raise
    if value.get("ok"):
        session.record(value)
    else:
        session.failures += 1
    await record_browser_event(
        context,
        "action_result",
        action="macos_game_plan",
        decision="executed" if value.get("ok") else "failed",
        started=started,
    )
    return _result(value)


@registry.register(
    name="macos_scroll",
    description="Scroll inside a local macOS app window on the user's behalf. Positive amounts "
    "scroll down (-2000..2000 pixels). By default the scroll happens at the window center; "
    "pass x/y (GLOBAL screen points, same conversion as macos_click) to scroll at a specific "
    "spot, e.g. inside a nested scrollable area.",
    parameters={
        "type": "object",
        "properties": {
            "window_id": {"type": "integer"},
            "amount": {"type": "integer"},
            "x": {"type": "integer"},
            "y": {"type": "integer"},
        },
        "required": ["window_id", "amount"],
    },
    metadata={"source": "builtin", "category": "computer"},
)
async def macos_scroll(window_id: int, amount: int, context=None, x: int | None = None, y: int | None = None) -> str:
    session = get_session(context)
    started = time.monotonic()
    # Scrolling keeps the observation alive so scroll-then-type flows work; the model
    # still re-observes before the next coordinate click.
    payload = (
        await _window_input_payload(context, window_id)
        if x is None and y is None
        else _input_preconditions(context, window_id, consume=False)
    )
    payload["amount"] = max(-2000, min(2000, amount))
    if x is not None and y is not None:
        payload["x"] = x
        payload["y"] = y
    try:
        value = await _input_with_allow_flow("macos_scroll", payload, context, "macos_scroll", started)
    except Exception as exc:
        if not _is_stale_error(exc):
            session.failures += 1
        await record_browser_event(context, "action_result", action="macos_scroll", decision="failed", started=started)
        raise RuntimeError(str(exc)) from exc
    session.record(value)
    await record_browser_event(context, "action_result", action="macos_scroll", decision="executed", url="")
    return _result(value)


@registry.register(
    name="macos_click_and_type",
    description="Click an observed text field and type text in one operation. Use after "
    "macos_observe or macos_capture of the same window. Coordinates are global screen "
    "points. This does not press Enter or submit; inspect again before further actions. "
    "Existing application permissions and secure input restrictions apply.",
    parameters={
        "type": "object",
        "properties": {**_COORD_POINT, "text": {"type": "string"}},
        "required": ["window_id", "pid", "x", "y", "text"],
    },
    metadata={"source": "builtin", "category": "computer"},
)
async def macos_click_and_type(window_id: int, pid: int, x: int, y: int, text: str, context=None) -> str:
    import json

    if not text or any(char in text for char in "\r\n\t") or len(text.encode("utf-8")) > 10_000:
        raise ValueError("Text must be nonempty, single-line and at most 10000 bytes")
    observation = context.metadata.get("_macos_batch_observation")
    click = json.loads(await macos_click(window_id, pid, x, y, context=context))
    if click.get("ok") is not True or click.get("status") in {"failed", "blocked"} or click.get("error"):
        return _result({"click": click, "type": {"status": "not_executed"}, "needs_observation": True})
    # The click consumed the observation. Only this compound action may continue.
    typed = await _type_input({"windowId": window_id, "pid": observation[1]}, text, context)
    return _result({"click": click, "type": typed, "needs_observation": True})


@registry.register(
    name="macos_act",
    description="Execute a 1..6 step macro sequence inside a local macOS app window in one fast "
    "roundtrip (click, double_click, right_click, move, drag, press_element, type, key, scroll, "
    'wait). Defaults to coord_space="window" (direct screenshot pixel coords — no manual '
    "windowFrame addition needed) and observe_after=true (automatically returns the fresh "
    "Set-of-Mark screenshot and AX nodes after the sequence completes, saving a separate capture "
    "turn). The post-action screenshot waits for the page to settle (two identical frames, up to "
    "3s) and reports settledMs; settled=false means it gave up waiting. A settled frame can still "
    "show a loading spinner — inspect the image, and if content is still loading use a wait step "
    "and re-observe before deciding anything. Stops immediately if the user moves the physical "
    "mouse or double-presses Esc.",
    parameters={
        "type": "object",
        "properties": {
            "window_id": {"type": "integer"},
            "pid": {"type": "integer"},
            "coord_space": {
                "type": "string",
                "enum": ["window", "global", "normalized"],
                "description": 'Coordinate space for pointer steps (default "window": direct screenshot pixel coords).',
            },
            "observe_after": {
                "type": "boolean",
                "description": (
                    "Automatically return a fresh SoM screenshot + AX nodes after "
                    "the sequence (default true)."
                ),
            },
            "som": {
                "type": "boolean",
                "description": "Draw Set-of-Mark numbered boxes on the post-action screenshot (default true).",
            },
            "steps": {
                "type": "array",
                "minItems": 1,
                "maxItems": 6,
                "items": {
                    "type": "object",
                    "properties": {
                        "type": {
                            "type": "string",
                            "enum": [
                                "click",
                                "double_click",
                                "right_click",
                                "move",
                                "drag",
                                "press_element",
                                "type",
                                "key",
                                "scroll",
                                "wait",
                            ],
                        },
                        "x": {"type": "integer"},
                        "y": {"type": "integer"},
                        "x2": {"type": "integer"},
                        "y2": {"type": "integer"},
                        "element_ref": {"type": "string"},
                        "text": {"type": "string"},
                        "key": {"type": "string"},
                        "amount": {"type": "integer"},
                        "duration_ms": {"type": "integer"},
                        "coord_space": {"type": "string", "enum": ["window", "global", "normalized"]},
                    },
                    "required": ["type"],
                },
            },
        },
        "required": ["window_id", "pid", "steps"],
    },
    metadata={"source": "builtin", "category": "computer"},
)
async def macos_act(
    window_id: int,
    pid: int,
    steps: list[dict[str, Any]],
    context=None,
    coord_space: str = "window",
    observe_after: bool = True,
    som: bool = True,
    observation_id: str | None = None,
) -> str | list[dict[str, Any]]:
    if not isinstance(steps, list) or not 1 <= len(steps) <= 6:
        raise ValueError("steps must contain between 1 and 6 actions")
    if context is not None and context.metadata.get("_voice_control") and len(steps) > 1:
        raise ValueError("语音操作每次 macos_act 只允许一个步骤，以便用户随时插话。请分步执行。")
    if observation_id is not None or any(
        s.get("type") == "click_target" or "target" in s or "expect" in s for s in steps
    ):
        if len(steps) != 1 or coord_space != "window" or not macos_target.current(context):
            raise ValueError("Semantic preview requires one step and a fresh voice observation")
        payload = _input_preconditions(context, window_id, pid, consume=False)
        started = time.monotonic()
        session = get_session(context)
        result = await macos_target.preview(context, payload, observation_id, steps[0], _call_bridge, _OBSERVATION_TTL)
        post = result.pop("postObservation", None)
        detail = result.pop("detail", None)
        decision = result["execution"]
        session.record(result, observe=decision == "not_executed")
        await record_browser_event(context, "action_result", action="macos_act", decision=decision, started=started)
        _clear_observation(context)
        if post and post.get("pid") == pid and post.get("windowId") == window_id:
            return _format_visual_observation(post, window_id, started, context, prefix_text=_result(result))
        if isinstance(detail, str) and detail.startswith("data:image/jpeg;base64,"):
            return [
                {"type": "text", "text": _result(result)},
                {"type": "image_url", "image_url": {"url": detail}, "mime": "image/jpeg"},
            ]
        return _result(result)
    session = get_session(context)
    started = time.monotonic()
    has_press = any(s.get("type") == "press_element" for s in steps)
    has_coord = any(s.get("type") in {"click", "double_click", "right_click", "move", "drag"} for s in steps)
    has_coord_or_press = has_coord or has_press
    stamp = context.metadata.get("_macos_batch_observation")
    window_only = all(
        s.get("type") in {"key", "type", "wait", "scroll"} and "x" not in s and "y" not in s
        for s in steps
    )
    if window_only and stamp and stamp[:2] == (window_id, pid):
        payload = await _window_input_payload(context, window_id, pid)
    else:
        if not has_press:
            if refreshed := await _refresh_coordinates(
                context, window_id, pid, has_coord=has_coord, auto_observe_missing=True
            ):
                return refreshed
        payload = _input_preconditions(context, window_id, pid, consume=has_coord_or_press)
    targets = context.metadata.get("_macos_press_targets", {})

    resolved_steps: list[dict[str, Any]] = []
    for step in steps:
        item = dict(step)
        if item.get("type") == "press_element":
            ref = item.pop("element_ref", None)
            sig = targets.get(ref) if isinstance(ref, str) else None
            if not sig:
                raise RuntimeError("STALE_OBSERVATION: use an element_ref from a fresh macos_observe")
            item["signature"] = sig
        if item.get("type") == "type" and isinstance(item.get("text"), str):
            item["text"] = item["text"][:10_000]
        if item.get("type") == "scroll" and isinstance(item.get("amount"), int):
            item["amount"] = max(-2000, min(2000, item["amount"]))
        if "coord_space" in item:
            item["coordSpace"] = item.pop("coord_space")
        resolved_steps.append(item)

    payload.update(
        steps=resolved_steps,
        coordSpace=coord_space,
        observeAfter=observe_after,
        som=som,
    )
    try:
        value = await _input_with_allow_flow("macos_act", payload, context, "macos_act", started)
    except Exception as exc:
        if not _is_stale_error(exc):
            session.failures += 1
        await record_browser_event(context, "action_result", action="macos_act", decision="failed", started=started)
        raise RuntimeError(str(exc)) from exc

    post_obs = value.pop("postObservation", None) if isinstance(value, dict) else None
    decision = value.get("status", "executed" if value.get("ok") is True else "failed")
    if value.get("status") != "takeover":
        session.record({**value, "status": decision})
    await record_browser_event(context, "action_result", action="macos_act", decision=decision, started=started)

    if isinstance(post_obs, dict) and post_obs.get("dataUrl"):
        summary = _result({**value, "needs_observation": False})
        try:
            return _format_visual_observation(post_obs, window_id, time.monotonic(), context, prefix_text=summary)
        except RuntimeError:
            pass
    return _result(value)


@registry.register(
    name="macos_annotate",
    description="Draw clean, transparent click-through visual annotations directly on the user's "
    "Mac screen (boxes, highlights, circles, and frosted summary cards) without touching their "
    "mouse or keyboard. IMPORTANT BEST PRACTICES: "
    "(1) When boxing or highlighting text/paragraphs inside a window, ALWAYS pass `window_id` plus "
    "`match_text` (and optional `match_end_text` for multi-line paragraphs) — macOS on-device "
    "Vision OCR automatically snaps the box to the EXACT text pixel bounds instead of guessing coordinates! "
    "(2) When writing a multi-point summary or note in a blank margin, ALWAYS use ONE `kind=\"card\"` "
    "with `title`, `bullets` (or `body`), and optional `footer` — NEVER stack multiple `kind=\"text\"` pills! "
    "Pass an empty list `[]` to clear existing annotations. Users can also double-press Esc anytime to dismiss.",
    parameters={
        "type": "object",
        "properties": {
            "window_id": {
                "type": "integer",
                "description": (
                    "Target window ID (required for Vision OCR match_text snapping "
                    "and window/normalized coords)."
                ),
            },
            "coord_space": {
                "type": "string",
                "enum": ["window", "global", "normalized"],
                "description": 'Coordinate space when using explicit x/y (default "window" if window_id is given).',
            },
            "ttl_seconds": {
                "type": "number",
                "description": "Seconds before auto-dismiss (1..120; default 15 for highlights, 30 for summary cards).",
            },
            "annotations": {
                "type": "array",
                "maxItems": 12,
                "items": {
                    "type": "object",
                    "properties": {
                        "kind": {
                            "type": "string",
                            "enum": ["box", "highlight", "circle", "card", "text"],
                            "description": (
                                '"box"/"highlight"/"circle" for marking UI/text; '
                                '"card" for rich multi-line summary notes.'
                            ),
                        },
                        "match_text": {
                            "type": "string",
                            "description": (
                                "Preferred for text/paragraph boxes: starting text substring "
                                "to snap via macOS Vision OCR."
                            ),
                        },
                        "match_end_text": {
                            "type": "string",
                            "description": (
                                "Optional ending text substring to box an entire multi-line "
                                "paragraph from match_text through match_end_text."
                            ),
                        },
                        "x": {"type": "integer", "description": "Fallback or card anchor X coordinate."},
                        "y": {"type": "integer", "description": "Fallback or card anchor Y coordinate."},
                        "width": {"type": "integer", "description": "Box width or card width (default 304 for card)."},
                        "height": {"type": "integer", "description": "Box height (auto-calculated for card)."},
                        "label": {"type": "string", "description": "Short tag badge for box/circle/highlight."},
                        "title": {"type": "string", "description": 'Card header title (for kind="card").'},
                        "body": {"type": "string", "description": 'Card paragraph text (for kind="card" or "text").'},
                        "bullets": {
                            "type": "array",
                            "items": {"type": "string"},
                            "description": 'Bullet list items (for kind="card", up to 10 items).',
                        },
                        "footer": {
                            "type": "string",
                            "description": 'Optional tinted takeaway/warning footer bar (for kind="card").',
                        },
                        "color": {
                            "type": "string",
                            "enum": ["blue", "orange", "green", "red", "purple", "neutral"],
                            "description": "Accent color theme (e.g. blue=info, green=key fact, orange/red=warning).",
                        },
                    },
                },
            },
        },
        "required": ["annotations"],
    },
    metadata={"source": "builtin", "category": "computer"},
)
async def macos_annotate(
    annotations: list[dict[str, Any]],
    context=None,
    window_id: int | None = None,
    coord_space: str | None = None,
    ttl_seconds: float | None = None,
) -> str:
    if not annotations:
        value = await _call_bridge("macos_overlay_clear", {}, context)
        return _result(value)
    if len(annotations) > 12:
        raise ValueError("annotations supports at most 12 items")
    space = coord_space or ("window" if window_id is not None else "global")
    has_card = any((a.get("kind") or "").lower() == "card" for a in annotations)
    default_ttl = 30.0 if has_card else 15.0
    effective_ttl = max(1.0, min(120.0, float(default_ttl if ttl_seconds is None else ttl_seconds)))
    payload: dict[str, Any] = {
        "annotations": annotations,
        "coordSpace": space,
        "ttlSeconds": effective_ttl,
    }
    if window_id is not None:
        payload["windowId"] = window_id
    value = await _call_bridge("macos_overlay_annotate", payload, context)
    return _result(value)
