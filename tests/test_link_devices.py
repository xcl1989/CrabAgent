import asyncio
from datetime import datetime, timedelta
from types import SimpleNamespace as NS
from unittest.mock import AsyncMock

import pytest
from fastapi import HTTPException
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from crabagent.core import database as d
from crabagent.core.event import AgentEvent, EventType
from crabagent.core.task import request_service as rs
from crabagent.core.task import service
from crabagent.serve.api import confirm, handoff, pairing, task_request
from crabagent.serve.api import link_devices as link


@pytest.fixture
async def node(tmp_path, monkeypatch):
    engine = create_async_engine(f"sqlite+aiosqlite:///{tmp_path}/node.db")
    async with engine.begin() as conn:
        await conn.run_sync(d.Base.metadata.create_all)
    factory = async_sessionmaker(engine, expire_on_commit=False)
    monkeypatch.setattr(d, "async_session_factory", factory)
    monkeypatch.setattr(link.updates.settings, "jwt_secret", "a" * 48)
    monkeypatch.setattr(link.updates.updater, "ROOT", tmp_path)
    monkeypatch.setattr(handoff, "_start_prompt", AsyncMock())
    monkeypatch.setattr(confirm, "_resolve_persisted_confirmation", AsyncMock())
    async with factory() as db:
        u = d.User(id=1, username="test", password_hash="unused", role="admin")
        db.add(u)
        await db.commit()
        await pairing.update_link_config(pairing.LinkConfig(default_workspace=str(tmp_path)), user=u, db=db)
        yield db, NS(app=NS(state=NS()), state=NS(), headers={})
    await engine.dispose()


async def pair(node, scopes):
    db, request = node
    code = await link.invite(link.Invite(name="desktop", scopes=scopes), request, 1)
    key = await link.redeem(link.Redeem(**code), request, db)
    request.headers = {"X-Link-Key": key["key"]}
    return code, key["key"]


@pytest.mark.parametrize(
    "bad",
    [
        "http://localhost:5210",
        "http://127.0.0.1:5210",
        "http://100.64.1.1:5210/api",
        "http://example.org:5210",
        "http://100.64.1.1:5210?key=x",
        "http://100.64.1.1:80",
        "http://100.64.1.1@127.0.0.1:5210",
    ],
)
def test_destinations(bad):
    with pytest.raises(HTTPException):
        link.origin(bad)
    assert link.origin("http://100.64.1.1:5210/") == "http://100.64.1.1:5210"


async def test_single_use_and_revocation(node):
    db, req = node
    code, key = await pair(node, [])
    with pytest.raises(HTTPException):
        await link.redeem(link.Redeem(**code), req, db)
    assert "credential" not in (await link.peers(1, db))[0]
    for action in ("send", "approve", "update/apply"):
        with pytest.raises(HTTPException) as e:
            await link.rpc(link.Action(action=action), req, db)
        assert e.value.status_code == 403
    await link.revoke(key.split(".")[0], 1, db)
    with pytest.raises(HTTPException):
        await link.rpc(link.Action(action="status"), req, db)


