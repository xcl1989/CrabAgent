"""Cloud Code Assist API client — Antigravity flavour.

Google serves individual / AI Pro / AI Ultra accounts through the
**Antigravity** client only (Gemini CLI logins were retired 2026-06-18). The
wire protocol is the same ``v1internal`` Code Assist API, but on a different
host and behind a client fingerprint Google recognises:

    POST {daily}/v1internal:loadCodeAssist        metadata {ideType: ANTIGRAVITY}
    POST {daily}/v1internal:onboardUser            snake_case body, Node.js UA
    POST {daily}/v1internal:retrieveUserQuota      per-model quota buckets
    POST {daily}/v1internal:streamGenerateContent  SSE stream (JSON array of responses)

Every request is authenticated with the OAuth access token as a Bearer and
carries the ``User-Agent`` of the Antigravity Hub (version + changelist), which
Google gates newer models on. Mirrors CLIProxyAPI's
``internal/auth/antigravity`` and ``internal/misc/antigravity_version.go``.
"""

from __future__ import annotations

import asyncio
import json
import logging
import time
from collections.abc import AsyncIterator, Iterator
from dataclasses import dataclass
from typing import Any

import httpx

from crabagent.core.gemini_subscription.oauth import GeminiAuthError, _http_client, get_access_token, resolve_proxy

logger = logging.getLogger(__name__)

# Consumer (Google One) credentials use the "daily" host; enterprise/GCP
# accounts use the plain one. Individuals are always "daily".
CODE_ASSIST_ENDPOINT = "https://daily-cloudcode-pa.googleapis.com"
CODE_ASSIST_API_VERSION = "v1internal"

# Antigravity Hub fingerprint. ``cl`` is the changelist of the Hub release;
# Google rejects models newer than the client version, so keep this current.
ANTIGRAVITY_VERSION = "2.35.2"
ANTIGRAVITY_CHANGELIST = "1029311855"
ANTIGRAVITY_PLATFORM = "os_type=darwin; arch=arm64"
ANTIGRAVITY_UA = (
    f"antigravity/hub/{ANTIGRAVITY_VERSION} (aidev_client; {ANTIGRAVITY_PLATFORM}; cl={ANTIGRAVITY_CHANGELIST})"
)
# onboardUser is issued through Google's nodejs API client by the real Hub.
ANTIGRAVITY_NODE_UA = ANTIGRAVITY_UA + " google-api-nodejs-client/10.3.0"
ANTIGRAVITY_GOOG_API_CLIENT = "gl-node/22.21.1"

# Tier ids returned by loadCodeAssist. ``g1-pro-tier`` / ``g1-ultra-tier`` are
# the paid Google One tiers; ``free-tier`` is the Antigravity starter quota.
TIER_FREE = "free-tier"
TIER_STANDARD = "standard-tier"

# Antigravity exposes no model-list endpoint; this mirrors the modelIds the
# account's quota buckets report (2026-11). Antigravity bakes the *thinking
# level* into the model id (``gemini-4-neon-high``), so the registry maps a
# bare model name to the levels it accepts; CrabAgent's reasoning_effort
# selector is appended at request time (see ``resolve_model_id``). Models
# with no levels ignore the effort. Agent-internal ids (``*-orchestrator``,
# ``*-worker-agy``, ``tab_*``) and the image model are deliberately absent.
GEMINI_MODEL_LEVELS: dict[str, tuple[str, ...]] = {
    # Gemini 4 family — frontier, 1M context
    "gemini-4-neon": ("low", "medium", "high", "xhigh"),
    "gemini-4-hydrogen": ("low", "medium", "high", "xhigh"),
    "gemini-4-argon": ("low", "medium", "high"),
    "gemini-4-carbon": ("low", "medium", "high"),
    # Gemini 3.x workhorses
    "gemini-3.8-flash": ("low", "medium", "high"),
    "gemini-3.8-flash-tiered": (),
    "gemini-3.5-flash-lite": (),
    "gemini-3.1-flash-lite": (),
    "gemini-3-flash": (),
    "gemini-2.5-flash": (),
    "gemini-2.5-flash-lite": (),
    "gemini-2.5-flash-thinking": (),
    # Third-party models included in Google AI Pro (separate quota pools)
    "claude-opus-5-5": ("low", "medium", "high"),
    "claude-sonnet-5-5": ("low", "medium", "high"),
    "gpt-oss-120b": ("medium",),
}
# Insertion order = display order in the picker.
GEMINI_SUBSCRIPTION_MODELS: list[str] = list(GEMINI_MODEL_LEVELS)
DEFAULT_GEMINI_SUBSCRIPTION_MODEL = "gemini-3.8-flash"
# Levels ordered from lightest to heaviest; used to pick the nearest one when
# the configured effort is not offered by the chosen model.
_LEVEL_ORDER = ("low", "medium", "high", "xhigh")


