"""External (ACP) agents must show up in token usage, the chat stats bar and the usage page.

Before this, the ACP path never wrote ``token_usage``: the chat stats bar rendered empty
and the usage page had no external-agent rows at all, even though ``agent_runs`` existed.
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

import pytest
from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

from crabagent.core import database as db

FAKE_AGENT = str(Path(__file__).parent / "fake_acp_agent.py")


@pytest.fixture
async def factory(tmp_path, monkeypatch):
    engine = create_async_engine(f"sqlite+aiosqlite:///{tmp_path / 'usage.db'}")
    async with engine.begin() as conn:
        await conn.run_sync(db.Base.metadata.create_all)
    factory = async_sessionmaker(engine, expire_on_commit=False)
    monkeypatch.setattr(db, "async_session_factory", factory)
    yield factory
    await engine.dispose()


async def test_acp_turn_emits_usage_record_for_the_caller_to_persist(factory, tmp_path, monkeypatch):
    """``run_acp_turn`` produces the row; the prompt handler persists it (as for LLM runs).

    The turn's own work is what gets recorded — agy's ``totalTokens`` is context
    occupancy and once inflated a turn's reported cost to 800k+.
    """
    monkeypatch.setenv("FAKE_ACP_SCRIPT", "[]")
    monkeypatch.setenv(
        "FAKE_ACP_USAGE",
        json.dumps({"inputTokens": 1000, "outputTokens": 200, "totalTokens": 900_000}),
    )
    from crabagent.core.acp.conversation import run_acp_turn
    from crabagent.core.agent.context import AgentContext

    class _Bus:
        async def emit(self, event):
            return None

    ctx = AgentContext(workspace=tmp_path)
    ctx.metadata.update(user_id=1, session_id="s-acp", branch_id="main")
    ctx.event_bus = _Bus()
    await run_acp_turn(
        ctx,
        {
            "name": "antigravity",
            "display_name": "Antigravity",
            "runtime": "acp",
            "runtime_config": json.dumps({"command": sys.executable, "args": [FAKE_AGENT]}),
        },
        "hello",
    )

    assert len(ctx.usage_records) == 1
    record = ctx.usage_records[0]
    assert record["prompt_tokens"] == 1000 and record["completion_tokens"] == 200
    # Labels the usage page groups by.
    assert ctx.current_agent == "antigravity"
    assert ctx.metadata["resolved_provider"] == "antigravity-acp"
    assert ctx.visible_tokens == 1200

    # And the shared persistence helper writes it verbatim.
    await db.token_usage_batch_create(
        [
            {
                "user_id": 1,
                "session_id": "s-acp",
                "agent_name": ctx.current_agent,
                "model": ctx.metadata["resolved_model"],
                "provider": ctx.metadata["resolved_provider"],
                "branch_id": "main",
                **record,
            }
        ]
    )
    async with factory() as s:
        from sqlalchemy import select

        rows = (await s.execute(select(db.TokenUsage))).scalars().all()
    assert len(rows) == 1
    assert rows[0].agent_name == "antigravity" and rows[0].provider == "antigravity-acp"
    assert rows[0].total_tokens == 1200


async def test_session_summary_counts_external_agents(factory):
    """The chat stats bar aggregates ACP rows like any other agent."""
    async with factory() as s:
        s.add_all(
            [
                db.TokenUsage(
                    user_id=1,
                    session_id="s1",
                    agent_name="antigravity",
                    model="gemini-4-neon",
                    provider="antigravity-acp",
                    prompt_tokens=1000,
                    cached_tokens=0,
                    non_cached_tokens=1000,
                    completion_tokens=200,
                    reasoning_tokens=0,
                    total_tokens=1200,
                    iteration=1,
                ),
                db.TokenUsage(
                    user_id=1,
                    session_id="s1",
                    agent_name="default",
                    model="gpt-4o",
                    provider="openai",
                    prompt_tokens=500,
                    cached_tokens=100,
                    non_cached_tokens=400,
                    completion_tokens=100,
                    reasoning_tokens=0,
                    total_tokens=600,
                    iteration=1,
                ),
            ]
        )
        await s.commit()

    summary = await db.token_usage_session_summary(1, "s1")
    assert summary["calls"] == 2
    assert summary["total_tokens"] == 1800
    assert summary["prompt_tokens"] == 1500
    assert summary["completion_tokens"] == 300
