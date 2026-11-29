"""Gemini subscription (Google AI Pro / Ultra) OAuth API — Antigravity protocol.

Endpoints mirror the ChatGPT subscription module so the Provider panel can
treat both the same way:

    GET  /gemini/auth/status            → logged in? token expiry, account email
    POST /gemini/auth/start             → authorization URL + whether loopback is available
    POST /gemini/auth/wait              → long-poll: wait for Google's redirect (loopback)
    POST /gemini/auth/exchange          → swap a pasted code for tokens (remote fallback)
    POST /gemini/auth/logout            → forget the tokens
    GET  /gemini/account                → tier + per-model quota buckets
    GET  /gemini/models                 → static model list

Antigravity's OAuth client is registered with a loopback redirect
(``http://localhost:51121/oauth-callback``). When the browser and the server
share a machine, ``/auth/wait`` captures the redirect automatically. When the
Web UI is used remotely (Tailscale from a phone) Google still redirects to
the *server's* localhost, so the user copies the ``code`` from the URL bar
and submits it through ``/auth/exchange``.
"""

from __future__ import annotations

import logging
from typing import Any

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel

from crabagent.core.database import User
from crabagent.core.gemini_subscription import oauth
from crabagent.core.gemini_subscription.client import (
    GEMINI_SUBSCRIPTION_MODELS,
    ensure_ready,
    fetch_quota,
)
from crabagent.core.gemini_subscription.oauth import GeminiAuthError
from crabagent.serve.deps import get_current_user

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/gemini", tags=["gemini"])

# Upper bound for the loopback long-poll. Browsers/ proxies drop idle SSE /
# long-polls around 60–120 s, so the UI re-polls in slices instead of holding
# one connection for the full 15-minute authorization window.
WAIT_SLICE_SECONDS = 110.0


class AuthStatus(BaseModel):
    authenticated: bool
    email: str = ""
    expires_at: int | None = None
    error: str | None = None


class StartAuthResponse(BaseModel):
    auth_url: str
    state: str
    expires_in: int
    loopback: bool = False
    redirect_uri: str = ""


class WaitRequest(BaseModel):
    state: str
    timeout: float = WAIT_SLICE_SECONDS


class ExchangeRequest(BaseModel):
    state: str
    code: str = ""


class QuotaBucket(BaseModel):
    id: str = ""
    name: str = ""
    window: str = ""
    remaining_fraction: float | None = None
    reset_time: str = ""
    description: str = ""


class QuotaSummaryGroup(BaseModel):
    id: str = ""
    name: str = ""
    description: str = ""
    buckets: list[QuotaBucket] = []


class QuotaSummary(BaseModel):
    """Official ``retrieveUserQuotaSummary`` view: groups × (weekly, 5h)."""

    groups: list[QuotaSummaryGroup] = []
    description: str = ""


class QuotaGroup(BaseModel):
    id: str
    name: str
    models: list[str] = []
    model_count: int = 0
    remaining_fraction: float | None = None
    reset_time: str = ""
    # ``weekly`` / ``5h`` when projected from the official summary.
    window: str = ""
    description: str = ""


class AccountInfo(BaseModel):
    email: str = ""
    name: str = ""
    tier: str = ""
    tier_name: str = ""
    project: str = ""
    # Fine-grained buckets straight from Google (model × thinking level).
    quota: list[dict[str, Any]] = []
    # Rows for the usage bars: one per (group, window) when the official
    # summary is available, else the 5-hour pools folded from ``quota``.
    groups: list[QuotaGroup] = []
    # Official ``retrieveUserQuotaSummary`` (weekly + 5h per model group).
    summary: QuotaSummary | None = None
    # Earliest five-hour reset = when the current sprint window rolls.
    window_reset_time: str = ""
    error: str | None = None


def _to_http(e: GeminiAuthError) -> HTTPException:
    return HTTPException(status_code=e.status_code or 502, detail=str(e))


