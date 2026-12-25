from __future__ import annotations

from types import SimpleNamespace

import pytest

from crabagent.core.agent import reflect


class TestReflectHelpers:
    def test_classify_task_returns_general_for_unknown_text(self):
        assert reflect.classify_task("just chatting about weather") == "general"

    def test_rule_extract_lesson_returns_none_when_iterations_low(self):
        assert reflect.rule_extract_lesson("coder", 1, 10, "task", "result") is None

    def test_extract_response_text_prefers_message_content(self):
        response = SimpleNamespace(
            choices=[SimpleNamespace(message=SimpleNamespace(content="answer", reasoning_content="thinking"))]
        )

        assert reflect._extract_response_text(response) == "answer"

    def test_extract_response_text_rejects_reasoning_only(self):
        response = SimpleNamespace(
            choices=[
                SimpleNamespace(message=SimpleNamespace(content="", reasoning_content="hidden response final answer"))
            ]
        )

        assert reflect._extract_response_text(response) == ""

    def test_is_generic_praise_detects_known_phrases(self):
        assert reflect._is_generic_praise("Successfully completed the task in time") is True
        assert reflect._is_generic_praise("Use smaller commits before refactors") is False


class TestLLMReflectLesson:
    @pytest.mark.asyncio
    async def test_returns_none_when_no_provider(self, monkeypatch: pytest.MonkeyPatch):
        monkeypatch.setattr(reflect, "_resolve_provider_and_params", _async_return((None, None)))

        result = await reflect.llm_reflect_lesson(
            agent_name="coder",
            task="fix bug",
            result="done",
            task_category="code",
            stats={"iterations": 2, "tokens": 10, "elapsed": 1.2},
            model="gpt-4o",
        )

        assert result is None

    @pytest.mark.asyncio
    async def test_parses_insight_and_uses_failed_approach_for_errors(self, monkeypatch: pytest.MonkeyPatch):
        monkeypatch.setattr(reflect, "_resolve_provider_and_params", _async_return((SimpleNamespace(provider_type="openai"), {"api_key": "k"})))

        async def fake_acompletion(**kwargs):
            return SimpleNamespace(
                choices=[
                    SimpleNamespace(
                        message=SimpleNamespace(
                            content="Category: code\nInsight: Check file existence before destructive writes",
                            reasoning_content="",
                        )
                    )
                ]
            )

        monkeypatch.setattr(reflect, "litellm", SimpleNamespace(acompletion=fake_acompletion))

        result = await reflect.llm_reflect_lesson(
            agent_name="coder",
            task="fix bug",
            result="",
            task_category="code",
            stats={"iterations": 2, "tokens": 10, "elapsed": 1.2},
            model="gpt-4o",
            error_msg="boom",
        )

        assert result["category"] == "failed_approach"
        assert result["task_category"] == "code"
        assert "Check file existence" in result["content"]
        assert result["importance"] == 0.85

    @pytest.mark.asyncio
    async def test_rejects_generic_praise(self, monkeypatch: pytest.MonkeyPatch):
        monkeypatch.setattr(reflect, "_resolve_provider_and_params", _async_return((SimpleNamespace(provider_type="openai"), {"api_key": "k"})))

        async def fake_acompletion(**kwargs):
            return SimpleNamespace(
                choices=[
                    SimpleNamespace(
                        message=SimpleNamespace(
                            content="Insight: Successfully completed the task", reasoning_content=""
                        )
                    )
                ]
            )

        monkeypatch.setattr(reflect, "litellm", SimpleNamespace(acompletion=fake_acompletion))

        result = await reflect.llm_reflect_lesson(
            agent_name="coder",
            task="fix bug",
            result="done",
            task_category="code",
            stats={"iterations": 2, "tokens": 10, "elapsed": 1.2},
            model="gpt-4o",
        )

        assert result is None


