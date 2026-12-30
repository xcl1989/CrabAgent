"""Provider quota & balance query API.

Unified endpoints returning both legacy ``summary``/``raw`` fields (for
backwards compatibility) and a strict ``normalized`` representation that
separates:
  - ``kind == "quota"``   — periodic rolling/weekly/monthly usage windows
    (remaining-first percentage + countdown) for ChatGPT, Zhipu Coding Plan,
    OpenCode Go, and ready external ACP agents (e.g. Antigravity via ``agy usage``).
  - ``kind == "balance"`` — monetary account balance for DeepSeek.
"""

from __future__ import annotations

import asyncio
import logging
import math
from datetime import UTC, datetime, timedelta
from typing import Any
from urllib.parse import urlparse

import httpx
from fastapi import APIRouter, Depends, HTTPException, Query

from crabagent.core.database import User
from crabagent.core.provider_store import get_provider, list_providers, opencode_extra_headers
from crabagent.serve.deps import get_current_user

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/providers", tags=["providers"])


# ---------------------------------------------------------------------------
# Normalization helpers (remaining-first)
# ---------------------------------------------------------------------------


def _utc_now() -> datetime:
    return datetime.now(UTC)


def _clamp_pct(value: Any) -> float:
    try:
        num = float(value)
    except (TypeError, ValueError):
        return 0.0
    if not math.isfinite(num):
        return 0.0
    return round(max(0.0, min(100.0, num)), 1)


def _format_window_seconds_label(seconds: int | None, fallback: str = "使用窗口") -> str:
    if not seconds or seconds <= 0:
        return fallback
    if seconds >= 86400:
        days = round(seconds / 86400)
        return f"{days} 天窗口"
    if seconds >= 3600:
        hours = round(seconds / 3600)
        return f"{hours} 小时窗口"
    mins = max(1, round(seconds / 60))
    return f"{mins} 分钟窗口"


def _parse_reset_iso(raw_iso: str | None, now: datetime) -> tuple[str | None, int | None]:
    if not raw_iso or not isinstance(raw_iso, str):
        return None, None
    cleaned = raw_iso.strip()
    if not cleaned:
        return None, None
    try:
        dt = datetime.fromisoformat(cleaned.replace("Z", "+00:00"))
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=UTC)
        dt_utc = dt.astimezone(UTC)
        secs = max(0, int((dt_utc - now).total_seconds()))
        return dt_utc.isoformat().replace("+00:00", "Z"), secs
    except ValueError:
        return cleaned, None


def _parse_reset_timestamp(ts_val: Any, now: datetime) -> tuple[str | None, int | None]:
    if ts_val is None or isinstance(ts_val, bool):
        return None, None
    try:
        num = float(ts_val)
    except (TypeError, ValueError):
        return None, None
    if not math.isfinite(num) or num <= 0:
        return None, None
    # Support both second and millisecond Unix timestamps.
    seconds = num / 1000.0 if num > 1e12 else num
    dt_utc = datetime.fromtimestamp(seconds, tz=UTC)
    remaining = max(0, int((dt_utc - now).total_seconds()))
    return dt_utc.isoformat().replace("+00:00", "Z"), remaining


def _parse_reset_after(reset_after: Any, now: datetime) -> tuple[str | None, int | None]:
    if reset_after is None or isinstance(reset_after, bool):
        return None, None
    try:
        secs = max(0, int(round(float(reset_after))))
    except (TypeError, ValueError):
        return None, None
    dt_utc = now + timedelta(seconds=secs)
    return dt_utc.isoformat().replace("+00:00", "Z"), secs


def _make_window(
    *,
    window_id: str,
    label: str,
    used_percent: float | None = None,
    remaining_percent: float | None = None,
    group: str = "",
    remaining_value: int | None = None,
    limit_value: int | None = None,
    unit: str = "",
    reset_at: str | None = None,
    reset_after_seconds: int | None = None,
) -> dict[str, Any]:
    if remaining_percent is not None:
        rem = _clamp_pct(remaining_percent)
        used = round(max(0.0, 100.0 - rem), 1)
    else:
        used = _clamp_pct(used_percent)
        rem = round(max(0.0, 100.0 - used), 1)
    return {
        "id": window_id,
        "label": label,
        "group": group,
        "remaining_percent": rem,
        "used_percent": used,
        "remaining_value": remaining_value,
        "limit_value": limit_value,
        "unit": unit,
        "reset_at": reset_at,
        "reset_after_seconds": reset_after_seconds,
    }