def resolve_model_id(model: str, effort: str | None) -> str:
    """Return the Antigravity modelId for ``model`` at reasoning level ``effort``.

    ``model`` may already carry a level (``gemini-4-neon-xhigh``); that exact id
    is used as-is. Otherwise the level is appended when the model supports it.
    An unsupported effort falls back to the nearest level (never silently to a
    different model), and models without levels ignore the effort entirely.

    Antigravity **rejects levelled models without a suffix** (``gemini-4-neon``
    → HTTP 404 NOT_FOUND, verified 2026-11-29), so when ``effort`` is missing
    the model's default level is appended. The default is the model's own
    ``medium`` when offered, else the lightest level it has.
    """
    if model in GEMINI_MODEL_LEVELS or not model:
        levels = GEMINI_MODEL_LEVELS.get(model, ())
        if not levels:
            return model
        if not effort:
            return f"{model}-{'medium' if 'medium' in levels else levels[0]}"
        if effort in levels:
            return f"{model}-{effort}"
        # Nearest by position in the canonical order; ties → heavier.
        idx = _LEVEL_ORDER.index(effort) if effort in _LEVEL_ORDER else 2
        candidates = sorted(levels, key=lambda lv: abs(_LEVEL_ORDER.index(lv) - idx))
        return f"{model}-{candidates[0]}"
    # Unknown / already-suffixed id: strip a known suffix to recover the base
    # so effort can still be applied; otherwise send verbatim.
    for lv in (*_LEVEL_ORDER, "tiered-high", "tiered-xhigh", "sonar", "tiered"):
        if model.endswith(f"-{lv}"):
            return model  # explicit level in the id wins over the effort setting
    return model


def supported_efforts(model: str) -> list[str]:
    """Thinking levels the picker may offer for ``model`` (empty = none)."""
    return list(GEMINI_MODEL_LEVELS.get(model, ()))


@dataclass
class UserData:
    """Result of the loadCodeAssist → onboardUser handshake."""

    project: str
    tier: str
    tier_name: str = ""


@dataclass
class _SetupCache:
    data: UserData | None = None
    fetched_at: float = 0.0
    inflight: Any = None


_setup_cache = _SetupCache()
_SETUP_TTL = 3600.0


def _method_url(method: str, *, sse: bool = False) -> str:
    url = f"{CODE_ASSIST_ENDPOINT}/{CODE_ASSIST_API_VERSION}:{method}"
    # Antigravity answers streamGenerateContent with a plain JSON array unless
    # SSE is negotiated explicitly; the Hub always asks for SSE.
    return f"{url}?alt=sse" if sse else url


def _metadata(project: str | None = None) -> dict[str, Any]:
    """Control-plane metadata. Antigravity identifies itself via ``ideType``."""
    return {"ideType": "ANTIGRAVITY"}


