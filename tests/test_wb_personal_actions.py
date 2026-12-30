import asyncio
import json
from unittest.mock import AsyncMock

from sqlalchemy import select

from crabagent.core import database as db
from crabagent.core.push.config import PushConfig, save_config
from crabagent.serve.services import personal_actions as actions
from tests.test_wb_v2 import apply, new, proposal, root, version
from tests.test_workbench_mvp import setup_db as setup_db


async def make(c):
    d = await apply(c, await proposal(c, **new, question="家庭车辆管理"))
    d = await apply(c, await proposal(c, **version(d), question="给车辆添加全部动作"))
    return (
        await c.post(
            root + "/row",
            json=dict(
                **version(d),
                table="vehicles",
                values={"vehicle_name": "蓝车", "vehicle_plate": "ABC123"},
                rowId="",
                archived=False,
            ),
        )
    ).json()


async def preview(c, d, kind="task", status=200, **kwargs):
    aid = next(a["id"] for a in d["spec"]["actions"] if a["kind"] == kind)
    r = await c.post(
        root + "/actions/preview", json=dict(**version(d), actionId=aid, rowId=d["rows"]["vehicles"][0]["id"], **kwargs)
    )
    assert r.status_code == status, r.text
    return r.json()


async def decide(c, p, approve=True, status=200):
    r = await c.post(root + "/actions/decide", json=dict(token=p["token"], approve=approve))
    assert r.status_code == status, r.text
    return r.json()


async def test_actions_local(setup_db):
    c, who = setup_db
    d = await make(c)
    url = root + "/" + d["id"]
    p = await preview(c, d)
    assert "ABC123" in p["body"]
    who["id"] = 2
    await decide(c, p, status=400)
    assert (await c.get(url + "/actions")).status_code == 404
    who["id"] = 1
    assert (await decide(c, p, False))["status"] == "rejected"
    assert (await decide(c, p))["status"] == "rejected"
    p = await preview(c, d)
    a, b = await asyncio.gather(decide(c, p), decide(c, p))
    assert a == b and a["status"] == "done"
    await preview(c, d, "calendar", 422)
    await preview(c, d, "calendar", 422, date="2027-02-29")
    await decide(c, await preview(c, d, "calendar", date="2027-01-01"))
    async with db.async_session_factory() as session:
        assert (await session.scalars(select(db.Task))).one().user_id == 1
        event = (await session.scalars(select(db.CalendarEvent))).one()
        assert event.all_day and event.start_time.year == 2027
    report = await decide(c, await preview(c, d, "report"))
    path = url + "/reports/" + report["resultId"]
    assert "ABC123" in (await c.get(path)).json()["body"]
    history = await c.get(url + "/actions")
    assert len(history.json()) == 4 and "ABC123" not in history.text
    who["id"] = 2
    assert (await c.get(path)).status_code == 404


async def test_revoked_expired_and_changed(setup_db, monkeypatch):
    c, _ = setup_db
    d = await make(c)
    p = await preview(c, d)
    assert (await c.post(root + "/actions/revoke", json=version(d))).status_code == 200
    await decide(c, p, status=409)
    p = await preview(c, d)
    with monkeypatch.context() as m:
        m.setattr(actions, "time", lambda: 1e12)
        await decide(c, p, status=409)
    await apply(c, await proposal(c, **version(d), question="给车辆移除全部动作"))
    await decide(c, p, status=409)
    assert not (await c.get(root + "/" + d["id"] + "/actions")).json()


async def test_push_is_bound_to_destination(setup_db, monkeypatch):
    c, _ = setup_db
    d = await make(c)
    send = AsyncMock(return_value=True)
    monkeypatch.setattr(actions.client, "send_bark", send)
    await preview(c, d, "push", 403)
    async with db.async_session_factory.begin() as session:
        (await session.get(db.User, 1)).role = "admin"
    await preview(c, d, "push", 409)
    await save_config(PushConfig(enabled=True, bark_device_key="private-key"))
    p = await preview(c, d, "push")
    assert "private-key" not in json.dumps(p)
    await save_config(PushConfig(enabled=True, bark_device_key="changed-key"))
    await decide(c, p, status=409)
    send.assert_not_called()
    p = await preview(c, d, "push")
    assert (await decide(c, p))["status"] == "done"
    await decide(c, p)
    send.assert_awaited_once()
    send.side_effect = TimeoutError("private")
    p = await preview(c, d, "push")
    assert (await decide(c, p))["status"] == "unknown"
    await decide(c, p)
    assert send.await_count == 2


async def test_stale_row_and_archive(setup_db):
    c, _ = setup_db
    d = await make(c)
    p = await preview(c, d)
    row = d["rows"]["vehicles"][0]
    payload = dict(**version(d), table="vehicles", rowId=row["id"], values=row["values"], archived=True)
    updated = (await c.post(root + "/row", json=payload)).json()
    await decide(c, p, status=409)
    await preview(c, updated, status=404)
    assert not (await c.get(root + "/" + d["id"] + "/actions")).json()
