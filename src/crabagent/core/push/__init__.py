"""Push notification channel (Bark / ntfy).

Provides:
- PushNotification — facade for sending (mirrors WeChatNotification style)
- notify_task_event — hook wired into the task event broadcaster so terminal
  and waiting_user task transitions push to the phone automatically
- Config lives in the ``app_settings`` table under key ``push_config``.

This channel is independent of WeChat: both can be enabled at the same time
and are dispatched in parallel by the notification router.
"""

from __future__ import annotations

import asyncio
import logging
import time

from crabagent.core.push.client import PushError, PushPayload, send_bark, send_ntfy
from crabagent.core.push.config import PushConfig, load_config, save_config

logger = logging.getLogger(__name__)

__all__ = [
    "PushConfig",
    "desktop_deep_link",
    "request_deep_link",
    "task_deep_link",
    "PushNotification",
    "PushError",
    "PushPayload",
    "load_config",
    "save_config",
    "notify_task_event",
]

# (task_id, status) -> last push timestamp; in-memory, best-effort dedup.
_recent: dict[tuple[str, str], float] = {}
# request_key -> last push timestamp. Dedups between the creation-time push
# (fires for ALL requests, incl. chat-level ask_question without a task) and
# the task_updated waiting_user push.
_pushed_keys: dict[str, float] = {}
_DEDUP_WINDOW = 600.0  # 10 minutes


def _mark_pushed(key: str) -> None:
    now = time.monotonic()
    _pushed_keys[key] = now
    if len(_pushed_keys) > 256:
        cutoff = now - _DEDUP_WINDOW
        for k in [k for k, ts in _pushed_keys.items() if ts < cutoff]:
            _pushed_keys.pop(k, None)


def _key_recently_pushed(key: str) -> bool:
    ts = _pushed_keys.get(key)
    return bool(ts and time.monotonic() - ts < _DEDUP_WINDOW)


async def notify_request_created(
    request_key: str,
    request_type: str,
    title: str,
    body: str = "",
    session_id: str = "",
) -> None:
    """Fire-and-forget push for a newly created user-participation request.

    Called from confirm.py / input.py at creation time so that chat-level
    requests (ask_question / tool approval, which have no task_id and never
    emit task_updated) also reach the phone. Deep links straight to the
    request card: <deep_link_base>/#/m/approve/<request_key>.
    """
    cfg = await load_config()
    if not cfg.enabled or not cfg.notify_task_waiting:
        return
    label = {
        "approval": "批准请求",
        "choice": "选择请求",
        "input": "提问",
        "human_step": "人工步骤",
        "review": "结果确认",
    }.get(request_type, "请求")
    host = await _resolve_desktop_host(cfg)
    url = request_deep_link(cfg, request_key, session_id=session_id, desktop_host=host)
    _mark_pushed(request_key)
    await PushNotification.send(
        f"⏸ Agent {label}",
        body or title,
        url=url,
        category="task_waiting",
    )