def _onboard_metadata() -> dict[str, Any]:
    """``onboardUser`` uses snake_case keys and the Hub's version triplet."""
    return {
        "ide_type": "ANTIGRAVITY",
        "ide_version": ANTIGRAVITY_VERSION,
        "ide_name": "antigravity",
    }


class CodeAssistClient:
    def __init__(self, access_token: str, proxy: str = "") -> None:
        self.access_token = access_token
        self.proxy = proxy

    def _headers(self, user_agent: str = ANTIGRAVITY_UA, extra: dict[str, str] | None = None) -> dict[str, str]:
        headers = {
            "Authorization": f"Bearer {self.access_token}",
            "Content-Type": "application/json",
            "Accept": "application/json",
            # Google gates models / endpoints on the Hub version in the UA.
            "User-Agent": user_agent,
        }
        if extra:
            headers.update(extra)
        return headers

    async def post(
        self,
        method: str,
        body: dict[str, Any],
        *,
        user_agent: str = ANTIGRAVITY_UA,
        extra_headers: dict[str, str] | None = None,
    ) -> dict[str, Any]:
        async with _http_client(self.proxy) as client:
            resp = await client.post(
                _method_url(method), headers=self._headers(user_agent, extra_headers), content=json.dumps(body)
            )
        if resp.status_code != 200:
            raise _http_error(method, resp)
        try:
            return resp.json()
        except ValueError as e:
            raise GeminiAuthError(f"Code Assist {method} returned non-JSON", detail=resp.text[:500]) from e

    async def stream(self, method: str, body: dict[str, Any]) -> AsyncIterator[dict[str, Any]]:
        """Yield each ``GenerateContentResponse`` frame from ``streamGenerateContent``.

        Antigravity serves the stream in two shapes depending on negotiation:
        ``?alt=sse`` → ``text/event-stream`` with one ``data: {...}`` JSON
        object per event (what the Hub uses); without it → a single
        ``application/json`` body holding a JSON *array* of responses spread
        over many lines. Both are handled here so a server-side content-type
        change never silently yields zero frames again (that bug made every
        Gemini reply look "completed, empty, 0 tokens").

        Each SSE event / array item is wrapped as ``{"response": {...},
        "traceId": ...}``; the inner ``response`` is what callers want, so
        the wrapper is unwrapped here. Legacy Code Assist frames that carry
        ``candidates``/``usageMetadata`` at the top level pass through as-is.
        """
        async with _http_client(self.proxy) as client:
            async with client.stream(
                "POST", _method_url(method, sse=True), headers=self._headers(), content=json.dumps(body)
            ) as resp:
                if resp.status_code != 200:
                    await resp.aread()
                    raise _http_error(method, resp)
                content_type = (resp.headers.get("content-type") or "").lower()
                if "text/event-stream" in content_type:
                    buffer = ""
                    async for line in resp.aiter_lines():
                        if not line.startswith("data:"):
                            continue
                        payload = line[5:].strip()
                        if not payload or payload == "[DONE]":
                            continue
                        try:
                            items = json.loads(payload)
                        except json.JSONDecodeError:
                            # Multi-line SSE data is rare; keep the fragment and retry.
                            buffer += payload
                            try:
                                items = json.loads(buffer)
                            except json.JSONDecodeError:
                                continue
                            buffer = ""
                        for item in _frames_from_payload(items):
                            yield item
                    return
                # JSON array body (possibly pretty-printed across lines).
                await resp.aread()
                try:
                    items = json.loads(resp.text)
                except ValueError:
                    # Not JSON at all (HTML error page, empty body, …) — surface
                    # it instead of ending the stream silently.
                    raise GeminiAuthError(
                        f"Code Assist {method} returned a non-JSON stream body",
                        detail=resp.text[:500],
                    ) from None
                for item in _frames_from_payload(items):
                    yield item


