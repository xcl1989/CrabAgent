from __future__ import annotations

import asyncio
import logging
import time

import httpx
from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel
from sqlalchemy import select

from crabagent.core.database import ProviderConfig, User, async_session_factory
from crabagent.core.provider_store import (
    PROVIDER_CATALOG,
    create_provider,
    delete_provider,
    get_provider,
    list_providers,
    resolve_catalog_variant,
    set_default_provider,
    update_provider,
)
from crabagent.serve.deps import get_current_user

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/providers", tags=["providers"])

# Short TTL cache + in-flight coalescing for upstream /models fetches so
# window-focus refreshes do not block Chromium's 6-connection HTTP/1.1 pool.
_MODELS_CACHE_TTL = 120.0
_models_cache: dict[tuple, tuple[float, list[dict]]] = {}
_models_inflight: dict[tuple, asyncio.Task] = {}


def _invalidate_provider_models_cache(name: str | None = None) -> None:
    if name is None:
        _models_cache.clear()
        return
    for key in [k for k in _models_cache if k[0] == name]:
        _models_cache.pop(key, None)


class ProviderResponse(BaseModel):
    name: str
    display_name: str
    type: str
    is_default: bool
    enabled: bool
    base_url: str
    api_key_preview: str
    extra_models: list[str] = []
    auth_type: str = "api_key"  # "api_key" or "oauth"
    proxy_enabled: bool = False
    proxy_url: str = ""


class CatalogVariant(BaseModel):
    id: str
    display_name: str
    base_url: str


class CatalogEntry(BaseModel):
    type: str
    display_name: str
    base_url: str
    variants: list[CatalogVariant] = []
    auth_type: str = "api_key"  # "api_key" or "oauth"
    models: list[str] = []


class CreateProviderRequest(BaseModel):
    name: str
    type: str
    api_key: str = ""  # Optional for OAuth-based providers (e.g., chatgpt)
    display_name: str = ""
    base_url: str = ""
    variant_id: str | None = None
    is_default: bool = False


class UpdateProviderRequest(BaseModel):
    display_name: str | None = None
    api_key: str | None = None
    base_url: str | None = None
    enabled: bool | None = None
    is_default: bool | None = None
    extra_models: list[str] | None = None
    proxy_enabled: bool | None = None
    proxy_url: str | None = None


def _mask_key(api_key: str) -> str:
    if len(api_key) <= 8:
        return "****"
    return api_key[:4] + "****" + api_key[-4:]


def _to_response(p) -> ProviderResponse:
    extra_models = []
    proxy_enabled = False
    proxy_url = ""
    if hasattr(p, "extra") and p.extra:
        try:
            import json

            extra = json.loads(p.extra) if isinstance(p.extra, str) else p.extra
            extra_models = extra.get("extra_models", [])
            proxy_enabled = bool(extra.get("proxy_enabled", False))
            proxy_url = extra.get("proxy_url", "")
        except Exception:
            pass
    is_oauth = p.provider_type in _OAUTH_PROVIDER_TYPES
    return ProviderResponse(
        name=p.name,
        display_name=p.display_name,
        type=p.provider_type,
        is_default=p.is_default,
        enabled=p.enabled,
        base_url=p.base_url,
        api_key_preview="OAuth" if is_oauth else _mask_key(p.api_key),
        auth_type="oauth" if is_oauth else "api_key",
        extra_models=extra_models,
        proxy_enabled=proxy_enabled,
        proxy_url=proxy_url,
    )


# Providers whose credentials are an OAuth token managed outside ProviderConfig.
# The catalog's ``auth_type`` is the source of truth for *creating* one; this
# set is what existing rows are checked against.
#
# ``gemini-subscription`` was withdrawn from the catalog in 0.19.6 (Google's
# Antigravity ToS forbids third-party software on an Antigravity OAuth login;
# violating accounts get a 403 and a single appeal). Rows created before the
# withdrawal must still render as OAuth — not show a masked key — so the type
# stays in this set even though it can no longer be created.
_RETIRED_OAUTH_PROVIDER_TYPES = frozenset({"gemini-subscription"})
_OAUTH_PROVIDER_TYPES = (
    frozenset(name for name, entry in PROVIDER_CATALOG.items() if entry.get("auth_type") == "oauth")
    | _RETIRED_OAUTH_PROVIDER_TYPES
)


@router.get("/catalog", response_model=list[CatalogEntry])
async def get_catalog(user: User = Depends(get_current_user)):
    return [
        CatalogEntry(
            type=k,
            display_name=v["display_name"],
            base_url=v.get("base_url", ""),
            auth_type=v.get("auth_type", "api_key"),
            models=v.get("models", []),
            variants=[
                CatalogVariant(id=vv["id"], display_name=vv["display_name"], base_url=vv["base_url"])
                for vv in v.get("variants", [])
            ],
        )
        for k, v in PROVIDER_CATALOG.items()
    ]


