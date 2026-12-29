import base64
import io
import json
from types import SimpleNamespace

import httpx
import pytest
from fastapi import FastAPI

from crabagent.serve.api.wb_connections import router
from crabagent.serve.deps import get_current_user
from crabagent.serve.services import workbench_sources as sources


@pytest.fixture
async def client(tmp_path, monkeypatch):
    from crabagent.serve.services import workbench_provision

    monkeypatch.setattr(workbench_provision, "directory", lambda uid: tmp_path / "managed" / str(uid))
    monkeypatch.setattr(sources, "imports_dir", lambda uid: tmp_path / str(uid))
    monkeypatch.setattr(sources, "config_path", lambda: tmp_path / "adapters.json")
    app = FastAPI()
    app.include_router(router, prefix="/api/workbench")
    who = {"id": 1}
    app.dependency_overrides[get_current_user] = lambda: SimpleNamespace(id=who["id"])
    async with httpx.AsyncClient(transport=httpx.ASGITransport(app=app), base_url="http://test") as c:
        yield c, who, app, tmp_path


def payload(name, content):
    return {"filename": name, "content": base64.b64encode(content).decode()}


@pytest.mark.anyio
async def test_private_import_and_collect(client):
    c, who, app, _ = client
    response = await c.post("/api/workbench/connections/import", json=payload("data.csv", b"name,value\na,2\n"))
    assert response.status_code == 200
    key = response.json()["id"]
    assert (await c.get("/api/workbench/connections")).json()[0]["id"] == key
    layout = sources.Layout(title="test", bindings=[{"source": key, "kind": "table"}])
    assert (await sources.collect(None, 1, None, layout, None))[key]["rows"] == [{"name": "a", "value": "2"}]
    who["id"] = 2
    assert (await c.get("/api/workbench/connections")).json() == []
    assert (await c.post(f"/api/workbench/connections/{key}/validate")).status_code == 404
    assert (await c.delete(f"/api/workbench/connections/{key}")).status_code == 404
    with pytest.raises(Exception):
        await sources.collect(None, 2, None, layout, None)
    who["id"] = 1
    assert (await c.delete(f"/api/workbench/connections/{key}")).status_code == 200
    assert key not in sources.catalog(1, None)


@pytest.mark.anyio
async def test_mcp_authorization_and_no_execution(client):
    c, who, app, root = client
    called = []
    conn = SimpleNamespace(
        is_connected=True, _tools=[SimpleNamespace(name="read", read_only=True)], call_tool=lambda *a: called.append(a)
    )
    app.state.mcp_manager = SimpleNamespace(get_connection=lambda name: conn)
    adapter = dict(id="x", label="X", users=[1], server="s", tool="read", columns=["x"], readOnly=True)
    (root / "adapters.json").write_text(json.dumps([adapter]))
    assert (await c.post("/api/workbench/connections/mcp:x/validate")).status_code == 200
    who["id"] = 2
    assert (await c.post("/api/workbench/connections/mcp:x/validate")).status_code == 404
    assert called == []
    who["id"] = 1
    conn._tools[0].read_only = False
    assert (await c.post("/api/workbench/connections/mcp:x/validate")).status_code == 409
    assert called == []


@pytest.mark.anyio
async def test_invalid_imports(client):
    c, _, _, _ = client
    for name, data in [("a.csv", b"a,a\n1,2"), ("a.csv", b"\xff"), ("a.xls", b""), ("a.csv", b"a\n1,2")]:
        assert (await c.post("/api/workbench/connections/import", json=payload(name, data))).status_code == 422
    assert (
        await c.post("/api/workbench/connections/import", json={"filename": "x.csv", "content": "!!!!"})
    ).status_code == 422


@pytest.mark.anyio
async def test_excel_and_formula(client):
    openpyxl = pytest.importorskip("openpyxl")
    c, _, _, _ = client
    book = openpyxl.Workbook()
    book.active.append(["name", "value"])
    book.active.append(["item", 3])
    stream = io.BytesIO()
    book.save(stream)
    assert (
        await c.post("/api/workbench/connections/import", json=payload("x.xlsx", stream.getvalue()))
    ).status_code == 200
    book.active["B2"] = "=1+1"
    stream = io.BytesIO()
    book.save(stream)
    assert (
        await c.post("/api/workbench/connections/import", json=payload("x.xlsx", stream.getvalue()))
    ).status_code == 422


@pytest.mark.anyio
async def test_connection_preview_detail_and_rename(client):
    c, who, _, _ = client
    created = (
        await c.post("/api/workbench/connections/import", json=payload("sales.csv", b"city,amount\nSH,10\nBJ,20\n"))
    ).json()
    key = created["id"]

    # Detail & preview return data for owner, 404 for another user.
    detail = (await c.get(f"/api/workbench/connections/{key}/detail")).json()
    assert detail["label"] == "sales.csv" and detail["total"] == 2 and len(detail["sample"]) == 2
    preview = (await c.post(f"/api/workbench/connections/{key}/preview")).json()
    assert preview["total"] == 2 and preview["rows"] == [
        {"city": "SH", "amount": "10"},
        {"city": "BJ", "amount": "20"},
    ]

    # Rename updates catalog label.
    renamed = (await c.patch(f"/api/workbench/connections/{key}", json={"label": "城市销售额"})).json()
    assert renamed == {"id": key, "label": "城市销售额"}
    listed = (await c.get("/api/workbench/connections")).json()
    assert listed[0]["label"] == "城市销售额"

    # Cross-user isolation on detail, preview, rename.
    who["id"] = 2
    assert (await c.get(f"/api/workbench/connections/{key}/detail")).status_code == 404
    assert (await c.post(f"/api/workbench/connections/{key}/preview")).status_code == 404
    assert (await c.patch(f"/api/workbench/connections/{key}", json={"label": "hack"})).status_code == 404
