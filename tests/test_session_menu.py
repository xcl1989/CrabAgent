"""Session menu: rename / pin / archive / duplicate.

Covers the service + API layer behind the sidebar "..." menu. The frontend
has its own interaction tests in SessionList.menu.test.tsx.
"""

from __future__ import annotations

import pytest
from fastapi import HTTPException

from crabagent.core.database import Conversation, ConversationMemoryAnchor, ConversationMemoryInjection, Message
from crabagent.serve.services import conversation as conv_svc
from crabagent.serve.services.session_copy import duplicate_conversation


@pytest.fixture
async def factory(tmp_path):
    from sqlalchemy.ext.asyncio import async_sessionmaker, create_async_engine

    from crabagent.core import database

    engine = create_async_engine(f"sqlite+aiosqlite:///{tmp_path / 'menu.db'}")
    async with engine.begin() as conn:
        await conn.run_sync(database.Base.metadata.create_all)
    yield async_sessionmaker(engine, expire_on_commit=False)
    await engine.dispose()


async def _mk_conv(db, user_id: int = 1, **kw) -> Conversation:
    import uuid

    conv = Conversation(session_id=uuid.uuid4().hex[:16], user_id=user_id, **kw)
    db.add(conv)
    await db.commit()
    await db.refresh(conv)
    return conv


async def _mk_msg(db, conv_id, seq, role="user", branch="main", parent_id=None, content=None) -> Message:
    msg = Message(
        conversation_id=conv_id,
        sequence=seq,
        role=role,
        content=content or f"{role}-{seq}",
        branch_id=branch,
        parent_id=parent_id,
    )
    db.add(msg)
    await db.commit()
    await db.refresh(msg)
    return msg


# ── Pin ─────────────────────────────────────────────────────────────────────


async def test_pinned_session_sorts_first_even_when_older(factory):
    async with factory() as db:
        old_pinned = await _mk_conv(db, title="old pinned", pinned=True)
        fresh = await _mk_conv(db, title="fresh")
        # Make the pinned one strictly older.
        import datetime as _dt

        from sqlalchemy import update

        await db.execute(
            update(Conversation).where(Conversation.id == old_pinned.id).values(updated_at=_dt.datetime(2000, 1, 1))
        )
        await db.commit()

        rows = await conv_svc.list_conversations(db, 1)
        assert [r.session_id for r in rows] == [old_pinned.session_id, fresh.session_id]


async def test_unpinned_sessions_keep_recent_first_order(factory):
    async with factory() as db:
        a = await _mk_conv(db, title="a")
        b = await _mk_conv(db, title="b")
        rows = await conv_svc.list_conversations(db, 1)
        assert [r.session_id for r in rows] == [b.session_id, a.session_id]


# ── Archive ──────────────────────────────────────────────────────────────────


async def test_archived_hidden_by_default_and_shown_with_flag(factory):
    async with factory() as db:
        visible = await _mk_conv(db, title="visible")
        hidden = await _mk_conv(db, title="hidden", archived=True)

        rows = await conv_svc.list_conversations(db, 1)
        assert [r.session_id for r in rows] == [visible.session_id]

        rows = await conv_svc.list_conversations(db, 1, include_archived=True)
        assert {r.session_id for r in rows} == {visible.session_id, hidden.session_id}


async def test_archive_filter_is_scoped_to_user(factory):
    async with factory() as db:
        mine = await _mk_conv(db, title="mine")
        await _mk_conv(db, user_id=2, title="theirs", archived=True)
        rows = await conv_svc.list_conversations(db, 1, include_archived=True)
        assert [r.session_id for r in rows] == [mine.session_id]


# ── Rename ───────────────────────────────────────────────────────────────────


async def test_rename_marks_title_source_manual(factory):
    async with factory() as db:
        conv = await _mk_conv(db, title="first message ...")
        # Stripping happens in the API layer (_normalize_title); the service stores what it is given.
        out = await conv_svc.update_conversation(db, conv.session_id, title="项目周报", title_source="manual")
        assert out.title == "项目周报"
        assert out.title_source == "manual"