@router.get("/auth/status", response_model=AuthStatus)
async def auth_status(user: User = Depends(get_current_user)):
    """Whether a Google account is linked. Refreshes the token if expired."""
    auth = oauth.read_auth()
    if not auth or not auth.get("refresh_token"):
        return AuthStatus(authenticated=False)
    try:
        await oauth.get_access_token()
    except GeminiAuthError as e:
        return AuthStatus(authenticated=False, error=str(e))
    info = auth.get("user") or {}
    return AuthStatus(
        authenticated=True,
        email=info.get("email", ""),
        expires_at=auth.get("expires_at"),
    )


@router.post("/auth/start", response_model=StartAuthResponse)
async def start_auth(user: User = Depends(get_current_user)):
    """Create the Google consent URL and report whether loopback capture is possible."""
    started = oauth.start_auth()
    return StartAuthResponse(**started)


async def _finalize_login() -> AuthStatus:
    """Fetch account info for the freshly stored token and persist it."""
    access_token = await oauth.get_access_token()
    info = await oauth.fetch_userinfo(access_token)
    auth = oauth.update_auth(user=info)
    from crabagent.core.gemini_subscription.client import reset_setup_cache

    reset_setup_cache()
    return AuthStatus(authenticated=True, email=info.get("email", ""), expires_at=auth.get("expires_at"))


@router.post("/auth/wait", response_model=AuthStatus)
async def wait_auth(req: WaitRequest, user: User = Depends(get_current_user)):
    """Long-poll until Google redirects back to the loopback port, then log in.

    Returns ``authenticated=False`` with ``error="pending"`` when the slice
    elapses without a redirect so the UI can simply poll again. Any other
    error (port busy, Google denied, session expired) is final.
    """
    try:
        await oauth.wait_for_loopback_code(req.state, timeout=min(req.timeout, WAIT_SLICE_SECONDS))
    except GeminiAuthError as e:
        if e.status_code == 408:
            return AuthStatus(authenticated=False, error="pending")
        raise _to_http(e) from e
    try:
        await oauth.exchange_code(req.state, "")
        return await _finalize_login()
    except GeminiAuthError as e:
        raise _to_http(e) from e


@router.post("/auth/exchange", response_model=AuthStatus)
async def exchange_auth(req: ExchangeRequest, user: User = Depends(get_current_user)):
    """Complete login with a pasted authorization code (remote-access fallback)."""
    try:
        await oauth.exchange_code(req.state, req.code)
        return await _finalize_login()
    except GeminiAuthError as e:
        raise _to_http(e) from e


@router.post("/auth/logout")
async def logout(user: User = Depends(get_current_user)):
    """Forget the Google tokens (does not revoke them server-side)."""
    oauth.clear_auth()
    from crabagent.core.gemini_subscription.client import reset_setup_cache

    reset_setup_cache()
    return {"status": "ok"}


@router.get("/account", response_model=AccountInfo)
async def account_info(user: User = Depends(get_current_user)):
    """Tier, project and live quota for the linked Google account.

    Quota is best-effort: tier/project info is still useful on its own when
    Google's quota endpoint fails.
    """
    try:
        client, data = await ensure_ready()
    except GeminiAuthError as e:
        return AccountInfo(error=str(e))
    fetched: dict[str, Any] = {}
    error: str | None = None
    try:
        fetched = await fetch_quota(client, data.project)
    except GeminiAuthError as e:
        error = str(e)
    auth = oauth.read_auth() or {}
    info = auth.get("user") or {}
    return AccountInfo(
        email=info.get("email", ""),
        name=info.get("name", ""),
        tier=data.tier,
        tier_name=data.tier_name,
        project=data.project,
        quota=fetched.get("buckets", []),
        groups=fetched.get("groups", []),
        summary=fetched.get("summary"),
        window_reset_time=fetched.get("window_reset_time", ""),
        error=error,
    )


@router.get("/models")
async def list_models(user: User = Depends(get_current_user)):
    """Base model names plus the thinking levels each one accepts.

    The picker offers ``reasoning_efforts`` as its effort options; the level
    is appended to the model id at request time.
    """
    from crabagent.core.gemini_subscription.client import supported_efforts

    # Always include the field: the picker falls back to low/medium/high when
    # it is absent, which is wrong for models that take no thinking level.
    return [
        {"id": m, "owned_by": "google", "reasoning_efforts": supported_efforts(m)} for m in GEMINI_SUBSCRIPTION_MODELS
    ]
