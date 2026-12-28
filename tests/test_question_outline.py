import json
from types import SimpleNamespace

import pytest
from fastapi import HTTPException

from crabagent.core.database import Message
from crabagent.serve.api.message import message_page, question_outline


async def test_outline_is_scoped_bounded_and_navigable(sessions):
    async with sessions() as db:

        def multimodal(text):
            return json.dumps(
                [
                    {"type": "text", "text": text},
                    {"type": "image_url", "image_url": {"url": "data:image/png;base64," + "A" * 5000}},
                ],
                ensure_ascii=False,
            )

        for mid, role, content in [
            (5, "assistant", "not a question"),
            (6, "user", "长" * 900),
            (7, "user", multimodal("问一下这张图")),
            (8, "user", multimodal("Visual output returned by tool `read`. Inspect it directly.")),
            (9, "user", "branch B"),
            (10, "task_result", "done"),
        ]:
            db.add(
                Message(
                    id=mid,
                    conversation_id=1,
                    sequence=5,
                    role=role,
                    content=content,
                    branch_id="b" if mid == 9 else "main",
                    compressed=True,
                )
            )
        await db.commit()
        args = dict(db=db, session_id="s", user=SimpleNamespace(id=7))
        points = await question_outline(**args)
        assert [p["id"] for p in points] == [1, 2, 3, 4, 6, 7]
        assert points[-1]["preview"] == "问一下这张图"
        assert len(points[-2]["preview"]) == 101
        assert "base64" not in str(points)
        assert [p["id"] for p in await question_outline(**args, branch="b")] == [9]
        page = await message_page(**args, after="5:6", limit=2)
        assert page["messages"][0]["id"] == 7 and page["has_more"]
        with pytest.raises(HTTPException) as exc:
            await question_outline(session_id="s", db=db, user=SimpleNamespace(id=8))
        assert exc.value.status_code == 403


async def test_turn_workload_and_incremental_refresh(sessions):
    async with sessions() as db:
        for seq, role, content in [
            (5, "assistant", "答" * 7500),
            (6, "tool", "data:image/png;base64," + "X" * 5000),
            (7, "tool", "result"),
            (
                8,
                "stats",
                json.dumps({"elapsed_seconds": 23.52, "iterations": 4, "tool_count": 2, "molt_changes": "a" * 900}),
            ),
            (9, "user", "next"),
            (10, "assistant", "OK"),
        ]:
            db.add(Message(conversation_id=1, sequence=seq, role=role, content=content))
        await db.commit()
        args = dict(session_id="s", user=SimpleNamespace(id=7), db=db)
        rows = await question_outline(**args)
        assert (rows[-2]["reply_chars"], rows[-2]["tool_calls"], rows[-2]["result_chars"]) == (6000, 2, 6)
        assert (rows[-2]["iterations"], rows[-2]["elapsed"]) == (4, 23.5)
        assert rows[-1]["reply_chars"] == 2 and rows[-1]["tool_calls"] == 0
        assert await question_outline(**args, since=4) == rows[-2:]


async def test_visual_replies_belong_to_original_turn(sessions):
    marker = "Visual output returned by tool `image_edit`. Inspect it directly."
    image = {"type": "image_url", "image_url": {"url": "data:image/png;base64," + "A" * 6000}}
    async with sessions() as db:
        for seq, role, text in [
            (5, "user", "draw"),
            (6, "assistant", "before"),
            (7, "tool", "ok"),
            (8, "screenshot", "image.png"),
            (9, "user", json.dumps([{"type": "text", "visual_call_id": "call_1", "text": marker}, image, image])),
            (10, "assistant", "after"),
            (11, "tool", "ok"),
            (12, "user", json.dumps([{"type": "text", "text": marker}, image])),
            (13, "stats", json.dumps({"tool_count": 2, "elapsed_seconds": 98.1, "iterations": 3})),
            (14, "user", json.dumps([image])),
            (15, "assistant", "next"),
            (16, "user", json.dumps([{"type": "text", "text": marker}])),
        ]:
            db.add(Message(conversation_id=1, sequence=seq, role=role, content=text))
        await db.commit()
        args = dict(db=db, session_id="s", user=SimpleNamespace(id=7))
        turns = await question_outline(**args, since=5)
        assert [t["preview"] for t in turns] == ["draw", "", marker]
        assert [t["visual_outputs"] for t in turns] == [2, 0, 0]
        assert turns[0]["reply_chars"] == len("beforeafter")
        assert (turns[0]["tool_calls"], turns[0]["iterations"], turns[0]["elapsed"]) == (2, 3, 98.1)
        assert turns[1]["reply_chars"] == 4
        assert (await question_outline(**args))[-3:] == turns
