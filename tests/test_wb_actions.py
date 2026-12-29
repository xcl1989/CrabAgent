import json
from types import SimpleNamespace

import pytest
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from crabagent.core import database
from crabagent.core.agent.tools.workbench import workbench
from crabagent.core.database import Base, Conversation, User


@pytest.fixture
async def env(tmp_path, monkeypatch):
    engine = create_async_engine(f"sqlite+aiosqlite:///{tmp_path / 'db.sqlite'}")
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
    factory = async_sessionmaker(engine, expire_on_commit=False)
    monkeypatch.setattr(database, "async_session_factory", factory)
    async with factory.begin() as db:
        db.add_all(
            [
                User(id=1, username="one", password_hash="x"),
                User(id=2, username="two", password_hash="x"),
                Conversation(session_id="a", user_id=1),
                Conversation(session_id="b", user_id=2),
            ]
        )
    yield (
        SimpleNamespace(metadata={"user_id": 1, "session_id": "a"}),
        SimpleNamespace(metadata={"user_id": 2, "session_id": "b"}),
    )
    await engine.dispose()


async def call(ctx, action, app_id="", data=None):
    result = await workbench(action, app_id, data, ctx)
    return result if result.startswith("Error:") else json.loads(result)


@pytest.mark.anyio
async def test_live_actions_refresh_and_undo(env):
    ctx, other = env
    assert "tasks" in await call(ctx, "sources")
    app = await call(ctx, "create_live", data={"title": "Live", "bindings": [{"source": "tasks", "kind": "count"}]})
    assert app["kind"] == "live" and "demo" not in app
    ident = app["id"]
    assert "Error:" in await call(other, "refresh", ident)
    snapshot = await call(ctx, "refresh", ident)
    assert snapshot["dataRevision"] == 1 and snapshot["content"]["tasks"]["total"] == 0
    added = await call(ctx, "add_component", ident, {"revision": 1, "component": {"source": "events", "kind": "table"}})
    assert len(added["bindings"]) == 2 and added["revision"] == 2
    assert "Error:" in await call(ctx, "remove_component", ident, {"revision": 1, "index": 0})
    assert "Error:" in await call(other, "undo", ident, {"revision": 2, "undo_token": added["undo_token"]})
    undone = await call(ctx, "undo", ident, {"revision": 2, "undo_token": added["undo_token"]})
    assert undone["revision"] == 3 and len(undone["bindings"]) == 1
    assert "Error:" in await call(ctx, "undo", ident, {"revision": 3, "undo_token": added["undo_token"]})
    refreshed = await call(ctx, "refresh", ident)
    assert refreshed["dataRevision"] == 1 and "events" not in refreshed["content"]
    assert "Error:" in await call(
        ctx, "add_component", ident, {"revision": 3, "component": {"source": "secret", "kind": "count"}}
    )
    resized = await call(ctx, "resize_component", ident, {"revision": 3, "index": 0, "width": "full"})
    assert resized["bindings"][0]["width"] == "full"


@pytest.mark.anyio
async def test_demo_edits_and_version(env):
    ctx, _ = env
    data = {"title": "Example", "chart": "line", "unit": "x", "items": [{"label": "a", "values": [1]}], "demo": False}
    app = await call(ctx, "create", data=data)
    assert app["demo"] is True
    ident = app["id"]
    app = await call(
        ctx, "add_component", ident, {"revision": 1, "component": {"kind": "note", "title": "A", "text": "x"}}
    )
    app = await call(ctx, "add_component", ident, {"revision": 2, "component": {"kind": "metric", "title": "B"}})
    app = await call(ctx, "move_component", ident, {"revision": 3, "index": 1, "to_index": 0})
    assert app["tiles"][0]["title"] == "B"
    app = await call(ctx, "resize_component", ident, {"revision": 4, "index": 0, "width": "full"})
    assert app["tiles"][0]["width"] == "full" and app["demo"] is True
    app = await call(ctx, "remove_component", ident, {"revision": 5, "index": 0})
    assert len(app["tiles"]) == 1
    app = await call(ctx, "undo", ident, {"revision": 6, "undo_token": app["undo_token"]})
    assert len(app["tiles"]) == 2 and app["demo"] is True
    assert "Error:" in await call(ctx, "resize_component", ident, {"revision": 7, "index": 0, "width": "huge"})
    assert "Error:" in await call(ctx, "refresh", ident)
    assert "Error:" in await call(SimpleNamespace(metadata={"user_id": 2, "session_id": "a"}), "list")


@pytest.mark.anyio
async def test_chat_bash_business_connector(env, tmp_path, monkeypatch):
    import httpx
    from fastapi import FastAPI

    from crabagent.core.agent.context import AgentContext
    from crabagent.core.agent.tools.registry import registry
    from crabagent.serve.api.workbench import router
    from crabagent.serve.deps import get_current_user
    from crabagent.serve.services import workbench_bash as scripts

    monkeypatch.setattr(scripts, "directory", lambda uid: tmp_path / str(uid))
    base, other = env
    ctx = AgentContext(workspace=tmp_path, metadata=base.metadata, tool_registry=registry.clone())
    async with database.async_session_factory.begin() as db:
        (await db.get(User, 1)).role = "admin"
    marker = tmp_path / "executions"
    script = f"""printf x >> '{marker}'
printf '%s' '{{"rows":[{{"city":"杭州","amount":12}},{{"city":"苏州","amount":8}}]}}' """
    data = {"label": "业务数据", "script": script, "path": ["rows"]}
    assert "Error:" in await call(ctx, "create_bash_source", data=data)
    approved = False

    async def confirm(name, args):
        assert name == "workbench_bash_source" and script in args["command"]
        return approved

    ctx.confirm_callback = confirm
    assert "Error:" in await call(ctx, "create_bash_source", data=data)
    assert not marker.exists()
    approved = True
    source = await call(ctx, "create_bash_source", data=data)
    assert isinstance(source, dict), source
    key = source["id"]
    assert key in await call(ctx, "sources") and key not in await call(other, "sources")
    assert marker.read_text() == "x"
    assert "script" not in str(await call(ctx, "sources"))
    layout = {
        "title": "业务台",
        "bindings": [
            {"source": key, "kind": "metric", "field": "amount"},
            {"source": key, "kind": "rank", "field": "amount", "group": "city"},
        ],
    }
    app = await call(ctx, "create_live", data=layout)
    assert isinstance(app, dict), app
    snap = await call(ctx, "refresh", app["id"])
    assert snap["content"][key]["measures"]["0"]["value"] == "20.00"
    assert marker.read_text() == "xx"
    web = FastAPI()
    web.include_router(router, prefix="/api")
    web.dependency_overrides[get_current_user] = lambda: SimpleNamespace(id=1, role="admin")
    async with httpx.AsyncClient(transport=httpx.ASGITransport(app=web), base_url="http://test") as client:
        assert (await client.delete("/api/workbench/connections/" + key)).status_code == 200
    assert key not in await call(ctx, "sources")
    assert "Error:" in await call(ctx, "refresh", app["id"])
    assert marker.read_text() == "xx"
