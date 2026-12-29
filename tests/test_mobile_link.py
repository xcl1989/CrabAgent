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
async def test_pairing_code_is_single_use_and_binds_device(db, monkeypatch):
    pairing._pending.clear()
    # Pin the LAN probe so the test does not depend on the host's network: without
    # Tailscale the code falls back to the Mac's live LAN address, and with no LAN
    # and no configured URL there is nothing to advertise.
    monkeypatch.setattr("crabagent.serve.api.tailscale._lan_ip", lambda: "192.168.1.20")
    user = await _user(db)
    issued = await pairing.create_pairing_code(user=user, db=db)
    assert issued.code and issued.qr_svg.startswith("<svg")
    assert issued.server_url == f"http://192.168.1.20:{pairing.settings.serve_port}"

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
async def test_pairing_code_without_lan_or_config_advertises_nothing(db, monkeypatch):
    pairing._pending.clear()
    monkeypatch.setattr("crabagent.serve.api.tailscale._lan_ip", lambda: "")
    monkeypatch.setattr(pairing.settings, "mobile_server_url", "")
    user = await _user(db)
    issued = await pairing.create_pairing_code(user=user, db=db)
    assert issued.code
    assert issued.server_url == ""
    assert issued.server_urls == []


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


# ---------------------------------------------------------------------------
# Phase 2: workspace whitelist, capabilities, device SSE revocation
# ---------------------------------------------------------------------------


@pytest.mark.asyncio
async def test_handoff_workspace_whitelist_blocks_arbitrary_directories(db, tmp_path):
    user = await _user(db)
    ws_default = tmp_path / "default_ws"
    ws_recent = tmp_path / "recent_ws"
    ws_forbidden = tmp_path / "secret_dir"
    for p in (ws_default, ws_recent, ws_forbidden):
        p.mkdir()

    await pairing.save_link_config(db, pairing.LinkConfig(default_workspace=str(ws_default)))
    from crabagent.core.database import Conversation

    db.add(Conversation(session_id="s-recent", user_id=user.id, title="recent", workspace=str(ws_recent)))
    await db.commit()

    assert await handoff._resolve_workspace(db, user, requested="") == str(ws_default.resolve())
    assert await handoff._resolve_workspace(db, user, requested=str(ws_recent)) == str(ws_recent.resolve())

    with pytest.raises(HTTPException) as exc:
        await handoff._resolve_workspace(db, user, requested=str(ws_forbidden))
    assert exc.value.status_code == 403


@pytest.mark.asyncio
async def test_manual_allowed_workspaces_overrides_recent_conversations(db, tmp_path):
    from crabagent.core.database import Conversation
    from crabagent.serve.api import mobile_proxy

    user = await _user(db)
    ws_default = tmp_path / "default_ws"
    ws_manual = tmp_path / "manual_only"
    ws_history = tmp_path / "old_history"
    ws_missing = tmp_path / "does_not_exist"
    for p in (ws_default, ws_manual, ws_history):
        p.mkdir()

    db.add(Conversation(session_id="s-hist", user_id=user.id, title="old", workspace=str(ws_history)))
    await db.commit()

    # Non-existent workspace is rejected when saving config.
    with pytest.raises(HTTPException) as bad_exc:
        await pairing.update_link_config(
            pairing.LinkConfig(default_workspace=str(ws_default), allowed_workspaces=[str(ws_missing)]),
            user=user,
            db=db,
        )
    assert bad_exc.value.status_code == 400

    # Save an explicit allowed list containing default + a brand-new folder never used in chat.
    saved = await pairing.update_link_config(
        pairing.LinkConfig(
            default_workspace=str(ws_default),
            allowed_workspaces=[str(ws_manual), str(ws_manual)],
        ),
        user=user,
        db=db,
    )
    assert saved.allowed_workspaces == [str(ws_manual.resolve())]

    caps = await mobile_proxy.get_mobile_capabilities(user=user, db=db)
    assert caps.recent_workspaces == [str(ws_default.resolve()), str(ws_manual.resolve())]
    assert str(ws_history.resolve()) not in caps.recent_workspaces

    # Handoff accepts the manually allowed workspace and blocks the unlisted historical one.
    assert await handoff._resolve_workspace(db, user, requested=str(ws_manual)) == str(ws_manual.resolve())
    with pytest.raises(HTTPException) as blocked_exc:
        await handoff._resolve_workspace(db, user, requested=str(ws_history))
    assert blocked_exc.value.status_code == 403


