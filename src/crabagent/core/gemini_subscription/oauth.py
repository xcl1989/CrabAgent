"""Google OAuth2 for the Gemini subscription provider (Antigravity protocol).

Google retired the Gemini CLI login for individual / AI Pro / AI Ultra accounts
on 2026-06-18 (gemini-cli PR #28905). Those accounts are served by the
**Antigravity** client instead, which uses its own OAuth application, extra
scopes (``aicode`` …) and a loopback redirect. This module implements that
flow:

1. ``start_auth()`` builds the consent URL (PKCE) and, unless disabled, opens a
   one-shot listener on ``ANTIGRAVITY_CALLBACK_PORT`` so Google's redirect
   delivers the code automatically.
2. ``exchange_code()`` swaps the code for tokens — either from the loopback
   capture or from a code the user pasted (remote-access fallback: the
   redirect lands on the *server's* localhost, which a phone cannot reach).

The client ID / secret below are Google's *installed application* credentials
that ship inside Antigravity (same constants CLIProxyAPI uses). Per Google's
OAuth guide (https://developers.google.com/identity/protocols/oauth2#installed)
such a secret "is obviously not treated as a secret".
"""

from __future__ import annotations

import asyncio
import base64
import hashlib
import html
import json
import logging
import os
import secrets
import socket
import time
import urllib.parse
from dataclasses import dataclass, field
from typing import Any

import httpx

logger = logging.getLogger(__name__)

# ── Constants (Antigravity Hub, same as CLIProxyAPI internal/auth/antigravity) ──
ANTIGRAVITY_CLIENT_ID = "1071006060591-tmhssin2h21lcre235vtolojh4g403ep.apps.googleusercontent.com"
ANTIGRAVITY_CLIENT_SECRET = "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"
ANTIGRAVITY_CALLBACK_PORT = 51121
ANTIGRAVITY_SCOPES = [
    "https://www.googleapis.com/auth/cloud-platform",
    "https://www.googleapis.com/auth/userinfo.email",
    "https://www.googleapis.com/auth/userinfo.profile",
    "https://www.googleapis.com/auth/aicode",
    "https://www.googleapis.com/auth/cclog",
    "https://www.googleapis.com/auth/experimentsandconfigs",
]
GEMINI_AUTH_URL = "https://accounts.google.com/o/oauth2/v2/auth"
GEMINI_TOKEN_URL = "https://oauth2.googleapis.com/token"
GEMINI_USERINFO_URL = "https://www.googleapis.com/oauth2/v2/userinfo"
# Antigravity's registered redirect. Must match the OAuth client exactly.
ANTIGRAVITY_REDIRECT_URI = f"http://localhost:{ANTIGRAVITY_CALLBACK_PORT}/oauth-callback"
# Set to "0" to skip the loopback listener (e.g. the port is taken or the
# server runs headless far from the browser) and rely on pasted codes only.
ANTIGRAVITY_LOOPBACK = os.getenv("GEMINI_OAUTH_LOOPBACK", "1") != "0"

GEMINI_TOKEN_DIR = os.getenv(
    "GEMINI_TOKEN_DIR",
    os.path.expanduser("~/.crabagent/gemini"),
)
GEMINI_AUTH_FILE = os.path.join(GEMINI_TOKEN_DIR, os.getenv("GEMINI_AUTH_FILE", "auth.json"))

# Pending authorization-code sessions (state -> PKCE verifier). In-memory on
# purpose: a login must complete within the same server process.
_PENDING_TTL = 15 * 60.0


class GeminiAuthError(Exception):
    """Raised when the Gemini OAuth flow or a Code Assist call fails."""

    def __init__(self, message: str, *, status_code: int | None = None, detail: Any = None) -> None:
        super().__init__(message)
        self.status_code = status_code
        self.detail = detail


@dataclass
class PendingAuth:
    state: str
    code_verifier: str
    created_at: float = field(default_factory=time.time)
    # Set when the loopback listener captured Google's redirect.
    code: str | None = None
    code_error: str | None = None
    # Resolved by the loopback handler once a code (or error) arrives.
    captured: asyncio.Future | None = None


_pending: dict[str, PendingAuth] = {}
# Loopback listener lifecycle, keyed by state.
_listeners: dict[str, asyncio.AbstractServer] = {}


def _b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).decode().rstrip("=")


def _http_client(proxy: str = "") -> httpx.AsyncClient:
    """HTTP client honouring the same proxy resolution as the LLM providers."""
    kwargs: dict[str, Any] = {"timeout": httpx.Timeout(30.0, connect=15.0)}
    if proxy:
        kwargs["proxy"] = proxy
    return httpx.AsyncClient(**kwargs)