class TestPreferenceExtraction:
    @pytest.mark.asyncio
    async def test_skips_without_user_turns(self):
        result = await reflect.llm_extract_user_preferences("too short", model="gpt-4o")

        assert result == []

    @pytest.mark.asyncio
    async def test_extracts_multiple_preferences(self, monkeypatch: pytest.MonkeyPatch):
        """P1 format: every candidate carries Kind / Slug / Evidence and the
        evidence must be a verbatim quote from a user turn."""
        monkeypatch.setattr(reflect, "_resolve_provider_and_params", _async_return((SimpleNamespace(provider_type="openai"), {"api_key": "k"})))

        async def fake_acompletion(**kwargs):
            return SimpleNamespace(
                choices=[
                    SimpleNamespace(
                        message=SimpleNamespace(
                            content=(
                                "Kind: standing_rule\n"
                                "Category: language\n"
                                "Slug: chat-language\n"
                                "Preference: 用中文回复。\n"
                                "Evidence: 请用中文回复\n\n"
                                "Kind: explicit_choice\n"
                                "Category: delivery_format\n"
                                "Slug: json-output\n"
                                "Preference: 我选择输出 JSON 格式。\n"
                                "Evidence: 我选择输出 JSON 格式"
                            ),
                            reasoning_content="",
                        )
                    )
                ]
            )

        monkeypatch.setattr(reflect, "litellm", SimpleNamespace(acompletion=fake_acompletion))

        convo = "User: 请用中文回复。我选择输出 JSON 格式。" * 20
        prefs = await reflect.llm_extract_user_preferences(convo, model="gpt-4o", max_prefs=2,
            user_turns=["请用中文回复。我选择输出 JSON 格式。"])

        assert len(prefs) == 2
        assert prefs[0]["category"] == "language"
        assert prefs[0]["key"] == "user_pref:chat-language"
        assert prefs[0]["kind"] == "standing_rule"
        assert prefs[0]["importance"] == 0.8
        assert prefs[1]["category"] == "delivery_format"
        assert prefs[1]["importance"] == 0.6

    @pytest.mark.asyncio
    async def test_rejects_evidence_the_user_never_said(self, monkeypatch: pytest.MonkeyPatch):
        """The evidence gate is the point of P1: an invented quote is dropped
        even when every other field looks valid."""
        monkeypatch.setattr(reflect, "_resolve_provider_and_params", _async_return((SimpleNamespace(provider_type="openai"), {"api_key": "k"})))

        async def fake_acompletion(**kwargs):
            return SimpleNamespace(
                choices=[
                    SimpleNamespace(
                        message=SimpleNamespace(
                            content=(
                                "Kind: standing_rule\n"
                                "Category: language\n"
                                "Slug: chat-language\n"
                                "Preference: 用中文回复。\n"
                                "Evidence: 以后一律用法语回复"
                            ),
                            reasoning_content="",
                        )
                    )
                ]
            )

        monkeypatch.setattr(reflect, "litellm", SimpleNamespace(acompletion=fake_acompletion))

        convo = "User: 请用中文回复。" * 20
        prefs = await reflect.llm_extract_user_preferences(convo, model="gpt-4o", user_turns=["请用中文回复。"])

        assert prefs == []

    @pytest.mark.asyncio
    async def test_rejects_assistant_behaviour_kind(self, monkeypatch: pytest.MonkeyPatch):
        """'the assistant should X' is not a user preference, whatever else the
        candidate says."""
        monkeypatch.setattr(reflect, "_resolve_provider_and_params", _async_return((SimpleNamespace(provider_type="openai"), {"api_key": "k"})))

        async def fake_acompletion(**kwargs):
            return SimpleNamespace(
                choices=[
                    SimpleNamespace(
                        message=SimpleNamespace(
                            content=(
                                "Kind: assistant_behaviour\n"
                                "Category: workflow\n"
                                "Slug: verify-packaged-app\n"
                                "Preference: 重启后要验证打包版。\n"
                                "Evidence: 重启后要验证打包版"
                            ),
                            reasoning_content="",
                        )
                    )
                ]
            )

        monkeypatch.setattr(reflect, "litellm", SimpleNamespace(acompletion=fake_acompletion))

        convo = "User: 重启后要验证打包版。" * 20
        prefs = await reflect.llm_extract_user_preferences(convo, model="gpt-4o", user_turns=["重启后要验证打包版。"])

        assert prefs == []

    @pytest.mark.asyncio
    async def test_filters_bad_or_too_short_preferences(self, monkeypatch: pytest.MonkeyPatch):
        monkeypatch.setattr(reflect, "_resolve_provider_and_params", _async_return((SimpleNamespace(provider_type="openai"), {"api_key": "k"})))

        async def fake_acompletion(**kwargs):
            return SimpleNamespace(
                choices=[
                    SimpleNamespace(
                        message=SimpleNamespace(
                            content=(
                                "Kind: standing_rule\n"
                                "Category: other\n"
                                "Slug: none\n"
                                "Preference: none\n"
                                "Evidence: none\n\n"
                                "Kind: standing_rule\n"
                                "Category: response_style\n"
                                "Slug: terse\n"
                                "Preference: short\n"
                                "Evidence: short\n\n"
                                "Kind: correction\n"
                                "Category: response_style\n"
                                "Slug: concise-summaries\n"
                                "Preference: no fluff please\n"
                                "Evidence: no fluff please"
                            ),
                            reasoning_content="",
                        )
                    )
                ]
            )

        monkeypatch.setattr(reflect, "litellm", SimpleNamespace(acompletion=fake_acompletion))

        convo = "User keeps asking for concise summaries and says no fluff please." * 10
        prefs = await reflect.llm_extract_user_preferences(convo, model="gpt-4o", user_turns=["no fluff please"])

        assert len(prefs) == 1
        assert prefs[0]["category"] == "response_style"
        assert prefs[0]["key"] == "user_pref:concise-summaries"