@pytest.mark.asyncio
async def test_sse_device_revocation_check_blocks_revoked_device(db):
    from crabagent.serve.api import event as event_api

    pairing._pending.clear()
    user = await _user(db)
    issued = await pairing.create_pairing_code(user=user, db=db)
    redeemed = await pairing.redeem_pairing_code(pairing.RedeemRequest(code=issued.code), db=db)
    payload = decode_access_token(redeemed.access_token)
    assert payload is not None

    assert await event_api._check_device_not_revoked(db, payload, user.id) is True
    await pairing.revoke_device(redeemed.device_id, user=user, db=db)
    assert await event_api._check_device_not_revoked(db, payload, user.id) is False


@pytest.mark.asyncio
async def test_mobile_capabilities_lists_workspaces_agents_and_features(db, tmp_path):
    from crabagent.core.database import AgentProfile, AppSetting, Conversation
    from crabagent.serve.api import mobile_proxy

    user = await _user(db)
    ws = tmp_path / "proj"
    ws.mkdir()
    await pairing.save_link_config(db, pairing.LinkConfig(default_workspace=str(ws)))
    db.add(Conversation(session_id="s1", user_id=user.id, title="t", workspace=str(ws)))
    db.add(
        AgentProfile(
            user_id=user.id,
            name="coder",
            display_name="Coder",
            role="dev",
            goal="code",
            enabled=True,
            icon="💻",
        )
    )
    db.add(AgentProfile(user_id=user.id, name="disabled_one", display_name="Off", role="x", goal="x", enabled=False))
    db.add(AppSetting(key="searxng_url", value="http://localhost:8080"))
    await db.commit()

    caps = await mobile_proxy.get_mobile_capabilities(user=user, db=db)
    assert caps.default_workspace == str(ws)
    assert str(ws.resolve()) in caps.recent_workspaces
    names = [a.name for a in caps.agents]
    assert "main" in names and "coder" in names and "disabled_one" not in names
    assert caps.features.searxng is True


@pytest.mark.asyncio
async def test_mobile_capabilities_reports_acp_readiness_accurately(db, tmp_path):
    import json
    import stat

    from crabagent.core.acp.setup import launch_identity
    from crabagent.core.database import AgentProfile
    from crabagent.serve.api import mobile_proxy

    fake_bin = tmp_path / "fake-acp"
    fake_bin.write_text("#!/bin/sh\nexit 0\n")
    fake_bin.chmod(fake_bin.stat().st_mode | stat.S_IXUSR)

    cfg = {"command": str(fake_bin), "args": ["--acp"]}
    launch = launch_identity("antigravity", cfg)
    assert launch is not None
    _, identity = launch

    user = await _user(db)
    ws = tmp_path / "proj"
    ws.mkdir()
    await pairing.save_link_config(db, pairing.LinkConfig(default_workspace=str(ws)))
    db.add(
        AgentProfile(
            user_id=user.id,
            name="antigravity",
            display_name="Antigravity",
            role="ext",
            goal="code",
            enabled=True,
            icon="🛰️",
            runtime="acp",
            runtime_config=json.dumps(cfg),
            acp_check=f"ready:{identity}",
        )
    )
    db.add(
        AgentProfile(
            user_id=user.id,
            name="unchecked_acp",
            display_name="Unchecked",
            role="ext",
            goal="code",
            enabled=True,
            runtime="acp",
            runtime_config=json.dumps(cfg),
            acp_check="",
        )
    )
    await db.commit()

    caps = await mobile_proxy.get_mobile_capabilities(user=user, db=db)
    by_name = {a.name: a for a in caps.agents}
    assert by_name["antigravity"].availability == "ready"
    assert by_name["unchecked_acp"].availability == "unchecked"

    # Handoff also accepts the ready ACP agent and rejects the unchecked one.
    assert await handoff._resolve_agent(db, user, requested="antigravity") == "antigravity"
    with pytest.raises(HTTPException) as exc:
        await handoff._resolve_agent(db, user, requested="unchecked_acp")
    assert exc.value.status_code == 400