def _frames_from_payload(items: Any) -> Iterator[dict[str, Any]]:
    """Normalise a decoded SSE/JSON payload into a list of response frames.

    Accepts a single object, an array of objects, or either wrapped in the
    Antigravity ``{"response": {...}}`` envelope. Non-dict items are skipped.
    """
    if isinstance(items, dict):
        items = [items]
    if not isinstance(items, list):
        return
    for item in items:
        if not isinstance(item, dict):
            continue
        inner = item.get("response")
        if isinstance(inner, dict) and not any(k in item for k in ("candidates", "usageMetadata")):
            yield inner
        else:
            yield item


def _http_error(method: str, resp: httpx.Response) -> GeminiAuthError:
    text = resp.text[:600]
    reasons: list[str] = []
    appeal_url = ""
    try:
        body = resp.json()
        # Antigravity wraps errors in a one-element array ([{"error": {...}}]);
        # classic Code Assist returns the bare object. Unwrap either shape.
        if isinstance(body, list) and body and isinstance(body[0], dict):
            body = body[0]
        err = body.get("error") if isinstance(body, dict) and isinstance(body.get("error"), dict) else {}
        if isinstance(err.get("message"), str):
            text = err["message"]
        # google.rpc.ErrorInfo reasons: SUBSCRIPTION_REQUIRED / TOS_VIOLATION …
        for detail in err.get("details") or []:
            if isinstance(detail, dict) and detail.get("reason"):
                reasons.append(str(detail["reason"]))
                meta = detail.get("metadata") or {}
                if isinstance(meta, dict) and meta.get("appeal_url"):
                    appeal_url = str(meta["appeal_url"])
    except ValueError:
        pass
    lowered = text.lower()
    hint = ""
    if resp.status_code == 401:
        hint = " Google rejected the token — please log in again."
    elif "TOS_VIOLATION" in reasons:
        hint = f" Google 已因违反服务条款停用此账号的 Antigravity 访问。{('申诉：' + appeal_url) if appeal_url else ''}"
    elif "SUBSCRIPTION_REQUIRED" in reasons:
        hint = " 此账号没有可用的 Google AI Pro / Ultra 订阅额度。"
    elif resp.status_code == 403 and "permission" in lowered:
        hint = (
            " 权限不足：请确认已用 Antigravity 协议重新登录（旧版 Gemini CLI 登录缺少 aicode 授权），"
            "且账号的 Google AI Pro / Ultra 订阅处于有效状态。"
        )
    elif resp.status_code == 404:
        hint = " 模型不存在：Antigravity 要求模型名带思考档位后缀（如 gemini-4-neon-high），请检查模型与档位设置。"
    return GeminiAuthError(
        f"Code Assist {method} failed ({resp.status_code}): {text}{hint}", status_code=resp.status_code, detail=text
    )


# ── User setup (project / tier discovery) ────────────────────────────────


async def setup_user(client: CodeAssistClient, force: bool = False) -> UserData:
    """Resolve the cloudaicompanion project for the logged-in account.

    Cached for an hour because onboarding is a slow, write-heavy call that
    only needs to run once per account. A 401 from a later call must bust the
    cache — pass ``force=True`` from the retry path.
    """
    import asyncio

    now = time.time()
    cached = _setup_cache.data
    if cached and not force and now - _setup_cache.fetched_at < _SETUP_TTL:
        return cached
    if _setup_cache.inflight is None:
        _setup_cache.inflight = asyncio.ensure_future(_do_setup(client))
    try:
        data = await _setup_cache.inflight
    finally:
        _setup_cache.inflight = None
    return data


def reset_setup_cache() -> None:
    _setup_cache.data = None
    _setup_cache.fetched_at = 0.0


