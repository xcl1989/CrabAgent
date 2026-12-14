"""Device pairing for the iOS companion app (roadmap: iOS F1).

Flow: the desktop shows a one-time code and its QR image; the phone scans it
and redeems the code for a long-lived device-scoped JWT. Codes are single-use
and expire after 10 minutes. Devices can be listed and revoked individually.

Settings (``app_settings`` table, same pattern as ``push_config``):
- ``mobile_link_config`` — JSON ``{"server_url": ..., "default_workspace": ...}``
  ``server_url`` is the single address the phone stores. Prefer the Tailscale
  HTTPS name when its ingress is enabled: it works on the same Wi-Fi *and*
  away from home. Without Tailscale, use the LAN address (same Wi-Fi only).
"""

from __future__ import annotations

import hashlib
import re
import secrets
from datetime import UTC, datetime, timedelta

import segno
from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from crabagent.core.config import settings
from crabagent.core.database import AppSetting, PairedDevice, User, get_db
from crabagent.serve.deps import get_current_user

router = APIRouter(prefix="/pairing", tags=["pairing"])

CODE_TTL = timedelta(minutes=10)
CODE_BYTES = 12  # 192 bits; base64url so the QR stays small
_SETTING_KEY = "mobile_link_config"

# code -> (user_id, expires_at). In-memory on purpose: a restart invalidates
# outstanding codes, which is the safe failure mode for a one-time secret.
_pending: dict[str, tuple[int, datetime]] = {}


class PairResponse(BaseModel):
    code: str
    qr_svg: str
    expires_in: int
    server_url: str
    """Every address the phone may try, best first (Tailscale, then LAN)."""
    server_urls: list[str]


class RedeemRequest(BaseModel):
    code: str
    device_name: str = ""


class RedeemResponse(BaseModel):
    access_token: str
    token_type: str = "bearer"
    device_id: int
    server_url: str
    """Every address the desktop is reachable at, best first."""
    server_urls: list[str]
    default_workspace: str


class DeviceInfo(BaseModel):
    id: int
    name: str
    kind: str
    created_at: str
    last_used_at: str | None


class LinkConfig(BaseModel):
    server_url: str = ""
    default_workspace: str = ""
    """Additional addresses (LAN when Tailscale is primary). `server_url` stays
    first so older clients keep working."""
    extra_urls: list[str] = []
    """Optional explicit whitelist of workspaces the phone may see and hand off to.
    When empty, falls back to ``default_workspace`` + recent conversation workspaces."""
    allowed_workspaces: list[str] = []


# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------


async def load_link_config(db: AsyncSession) -> LinkConfig:
    row = (await db.execute(select(AppSetting).where(AppSetting.key == _SETTING_KEY))).scalar_one_or_none()
    if not row or not row.value:
        return LinkConfig()
    try:
        import json

        return LinkConfig(**{k: v for k, v in json.loads(row.value).items() if k in LinkConfig.model_fields})
    except Exception:
        return LinkConfig()


async def save_link_config(db: AsyncSession, cfg: LinkConfig) -> None:
    import json

    row = (await db.execute(select(AppSetting).where(AppSetting.key == _SETTING_KEY))).scalar_one_or_none()
    blob = json.dumps(cfg.model_dump(), ensure_ascii=False)
    if row:
        row.value = blob
    else:
        # updated_at is NOT NULL on this table; ORM default covers it.
        db.add(AppSetting(key=_SETTING_KEY, value=blob))
    await db.commit()


def _normalize_server_url(url: str) -> str:
    url = (url or "").strip().rstrip("/")
    if url and not url.startswith(("http://", "https://")):
        raise HTTPException(status_code=400, detail="服务器地址需以 http:// 或 https:// 开头")
    return url


# ---------------------------------------------------------------------------
# Routes
# ---------------------------------------------------------------------------