def _quota_status(windows: list[dict[str, Any]], error: str | None = None) -> tuple[str, str]:
    if error:
        return "unavailable", "查询异常"
    if not windows:
        return "ok", "正常"
    min_rem = min(w["remaining_percent"] for w in windows)
    if min_rem <= 0:
        return "exhausted", "已耗尽"
    if min_rem <= 15:
        return "critical", "即将耗尽"
    if min_rem <= 30:
        return "warning", "偏低"
    return "ok", "正常"


def _provider_meta(provider: Any, fallback_name: str) -> tuple[str, str]:
    pname = str(getattr(provider, "name", "") or fallback_name)
    dname = str(getattr(provider, "display_name", "") or pname)
    return pname, dname


# ---------------------------------------------------------------------------
# Upstream queries
# ---------------------------------------------------------------------------


async def _query_opencode_go_quota(api_key: str, *, proxy: str = "") -> dict:
    from crabagent.core.proxy import build_llm_httpx_kwargs

    headers = {**opencode_extra_headers(), "Authorization": f"Bearer {api_key}"}
    async with httpx.AsyncClient(**build_llm_httpx_kwargs(proxy, timeout=15)) as client:
        resp = await client.get("https://opencode.ai/zen/go/v1/usage", headers=headers)
        resp.raise_for_status()
        return resp.json()


async def _query_deepseek_balance(api_key: str, *, proxy: str = "") -> dict:
    """Query DeepSeek balance via GET /user/balance.

    Note: base_url in catalog is https://api.deepseek.com/v1,
    but the balance endpoint lives at the root domain.
    """
    from crabagent.core.proxy import build_llm_httpx_kwargs

    url = "https://api.deepseek.com/user/balance"
    async with httpx.AsyncClient(**build_llm_httpx_kwargs(proxy, timeout=15)) as client:
        resp = await client.get(url, headers={"Authorization": f"Bearer {api_key}"})
        resp.raise_for_status()
        return resp.json()


async def _query_zhipu_quota(base_url: str, api_key: str, *, proxy: str = "") -> dict:
    """Query Zhipu GLM Coding Plan quota via monitor API.

    Auth is the raw API key directly (no Bearer prefix).
    Domain extracted from base_url (strip /v4 path).
    """
    from crabagent.core.proxy import build_llm_httpx_kwargs

    parsed = urlparse(base_url)
    domain = f"{parsed.scheme}://{parsed.netloc}"
    url = f"{domain}/api/monitor/usage/quota/limit"
    async with httpx.AsyncClient(**build_llm_httpx_kwargs(proxy, timeout=15)) as client:
        resp = await client.get(url, headers={"Authorization": api_key})
        resp.raise_for_status()
        return resp.json()


# ---------------------------------------------------------------------------
# Per-provider normalized builders
# ---------------------------------------------------------------------------


async def _build_opencode_go_result(provider: Any, fallback_name: str) -> dict[str, Any]:
    from crabagent.core.proxy import resolve_llm_proxy

    try:
        proxy = await resolve_llm_proxy(provider)
        raw = await (
            _query_opencode_go_quota(provider.api_key, proxy=proxy)
            if proxy
            else _query_opencode_go_quota(provider.api_key)
        )
        usage = raw.get("usage")
        if not isinstance(usage, dict):
            raise ValueError("Missing usage data")
        for key in ("rolling", "weekly", "monthly"):
            window = usage.get(key)
            percent = window.get("percent") if isinstance(window, dict) else None
            if isinstance(percent, bool) or not isinstance(percent, (int, float)) or not math.isfinite(percent):
                raise ValueError(f"Invalid {key} usage data")
    except Exception as e:
        logger.warning("OpenCode Go quota query failed: %s", e)
        raise HTTPException(status_code=502, detail="OpenCode Go quota query failed") from e

    now = _utc_now()
    pname, dname = _provider_meta(provider, fallback_name)
    windows: list[dict[str, Any]] = []
    for key, label in (("rolling", "5 小时窗口"), ("weekly", "7 天窗口"), ("monthly", "每月窗口")):
        w = usage[key]
        reset_at, reset_after = _parse_reset_iso(w.get("resetsAt"), now)
        windows.append(
            _make_window(
                window_id=key,
                label=label,
                used_percent=w.get("percent"),
                reset_at=reset_at,
                reset_after_seconds=reset_after,
            )
        )
    status, status_label = _quota_status(windows)
    normalized = {
        "kind": "quota",
        "provider_name": pname,
        "display_name": dname,
        "provider_type": "opencode-go",
        "status": status,
        "status_label": status_label,
        "plan": "OpenCode Go",
        "account": "",
        "windows": windows,
        "balances": [],
        "credits": None,
        "banked_resets": None,
        "error": None,
        "updated_at": now.isoformat().replace("+00:00", "Z"),
    }
    return {"provider_type": "opencode-go", "raw": raw, "summary": usage, "normalized": normalized}