async def _do_setup(client: CodeAssistClient) -> UserData:
    """Resolve tier + ``cloudaicompanionProject`` the way the Antigravity Hub does.

    ``loadCodeAssist`` already names the project for onboarded accounts
    (``aicode-consumers`` for Google One consumers); ``onboardUser`` is only
    needed when it is missing. Onboarding uses snake_case keys, the Node.js
    UA and ``X-Goog-Api-Client`` — matching the real Hub's control plane.
    """
    load = await client.post("loadCodeAssist", {"metadata": _metadata()})
    _raise_if_ineligible(load)
    paid_tier = load.get("paidTier") or {}
    current_tier = load.get("currentTier") or {}
    # Prefer the paid tier when the account has one: Pro/Ultra accounts also
    # expose a free currentTier, and only the paid tier unlocks Pro models.
    tier = paid_tier if paid_tier.get("id") else current_tier
    tier_id = tier.get("id") or _default_allowed_tier_id(load)
    tier_name = tier.get("name") or tier_id

    project = _extract_project(load)
    if not project:
        onboard_req: dict[str, Any] = {
            "tier_id": _onboard_tier_id(tier_id),
            "metadata": _onboard_metadata(),
        }
        # Standard/enterprise tiers onboard into a user-supplied project;
        # consumer tiers must NOT send one (Precondition Failed).
        if tier_id != TIER_FREE and load.get("cloudaicompanionProject"):
            onboard_req["cloudaicompanionProject"] = load["cloudaicompanionProject"]
        lro = await client.post(
            "onboardUser",
            onboard_req,
            user_agent=ANTIGRAVITY_NODE_UA,
            extra_headers={"X-Goog-Api-Client": ANTIGRAVITY_GOOG_API_CLIENT, "Accept": "*/*"},
        )
        lro = await _await_operation(client, lro)
        project = _extract_project(lro.get("response") or {}) or _extract_project(load)
    if not project:
        logger.info("Code Assist onboarded without a cloudaicompanionProject; continuing with an empty project")
        project = ""
    data = UserData(project=project, tier=tier_id, tier_name=tier_name)
    _setup_cache.data = data
    _setup_cache.fetched_at = time.time()
    return data


def _onboard_tier_id(tier_id: str) -> str:
    """``onboardUser`` only accepts ``free-tier`` / ``standard-tier`` ids."""
    if tier_id in (TIER_FREE, TIER_STANDARD, "legacy-tier"):
        return tier_id
    # g1-pro-tier / g1-ultra-tier are *reporting* ids; onboarding uses standard.
    return TIER_FREE if "free" in tier_id else TIER_STANDARD


def _extract_project(data: dict[str, Any]) -> str:
    """``cloudaicompanionProject`` may be a string or ``{"id": ...}``."""
    value = data.get("cloudaicompanionProject")
    if isinstance(value, str):
        return value.strip()
    if isinstance(value, dict):
        return str(value.get("id") or "").strip()
    return ""


def _default_allowed_tier_id(load: dict[str, Any]) -> str:
    """Pick the onboarding tier the way the Hub does: the ``isDefault`` one."""
    for entry in load.get("allowedTiers") or []:
        if isinstance(entry, dict) and entry.get("isDefault") and entry.get("id"):
            return str(entry["id"])
    for entry in load.get("allowedTiers") or []:
        if isinstance(entry, dict) and entry.get("id"):
            return str(entry["id"])
    return TIER_FREE


def _raise_if_ineligible(load: dict[str, Any]) -> None:
    """Surface Google's own verdict instead of a misleading generic error.

    On the Antigravity endpoint ``ineligibleTiers`` is normally absent. When it
    appears with ``UNSUPPORTED_CLIENT`` the account is still pinned to the
    retired CLI channel; ``VALIDATION_REQUIRED`` means the user must click a
    Google-side verification link first.
    """
    for entry in load.get("ineligibleTiers") or []:
        if not isinstance(entry, dict):
            continue
        code = str(entry.get("reasonCode") or "")
        message = str(entry.get("reasonMessage") or "").strip()
        if code == "UNSUPPORTED_CLIENT":
            raise GeminiAuthError(
                f"Google 已不再为此账号提供 Gemini Code Assist（CLI）服务：{message or '请迁移到 Antigravity'}",
                status_code=403,
                detail=json.dumps(load.get("ineligibleTiers"), ensure_ascii=False)[:500],
            )
        if code == "VALIDATION_REQUIRED" and entry.get("validationUrl"):
            raise GeminiAuthError(
                f"Google 要求先完成账号验证：{message}（{entry['validationUrl']}）",
                status_code=403,
                detail=json.dumps(entry, ensure_ascii=False)[:500],
            )


