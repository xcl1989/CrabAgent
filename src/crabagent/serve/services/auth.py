from __future__ import annotations

import asyncio
from datetime import UTC, datetime, timedelta

from jose import JWTError, jwt
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from crabagent.core.auth_utils import hash_password, verify_password
from crabagent.core.config import settings

ALGORITHM = "HS256"
MIN_PASSWORD_BYTES = 8
MAX_PASSWORD_BYTES = 72


def create_access_token(
    user_id: int,
    expires_delta: timedelta | None = None,
    *,
    device_id: int | None = None,
    device_name: str = "",
    token_version: int = 0,
) -> str:
    expire = datetime.now(UTC) + (expires_delta or timedelta(minutes=settings.jwt_expire_minutes))
    payload: dict = {"sub": str(user_id), "exp": expire}
    if device_id is not None:
        # Device-scoped token: revocable per device via paired_devices.revoked_at.
        payload["dev"] = device_id
        payload["typ"] = "device"
    else:
        payload["ver"] = int(token_version or 0)
    return jwt.encode(payload, settings.jwt_secret, algorithm=ALGORITHM)


def is_session_token_current(payload: dict | None, user) -> bool:
    """Verify a non-device JWT matches the user's current token_version.

    Legacy tokens issued before ``token_version`` existed omit ``ver`` and stay
    valid while ``user.token_version == 0``; once the user changes their
    password (bumping ``token_version``), all prior session JWTs are rejected.
    Device-scoped tokens are revoked independently via ``paired_devices``.
    """
    if not payload or user is None:
        return False
    if token_device_id(payload) is not None:
        return True
    user_ver = int(getattr(user, "token_version", 0) or 0)
    if user_ver == 0:
        return True
    raw_ver = payload.get("ver")
    try:
        return int(raw_ver) == user_ver
    except (TypeError, ValueError):
        return False


def token_device_id(payload: dict | None) -> int | None:
    """Return the paired-device id a JWT belongs to, or None for a plain session token."""
    if not payload or payload.get("typ") != "device":
        return None
    try:
        return int(payload["dev"])
    except (KeyError, TypeError, ValueError):
        return None


def decode_access_token(token: str) -> dict | None:
    try:
        payload = jwt.decode(token, settings.jwt_secret, algorithms=[ALGORITHM])
        return payload
    except JWTError:
        return None


async def get_user_by_username(db: AsyncSession, username: str):
    from crabagent.core.database import User

    result = await db.execute(select(User).where(User.username == username))
    return result.scalar_one_or_none()


async def get_user_by_id(db: AsyncSession, user_id: int):
    from crabagent.core.database import User

    result = await db.execute(select(User).where(User.id == user_id))
    return result.scalar_one_or_none()


async def register_user(db: AsyncSession, username: str, password: str):
    from crabagent.core.database import User

    existing = await get_user_by_username(db, username)
    if existing:
        return None

    user = User(
        username=username,
        password_hash=hash_password(password),
        role="user",
        enabled=True,
    )
    db.add(user)
    await db.commit()
    await db.refresh(user)
    return user


# Historical CLI accounts were provisioned with this fixed password. Login with
# this exact credential is rejected for those usernames only; users who changed
# their password (or any other user whose password happens to be "cli") can
# still authenticate normally.
_LEGACY_CLI_USERNAMES = {"cli_user", "__cli__"}
_LEGACY_CLI_PASSWORD = "cli"


async def authenticate_user(db: AsyncSession, username: str, password: str):
    user = await get_user_by_username(db, username)
    if not user or not user.enabled:
        return None
    if username in _LEGACY_CLI_USERNAMES and password == _LEGACY_CLI_PASSWORD:
        return None
    if not verify_password(password, user.password_hash):
        return None
    return user


class PasswordChangeError(ValueError):
    """Domain validation error during password change."""


async def change_user_password(
    db: AsyncSession,
    user_id: int,
    current_password: str,
    new_password: str,
):
    """Verify the current password, store the new bcrypt hash, and rotate token_version."""
    from crabagent.core.database import INITIAL_ADMIN_PASSWORD, User
    from crabagent.serve.deps import _user_cache

    user = await db.get(User, user_id)
    if not user or not user.enabled:
        raise PasswordChangeError("User not found or disabled")

    if not current_password:
        raise PasswordChangeError("Current password is required")

    valid = await asyncio.to_thread(verify_password, current_password, user.password_hash)
    if not valid:
        raise PasswordChangeError("Current password is incorrect")

    encoded_len = len(new_password.encode("utf-8"))
    if encoded_len < MIN_PASSWORD_BYTES or encoded_len > MAX_PASSWORD_BYTES:
        raise PasswordChangeError(
            f"New password must be {MIN_PASSWORD_BYTES}–{MAX_PASSWORD_BYTES} UTF-8 bytes"
        )

    if new_password == current_password:
        raise PasswordChangeError("New password must be different from the current password")

    if user.username == "admin" and new_password == INITIAL_ADMIN_PASSWORD:
        raise PasswordChangeError("Admin password cannot be set to the default initial password")

    user.password_hash = await asyncio.to_thread(hash_password, new_password)
    user.token_version = int(getattr(user, "token_version", 0) or 0) + 1
    await db.commit()
    await db.refresh(user)
    _user_cache.pop(user.id, None)

    new_token = create_access_token(user.id, token_version=user.token_version)
    return user, new_token
