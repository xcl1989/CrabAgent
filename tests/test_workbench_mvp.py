import json
from types import SimpleNamespace

import httpx
import pytest
from fastapi import FastAPI
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from crabagent.core import database
from crabagent.core.agent.tools.workbench import workbench
from crabagent.core.database import Base, Conversation, User, get_db
from crabagent.serve.api.workbench import router
from crabagent.serve.deps import get_current_user


@pytest.fixture
async def setup_db(tmp_path, monkeypatch):
    engine = create_async_engine(f"sqlite+aiosqlite:///{tmp_path / 'w.db'}")
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
    factory = async_sessionmaker(engine, expire_on_commit=False)
    monkeypatch.setattr(database, "async_session_factory", factory)
    async with factory.begin() as db:
        db.add_all(
            [
                User(id=1, username="a", password_hash="x"),
                User(id=2, username="b", password_hash="x"),
                Conversation(session_id="s", user_id=1),
            ]
        )
    app = FastAPI()
    app.include_router(router, prefix="/api")
    who = {"id": 1}

    async def current():
        return SimpleNamespace(id=who["id"])

    async def db_dep():
        async with factory() as db:
            yield db

    app.dependency_overrides[get_current_user] = current
    app.dependency_overrides[get_db] = db_dep
    async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://test") as client:
        yield client, who
    await engine.dispose()


DATA = {"title": "Chart", "chart": "line", "items": [{"label": "x", "values": [1, 2.5]}], "unit": "USD", "demo": False}


@pytest.mark.anyio
async def test_api_isolation_revisions_and_validation(setup_db):
    c, who = setup_db
    created = (await c.post("/api/workbench", json=DATA)).json()
    assert created["revision"] == 1
    assert (await c.get("/api/workbench")).json() == [created]
    who["id"] = 2
    assert (await c.get("/api/workbench")).json() == []
    assert (await c.put("/api/workbench/" + created["id"], json={**DATA, "revision": 1})).status_code == 404
    who["id"] = 1
    assert (await c.put("/api/workbench/" + created["id"], json={**DATA, "revision": 1})).json()["revision"] == 2
    assert (await c.put("/api/workbench/" + created["id"], json={**DATA, "revision": 1})).status_code == 409
    for invalid in [
        {**DATA, "code": "print(1)"},
        {**DATA, "items": []},
        {**DATA, "chart": "pie"},
        {**DATA, "items": [{"label": "x", "values": ["1"]}]},
    ]:
        assert (await c.post("/api/workbench", json=invalid)).status_code == 422


@pytest.mark.anyio
async def test_tool_identity_demo_and_persistence(setup_db):
    c, _ = setup_db
    ctx = SimpleNamespace(metadata={"user_id": 1, "session_id": "s"})
    assert "Error" in await workbench("list", context=None)
    assert "Error" in await workbench("list", context=SimpleNamespace(metadata={"user_id": 2, "session_id": "s"}))
    obj = json.loads(await workbench("create", data=DATA, context=ctx))
    assert obj["demo"] is True
    assert (await c.get("/api/workbench")).json() == [obj]
    obj2 = json.loads(await workbench("update", app_id=obj["id"], data={**DATA, "revision": 1}, context=ctx))
    assert obj2["demo"] and obj2["revision"] == 2
    assert "Error" in await workbench("update", app_id=obj["id"], data={**DATA, "revision": 1}, context=ctx)


@pytest.mark.anyio
async def test_unauthenticated_and_finite_values(setup_db):
    import math

    from pydantic import ValidationError

    from crabagent.core.agent.tools.registry import registry
    from crabagent.serve.services.workbench import AppInput

    assert registry.get("workbench") is not None
    for number in (math.nan, math.inf, -math.inf):
        with pytest.raises(ValidationError):
            AppInput.model_validate({**DATA, "items": [{"label": "a", "values": [number]}]})
    app = FastAPI()
    app.include_router(router, prefix="/api")
    async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://test") as c:
        assert (await c.get("/api/workbench")).status_code == 401


@pytest.mark.anyio
async def test_workbench_draft_and_frozen_ask(setup_db, monkeypatch):
    from crabagent.serve.services import workbench_ai as ai

    c, who = setup_db
    calls = []

    async def model(system, payload):
        calls.append(payload)
        if "app" in payload:
            return "首末相差 1.5"
        return json.dumps({**DATA, "tiles": [{"kind": "metric", "title": "当期"}]})

    monkeypatch.setattr(ai, "complete", model)
    draft = (await c.post("/api/workbench/draft", json={"question": "模拟看板"})).json()
    assert draft["demo"] and draft["tiles"][0]["series"] == 0
    assert (await c.get("/api/workbench")).json() == []
    saved = (await c.post("/api/workbench", json=draft)).json()
    path = f"/api/workbench/{saved['id']}/ask"
    query = {"question": "变动是多少", "revision": 1, "selected": 0, "history": [{"question": "单位", "answer": "USD"}]}
    who["id"] = 2
    assert (await c.post(path, json=query)).status_code == 404
    who["id"] = 1
    for change in [{"selected": 1}, {"revision": 2}]:
        assert (await c.post(path, json={**query, **change})).status_code == 409
    assert len(calls) == 1
    assert (await c.post(path, json=query)).json() == {"answer": "首末相差 1.5", "revision": 1}
    assert calls[-1]["app"] == saved and calls[-1]["history"] == query["history"]


