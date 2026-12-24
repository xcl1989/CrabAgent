from __future__ import annotations

import hashlib
import secrets
import time
from collections import OrderedDict
from datetime import UTC, datetime, timedelta

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from pydantic import BaseModel
from sqlalchemy import delete, select
from sqlalchemy.ext.asyncio import AsyncSession

from crabagent.core.database import AppSetting, User, get_db
from crabagent.serve.deps import get_current_user, oauth2_scheme
from crabagent.serve.services.invitations import INVITE_KEY

router = APIRouter(prefix="/auth", tags=["auth"])


class RegisterRequest(BaseModel):
    invite_code: str = ""
    username: str
    password: str


class LoginRequest(BaseModel):
    username: str
    password: str


class UserResponse(BaseModel):
    id: int
    username: str
    role: str


class TokenResponse(BaseModel):
    access_token: str
    token_type: str = "bearer"


class ChangePasswordRequest(BaseModel):
    current_password: str
    new_password: str


class ChangePasswordResponse(BaseModel):
    status: str = "ok"
    access_token: str
    token_type: str = "bearer"


_lifetime = timedelta(hours=24)
_attempts: OrderedDict[str, tuple[float, int]] = OrderedDict()


def _check_rate(request: Request):
    # Bounded per-process buckets for the single-host deployment.
    host = request.client.host if request.client else "unknown"
    now = time.monotonic()
    start, count = _attempts.pop(host, (now, 0))
    if now - start >= 60:
        start, count = now, 0
    _attempts[host] = (start, count + 1)
    if len(_attempts) > 4096:
        _attempts.popitem(last=False)
    if count >= 10:
        raise HTTPException(429, "Too many registration attempts")


def _digest(code: str):
    normalized = code.strip().replace("-", "").upper()
    return hashlib.sha256(normalized.encode()).hexdigest()


def _active_invite():
    return (AppSetting.key == INVITE_KEY) & (AppSetting.updated_at > datetime.now(UTC).replace(tzinfo=None) - _lifetime)


async def _invite_admin(user=Depends(get_current_user), token: str = Depends(oauth2_scheme)):
    from crabagent.serve.services.auth import decode_access_token, token_device_id

    if user.role != "admin" or token_device_id(decode_access_token(token)) is not None:
        raise HTTPException(403, "Administrator session required")


@router.get("/config")
async def registration_config(response: Response, db: AsyncSession = Depends(get_db)):
    response.headers["Cache-Control"] = "no-store"
    issued = await db.scalar(select(AppSetting.updated_at).where(_active_invite()))
    return {"expires_at": issued.replace(tzinfo=UTC) + _lifetime if issued else None}


@router.post("/invite", dependencies=[Depends(_invite_admin)])
async def issue_invite(response: Response, db: AsyncSession = Depends(get_db)):
    response.headers["Cache-Control"] = "no-store"
    alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
    code = "-".join("".join(secrets.choice(alphabet) for _ in range(4)) for _ in range(4))
    await db.execute(delete(AppSetting).where(AppSetting.key == INVITE_KEY))
    now = datetime.now(UTC)
    db.add(AppSetting(key=INVITE_KEY, value=_digest(code), updated_at=now.replace(tzinfo=None)))
    await db.commit()
    return {"code": code, "expires_at": now + _lifetime}


@router.delete("/invite", dependencies=[Depends(_invite_admin)])
async def revoke_invite(db: AsyncSession = Depends(get_db)):
    await db.execute(delete(AppSetting).where(AppSetting.key == INVITE_KEY))
    await db.commit()
    return {"status": "ok"}


@router.post("/register", response_model=UserResponse, status_code=201)
async def register(request: Request, req: RegisterRequest, db: AsyncSession = Depends(get_db)):
    from crabagent.serve.services.auth import register_user

    _check_rate(request)
    if len(req.password.encode()) > 72:
        raise HTTPException(400, "Password exceeds 72 bytes")
    if len(req.username) < 2 or len(req.password) < 6:
        raise HTTPException(status_code=400, detail="Username must be >= 2 chars, password >= 6 chars")

    # Claim the invite in the same transaction that register_user commits.
    claimed = await db.execute(delete(AppSetting).where(_active_invite(), AppSetting.value == _digest(req.invite_code)))
    if claimed.rowcount != 1:
        await db.rollback()
        raise HTTPException(403, "Invalid or expired invitation")
    user = await register_user(db, req.username, req.password)
    if not user:
        await db.rollback()
        raise HTTPException(status_code=409, detail="Username already exists")
    return UserResponse(id=user.id, username=user.username, role=user.role)


@router.post("/login", response_model=TokenResponse)
async def login(req: LoginRequest, db: AsyncSession = Depends(get_db)):
    from crabagent.serve.services.auth import authenticate_user, create_access_token

    user = await authenticate_user(db, req.username, req.password)
    if not user:
        raise HTTPException(status_code=401, detail="Invalid credentials")
    token = create_access_token(user.id, token_version=int(getattr(user, "token_version", 0) or 0))
    return TokenResponse(access_token=token)


@router.get("/me", response_model=UserResponse)
async def get_me(user=Depends(get_current_user)):
    return UserResponse(id=user.id, username=user.username, role=user.role)


@router.post("/change-password", response_model=ChangePasswordResponse)
async def change_password(
    req: ChangePasswordRequest,
    user=Depends(get_current_user),
    token: str = Depends(oauth2_scheme),
    db: AsyncSession = Depends(get_db),
):
    from crabagent.serve.services.auth import (
        PasswordChangeError,
        change_user_password,
        decode_access_token,
        token_device_id,
    )

    payload = decode_access_token(token)
    if token_device_id(payload) is not None:
        raise HTTPException(status_code=403, detail="Device tokens cannot change account password")

    try:
        _, new_token = await change_user_password(
            db,
            user.id,
            req.current_password,
            req.new_password,
        )
    except PasswordChangeError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc

    return ChangePasswordResponse(status="ok", access_token=new_token)


class UpdateUserRequest(BaseModel):
    locale: str | None = None


@router.patch("/user")
async def update_user(
    req: UpdateUserRequest,
    user=Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    if req.locale is not None:
        persisted_user = await db.get(User, user.id)
        if not persisted_user:
            raise HTTPException(status_code=404, detail="User not found")
        persisted_user.locale = req.locale
        await db.commit()
        from crabagent.serve.deps import _user_cache

        _user_cache.pop(user.id, None)
        return {"status": "ok", "locale": persisted_user.locale}
    return {"status": "ok", "locale": user.locale}
