"""Device pairing, mobile handoff and native deep links (roadmap: iOS F1)."""

from __future__ import annotations

import datetime

import pytest
from fastapi import HTTPException
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from crabagent.core.database import Base, PairedDevice, Task, User
from crabagent.core.push import PushConfig, request_deep_link, task_deep_link
from crabagent.core.task import service as task_service
from crabagent.serve.api import handoff, pairing
from crabagent.serve.services.auth import create_access_token, decode_access_token, token_device_id


@pytest.fixture
async def db():
    engine = create_async_engine("sqlite+aiosqlite:///:memory:")
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
    factory = async_sessionmaker(engine, expire_on_commit=False)
    async with factory() as session:
        yield session
    await engine.dispose()


async def _user(db, name="owner"):
    u = User(username=name, password_hash="x", role="user", enabled=True)
    db.add(u)
    await db.commit()
    await db.refresh(u)
    return u


# ---------------------------------------------------------------------------
# Pairing codes
# ---------------------------------------------------------------------------


@pytest.mark.asyncio
async def test_pairing_code_is_single_use_and_binds_device(db):
    pairing._pending.clear()
    user = await _user(db)
    issued = await pairing.create_pairing_code(user=user, db=db)
    assert issued.code and issued.qr_svg.startswith("<svg")
    assert issued.server_url == ""

    redeemed = await pairing.redeem_pairing_code(
        pairing.RedeemRequest(code=issued.code, device_name="我的 iPhone"), db=db
    )
    assert redeemed.device_id > 0
    assert redeemed.access_token
    payload = decode_access_token(redeemed.access_token)
    assert token_device_id(payload) == redeemed.device_id

    # Single use: the same code is rejected afterwards.
    with pytest.raises(HTTPException) as exc:
        await pairing.redeem_pairing_code(pairing.RedeemRequest(code=issued.code), db=db)
    assert exc.value.status_code == 400


@pytest.mark.asyncio
async def test_new_code_replaces_outstanding_one(db):
    pairing._pending.clear()
    user = await _user(db)
    first = await pairing.create_pairing_code(user=user, db=db)
    second = await pairing.create_pairing_code(user=user, db=db)
    assert first.code != second.code
    with pytest.raises(HTTPException):
        await pairing.redeem_pairing_code(pairing.RedeemRequest(code=first.code), db=db)
    ok = await pairing.redeem_pairing_code(pairing.RedeemRequest(code=second.code), db=db)
    assert ok.device_id


@pytest.mark.asyncio
async def test_expired_code_is_rejected(db):
    pairing._pending.clear()
    user = await _user(db)
    issued = await pairing.create_pairing_code(user=user, db=db)
    pairing._pending[issued.code] = (user.id, datetime.datetime.now(datetime.UTC) - datetime.timedelta(seconds=1))
    with pytest.raises(HTTPException) as exc:
        await pairing.redeem_pairing_code(pairing.RedeemRequest(code=issued.code), db=db)
    assert "过期" in exc.value.detail


@pytest.mark.asyncio
async def test_revoked_device_token_is_rejected_on_next_request(db):
    pairing._pending.clear()
    user = await _user(db)
    issued = await pairing.create_pairing_code(user=user, db=db)
    redeemed = await pairing.redeem_pairing_code(pairing.RedeemRequest(code=issued.code), db=db)

    # Simulate get_current_user's device check.
    async def check():
        row = (
            await db.execute(
                select(PairedDevice).where(PairedDevice.id == redeemed.device_id, PairedDevice.user_id == user.id)
            )
        ).scalar_one_or_none()
        return row is not None and row.revoked_at is None

    assert await check()
    await pairing.revoke_device(redeemed.device_id, user=user, db=db)
    assert not await check()
    # Tokens issued before revocation remain cryptographically valid but are refused.

    # A plain (non-device) token never trips the device check.
    assert token_device_id(decode_access_token(create_access_token(user.id))) is None