@pytest.mark.asyncio
async def test_memory_sync_upserts_pulls_remote_and_detects_conflicts(db):
    from crabagent.core.database import AgentMemory
    from crabagent.serve.api import memory as memory_api

    user = await _user(db)
    # Seed a desktop-side global memory
    db.add(
        AgentMemory(
            user_id=user.id,
            memory_type="user_profile",
            agent_name="main",
            category="preference",
            key="desktop_pref",
            content="桌面端偏好：代码用中文注释",
            scope="global",
            updated_at=datetime.datetime(2026, 12, 5, 10, 0, 0),
        )
    )
    await db.commit()

    # 1. Phone pushes a new shared memory and pulls desktop_pref
    resp1 = await memory_api.sync_memories(
        memory_api.MemorySyncRequest(
            since=None,
            upserts=[
                memory_api.MobileMemoryUpsert(
                    client_id="uuid-1", layer="profile", key="job", content="我是产品经理"
                )
            ],
        ),
        user=user,
        db=db,
    )
    assert "uuid-1" in resp1.synced_ids
    assert any(r.key == "desktop_pref" for r in resp1.remote_updates)
    assert resp1.conflicts == []

    # 2. Simulate desktop editing `job` after `since`, then phone pushing a conflicting edit
    row = (
        await db.execute(select(AgentMemory).where(AgentMemory.user_id == user.id, AgentMemory.key == "job"))
    ).scalar_one()
    row.content = "桌面修改：我是技术负责人"
    row.updated_at = datetime.datetime(2026, 12, 5, 11, 30, 0)
    await db.commit()

    resp2 = await memory_api.sync_memories(
        memory_api.MemorySyncRequest(
            since="2026-12-05T11:00:00Z",
            upserts=[
                memory_api.MobileMemoryUpsert(
                    client_id="uuid-1", layer="profile", key="job", content="手机修改：我是独立开发者"
                )
            ],
        ),
        user=user,
        db=db,
    )
    assert len(resp2.conflicts) == 1
    assert resp2.conflicts[0].desktop_content == "桌面修改：我是技术负责人"


@pytest.mark.asyncio
async def test_mobile_web_search_falls_back_to_ddgs_when_searxng_unavailable(db, monkeypatch):
    from crabagent.core.agent.tools import web as web_tools
    from crabagent.core.database import AppSetting
    from crabagent.serve.api import mobile_proxy

    user = await _user(db)
    db.add(AppSetting(key="searxng_url", value="http://localhost:8888"))
    await db.commit()

    async def broken_searxng(query, limit, searxng_url):
        raise RuntimeError("connection refused")

    async def fake_ddgs(query, limit):
        return [{"title": "DDGS Hit", "url": "https://example.com/ddgs", "snippet": "fallback ok"}]

    monkeypatch.setattr(web_tools, "_search_searxng", broken_searxng)
    monkeypatch.setattr(web_tools, "_search_duckduckgo", fake_ddgs)

    resp = await mobile_proxy.mobile_web_search(
        mobile_proxy.MobileWebSearchRequest(query="crabagent", limit=5),
        user=user,
        db=db,
    )
    assert len(resp.results) == 1
    assert resp.results[0].title == "DDGS Hit"
    assert resp.results[0].url == "https://example.com/ddgs"


