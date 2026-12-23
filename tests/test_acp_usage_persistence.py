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
    # The capsule carries the occupancy agy sent; the row below carries the cost.
    assert ctx.visible_tokens == 900_000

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


async def test_cached_and_non_cached_are_both_recorded(factory, monkeypatch):
    """The usage row keeps the full breakdown; only the capsule is cache-exclusive.

    agy re-sends the whole context each turn and ~96% of it is a cache hit. The row
    still needs every component (the stats bar's cache-hit rate depends on it) while
    the per-turn capsule must not pretend those hits were paid for in full.
    """
    monkeypatch.setenv("FAKE_ACP_SCRIPT", "[]")
    monkeypatch.setenv(
        "FAKE_ACP_USAGE",
        json.dumps({"inputTokens": 2162, "cachedReadTokens": 13573, "outputTokens": 22, "thoughtTokens": 20}),
    )
    from crabagent.core.acp.conversation import run_acp_turn
    from crabagent.core.agent.context import AgentContext

    class _Bus:
        async def emit(self, event):
            return None

    ctx = AgentContext(workspace=Path("."))
    ctx.metadata.update(user_id=1, session_id="s-cached", branch_id="main")
    ctx.event_bus = _Bus()
    await run_acp_turn(
        ctx,
        {
            "name": "antigravity",
            "display_name": "Antigravity",
            "runtime": "acp",
            "runtime_config": json.dumps({"command": sys.executable, "args": [FAKE_AGENT]}),
        },
        "hi",
    )

    record = ctx.usage_records[0]
    # Full breakdown preserved: prompt includes the cached part.
    assert record["prompt_tokens"] == 2162 + 13573
    assert record["cached_tokens"] == 13573
    assert record["non_cached_tokens"] == 2162
    assert record["completion_tokens"] == 22
    assert record["reasoning_tokens"] == 20

    # The capsule shows context occupancy; agy sent none here, so it falls back to
    # input (cached included) + output. The row above keeps the full breakdown.
    assert ctx.visible_tokens == 2162 + 13573 + 22

    await db.token_usage_batch_create(
        [
            {
                "user_id": 1,
                "session_id": "s-cached",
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

        row = (await s.execute(select(db.TokenUsage))).scalar_one()
    assert (row.prompt_tokens, row.cached_tokens, row.non_cached_tokens) == (15735, 13573, 2162)
    assert row.total_tokens == 15735 + 22  # prompt (incl. cached) + completion

    # And the session summary can still derive a meaningful cache-hit rate from it.
    summary = await db.token_usage_session_summary(1, "s-cached")
    assert summary["cache_hit_rate"] == round(13573 / 15735, 4)


async def test_call_count_aggregates_multi_step_acp_turns(factory):
    """One aggregate ACP row with call_count=12 must count as 12 LLM calls across all summaries."""
    await db.token_usage_batch_create(
        [
            {
                "user_id": 1,
                "session_id": "s-multi",
                "agent_name": "antigravity",
                "model": "gemini-4-neon",
                "provider": "antigravity-acp",
                "prompt_tokens": 1_200_000,
                "cached_tokens": 1_150_000,
                "completion_tokens": 12_000,
                "reasoning_tokens": 4_000,
                "iteration": 12,
                "call_count": 12,
            },
            {
                "user_id": 1,
                "session_id": "s-multi",
                "agent_name": "default",
                "model": "glm-5.4",
                "provider": "ZAI",
                "prompt_tokens": 100_000,
                "cached_tokens": 90_000,
                "completion_tokens": 1_000,
                "reasoning_tokens": 500,
                "iteration": 1,
            },
        ]
    )

    summary = await db.token_usage_session_summary(1, "s-multi")
    assert summary["calls"] == 13

    overview = await db.token_usage_overview(1, days=30)
    assert overview["total_calls"] == 13
    by_agent = {a["agent_name"]: a for a in overview["by_agent"]}
    assert by_agent["antigravity"]["calls"] == 12
    assert by_agent["default"]["calls"] == 1

    sessions, _ = await db.token_usage_sessions(1, days=30)
    assert sessions[0]["calls"] == 13

    detail = await db.token_usage_session_detail(1, "s-multi")
    assert detail is not None
    assert detail["total"]["calls"] == 13
    assert detail["records"][0]["call_count"] == 12
    assert detail["records"][1]["call_count"] == 1


async def test_session_summary_exposes_context_window_not_cumulative_total(factory):
    """Session summary must report current context window size separately from cumulative tokens."""
    # Multi-step ACP turn: 402,809 cumulative tokens across 11 calls, but only 52,000 in current context window.
    await db.token_usage_batch_create(
        [
            {
                "user_id": 1,
                "session_id": "s-ctx-acp",
                "agent_name": "antigravity",
                "model": "gemini-4-neon",
                "provider": "antigravity-acp",
                "prompt_tokens": 400_429,
                "cached_tokens": 340_416,
                "completion_tokens": 2_380,
                "reasoning_tokens": 0,
                "iteration": 11,
                "call_count": 11,
                "context_tokens": 52_000,
                "context_limit": 1_048_576,
            }
        ]
    )

    summary = await db.token_usage_session_summary(1, "s-ctx-acp")
    assert summary["total_tokens"] == 402_809
    assert summary["context_tokens"] == 52_000
    assert summary["context_limit"] == 1_048_576
    assert summary["context_usage_rate"] == round(52_000 / 1_048_576, 4)


async def test_session_summary_recovers_legacy_acp_context_from_stats_message(factory):
    """Legacy multi-step ACP rows without context_tokens fall back to the latest stats message."""
    async with factory() as s:
        conv = db.Conversation(user_id=1, session_id="s-legacy-acp", title="Legacy", model="gemini-4-neon", tokens=0)
        s.add(conv)
        await s.flush()
        s.add(
            db.Message(
                conversation_id=conv.id,
                role="stats",
                content=json.dumps({"tokens": 48_500, "total_prompt": 400_429, "total_completion": 2_380}),
                sequence=1,
            )
        )
        s.add(
            db.TokenUsage(
                user_id=1,
                session_id="s-legacy-acp",
                agent_name="antigravity",
                model="gemini-4-neon",
                provider="antigravity-acp",
                prompt_tokens=400_429,
                cached_tokens=340_416,
                non_cached_tokens=60_013,
                completion_tokens=2_380,
                reasoning_tokens=0,
                total_tokens=402_809,
                iteration=11,
                call_count=11,
                context_tokens=0,
                context_limit=0,
            )
        )
        await s.commit()

    summary = await db.token_usage_session_summary(1, "s-legacy-acp")
    assert summary["total_tokens"] == 402_809
    assert summary["context_tokens"] == 48_500
    assert summary["context_limit"] == 1_048_576
