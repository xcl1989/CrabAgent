from __future__ import annotations

from datetime import UTC, datetime, timedelta

from jose import JWTError, jwt
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from crabagent.core.auth_utils import hash_password, verify_password
from crabagent.core.config import settings

ALGORITHM = "HS256"


def create_access_token(
    user_id: int,
    expires_delta: timedelta | None = None,
    *,
    device_id: int | None = None,
    device_name: str = "",
) -> str:
    expire = datetime.now(UTC) + (expires_delta or timedelta(minutes=settings.jwt_expire_minutes))
    payload: dict = {"sub": str(user_id), "exp": expire}
    if device_id is not None:
        # Device-scoped token: revocable per device via paired_devices.revoked_at.
        payload["dev"] = device_id
        payload["typ"] = "device"
    return jwt.encode(payload, settings.jwt_secret, algorithm=ALGORITHM)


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