async def test_manual_title_is_sticky_against_automatic_writers(factory):
    async with factory() as db:
        conv = await _mk_conv(db, title="short", title_source="manual")
        # The first-message fallback / title middleware path: passes only `title`.
        out = await conv_svc.update_conversation(db, conv.session_id, title="auto generated")
        assert out.title == "short"


async def test_automatic_writer_still_works_on_auto_titles(factory):
    async with factory() as db:
        conv = await _mk_conv(db, title="first message ...")
        out = await conv_svc.update_conversation(db, conv.session_id, title="auto generated")
        assert out.title == "auto generated"


def test_title_validation():
    from crabagent.serve.api.session import _normalize_title

    assert _normalize_title("  ok  ") == "ok"
    with pytest.raises(HTTPException) as ei:
        _normalize_title("   ")
    assert ei.value.status_code == 400
    with pytest.raises(HTTPException) as ei:
        _normalize_title("x" * 201)
    assert ei.value.status_code == 400


# ── Duplicate ────────────────────────────────────────────────────────────────


async def test_duplicate_copies_settings_and_active_branch_messages(factory):
    async with factory() as db:
        src = await _mk_conv(
            db,
            title="源会话",
            workspace="/w",
            model="gpt-4o",
            provider="openai",
            agent="coder",
            system_prompt="sp",
            prompt_locale="zh-CN",
            pinned=True,
        )
        u1 = await _mk_msg(db, src.id, 1, "user")
        a1 = await _mk_msg(db, src.id, 2, "assistant", parent_id=u1.id)
        await _mk_msg(db, src.id, 3, "user", parent_id=a1.id)

        copy = await duplicate_conversation(db, src, 1)

        assert copy.session_id != src.session_id
        assert copy.title == "源会话 (副本)"
        assert copy.title_source == "manual"
        assert copy.pinned is False
        assert copy.archived is False
        assert copy.active_branch == "main"
        assert (copy.workspace, copy.model, copy.provider, copy.agent) == ("/w", "gpt-4o", "openai", "coder")
        assert (copy.system_prompt, copy.prompt_locale) == ("sp", "zh-CN")

        msgs = (
            await db.execute(
                Message.__table__.select().where(Message.conversation_id == copy.id).order_by(Message.sequence)
            )
        ).fetchall()
        assert len(msgs) == 3
        assert {m.branch_id for m in msgs} == {"main"}
        assert [m.sequence for m in msgs] == [1, 2, 3]
        # parent chain rebuilt against the new ids
        assert msgs[0].parent_id is None
        assert msgs[1].parent_id == msgs[0].id
        assert msgs[2].parent_id == msgs[1].id


async def test_duplicate_only_clones_active_branch(factory):
    async with factory() as db:
        src = await _mk_conv(db, title="multi", active_branch="b2")
        await _mk_msg(db, src.id, 1, "user", branch="main")
        await _mk_msg(db, src.id, 2, "assistant", branch="main")
        await _mk_msg(db, src.id, 3, "user", branch="b2")

        copy = await duplicate_conversation(db, src, 1)

        rows = (await db.execute(Message.__table__.select().where(Message.conversation_id == copy.id))).fetchall()
        assert len(rows) == 1
        assert rows[0].content == "user-3"


async def test_duplicate_without_deep_skips_messages(factory):
    async with factory() as db:
        src = await _mk_conv(db, title="shallow")
        await _mk_msg(db, src.id, 1, "user")

        copy = await duplicate_conversation(db, src, 1, deep=False)

        rows = (await db.execute(Message.__table__.select().where(Message.conversation_id == copy.id))).fetchall()
        assert rows == []


