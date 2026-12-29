from unittest.mock import AsyncMock

from tests.test_wb_actions import call
from tests.test_wb_actions import env as env


def allow(ctx, approved=True):
    ctx.confirm = ctx.confirm_callback = AsyncMock(return_value=approved)


async def test_personal_tool(env):
    ctx, other = env
    q = {"question": "家庭车辆管理"}
    plan = await call(ctx, "personal_preview", data=q)
    assert not plan["saved"] and "token" not in plan
    assert "403" in await call(ctx, "personal_save", data=q)
    allow(ctx, False)
    assert "403" in await call(ctx, "personal_save", data=q)
    assert await call(ctx, "personal_list") == []
    allow(ctx)
    app = await call(ctx, "personal_save", data=q)
    ident = app["id"]
    assert app["link"] == "#/apps/personal/" + ident
    assert "404" in await call(other, "personal_get", ident)
    assert await call(other, "personal_list") == []
    assert (await call(ctx, "personal_list"))[0]["id"] == ident
    row = {
        "table": "vehicles",
        "rowId": "",
        "revision": 1,
        "dataRevision": 0,
        "values": {"vehicle_name": "car"},
        "archived": False,
    }
    created = await call(ctx, "personal_row", ident, row)
    assert created["dataRevision"] == 1 and created["rowId"]
    assert "409" in await call(ctx, "personal_row", ident, row)
    assert (await call(ctx, "personal_rows", ident, {"table": "vehicles"}))["rows"][0]["values"] == row["values"]
    assert "rows" not in await call(ctx, "personal_get", ident)
    await call(ctx, "personal_save", ident, {"question": "改名为汽车", "revision": 1, "dataRevision": 1})
    result = await call(ctx, "personal_save", ident, {"restore": 1, "revision": 2, "dataRevision": 1})
    assert result["title"] == "家庭车辆管理" and result["revision"] == 3
    assert (await call(ctx, "personal_get", ident))["counts"]["vehicles"] == 1


async def test_revoked_during_approval(env):
    from crabagent.core import database

    ctx, _ = env

    async def revoke(*args):
        async with database.async_session_factory.begin() as db:
            (await db.get(database.User, 1)).enabled = False
        return True

    ctx.confirm_callback = ctx.confirm = revoke
    assert "403" in await call(ctx, "personal_save", data={"question": "家庭车辆管理"})


async def test_live_copy_and_confirmation_conflict(env):
    ctx, _ = env
    allow(ctx)
    origin = await call(ctx, "create_live", data={"title": "经营", "bindings": [{"source": "tasks", "kind": "count"}]})
    copy = await call(
        ctx,
        "personal_save",
        data={"source": {"id": origin["id"], "revision": 1}, "question": "创建副本"},
    )
    assert copy["source"]["id"] == origin["id"]
    assert "token" not in str(ctx.confirm.call_args)
    ctx.metadata["_agent_origin"] = {"name": "helper"}
    assert "403" in await call(
        ctx,
        "personal_save",
        copy["id"],
        {"revision": 1, "dataRevision": 0, "question": "改名为测试"},
    )
