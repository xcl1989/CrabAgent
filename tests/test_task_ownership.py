"""Turn ownership regressions: exercise the real task store with isolated SQLite."""

from types import SimpleNamespace

import pytest
from sqlalchemy import select

from crabagent.core import database as m
from crabagent.core.agent.run_recorder import RunRecorder
from crabagent.core.agent.tools.registry import ToolRegistry
from crabagent.core.event import AgentEvent, EventBus
from crabagent.core.event import EventType as E
from crabagent.core.task import service, store, tools
from crabagent.core.task.artifact_service import register_artifact_from_tool


@pytest.fixture
async def db(sessions, monkeypatch):
    monkeypatch.setattr(m, "async_session_factory", sessions)
    monkeypatch.setattr(service, "broadcast_task_event", lambda *_: None)
    async with sessions() as session:
        yield session


async def add(db, name="A", source="agent", workspace=""):
    return (
        await store.add_task(
            db, 7, name, source=source, source_session="s", owner_type="agent", owner_name="main", workspace=workspace
        )
    )["id"]


async def send(linker, kind, **data):
    await linker.handle_event(AgentEvent(type=kind, data=data))


async def finish(linker, text="这里是进度"):
    await send(linker, E.TEXT_DONE, text=text)
    await send(linker, E.AGENT_END)


@pytest.mark.parametrize("count", [1, 2])
async def test_progress_does_not_touch_open_tasks(db, count):
    ids = [await add(db) for _ in range(count)]
    linker = service.TaskLifecycleLinker(7, "s")
    await send(linker, E.AGENT_START, query="查看进度")
    await finish(linker)
    assert not (await db.scalars(select(m.AgentRun))).all()
    for tid in ids:
        assert (await store.get_task(db, tid, 7))["status"] == "pending"


async def test_only_explicit_task_receives_file_and_summary(db, tmp_path):
    a, b = await add(db), await add(db, "B")
    linker = service.TaskLifecycleLinker(7, "s")
    rec = RunRecorder(7, "s")
    rec._main_run_id = 99999

    async def emit(kind, **data):
        ev = AgentEvent(type=kind, data=data)
        if kind in (E.TOOL_CALL, E.TOOL_RESULT):
            await rec._handle(ev)
        await linker.handle_event(ev, rec.link_task_run, rec.unlink_task_run)

    await emit(E.AGENT_START)
    for _ in range(2):
        await emit(E.TASK_UPDATED, task_id=a, status="in_progress")
    path = tmp_path / "a.md"
    path.write_text("A")
    await emit(E.TOOL_CALL, name="write", id="1", arguments={"file_path": str(path)})
    await emit(E.TOOL_RESULT, name="write", id="1", result="ok")
    await emit(E.TEXT_DONE, text="A 已交付")
    await emit(E.AGENT_END)
    for cls in (m.AgentRun, m.TaskArtifact, m.TaskCheck, m.TaskEventLog):
        assert list(await db.scalars(select(cls.task_id))) == [a]
    assert (await store.get_task(db, a, 7))["verification_status"] == "passed"
    assert (await store.get_task(db, b, 7))["status"] == "pending"


async def test_duplicate_start_and_late_callbacks(db, tmp_path):
    a = await add(db)
    _, old = await service.start_agent_run(db, a, 7)
    with pytest.raises(ValueError):
        await service.start_agent_run(db, a, 7)
    await service.cancel_task(db, a, 7)
    _, new = await service.start_agent_run(db, a, 7)
    await service.finish_agent_run(db, old, 7, "completed", result_summary="late")
    assert not await register_artifact_from_tool(old, "write", {"file_path": str(tmp_path / "late")}, "ok")
    t = await store.get_task(db, a, 7)
    assert t["active_run_id"] == new and not t["result_summary"]
    assert (await db.get(m.AgentRun, old)).status == "cancelled"