async def _build_deepseek_result(provider: Any, fallback_name: str) -> dict[str, Any]:
    from crabagent.core.proxy import resolve_llm_proxy

    try:
        proxy = await resolve_llm_proxy(provider)
        raw = await (
            _query_deepseek_balance(provider.api_key, proxy=proxy)
            if proxy
            else _query_deepseek_balance(provider.api_key)
        )
    except Exception as e:
        logger.warning("DeepSeek balance query failed: %s", e)
        raise HTTPException(status_code=502, detail=f"DeepSeek balance query failed: {e}") from e

    now = _utc_now()
    pname, dname = _provider_meta(provider, fallback_name)
    balance_infos = raw.get("balance_infos", [])
    is_available = bool(raw.get("is_available", False))
    balances = [
        {
            "currency": b.get("currency", ""),
            "total": str(b.get("total_balance", "0")),
            "granted": str(b.get("granted_balance", "0")),
            "topped_up": str(b.get("topped_up_balance", "0")),
        }
        for b in balance_infos
    ]
    summary = {
        "is_available": is_available,
        "balances": balances,
    }
    normalized = {
        "kind": "balance",
        "provider_name": pname,
        "display_name": dname,
        "provider_type": "deepseek",
        "status": "ok" if is_available else "unavailable",
        "status_label": "可用" if is_available else "余额不足",
        "plan": "按量计费",
        "account": "",
        "windows": [],
        "balances": balances,
        "credits": None,
        "banked_resets": None,
        "error": None,
        "updated_at": now.isoformat().replace("+00:00", "Z"),
    }
    return {"provider_type": "deepseek", "raw": raw, "summary": summary, "normalized": normalized}


async def _build_zhipu_result(provider: Any, fallback_name: str) -> dict[str, Any]:
    if "/api/coding/" not in (getattr(provider, "base_url", "") or ""):
        raise HTTPException(
            status_code=400,
            detail=(
                "Zhipu quota query is only available for personal Coding Plan providers; "
                "organization and standard API keys are not supported by this endpoint"
            ),
        )
    from crabagent.core.proxy import resolve_llm_proxy

    try:
        proxy = await resolve_llm_proxy(provider)
        raw = await (
            _query_zhipu_quota(provider.base_url, provider.api_key, proxy=proxy)
            if proxy
            else _query_zhipu_quota(provider.base_url, provider.api_key)
        )
    except Exception as e:
        logger.warning("Zhipu quota query failed: %s", e)
        raise HTTPException(status_code=502, detail=f"Zhipu quota query failed: {e}") from e

    now = _utc_now()
    pname, dname = _provider_meta(provider, fallback_name)
    data = raw.get("data", {}) if isinstance(raw, dict) else {}
    limits = data.get("limits", [])
    token_limits = []
    time_limit = None
    windows: list[dict[str, Any]] = []
    for idx, lim in enumerate(limits):
        if lim.get("type") == "TOKENS_LIMIT":
            label_code = f"{lim.get('number', '?')}H" if lim.get("unit") == 3 else "WEEK"
            token_limits.append({
                "percentage": lim.get("percentage", 0),
                "unit": lim.get("unit"),
                "number": lim.get("number"),
                "nextResetTime": lim.get("nextResetTime"),
                "label": label_code,
            })
            reset_at, reset_after = _parse_reset_timestamp(lim.get("nextResetTime"), now)
            win_label = "7 天窗口" if label_code == "WEEK" else f"{lim.get('number', '?')} 小时窗口"
            windows.append(
                _make_window(
                    window_id=f"token_{idx}_{label_code.lower()}",
                    label=win_label,
                    used_percent=lim.get("percentage", 0),
                    reset_at=reset_at,
                    reset_after_seconds=reset_after,
                )
            )
        elif lim.get("type") == "TIME_LIMIT":
            time_limit = {
                "percentage": lim.get("percentage", 0),
                "usage": lim.get("usage", 0),
                "currentValue": lim.get("currentValue", 0),
                "remaining": lim.get("remaining", 0),
                "nextResetTime": lim.get("nextResetTime"),
                "usageDetails": lim.get("usageDetails", []),
            }
            reset_at, reset_after = _parse_reset_timestamp(lim.get("nextResetTime"), now)
            limit_val = lim.get("usage")
            rem_val = lim.get("remaining")
            windows.append(
                _make_window(
                    window_id="mcp_monthly",
                    label="MCP 月度配额",
                    used_percent=lim.get("percentage", 0),
                    remaining_value=int(rem_val) if isinstance(rem_val, (int, float)) else None,
                    limit_value=int(limit_val) if isinstance(limit_val, (int, float)) else None,
                    unit="次",
                    reset_at=reset_at,
                    reset_after_seconds=reset_after,
                )
            )

    level = str(data.get("level") or "")
    summary = {
        "level": level,
        "token_limits": token_limits,
        "time_limit": time_limit,
    }
    status, status_label = _quota_status(windows)
    normalized = {
        "kind": "quota",
        "provider_name": pname,
        "display_name": dname,
        "provider_type": "zhipu",
        "status": status,
        "status_label": status_label,
        "plan": level.upper() if level else "Coding Plan",
        "account": "",
        "windows": windows,
        "balances": [],
        "credits": None,
        "banked_resets": None,
        "error": None,
        "updated_at": now.isoformat().replace("+00:00", "Z"),
    }
    return {"provider_type": "zhipu", "raw": raw, "summary": summary, "normalized": normalized}