@pytest.mark.anyio
async def test_workbench_rejects_invalid_tiles(setup_db, monkeypatch):
    from crabagent.serve.services import workbench_ai as ai

    c, _ = setup_db
    for tile in [
        {"kind": "html"},
        {"kind": "note"},
        {"kind": "metric", "series": 1},
        {"kind": "bar", "width": "wide"},
        {"kind": "line", "onClick": "code"},
    ]:
        assert (await c.post("/api/workbench", json={**DATA, "tiles": [{"title": "A", **tile}]})).status_code == 422

    async def malformed(*args):
        return '{"code":"unsafe"}'

    monkeypatch.setattr(ai, "complete", malformed)
    assert (await c.post("/api/workbench/draft", json={"question": "x"})).status_code == 502
    assert (await c.get("/api/workbench")).json() == []


@pytest.mark.anyio
async def test_daily_sources_and_frozen_question(setup_db, monkeypatch):
    from datetime import datetime, timedelta

    from crabagent.core.database import CalendarEvent, Task, Todo
    from crabagent.serve.services import workbench_ai

    c, who = setup_db
    start = datetime.now().replace(hour=0, minute=0, second=0, microsecond=0)
    async with database.async_session_factory.begin() as db:
        db.add_all(
            [
                Conversation(session_id="other", user_id=2),
                Todo(task="我的待办", session_id="s"),
                Todo(task="private", session_id="other"),
                Todo(task="完成", session_id="s", done=True),
                CalendarEvent(title="跨日", start_time=start - timedelta(hours=1), end_time=start + timedelta(hours=1)),
                CalendarEvent(title="明天", start_time=start + timedelta(days=1)),
                CalendarEvent(title="private", user_id=2, start_time=start),
                Task(title="过期", deadline=start - timedelta(days=1)),
                Task(title="完成", status="done"),
                Task(title="private", user_id=2),
            ]
        )
    calls = []

    async def model(system, payload):
        calls.append(payload)
        return "优先处理逾期任务"

    monkeypatch.setattr(workbench_ai, "complete", model)
    assert (await c.post("/api/workbench/draft", json={"question": "帮我做个工作首页"})).json()["kind"] == "daily"
    assert not calls
    app = (await c.post("/api/workbench/daily")).json()
    assert (await c.post("/api/workbench/daily")).json() == app
    path = "/api/workbench/" + app["id"]
    data = (await c.post(path + "/refresh")).json()
    assert data["content"]["counts"] == dict(tasks=1, overdue=1, todos=1, events=1)
    assert "private" not in json.dumps(data)
    assert data["content"]["todos"] == ["我的待办"]
    assert (await c.post(path + "/refresh")).json()["dataRevision"] == 1
    assert (await c.put(path, json={**DATA, "revision": 1})).status_code == 409
    query = dict(question="如何安排", selected=0, revision=1, dataRevision=1)
    assert (await c.post(path + "/ask", json=query)).status_code == 200
    assert calls[0]["snapshot"]["content"] == data["content"]
    async with database.async_session_factory.begin() as db:
        db.add_all([Task(title=str(i)) for i in range(15)])
    new = (await c.post(path + "/refresh")).json()
    assert new["dataRevision"] == 2 and len(new["content"]["tasks"]) == 12
    assert new["content"]["counts"]["tasks"] == 16
    assert (await c.post(path + "/ask", json=query)).status_code == 409
    assert len(calls) == 1
    assert (await c.get("/api/workbench")).json() == [app]
    who["id"] = 2
    assert (await c.post(path + "/refresh")).status_code == 404
    assert (await c.post(path + "/ask", json=query)).status_code == 404


@pytest.mark.anyio
async def test_daily_failure_keeps_snapshot(setup_db, monkeypatch):
    from crabagent.serve.services import workbench_home

    c, _ = setup_db
    path = "/api/workbench/" + (await c.post("/api/workbench/daily")).json()["id"] + "/refresh"

    async def fail(*args):
        raise RuntimeError("unavailable")

    with monkeypatch.context() as m:
        m.setattr(workbench_home, "collect", fail)
        assert (await c.post(path)).status_code == 503
    snapshot = (await c.post(path)).json()
    monkeypatch.setattr(workbench_home, "collect", fail)
    assert (await c.post(path)).json() == {**snapshot, "stale": True}


@pytest.mark.anyio
async def test_live_builtin_plan_and_ownership(setup_db, monkeypatch):
    from crabagent.serve.services import workbench_ai

    c, who = setup_db
    root = "/api/workbench"
    async with database.async_session_factory.begin() as db:
        db.add_all(
            [
                database.Task(title="internal"),
                database.Task(title="other", user_id=2),
                database.Todo(session_id="s", task="item"),
            ]
        )
    layout = {
        "title": "任务统计",
        "bindings": [{"source": "tasks", "kind": "bar", "field": "status"}, {"source": "todos", "kind": "table"}],
    }

    async def fake(system, payload):
        assert "internal" not in json.dumps(payload)
        return json.dumps(layout)

    monkeypatch.setattr(workbench_ai, "complete", fake)
    planned = (await c.post(root + "/live/plan", json={"question": "任务统计"})).json()
    assert planned["bindings"][0]["field"] == "status"
    assert (await c.get(root)).json() == []
    app = (await c.post(root + "/live", json=planned)).json()
    assert (await c.post(root + "/daily")).json()["kind"] == "daily"
    path = root + "/" + app["id"]
    snap = (await c.post(path + "/refresh")).json()["content"]
    assert snap["tasks"]["groups"] == {"status": [["pending", 1]]}
    assert snap["tasks"]["rows"] == [] and snap["todos"]["rows"] == [{"title": "item"}]
    assert (await c.post(path + "/refresh")).json()["dataRevision"] == 1
    for binding, code in [
        ({"source": "tasks", "kind": "bar", "field": "description"}, 422),
        ({"source": "mcp:bad", "kind": "table"}, 403),
        ({"source": "tasks", "kind": "count", "arguments": {}}, 422),
    ]:
        assert (await c.post(root + "/live", json={**layout, "bindings": [binding]})).status_code == code
    who["id"] = 2
    assert (await c.post(path + "/refresh")).status_code == 404


