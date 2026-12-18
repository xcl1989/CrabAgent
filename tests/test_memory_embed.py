"""Tests for non-blocking embedding load, mirror fallback, and retry cooldown."""

from __future__ import annotations

import asyncio
import sys
import types

import pytest

from crabagent.core import memory_embed


@pytest.fixture(autouse=True)
def reset_embed_state(monkeypatch: pytest.MonkeyPatch):
    monkeypatch.setattr(memory_embed, "_MODEL", None)
    monkeypatch.setattr(memory_embed, "_LOADED_MODEL_NAME", None)
    monkeypatch.setattr(memory_embed, "_AVAILABLE", None)
    monkeypatch.setattr(memory_embed, "_MISSING_DEPENDENCY", False)
    monkeypatch.setattr(memory_embed, "_LAST_FAIL_TIME", None)
    monkeypatch.setattr(memory_embed, "_LAST_FAIL_MODEL", None)
    monkeypatch.setattr(memory_embed, "_LOAD_TASK", None)
    monkeypatch.setattr(memory_embed, "_LOAD_TASK_MODEL", None)
    monkeypatch.delenv("CRAB_MEMORY_EMBEDDING", raising=False)
    monkeypatch.delenv("HF_ENDPOINT", raising=False)
    yield
    task = memory_embed._LOAD_TASK
    if task is not None and not task.done():
        task.cancel()


class _FakeVec:
    def astype(self, _dtype):
        return [1.0, 0.0]


class _FakeModel:
    def encode(self, text, normalize_embeddings=True):
        return _FakeVec()


@pytest.mark.asyncio
async def test_cold_download_is_non_blocking_for_hot_path(monkeypatch: pytest.MonkeyPatch):
    started = asyncio.Event()
    release = asyncio.Event()
    backfills = []

    monkeypatch.setattr(memory_embed, "_is_cached_locally", lambda _name: False)

    async def fake_to_thread(fn, *args, **kwargs):
        if fn is memory_embed._load_model_sync:
            started.set()
            await release.wait()
            return _FakeModel()
        return fn(*args, **kwargs)

    async def fake_backfill():
        backfills.append(True)

    monkeypatch.setattr(memory_embed.asyncio, "to_thread", fake_to_thread)
    monkeypatch.setattr(memory_embed, "_backfill_after_download", fake_backfill)

    # Hot path returns immediately without blocking on the cold download.
    assert await memory_embed._ensure_model(wait=False, schedule_backfill=True) is False
    await started.wait()

    # Subsequent hot-path call while still downloading also returns immediately.
    assert await memory_embed._ensure_model(wait=False, schedule_backfill=True) is False

    # Finish background download; next call succeeds immediately.
    release.set()
    assert await memory_embed.warmup() is True
    assert await memory_embed._ensure_model(wait=False) is True
    await asyncio.sleep(0)
    assert len(backfills) == 1


@pytest.mark.asyncio
async def test_cached_model_loads_synchronously_on_hot_path(monkeypatch: pytest.MonkeyPatch):
    monkeypatch.setattr(memory_embed, "_is_cached_locally", lambda _name: True)
    monkeypatch.setattr(memory_embed, "_load_model_sync", lambda _name: _FakeModel())

    assert await memory_embed._ensure_model(wait=False) is True
    assert memory_embed._MODEL is not None


@pytest.mark.asyncio
async def test_retry_cooldown_allows_recovery_after_transient_failure(monkeypatch: pytest.MonkeyPatch):
    attempts = 0

    def flaky_load(_name: str):
        nonlocal attempts
        attempts += 1
        if attempts == 1:
            raise OSError("network unreachable")
        return _FakeModel()

    monkeypatch.setattr(memory_embed, "_is_cached_locally", lambda _name: False)
    monkeypatch.setattr(memory_embed, "_load_model_sync", flaky_load)
    monkeypatch.setattr(memory_embed, "_RETRY_COOLDOWN_SECONDS", 60.0)

    assert await memory_embed.warmup() is False
    assert attempts == 1

    # Inside cooldown window: no second attempt.
    assert await memory_embed.warmup() is False
    assert attempts == 1

    # After cooldown expires: retries and succeeds.
    monkeypatch.setattr(memory_embed, "_LAST_FAIL_TIME", memory_embed._LAST_FAIL_TIME - 120.0)
    assert await memory_embed.warmup() is True
    assert attempts == 2


@pytest.mark.asyncio
async def test_missing_dependency_disables_permanently(monkeypatch: pytest.MonkeyPatch):
    attempts = 0

    def missing(_name: str):
        nonlocal attempts
        attempts += 1
        raise ImportError("No module named 'sentence_transformers'")

    monkeypatch.setattr(memory_embed, "_is_cached_locally", lambda _name: False)
    monkeypatch.setattr(memory_embed, "_load_model_sync", missing)

    assert await memory_embed.warmup() is False
    assert memory_embed._MISSING_DEPENDENCY is True
    assert await memory_embed.warmup() is False
    assert attempts == 1