async def resolve_proxy() -> str:
    """Proxy for every Google request made by the Gemini subscription provider.

    Unlike ``resolve_llm_proxy(provider)`` this must work *before* any chat
    request exists (the login itself talks to Google), so there may be no
    ``ProviderInfo`` yet. Resolution order:

    1. the ``gemini-subscription`` provider's own ``proxy_enabled/proxy_url``
       (the user opted in on the Provider panel)
    2. global ``llm_proxy`` / ``proxy`` settings — Google endpoints are
       unreachable from some networks without a proxy, so unlike ordinary
       providers we do not require an explicit per-provider opt-in
    3. direct connection

    Never raises: proxy problems surface as a connection error on the actual
    request, which carries the endpoint in its message.
    """
    try:
        from sqlalchemy import select

        from crabagent.core.database import ProviderConfig, async_session_factory
        from crabagent.core.proxy import _get_setting

        async with async_session_factory() as db:
            row = (
                (await db.execute(select(ProviderConfig).where(ProviderConfig.provider_type == "gemini-subscription")))
                .scalars()
                .first()
            )
        if row is not None and row.extra:
            import json as _json

            extra = _json.loads(row.extra) if isinstance(row.extra, str) else (row.extra or {})
            if extra.get("proxy_enabled"):
                url = (extra.get("proxy_url") or "").strip()
                if url:
                    return url
        for key in ("llm_proxy", "proxy"):
            value = await _get_setting(key)
            if value:
                return value
    except Exception:  # pragma: no cover — proxy resolution is best-effort
        logger.debug("Gemini proxy resolution failed", exc_info=True)
    return ""


# ── Token file helpers ───────────────────────────────────────────────────


def read_auth() -> dict[str, Any] | None:
    try:
        with open(GEMINI_AUTH_FILE) as f:
            data = json.load(f)
        return data if isinstance(data, dict) else None
    except (OSError, json.JSONDecodeError):
        return None


def _write_auth(data: dict[str, Any]) -> None:
    os.makedirs(GEMINI_TOKEN_DIR, exist_ok=True)
    tmp = GEMINI_AUTH_FILE + ".tmp"
    with open(tmp, "w") as f:
        json.dump(data, f, indent=2)
    os.replace(tmp, GEMINI_AUTH_FILE)
    try:
        os.chmod(GEMINI_AUTH_FILE, 0o600)
    except OSError:  # pragma: no cover — best effort on exotic filesystems
        pass


def update_auth(**fields: Any) -> dict[str, Any]:
    """Merge ``fields`` into the stored auth file (e.g. account ``user`` info)."""
    merged = {**(read_auth() or {}), **fields}
    _write_auth(merged)
    return merged


def clear_auth() -> None:
    try:
        os.remove(GEMINI_AUTH_FILE)
    except FileNotFoundError:
        pass


def is_logged_in() -> bool:
    """Whether a refreshable token from the *current* OAuth client exists.

    The access token itself may be expired (it gets refreshed on demand), but
    a token minted by the retired Gemini CLI app is reported as logged out so
    the UI prompts for a fresh Antigravity login.
    """
    auth = read_auth()
    return bool(auth and auth.get("refresh_token") and _token_from_current_client(auth))


# ── OAuth flow ───────────────────────────────────────────────────────────


def start_auth() -> dict[str, Any]:
    """Create an authorization URL + PKCE verifier and cache it under ``state``.

    Synchronous on purpose (called from a sync-ish FastAPI handler); the
    loopback listener is opened lazily by :func:`wait_for_loopback_code`.
    """
    verifier = _b64url(secrets.token_bytes(64))
    state = secrets.token_hex(32)
    _gc_pending()
    _pending[state] = PendingAuth(state=state, code_verifier=verifier)
    params = {
        "client_id": ANTIGRAVITY_CLIENT_ID,
        "redirect_uri": ANTIGRAVITY_REDIRECT_URI,
        "response_type": "code",
        "scope": " ".join(ANTIGRAVITY_SCOPES),
        "access_type": "offline",
        "prompt": "consent",
        "code_challenge": _b64url(hashlib.sha256(verifier.encode()).digest()),
        "code_challenge_method": "S256",
        "state": state,
    }
    return {
        "state": state,
        "auth_url": f"{GEMINI_AUTH_URL}?{urllib.parse.urlencode(params)}",
        "expires_in": int(_PENDING_TTL),
        # Tells the UI whether Google's redirect can be captured automatically.
        "loopback": ANTIGRAVITY_LOOPBACK and _loopback_port_free(),
        "redirect_uri": ANTIGRAVITY_REDIRECT_URI,
    }


def _loopback_port_free() -> bool:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        try:
            s.bind(("127.0.0.1", ANTIGRAVITY_CALLBACK_PORT))
            return True
        except OSError:
            return False