@pytest.mark.asyncio
async def test_link_config_round_trip_and_server_url_validation(db):
    user = await _user(db)
    with pytest.raises(HTTPException):
        await pairing.update_link_config(
            pairing.LinkConfig(server_url="mac.example.ts.net"), user=user, db=db
        )
    saved = await pairing.update_link_config(
        pairing.LinkConfig(server_url="https://mac.example.ts.net/", default_workspace="/tmp/ws "),
        user=user,
        db=db,
    )
    assert saved.server_url == "https://mac.example.ts.net"
    assert saved.default_workspace == "/tmp/ws"
    loaded = await pairing.load_link_config(db)
    assert loaded.default_workspace == "/tmp/ws"
    # The QR now carries the server address so the phone need not type it.
    issued = await pairing.create_pairing_code(user=user, db=db)
    assert issued.server_url == "https://mac.example.ts.net"
    assert pairing.pair_payload("abc", [issued.server_url]) == (
        "crabagent://pair?code=abc&server=https%3A%2F%2Fmac.example.ts.net"
    )
    # Two addresses ride along in order (Tailscale first, then LAN).
    assert pairing.pair_payload("abc", ["https://mac.example.ts.net", "http://192.168.1.20:5210"]) == (
        "crabagent://pair?code=abc&server=https%3A%2F%2Fmac.example.ts.net&server=http%3A%2F%2F192.168.1.20%3A5210"
    )
    assert pairing.pair_payload("abc", []) == "crabagent://pair?code=abc"
    # SVG payload is an image; it must be decodable by a scanner, so make sure
    # the library produced a real matrix rather than the fallback placeholder.
    assert "no QR lib" not in issued.qr_svg and issued.qr_svg.count("<path") >= 1


# ---------------------------------------------------------------------------
# Handoff
# ---------------------------------------------------------------------------


class _FakeUpload:
    def __init__(self, filename, data=b"hello"):
        self.filename = filename
        self._data = data

    async def read(self):
        return self._data


@pytest.mark.asyncio
async def test_handoff_creates_conversation_task_and_attachment(db, tmp_path, monkeypatch):
    user = await _user(db)
    await pairing.update_link_config(
        pairing.LinkConfig(server_url="", default_workspace=str(tmp_path)), user=user, db=db
    )

    started: dict = {}

    async def fake_start_prompt(session_id, req, request, user_, db_):
        started["session_id"] = session_id
        started["message"] = req.message
        return {"status": "ok"}

    monkeypatch.setattr(handoff, "_start_prompt", fake_start_prompt)

    resp = await handoff._run_handoff(
        request=None,
        message="帮我把这份合同里的付款条款整理出来",
        title="合同条款",
        files=[_FakeUpload("../evil/../付款条款.txt", b" Net 30 ")],
        user=user,
        db=db,
    )
    assert resp.status == "started"
    assert started["session_id"] == resp.session_id
    assert "付款条款.txt" in started["message"]

    task = (
        await db.execute(select(Task).where(Task.id == resp.task_id, Task.user_id == user.id))
    ).scalar_one()
    assert task.source == "mobile"
    assert task.source_session == resp.session_id
    assert task.status == task_service.TaskStatus.IN_PROGRESS.value
    assert task.owner_type == "agent"

    # Attachment landed inside the workspace, with the traversal stripped.
    saved = list((tmp_path / "来自手机").rglob("付款条款.txt"))
    assert len(saved) == 1 and saved[0].read_bytes() == b" Net 30 "


@pytest.mark.asyncio
async def test_handoff_requires_default_workspace(db):
    user = await _user(db)
    with pytest.raises(HTTPException) as exc:
        await handoff._run_handoff(request=None, message="hi", title="", files=[], user=user, db=db)
    assert exc.value.status_code == 400
    assert "默认工作区" in exc.value.detail