@pytest.mark.anyio
async def test_live_read_only_mcp_skill_cache_and_revocation(setup_db, tmp_path, monkeypatch):
    from crabagent.serve.services import workbench_sources as ws

    c, who = setup_db
    root = "/api/workbench"
    calls = []

    async def invoke(tool, args):
        calls.append((tool, args))
        return json.dumps({"rows": [{"region": "A", "private": 42}, {"region": "B"}]})

    tool = SimpleNamespace(name="read", read_only=False)
    conn = SimpleNamespace(is_connected=True, _tools=[tool], call_tool=invoke)
    c._transport.app.state.mcp_manager = SimpleNamespace(get_connection=lambda server: conn)
    config = tmp_path / "sources.json"
    monkeypatch.setattr(ws, "config_path", lambda: config)
    monkeypatch.setattr(ws, "discover_skills", lambda dirs: {"report": True})
    item = dict(
        id="regions",
        label="地区",
        server="srv",
        tool="read",
        arguments={"fixed": 1},
        path=["rows"],
        users=[1],
        readOnly=True,
        columns=["region"],
    )
    config.write_text(json.dumps([item, {**item, "skill": "report"}]))
    layout = dict(
        title="地区", bindings=[dict(source="skill:regions", kind="table"), dict(source="skill:regions", kind="count")]
    )
    assert (await c.post(root + "/live", json=layout)).status_code == 409
    tool.read_only = True
    catalog = (await c.get(root + "/sources")).json()
    assert "mcp:regions" in catalog and "fixed" not in json.dumps(catalog)
    who["id"] = 2
    assert "skill:regions" not in (await c.get(root + "/sources")).json()
    who["id"] = 1
    app = (await c.post(root + "/live", json=layout)).json()
    path = root + "/" + app["id"]
    assert not calls
    snap = (await c.post(path + "/refresh")).json()
    assert calls == [("read", {"fixed": 1})]
    assert snap["content"]["skill:regions"]["rows"] == [{"region": "A"}, {"region": "B"}]
    conn.is_connected = False
    assert (await c.post(path + "/refresh")).json() == {**snap, "stale": True}
    config.unlink()
    assert (await c.post(path + "/refresh")).status_code == 403
    assert (
        await c.post(path + "/ask", json=dict(question="test", selected=0, revision=1, dataRevision=1))
    ).status_code == 403


@pytest.mark.anyio
async def test_delete_apps_and_snapshots(setup_db):
    from crabagent.core.database import WorkbenchApp, WorkbenchSnapshot

    c, who = setup_db
    root = "/api/workbench"
    chart = (await c.post(root, json=DATA)).json()
    daily = (await c.post(root + "/daily")).json()
    live = (
        await c.post(root + "/live", json={"title": "任务", "bindings": [{"source": "tasks", "kind": "count"}]})
    ).json()
    assert (await c.post(f"{root}/{daily['id']}/refresh")).status_code == 200
    assert (await c.post(f"{root}/{live['id']}/refresh")).status_code == 200

    # Cross-user delete must fail with 404.
    who["id"] = 2
    assert (await c.delete(f"{root}/{chart['id']}")).status_code == 404
    assert (await c.delete(f"{root}/{live['id']}")).status_code == 404

    # Owner deletes all three types and snapshots are cleaned up.
    who["id"] = 1
    for app_id in (chart["id"], daily["id"], live["id"]):
        assert (await c.delete(f"{root}/{app_id}")).json() == {"ok": True, "id": app_id}
        assert (await c.delete(f"{root}/{app_id}")).status_code == 404

    assert (await c.get(root)).json() == []
    async with database.async_session_factory() as db:
        assert await db.get(WorkbenchApp, live["id"]) is None
        assert await db.get(WorkbenchSnapshot, live["id"]) is None
        assert await db.get(WorkbenchSnapshot, daily["id"]) is None