def _all_urls(cfg: LinkConfig, *, include_live_lan: bool = False) -> list[str]:
    """Primary first, then extras, optionally followed by the Mac's live LAN
    address so a phone on the same Wi-Fi can pair even without Tailscale."""

    out: list[str] = []
    for u in [cfg.server_url, *cfg.extra_urls]:
        if u and u not in out:
            out.append(u)
    if include_live_lan:
        from crabagent.serve.api.tailscale import _lan_ip

        lan_ip = _lan_ip()
        if lan_ip:
            lan_url = f"http://{lan_ip}:{settings.serve_port}"
            if lan_url not in out:
                out.append(lan_url)
    return out


@router.get("/config", response_model=LinkConfig)
async def get_link_config(user: User = Depends(get_current_user), db: AsyncSession = Depends(get_db)) -> LinkConfig:
    return await load_link_config(db)


def _normalize_workspace_path(raw: str, *, require_exists: bool = False) -> str:
    from pathlib import Path

    cleaned = (raw or "").strip()
    if not cleaned:
        return ""
    p = Path(cleaned).expanduser()
    if require_exists and not p.is_dir():
        raise HTTPException(status_code=400, detail=f"工作区目录不存在：{cleaned}")
    return str(p.resolve()) if p.is_dir() else cleaned


async def resolve_mobile_workspaces(db: AsyncSession, user_id: int) -> tuple[str, list[str]]:
    """Return ``(default_workspace, workspaces)`` exposed to and allowed for mobile.

    - If ``cfg.allowed_workspaces`` is configured (non-empty), mobile strictly sees
      those configured directories (with ``default_workspace`` placed first if set),
      instead of pulling historical conversation directories.
    - If ``cfg.allowed_workspaces`` is empty, falls back to ``default_workspace``
      plus up to 30 recent non-empty conversation workspaces.
    """
    from pathlib import Path

    from crabagent.core.database import Conversation

    cfg = await load_link_config(db)
    seen: set[str] = set()
    workspaces: list[str] = []

    def _add(raw: str | None) -> None:
        if not raw:
            return
        p = Path(raw).expanduser()
        if not p.is_dir():
            return
        resolved = str(p.resolve())
        if resolved not in seen:
            seen.add(resolved)
            workspaces.append(resolved)

    _add(cfg.default_workspace)
    if cfg.allowed_workspaces:
        for ws in cfg.allowed_workspaces:
            _add(ws)
    else:
        rows = (
            await db.execute(
                select(Conversation.workspace)
                .where(Conversation.user_id == user_id, Conversation.workspace != "")
                .order_by(Conversation.updated_at.desc())
                .limit(30)
            )
        ).scalars().all()
        for ws in rows:
            _add(ws)

    default_ws = cfg.default_workspace
    if default_ws:
        dp = Path(default_ws).expanduser()
        if dp.is_dir():
            default_ws = str(dp.resolve())
    return default_ws, workspaces


@router.put("/config", response_model=LinkConfig)
async def update_link_config(
    req: LinkConfig, user: User = Depends(get_current_user), db: AsyncSession = Depends(get_db)
) -> LinkConfig:
    req.server_url = _normalize_server_url(req.server_url)
    req.extra_urls = [_normalize_server_url(u) for u in req.extra_urls if u]
    req.default_workspace = req.default_workspace.strip()
    normalized_allowed: list[str] = []
    for raw_ws in req.allowed_workspaces:
        if not (raw_ws or "").strip():
            continue
        resolved = _normalize_workspace_path(raw_ws, require_exists=True)
        if resolved and resolved not in normalized_allowed:
            normalized_allowed.append(resolved)
    req.allowed_workspaces = normalized_allowed
    await save_link_config(db, req)
    return req


