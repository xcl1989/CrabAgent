from tests.test_workbench_mvp import setup_db as setup_db

root = "/api/workbench/v2/apps"
new = dict(id="", revision=0, dataRevision=0)


def version(d):
    return {k: d[k] for k in new}


async def proposal(c, **payload):
    r = await c.post(root + "/preview", json=payload)
    assert r.status_code == 200, r.text
    return r.json()


async def apply(c, p, status=200):
    r = await c.post(root + "/apply", json={"token": p["token"]})
    assert r.status_code == status, r.text
    return r.json()


async def test_v2_revisions(setup_db):
    c, who = setup_db
    p = await proposal(c, **new, question="家庭车辆管理")
    assert (await c.get(root)).json() == []
    who["id"] = 2
    await apply(c, p, 400)
    who["id"] = 1
    d = await apply(c, p)
    await apply(c, p, 409)
    url = root + "/" + d["id"]
    assert len(d["spec"]["pages"]) == 3
    stale = await proposal(c, **version(d), question="改名为汽车")
    payload = dict(
        **version(d), table="vehicles", rowId="", archived=False, values={"vehicle_name": "X", "vehicle_plate": "ABC"}
    )
    d = (await c.post(root + "/row", json=payload)).json()
    assert d["dataRevision"] == 1
    assert (await c.post(root + "/row", json=payload)).status_code == 409
    await apply(c, stale, 409)
    spec = d["spec"]
    spec["tables"][0]["fields"].pop()
    p = await proposal(c, **version(d), spec=spec)
    assert p["warnings"]
    d = await apply(c, p)
    await apply(c, p, 409)
    assert "vehicle_plate" not in d["rows"]["vehicles"][0]["values"]
    d = await apply(c, await proposal(c, **version(d), restore=1))
    assert d["revision"] == 3 and d["rows"]["vehicles"][0]["values"]["vehicle_plate"] == "ABC"
    assert (await c.get(url)).json() == d
    who["id"] = 2
    assert (await c.get(url)).status_code == 404 and (await c.get(root)).json() == []
    assert (await c.post(root + "/row", json=payload)).status_code == 404


async def test_v2_live(setup_db):
    c, who = setup_db
    live = "/api/workbench/live"
    data = {"title": "经营", "bindings": [{"kind": "count", "source": "tasks"}, {"kind": "table", "source": "tasks"}]}
    source = (await c.post(live, json=data)).json()
    ref = {k: source[k] for k in ("id", "revision")}
    q = dict(**new, source=ref, question="创建副本")
    who["id"] = 2
    assert (await c.post(root + "/preview", json=q)).status_code == 404
    who["id"] = 1
    p = await proposal(c, **q)
    d = await apply(c, p)
    assert d["spec"]["pages"][1]["blocks"][0]["index"] == 1
    edit = await proposal(c, **version(d), source=ref, question="设置首个指标目标为400")
    assert any(b["target"] == 400 for b in edit["spec"]["pages"][0]["blocks"])
    assert (
        await c.post("/api/workbench/" + ref["id"] + "/tab", json={"title": "变更", "revision": 1})
    ).status_code == 200
    await apply(c, edit, 409)


async def test_draft_followup_and_stale_refresh(setup_db):
    c, _ = setup_db
    p = await proposal(c, **new, question="家庭车辆管理")
    amended = await proposal(c, **new, question="改名为家庭出行", draft=p["spec"])
    assert amended["spec"]["title"] == "家庭出行" and amended["spec"]["tables"] == p["spec"]["tables"]
    assert (await c.get(root)).json() == []
    data = {"title": "经营", "bindings": [{"kind": "count", "source": "tasks"}]}
    d = (await c.post("/api/workbench/live", json=data)).json()
    assert (await c.post("/api/workbench/" + d["id"] + "/refresh?revision=2")).status_code == 409