@pytest.mark.anyio
async def test_live_update_revisions_and_snapshot_reset(setup_db):
    from crabagent.core.database import WorkbenchSnapshot

    c, who = setup_db
    root = "/api/workbench"
    async with database.async_session_factory.begin() as db:
        db.add(database.Task(title="t1"))
        db.add(database.Todo(session_id="s", task="todo1"))

    live = (
        await c.post(
            root + "/live",
            json={"title": "初始看板", "refreshSeconds": 300, "bindings": [{"source": "tasks", "kind": "count"}]},
        )
    ).json()
    assert live["revision"] == 1
    snap1 = (await c.post(f"{root}/{live['id']}/refresh")).json()
    assert snap1["dataRevision"] == 1

    # Metadata-only update preserves cached snapshot and increments revision.
    updated = (
        await c.put(
            f"{root}/{live['id']}/live",
            json={
                "title": "重命名看板",
                "refreshSeconds": 900,
                "dailyRefresh": True,
                "bindings": [{"source": "tasks", "kind": "count"}],
                "revision": 1,
            },
        )
    ).json()
    assert updated["revision"] == 2 and updated["title"] == "重命名看板" and updated["dailyRefresh"] is True
    async with database.async_session_factory() as db:
        snap_row = await db.get(WorkbenchSnapshot, live["id"])
        assert snap_row is not None and snap_row.version == 1

    # Stale revision returns 409.
    assert (
        await c.put(
            f"{root}/{live['id']}/live",
            json={
                "title": "冲突",
                "refreshSeconds": 300,
                "bindings": [{"source": "tasks", "kind": "count"}],
                "revision": 1,
            },
        )
    ).status_code == 409

    # Changing bindings resets snapshot so stale data cannot be misrendered.
    updated2 = (
        await c.put(
            f"{root}/{live['id']}/live",
            json={
                "title": "扩展看板",
                "refreshSeconds": 900,
                "dailyRefresh": True,
                "bindings": [{"source": "tasks", "kind": "count"}, {"source": "todos", "kind": "table"}],
                "revision": 2,
            },
        )
    ).json()
    assert updated2["revision"] == 3
    async with database.async_session_factory() as db:
        snap_row = await db.get(WorkbenchSnapshot, live["id"])
        assert snap_row is not None and snap_row.version == 0 and snap_row.data == {}

    snap2 = (await c.post(f"{root}/{live['id']}/refresh")).json()
    assert snap2["dataRevision"] == 1
    assert snap2["content"]["todos"]["rows"] == [{"title": "todo1"}]

    # Non-live apps and other users are rejected with 404.
    chart = (await c.post(root, json=DATA)).json()
    minimal_update = {
        "title": "x",
        "refreshSeconds": 300,
        "bindings": [{"source": "tasks", "kind": "count"}],
        "revision": 1,
    }
    assert (await c.put(f"{root}/{chart['id']}/live", json=minimal_update)).status_code == 404
    who["id"] = 2
    assert (await c.put(f"{root}/{live['id']}/live", json={**minimal_update, "revision": 3})).status_code == 404


def test_workbench_metrics_validation_and_calculation():
    from fastapi import HTTPException

    from crabagent.serve.services.workbench_metrics import calculate, validate_measure
    from crabagent.serve.services.workbench_sources import Binding

    spec = {
        "type": "mcp",
        "columns": ["项目", "地区", "日期", "合同额", "收款"],
        "types": {"项目": "text", "地区": "text", "日期": "date", "合同额": "number", "收款": "number"},
    }
    rows = [
        {"项目": "P1", "地区": "华东", "日期": "2026-01-10", "合同额": 100, "收款": 60},
        {"项目": "P2", "地区": "华东", "日期": "2026-02-15", "合同额": 200, "收款": 150},
        {"项目": "P3", "地区": None, "日期": "2026-02-20", "合同额": 50, "收款": 50},
        {"项目": "P4", "地区": "华南", "日期": "bad-date", "合同额": 80, "收款": 0},
    ]

    # Sum, avg, diff, ratio metrics.
    b_sum = Binding(source="mcp:sales", kind="metric", field="收款", op="sum")
    validate_measure(b_sum, spec)
    assert calculate(rows, b_sum)["value"] == "260.00"

    b_avg = Binding(source="mcp:sales", kind="metric", field="收款", op="avg")
    assert calculate(rows, b_avg)["value"] == "65.00"

    b_diff = Binding(source="mcp:sales", kind="metric", field="合同额", other="收款", op="diff")
    validate_measure(b_diff, spec)
    assert calculate(rows, b_diff)["value"] == "170.00"

    b_ratio = Binding(source="mcp:sales", kind="metric", field="收款", other="合同额", op="ratio")
    validate_measure(b_ratio, spec)
    assert calculate(rows, b_ratio)["value"] == "60.47"

    # Zero denominator returns None.
    zero_rows = [{"项目": "P0", "地区": "华北", "日期": "2026-01-01", "合同额": 0, "收款": 10}]
    assert calculate(zero_rows, b_ratio)["value"] is None

    # where/equals must not match None against literal "None".
    b_where_none = Binding(source="mcp:sales", kind="metric", field="收款", where="地区", equals="None")
    validate_measure(b_where_none, spec)
    assert calculate(rows, b_where_none)["matched"] == 0
    assert calculate(rows, b_where_none)["value"] is None

    b_where_east = Binding(source="mcp:sales", kind="metric", field="收款", where="地区", equals="华东")
    assert calculate(rows, b_where_east)["value"] == "210.00"

    # Rank groups descending.
    b_rank = Binding(source="mcp:sales", kind="rank", field="收款", group="地区", op="sum")
    validate_measure(b_rank, spec)
    assert calculate(rows, b_rank)["points"] == [["华东", "210.00"], ["未填写", "50.00"], ["华南", "0.00"]]

    # Trend groups by YYYY-MM, filters date range, and counts skipped invalid dates.
    b_trend = Binding(
        source="mcp:sales",
        kind="trend",
        field="收款",
        dateField="日期",
        start="2026-01-01",
        end="2026-02-28",
    )
    validate_measure(b_trend, spec)
    trend_res = calculate(rows, b_trend)
    assert trend_res["points"] == [["2026-01", "60.00"], ["2026-02", "200.00"]]
    assert trend_res["skipped"] == 1 and trend_res["matched"] == 3

    # Validation rejects builtin metric, non-numeric field, missing other/group/dateField, bad range.
    bad_cases = [
        (Binding(source="tasks", kind="metric", field="title"), {"type": "builtin", "columns": ["title"]}),
        (Binding(source="mcp:sales", kind="metric", field="地区"), spec),
        (Binding(source="mcp:sales", kind="metric", field="收款", op="ratio"), spec),
        (Binding(source="mcp:sales", kind="rank", field="收款"), spec),
        (Binding(source="mcp:sales", kind="trend", field="收款"), spec),
        (Binding(source="mcp:sales", kind="trend", field="收款", dateField="地区"), spec),
        (
            Binding(
                source="mcp:sales",
                kind="metric",
                field="收款",
                dateField="日期",
                start="2026-03-01",
                end="2026-02-01",
            ),
            spec,
        ),
        (Binding(source="mcp:sales", kind="metric", field="收款", where="地区"), spec),
    ]
    for binding, s in bad_cases:
        with pytest.raises(HTTPException) as exc:
            validate_measure(binding, s)
        assert exc.value.status_code == 422