@router.post("/code", response_model=PairResponse)
async def create_pairing_code(
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> PairResponse:
    """Create a fresh one-time pairing code, replacing any outstanding one for this user."""

    for code, (uid, _) in list(_pending.items()):
        if uid == user.id:
            _pending.pop(code, None)
    code = secrets.token_urlsafe(CODE_BYTES)
    expires = datetime.now(UTC) + CODE_TTL
    _pending[code] = (user.id, expires)
    cfg = await load_link_config(db)
    urls = _all_urls(cfg, include_live_lan=True)
    if not urls and settings.mobile_server_url:
        urls = [_normalize_server_url(settings.mobile_server_url)]
    urls = [u for u in urls if u]
    return PairResponse(
        code=code,
        qr_svg=_qr_svg(pair_payload(code, urls)),
        expires_in=int(CODE_TTL.total_seconds()),
        server_url=urls[0] if urls else "",
        server_urls=urls,
    )


def _qr_svg(payload: str) -> str:
    """QR as an inline SVG that scales to any container.

    ``segno.svg_inline`` emits fixed pixel width/height and no ``viewBox``,
    which makes the image crop instead of scale when CSS resizes it. Rewrite
    the header to a pure ``viewBox`` form so the browser scales it losslessly.
    """

    svg = segno.make(payload, error="m").svg_inline(scale=6, border=2, dark="#1f2937")
    m = re.match(r'<svg width="(\d+)" height="(\d+)"([^>]*)>', svg)
    if not m:
        return svg
    w, h, rest = m.group(1), m.group(2), m.group(3)
    return svg.replace(m.group(0), f'<svg viewBox="0 0 {w} {h}" preserveAspectRatio="xMidYMid meet"{rest}>', 1)


def pair_payload(code: str, server_urls: list[str]) -> str:
    """Content of the pairing QR code. Kept tiny so the code stays easy to scan.

    ``crabagent://pair?code=<code>&server=<url>&server=<url>`` — one ``server``
    per address (Tailscale first, LAN second). The phone probes them in order
    and keeps the first that answers, so the user never chooses. No ``server``
    at all means the phone asks for an address.
    """

    from urllib.parse import quote

    return "crabagent://pair?code=" + code + "".join("&server=" + quote(u, safe="") for u in server_urls)


@router.post("/redeem", response_model=RedeemResponse)
async def redeem_pairing_code(req: RedeemRequest, db: AsyncSession = Depends(get_db)) -> RedeemResponse:
    """Exchange a one-time code for a device-scoped token. Unauthenticated by design: the code is the credential."""

    from crabagent.serve.services.auth import create_access_token

    code = req.code.strip()
    entry = _pending.pop(code, None) if code else None
    if not entry:
        raise HTTPException(status_code=400, detail="配对码无效或已使用")
    user_id, expires = entry
    if datetime.now(UTC) > expires:
        raise HTTPException(status_code=400, detail="配对码已过期，请在桌面重新生成")
    user = await db.get(User, user_id)
    if not user or not user.enabled:
        raise HTTPException(status_code=403, detail="账号不可用")
    name = req.device_name.strip()[:100] or "iPhone"
    device = PairedDevice(user_id=user_id, name=name, kind="ios")
    db.add(device)
    await db.flush()
    token = create_access_token(
        user_id, timedelta(days=settings.mobile_device_token_days), device_id=device.id, device_name=name
    )
    device.token_hint = hashlib.sha256(token.encode()).hexdigest()[:16]
    await db.commit()
    await db.refresh(device)
    cfg = await load_link_config(db)
    urls = _all_urls(cfg, include_live_lan=True)
    return RedeemResponse(
        access_token=token,
        device_id=device.id,
        server_url=urls[0] if urls else "",
        server_urls=urls,
        default_workspace=cfg.default_workspace,
    )


@router.get("/devices", response_model=list[DeviceInfo])
async def list_devices(
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> list[DeviceInfo]:
    rows = (
        await db.execute(
            select(PairedDevice)
            .where(PairedDevice.user_id == user.id, PairedDevice.revoked_at.is_(None))
            .order_by(PairedDevice.id.desc())
        )
    ).scalars().all()
    return [
        DeviceInfo(
            id=d.id,
            name=d.name,
            kind=d.kind,
            created_at=d.created_at.isoformat() if d.created_at else "",
            last_used_at=d.last_used_at.isoformat() if d.last_used_at else None,
        )
        for d in rows
    ]


@router.delete("/devices/{device_id}")
async def revoke_device(
    device_id: int,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> dict:
    row = (
        await db.execute(select(PairedDevice).where(PairedDevice.id == device_id, PairedDevice.user_id == user.id))
    ).scalar_one_or_none()
    if not row:
        raise HTTPException(status_code=404, detail="设备不存在")
    row.revoked_at = datetime.now()
    await db.commit()
    return {"status": "ok"}
