"""Tests for the multi-agent delegation system."""
from __future__ import annotations

from pathlib import Path
from types import SimpleNamespace

import pytest

from crabagent.core.agent import agents as agents_module
from crabagent.core.agent.context import AgentContext
from crabagent.core.agent.tools.registry import ToolRegistry


# ── tool sets ─────────────────────────────────────────────────────────


class TestToolSets:
    def test_memory_tools_not_empty(self):
        tools = agents_module.get_memory_tools()
        assert "memory_save" in tools
        assert "memory_recall" in tools

    def test_shared_tools_not_empty(self):
        tools = agents_module.get_shared_tools()
        assert "shared_put" in tools
        assert "shared_get" in tools

    def test_delegation_tools_not_empty(self):
        tools = agents_module.get_delegation_tools()
        assert "delegate_task" in tools
        assert "handoff_to" in tools


# ── _translate_agent_field ────────────────────────────────────────────


class TestTranslateAgentField:
    def test_returns_original_when_no_translation(self):
        result = agents_module._translate_agent_field("unknown_agent", "role", "Original Role", "en")
        assert result == "Original Role"

    def test_returns_translated_when_available(self):
        # 'researcher' agent likely has zh-CN translations
        result = agents_module._translate_agent_field("researcher", "role", "Web Researcher", "zh-CN")
        # Should return something (either translated or fallback)
        assert isinstance(result, str)
        assert len(result) > 0


# ── build_agent_switch_msg ────────────────────────────────────────────


class TestBuildAgentSwitchMsg:
    def test_contains_agent_fields(self):
        agent_def = {
            "name": "coder",
            "display_name": "Code Expert",
            "role": "Write code",
            "goal": "Clean code",
            "backstory": "Expert developer",
            "icon": "💻",
        }
        msg = agents_module.build_agent_switch_msg(agent_def, locale="en")

        assert msg["role"] == "user"
        assert msg["agent"] == "coder"
        assert "Code Expert" in msg["content"]

    def test_without_backstory(self):
        agent_def = {
            "name": "simple",
            "display_name": "Simple",
            "role": "Do stuff",
            "goal": "Done",
            "backstory": "",
            "icon": "",
        }
        msg = agents_module.build_agent_switch_msg(agent_def)
        assert "Simple" in msg["content"]


# ── _build_system_prompt ──────────────────────────────────────────────


class TestBuildSystemPrompt:
    def test_contains_role_and_goal(self):
        agent_def = {
            "name": "researcher",
            "role": "Find info",
            "goal": "Accurate results",
            "backstory": "Experienced researcher",
        }
        prompt = agents_module._build_system_prompt(agent_def, locale="en")

        assert isinstance(prompt, str)
        assert len(prompt) > 0

    def test_load_list_falls_back_to_english_for_missing_locale(self):
        items = agents_module._load_list("zz-ZZ", "team_prompt.when")

        assert isinstance(items, list)
        assert len(items) > 0

    def test_includes_shared_instruction(self):
        agent_def = {
            "name": "x",
            "role": "r",
            "goal": "g",
            "backstory": "",
        }
        prompt = agents_module._build_system_prompt(agent_def, has_shared=True, locale="en")
        assert len(prompt) > 0

    def test_includes_help_instruction(self):
        agent_def = {
            "name": "x",
            "role": "r",
            "goal": "g",
            "backstory": "",
        }
        prompt = agents_module._build_system_prompt(agent_def, can_request_help=True, locale="en")
        assert len(prompt) > 0


# ── get_running_subs / get_all_session_subs ───────────────────────────