class PushNotification:
    """Send push notifications via the configured provider (Bark/ntfy)."""

    @staticmethod
    async def send(
        title: str,
        body: str = "",
        url: str = "",
        category: str = "",
    ) -> bool:
        """Send one notification. Returns ``False`` when disabled/misconfigured.

        Never raises: failures are logged so callers can fire-and-forget.
        """
        cfg = await load_config()
        if not cfg.enabled:
            return False

        # Per-category toggles
        if category == "task_done" and not cfg.notify_task_done:
            return False
        if category == "task_waiting" and not cfg.notify_task_waiting:
            return False
        if category == "scheduled_task" and not cfg.notify_schedule_result:
            return False
        if category == "email" and not cfg.notify_email_summary:
            return False

        payload = PushPayload(
            title=title,
            body=body,
            url=url or cfg.deep_link_base,
            category=category,
            sound=cfg.sound,
            time_sensitive=cfg.time_sensitive,
        )
        try:
            if cfg.provider == "ntfy":
                await send_ntfy(cfg.ntfy_server, cfg.ntfy_topic, payload)
            else:
                await send_bark(cfg.bark_server, cfg.bark_device_key, payload)
        except PushError as e:
            logger.warning("[PushNotify] %s send failed: %s", cfg.provider, e)
            return False
        logger.info("[PushNotify] sent via %s: category=%s, title=%s", cfg.provider, category, title)
        return True

    @staticmethod
    async def send_task_done(task: dict) -> bool:
        """Push a task terminal-state notification (done/partial/failed/cancelled)."""
        status = task.get("status", "")
        emoji = {"done": "✅", "partial": "🟡", "failed": "❌", "cancelled": "⚪️"}.get(status, "🔔")
        label = {"done": "完成", "partial": "部分完成", "failed": "失败", "cancelled": "已取消"}.get(status, status)
        title = f"{emoji} 任务{label}"
        body = task.get("title", "未知任务")
        summary = task.get("result_summary") or task.get("warning_summary") or ""
        if summary:
            body += f"\n{summary[:300]}"
        cfg = await load_config()
        host = await _resolve_desktop_host(cfg)
        link = task_deep_link(cfg, str(task.get("task_id") or task.get("id") or ""), desktop_host=host)
        return await PushNotification.send(title, body, url=link, category="task_done")

    @staticmethod
    async def send_task_waiting(task: dict, deep_link: str = "") -> bool:
        """Push a time-sensitive 'task is waiting for you' notification.

        ``deep_link`` — optional ``#/m/approve/<request_key>`` URL so tapping
        the notification lands directly on the approval/question card.
        """
        title = "⏸ 任务在等你"
        body = task.get("title", "未知任务")
        return await PushNotification.send(title, body, url=deep_link, category="task_waiting")


async def _latest_pending_request_info(task_id: str) -> tuple[str, str]:
    """Return ``(request_key, session_id)`` of the newest pending TaskRequest for a task.

    Best-effort: any failure (bad id, DB down) returns ("", "") and the push falls
    back to the generic deep_link_base.
    """
    try:
        from sqlalchemy import select

        from crabagent.core.database import TaskRequest, async_session_factory

        async with async_session_factory() as db:
            result = await db.execute(
                select(TaskRequest.request_key, TaskRequest.session_id)
                .where(TaskRequest.task_id == int(task_id), TaskRequest.status == "pending")
                .order_by(TaskRequest.id.desc())
                .limit(1)
            )
            row = result.first()
            if not row:
                return "", ""
            return str(row[0] or ""), str(row[1] or "")
    except Exception:
        return "", ""


async def _latest_pending_request_key(task_id: str) -> str:
    key, _ = await _latest_pending_request_info(task_id)
    return key


def _extract_host(raw_url: str) -> str:
    from urllib.parse import urlparse

    url = (raw_url or "").strip()
    if not url:
        return ""
    parsed = urlparse(url if "://" in url else f"https://{url}")
    return (parsed.hostname or "").strip()


async def _resolve_desktop_host(cfg: PushConfig) -> str:
    """Best-effort desktop host tag so multi-Mac iOS setups jump to the right Mac."""
    if cfg.deep_link_target != "native":
        return ""
    try:
        from crabagent.core.database import async_session_factory
        from crabagent.serve.api.pairing import load_link_config

        async with async_session_factory() as db:
            link_cfg = await load_link_config(db)
        candidates = [link_cfg.server_url, *link_cfg.extra_urls]
        hosts = [_extract_host(u) for u in candidates]
        hosts = [h for h in hosts if h]
        # Prefer MagicDNS/domain hostnames over bare IPs (matches iOS PairingView).
        for h in hosts:
            if not all(ch.isdigit() or ch == "." for ch in h):
                return h
        if hosts:
            return hosts[0]
    except Exception:
        pass
    return _extract_host(cfg.deep_link_base)


def desktop_deep_link(cfg: PushConfig, *, desktop_host: str = "") -> str:
    """Deep link to the paired desktop overview (native Desktop tab or /m console)."""
    from urllib.parse import quote

    if cfg.deep_link_target == "native" and cfg.native_scheme:
        base = f"{cfg.native_scheme}://desktop"
        if desktop_host:
            return f"{base}?desktop={quote(desktop_host, safe='')}"
        return base
    return cfg.deep_link_base.rstrip("/") + "/#/m" if cfg.deep_link_base else ""