@router.get("", response_model=list[ProviderResponse])
async def list_provider_endpoints(user: User = Depends(get_current_user)):
    providers = await list_providers()
    return [_to_response(p) for p in providers]


@router.post("", response_model=ProviderResponse, status_code=201)
async def create_provider_endpoint(req: CreateProviderRequest, user: User = Depends(get_current_user)):
    existing = await get_provider(req.name)
    if existing:
        raise HTTPException(status_code=409, detail="Provider already exists")

    catalog = PROVIDER_CATALOG.get(req.type)
    if catalog is None:
        if req.type in _RETIRED_OAUTH_PROVIDER_TYPES:
            raise HTTPException(
                status_code=410,
                detail=(
                    "This provider has been withdrawn: Google's Antigravity Terms of Service prohibit "
                    "third-party software on an Antigravity OAuth login and accounts are suspended for it. "
                    "Use a Gemini API key provider instead."
                ),
            )
        raise HTTPException(status_code=400, detail=f"Unknown provider type: {req.type}")
    variant_url = resolve_catalog_variant(req.type, req.variant_id)
    base_url = req.base_url or variant_url or catalog.get("base_url", "")

    # OAuth-based providers (e.g., chatgpt) don't need an api_key
    auth_type = catalog.get("auth_type", "api_key")
    if auth_type == "oauth":
        api_key = req.api_key or "oauth-managed"  # placeholder; auth handled externally
    else:
        if not req.api_key:
            raise HTTPException(status_code=400, detail="API key is required")
        api_key = req.api_key

    display_name = req.display_name or catalog["display_name"]

    p = await create_provider(
        name=req.name,
        provider_type=req.type,
        api_key=api_key,
        display_name=display_name,
        base_url=base_url,
        is_default=req.is_default,
    )
    _invalidate_provider_models_cache(req.name)
    return _to_response(p)


@router.patch("/{name}", response_model=ProviderResponse)
async def update_provider_endpoint(name: str, req: UpdateProviderRequest, user: User = Depends(get_current_user)):
    existing = await get_provider(name)
    if not existing:
        raise HTTPException(status_code=404, detail="Provider not found")

    if req.is_default:
        await set_default_provider(name)

    # Handle extra_models / proxy_enabled / proxy_url — merge into extra JSON
    # without early-returning so other PATCH fields (api_key, base_url, etc.)
    # in the same request are also applied and response uses decrypted ProviderInfo.
    updated_extra = dict(existing.extra or {})
    if req.extra_models is not None or req.proxy_enabled is not None or req.proxy_url is not None:
        import json as _json

        async with async_session_factory() as session:
            result = await session.execute(select(ProviderConfig).where(ProviderConfig.name == name))
            row = result.scalar_one_or_none()
            if row:
                try:
                    extra = _json.loads(row.extra) if row.extra else {}
                except Exception:
                    extra = {}
                if req.extra_models is not None:
                    extra["extra_models"] = req.extra_models
                if req.proxy_enabled is not None:
                    extra["proxy_enabled"] = req.proxy_enabled
                if req.proxy_url is not None:
                    extra["proxy_url"] = req.proxy_url
                row.extra = _json.dumps(extra)
                await session.commit()
                updated_extra = extra

    updates = {
        k: v
        for k, v in req.model_dump().items()
        if v is not None and k not in ("extra_models", "proxy_enabled", "proxy_url")
    }
    if req.is_default:
        updates.pop("is_default", None)

    p = await update_provider(name, **updates) if updates else await get_provider(name)
    if not p:
        raise HTTPException(status_code=404, detail="Provider not found")
    _invalidate_provider_models_cache(name)
    extra = p.extra or updated_extra
    extra_models = extra.get("extra_models", []) if req.extra_models is None else req.extra_models
    proxy_enabled = extra.get("proxy_enabled", False) if req.proxy_enabled is None else req.proxy_enabled
    proxy_url = extra.get("proxy_url", "") if req.proxy_url is None else req.proxy_url
    return ProviderResponse(
        name=p.name,
        display_name=p.display_name,
        type=p.provider_type,
        is_default=p.is_default,
        enabled=p.enabled,
        base_url=p.base_url,
        api_key_preview=_mask_key(p.api_key) if p.provider_type not in _OAUTH_PROVIDER_TYPES else "OAuth",
        auth_type="oauth" if p.provider_type in _OAUTH_PROVIDER_TYPES else "api_key",
        extra_models=extra_models,
        proxy_enabled=proxy_enabled,
        proxy_url=proxy_url,
    )


@router.delete("/{name}", status_code=204)
async def delete_provider_endpoint(name: str, user: User = Depends(get_current_user)):
    ok = await delete_provider(name)
    if not ok:
        raise HTTPException(status_code=404, detail="Provider not found")
    _invalidate_provider_models_cache(name)