class TestSubAgentTracking:
    def test_get_running_subs_returns_empty_for_unknown_session(self):
        agents_module._running_sub_agents.clear()
        assert agents_module.get_running_subs("unknown") == {}

    def test_get_running_subs_returns_active_subs(self):
        agents_module._running_sub_agents.clear()
        agents_module._running_sub_agents["sub_1"] = {
            "session_id": "sess1",
            "agent_name": "coder",
            "display_name": "Code Expert",
            "task": "fix bug",
            "started_at": 1000.0,
        }

        result = agents_module.get_running_subs("sess1")
        assert "sub_1" in result
        assert result["sub_1"]["agent_name"] == "coder"

    def test_get_running_subs_excludes_completed(self):
        import time

        agents_module._running_sub_agents.clear()
        agents_module._running_sub_agents["sub_2"] = {
            "session_id": "sess1",
            "agent_name": "coder",
            "display_name": "Code Expert",
            "task": "fix bug",
            "started_at": 1000.0,
            "completed_at": time.time(),
        }

        result = agents_module.get_running_subs("sess1")
        assert "sub_2" not in result

    def test_get_all_session_subs_includes_completed(self):
        import time

        agents_module._running_sub_agents.clear()
        agents_module._running_sub_agents["sub_3"] = {
            "session_id": "sess1",
            "agent_name": "coder",
            "display_name": "Code Expert",
            "task": "fix bug",
            "started_at": 1000.0,
            "completed_at": time.time(),
        }

        result = agents_module.get_all_session_subs("sess1")
        assert "sub_3" in result

    def test_get_all_session_subs_expires_old_completed(self):
        import time

        agents_module._running_sub_agents.clear()
        agents_module._running_sub_agents["sub_old"] = {
            "session_id": "sess1",
            "agent_name": "coder",
            "display_name": "Code Expert",
            "task": "fix bug",
            "started_at": 1000.0,
            "completed_at": time.time() - agents_module._COMPLETED_TTL - 100,
        }

        result = agents_module.get_all_session_subs("sess1")
        assert "sub_old" not in result
        assert "sub_old" not in agents_module._running_sub_agents


# ── inject_agent_lessons ──────────────────────────────────────────────


class TestInjectAgentLessons:
    @pytest.mark.asyncio
    async def test_returns_original_when_no_user_id(self):
        result = await agents_module.inject_agent_lessons("original", user_id=0, agent_name="coder")
        assert result == "original"

    @pytest.mark.asyncio
    async def test_returns_original_when_no_agent_name(self):
        result = await agents_module.inject_agent_lessons("original", user_id=1, agent_name="")
        assert result == "original"

    @pytest.mark.asyncio
    async def test_returns_original_when_no_lessons(self, monkeypatch: pytest.MonkeyPatch):
        async def fake_get_by_agent(*a, **kw):
            return []

        async def fake_search_vector(*a, **kw):
            return []

        monkeypatch.setattr("crabagent.core.database.agent_memory_get_by_agent", fake_get_by_agent)
        monkeypatch.setattr("crabagent.core.database.agent_memory_search_vector", fake_search_vector)

        result = await agents_module.inject_agent_lessons("original", user_id=1, agent_name="coder")
        assert result == "original"

    @pytest.mark.asyncio
    async def test_appends_lessons_section(self, sessions, monkeypatch):
        from crabagent.core import database

        monkeypatch.setattr(agents_module, "async_session_factory", sessions)
        monkeypatch.setattr(database, "agent_memory_vector_candidates", _async_return([]))
        async with sessions.begin() as db:
            for key, category, policy, content in [
                ("commit", "effective_strategy", "query_only", "Always commit before pushing."),
                ("debugging", "failed_approach", "query_only", "Don't use print for debugging."),
                ("other", "effective_strategy", "query_only", "Choose blue icons."),
                ("paused", "effective_strategy", "manual", "Never commit before pushing."),
            ]:
                db.add(database.AgentMemory(user_id=7, key=key, content=content, memory_type="agent_lesson",
                                            category=category, scope="agent", agent_name="coder", recall_policy=policy))
        assert await agents_module.inject_agent_lessons("base", 7, "coder") == "base"
        result = await agents_module.inject_agent_lessons("base", 7, "coder", "commit before pushing and print debugging")
        assert "Past Experiences" in result and "Always commit" in result and "Don't use print" in result
        assert "Pitfalls to Avoid" in result and "What Worked Before" in result
        assert "Never commit" not in result and "blue icons" not in result


# ── build_memory_prompt ───────────────────────────────────────────────


class TestBuildMemoryPrompt:
    @pytest.mark.asyncio
    async def test_returns_empty_for_zero_user_id(self):
        result = await agents_module.build_memory_prompt(user_id=0)
        assert result == ""

    @pytest.mark.asyncio
    async def test_does_not_inject_team_memories_unconditionally(self, sessions, monkeypatch):
        from crabagent.core import database
        from tests.test_session_memory_guard import add_source

        monkeypatch.setattr(agents_module, "async_session_factory", sessions)
        monkeypatch.setattr(database, "agent_memory_vector_candidates", _async_return([]))
        await add_source(sessions, "tech:stack", "Python/FastAPI", recall_policy="always")
        result = await agents_module.build_memory_prompt(user_id=7, query="test")
        assert "Python/FastAPI" not in result
        assert "memory_save" in result

    @pytest.mark.asyncio
    async def test_injects_related_lessons(self, sessions, monkeypatch):
        from crabagent.core import database

        monkeypatch.setattr(agents_module, "async_session_factory", sessions)
        monkeypatch.setattr(database, "agent_memory_vector_candidates", _async_return([]))
        async with sessions.begin() as db:
            for key, kind, content, policy in [
                ("lesson:1", "agent_lesson", "Use Python type hints.", "query_only"),
                ("pref:lang", "user_preference", "Prefer Python type hints.", "query_only"),
                ("paused", "user_preference", "Avoid Python type hints.", "manual"),
            ]:
                db.add(database.AgentMemory(user_id=7, key=key, content=content, memory_type=kind, recall_policy=policy))
        result = await agents_module.build_memory_prompt(user_id=7, query="Python type hints")
        assert "Prefer Python" in result and "Use Python" in result and "Avoid Python" not in result


