from __future__ import annotations

import datetime
import time

from fastapi import Depends, HTTPException, status
from fastapi.security import OAuth2PasswordBearer
from sqlalchemy.ext.asyncio import AsyncSession

from crabagent.core.database import User, get_db

oauth2_scheme = OAuth2PasswordBearer(tokenUrl="/api/auth/login")

_user_cache: dict[int, tuple[float, User]] = {}
_USER_CACHE_TTL = 60.0


async def get_owned_conversation(db: AsyncSession, session_id: str, user: User):
    from crabagent.serve.services import conversation as conv_svc

    conv = await conv_svc.get_conversation(db, session_id)
    if not conv:
        raise HTTPException(status_code=404, detail="Session not found")
    if conv.user_id != user.id:
        raise HTTPException(status_code=403, detail="Not your session")
    return conv


async def get_current_user(
    token: str = Depends(oauth2_scheme),
    db: AsyncSession = Depends(get_db),
) -> User:
    from crabagent.serve.services.auth import decode_access_token, get_user_by_id, is_session_token_current

    payload = decode_access_token(token)
    if not payload:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid token")

    try:
        user_id = int(payload["sub"])
    except (KeyError, ValueError):
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid token payload")

    # Device tokens never use the user cache: revocation must take effect on
    # the very next request, not within the cache TTL. Check before the cache
    # lookup so a cached user can never short-circuit the device check.
    from crabagent.serve.services.auth import token_device_id

    device_id = token_device_id(payload)
    if device_id is not None:
        from sqlalchemy import select

        from crabagent.core.database import PairedDevice

        row = (await db.execute(select(PairedDevice).where(PairedDevice.id == device_id))).scalar_one_or_none()
        if not row or row.revoked_at is not None or row.user_id != user_id:
            raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Device pairing revoked")
        user = await get_user_by_id(db, user_id)
        if not user or not user.enabled:
            raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="User not found or disabled")
        now_dt = datetime.datetime.now()
        if row.last_used_at is None or (now_dt - row.last_used_at).total_seconds() >= 60:
            row.last_used_at = now_dt
            await db.commit()
        return user

    now = time.time()
    cached = _user_cache.get(user_id)
    if cached and now - cached[0] < _USER_CACHE_TTL:
        if not is_session_token_current(payload, cached[1]):
            raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Session expired")
        return cached[1]

    user = await get_user_by_id(db, user_id)
    if not user or not user.enabled:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="User not found or disabled")
    if not is_session_token_current(payload, user):
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Session expired")

    _user_cache[user_id] = (now, user)
    return user