@router.get("/{name}/models")
async def get_provider_models(name: str, user: User = Depends(get_current_user)):
    p = await get_provider(name)
    if not p:
        raise HTTPException(status_code=404, detail="Provider not found")

    # ChatGPT subscription provider — live model list from /codex/models,
    # unioned with static presets and user-configured extra models.
    if p.provider_type == "chatgpt":
        from crabagent.core.provider_store import CHATGPT_MODELS
        from crabagent.serve.api.chatgpt_auth import _codex_model_cache, get_codex_model_slugs

        try:
            dynamic = await get_codex_model_slugs()
        except Exception as e:
            # Fall back to the static registry, but say so: a silent fallback
            # makes a partial picker (missing the newest slugs, no
            # reasoning_efforts) indistinguishable from the real list.
            logger.warning("Failed to fetch live ChatGPT models for %s: %s", name, e)
            dynamic = []
        ordered = list(dict.fromkeys(dynamic + list(CHATGPT_MODELS)))
        models = [
            {
                "id": m,
                "owned_by": "chatgpt",
                **(
                    {"reasoning_efforts": _codex_model_cache.get("efforts", {})[m]}
                    if m in _codex_model_cache.get("efforts", {})
                    else {}
                ),
            }
            for m in ordered
        ]
        existing_ids = {m["id"] for m in models}
        for mid in p.extra.get("extra_models", []):
            if mid and mid not in existing_ids:
                models.append({"id": mid, "owned_by": "custom"})
        return models

    # Gemini subscription — Antigravity has no model-list endpoint, so serve
    # the registry (plus extras). Each entry carries the thinking levels the
    # picker may offer; the level is appended to the id at request time.
    if p.provider_type == "gemini-subscription":
        from crabagent.core.gemini_subscription.client import GEMINI_SUBSCRIPTION_MODELS, supported_efforts

        # Always include reasoning_efforts (empty list = no thinking levels);
        # the picker would otherwise fall back to low/medium/high.
        models = [
            {"id": m, "owned_by": "google", "reasoning_efforts": supported_efforts(m)}
            for m in GEMINI_SUBSCRIPTION_MODELS
        ]
        existing_ids = {m["id"] for m in models}
        for mid in p.extra.get("extra_models", []):
            if mid and mid not in existing_ids:
                models.append({"id": mid, "owned_by": "custom"})
        return models

    extra_models = tuple(p.extra.get("extra_models", []) or ())
    cache_key = (name, p.provider_type, p.base_url or "", extra_models)
    now = time.monotonic()
    cached = _models_cache.get(cache_key)
    if cached is not None and now - cached[0] < _MODELS_CACHE_TTL:
        return [dict(m) for m in cached[1]]

    async def _fetch_upstream() -> list[dict]:
        fetched: list[dict] = []
        try:
            from crabagent.core.proxy import resolve_llm_proxy

            proxy = await resolve_llm_proxy(p)
            client_kwargs: dict = {"timeout": 10.0}
            if proxy:
                client_kwargs["proxy"] = proxy
            headers = {"Authorization": f"Bearer {p.api_key}"}
            if p.provider_type == "opencode-go":
                # OpenCode Go rejects requests missing x-opencode-session
                # (see provider_store.opencode_extra_headers).
                from crabagent.core.provider_store import opencode_extra_headers

                headers.update(opencode_extra_headers())
            async with httpx.AsyncClient(**client_kwargs) as client:
                resp = await client.get(
                    f"{p.base_url}/models",
                    headers=headers,
                )
                resp.raise_for_status()
                data = resp.json()
            for m in data.get("data", []):
                mid = m.get("id", "")
                if mid:
                    fetched.append({"id": mid, "owned_by": m.get("owned_by", "")})
        except Exception as e:
            # If API fails but we have extra_models, still return those.
            # Log it: this branch used to swallow the error silently, so a
            # stale hand-typed extra_models list looked like "the provider
            # only offers these models" with no hint that the live list
            # never loaded.
            logger.warning("Failed to fetch models for provider %s (%s): %s", name, p.base_url, e)
            if not extra_models:
                raise HTTPException(status_code=502, detail=f"Failed to fetch models: {e}")
            # Do not cache a fallback-only result: otherwise one transient
            # network error pins the picker to the stale extra_models for
            # the whole cache TTL.
            seen = {m["id"] for m in fetched}
            for mid in extra_models:
                if mid and mid not in seen:
                    seen.add(mid)
                    fetched.append({"id": mid, "owned_by": "custom"})
            return fetched

        # Merge extra_models (user-defined, not returned by API)
        existing_ids = {m["id"] for m in fetched}
        for mid in extra_models:
            if mid and mid not in existing_ids:
                fetched.append({"id": mid, "owned_by": "custom"})
        _models_cache[cache_key] = (time.monotonic(), fetched)
        return fetched

    task = _models_inflight.get(cache_key)
    if task is None or task.done():
        task = asyncio.create_task(_fetch_upstream())
        _models_inflight[cache_key] = task

        def _cleanup(_done: asyncio.Task, _key=cache_key) -> None:
            if _models_inflight.get(_key) is _done:
                _models_inflight.pop(_key, None)

        task.add_done_callback(_cleanup)

    models = await asyncio.shield(task)
    return [dict(m) for m in models]