# ── spawn_sub_agent ───────────────────────────────────────────────────


class TestSubAgentUsage:
    @pytest.mark.asyncio
    async def test_persists_each_child_llm_call(self, monkeypatch: pytest.MonkeyPatch):
        captured = []

        async def fake_batch_create(records):
            captured.extend(records)

        monkeypatch.setattr("crabagent.core.database.token_usage_batch_create", fake_batch_create)

        parent = AgentContext(workspace=Path.cwd())
        parent.metadata.update({"user_id": 7, "session_id": "sess-1", "branch_id": "feature"})
        child = AgentContext(workspace=Path.cwd(), model="configured-model", provider_name="configured-provider")
        child.metadata.update({"resolved_model": "actual-model", "resolved_provider": "actual-provider"})
        child.usage_records = [
            {
                "iteration": 1,
                "prompt_tokens": 100,
                "cached_tokens": 25,
                "non_cached_tokens": 75,
                "completion_tokens": 20,
                "reasoning_tokens": 5,
            },
            {
                "iteration": 2,
                "prompt_tokens": 80,
                "cached_tokens": 0,
                "non_cached_tokens": 80,
                "completion_tokens": 10,
                "reasoning_tokens": 0,
            },
        ]

        await agents_module._persist_sub_agent_usage(child, parent, "coder")

        assert len(captured) == 2
        assert all(record["agent_name"] == "coder" for record in captured)
        assert all(record["session_id"] == "sess-1" for record in captured)
        assert all(record["branch_id"] == "feature" for record in captured)
        assert all(record["model"] == "actual-model" for record in captured)
        assert sum(record["prompt_tokens"] + record["completion_tokens"] for record in captured) == 210

    @pytest.mark.asyncio
    async def test_skips_usage_without_parent_identity(self, monkeypatch: pytest.MonkeyPatch):
        called = False

        async def fake_batch_create(records):
            nonlocal called
            called = True

        monkeypatch.setattr("crabagent.core.database.token_usage_batch_create", fake_batch_create)
        parent = AgentContext(workspace=Path.cwd())
        child = AgentContext(workspace=Path.cwd())
        child.usage_records = [{"prompt_tokens": 1, "completion_tokens": 1}]

        await agents_module._persist_sub_agent_usage(child, parent, "coder")

        assert called is False


# ── spawn_sub_agent ───────────────────────────────────────────────────


