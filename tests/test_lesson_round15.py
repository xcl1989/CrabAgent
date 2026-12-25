import pytest
from sqlalchemy import func, select

from crabagent.core import memory_quality
from crabagent.core.agent.lesson_dedup import lesson_signature
from crabagent.core.agent.reflect import persist_lesson
from crabagent.core.database import AgentMemory
from tests.test_lesson_round14 import store as store

CMD = "`pip install -e '.[dev]'`"
FORMS = [
    f"Before packaging, run {CMD} from the official PyPI index.",
    f"Run {CMD} against the official PyPI source before packaging.",
    f"When packaging, first run {CMD} from the official PyPI index.",
    f"打包前，先从官方 PyPI 源执行 {CMD}。",
    f"从 PyPI 官方源运行 {CMD}，然后打包。",
]


@pytest.mark.parametrize("changed", ["Every time, ", "If needed, ", "Never ", "For project B, ", "For 1.3, "])
def test_conditions(changed):
    assert lesson_signature(changed + FORMS[0]) != lesson_signature(FORMS[0])


def test_command_and_delivery():
    base = FORMS[0]
    variants = [
        base.replace("packaging", "signing"),
        base.replace("[dev]", "[test]"),
        base.replace("-e", "-E"),
        base.replace("official PyPI index", "mirror"),
        base + " Copy the DMG.",
        base + " Check the entry points.",
        base + " Verify the installed version.",
    ]
    assert len({lesson_signature(x) for x in [base, *variants]}) == 8


async def test_continuous_replay(store):
    async def count():
        async with store() as session:
            return await session.scalar(select(func.count()).select_from(AgentMemory))

    async def save(text, key):
        return await persist_lesson(1515, "coder", dict(key=key, content=text), workspace_path="/test")

    trend = []
    for i in range(20):
        for j, text in enumerate(FORMS):
            await save(text, f"build-{j}")
        trend.append(await count())
    assert trend == [1] * 20
    assert await save(FORMS[0] + " Copy the DMG.", "build-0")
    assert not await save("Category: code (per prompt)", "draft")
    assert await count() == 2
    stats = (await memory_quality.build_report(1515))["lesson_writes"]
    assert stats["added"] == 1 and stats["distinct"] == 1
    assert stats["duplicate"] == 99 and stats["invalid"] == 1
    assert not any((await memory_quality.build_report(1516))["lesson_writes"].values())


async def test_paused_and_failed_commit(store, monkeypatch):
    from sqlalchemy.ext.asyncio import AsyncSession

    from crabagent.core.agent.lesson_metrics import snapshot

    async def save(body):
        return await persist_lesson(1517, "coder", dict(key="pack", content=body))

    assert await save(FORMS[0])
    async with store.begin() as session:
        row = await session.scalar(select(AgentMemory))
        row.recall_policy = "manual"
    assert not await save(FORMS[3])
    assert snapshot(1517)["protected"] == 1

    async def fail(self):
        raise RuntimeError("commit failed")

    monkeypatch.setattr(AsyncSession, "commit", fail)
    with pytest.raises(RuntimeError, match="commit failed"):
        await persist_lesson(1517, "coder", dict(key="new", content="Verify signatures."))
    assert snapshot(1517)["added"] == 1


async def test_labelled_draft_counted_once(monkeypatch):
    from types import SimpleNamespace

    from crabagent.core.agent import lesson_metrics, reflect

    async def params(*args, **kwargs):
        from types import SimpleNamespace
        return SimpleNamespace(provider_type="openai"), {"api_key": "mock"}

    async def completion(**kwargs):
        message = SimpleNamespace(content="Insight: Category: code (per prompt)")
        return SimpleNamespace(choices=[SimpleNamespace(message=message)])

    monkeypatch.setattr(reflect, "_resolve_provider_and_params", params)
    monkeypatch.setattr(reflect, "litellm", SimpleNamespace(acompletion=completion))
    assert (
        await reflect.llm_reflect_lesson(
            "coder", "check", "ok", "code", {"iterations": 1, "tokens": 1, "elapsed": 1}, "gpt-4o", user_id=1518
        )
        is None
    )
    assert lesson_metrics.snapshot(1518)["invalid"] == 1
