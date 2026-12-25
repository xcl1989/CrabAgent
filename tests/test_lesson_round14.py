import asyncio

import pytest
from sqlalchemy import select
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from crabagent.core import database as db
from crabagent.core import memory_quality
from crabagent.core.agent.lesson_dedup import reject_lesson_write
from crabagent.core.agent.reflect import persist_lesson


@pytest.mark.parametrize(
    "text",
    [
        "Another angle: editable install (`pip install",
        'Another angle: "',
        'Slug: something like "check-input" — 2-4 words',
        "Category: general (per prompt)",
        "Actually, wait — a freshly bumped",
        "Category: code (or general).",
        'Slug: something like "activate-app"',
        "Another angle: the install (`",
        "Category: general (per instructions)",
        'Let me pick something specific: "When',
        "When `pip install -e '.[dev",
        "Category: code (build tooling)",
        "Another: When the whole chain (install →",
        "Another possible",
        "2. For the full build pipeline,",
        "Category: general (as instructed)",
        'Slug: something like "check-build" or "second',
        "Category: general (the prompt says pick one)",
        "When a Chinese mirror (A/B/C)",
    ],
)
def test_drafts(text):
    assert reject_lesson_write(text)


@pytest.mark.parametrize(
    "text",
    [
        "先验签。",
        "Use WAL.",
        "Run `pip check`.",
        "Category: code must be escaped before rendering.",
        "When offline, use cache.",
        "When building use the local mirror (A/B/C)",
        "Slug: validate before saving.",
    ],
)
def test_short_valid(text):
    assert not reject_lesson_write(text)


@pytest.fixture
async def store(tmp_path, monkeypatch):
    engine = create_async_engine(f"sqlite+aiosqlite:///{tmp_path / 'lessons.db'}")
    async with engine.begin() as conn:
        await conn.run_sync(db.Base.metadata.create_all)
        await db._migrate_session_memory(conn)
    factory = async_sessionmaker(engine, expire_on_commit=False)
    for module in (db, memory_quality):
        monkeypatch.setattr(module, "async_session_factory", factory)
    yield factory
    await engine.dispose()


BASE = "项目A 1.2 每次打包前先从官方源安装开发依赖，然后构建应用。"


async def save(body=BASE, key="pack", path="/a", agent="coder"):
    return await persist_lesson(7, agent, dict(key=key, content=body), workspace_path=path)


async def test_repeat_and_conditions(store):
    assert await save()
    async with store.begin() as session:
        session.add_all(
            db.AgentMemory(
                user_id=7,
                agent_name="coder",
                scope="agent",
                workspace_path="/a",
                memory_type="agent_lesson",
                category="code",
                key=str(i),
                content=f"Tip {i}",
                importance=1,
            )
            for i in range(81)
        )
    retries = [BASE, BASE.replace("然后", "再"), BASE.replace("官方源", "官方源 ").rstrip("。")]
    assert sum([await save(body, str(i) + "-retry") for i, body in enumerate(retries)]) == 0
    variants = [
        BASE.replace(a, b)
        for a, b in [
            ("每次", "需要时"),
            ("项目A", "项目B"),
            ("1.2", "1.3"),
            ("。", "并复制 DMG。"),
            ("构建", "不要构建"),
        ]
    ]
    for body in variants:
        assert await save(body)
    assert await save(path="/b") and await save(agent="writer")
    async with store() as session:
        bodies = list(await session.scalars(select(db.AgentMemory.content)))
        assert bodies.count(BASE) == 3 and all(body in bodies for body in variants)


async def test_pause_race_and_counts(store):
    assert sum(await asyncio.gather(save(), save(key="alt"))) == 1
    async with store.begin() as session:
        row = await session.scalar(select(db.AgentMemory))
        row.recall_policy = "manual"
        key = row.key
    assert not await save(key="other")
    assert not await save("完全不同的正文", key)
    async with store() as session:
        row = await session.scalar(select(db.AgentMemory))
        assert (row.content, row.recall_policy) == (BASE, "manual")
    assert await save(path="/b")
    async with store.begin() as session:
        session.add(
            db.AgentMemory(
                user_id=7,
                agent_name="coder",
                scope="agent",
                workspace_path="/b",
                memory_type="agent_lesson",
                category="code",
                key="copy",
                content=BASE,
            )
        )
    stats = (await memory_quality.build_report(7))["lesson_stats"][0]
    assert stats == dict(agent="coder", total=3, active=2, paused=1, repeats=1, overflow=0)


async def test_model_short_action(monkeypatch):
    from types import SimpleNamespace

    from crabagent.core.agent import reflect

    async def params(*args, **kwargs):
        from types import SimpleNamespace
        return SimpleNamespace(provider_type="openai"), {"api_key": "mock"}

    async def completion(**kwargs):
        message = SimpleNamespace(content="Category: code\nInsight: 先验签。")
        return SimpleNamespace(choices=[SimpleNamespace(message=message)])

    monkeypatch.setattr(reflect, "_resolve_provider_and_params", params)
    monkeypatch.setattr(reflect, "litellm", SimpleNamespace(acompletion=completion))
    result = await reflect.llm_reflect_lesson(
        agent_name="coder",
        task="verify",
        result="ok",
        task_category="code",
        stats={"iterations": 2, "tokens": 10, "elapsed": 1.2},
        model="gpt-4o",
    )
    assert result["content"] == "先验签。"


async def test_commands_and_merged_retry(store):
    body = "Run `pip install -e '.[dev]'` and then build the DMG."
    assert await save(body)
    assert not await save(body.replace("and then", "then"), key="new")
    assert await save(body.replace("[dev]", "[test]"))
    assert await save(body.replace("-e", "-E"))
    assert await save("First check disk space.\nVerify the signature.")
    assert not await save("Verify the signature.", key="retry")


async def test_pypi_build_retries(store):
    body = "When packaging A, run `pip install -e '.[dev]'` from the official PyPI index and then build."
    assert await save(body)
    assert not await save(body.replace("index and then", "source then"), key="other")
    assert await save(body.replace("official PyPI index", "mirror"))
    assert await save(body.replace("build.", "build and copy the DMG."))


async def test_threshold_includes_paused(store, monkeypatch):
    monkeypatch.setattr(memory_quality, "LESSON_CAP", 1)
    assert await save() and await save("先验签。", key="verify")
    async with store.begin() as session:
        row = await session.scalar(select(db.AgentMemory).where(db.AgentMemory.key == "verify"))
        row.recall_policy = "manual"
    report = await memory_quality.build_report(7)
    assert report["lesson_stats"][0]["overflow"] == report["summary"]["lesson_overflow"] == 1
    assert report["lessons"][0]["paused"] is True