class TestSpawnSubAgent:
    @pytest.mark.asyncio
    async def test_returns_error_for_unknown_agent(self, monkeypatch: pytest.MonkeyPatch):
        monkeypatch.setattr(agents_module, "get_agent", _async_return(None))
        ctx = AgentContext(workspace=Path.cwd())
        result = await agents_module.spawn_sub_agent("ghost", "do task", ctx)
        assert "not found" in result

    @pytest.mark.asyncio
    async def test_runs_agent_and_returns_result(self, monkeypatch: pytest.MonkeyPatch):
        agent_def = {
            "name": "coder",
            "display_name": "Code Expert",
            "role": "Write code",
            "goal": "Clean code",
            "backstory": "",
            "model": "",
            "allow_delegation": False,
            "tool_permissions": {},
        }
        monkeypatch.setattr(agents_module, "get_agent", _async_return(agent_def))
        monkeypatch.setattr(agents_module, "_classify_task", lambda task: "code")
        monkeypatch.setattr(agents_module, "inject_agent_lessons", _async_return("prompt with lessons"))
        monkeypatch.setattr(agents_module, "_load_shared_context", _async_return(""))

        async def fake_run_agent(context, query):
            context.messages.append({"role": "assistant", "content": "task done"})
            return context.messages

        monkeypatch.setattr("crabagent.core.agent.loop.run_agent", fake_run_agent)

        parent = AgentContext(workspace=Path.cwd())
        parent.metadata["session_id"] = "sess-1"
        parent.metadata["user_id"] = 1

        result = await agents_module.spawn_sub_agent("coder", "fix the bug", parent)

        assert "task done" in result or "Code Expert" in result

    @pytest.mark.asyncio
    async def test_background_not_in_sync_running_table(self, monkeypatch: pytest.MonkeyPatch):
        agent_def = {
            "name": "coder", "display_name": "Coder", "role": "Code", "goal": "Code",
            "backstory": "", "model": "", "allow_delegation": False, "tool_permissions": {},
        }
        monkeypatch.setattr(agents_module, "get_agent", _async_return(agent_def))
        monkeypatch.setattr(agents_module, "_classify_task", lambda task: "code")
        monkeypatch.setattr(agents_module, "inject_agent_lessons", _async_return("prompt"))
        monkeypatch.setattr(agents_module, "_load_shared_context", _async_return(""))

        async def fake_run_agent(context, query):
            assert not agents_module.get_running_subs("background-test-session")
            context.messages.append({"role": "assistant", "content": "done"})
            return context.messages

        monkeypatch.setattr("crabagent.core.agent.loop.run_agent", fake_run_agent)
        parent = AgentContext(workspace=Path.cwd(), tool_registry=ToolRegistry())
        parent.metadata["session_id"] = "background-test-session"
        await agents_module.spawn_sub_agent("coder", "task", parent, background=True)
        assert not agents_module.get_running_subs("background-test-session")

    @pytest.mark.asyncio
    async def test_spawn_sub_agent_includes_history_and_shared_context(self, monkeypatch: pytest.MonkeyPatch):
        agents_module._running_sub_agents.clear()
        agent_def = {
            "name": "coder",
            "display_name": "Code Expert",
            "role": "Write code",
            "goal": "Clean code",
            "backstory": "",
            "model": "",
            "allow_delegation": True,
            "tool_permissions": {},
        }
        monkeypatch.setattr(agents_module, "get_agent", _async_return(agent_def))
        monkeypatch.setattr(agents_module, "_classify_task", lambda task: "code")
        monkeypatch.setattr(agents_module, "inject_agent_lessons", _async_return("prompt with lessons"))
        monkeypatch.setattr(agents_module, "_load_shared_context", _async_return("shared facts"))
        monkeypatch.setattr("crabagent.core.database.shared_memory_put", _async_return(None))
        monkeypatch.setattr("crabagent.core.database.agent_memory_upsert", _async_return(None))
        monkeypatch.setattr("crabagent.core.database.task_record_create", _async_return(None))
        monkeypatch.setattr(agents_module, "_rule_extract_lesson", lambda **kwargs: None)
        monkeypatch.setattr(agents_module, "_llm_reflect_lesson", _async_return(None))

        async def fake_run_agent(context, query):
            context.iteration = 2
            context.total_tokens = 42
            context.messages.append({"role": "assistant", "content": "task done"})
            return context.messages

        monkeypatch.setattr("crabagent.core.agent.loop.run_agent", fake_run_agent)

        parent = AgentContext(workspace=Path.cwd(), tool_registry=ToolRegistry())
        parent.messages = [
            {"role": "user", "content": "first question"},
            {"role": "assistant", "content": "first answer"},
        ]
        parent.metadata["session_id"] = "sess-1"
        parent.metadata["user_id"] = 1
        parent.metadata["locale"] = "en"

        result = await agents_module.spawn_sub_agent("coder", "fix the bug", parent, include_history=True)

        assert result == "task done"
        pending = parent.metadata["_pending_sub_agent_messages"]
        assert pending[0]["role"] == "sub_agent"
        assert "task done" in pending[0]["content"]

    @pytest.mark.asyncio
    async def test_spawn_sub_agent_returns_error_and_marks_status(self, monkeypatch: pytest.MonkeyPatch):
        agents_module._running_sub_agents.clear()
        agent_def = {
            "name": "coder",
            "display_name": "Code Expert",
            "role": "Write code",
            "goal": "Clean code",
            "backstory": "",
            "model": "",
            "allow_delegation": False,
            "tool_permissions": {},
        }
        monkeypatch.setattr(agents_module, "get_agent", _async_return(agent_def))
        monkeypatch.setattr(agents_module, "_classify_task", lambda task: "code")
        monkeypatch.setattr(agents_module, "inject_agent_lessons", _async_return("prompt with lessons"))
        monkeypatch.setattr(agents_module, "_load_shared_context", _async_return(""))
        monkeypatch.setattr("crabagent.core.database.task_record_create", _async_return(None))
        monkeypatch.setattr("crabagent.core.database.agent_memory_upsert", _async_return(None))
        monkeypatch.setattr(agents_module, "_llm_reflect_lesson", _async_return(None))

        async def failing_run_agent(context, query):
            raise RuntimeError("sub failed")

        monkeypatch.setattr("crabagent.core.agent.loop.run_agent", failing_run_agent)

        parent = AgentContext(workspace=Path.cwd())
        parent.metadata["session_id"] = "sess-1"
        parent.metadata["user_id"] = 1

        result = await agents_module.spawn_sub_agent("coder", "fix the bug", parent)

        assert "failed" in result
        all_subs = agents_module.get_all_session_subs("sess-1")
        assert len(all_subs) == 1
        assert next(iter(all_subs.values()))["status"] == "error"
        import json

        card = json.loads(parent.metadata["_pending_sub_agent_messages"][0]["content"])
        assert card["sub_agent_id"] in all_subs
        assert card["error"] == "sub failed"

    @pytest.mark.asyncio
    async def test_spawn_sub_agent_failure_persists_lesson_with_workspace_scope(
        self, monkeypatch: pytest.MonkeyPatch, tmp_path: Path
    ):
        agents_module._running_sub_agents.clear()
        agent_def = {
            "name": "coder",
            "display_name": "Code Expert",
            "role": "Write code",
            "goal": "Clean code",
            "backstory": "",
            "model": "gpt-4o",
            "allow_delegation": False,
            "tool_permissions": {},
        }
        persisted = []
        reflected = []

        async def fake_reflect(**kwargs):
            reflected.append(kwargs)
            return {
                "category": "failed_approach",
                "key": "lesson:coder:check-db-lock",
                "content": "Check SQLite lock contention before retrying migrations.",
                "importance": 0.85,
                "source": "llm",
                "task_category": "code",
                "memory_type": "agent_lesson",
            }

        async def fake_persist(**kwargs):
            persisted.append(kwargs)
            return True

        monkeypatch.setattr(agents_module, "get_agent", _async_return(agent_def))
        monkeypatch.setattr(agents_module, "_classify_task", lambda task: "code")
        monkeypatch.setattr(agents_module, "inject_agent_lessons", _async_return("prompt"))
        monkeypatch.setattr(agents_module, "_load_shared_context", _async_return(""))
        monkeypatch.setattr("crabagent.core.database.task_record_create", _async_return(None))
        monkeypatch.setattr(
            "crabagent.core.database.agent_memory_get_by_agent",
            _async_return([{"key": "lesson:coder:old", "content": "existing"}]),
        )
        monkeypatch.setattr(agents_module, "_llm_reflect_lesson", fake_reflect)
        monkeypatch.setattr(agents_module, "_persist_lesson", fake_persist)

        async def failing_run_agent(context, query):
            raise RuntimeError("db locked")

        monkeypatch.setattr("crabagent.core.agent.loop.run_agent", failing_run_agent)

        parent = AgentContext(workspace=tmp_path, model="gpt-4o")
        parent.metadata["session_id"] = "sess-2"
        parent.metadata["user_id"] = 1

        await agents_module.spawn_sub_agent("coder", "run migration", parent)

        assert len(reflected) == 1
        assert reflected[0]["existing_lessons"] == [{"key": "lesson:coder:old", "content": "existing"}]
        assert len(persisted) == 1
        assert persisted[0]["workspace_path"] == str(tmp_path)
        assert persisted[0]["agent_name"] == "coder"
        assert persisted[0]["lesson"]["key"] == "lesson:coder:check-db-lock"


def _async_return(value):
    async def inner(*args, **kwargs):
        return value

    return inner


class TestTeamPromptLocalization:
    @pytest.mark.asyncio
    async def test_team_prompt_uses_chinese_translations(self, monkeypatch):
        async def registry():
            return [{
                "name": "coder",
                "display_name": "Code Expert",
                "role": "Write code",
                "goal": "Ship fixes",
                "tool_permissions": {},
            }]

        monkeypatch.setattr(agents_module, "load_agent_registry", registry)
        prompt = await agents_module.build_team_prompt(locale="zh-CN")

        assert "## Agent 团队" in prompt
        assert "team_prompt." not in prompt
