from datetime import datetime, timedelta

from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from crabagent.core import database as db


async def test_usage_filters_before_pagination(tmp_path, monkeypatch):
    engine = create_async_engine(f"sqlite+aiosqlite:///{tmp_path / 'filters.db'}")
    async with engine.begin() as conn:
        await conn.run_sync(db.Base.metadata.create_all)
    factory = async_sessionmaker(engine, expire_on_commit=False)
    monkeypatch.setattr(db, "async_session_factory", factory)
    now = datetime.now()
    async with factory() as session:
        session.add(db.Conversation(session_id="b", user_id=1, title="Report 10%_"))
        for sid, age, tokens, cached, calls in [("a", 2, 500, 50, 1), ("b", 0, 10, 9, 4), ("b", 40, 20, 1, 1)]:
            session.add(
                db.TokenUsage(
                    user_id=1,
                    session_id=sid,
                    model="test",
                    agent_name="main",
                    created_at=now - timedelta(days=age),
                    prompt_tokens=tokens,
                    total_tokens=tokens,
                    cached_tokens=cached,
                    call_count=calls,
                )
            )
        await session.commit()
    try:
        for sort, first in [("total", "a"), ("cache", "b"), ("calls", "b"), ("recent", "b")]:
            rows, count = await db.token_usage_sessions(1, limit=1, sort=sort)
            assert count == 2 and rows[0]["session_id"] == first
        for query in ["report", "%_", "B"]:
            rows, count = await db.token_usage_sessions(1, limit=1, search=query)
            assert count == 1 and rows[0]["total_tokens"] == 10
        assert await db.token_usage_sessions(2, search="report") == ([], 0)
        assert (await db.token_usage_session_detail(1, "b", days=30))["total"]["calls"] == 4
        assert (await db.token_usage_session_detail(1, "b"))["total"]["calls"] == 5
    finally:
        await engine.dispose()