class TestPersistenceHelpers:
    @pytest.mark.asyncio
    async def test_persist_lesson_skips_meta_content(self, monkeypatch: pytest.MonkeyPatch):
        monkeypatch.setattr(reflect, "reject_lesson_write", lambda content: True)

        ok = await reflect.persist_lesson(
            user_id=1,
            agent_name="coder",
            lesson={"key": "k1", "content": "meta lesson", "category": "effective_strategy"},
        )

        assert ok is False

    @pytest.mark.asyncio
    async def test_persist_lesson_delegates_dedup_to_transaction(self, monkeypatch: pytest.MonkeyPatch):
        saved = {}

        async def fake_upsert(**kwargs):
            saved.update(kwargs)

        monkeypatch.setattr("crabagent.core.database.agent_memory_upsert", fake_upsert)
        monkeypatch.setattr(reflect, "_enforce_lesson_cap", _async_return(None))
        monkeypatch.setattr(reflect, "reject_lesson_write", lambda content: False)

        ok = await reflect.persist_lesson(
            user_id=1,
            agent_name="coder",
            lesson={
                "key": "new-key",
                "content": "Use small commits",
                "category": "effective_strategy",
                "task_category": "code",
            },
            source_session="sess-1",
        )

        assert ok is True
        assert saved["key"] == "new-key"
        assert saved["automatic_lesson"] is True
        assert saved["source_session"] == "sess-1"

    @pytest.mark.asyncio
    async def test_persist_preferences_counts_only_successes(self, monkeypatch: pytest.MonkeyPatch):
        calls = {"count": 0}

        async def fake_upsert(**kwargs):
            calls["count"] += 1
            if kwargs["key"] == "bad":
                raise RuntimeError("fail")

        monkeypatch.setattr("crabagent.core.database.agent_memory_upsert", fake_upsert)

        saved = await reflect.persist_preferences(
            1,
            [
                {"key": "good", "content": "Use Chinese", "category": "language"},
                {"key": "bad", "content": "Broken pref", "category": "general"},
            ],
            source_session="sess-1",
        )

        assert calls["count"] == 2
        assert saved == 1


class TestReflectMiddlewarePreferenceSignal:
    def test_preference_signal_detects_chat_only_rules(self):
        from crabagent.core.agent.middlewares.reflect_middleware import _has_preference_signal

        assert _has_preference_signal([{"role": "user", "content": "以后回复尽量简短，直接给结论"}]) is True
        assert _has_preference_signal([{"role": "user", "content": "From now on always answer in Chinese."}]) is True
        assert _has_preference_signal([{"role": "user", "content": "今天天气怎么样"}]) is False
        assert _has_preference_signal([{"role": "assistant", "content": "以后我会简洁回复"}]) is False

    @pytest.mark.asyncio
    async def test_chat_only_preference_turn_runs_only_pref_extraction(self, monkeypatch: pytest.MonkeyPatch):
        import asyncio
        from pathlib import Path

        from crabagent.core.agent.context import AgentContext
        from crabagent.core.agent.middlewares import reflect_middleware as rm

        lesson_calls = []
        pref_calls = []

        async def fake_lesson(**kwargs):
            lesson_calls.append(kwargs)
            return None

        async def fake_prefs(**kwargs):
            pref_calls.append(kwargs)
            return []

        monkeypatch.setattr(rm, "llm_reflect_lesson", fake_lesson)
        monkeypatch.setattr(rm, "llm_extract_user_preferences", fake_prefs)

        ctx = AgentContext(workspace=Path.cwd(), model="gpt-4o", iteration=1)
        ctx.metadata["user_id"] = 7
        ctx.messages = [
            {"role": "user", "content": "以后回答都简短一点，不要列长表格"},
            {"role": "assistant", "content": "好的，收到。"},
        ]

        created_tasks = []
        real_create_task = asyncio.create_task

        def capture_task(coro):
            task = real_create_task(coro)
            created_tasks.append(task)
            return task

        monkeypatch.setattr(rm.asyncio, "create_task", capture_task)
        await rm.ReflectMiddleware().on_conversation_end(ctx)
        assert len(created_tasks) == 1
        await asyncio.gather(*created_tasks)
        assert lesson_calls == []
        assert len(pref_calls) == 1


def _async_return(value):
    async def inner(*args, **kwargs):
        return value

    return inner