@pytest.mark.asyncio
async def test_mobile_web_search_works_without_searxng_setting(db, monkeypatch):
    from crabagent.core.agent.tools import web as web_tools
    from crabagent.serve.api import mobile_proxy

    user = await _user(db)

    async def fake_ddgs(query, limit):
        return [{"title": "Direct DDGS", "url": "https://example.com/direct", "snippet": "ok"}]

    monkeypatch.setattr(web_tools, "_search_duckduckgo", fake_ddgs)

    resp = await mobile_proxy.mobile_web_search(
        mobile_proxy.MobileWebSearchRequest(query="hello", limit=3),
        user=user,
        db=db,
    )
    assert len(resp.results) == 1
    assert resp.results[0].title == "Direct DDGS"


@pytest.mark.asyncio
async def test_mobile_web_fetch_scrapes_public_url_and_blocks_private_hosts(db, monkeypatch):
    from crabagent.core.agent.tools import web as web_tools
    from crabagent.serve.api import mobile_proxy

    user = await _user(db)

    async def fake_scrape(url: str, max_length: int = 10000, selector=None) -> str:
        return f"# 上海天气\n{url}\n\n今天晴转多云，气温 12 到 19 度。"

    monkeypatch.setattr(web_tools, "web_scrape", fake_scrape)

    resp = await mobile_proxy.mobile_web_fetch(
        mobile_proxy.MobileWebFetchRequest(url="https://example.com/weather"),
        user=user,
    )
    assert resp.title == "上海天气"
    assert "晴转多云" in resp.text

    for bad_url in ("http://127.0.0.1:5210/api", "http://192.168.1.1/", "http://100.64.0.5/", "file:///etc/passwd"):
        with pytest.raises(HTTPException) as exc:
            await mobile_proxy.mobile_web_fetch(
                mobile_proxy.MobileWebFetchRequest(url=bad_url),
                user=user,
            )
        assert exc.value.status_code == 400


@pytest.mark.asyncio
async def test_files_upload_handles_duplicate_names_without_conflict(db, tmp_path, monkeypatch):
    import io
    from pathlib import Path

    from starlette.datastructures import UploadFile

    from crabagent.serve.api import files as files_api

    user = await _user(db)
    monkeypatch.setattr(files_api, "_get_uploads_dir", lambda _uid: tmp_path)

    r1 = await files_api.upload_file(file=UploadFile(filename="notes.pdf", file=io.BytesIO(b"v1")), user=user)
    r2 = await files_api.upload_file(file=UploadFile(filename="notes.pdf", file=io.BytesIO(b"v2")), user=user)
    r3 = await files_api.upload_file(file=UploadFile(filename="notes.pdf", file=io.BytesIO(b"v3")), user=user)

    paths = [Path(r["path"]) for r in (r1, r2, r3)]
    assert len(set(paths)) == 3
    assert [p.read_bytes() for p in paths] == [b"v1", b"v2", b"v3"]


def test_native_deep_links_include_desktop_host_and_session():
    from crabagent.core.push import desktop_deep_link

    native = PushConfig(deep_link_base="https://mac.tail.ts.net/", deep_link_target="native", native_scheme="crabagent")
    assert (
        request_deep_link(native, "req_1", session_id="sess_9", desktop_host="mac.tail.ts.net")
        == "crabagent://task?request=req_1&session=sess_9&desktop=mac.tail.ts.net"
    )
    assert (
        task_deep_link(native, "42", desktop_host="mac.tail.ts.net")
        == "crabagent://task?id=42&desktop=mac.tail.ts.net"
    )
    assert (
        desktop_deep_link(native, desktop_host="mac.tail.ts.net")
        == "crabagent://desktop?desktop=mac.tail.ts.net"
    )
    assert desktop_deep_link(native) == "crabagent://desktop"

    web = PushConfig(deep_link_base="https://mac.tail.ts.net/", deep_link_target="web")
    assert desktop_deep_link(web, desktop_host="mac.tail.ts.net") == "https://mac.tail.ts.net/#/m"