async def test_delegation_and_vote(node):
    db, req = node
    _, first = await pair(node, ["delegate", "approve"])

    async def rpc(action, **data):
        return await link.rpc(link.Action(action=action, data=data), req, db)

    op = dict(operation="b" * 32, message="只读核对")
    sent = await rpc("send", **op)
    assert await rpc("send", **op) == sent
    assert handoff._start_prompt.await_count == 1
    task = await db.get(d.Task, sent["task_id"])
    sid = task.source_session
    prompt = handoff._start_prompt.await_args.args[1]
    assert prompt._handoff_run == (task.id, task.active_run_id)
    linker = service.TaskLifecycleLinker(1, sid, workspace=task.workspace)
    await linker.attach_handoff(db, *prompt._handoff_run)
    await linker.handle_event(AgentEvent(type=EventType.AGENT_START, data={}))
    assert linker.run_ids == [task.active_run_id]
    r = await rs.create_request(
        db,
        user_id=1,
        request_type="approval",
        session_id=sid,
        resource_version="v1",
        display_payload={"args_detail": '{"item":1}'},
        expires_at=datetime.now() + timedelta(minutes=3),
    )
    key = r["request_key"]
    future = asyncio.get_running_loop().create_future()
    rs.register_live_future(key, future)
    assert (await rpc("status"))["approvals"][0]["key"] == key
    await pair(node, ["delegate", "approve"])
    assert not (await rpc("status"))["tasks"]
    with pytest.raises(HTTPException):
        await rpc("approve", key=key, version="v1")
    req.headers = {"X-Link-Key": first}
    with pytest.raises(HTTPException):
        await rpc("approve", key=key, version="old")
    assert not future.done()
    assert (await rpc("approve", key=key, version="v1"))["resolved"] and future.result()
    with pytest.raises(HTTPException):
        await task_request._decide(key, "reject", task_request.DecisionRequest(), NS(id=1), db)
    assert not (await rpc("status"))["approvals"]
    await linker.handle_event(AgentEvent(type=EventType.TEXT_DONE, data={"text": "完成核查"}))
    await linker.handle_event(AgentEvent(type=EventType.AGENT_END, data={}))
    await db.refresh(task)
    assert task.active_run_id is None and (await rpc("status"))["tasks"][0]["result"]


async def test_update_ticket_bound_to_peer(node, monkeypatch):
    db, req = node
    await pair(node, ["update"])
    monkeypatch.setattr(link.updates.updater, "release", lambda: ("999.0.0", "digest"))
    await link.rpc(link.Action(action="update/check"), req, db)
    assert req.app.state.link_offer[0] == link.updates.actor(req, 1)
    await pair(node, ["update"])
    await link.rpc(link.Action(action="update"), req, db)
    assert req.app.state.link_offer[0] != link.updates.actor(req, 1)


async def test_check_tailnet_before_sending(monkeypatch):
    from crabagent.serve.api import tailscale

    monkeypatch.setattr(tailscale, "find_cli", lambda: "fake")
    monkeypatch.setattr(
        tailscale,
        "_run",
        AsyncMock(return_value=(0, '{"BackendState":"Running","Peer":{"x":{"TailscaleIPs":["100.64.1.1"]}}}')),
    )
    await link.verify_destination("http://100.64.1.1:5210")
    with pytest.raises(HTTPException):
        await link.verify_destination("http://100.64.1.2:5210")


async def test_two_clients_one_winner(node):
    db, req = node
    r = await rs.create_request(db, user_id=1, request_type="approval", session_id="session")
    key = r["request_key"]
    future = asyncio.get_running_loop().create_future()
    rs.register_live_future(key, future)

    async def decide(value):
        async with d.async_session_factory() as other:
            return await rs.decide_request(other, key, 1, value)

    results = await asyncio.gather(decide("approve"), decide("reject"))
    assert sum(r["future_resolved"] for r in results) == 1
    assert all(r["status"] == ("approved" if future.result() else "rejected") for r in results)


async def test_encrypted_outbound_peer(node, monkeypatch):
    from cryptography.fernet import Fernet

    db, req = node
    box = Fernet(Fernet.generate_key())
    monkeypatch.setattr(link, "_get_fernet", lambda: box)
    raw = "a" * 32 + "." + "b" * 48
    mock = AsyncMock(side_effect=[dict(key=raw, scopes=["update"]), dict(version="1.0.0")])
    monkeypatch.setattr(link, "exchange", mock)
    row = await link.connect(link.Connect(name="desk", address="http://100.64.1.1:5210", code="code"), 1, db)
    assert "credential" not in row and (await db.get(d.LinkPeer, row["id"])).credential != raw
    with pytest.raises(HTTPException):
        await link.call(row["id"], link.Action(action="status"), 2, db)
    assert (await link.call(row["id"], link.Action(action="status"), 1, db))["version"] == "1.0.0"
    assert mock.await_args.args[-1] == raw