@pytest.mark.parametrize("source", ["mobile", "link"])
async def test_prebound_handoff_only(db, tmp_path, source):
    from crabagent.serve.api.prompt import PromptRequest

    a = await add(db, source=source, workspace=str(tmp_path))
    b = await add(db, "B")
    _, rid = await service.start_agent_run(db, a, 7, session_id="s")
    assert PromptRequest.model_validate({"message": "x", "_handoff_run": [a, rid]})._handoff_run is None
    for user, sid, ws, task in [
        (8, "s", str(tmp_path), a),
        (7, "bad", str(tmp_path), a),
        (7, "s", "bad", a),
        (7, "s", str(tmp_path), b),
    ]:
        with pytest.raises(ValueError):
            await service.TaskLifecycleLinker(user, sid, workspace=ws).attach_handoff(db, task, rid)
    linker = service.TaskLifecycleLinker(7, "s", workspace=str(tmp_path))
    await linker.attach_handoff(db, a, rid)
    await send(linker, E.AGENT_START)
    await send(linker, E.TASK_CREATED, task_id=b)
    assert linker.run_ids == [rid]
    await finish(linker, "交接完成")
    assert (await store.get_task(db, a, 7))["result_summary"] == "交接完成"
    assert (await store.get_task(db, b, 7))["status"] == "pending"
    assert len(await service.list_task_runs(db, a, 7)) == 1


async def test_registry_scope_goal_and_registration_only(db, tmp_path):
    goal = m.Goal(user_id=7, session_id="s", objective="交付 A")
    db.add(goal)
    await db.commit()
    registry = ToolRegistry()
    tools.register_task_tools(registry)
    link = service.TaskLifecycleLinker(7, "s", workspace=str(tmp_path))
    bus = EventBus()
    bus.subscribe(link.handle_event)
    ctx = SimpleNamespace(
        workspace=tmp_path,
        event_bus=bus,
        metadata={"user_id": 7, "session_id": "s", "goal_id": goal.id, "_task_binding": link},
    )
    create = registry.get("task_add").handler
    await create(title="未来事项", execute_now=False, context=ctx)
    assert not link.run_ids
    await create(title="现在工作", context=ctx)
    task = await store.get_task(db, link.task_id, 7)
    assert task["workspace"] == str(tmp_path) and task["goal_id"] == goal.id
    assert task["active_run_id"] == link.run_ids[0]
    ctx.metadata["goal_id"] = goal.id + 1
    await create(title="其他", execute_now=False, context=ctx)
    await finish(link, "完成")
    rows = (await db.scalars(select(m.Task).order_by(m.Task.id))).all()
    assert [r.status for r in rows] == ["pending", "done", "pending"]
    assert rows[-1].goal_id is None


async def test_snapshot_and_call_attribution(db, tmp_path):
    from crabagent.core.molt.snapshot import take_snapshot
    from crabagent.core.task.run_recovery import list_run_molts

    a = await add(db)
    b = await add(db, "B")
    link = service.TaskLifecycleLinker(7, "s")
    rec = RunRecorder(7, "s")
    rec._main_run_id = 9999
    f = tmp_path / "a"
    f.write_text("before")

    async def event(kind, key, path):
        await rec._handle(
            AgentEvent(
                type=kind, data={"name": "write", "id": key, "arguments": {"file_path": str(path)}, "result": "ok"}
            )
        )

    await event(E.TOOL_CALL, "before", tmp_path / "not_mine")
    await link.handle_event(
        AgentEvent(type=E.TASK_UPDATED, data={"task_id": a, "status": "in_progress"}), rec.link_task_run
    )
    _, other = await service.start_agent_run(db, b, 7, session_id="s")
    ctx = SimpleNamespace(workspace=tmp_path, metadata={"user_id": 7, "session_id": "s", "_task_binding": link})
    snap = await take_snapshot(ctx, ["a"])
    assert (await list_run_molts(db, link.run_ids[0]))[0]["molt_id"] == snap["molt_id"]
    assert not await list_run_molts(db, other)
    await event(E.TOOL_CALL, "after", f)
    await event(E.TOOL_RESULT, "before", None)
    assert not (await db.scalars(select(m.TaskArtifact))).all()
    await event(E.TOOL_RESULT, "after", None)
    assert list(await db.scalars(select(m.TaskArtifact.path))) == [str(f)]