async def _build_chatgpt_result(provider: Any, fallback_name: str, user: User) -> dict[str, Any]:
    from crabagent.serve.api.chatgpt_auth import get_account_info

    account_resp = await get_account_info(user=user)
    raw = account_resp.model_dump()
    now = _utc_now()
    pname, dname = _provider_meta(provider, fallback_name)
    rl = raw.get("rate_limits") or {}
    rl_error = rl.get("error") if isinstance(rl, dict) else None

    if not raw.get("email") and not raw.get("plan") and not rl:
        raise HTTPException(status_code=401, detail="ChatGPT 尚未登录或授权已过期")

    windows: list[dict[str, Any]] = []
    if isinstance(rl, dict) and not rl_error:
        for key, fallback_label in (("primary", "主窗口"), ("secondary", "次级窗口")):
            win = rl.get(key)
            if not isinstance(win, dict):
                continue
            label = _format_window_seconds_label(win.get("window_seconds"), fallback_label)
            reset_at, reset_after = _parse_reset_after(win.get("reset_after_seconds"), now)
            windows.append(
                _make_window(
                    window_id=key,
                    label=label,
                    used_percent=win.get("used_percent"),
                    reset_at=reset_at,
                    reset_after_seconds=reset_after,
                )
            )

    credits_raw = rl.get("credits") if isinstance(rl, dict) else None
    credits = (
        {
            "unlimited": bool(credits_raw.get("unlimited", False)),
            "has_credits": bool(credits_raw.get("has_credits", False)),
            "balance": str(credits_raw.get("balance") or ""),
        }
        if isinstance(credits_raw, dict)
        and (credits_raw.get("unlimited") or credits_raw.get("has_credits") or credits_raw.get("balance"))
        else None
    )
    banked_resets = rl.get("banked_resets") if isinstance(rl, dict) else None
    plan = str(raw.get("plan") or (rl.get("plan") if isinstance(rl, dict) else "") or "")
    status, status_label = _quota_status(windows, error=rl_error)
    normalized = {
        "kind": "quota",
        "provider_name": pname,
        "display_name": dname,
        "provider_type": "chatgpt",
        "status": status,
        "status_label": status_label,
        "plan": plan.upper() if plan else "ChatGPT",
        "account": str(raw.get("email") or ""),
        "windows": windows,
        "balances": [],
        "credits": credits,
        "banked_resets": banked_resets if isinstance(banked_resets, dict) else None,
        "error": rl_error,
        "updated_at": now.isoformat().replace("+00:00", "Z"),
    }
    return {"provider_type": "chatgpt", "raw": raw, "summary": raw, "normalized": normalized}


