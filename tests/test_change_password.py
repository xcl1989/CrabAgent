from __future__ import annotations

from datetime import UTC, datetime, timedelta

import pytest
from fastapi import FastAPI
from httpx import ASGITransport, AsyncClient
from jose import jwt
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from crabagent.core.auth_utils import hash_password
from crabagent.core.config import settings
from crabagent.core.database import INITIAL_ADMIN_PASSWORD, PairedDevice, User, get_db
from crabagent.serve.api.auth import router
from crabagent.serve.deps import _user_cache
from crabagent.serve.services.auth import ALGORITHM, create_access_token


def _make_app(sessions):
    async def override_db():
        async with sessions() as db:
            yield db

    app = FastAPI()
    app.include_router(router)
    app.dependency_overrides[get_db] = override_db
    return app


@pytest.mark.asyncio
async def test_change_password_rotates_token_version_and_invalidates_old_sessions(tmp_path):
    engine = create_async_engine(f"sqlite+aiosqlite:///{tmp_path / 'pw.db'}")
    async with engine.begin() as conn:
        await conn.run_sync(User.__table__.create)
        await conn.run_sync(PairedDevice.__table__.create)
    sessions = async_sessionmaker(engine, expire_on_commit=False)

    async with sessions() as db:
        user = User(
            id=1,
            username="alice",
            password_hash=hash_password("old-secret-123"),
            role="user",
            token_version=0,
            enabled=True,
        )
        db.add(user)
        await db.commit()

    app = _make_app(sessions)
    _user_cache.clear()
    try:
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
            # Legacy JWT without a `ver` claim still works while token_version == 0.
            legacy_token = jwt.encode(
                {"sub": "1", "exp": datetime.now(UTC) + timedelta(hours=1)},
                settings.jwt_secret,
                algorithm=ALGORITHM,
            )
            me_legacy = await client.get("/auth/me", headers={"Authorization": f"Bearer {legacy_token}"})
            assert me_legacy.status_code == 200
            assert me_legacy.json() == {"id": 1, "username": "alice", "role": "user"}

            # Login gives a fresh token with ver=0.
            login_res = await client.post(
                "/auth/login",
                json={"username": "alice", "password": "old-secret-123"},
            )
            assert login_res.status_code == 200
            old_token = login_res.json()["access_token"]

            # Populate _user_cache with the user before changing password.
            assert (await client.get("/auth/me", headers={"Authorization": f"Bearer {old_token}"})).status_code == 200

            # Wrong current password returns 400 (NOT 401 so web client doesn't force logout).
            bad_pw = await client.post(
                "/auth/change-password",
                headers={"Authorization": f"Bearer {old_token}"},
                json={"current_password": "wrong-password", "new_password": "new-secret-456"},
            )
            assert bad_pw.status_code == 400

            # Too short / too long / identical passwords rejected with 400.
            for invalid in ("short7!", "a" * 73, "old-secret-123"):
                resp = await client.post(
                    "/auth/change-password",
                    headers={"Authorization": f"Bearer {old_token}"},
                    json={"current_password": "old-secret-123", "new_password": invalid},
                )
                assert resp.status_code == 400

            # Valid password change succeeds and issues a new token.
            ok = await client.post(
                "/auth/change-password",
                headers={"Authorization": f"Bearer {old_token}"},
                json={"current_password": "old-secret-123", "new_password": "new-secret-456"},
            )
            assert ok.status_code == 200
            new_token = ok.json()["access_token"]
            assert new_token != old_token

            # New token works immediately.
            me_new = await client.get("/auth/me", headers={"Authorization": f"Bearer {new_token}"})
            assert me_new.status_code == 200

            # Both old login token and legacy token are now rejected even with warm _user_cache.
            assert (await client.get("/auth/me", headers={"Authorization": f"Bearer {old_token}"})).status_code == 401
            assert (
                await client.get("/auth/me", headers={"Authorization": f"Bearer {legacy_token}"})
            ).status_code == 401

            # Old password no longer logs in; new password logs in and produces a valid token.
            assert (
                await client.post("/auth/login", json={"username": "alice", "password": "old-secret-123"})
            ).status_code == 401
            relogin = await client.post("/auth/login", json={"username": "alice", "password": "new-secret-456"})
            assert relogin.status_code == 200
            relogin_token = relogin.json()["access_token"]
            assert (
                await client.get("/auth/me", headers={"Authorization": f"Bearer {relogin_token}"})
            ).status_code == 200
    finally:
        _user_cache.clear()
        await engine.dispose()


@pytest.mark.asyncio
async def test_device_token_blocked_and_admin_initial_password_disallowed(tmp_path):
    engine = create_async_engine(f"sqlite+aiosqlite:///{tmp_path / 'pw_guard.db'}")
    async with engine.begin() as conn:
        await conn.run_sync(User.__table__.create)
        await conn.run_sync(PairedDevice.__table__.create)
    sessions = async_sessionmaker(engine, expire_on_commit=False)

    async with sessions() as db:
        admin = User(
            id=1,
            username="admin",
            password_hash=hash_password("already-changed-pw"),
            role="admin",
            token_version=1,
            enabled=True,
        )
        device = PairedDevice(id=10, user_id=1, name="iPhone", kind="ios")
        db.add_all([admin, device])
        await db.commit()

    app = _make_app(sessions)
    _user_cache.clear()
    try:
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
            device_token = create_access_token(1, device_id=10, device_name="iPhone")
            # Device token cannot change password.
            blocked = await client.post(
                "/auth/change-password",
                headers={"Authorization": f"Bearer {device_token}"},
                json={"current_password": "already-changed-pw", "new_password": "another-strong-pw"},
            )
            assert blocked.status_code == 403

            # Admin cannot reset password back to INITIAL_ADMIN_PASSWORD (even if length >= 8).
            admin_token = create_access_token(1, token_version=1)
            if len(INITIAL_ADMIN_PASSWORD.encode("utf-8")) >= 8:
                revert = await client.post(
                    "/auth/change-password",
                    headers={"Authorization": f"Bearer {admin_token}"},
                    json={"current_password": "already-changed-pw", "new_password": INITIAL_ADMIN_PASSWORD},
                )
                assert revert.status_code == 400

            # Changing password via web token still leaves paired device token working.
            changed = await client.post(
                "/auth/change-password",
                headers={"Authorization": f"Bearer {admin_token}"},
                json={"current_password": "already-changed-pw", "new_password": "brand-new-admin-pw"},
            )
            assert changed.status_code == 200
            me_device = await client.get("/auth/me", headers={"Authorization": f"Bearer {device_token}"})
            assert me_device.status_code == 200
    finally:
        _user_cache.clear()
        await engine.dispose()