async def test_concurrent_claim(sessions):
    import asyncio

    async with sessions() as db:
        a = await add(db)

    async def start():
        async with sessions() as db:
            try:
                return (await service.start_agent_run(db, a, 7))[1]
            except ValueError:
                return None

    results = await asyncio.gather(start(), start())
    assert results.count(None) == 1
    async with sessions() as db:
        t = await store.get_task(db, a, 7)
        assert [t["active_run_id"]] == list(await db.scalars(select(m.AgentRun.id)))


async def test_revision_does_not_inherit_old_artifact_or_summary(db, tmp_path):
    a = await add(db)
    f = tmp_path / "v1"
    f.write_text("v1")
    _, old = await service.start_agent_run(db, a, 7)
    await register_artifact_from_tool(old, "write", {"file_path": str(f)}, "ok")
    await service.finish_agent_run(db, old, 7, "completed", result_summary="v1")
    _, new = await service.start_agent_run(db, a, 7)
    result = await service.finish_agent_run(db, new, 7, "completed")
    assert result["status"] == "failed" and result["verification_status"] == "unverified"
    assert (await db.get(m.AgentRun, old)).result_summary == "v1"
    assert list(await db.scalars(select(m.TaskCheck.run_id))) == [old]


@pytest.mark.parametrize("status", ["waiting_user", "cancelled", "partial", "failed"])
async def test_explicit_status_wins_over_final_text(db, status):
    a = await add(db)
    linker = service.TaskLifecycleLinker(7, "s")
    await send(linker, E.TASK_UPDATED, task_id=a, status="in_progress")
    await store.update_task(db, a, 7, status=status)
    await finish(linker)
    t = await store.get_task(db, a, 7)
    assert t["status"] == status and not t["active_run_id"]


async def test_detached_running_run_cannot_modify_new_owner(db, tmp_path):
    a = await add(db)
    _, old = await service.start_agent_run(db, a, 7)
    row = await db.get(m.Task, a)
    row.active_run_id = None
    await db.commit()
    _, new = await service.start_agent_run(db, a, 7)
    assert not await register_artifact_from_tool(old, "write", {"file_path": str(tmp_path / "old")}, "ok")
    await service.finish_agent_run(db, old, 7, "failed", error="superseded")
    t = await store.get_task(db, a, 7)
    assert t["active_run_id"] == new and not t["warning_summary"]
    assert not (await db.scalars(select(m.TaskEventLog))).all()


async def test_no_task_adoption_on_failure(db):
    a = await add(db)
    linker = service.TaskLifecycleLinker(7, "s")
    await send(linker, E.AGENT_START)
    await send(linker, E.AGENT_ERROR, error="offline")
    assert (await store.get_task(db, a, 7))["status"] == "pending"


async def test_parallel_task_tools_only_one_owner(db, tmp_path):
    import asyncio

    registry = ToolRegistry()
    tools.register_task_tools(registry)
    link = service.TaskLifecycleLinker(7, "s", workspace=str(tmp_path))
    bus = EventBus()
    bus.subscribe(link.handle_event)
    ctx = SimpleNamespace(
        workspace=tmp_path, event_bus=bus, metadata={"user_id": 7, "session_id": "s", "_task_binding": link}
    )
    create = registry.get("task_add").handler
    await asyncio.gather(create(title="one", context=ctx), create(title="two", context=ctx))
    assert list(await db.scalars(select(m.Task.id))) == [link.task_id]
    assert list(await db.scalars(select(m.AgentRun.id))) == link.run_ids
    await registry.get("task_done").handler(id=link.task_id, context=ctx)
    assert (await store.get_task(db, link.task_id, 7))["status"] == "in_progress"
    await finish(link, "交付成功")
    assert (await store.get_task(db, link.task_id, 7))["status"] == "done"