async def _build_acp_quota_items(user: User) -> list[dict[str, Any]]:
    """Collect normalized quota cards from ready external ACP agents (e.g. Antigravity)."""
    from sqlalchemy import select

    from crabagent.core.acp.manager import query_account_usage, runtime_config_of
    from crabagent.core.acp.setup import evaluate_availability
    from crabagent.core.database import AgentProfile, async_session_factory

    async with async_session_factory() as db:
        profiles = (
            await db.execute(
                select(AgentProfile)
                .where(
                    AgentProfile.user_id == user.id,
                    AgentProfile.enabled.is_(True),
                    AgentProfile.runtime == "acp",
                )
                .order_by(AgentProfile.id.asc())
            )
        ).scalars().all()

    items: list[dict[str, Any]] = []
    now = _utc_now()
    for prof in profiles:
        if evaluate_availability(prof) != "ready":
            continue
        cfg = runtime_config_of({"runtime_config": prof.runtime_config, "name": prof.name})
        usage = await query_account_usage(str(cfg.get("command") or "agy"))
        if not usage or not usage.get("windows"):
            continue
        windows: list[dict[str, Any]] = []
        for idx, w in enumerate(usage.get("windows") or []):
            kind = str(w.get("kind") or "")
            if kind == "five_hour":
                label = "5 小时窗口"
            elif kind == "weekly":
                label = "7 天窗口"
            else:
                label = str(w.get("label") or "窗口")
            reset_at, reset_after = _parse_reset_iso(w.get("resets_at"), now)
            windows.append(
                _make_window(
                    window_id=f"acp_{idx}_{kind or 'win'}",
                    label=label,
                    group=str(w.get("pool") or ""),
                    remaining_percent=w.get("remaining_percent"),
                    reset_at=reset_at,
                    reset_after_seconds=reset_after,
                )
            )
        status, status_label = _quota_status(windows)
        items.append({
            "kind": "quota",
            "provider_name": f"acp:{prof.name}",
            "display_name": prof.display_name or prof.name,
            "provider_type": "acp",
            "status": status,
            "status_label": status_label,
            "plan": "ACP 订阅",
            "account": str(usage.get("account") or ""),
            "windows": windows,
            "balances": [],
            "credits": None,
            "banked_resets": None,
            "error": None,
            "updated_at": now.isoformat().replace("+00:00", "Z"),
        })
    return items


def _supports_quota(provider: Any) -> bool:
    ptype = getattr(provider, "provider_type", "")
    if ptype in ("deepseek", "opencode-go", "chatgpt"):
        return True
    if ptype == "zhipu" and "/api/coding/" in (getattr(provider, "base_url", "") or ""):
        return True
    return False


# ---------------------------------------------------------------------------
# Routes
# ---------------------------------------------------------------------------


@router.get("/quota")
async def get_provider_quota(
    name: str = Query(..., description="Provider name"),
    user: User = Depends(get_current_user),
):
    """Query quota/balance for a specific provider by name."""
    provider = await get_provider(name)
    if not provider:
        raise HTTPException(status_code=404, detail=f"Provider '{name}' not found")

    if provider.provider_type == "opencode-go":
        return await _build_opencode_go_result(provider, name)
    if provider.provider_type == "deepseek":
        return await _build_deepseek_result(provider, name)
    if provider.provider_type == "zhipu":
        return await _build_zhipu_result(provider, name)
    if provider.provider_type == "chatgpt":
        return await _build_chatgpt_result(provider, name, user)

    raise HTTPException(
        status_code=400,
        detail=f"Quota query not supported for provider type '{provider.provider_type}'",
    )


@router.get("/quotas")
async def list_provider_quotas(
    include_acp: bool = True,
    user: User = Depends(get_current_user),
):
    """Batch-fetch normalized quota & balance cards for all enabled desktop providers."""
    providers = [p for p in await list_providers() if getattr(p, "enabled", True) and _supports_quota(p)]

    async def _query_one(p: Any):
        pname, dname = _provider_meta(p, p.name)
        try:
            if p.provider_type == "chatgpt":
                # Skip unauthenticated ChatGPT silently so batch query stays clean.
                from crabagent.serve.api.chatgpt_auth import _read_auth_file

                if not _read_auth_file():
                    return None
                res = await _build_chatgpt_result(p, pname, user)
            elif p.provider_type == "opencode-go":
                res = await _build_opencode_go_result(p, pname)
            elif p.provider_type == "deepseek":
                res = await _build_deepseek_result(p, pname)
            elif p.provider_type == "zhipu":
                res = await _build_zhipu_result(p, pname)
            else:
                return None
            return ("item", res["normalized"])
        except HTTPException as exc:
            return ("error", {
                "provider_name": pname,
                "display_name": dname,
                "provider_type": p.provider_type,
                "error": str(exc.detail),
            })
        except Exception as exc:
            logger.warning("Batch quota query failed for %s: %s", pname, exc)
            return ("error", {
                "provider_name": pname,
                "display_name": dname,
                "provider_type": p.provider_type,
                "error": str(exc),
            })

    provider_results = await asyncio.gather(*(_query_one(p) for p in providers))
    items: list[dict[str, Any]] = []
    errors: list[dict[str, Any]] = []
    for entry in provider_results:
        if not entry:
            continue
        kind, payload = entry
        if kind == "item":
            items.append(payload)
        else:
            errors.append(payload)

    if include_acp:
        try:
            items.extend(await _build_acp_quota_items(user))
        except Exception as exc:
            logger.debug("ACP quota batch load failed (non-fatal): %s", exc)

    return {"items": items, "errors": errors}
