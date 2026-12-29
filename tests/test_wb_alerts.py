from datetime import datetime, timedelta
from types import SimpleNamespace

import httpx
import pytest
from fastapi import FastAPI
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from crabagent.core import database
from crabagent.core.database import Base, Todo, User, WorkbenchApp, WorkbenchSnapshot, get_db
from crabagent.serve.api import wb_alerts as alerts
from crabagent.serve.deps import get_current_user


@pytest.fixture
async def env(tmp_path, monkeypatch):
    engine = create_async_engine(f"sqlite+aiosqlite:///{tmp_path / 'alerts.db'}")
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
    factory = async_sessionmaker(engine, expire_on_commit=False)
    monkeypatch.setattr(database, "async_session_factory", factory)
    async with factory.begin() as db:
        db.add_all(
            [
                User(id=1, role="admin", username="a", password_hash="x"),
                User(id=2, username="b", password_hash="x"),
                WorkbenchApp(
                    id="abc",
                    user_id=1,
                    revision=1,
                    data={
                        "kind": "live",
                        "schema": {"sales": ["amount"]},
                        "bindings": [{"source": "sales", "kind": "metric"}],
                    },
                ),
                WorkbenchSnapshot(
                    app_id="abc",
                    user_id=1,
                    version=1,
                    checked_at=datetime.now(),
                    data={"content": {"sales": {"measures": {"0": {"value": "12.5"}}}}},
                ),
            ]
        )
    app = FastAPI()
    app.include_router(alerts.router, prefix="/api/workbench")
    who = {"id": 1}

    async def current():
        return SimpleNamespace(id=who["id"], role="admin" if who["id"] == 1 else "user")

    async def db_dep():
        async with factory() as db:
            yield db

    app.dependency_overrides[get_current_user] = current
    app.dependency_overrides[get_db] = db_dep
    async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://test") as client:
        yield client, who, factory
    await engine.dispose()


@pytest.mark.anyio
async def test_opt_in_isolation_idempotence_and_confirmation(env, monkeypatch):
    c, who, factory = env
    path = "/api/workbench/alerts/abc"
    assert not (await c.get(path)).json()["config"]["enabled"]
    who["id"] = 2
    assert (await c.get(path)).status_code == 404
    assert (await c.put(path, json={"enabled": True})).status_code == 404
    who["id"] = 1
    calls = []
    pushes = []

    async def send(*args, **kwargs):
        pushes.append(args)
        return True

    monkeypatch.setattr(alerts.PushNotification, "send", send)
    monkeypatch.setattr(
        alerts.workbench_sources, "catalog", lambda *a: {"sales": {"online": True, "columns": ["amount"]}}
    )

    async def complete(*args):
        calls.append(args)
        return "摘要"

    monkeypatch.setattr(alerts.workbench_ai, "complete", complete)
    await alerts.run_alerts(None)
    assert not calls
    config = {
        "enabled": True,
        "summary": True,
        "push": True,
        "rules": [{"source": "sales", "measure": "0", "op": "gt", "threshold": 10}],
    }
    assert (await c.put(path, json=config)).status_code == 200
    await alerts.run_alerts(None)
    await alerts.run_alerts(None)
    state = (await c.get(path)).json()
    assert len(calls) == 1 and len(state["events"]) == 2
    assert len(pushes) == 1
    assert all(e["push"] == "sent" for e in state["events"])
    event = state["events"][0]["id"]
    url = f"{path}/events/{event}/confirm"
    assert (await c.post(url, json={"title": "follow up", "confirmed": False})).status_code == 400
    who["id"] = 2
    assert (await c.post(url, json={"title": "follow up", "confirmed": True})).status_code == 404
    who["id"] = 1
    first = await c.post(url, json={"title": "follow up", "confirmed": True})
    second = await c.post(url, json={"title": "follow up", "confirmed": True})
    assert first.json() == second.json()
    async with factory() as db:
        assert await db.scalar(select(func.count()).select_from(Todo)) == 1


@pytest.mark.anyio
async def test_invalid_and_stale_snapshot(env):
    c, _, factory = env
    path = "/api/workbench/alerts/abc"
    assert (
        await c.put(
            path, json={"enabled": True, "rules": [{"source": "other", "measure": "0", "op": "gt", "threshold": 1}]}
        )
    ).status_code == 422
    assert (
        await c.put(
            path, json={"enabled": True, "rules": [{"source": "sales", "measure": "0", "op": "gt", "threshold": 1}]}
        )
    ).status_code == 200
    async with factory.begin() as db:
        snap = await db.get(WorkbenchSnapshot, "abc")
        snap.checked_at = datetime.now() - timedelta(days=1)
    await alerts.run_alerts(None)
    assert (await c.get(path)).json()["events"] == []


@pytest.mark.anyio
async def test_alert_stale_bindings_flag(env):
    c, _, factory = env
    path = "/api/workbench/alerts/abc"
    assert (await c.get(path)).json()["staleBindings"] is False
    saved = (
        await c.put(
            path,
            json={"enabled": True, "rules": [{"source": "sales", "measure": "0", "op": "gt", "threshold": 5}]},
        )
    ).json()
    assert saved["staleBindings"] is False
    async with factory.begin() as db:
        app = await db.get(WorkbenchApp, "abc")
        app.data = {**app.data, "bindings": [{"source": "sales", "kind": "metric", "width": "third"}]}
    assert (await c.get(path)).json()["staleBindings"] is True
    resaved = (
        await c.put(
            path,
            json={"enabled": True, "rules": [{"source": "sales", "measure": "0", "op": "gt", "threshold": 5}]},
        )
    ).json()
    assert resaved["staleBindings"] is False