def _gc_pending() -> None:
    now = time.time()
    for key, pending in list(_pending.items()):
        if now - pending.created_at > _PENDING_TTL:
            _pending.pop(key, None)
            _close_listener(key)


async def wait_for_loopback_code(state: str, timeout: float | None = None) -> str:
    """Listen on the Antigravity callback port until Google redirects back.

    Returns the authorization code. Raises :class:`GeminiAuthError` when the
    port cannot be bound (another CrabAgent instance mid-login, or the real
    Antigravity app) — callers fall back to asking the user to paste the code.
    """
    pending = _pending.get(state)
    if pending is None:
        raise GeminiAuthError("Authorization session expired or unknown. Please start login again.", status_code=400)
    loop = asyncio.get_running_loop()
    pending.captured = loop.create_future()
    deadline = (timeout or _PENDING_TTL) - (time.time() - pending.created_at)
    try:
        server = await asyncio.start_server(
            lambda r, w: _handle_loopback(r, w, pending), "127.0.0.1", ANTIGRAVITY_CALLBACK_PORT
        )
    except OSError as e:
        pending.captured = None
        raise GeminiAuthError(
            f"Cannot listen on port {ANTIGRAVITY_CALLBACK_PORT} for Google's redirect ({e}). "
            "Paste the authorization code manually instead.",
            status_code=409,
        ) from e
    _listeners[state] = server
    try:
        return await asyncio.wait_for(pending.captured, timeout=max(1.0, deadline))
    except TimeoutError as e:
        raise GeminiAuthError("Google login timed out. Please start again.", status_code=408) from e
    finally:
        _close_listener(state)


async def _handle_loopback(reader: asyncio.StreamReader, writer: asyncio.StreamWriter, pending: PendingAuth) -> None:
    """Minimal HTTP handler for Google's ``/oauth-callback?code=…&state=…``."""
    try:
        request_line = await asyncio.wait_for(reader.readline(), timeout=10)
        parts = request_line.decode("latin-1").split()
        path = parts[1] if len(parts) > 1 else "/"
        # Drain headers (we do not need them).
        while True:
            line = await asyncio.wait_for(reader.readline(), timeout=10)
            if line in (b"\r\n", b"\n", b""):
                break
        query = urllib.parse.urlparse(path).query
        params = urllib.parse.parse_qs(query)
        code = (params.get("code") or [""])[0]
        error = (params.get("error") or [""])[0]
        returned_state = (params.get("state") or [""])[0]
        if returned_state and returned_state != pending.state:
            body = "<h2>Login state mismatch</h2><p>Please start the login again from CrabAgent.</p>"
            status = "400 Bad Request"
        elif code:
            pending.code = code
            body = (
                "<h2>Google 登录成功</h2><p>可以关闭此页面，回到 CrabAgent 继续使用。</p>"
                "<script>window.close&&setTimeout(()=>window.close(),1500)</script>"
            )
            status = "200 OK"
        else:
            pending.code_error = error or "missing code"
            body = f"<h2>Google 授权失败</h2><p>{html.escape(error or 'No authorization code was returned.')}</p>"
            status = "400 Bad Request"
        payload = body.encode()
        writer.write(
            b"HTTP/1.1 " + status.encode() + b"\r\n"
            b"Content-Type: text/html; charset=utf-8\r\n"
            b"Content-Length: " + str(len(payload)).encode() + b"\r\n"
            b"Connection: close\r\n\r\n" + payload
        )
        await writer.drain()
    except Exception as e:  # pragma: no cover — network-level failures
        pending.code_error = str(e)
    finally:
        try:
            writer.close()
        except Exception:  # pragma: no cover
            pass
        fut = pending.captured
        if fut is not None and not fut.done():
            if pending.code:
                fut.set_result(pending.code)
            elif pending.code_error:
                fut.set_exception(
                    GeminiAuthError(f"Google denied authorization: {pending.code_error}", status_code=403)
                )


def _close_listener(state: str) -> None:
    server = _listeners.pop(state, None)
    if server is not None:
        try:
            server.close()
        except Exception:  # pragma: no cover
            pass


