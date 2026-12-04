"""Regression: creating a session with a workspace must not expire the cached User.

``ensure_session_binding`` rolls back and re-begins the transaction on whatever session
it is given (to grab SQLite's writer lock). Run on the request's own session that
expired every loaded object — including the ``User`` stored in ``deps._user_cache`` —
so the *next* request touching ``user.id`` died with DetachedInstanceError (since 0.18.6,
surfaced whenever a client creates a session with a non-empty workspace and immediately
prompts it).
"""

from __future__ import annotations

import pytest
from fastapi import FastAPI
from httpx import ASGITransport, AsyncClient
from sqlalchemy import inspect as sa_inspect
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from crabagent.core import database as db
from crabagent.serve import deps
from crabagent.serve.api.prompt import router as prompt_router
from crabagent.serve.api.session import router as session_router


@pytest.fixture
async def client(tmp_path, monkeypatch):
    engine = create_async_engine(f"sqlite+aiosqlite:///{tmp_path / 'sess.db'}")
    async with engine.begin() as conn:
        await conn.run_sync(db.Base.metadata.create_all)
    factory = async_sessionmaker(engine, expire_on_commit=False)
    monkeypatch.setattr(db, "async_session_factory", factory)
    async with factory() as s:
        from crabagent.core.auth_utils import hash_password

        s.add(db.User(id=1, username="admin", password_hash=hash_password("x"), role="admin", enabled=True))
        await s.commit()

    async def database():
        async with factory() as session:
            yield session

    app = FastAPI()
    app.include_router(session_router, prefix="/api")
    app.include_router(prompt_router, prefix="/api")
    app.dependency_overrides[db.get_db] = database
    app.dependency_overrides[deps.get_current_user] = deps.get_current_user
    deps._user_cache.clear()
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as c:
        yield c
    deps._user_cache.clear()
    await engine.dispose()


def _token() -> str:
    from crabagent.serve.services.auth import create_access_token

    return create_access_token(1)


async def test_cached_user_survives_session_creation_with_workspace(client, tmp_path):
    headers = {"Authorization": f"Bearer {_token()}"}
    ws = tmp_path / "proj"
    ws.mkdir()

    created = await client.post("/api/sessions", json={"workspace": str(ws)}, headers=headers)
    assert created.status_code == 201, created.text
    sid = created.json()["session_id"]

    # The binding ran (or tried to) — the cached user must still be usable.
    cached = deps._user_cache.get(1)
    assert cached is not None
    state = sa_inspect(cached[1])
    assert not state.expired, "ensure_session_binding expired the cached User via rollback"
    assert cached[1].id == 1

    # Follow-up request that touches user.id must not 500.
    fetched = await client.get(f"/api/sessions/{sid}", headers=headers)
    assert fetched.status_code == 200, fetched.text
