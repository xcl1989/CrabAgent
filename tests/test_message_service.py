from __future__ import annotations

import json

import pytest
from sqlalchemy import create_engine

from crabagent.core.database import Base, Message
from crabagent.serve.services import message as message_service


def _make_msg(**kwargs):
    return Message(**kwargs)


def test_message_to_dict_handles_compressed_role_and_json_content():
    msg = _make_msg(conversation_id=1, sequence=1, role="compress", content="summary text")
    d = message_service.message_to_dict(msg)
    assert d["role"] == "user"
    assert d["content"] == "summary text"


def test_message_to_dict_flattens_task_result_card_for_llm():
    payload = {
        "task_id": 22,
        "title": "预算报告",
        "status": "done",
        "verification_status": "passed",
    }
    msg = _make_msg(
        conversation_id=1,
        sequence=9,
        role="task_result",
        content=json.dumps(payload, ensure_ascii=False),
    )
    d = message_service.message_to_dict(msg)
    assert d["role"] == "user"
    assert "[任务结果卡片]" in d["content"]
    assert "预算报告" in d["content"]
    assert "已完成" in d["content"]


def test_message_to_response_preserves_task_result_role():
    payload = {"task_id": 1, "title": "T", "status": "failed"}
    msg = _make_msg(conversation_id=1, sequence=10, role="task_result", content=json.dumps(payload))
    d = message_service.message_to_response(msg)
    assert d["role"] == "task_result"


def test_message_to_dict_parses_list_content_json():
    msg = _make_msg(
        conversation_id=1,
        sequence=2,
        role="tool",
        content=json.dumps([{"type": "text", "text": "hello"}]),
    )
    d = message_service.message_to_dict(msg)
    assert isinstance(d["content"], list)
    assert d["content"][0]["text"] == "hello"


@pytest.mark.parametrize(
    "raw_json",
    [
        '[{"id": 1, "name": "alpha"}]',
        '["file_a.py", "file_b.py"]',
        "[]",
    ],
)
def test_message_to_dict_keeps_plain_json_array_tool_output_as_string(raw_json):
    """Tool outputs that happen to be JSON arrays must stay strings so reloading
    history preserves the exact wire payload and prompt-cache prefix."""
    msg = _make_msg(
        conversation_id=1,
        sequence=2,
        role="tool",
        content=raw_json,
    )
    d = message_service.message_to_dict(msg)
    assert d["content"] == raw_json
    assert isinstance(d["content"], str)


def test_message_to_dict_parses_tool_calls_json():
    msg = _make_msg(
        conversation_id=1,
        sequence=3,
        role="assistant",
        content="",
        tool_calls=json.dumps([{"id": "c1", "type": "function", "function": {"name": "x"}}]),
    )
    d = message_service.message_to_dict(msg)
    assert d["tool_calls"][0]["id"] == "c1"


def test_message_to_response_inlines_screenshot(tmp_path):
    img = tmp_path / "shot.png"
    img.write_bytes(b"\x89PNG\r\n\x1a\n\x00\x00")
    msg = _make_msg(conversation_id=1, sequence=4, role="screenshot", content=str(img))
    # With strip_images=True (default), image data is not inlined
    d = message_service.message_to_response(msg)
    assert d.get("has_images") is True
    assert "image_data" not in d
    # With strip_images=False, image data is inlined
    d = message_service.message_to_response(msg, strip_images=False)
    assert d["image_data"].startswith("data:image/png;base64,")


def test_message_to_response_handles_screenshot_missing_file():
    msg = _make_msg(conversation_id=1, sequence=5, role="screenshot", content="/nope.png")
    d = message_service.message_to_response(msg)
    assert "image_data" not in d


def test_strip_base64_images_from_user_content():
    """User message with embedded base64 image should be stripped in list view."""
    big_b64 = "A" * 10000  # simulate large base64 data
    content = json.dumps([
        {"type": "text", "text": "看这张图"},
        {"type": "image_url", "image_url": {"url": f"data:image/png;base64,{big_b64}"}},
    ])
    msg = _make_msg(conversation_id=1, sequence=6, role="user", content=content)
    d = message_service.message_to_response(msg, strip_images=True)
    assert d.get("has_images") is True
    assert big_b64 not in d["content"]  # base64 data stripped
    # Text content preserved
    assert "看这张图" in d["content"]


def test_strip_base64_images_no_images():
    """Messages without images should be unaffected."""
    msg = _make_msg(conversation_id=1, sequence=7, role="user", content="hello world")
    d = message_service.message_to_response(msg, strip_images=True)
    assert d["content"] == "hello world"
    assert "has_images" not in d


@pytest.mark.asyncio
async def test_save_message_persists_via_async_session():
    engine = create_engine("sqlite:///:memory:")
    Base.metadata.create_all(engine)

    class FakeAsyncSession:
        def __init__(self):
            from sqlalchemy.orm import Session as SyncSession

            self._sync = SyncSession(engine)

        async def __aenter__(self):
            return self._sync

        async def __aexit__(self, *a):
            return False

        async def commit(self):
            self._sync.commit()

        async def refresh(self, obj):
            self._sync.refresh(obj)

        def add(self, obj):
            self._sync.add(obj)

    db = FakeAsyncSession()

    msg = await message_service.save_message(
        db=db,
        conversation_id=1,
        sequence=1,
        role="user",
        content="hi",
    )

    assert msg.id is not None
    assert msg.content == "hi"


def test_save_message_signature_has_expected_params():
    import inspect

    sig = inspect.signature(message_service.save_message)
    assert "conversation_id" in sig.parameters
    assert "branch_id" in sig.parameters
    assert "reasoning_content" in sig.parameters



def test_chat_cursor_filters_before_limit_and_breaks_sequence_ties():
    from sqlalchemy.orm import Session

    from crabagent.serve.api.message import _page_query

    engine = create_engine('sqlite://')
    Message.__table__.create(engine)
    with Session(engine) as db:
        for i in range(1, 206):
            db.add(Message(id=i, conversation_id=1, sequence=i // 3, compressed=True,
                           role='experience' if i == 204 else 'user',
                           branch_id='other' if i == 205 else 'main'))
        db.commit()

        def ids(cursor=None, forward=False):
            return [m.id for m in db.scalars(_page_query(1, 'main', cursor, forward, 100))]

        assert ids() == list(range(203, 102, -1))
        assert ids((104 // 3, 104)) == list(range(103, 2, -1))
        assert ids((4 // 3, 4)) == [3, 2, 1]
        assert ids((103 // 3, 103), True) == list(range(104, 204))
        assert ids((203 // 3, 203), True) == []


async def test_display_page_contract(sessions):
    from types import SimpleNamespace

    from fastapi import HTTPException

    from crabagent.serve.api.message import message_page

    async with sessions() as db:
        params = dict(session_id='s', user=SimpleNamespace(id=7), db=db, limit=2)
        latest = await message_page(**params)
        assert latest['has_more'] and latest['branch'] == 'main'
        assert [m['id'] for m in latest['messages']] == [3, 4]
        earlier = await message_page(**params, before='3:3')
        assert not earlier['has_more']
        assert [m['id'] for m in earlier['messages']] == [1, 2]
        assert not (await message_page(**params, after='4:4'))['messages']
        for query in ({'after': 'bad'}, {'before': '3:3', 'after': '2:2'}):
            with pytest.raises(HTTPException) as error:
                await message_page(**params, **query)
            assert error.value.status_code == 422
