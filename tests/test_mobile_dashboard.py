from types import SimpleNamespace
from unittest.mock import AsyncMock

from crabagent.core.database import Task, TaskRequest
from crabagent.serve.api.mobile_proxy import mobile_dashboard


async def test_dashboard_isolates_users_and_partial_errors(sessions, monkeypatch):
    from crabagent.core.task import request_service

    state = SimpleNamespace(active_agents={"s": {"user_id": 7, "status": "running"}, "other": {"user_id": 8}})
    request = SimpleNamespace(app=SimpleNamespace(state=state))
    async with sessions.begin() as db:
        for uid in (7, 8):
            db.add(Task(user_id=uid, title=str(uid)))
            db.add(TaskRequest(user_id=uid, request_key=str(uid)))
        db.add(Task(user_id=7, title="closed", status="done"))
    async with sessions() as db:
        data = await mobile_dashboard(request, SimpleNamespace(id=7), db)
        assert data["errors"] == []
        assert [r["request_key"] for r in data["requests"]] == ["7"]
        assert [r["session_id"] for r in data["running"]] == ["s"]
        assert [r["title"] for r in data["tasks"]] == ["7"]
        monkeypatch.setattr(request_service, "list_pending_requests", AsyncMock(side_effect=RuntimeError()))
        partial = await mobile_dashboard(request, SimpleNamespace(id=7), db)
        assert partial["errors"] == ["requests"] and "requests" not in partial
        assert partial["running"] and partial["tasks"] == data["tasks"]


async def test_dashboard_optional_all_tasks_sessions_and_curtain(sessions, monkeypatch):
    from crabagent.core.database import Conversation

    monkeypatch.delenv("CRAB_COLLAB_BROWSER_PORT", raising=False)
    monkeypatch.delenv("CRAB_COLLAB_BROWSER_TOKEN", raising=False)

    state = SimpleNamespace(active_agents={"s1": {"user_id": 77, "status": "running", "model": "glm-5"}})
    request = SimpleNamespace(app=SimpleNamespace(state=state))
    async with sessions.begin() as db:
        db.add(Task(user_id=77, title="open-task", status="in_progress"))
        db.add(Task(user_id=77, title="done-task", status="done"))
        db.add(Conversation(user_id=77, session_id="s1", title="桌面会话 1", workspace="/tmp"))
    async with sessions() as db:
        full = await mobile_dashboard(
            request,
            SimpleNamespace(id=77),
            db,
            task_status="all",
            include_sessions=True,
            include_curtain=True,
        )
        assert full["errors"] == []
        assert {t["title"] for t in full["tasks"]} == {"open-task", "done-task"}
        assert [s["session_id"] for s in full["sessions"]] == ["s1"]
        assert full["curtain"]["active"] is False