async def test_chat_tools_scoped_confirmed_and_filtered(node, tmp_path, monkeypatch):
    import json

    from crabagent.core.agent.agent_switch import filter_tool_registry
    from crabagent.core.agent.context import AgentContext
    from crabagent.serve.services import auth, link_tools

    db, req = node
    parent = AgentContext(workspace=tmp_path)
    user = await db.get(d.User, 1)
    req.headers = {"authorization": "Bearer " + auth.create_access_token(1)}
    await link_tools.attach_link_tools(parent, req, user, db, 10)
    assert not parent.tool_registry.list_tools()
    peer = d.LinkPeer(
        user_id=1, name="desk", origin="http://100.64.1.1:5210", scopes=["delegate", "update"], credential="secret"
    )
    db.add(peer)
    await db.commit()
    await link_tools.attach_link_tools(parent, req, user, db, 10)
    assert len(parent.tool_registry.list_tools()) == 6
    assert not filter_tool_registry(parent.tool_registry).list_tools()

    async def run(name, **args):
        return await parent.tool_registry.execute("link_" + name, args, parent)

    listing = await run("list_devices")
    assert peer.id in listing and "secret" not in listing and "http://" not in listing
    assert "Error" in await run("device_status", device_id=peer.origin)
    assert "Error" in await run("device_status", device_id=peer.id, action="approve")
    mock = AsyncMock(return_value={"task_id": 33, "ticket": "secret"})
    monkeypatch.setattr(link, "call", mock)
    assert "not_sent" in await run("delegate_task", device_id=peer.id, message="no callback")
    parent.confirm_callback = AsyncMock(return_value=False)
    assert "not_sent" in await run("delegate_task", device_id=peer.id, message="deny")
    mock.assert_not_awaited()
    parent.confirm_callback = AsyncMock(return_value=True)
    a, b = await asyncio.gather(*(run("delegate_task", device_id=peer.id, message="test") for _ in range(2)))
    assert a == b and json.loads(a) == {"task_id": 33, "status": "accepted"}
    parent.confirm_callback.assert_awaited_once()
    mock.assert_awaited_once()
    mock.return_value = {"current": "1.0.0", "target": "1.1.0", "available": True, "ticket": "secret"}
    result = await run("check_updates", device_id=peer.id)
    assert "secret" not in result and mock.await_args.args[1].action == "update/latest"
    mock.return_value = {"task_id": 33, "status": "done", "result": "hello", "approvals": ["secret"]}
    assert "hello" not in await run("task_status", device_id=peer.id, task_id=33)
    assert json.loads(await run("task_result", device_id=peer.id, task_id=33))["untrusted_summary"] == "hello"
    await link.revoke(peer.id, 1, db)
    assert "Error" in await run("device_status", device_id=peer.id)


async def test_read_only_rpcs_and_ownership(node, monkeypatch):
    db, req = node
    _, key = await pair(node, ["delegate", "update"])
    req.app.state.link_offer = "existing"
    monkeypatch.setattr(link.updates.updater, "release", lambda: ("999.0.0", "unused"))
    result = await link.rpc(link.Action(action="update/latest"), req, db)
    assert result["available"] and "ticket" not in result and req.app.state.link_offer == "existing"
    assert "approvals" not in await link.rpc(link.Action(action="info"), req, db)
    sent = await link.rpc(link.Action(action="send", data={"message": "hello", "operation": "a" * 32}), req, db)
    task = await db.get(d.Task, sent["task_id"])
    task.result_summary = "sample"
    await db.commit()
    assert (await link.rpc(link.Action(action="result", data=sent), req, db))["result"] == "sample"
    assert "result" not in await link.rpc(link.Action(action="task", data=sent), req, db)
    await pair(node, ["delegate"])
    with pytest.raises(HTTPException) as exc:
        await link.rpc(link.Action(action="result", data=sent), req, db)
    assert exc.value.status_code == 404
