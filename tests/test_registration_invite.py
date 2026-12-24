import asyncio
from datetime import timedelta

import pytest
from fastapi import FastAPI
from httpx import ASGITransport, AsyncClient
from sqlalchemy import select
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from crabagent.core.database import AppSetting, User, UserPreference, get_db
from crabagent.serve.api import auth, settings
from crabagent.serve.deps import _user_cache
from crabagent.serve.services.auth import create_access_token
from crabagent.serve.services.invitations import INVITE_KEY


@pytest.fixture
async def site(tmp_path):
    engine = create_async_engine(f"sqlite+aiosqlite:///{tmp_path / 'registration.db'}")
    async with engine.begin() as conn:
        for model in (User, AppSetting, UserPreference):
            await conn.run_sync(model.__table__.create)
    sessions = async_sessionmaker(engine, expire_on_commit=False)
    async with sessions() as db:
        for i, role in enumerate(("admin", "user"), 1):
            db.add(User(id=i, username=role, role=role, password_hash="unused", enabled=True))
        await db.commit()

    async def database():
        async with sessions() as db:
            yield db

    app = FastAPI()
    app.include_router(auth.router)
    app.include_router(settings.router)
    app.dependency_overrides[get_db] = database
    _user_cache.clear()
    auth._attempts.clear()
    try:
        async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
            yield client, sessions
    finally:
        _user_cache.clear()
        auth._attempts.clear()
        await engine.dispose()


def headers(uid=1):
    return {"Authorization": "Bearer " + create_access_token(uid)}


async def issue(c):
    return (await c.post("/auth/invite", headers=headers())).json()["code"]


async def register(c, code, name="alice"):
    return await c.post("/auth/register", json={"username": name, "password": "test-password", "invite_code": code})


async def test_atomic_single_use(site):
    c, _ = site
    assert (await register(c, "")).status_code == 403
    old = await issue(c)
    code = await issue(c)
    assert (await register(c, old)).status_code == 403
    assert (await register(c, code, "admin")).status_code == 409
    results = await asyncio.gather(register(c, code), register(c, code, "bob"))
    assert sorted(r.status_code for r in results) == [201, 403]
    assert next(r.json()["role"] for r in results if r.status_code == 201) == "user"
    assert not (await c.get("/auth/config")).json()["expires_at"]


async def test_revoke_expire(site):
    c, sessions = site
    code = await issue(c)
    assert (await c.get("/auth/config")).json()["expires_at"]
    assert (await c.delete("/auth/invite", headers=headers())).status_code == 200
    assert (await register(c, code)).status_code == 403
    code = await issue(c)
    async with sessions() as db:
        row = await db.scalar(select(AppSetting).where(AppSetting.key == INVITE_KEY))
        assert code not in row.value
        row.updated_at -= timedelta(hours=25)
        await db.commit()
    assert not (await c.get("/auth/config")).json()["expires_at"]
    assert (await register(c, code)).status_code == 403


async def test_member_access(site):
    c, _ = site
    await issue(c)
    assert (await c.post("/auth/invite", headers=headers(2))).status_code == 403
    assert (await c.delete("/auth/invite", headers=headers(2))).status_code == 403
    for uid in (1, 2):
        assert INVITE_KEY not in (await c.get("/settings", headers=headers(uid))).json()
        assert (
            await c.put("/settings", headers=headers(uid), json={"settings": {INVITE_KEY: "bad"}})
        ).status_code == 403
    payload = {"settings": {"proxy": "private"}}
    assert (await c.put("/settings", headers=headers(), json=payload)).status_code == 200
    assert (await c.put("/settings", headers=headers(2), json=payload)).status_code == 403
    assert "proxy" not in (await c.get("/settings", headers=headers(2))).json()


async def test_rate_limit(site):
    c, _ = site
    for _ in range(10):
        assert (await register(c, "wrong")).status_code == 403
    assert (await register(c, "wrong")).status_code == 429