async def _await_operation(client: CodeAssistClient, lro: dict[str, Any]) -> dict[str, Any]:
    """Poll a long-running operation until ``done`` (onboardUser returns one)."""
    deadline = time.time() + 60
    while not lro.get("done") and lro.get("name") and time.time() < deadline:
        await asyncio.sleep(2.0)
        try:
            lro = await get_operation(client, lro["name"])
        except GeminiAuthError:
            logger.warning("Polling Code Assist operation %s failed; continuing", lro.get("name"), exc_info=True)
            break
    return lro


async def get_operation(client: CodeAssistClient, name: str) -> dict[str, Any]:
    async with _http_client(client.proxy) as http:
        resp = await http.get(
            f"{CODE_ASSIST_ENDPOINT}/{CODE_ASSIST_API_VERSION}/{name.lstrip('/')}",
            headers=client._headers(),
        )
    if resp.status_code != 200:
        raise _http_error("getOperation", resp)
    return resp.json()


# ── Quota ────────────────────────────────────────────────────────────────


async def fetch_quota(client: CodeAssistClient, project: str) -> dict[str, Any]:
    """Fetch quota for the account: the official summary (weekly + 5h) first.

    ``retrieveUserQuotaSummary`` is what the Antigravity UI reads (discovered
    via Henrik-3/AntigravityQuota, which calls it on the local language
    server; it is also exposed on the Cloud Code ``v1internal`` host —
    verified 2026-11-29, HTTP 200). It returns Google's own groups
    ("Gemini Models" / "Claude and GPT models"), each with a ``weekly`` and a
    ``5h`` bucket. ``retrieveUserQuota`` only knows the 5-hour window, so it
    is kept as a fallback and for the fine-grained per-model bucket list.
    """
    if not project:
        # Both quota RPCs require a project; nothing meaningful to ask for.
        return {"buckets": [], "groups": [], "summary": None, "window_reset_time": "", "raw": {}}
    resp = await client.post("retrieveUserQuota", {"project": project})
    buckets = []
    for bucket in resp.get("buckets") or []:
        buckets.append(
            {
                "model_id": bucket.get("modelId", ""),
                "token_type": bucket.get("tokenType", ""),
                "remaining_fraction": bucket.get("remainingFraction"),
                "remaining_amount": bucket.get("remainingAmount", ""),
                "reset_time": bucket.get("resetTime") or "",
            }
        )
    groups, window_reset = group_quota_buckets(buckets)
    summary: dict[str, Any] | None = None
    try:
        raw_summary = await client.post("retrieveUserQuotaSummary", {"project": project})
        summary = parse_quota_summary(raw_summary)
        if summary and summary.get("groups"):
            groups = _summary_as_groups(summary)
            window_reset = next(
                (
                    b["reset_time"]
                    for g in summary["groups"]
                    for b in g["buckets"]
                    if b["window"] == "5h" and b["reset_time"]
                ),
                window_reset,
            )
    except GeminiAuthError as e:
        # Older backends may not have the summary RPC; the 5h view still works.
        logger.info("retrieveUserQuotaSummary unavailable (%s); falling back to retrieveUserQuota groups", e)
    return {
        "buckets": buckets,
        "groups": groups,
        "summary": summary,
        "window_reset_time": window_reset,
        "raw": resp,
    }


