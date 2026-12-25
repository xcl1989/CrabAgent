"""Regression cases for automatic preferences, not manual memory edits."""

from types import SimpleNamespace
from unittest.mock import AsyncMock

import pytest
from sqlalchemy import select

from crabagent.core import database
from crabagent.core.agent import memory_merge, preference_schema, reflect
from crabagent.core.agent.middlewares.reflect_middleware import _user_turn_texts


def accept(turns, quote, body, kind="standing_rule"):
    candidate = dict(kind=kind, slug="output-style", category="workflow", evidence=quote, content=body)
    return preference_schema.validate(candidate, turns)[0] is not None


@pytest.mark.parametrize(
    "turn,quote,body",
    [
        ("这次请用中文回复", "请用中文回复", "用中文回复。"),
        ("请删除这个文件", "请删除这个文件", "请删除这个文件。"),
        ("以后不要自动发布", "自动发布", "自动发布。"),
        ("以后不要自动发布", "以后不要自动发布", "以后自动发布。"),
        ("以后重试 3 次", "以后重试 3 次", "以后重试 5 次。"),
        ("仅在甲项目中，默认输出 JSON", "默认输出 JSON", "默认输出 JSON。"),
        ("请用中文回复", "请用中文回复", "用户偏好自动提交代码。"),
        ("请用中文回复", "请用中文回复", "用中文回复，自动部署。"),
        ("以后用 JSON 回复", "以后用 json 回复", "以后用 json 回复。"),
        ("好的", "好的", "用户喜欢简洁的回复。"),
    ],
)
def test_false_standing_rules(turn, quote, body):
    assert not accept([turn], quote, body)


def test_require_user_source_and_two_real_turns():
    quote = "请用中文回复"
    assert not accept(None, quote, quote)
    assert not accept(["删除文件"] * 2, "删除文件", "删除文件", "repeated_request")
    assert not accept(["以后默认发布吗？"], "以后默认发布", "以后默认发布")
    turns = _user_turn_texts(
        [{"role": "user", "content": [{"type": "text", "text": quote}] * 2}, {"role": "assistant", "content": quote}]
    )
    assert not accept(turns, quote, quote, "repeated_request")
    assert accept([quote, "还是" + quote], quote, quote, "repeated_request")
    assert not accept([quote, "不要" + quote], quote, quote, "repeated_request")
    assert not accept([quote], quote, quote, "correction")
    assert not accept([quote], quote, quote, "explicit_choice")


@pytest.mark.parametrize(
    "kind,text",
    [
        ("standing_rule", "以后默认用中文回复"),
        ("correction", "不是英文，改用中文回复"),
        ("explicit_choice", "我选择 Markdown 格式"),
        ("standing_rule", "仅在甲项目中，默认重试 3 次"),
        ("standing_rule", "Always answer in Chinese"),
    ],
)
def test_supported(kind, text):
    assert accept([text], text, text, kind)


@pytest.mark.parametrize(
    "old,new,bad",
    [
        ("以后不要自动部署", "以后自动部署", "以后自动部署"),
        ("默认重试三次", "默认重试五次", "默认重试五次"),
        ("默认重试 3 次", "默认重试 5 次", "默认重试 5 次"),
        ("甲项目默认用 JSON", "乙项目默认用 JSON", "所有项目默认用 JSON"),
        ("用中文回复", "用中文回复，注释保留原文", "用中文回复，自动部署"),
        ("Only for staging, retry twice", "Retry twice", "Retry twice"),
    ],
)
@pytest.mark.parametrize("model", ["", "mock"])
async def test_conflict_does_not_overwrite(sessions, monkeypatch, old, new, bad, model):
    import json

    from crabagent.core import provider_store

    monkeypatch.setattr(database, "async_session_factory", sessions)
    monkeypatch.setattr(database, "agent_memory_ensure_embedding", AsyncMock())
    monkeypatch.setattr(provider_store, "get_default_provider", AsyncMock(return_value=None))
    monkeypatch.setattr(reflect, "_resolve_provider_and_params", AsyncMock(return_value=(SimpleNamespace(provider_type="openai"), {"api_key": "stub"})))
    reply = json.dumps(dict(merge=True, content=bad))
    response = SimpleNamespace(choices=[SimpleNamespace(message=SimpleNamespace(content=reply))])
    monkeypatch.setattr(memory_merge.litellm, "acompletion", AsyncMock(return_value=response))
    pref = dict(key="user_pref:workflow-rule", category="workflow", content=old)
    assert await reflect.persist_preferences(7, [pref]) == 1
    # With no judge, the literal extension is safe; only the mock corrupts it.
    extension = not model and new.startswith(old + "，")
    assert await reflect.persist_preferences(7, [dict(pref, content=new)], model=model) == int(extension)
    async with sessions() as db:
        assert (await db.scalars(select(database.AgentMemory.content))).all() == [new if extension else old]