def test_load_model_sync_falls_back_to_hf_mirror(monkeypatch: pytest.MonkeyPatch):
    st_calls = []
    snapshot_calls = []

    class FakeST:
        def __init__(self, model_name, local_files_only=False):
            st_calls.append((model_name, local_files_only))
            if model_name == "/tmp/mirror-model" and local_files_only:
                return
            raise OSError("huggingface.co unreachable")

    fake_st_mod = types.ModuleType("sentence_transformers")
    fake_st_mod.SentenceTransformer = FakeST

    fake_hf_mod = types.ModuleType("huggingface_hub")

    def fake_snapshot_download(repo_id, endpoint=None):
        snapshot_calls.append((repo_id, endpoint))
        return "/tmp/mirror-model"

    fake_hf_mod.snapshot_download = fake_snapshot_download

    monkeypatch.setitem(sys.modules, "sentence_transformers", fake_st_mod)
    monkeypatch.setitem(sys.modules, "huggingface_hub", fake_hf_mod)
    monkeypatch.setattr(memory_embed, "_configured_web_proxy", lambda: "")

    model = memory_embed._load_model_sync("BAAI/bge-small-zh-v1.5")
    assert isinstance(model, FakeST)
    assert st_calls == [
        ("BAAI/bge-small-zh-v1.5", True),
        ("BAAI/bge-small-zh-v1.5", False),
        ("/tmp/mirror-model", True),
    ]
    assert snapshot_calls == [("BAAI/bge-small-zh-v1.5", memory_embed._HF_MIRROR_ENDPOINT)]


def test_frozen_default_uses_bundled_encoder_without_hub(monkeypatch, tmp_path):
    from crabagent.core import desktop_bge

    monkeypatch.setattr(sys, 'frozen', True, raising=False)
    monkeypatch.setattr(sys, '_MEIPASS', str(tmp_path), raising=False)
    monkeypatch.setattr(desktop_bge, 'DesktopBGE', lambda directory: directory)
    assert memory_embed._is_cached_locally(memory_embed._MODEL_NAME)
    assert memory_embed._load_model_sync(memory_embed._MODEL_NAME) == tmp_path / 'memory_bge'
    assert memory_embed._bundled_bge('other-model') is None


async def test_desktop_bge_real_fusion_when_exported(monkeypatch):
    """Run with CRAB_TEST_BGE_DIR pointing at the exported memory_bge directory."""
    import os
    from pathlib import Path

    from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

    from crabagent.core import database as d
    from crabagent.core.agent.session_memory import SessionMemory

    path = os.getenv('CRAB_TEST_BGE_DIR')
    if not path:
        pytest.skip('requires exported desktop BGE')
    monkeypatch.setattr(memory_embed, '_bundled_bge', lambda _: Path(path))
    engine = create_async_engine('sqlite+aiosqlite:///:memory:')
    sessions = async_sessionmaker(engine, expire_on_commit=False)
    monkeypatch.setattr(d, 'async_session_factory', sessions)
    try:
        async with engine.begin() as conn:
            for tab in (d.AgentMemory, d.MemoryEmbedding):
                await conn.run_sync(tab.__table__.create)
        async with sessions.begin() as db:
            for i, text in enumerate(['苹果手机没有声音怎么办', '厨房炒菜的做法', '苹果手机没有声音怎么办']):
                db.add(d.AgentMemory(id=i+1, memory_type='team', user_id=1, key=f'topic{i}', content=text,
                                     scope='' if i == 2 else 'global', agent_name='researcher' if i == 2 else ''))
            db.add(d.MemoryEmbedding(memory_id=1, model_name='old', embedding='AAAA'))
        assert await memory_embed.warmup()
        assert await d.agent_memory_backfill_embeddings() == 3
        assert await d.agent_memory_backfill_embeddings() == 0
        async with sessions() as db:
            memory = SessionMemory(1, 0, 'main', '/x')
            trace = {}
            results = await memory.fresh_turn(db, 'iPhone 无声故障', 'coder', trace=trace)
            assert [row.key for row, _ in results] == ['topic0']
            assert not trace[1]['terms'] and trace[1]['similarity'] >= 0.70
            assert not await memory.fresh_turn(db, '进度写一下文档，明天继续', 'coder')
            assert not await memory.fresh_turn(db, '/tmp/docs/memory-progress-2026-12-17.md 看一下这个', 'coder')
    finally:
        await engine.dispose()