@pytest.mark.anyio
async def test_live_mcp_measures_end_to_end(setup_db, tmp_path, monkeypatch):
    from crabagent.serve.services import workbench_sources as ws

    c, _ = setup_db
    root = "/api/workbench"

    async def invoke(tool, args):
        return json.dumps(
            {
                "rows": [
                    {"项目名称": "项目甲", "业务日期": "2026-01-15", "合同金额": 1000, "收款金额": 600},
                    {"项目名称": None, "业务日期": "2026-02-10", "合同金额": 500, "收款金额": 300},
                ]
            }
        )

    tool = SimpleNamespace(name="list_sales", read_only=True)
    conn = SimpleNamespace(is_connected=True, _tools=[tool], call_tool=invoke)
    c._transport.app.state.mcp_manager = SimpleNamespace(get_connection=lambda server: conn)
    config = tmp_path / "sources.json"
    monkeypatch.setattr(ws, "config_path", lambda: config)
    config.write_text(
        json.dumps(
            [
                {
                    "id": "sales_v1",
                    "label": "销售汇总",
                    "server": "reporting",
                    "tool": "list_sales",
                    "arguments": {},
                    "path": ["rows"],
                    "users": [1],
                    "readOnly": True,
                    "columns": ["项目名称", "业务日期", "合同金额", "收款金额"],
                }
            ]
        )
    )

    live = (
        await c.post(
            root + "/live",
            json={
                "title": "指标看板",
                "refreshSeconds": 86400,
                "bindings": [
                    {
                        "source": "mcp:sales_v1",
                        "kind": "metric",
                        "op": "ratio",
                        "field": "收款金额",
                        "other": "合同金额",
                        "caption": "回款率",
                    },
                    {"source": "mcp:sales_v1", "kind": "rank", "field": "收款金额", "group": "项目名称"},
                    {"source": "mcp:sales_v1", "kind": "trend", "field": "收款金额", "dateField": "业务日期"},
                ],
            },
        )
    ).json()
    snap = (await c.post(f"{root}/{live['id']}/refresh")).json()
    measures = snap["content"]["mcp:sales_v1"]["measures"]
    assert measures["0"]["value"] == "60.00"
    assert measures["1"]["points"] == [["项目甲", "600.00"], ["未填写", "300.00"]]
    assert measures["2"]["points"] == [["2026-01", "600.00"], ["2026-02", "300.00"]]


@pytest.mark.anyio
async def test_daily_refresh_toggle_and_daily_job(setup_db):
    from datetime import datetime, timedelta

    from crabagent.core.database import WorkbenchSnapshot
    from crabagent.serve.api.workbench import daily_job

    c, who = setup_db
    root = "/api/workbench"
    async with database.async_session_factory.begin() as db:
        db.add(database.Task(title="morning task", user_id=1))
        db.add(User(id=3, username="disabled", password_hash="x", enabled=False))

    # App 1: dailyRefresh=True, stale checked_at -> should refresh.
    a1 = (await c.post(root + "/live", json={"title": "A1", "bindings": [{"source": "tasks", "kind": "count"}]})).json()
    toggled = (await c.post(f"{root}/{a1['id']}/daily-refresh", params={"enabled": True})).json()
    assert toggled["dailyRefresh"] is True and toggled["revision"] == 2

    # App 2: dailyRefresh=False -> should NOT refresh.
    a2 = (await c.post(root + "/live", json={"title": "A2", "bindings": [{"source": "tasks", "kind": "count"}]})).json()

    # App 3: dailyRefresh=True, already refreshed after 08:00 -> should NOT refresh again.
    a3 = (
        await c.post(
            root + "/live",
            json={"title": "A3", "dailyRefresh": True, "bindings": [{"source": "tasks", "kind": "count"}]},
        )
    ).json()
    after_eight = datetime.now().replace(hour=8, minute=5, second=0, microsecond=0)
    async with database.async_session_factory.begin() as db:
        s3 = await db.get(WorkbenchSnapshot, a3["id"])
        s3.checked_at = after_eight

    # App 4: disabled user -> should NOT refresh.
    who["id"] = 3
    a4 = (
        await c.post(
            root + "/live",
            json={"title": "A4", "dailyRefresh": True, "bindings": [{"source": "tasks", "kind": "count"}]},
        )
    ).json()
    who["id"] = 1

    # Non-live app cannot toggle daily-refresh.
    chart = (await c.post(root, json=DATA)).json()
    assert (await c.post(f"{root}/{chart['id']}/daily-refresh", params={"enabled": True})).status_code == 404

    # Lock rejected -> no refresh happens.
    class FakeScheduler:
        def __init__(self, acquire: bool):
            self.acquire = acquire

        async def _acquire_process_lock(self, key: str, ttl_seconds: int = 900) -> bool:
            return self.acquire

    await daily_job(c._transport.app, FakeScheduler(False))
    async with database.async_session_factory() as db:
        assert (await db.get(WorkbenchSnapshot, a1["id"])).version == 0

    # Lock acquired -> only A1 is refreshed.
    await daily_job(c._transport.app, FakeScheduler(True))
    async with database.async_session_factory() as db:
        s1 = await db.get(WorkbenchSnapshot, a1["id"])
        s2 = await db.get(WorkbenchSnapshot, a2["id"])
        s3 = await db.get(WorkbenchSnapshot, a3["id"])
        s4 = await db.get(WorkbenchSnapshot, a4["id"])
        assert s1.version == 1 and s1.data["content"]["tasks"]["total"] == 1
        assert s1.checked_at > datetime.now() - timedelta(minutes=2)
        assert s2.version == 0
        assert s3.version == 0 and s3.checked_at == after_eight
        assert s4.version == 0