def request_deep_link(
    cfg: PushConfig,
    request_key: str,
    *,
    session_id: str = "",
    desktop_host: str = "",
) -> str:
    """Deep link for a pending request.

    ``native`` → ``<scheme>://task?request=<key>`` (with optional ``&session=``
    and ``&desktop=`` so multi-Mac iOS setups switch to the right Mac and can
    fall back to the session if the approval already expired). ``web`` (default)
    → the existing ``/m`` console URL so browser-only users are unaffected.
    Falls back to web when the native scheme is not configured.
    """
    from urllib.parse import quote

    if cfg.deep_link_target == "native" and cfg.native_scheme:
        params = [f"request={quote(request_key, safe='')}"]
        if session_id:
            params.append(f"session={quote(session_id, safe='')}")
        if desktop_host:
            params.append(f"desktop={quote(desktop_host, safe='')}")
        return f"{cfg.native_scheme}://task?" + "&".join(params)
    if not cfg.deep_link_base:
        return ""
    return cfg.deep_link_base.rstrip("/") + "/#/m/approve/" + request_key


def task_deep_link(cfg: PushConfig, task_id: str, *, desktop_host: str = "") -> str:
    """Deep link for a finished/failed task. Native → the app's task page; web → the console root."""
    from urllib.parse import quote

    if cfg.deep_link_target == "native" and cfg.native_scheme:
        url = f"{cfg.native_scheme}://task?id={quote(task_id, safe='')}"
        if desktop_host:
            url += f"&desktop={quote(desktop_host, safe='')}"
        return url
    return cfg.deep_link_base.rstrip("/") + "/#/m" if cfg.deep_link_base else ""


async def _waiting_deep_link(task_id: str) -> str:
    """Build the deep link for the newest pending request of ``task_id``."""
    cfg = await load_config()
    key, sid = await _latest_pending_request_info(task_id)
    host = await _resolve_desktop_host(cfg)
    if not key:
        return task_deep_link(cfg, task_id, desktop_host=host)
    return request_deep_link(cfg, key, session_id=sid, desktop_host=host)


def notify_task_event(event_type: str, data: dict) -> None:
    """Fire-and-forget push for task domain events.

    Designed to be chained after the SSE broadcaster in
    ``serve/app.py::_broadcast_task_event``. Sync on purpose (the broadcaster
    interface is sync); the actual network call is scheduled as a task.

    Pushes only state transitions users care about:
    - terminal states (done/partial/failed/cancelled) → task_done push
    - waiting_user → time-sensitive "waiting for you" push
    Repeats of the same (task_id, status) within 10 minutes are dropped so the
    completion-service's richer re-broadcast does not double-push.
    """
    if event_type != "task_updated":
        return
    status = str(data.get("status") or "")
    task_id = str(data.get("task_id") or "")
    if status not in ("done", "partial", "failed", "cancelled", "waiting_user") or not task_id:
        return

    now = time.monotonic()
    key = (task_id, status)
    last = _recent.get(key)
    if last and now - last < _DEDUP_WINDOW:
        return
    _recent[key] = now
    # Prune old entries occasionally
    if len(_recent) > 256:
        cutoff = now - _DEDUP_WINDOW
        for k in [k for k, ts in _recent.items() if ts < cutoff]:
            _recent.pop(k, None)

    async def _run() -> None:
        try:
            if status == "waiting_user":
                # Dedup: if the newest pending request for this task was
                # already pushed at creation time (notify_request_created),
                # don't push again for the same user-attention moment.
                latest_key = await _latest_pending_request_key(task_id)
                if latest_key and _key_recently_pushed(latest_key):
                    return
                link = await _waiting_deep_link(task_id)
                await PushNotification.send_task_waiting(data, deep_link=link)
            else:
                await PushNotification.send_task_done(data)
        except Exception:
            logger.debug("task push failed (non-fatal)", exc_info=True)

    try:
        asyncio.get_running_loop().create_task(_run())
    except RuntimeError:
        # No running loop (shouldn't happen — broadcaster runs inside serve loop)
        logger.debug("notify_task_event called without running loop; dropped")