async def test_duplicate_copies_memory_anchors_for_user_messages(factory):
    async with factory() as db:
        src = await _mk_conv(db, title="mem")
        u1 = await _mk_msg(db, src.id, 1, "user")
        a1 = await _mk_msg(db, src.id, 2, "assistant", parent_id=u1.id)
        u2 = await _mk_msg(db, src.id, 3, "user", parent_id=a1.id)

        db.add(
            ConversationMemoryAnchor(
                conversation_id=src.id, branch_id="main", anchor_message_id=u1.id, first_admission_recorded=True
            )
        )
        db.add(
            ConversationMemoryAnchor(
                conversation_id=src.id, branch_id="main", anchor_message_id=u2.id, first_admission_recorded=False
            )
        )
        db.add(
            ConversationMemoryInjection(
                conversation_id=src.id,
                branch_id="main",
                anchor_message_id=u1.id,
                memory_uid="m-1",
                content_revision=1,
                visibility_epoch=0,
                ordinal=0,
                snapshot_payload="{}",
                token_count_estimate=3,
                admitted=True,
            )
        )
        await db.commit()

        copy = await duplicate_conversation(db, src, 1)

        copy_user_msgs = (
            await db.execute(
                Message.__table__.select()
                .where(Message.conversation_id == copy.id, Message.role == "user")
                .order_by(Message.sequence)
            )
        ).fetchall()
        anchors = (
            await db.execute(
                ConversationMemoryAnchor.__table__.select().where(ConversationMemoryAnchor.conversation_id == copy.id)
            )
        ).fetchall()
        assert {a.anchor_message_id for a in anchors} == {m.id for m in copy_user_msgs}
        # Unsent batches close empty; admitted ones are not cloned.
        assert all(a.first_admission_recorded for a in anchors)

        injections = (
            await db.execute(
                ConversationMemoryInjection.__table__.select().where(
                    ConversationMemoryInjection.conversation_id == copy.id
                )
            )
        ).fetchall()
        assert len(injections) == 1
        assert injections[0].anchor_message_id == copy_user_msgs[0].id
        assert injections[0].memory_uid == "m-1"


async def test_copy_suffix_follows_prompt_locale(factory):
    from crabagent.serve.services.session_copy import _copy_suffix

    assert _copy_suffix("zh-CN") == "副本"
    assert _copy_suffix("zh") == "副本"
    assert _copy_suffix("en") == "copy"
    assert _copy_suffix("") == "copy"


# ── Title middleware guard ───────────────────────────────────────────────────


async def test_title_middleware_skips_manual_titles(monkeypatch, factory):
    """Even a 'default-looking' manual title must not be regenerated."""
    from pathlib import Path

    from crabagent.core import database
    from crabagent.core.agent.context import AgentContext
    from crabagent.core.agent.middlewares import title_middleware as tm

    async with factory() as db:
        conv = await _mk_conv(db, title="你好", title_source="manual", auto_titled=False)

    # "你好" is treated as a default-looking title so the only thing standing
    # between the regenerator and the user's title is title_source == "manual".
    monkeypatch.setattr(tm, "_is_default_title", lambda t: True, raising=False)

    # Patch create_task only for the duration of the middleware call. The
    # synchronous DB check inside the middleware uses `async with`, whose
    # __aexit__ also goes through asyncio.create_task in aiosqlite; we must not
    # touch those or the pooled connection never gets returned.
    scheduled: list[object] = []
    real_create_task = tm.asyncio.create_task

    def _capture(coro, **kw):
        if getattr(getattr(coro, "cr_code", None), "co_name", "") == "_title_in_background":
            scheduled.append(coro)
            return None
        return real_create_task(coro, **kw)

    ctx = AgentContext(workspace=Path.cwd())
    ctx.metadata["session_id"] = conv.session_id
    ctx.metadata["_resolved_model"] = "gpt-4o"
    ctx.messages = [
        {"role": "user", "content": "你好"},
        {"role": "assistant", "content": "你好！有什么可以帮你"},
    ]

    import asyncio as _aio

    monkeypatch.setattr(database, "async_session_factory", factory)
    monkeypatch.setattr(tm.asyncio, "create_task", _capture)
    try:
        await tm.TitleMiddleware().on_conversation_end(ctx)
    finally:
        monkeypatch.setattr(tm.asyncio, "create_task", real_create_task)
        monkeypatch.undo()
    assert scheduled == []
    # Give aiosqlite's close task a tick so the pooled connection is returned.
    await _aio.sleep(0)