@pytest.mark.anyio
async def test_workbench_snapshot_checked_at_migration(tmp_path):
    from sqlalchemy import text

    eng = create_async_engine(f"sqlite+aiosqlite:///{tmp_path / 'legacy.db'}")
    try:
        async with eng.begin() as conn:
            await conn.execute(
                text(
                    "CREATE TABLE workbench_snapshots ("
                    "app_id VARCHAR(32) PRIMARY KEY, user_id INTEGER NOT NULL, "
                    "version INTEGER NOT NULL, data JSON NOT NULL)"
                )
            )
            await conn.execute(
                text("INSERT INTO workbench_snapshots (app_id, user_id, version, data) VALUES ('a1', 1, 1, '{}')")
            )
            await database.ensure_column(
                conn,
                "workbench_snapshots",
                "checked_at",
                "DATETIME DEFAULT '1970-01-01 00:00:00'",
            )
            cols = [row[1] for row in (await conn.execute(text("PRAGMA table_info(workbench_snapshots)"))).all()]
            assert "checked_at" in cols
            checked = await conn.scalar(text("SELECT checked_at FROM workbench_snapshots WHERE app_id = 'a1'"))
            assert str(checked).startswith("1970-01-01")
    finally:
        await eng.dispose()


@pytest.mark.anyio
async def test_personal_layout_and_tab_operations(setup_db):
    c, who = setup_db
    root = "/api/workbench"
    first = (
        await c.post(
            root + "/live",
            json={
                "title": "示例",
                "dailyRefresh": True,
                "bindings": [{"kind": "count", "source": "tasks", "width": "full"}],
            },
        )
    ).json()
    path = f"{root}/{first['id']}/tab"
    duplicate = (await c.post(path, json={"revision": 1, "title": "副本", "duplicate": True})).json()
    assert duplicate["bindings"][0]["width"] == "full" and not duplicate["dailyRefresh"]
    assert duplicate["id"] != first["id"]
    assert (await c.post(path, json={"revision": 1, "title": "新标题"})).json()["revision"] == 2
    assert (await c.post(path, json={"revision": 1, "title": "旧标题"})).status_code == 409
    prefs = {"order": [duplicate["id"], first["id"]], "home": first["id"]}
    assert (await c.put(root + "/preferences", json=prefs)).json() == prefs
    assert (await c.get(root + "/preferences")).json() == prefs
    who["id"] = 2
    assert (await c.get(root + "/preferences")).json() == {"order": [], "home": ""}
    assert (await c.put(root + "/preferences", json=prefs)).status_code == 409
    assert (await c.post(path, json={"revision": 2, "title": "副本", "duplicate": True})).status_code == 404


@pytest.mark.anyio
async def test_import_metric_alert_lifecycle(setup_db, tmp_path, monkeypatch):
    from base64 import b64encode

    from crabagent.serve.api import wb_alerts
    from crabagent.serve.services import workbench_sources as sources

    c, _ = setup_db
    root = "/api/workbench"
    monkeypatch.setattr(sources, "imports_dir", lambda uid: tmp_path / str(uid))
    uploaded = await c.post(
        root + "/connections/import", json={"filename": "sales.csv", "content": b64encode(b"amount\n5\n8").decode()}
    )
    source = uploaded.json()["id"]
    layout = {"title": "合计", "bindings": [{"kind": "metric", "source": source, "field": "amount"}]}
    app = (await c.post(root + "/live", json=layout)).json()
    path = f"{root}/alerts/{app['id']}"
    config = {"enabled": True, "rules": [{"source": source, "measure": "0", "op": "gt", "threshold": 12}]}
    assert (await c.put(path, json={**config, "push": True})).status_code == 403
    assert (await c.put(path, json=config)).status_code == 200
    snap = (await c.post(f"{root}/{app['id']}/refresh")).json()
    assert snap["content"][source]["measures"]["0"]["value"] == "13.00"
    await wb_alerts.run_alerts(None)
    assert len((await c.get(path)).json()["events"]) == 1
    assert (await c.delete(root + "/connections/" + source)).status_code == 200
    assert (await c.post(f"{root}/{app['id']}/refresh")).status_code == 403