def parse_quota_summary(resp: dict[str, Any]) -> dict[str, Any] | None:
    """Normalise ``retrieveUserQuotaSummary`` into ``{groups, description}``.

    Buckets keep ``window`` (``weekly`` / ``5h``), ``remaining_fraction`` and
    ``reset_time`` (absent when the window has not started — i.e. untouched).
    Proto3 omits ``remainingFraction`` when it is 0, so a bucket with a
    reset time but no fraction is treated as exhausted.
    """
    raw_groups = resp.get("groups") if isinstance(resp, dict) else None
    if not isinstance(raw_groups, list) or not raw_groups:
        return None
    groups: list[dict[str, Any]] = []
    for raw in raw_groups:
        if not isinstance(raw, dict):
            continue
        buckets: list[dict[str, Any]] = []
        for b in raw.get("buckets") or []:
            if not isinstance(b, dict):
                continue
            frac = b.get("remainingFraction")
            reset = b.get("resetTime") or ""
            if frac is None:
                frac = 0.0 if reset else 1.0
            buckets.append(
                {
                    "id": b.get("bucketId") or "",
                    "name": b.get("displayName") or "",
                    "window": b.get("window") or "",
                    "remaining_fraction": float(frac),
                    "reset_time": reset,
                    "description": b.get("description") or "",
                }
            )
        if buckets:
            groups.append(
                {
                    "id": _summary_group_id(raw.get("displayName") or ""),
                    "name": raw.get("displayName") or "",
                    "description": raw.get("description") or "",
                    "buckets": buckets,
                }
            )
    if not groups:
        return None
    return {"groups": groups, "description": resp.get("description") or ""}


def _summary_group_id(display_name: str) -> str:
    lowered = display_name.lower()
    if "claude" in lowered or "gpt" in lowered:
        return "third-party"
    if "gemini" in lowered:
        return "gemini"
    return display_name or "group"


def _summary_as_groups(summary: dict[str, Any]) -> list[dict[str, Any]]:
    """Project the official summary onto the legacy ``groups`` shape.

    One row per (group, window) so the existing ``UsageBar`` list renders both
    the weekly and the five-hour limit without frontend changes.
    """
    rows: list[dict[str, Any]] = []
    for g in summary.get("groups") or []:
        weekly = next((b for b in g["buckets"] if b["window"] == "weekly"), None)
        five = next((b for b in g["buckets"] if b["window"] == "5h"), None)
        for window, bucket in (("weekly", weekly), ("5h", five)):
            if bucket is None:
                continue
            label_suffix = "每周上限" if window == "weekly" else "5 小时窗口"
            rows.append(
                {
                    "id": f"{g['id']}-{window}",
                    "name": f"{g['name']} · {label_suffix}",
                    "models": [],
                    "model_count": 0,
                    "remaining_fraction": bucket["remaining_fraction"],
                    "reset_time": bucket["reset_time"],
                    "window": window,
                    "description": g.get("description") or "",
                }
            )
    order = {"gemini": 0, "third-party": 1}
    rows.sort(key=lambda r: (order.get(r["id"].rsplit("-", 1)[0], 99), 0 if r["window"] == "weekly" else 1))
    return rows


# ── Quota presentation ───────────────────────────────────────────────────

# retrieveUserQuota returns one bucket per (model × thinking level) — 41 on a
# Pro account — but they are NOT independent quotas. Live data (2026-11-29):
# all 32 Gemini-family buckets (gemini-4 ×15, 3.8-flash ×4, 3.x-flash/lite,
# 2.5, orchestrator/worker) share *one* remainingFraction *and* one resetTime;
# the 7 third-party buckets (claude ×6, gpt-oss) share another. So the UI
# shows two pools, not six "families". Buckets are therefore grouped by
# (pool, resetTime): Google decides the windows, we just reflect them.
_QUOTA_GROUPS: list[tuple[str, str, list[str]]] = [
    ("gemini", "Gemini 全系列（4 · 3.8 Flash · 3 Flash/Lite · 2.5，共享池）", ["gemini"]),
    ("third-party", "第三方模型（Claude · GPT-OSS，独立池）", ["claude", "gpt-oss"]),
]