async def exchange_code(state: str, code: str) -> dict[str, Any]:
    """Swap the authorization code for access/refresh tokens and persist them.

    ``code`` may be empty when the loopback listener already captured it.
    """
    pending = _pending.pop(state, None)
    if pending is None:
        raise GeminiAuthError("Authorization session expired or unknown. Please start login again.", status_code=400)
    code = (code or pending.code or "").strip()
    if not code:
        raise GeminiAuthError("Authorization code is empty.", status_code=400)

    data = {
        "client_id": ANTIGRAVITY_CLIENT_ID,
        "client_secret": ANTIGRAVITY_CLIENT_SECRET,
        "code": code,
        "code_verifier": pending.code_verifier,
        "redirect_uri": ANTIGRAVITY_REDIRECT_URI,
        "grant_type": "authorization_code",
    }
    async with _http_client(await resolve_proxy()) as client:
        resp = await client.post(
            GEMINI_TOKEN_URL, data=data, headers={"Content-Type": "application/x-www-form-urlencoded"}
        )
    if resp.status_code != 200:
        detail = _safe_error(resp)
        raise GeminiAuthError(f"Token exchange failed: {detail}", status_code=502, detail=resp.text[:500])
    tokens = resp.json()
    if not tokens.get("access_token"):
        raise GeminiAuthError("Google did not return an access token.", status_code=502)
    _persist_tokens(tokens)
    return read_auth() or {}


async def refresh_access_token(refresh_token: str) -> dict[str, Any]:
    data = {
        "client_id": ANTIGRAVITY_CLIENT_ID,
        "client_secret": ANTIGRAVITY_CLIENT_SECRET,
        "refresh_token": refresh_token,
        "grant_type": "refresh_token",
    }
    async with _http_client(await resolve_proxy()) as client:
        resp = await client.post(
            GEMINI_TOKEN_URL, data=data, headers={"Content-Type": "application/x-www-form-urlencoded"}
        )
    if resp.status_code != 200:
        # Google revokes refresh tokens that stay unused for ~6 months, or when
        # the user removes the app in their Google account. Either way the only
        # way forward is a fresh login — surface that instead of a raw 400.
        raise GeminiAuthError(
            f"Token refresh failed ({_safe_error(resp)}). Please log in to Google again.",
            status_code=401,
            detail=resp.text[:500],
        )
    return _persist_tokens(resp.json())


def _persist_tokens(tokens: dict[str, Any]) -> dict[str, Any]:
    existing = read_auth() or {}
    access_token = tokens.get("access_token") or existing.get("access_token", "")
    # Google omits refresh_token on refresh responses; keep the one we have.
    refresh_token = tokens.get("refresh_token") or existing.get("refresh_token", "")
    expires_at = int(time.time()) + int(tokens.get("expires_in") or 3600)
    merged = {
        **existing,
        "access_token": access_token,
        "refresh_token": refresh_token,
        "expires_at": expires_at,
        "scope": tokens.get("scope") or existing.get("scope", ""),
        # Which OAuth app minted the refresh token. A refresh must go to the
        # same client, so a stale token from the retired Gemini CLI app is
        # treated as "not logged in" instead of being refreshed into a 400.
        # Tokens minted by *this* login always belong to the current client.
        "client_id": ANTIGRAVITY_CLIENT_ID,
    }
    _write_auth(merged)
    return merged


def _token_from_current_client(auth: dict[str, Any]) -> bool:
    """Only tokens explicitly minted by the Antigravity client are refreshable.

    Files written before the protocol switch carry no ``client_id``; those
    refresh tokens belong to the retired Gemini CLI app and would fail with
    ``invalid_grant`` here, so they count as stale.
    """
    return auth.get("client_id") == ANTIGRAVITY_CLIENT_ID


def _relogin_error(reason: str) -> GeminiAuthError:
    return GeminiAuthError(
        f"{reason} Please log in with Google again (Settings → Providers → Gemini → Login).",
        status_code=401,
    )


async def get_access_token() -> str:
    """Return a valid access token, refreshing when it is (about to be) expired."""
    auth = read_auth()
    if not auth or not auth.get("refresh_token"):
        raise GeminiAuthError(
            "Gemini subscription not logged in. Go to Settings → Providers → Gemini → Login with Google first.",
            status_code=401,
        )
    if not _token_from_current_client(auth):
        # Stale token from the retired Gemini CLI login: its scopes lack the
        # Antigravity ``aicode`` grant, so even a valid access token is useless.
        raise _relogin_error("Stored Google login predates the Antigravity protocol switch.")
    if auth.get("access_token") and time.time() < float(auth.get("expires_at") or 0) - 120:
        return auth["access_token"]
    refreshed = await refresh_access_token(auth["refresh_token"])
    return refreshed["access_token"]


async def fetch_userinfo(access_token: str) -> dict[str, Any]:
    async with _http_client(await resolve_proxy()) as client:
        resp = await client.get(GEMINI_USERINFO_URL, headers={"Authorization": f"Bearer {access_token}"})
    if resp.status_code != 200:
        return {}
    try:
        data = resp.json()
    except ValueError:
        return {}
    return {
        "email": data.get("email", ""),
        "name": data.get("name", ""),
        "picture": data.get("picture", ""),
    }


def _safe_error(resp: httpx.Response) -> str:
    try:
        body = resp.json()
        return str(body.get("error_description") or body.get("error") or body)
    except ValueError:
        return resp.text[:300]