@pytest.mark.anyio
async def test_live_incremental_plan(setup_db, monkeypatch):
    from crabagent.serve.services import workbench_ai

    c, _ = setup_db

    async def complete(prompt, payload):
        current = payload["current"]
        current["bindings"][0]["width"] = "full"
        return json.dumps(current)

    monkeypatch.setattr(workbench_ai, "complete", complete)
    current = {"title": "工作", "dailyRefresh": True, "bindings": [{"kind": "count", "source": "tasks"}]}
    res = await c.post("/api/workbench/live/plan", json={"question": "改成全宽", "current": current})
    assert res.json()["bindings"][0]["width"] == "full" and res.json()["dailyRefresh"]


@pytest.mark.anyio
async def test_project_component_filters_and_guarded_progress(setup_db):
    from datetime import datetime

    from crabagent.core.database import Task

    c, who = setup_db
    root = "/api/workbench/live"
    binding = {"kind": "projects", "source": "tasks", "width": "full"}
    for bad in [[dict(binding, source="events")], [dict(binding, width="half")], [binding, binding], [binding] * 17]:
        assert (await c.post(root, json={"title": "x", "bindings": bad})).status_code == 422
    app = (await c.post(root, json={"title": "项目", "bindings": [binding]})).json()
    url = f"/api/workbench/{app['id']}/projects"
    async with database.async_session_factory.begin() as db:
        db.add_all(
            [
                Task(id=101, user_id=1, title="A%", project="P", deadline=datetime(2020, 1, 1), priority="high"),
                Task(id=102, user_id=1, title="A2", project="P", owner_type="agent"),
                Task(id=103, user_id=2, title="private", project="OTHER"),
                Task(id=104, user_id=1, title="done", status="done"),
            ]
        )
    r = (await c.get(url, params={"project": "P", "q": "%"})).json()
    assert r["counts"] == {"all": 1, "open": 1, "overdue": 1, "done": 0} and r["rows"][0]["id"] == 101
    assert sum(x["count"] for x in r["projects"]) == 3
    async with database.async_session_factory() as db:
        version = (await db.get(Task, 101)).updated_at.isoformat()
    body = {"version": version, "status": "in_progress"}
    assert (await c.patch(url + "/103", json=body)).status_code == 404
    assert (await c.patch(url + "/102", json=body)).status_code == 409
    assert (await c.patch(url + "/101", json=body)).status_code == 200
    assert (await c.patch(url + "/101", json=body)).status_code == 409
    who["id"] = 2
    assert (await c.get(url)).status_code == 404


@pytest.mark.anyio
async def test_records_workflow(setup_db):
    c, who = setup_db
    root = "/api/workbench"
    definition = {
        "title": "客户",
        "fields": [
            {"type": "text", "label": "名称", "required": True, "options": []},
            {"type": "date", "label": "日期", "required": False, "options": []},
        ],
        "dueIndex": 1,
    }
    app = (await c.post(root + "/records", json=definition)).json()
    base = root + "/" + app["id"]
    url = base + "/records"
    assert (await c.put(base, json={**DATA, "revision": 1})).status_code == 409
    assert (await c.post(url, json={"values": ["", ""]})).status_code == 422
    r = (await c.post(url, json={"values": ["示例", "2026-12-28"]})).json()
    path = url + "/" + str(r["id"])
    edit = {"values": ["更新", ""], "archived": True, "revision": 1}
    assert (await c.put(path, json=edit)).json()["revision"] == 2
    assert (await c.put(path, json=edit)).status_code == 409
    copy = (await c.post(base + "/tab", json={"duplicate": True, "title": "copy", "revision": 1})).json()
    assert (await c.get(root + "/" + copy["id"] + "/records")).json()["rows"] == []
    who["id"] = 2
    assert (await c.get(url)).status_code == 404
    who["id"] = 1
    assert (await c.delete(base)).status_code == 200
    async with database.async_session_factory() as db:
        assert await db.get(database.WorkbenchRecord, r["id"]) is None


@pytest.mark.anyio
async def test_demand_driven_source(setup_db, tmp_path, monkeypatch):
    from crabagent.serve.services import workbench_ai
    from crabagent.serve.services import workbench_provision as provision

    c, who = setup_db
    monkeypatch.setattr(provision, "directory", lambda uid: tmp_path / str(uid))
    calls = []

    async def suggest(*args):
        return json.dumps(
            {"proposal": {"label": "订单", "type": "api", "url": "https://example.org/orders", "path": ["rows"]}}
        )

    async def read(url):
        calls.append(url)
        return {"rows": [{"amount": 7, "name": "demo"}]}

    monkeypatch.setattr(workbench_ai, "complete", suggest)
    monkeypatch.setattr(provision, "public_json", read)
    root = "/api/workbench"
    proposal = (await c.post(root + "/live/plan", json={"question": "订单", "discover": True})).json()["proposal"]
    assert not calls and not proposal["url"]
    proposal["url"] = "https://example.org/orders"
    trial = root + "/connections/trial"
    body = {"proposal": proposal, "confirmed": True}
    assert (await c.post(trial, json={**body, "confirmed": False})).status_code == 403 and not calls
    assert (await c.post(trial, json=body)).json()["total"] == 1
    assert not provision.managed(1)
    key = (await c.post(trial, json={**body, "columns": ["amount"]})).json()["id"]
    assert key in (await c.get(root + "/sources")).json() and len(calls) == 2
    who["id"] = 2
    assert key not in (await c.get(root + "/sources")).json()
    who["id"] = 1
    app = (await c.post(root + "/live", json={"title": "订单", "bindings": [{"source": key, "kind": "table"}]})).json()
    refresh = root + "/" + app["id"] + "/refresh"
    assert (await c.post(refresh)).json()["content"][key]["rows"] == [{"amount": 7}]
    assert (await c.delete(root + "/connections/" + key)).status_code == 200
    assert (await c.post(refresh)).status_code == 403
    bash = {"proposal": {"label": "磁盘", "type": "bash", "recipe": "disk"}, "confirmed": True}
    assert (await c.post(trial, json=bash)).status_code == 403
    bash["proposal"]["command"] = "arbitrary"
    assert (await c.post(trial, json=bash)).status_code == 422