# Buckets without a resetTime (``tab_*`` previews) are not user-selectable and
# never consumed; keep them out of the pool rows.
_HIDDEN_MARKERS = ("tab_",)


def _quota_pool_for(model: str) -> tuple[str, str] | None:
    """Return ``(pool_id, pool_name)`` for ``model`` or ``None`` if unknown."""
    for gid, name, needles in _QUOTA_GROUPS:
        if any(n in model for n in needles):
            return gid, name
    return None


def group_quota_buckets(buckets: list[dict[str, Any]]) -> tuple[list[dict[str, Any]], str]:
    """Fold fine-grained quota buckets into the pools Google actually enforces.

    Returns ``(groups, window_reset_time)``. Each group is one ``(pool,
    resetTime)`` pair: ``remaining_fraction`` is the minimum across members
    (the first bucket the user will hit), ``models`` lists the members and
    ``model_count`` their number. ``window_reset_time`` is the earliest reset
    among *Gemini* buckets, i.e. when the current five-hour sprint window rolls
    over; third-party pools keep their own ``reset_time`` on the row.
    """
    assigned: dict[tuple[str, str], dict[str, Any]] = {}
    gemini_resets: list[str] = []
    for bucket in buckets:
        model = str(bucket.get("model_id") or "").lower()
        if any(m in model for m in _HIDDEN_MARKERS):
            continue
        frac = bucket.get("remaining_fraction")
        frac_f = float(frac) if isinstance(frac, (int, float)) else None
        reset = str(bucket.get("reset_time") or "")
        pool = _quota_pool_for(model)
        if pool is not None:
            gid, name = pool
        else:
            # Unknown families still deserve a row instead of silently vanishing.
            gid = model.split("-", 1)[0] or "other"
            name = f"{gid}（其他）"
        key = (gid, reset)
        target = assigned.setdefault(
            key, {"id": gid, "name": name, "models": [], "remaining_fraction": None, "reset_time": reset}
        )
        target["models"].append(model)
        if frac_f is not None:
            current = target["remaining_fraction"]
            target["remaining_fraction"] = frac_f if current is None else min(current, frac_f)
        if reset and (not target["reset_time"] or reset < target["reset_time"]):
            target["reset_time"] = reset
        if gid == "gemini" and reset:
            gemini_resets.append(reset)
    groups = list(assigned.values())
    # Pool order first, then by reset time so split windows read chronologically.
    order = {gid: i for i, (gid, _, _) in enumerate(_QUOTA_GROUPS)}
    groups.sort(key=lambda g: (order.get(g["id"], 999), g["reset_time"]))
    for g in groups:
        g["model_count"] = len(g["models"])
        # Same pool split across several reset times is worth signalling.
        if sum(1 for other in groups if other["id"] == g["id"]) > 1:
            g["name"] = f"{g['name']} · 窗口 {g['reset_time'] or '?'}"
    window_reset = min(gemini_resets) if gemini_resets else ""
    return groups, window_reset


# ── High-level helpers ───────────────────────────────────────────────────


async def new_client(proxy: str | None = None) -> CodeAssistClient:
    """Authenticated client; ``proxy=None`` resolves the Gemini proxy settings."""
    token = await get_access_token()
    resolved = await resolve_proxy() if proxy is None else proxy
    return CodeAssistClient(token, resolved)


async def ensure_ready(proxy: str | None = None) -> tuple[CodeAssistClient, UserData]:
    """Return an authenticated client plus the resolved project, logging in if needed."""
    client = await new_client(proxy)
    try:
        user = await setup_user(client)
    except GeminiAuthError as e:
        if e.status_code == 401:
            # Token may have been rotated while cached — retry once with a fresh one.
            client = await new_client(proxy)
            user = await setup_user(client, force=True)
        else:
            raise
    return client, user