@pytest.mark.asyncio
async def test_handoff_prompt_failure_marks_task_failed(db, tmp_path, monkeypatch):
    user = await _user(db)
    await pairing.update_link_config(
        pairing.LinkConfig(server_url="", default_workspace=str(tmp_path)), user=user, db=db
    )
    async def failing(session_id, req, request, user_, db_):
        raise HTTPException(status_code=409, detail="Session is finishing")

    monkeypatch.setattr(handoff, "_start_prompt", failing)
    with pytest.raises(HTTPException):
        await handoff._run_handoff(request=None, message="x", title="", files=[], user=user, db=db)
    count = (await db.execute(select(func.count()).select_from(Task))).scalar_one()
    assert count == 1
    task = (await db.execute(select(Task))).scalar_one()
    assert task.status == "failed"
    assert "桌面未能启动" in task.warning_summary


# ---------------------------------------------------------------------------
# Deep links
# ---------------------------------------------------------------------------


def test_deep_links_default_to_web_and_switch_to_native():
    web = PushConfig(deep_link_base="http://ui/")
    assert request_deep_link(web, "req_1") == "http://ui/#/m/approve/req_1"
    assert task_deep_link(web, "42") == "http://ui/#/m"

    native = PushConfig(deep_link_base="http://ui/", deep_link_target="native", native_scheme="crabagent")
    assert request_deep_link(native, "req_1") == "crabagent://task?request=req_1"
    assert task_deep_link(native, "42") == "crabagent://task?id=42"

    # Misconfiguration (native without a scheme) falls back to the web link.
    broken = PushConfig(deep_link_base="http://ui/", deep_link_target="native", native_scheme="")
    assert request_deep_link(broken, "req_1") == "http://ui/#/m/approve/req_1"

    assert request_deep_link(PushConfig(), "req_1") == ""


# ---------------------------------------------------------------------------
# Run failure → linked task must not spin forever
# ---------------------------------------------------------------------------


@pytest.mark.asyncio
async def test_fail_open_tasks_marks_only_this_sessions_open_agent_tasks(db):
    """A run that dies before its terminal event must not leave tasks spinning.

    Only this session's *agent-owned*, still-open tasks are touched: the user's
    own tasks, other sessions, other users and already-closed rows are left alone.
    """
    from sqlalchemy import select

    from crabagent.core.database import Task as TaskRow
    from crabagent.core.task.service import fail_open_tasks_for_session
    from crabagent.core.task.store import add_task

    user = await _user(db)
    other = await _user(db, name="someone-else")

    async def add(title, session, owner="agent", uid=None):
        return await add_task(
            db, user_id=(uid or user.id), title=title, source="mobile", source_session=session,
            owner_type=owner, workspace="/tmp",
        )

    async def status_of(task_id):
        row = (await db.execute(select(TaskRow).where(TaskRow.id == task_id))).scalar_one()
        return row.status

    target = await add("应该失败", "sess-a")
    done = await add("已完成的不要动", "sess-a")
    human = await add("人自己的任务", "sess-a", owner="human")
    elsewhere = await add("别的会话", "sess-b")
    foreign = await add("别人的任务", "sess-a", uid=other.id)
    row = (await db.execute(select(TaskRow).where(TaskRow.id == done["id"]))).scalar_one()
    row.status = "done"
    await db.commit()

    count = await fail_open_tasks_for_session(db, user.id, "sess-a", reason="没有可用模型")

    # Only `target` qualifies: same session, agent-owned, still open.
    assert count == 1, count
    assert await status_of(target["id"]) == "failed"
    assert await status_of(elsewhere["id"]) == "pending"
    assert await status_of(done["id"]) == "done"
    assert await status_of(human["id"]) == "pending"
    assert await status_of(foreign["id"]) == "pending"
    failed = (await db.execute(select(TaskRow).where(TaskRow.id == target["id"]))).scalar_one()
    assert "没有可用模型" in failed.warning_summary
    assert failed.active_run_id is None