@pytest.mark.anyio
async def test_public_api_private_host_blocked():
    from crabagent.serve.services.workbench_provision import public_json

    with pytest.raises(ValueError):
        await public_json("https://127.0.0.1")


@pytest.mark.anyio
async def test_draft_preview_is_ephemeral(setup_db):
    c, who = setup_db
    async with database.async_session_factory.begin() as db:
        db.add_all([database.Task(title="visible"), database.Task(user_id=2, title="private")])
    path = "/api/workbench/live/preview"
    draft = {"title": "draft", "bindings": [{"source": "tasks", "kind": "table"}]}
    response = await c.post(path, json=draft)
    assert [r["title"] for r in response.json()["tasks"]["rows"]] == ["visible"]
    assert (await c.get("/api/workbench")).json() == []
    draft["bindings"][0]["source"] = "api:missing"
    assert (await c.post(path, json=draft)).status_code == 403


@pytest.mark.anyio
async def test_refresh_respects_cache_ttl_when_not_forced(setup_db, monkeypatch):
    from datetime import datetime, timedelta

    from crabagent.core.database import WorkbenchSnapshot
    from crabagent.serve.services import workbench_home

    c, _ = setup_db
    root = "/api/workbench"
    calls = 0
    real_collect = workbench_home.collect

    async def counting_collect(db, uid, now, limit=workbench_home.LIMIT):
        nonlocal calls
        calls += 1
        return await real_collect(db, uid, now, limit=limit)

    monkeypatch.setattr(workbench_home, "collect", counting_collect)

    live = (
        await c.post(
            root + "/live",
            json={
                "title": "日报",
                "refreshSeconds": 86400,
                "bindings": [{"source": "tasks", "kind": "count", "width": "quarter"}],
            },
        )
    ).json()
    path = f"{root}/{live['id']}/refresh"

    # First load (version==0) fetches even with force=false.
    first = (await c.post(path, params={"force": "false"})).json()
    assert calls == 1 and first["dataRevision"] == 1 and not first.get("cached")

    # Re-opening within refreshSeconds returns cached snapshot without fetching.
    second = (await c.post(path, params={"force": "false"})).json()
    assert calls == 1 and second["cached"] is True and second["dataRevision"] == 1

    # Width-only layout change preserves cached snapshot so resizing does not trigger re-fetch.
    resized = (
        await c.put(
            f"{root}/{live['id']}/live",
            json={
                "title": "日报",
                "refreshSeconds": 86400,
                "bindings": [{"source": "tasks", "kind": "count", "width": "two_thirds"}],
                "revision": 1,
            },
        )
    ).json()
    assert resized["revision"] == 2 and resized["bindings"][0]["width"] == "two_thirds"
    after_resize = (await c.post(path, params={"force": "false"})).json()
    assert calls == 1 and after_resize["cached"] is True

    # Manual refresh (force=true) always fetches.
    forced = (await c.post(path, params={"force": "true"})).json()
    assert calls == 2 and not forced.get("cached")

    # Once checked_at exceeds refreshSeconds, force=false fetches again.
    async with database.async_session_factory.begin() as db:
        snap = await db.get(WorkbenchSnapshot, live["id"])
        snap.checked_at = datetime.now() - timedelta(seconds=86401)
    expired = (await c.post(path, params={"force": "false"})).json()
    assert calls == 3 and not expired.get("cached")


@pytest.mark.anyio
async def test_multi_column_widths_supported_and_validated(setup_db):
    c, _ = setup_db
    root = "/api/workbench"
    widths = ["quarter", "third", "half", "two_thirds", "full"]
    live = (
        await c.post(
            root + "/live",
            json={
                "title": "多列布局",
                "bindings": [{"source": "tasks", "kind": "count", "width": w} for w in widths],
            },
        )
    ).json()
    assert [b["width"] for b in live["bindings"]] == widths

    # Projects component still rejects any width other than full.
    for w in ("quarter", "third", "half", "two_thirds"):
        res = await c.post(
            root + "/live",
            json={"title": "bad", "bindings": [{"source": "tasks", "kind": "projects", "width": w}]},
        )
        assert res.status_code == 422

    # Demo tiles also accept all 5 widths.
    demo = (
        await c.post(
            root,
            json={
                **DATA,
                "tiles": [{"kind": "metric", "title": w, "series": 0, "width": w} for w in widths],
            },
        )
    ).json()
    assert [t["width"] for t in demo["tiles"]] == widths


@pytest.mark.anyio
async def test_page_index_is_read_only_and_owner_scoped(setup_db):
    c, who = setup_db
    root = "/api/workbench"
    app = (await c.post(root, json=DATA)).json()
    url = f"{root}/{app['id']}/page-index"
    assert (await c.get(url, params={"revision": 2})).status_code == 409
    result = (await c.get(url, params={"revision": 1})).json()
    assert result["renderer"] == "chart" and result["demo"] is False
    assert "items" not in result
    assert (await c.get(root)).json() == [app]
    who["id"] = 2
    assert (await c.get(url, params={"revision": 1})).status_code == 404
