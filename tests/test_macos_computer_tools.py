"""M1 tests for the macOS computer-use Python tools."""

from __future__ import annotations

import json
from types import SimpleNamespace

import pytest

from crabagent.core.agent.tools import macos_computer
from crabagent.core.computer.session import ComputerSession


def context():
    metadata: dict = {"_macos_batch_observation": (7, 42, macos_computer.time.monotonic())}
    return SimpleNamespace(metadata=metadata, confirm_callback=None)


def fresh_context():
    ctx = context()
    ctx.metadata.pop("_macos_batch_observation")
    return ctx


@pytest.mark.asyncio
async def test_windows_lists_and_records(monkeypatch):
    seen = {}

    async def bridge(command, payload, context=None):
        seen["command"] = command
        return {"ok": True, "windows": [{"windowId": 1, "pid": 2, "bundleId": "com.apple.TextEdit"}]}

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    result = json.loads(await macos_computer.macos_windows(context=context()))
    assert result["windows"][0]["bundleId"] == "com.apple.TextEdit"
    assert seen["command"] == "macos_windows"


@pytest.mark.asyncio
async def test_observe_relays_window(monkeypatch):
    captured = {}

    async def bridge(command, payload, context=None):
        captured.update(command=command, payload=payload)
        return {"ok": True, "nodes": [{"role": "AXWindow"}]}

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    result = json.loads(await macos_computer.macos_observe(7, 42, context=context()))
    assert captured == {"command": "macos_observe", "payload": {"windowId": 7, "pid": 42}}
    assert result["nodes"][0]["role"] == "AXWindow"


@pytest.mark.asyncio
async def test_capture_returns_image_result(monkeypatch):
    async def bridge(command, payload, context=None):
        assert command == "macos_capture" and payload == {"windowId": 7}
        return {"ok": True, "windowId": 7, "pid": 42, "dataUrl": "data:image/jpeg;base64,QQ", "mime": "image/jpeg"}

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    result = await macos_computer.macos_capture(7, context=context())
    assert result[1]["image_url"]["url"] == "data:image/jpeg;base64,QQ"
    assert "dataUrl" not in result[0]["text"]


@pytest.mark.asyncio
async def test_input_requires_prior_observation(monkeypatch):
    monkeypatch.setattr(macos_computer, "_call_bridge", lambda *a, **k: pytest.fail("bridge reached"))
    with pytest.raises(RuntimeError, match="STALE_OBSERVATION"):
        await macos_computer.macos_click(7, 42, 10, 10, context=fresh_context())


@pytest.mark.asyncio
async def test_click_passes_window_and_coords(monkeypatch):
    captured = {}

    async def bridge(command, payload, context=None):
        captured.update(command=command, payload=payload)
        return {"ok": True, "clicked": {"x": 10, "y": 10}}

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    ctx = context()
    await macos_computer.macos_click(7, 42, 10, 10, context=ctx)
    assert captured["command"] == "macos_click"
    assert captured["payload"] == {"windowId": 7, "pid": 42, "x": 10, "y": 10}


@pytest.mark.asyncio
async def test_type_truncates_and_scroll_clamps(monkeypatch):
    captured = []

    async def bridge(command, payload, context=None):
        captured.append((command, payload))
        return {"ok": True}

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    await macos_computer.macos_type(7, "中" * 9000, context=context())
    await macos_computer.macos_scroll(7, 99999, context=context())
    assert captured[0][1]["text"] == "中" * 9000
    assert len(captured[0][1]["text"]) == 9000
    assert captured[1][1]["amount"] == 2000


@pytest.mark.asyncio
async def test_scroll_passes_optional_spot(monkeypatch):
    captured = {}

    async def bridge(command, payload, context=None):
        captured.update(command=command, payload=payload)
        return {"ok": True}

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    await macos_computer.macos_scroll(7, -300, context=context(), x=500, y=600)
    assert captured["payload"] == {"windowId": 7, "pid": 42, "amount": -300, "x": 500, "y": 600}


@pytest.mark.asyncio
async def test_failure_counts_budget_and_reraises(monkeypatch):
    async def bridge(command, payload, context=None):
        raise RuntimeError("permission denied: accessibility not granted")

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    ctx = context()
    with pytest.raises(RuntimeError, match="permission denied"):
        await macos_computer.macos_observe(7, 42, context=ctx)
    assert ctx.metadata["_computer_session"].failures == 1


@pytest.mark.asyncio
async def test_allow_flow_adds_app_and_requires_fresh_observation(monkeypatch):
    calls = []

    async def bridge(command, payload, context=None):
        calls.append((command, payload))
        if command == "macos_click":
            click_count = len([c for c in calls if c[0] == "macos_click"])
            if click_count == 1:
                return {"ok": False, "error": "precondition failed: APP_NOT_ALLOWLISTED: com.apple.TextEdit"}
            return {"ok": True, "clicked": {"x": 10, "y": 10}}
        return {"ok": True}

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)

    async def approve(_name, args):
        assert args["bundleId"] == "com.apple.TextEdit"
        return True

    ctx = context()
    ctx.confirm_callback = approve
    result = json.loads(await macos_computer.macos_click(7, 42, 10, 10, context=ctx))
    assert result["needs_observation"] is True
    assert [c for c, _ in calls] == ["macos_click", "macos_allow_app"]
    assert calls[1][1] == {"bundleId": "com.apple.TextEdit"}


@pytest.mark.asyncio
async def test_allow_flow_denial_blocks_without_retry(monkeypatch):
    calls = []

    async def bridge(command, payload, context=None):
        calls.append(command)
        if command == "macos_click":
            return {"ok": False, "error": "precondition failed: APP_NOT_ALLOWLISTED: com.apple.Calc"}
        return {"ok": True}

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)

    async def deny(_name, _args):
        return False

    ctx = context()
    result = json.loads(await macos_computer.macos_click(7, 42, 10, 10, context=ctx))
    assert result["status"] == "blocked"
    assert calls == ["macos_click"]


@pytest.mark.asyncio
async def test_allow_flow_without_callback_blocks(monkeypatch):
    async def bridge(command, payload, context=None):
        if command == "macos_click":
            return {"ok": False, "error": "precondition failed: APP_NOT_ALLOWLISTED: com.apple.Calc"}
        return {"ok": True}

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    result = json.loads(await macos_computer.macos_click(7, 42, 10, 10, context=context()))
    assert result["status"] == "blocked"


@pytest.mark.asyncio
async def test_observe_sets_input_precondition(monkeypatch):
    async def bridge(command, payload, context=None):
        assert command == "macos_observe"
        return {"ok": True, "nodes": [{"role": "AXWindow"}]}

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    ctx = fresh_context()
    await macos_computer.macos_observe(7, 42, context=ctx)
    assert ctx.metadata["_macos_batch_observation"][:2] == (7, 42)


@pytest.mark.asyncio
async def test_frontmost_flow_activates_without_replaying(monkeypatch):
    """Lost focus: restore the target app but do not dispatch the old action."""
    calls = []

    async def bridge(command, payload, context=None):
        calls.append((command, payload))
        if command == "macos_click":
            click_count = len([c for c in calls if c[0] == "macos_click"])
            if click_count == 1:
                return {
                    "ok": False,
                    "error": "precondition failed: WINDOW_NOT_FRONTMOST: com.tencent.xinWeChat",
                }
            return {"ok": True, "clicked": {"x": 10, "y": 10}}
        return {"ok": True}

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    ctx = context()
    result = json.loads(await macos_computer.macos_click(7, 42, 10, 10, context=ctx))
    assert result["needs_observation"] is True
    assert [c for c, _ in calls] == ["macos_click", "macos_activate"]
    assert calls[1][1] == {"bundleId": "com.tencent.xinWeChat"}


@pytest.mark.asyncio
async def test_frontmost_flow_surfaces_persistent_failure(monkeypatch):
    """If the retry still fails, the error is returned instead of looping."""
    calls = []

    async def bridge(command, payload, context=None):
        calls.append(command)
        if command == "macos_click":
            return {
                "ok": False,
                "error": "precondition failed: WINDOW_NOT_FRONTMOST: com.tencent.xinWeChat",
            }
        if command == "macos_activate":
            return {"ok": False, "error": "activation refused"}  # activation fails
        return {"ok": True}

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    result = json.loads(await macos_computer.macos_click(7, 42, 10, 10, context=context()))
    assert result["ok"] is False
    assert "WINDOW_NOT_FRONTMOST" in result["error"]
    assert calls.count("macos_click") == 1  # no second attempt when activation failed
    assert calls == ["macos_click", "macos_activate"]


@pytest.mark.asyncio
async def test_capture_sets_input_precondition(monkeypatch):
    async def bridge(command, payload, context=None):
        assert command == "macos_capture"
        return {"ok": True, "windowId": 7, "pid": 42, "dataUrl": "data:image/jpeg;base64,QQ"}

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    ctx = fresh_context()
    await macos_computer.macos_capture(7, context=ctx)
    assert ctx.metadata["_macos_batch_observation"][:2] == (7, 42)


@pytest.mark.asyncio
async def test_click_and_type_executes_in_order(monkeypatch):
    calls = []

    async def bridge(command, payload, context=None):
        calls.append((command, payload))
        return {"ok": True}

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    ctx = context()
    ctx.metadata["_macos_batch_observation"] = (7, 42, macos_computer.time.monotonic())
    result = json.loads(await macos_computer.macos_click_and_type(7, 42, 10, 20, "hello", ctx))
    assert [item[0] for item in calls] == ["macos_click", "macos_type"]
    assert calls[1][1]["text"] == "hello"
    assert result["needs_observation"] is True
    # The coordinate observation is spent; only a window-level entry remains, which
    # refuses further coordinate actions but still allows type / key / scroll.
    assert ctx.metadata["_macos_batch_observation"][3] == "coordinate_spent"


@pytest.mark.asyncio
async def test_separate_click_then_type_needs_no_reobserve(monkeypatch):
    # Regression: the model commonly calls macos_click (focus the field) and then
    # macos_type as two tool calls. Each action used to consume the observation, so the
    # second call always failed with STALE_OBSERVATION.
    calls = []

    async def bridge(command, payload, context=None):
        calls.append(command)
        return {"ok": True}

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    ctx = context()
    ctx.metadata["_macos_batch_observation"] = (7, 42, macos_computer.time.monotonic())
    await macos_computer.macos_click(7, 42, 10, 20, ctx)
    await macos_computer.macos_type(7, "hello", ctx)
    await macos_computer.macos_key(7, "return", ctx)
    await macos_computer.macos_scroll(7, -120, ctx)
    assert calls == ["macos_click", "macos_type", "macos_key", "macos_scroll"]
    assert ctx.metadata["_computer_session"].failures == 0
    # A second coordinate action still requires a fresh observation.
    with pytest.raises(RuntimeError, match="STALE_OBSERVATION"):
        await macos_computer.macos_click(7, 42, 11, 21, ctx)
    assert calls[-1] == "macos_scroll"


@pytest.mark.asyncio
async def test_stale_observation_does_not_trip_breaker(monkeypatch):
    # STALE_OBSERVATION is a coordination signal recovered by re-observing; it must not
    # count toward the 3-strike breaker (which would lock the macOS session for good).
    monkeypatch.setattr(macos_computer, "_call_bridge", lambda *a, **k: pytest.fail("bridge reached"))
    ctx = context()
    session = ctx.metadata.setdefault("_computer_session", ComputerSession())
    ctx.metadata.pop("_macos_batch_observation", None)
    for _ in range(4):
        with pytest.raises(RuntimeError, match="STALE_OBSERVATION"):
            await macos_computer.macos_type(7, "x", ctx)
    assert session.failures == 0

    # A real action failure is still counted.
    async def bridge(command, payload, context=None):
        raise RuntimeError("helper crashed")

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    ctx.metadata["_macos_batch_observation"] = (7, 42, macos_computer.time.monotonic())
    with pytest.raises(RuntimeError, match="helper crashed"):
        await macos_computer.macos_type(7, "x", ctx)
    assert session.failures == 1


@pytest.mark.asyncio
async def test_click_and_type_stops_on_denial(monkeypatch):
    calls = []

    async def bridge(command, payload, context=None):
        calls.append(command)
        return {"ok": False, "status": "blocked", "error": "denied"}

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    ctx = context()
    ctx.metadata["_macos_batch_observation"] = (7, 42, macos_computer.time.monotonic())
    result = json.loads(await macos_computer.macos_click_and_type(7, 42, 10, 20, "hello", ctx))
    assert calls == ["macos_click"]
    assert result["type"]["status"] == "not_executed"


@pytest.mark.asyncio
async def test_click_and_type_rejects_other_or_stale_window(monkeypatch):
    monkeypatch.setattr(macos_computer, "_call_bridge", lambda *a, **k: pytest.fail("bridge reached"))
    ctx = context()
    ctx.metadata["_macos_batch_observation"] = (8, 42, macos_computer.time.monotonic())
    with pytest.raises(RuntimeError, match="STALE_OBSERVATION"):
        await macos_computer.macos_click_and_type(7, 42, 10, 20, "hello", ctx)
    ctx.metadata["_macos_batch_observation"] = (7, 42, macos_computer.time.monotonic() - 31)
    with pytest.raises(RuntimeError, match="STALE_OBSERVATION"):
        await macos_computer.macos_click_and_type(7, 42, 10, 20, "hello", ctx)


@pytest.mark.asyncio
async def test_game_hold_requires_matching_fresh_observation(monkeypatch):
    import time

    monkeypatch.setattr(macos_computer, "_call_bridge", lambda *a, **k: pytest.fail("bridge reached"))
    ctx = context()
    ctx.metadata["_macos_batch_observation"] = (7, 42, time.monotonic())
    with pytest.raises(RuntimeError, match="STALE_OBSERVATION"):
        await macos_computer.macos_hold_game_keys(8, 42, ["KeyW"], 100, context=ctx)
    with pytest.raises(ValueError):
        await macos_computer.macos_hold_game_keys(7, 42, ["KeyW", "KeyW"], 100, context=ctx)


@pytest.mark.asyncio
async def test_game_hold_dispatches_once_without_auto_activation(monkeypatch):
    import time

    calls = []

    async def bridge(command, payload, context=None):
        calls.append((command, payload))
        return {"ok": False, "error": "WINDOW_NOT_FRONTMOST: com.example.app"}

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    ctx = context()
    ctx.metadata["_macos_batch_observation"] = (7, 42, time.monotonic())
    result = json.loads(await macos_computer.macos_hold_game_keys(7, 42, ["KeyW", "Space"], 100, context=ctx))
    assert not result["ok"]
    assert len(calls) == 1 and calls[0][0] == "macos_hold_game_keys"
    assert calls[0][1]["keys"] == ["KeyW", "Space"]
    assert calls[0][1]["action_id"]


@pytest.mark.asyncio
async def test_press_element_references_are_opaque_and_single_use(monkeypatch):
    calls = []
    signature = {"role": "AXButton", "title": "Example"}

    async def bridge(command, payload, context=None):
        calls.append((command, payload))
        if command == "macos_observe":
            return {"ok": True, "nodes": [{"role": "AXButton", "_pressSignature": signature}]}
        return {"ok": True, "pressed": True}

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    ctx = fresh_context()
    node = json.loads(await macos_computer.macos_observe(7, 42, context=ctx))["nodes"][0]
    assert "_pressSignature" not in node
    press = macos_computer.registry.get("macos_press_element")
    assert press is not None
    for window_id, pid in [(8, 42), (7, 43)]:
        with pytest.raises(RuntimeError, match="STALE_OBSERVATION"):
            await press.handler(window_id=window_id, pid=pid, element_ref=node["element_ref"], context=ctx)
    result = await press.handler(window_id=7, pid=42, element_ref=node["element_ref"], context=ctx)
    assert json.loads(result)["pressed"] is True
    with pytest.raises(RuntimeError, match="STALE_OBSERVATION"):
        await press.handler(window_id=7, pid=42, element_ref=node["element_ref"], context=ctx)
    assert calls == [
        ("macos_observe", {"windowId": 7, "pid": 42}),
        ("macos_press_element", {"windowId": 7, "pid": 42, "signature": signature}),
    ]


@pytest.mark.asyncio
async def test_failed_capture_and_browser_observation_do_not_authorize_input(monkeypatch):
    async def bridge(command, payload, context=None):
        assert command == "macos_capture"
        return {"ok": True, "pid": 42, "dataUrl": "data:image/jpeg;base64,"}

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    ctx = context()
    ctx.metadata["_collab_browser_observation_id"] = "browser-observation"
    with pytest.raises(RuntimeError, match="CAPTURE_FAILED"):
        await macos_computer.macos_capture(7, context=ctx)
    with pytest.raises(RuntimeError, match="STALE_OBSERVATION"):
        await macos_computer.macos_key(7, "tab", context=ctx)


@pytest.mark.asyncio
async def test_observe_with_screenshot_returns_fused_som_and_press_refs(monkeypatch):
    captured = {}

    async def bridge(command, payload, context=None):
        captured.update(command=command, payload=payload)
        return {
            "ok": True,
            "windowId": 7,
            "pid": 42,
            "windowFrame": {"x": 100, "y": 50, "width": 800, "height": 600},
            "somCount": 1,
            "nodes": [
                {
                    "role": "AXButton",
                    "title": "Send",
                    "som_index": 1,
                    "relativeFrame": {"x": 20, "y": 30, "width": 80, "height": 30},
                    "_pressSignature": {"role": "AXButton", "title": "Send"},
                }
            ],
            "dataUrl": "data:image/jpeg;base64,QQ",
            "mime": "image/jpeg",
        }

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    ctx = fresh_context()
    blocks = await macos_computer.macos_observe(7, 42, context=ctx, with_screenshot=True, som=True)
    assert captured == {"command": "macos_observe_visual", "payload": {"windowId": 7, "som": True}}
    assert isinstance(blocks, list) and blocks[1]["image_url"]["url"] == "data:image/jpeg;base64,QQ"
    assert '"som_index": 1' in blocks[0]["text"]
    assert "_pressSignature" not in blocks[0]["text"]
    assert len(ctx.metadata["_macos_press_targets"]) == 1
    assert ctx.metadata["_macos_batch_observation"][:2] == (7, 42)


@pytest.mark.asyncio
async def test_click_supports_window_and_normalized_coord_space(monkeypatch):
    seen = []

    async def bridge(command, payload, context=None):
        seen.append(payload)
        return {"ok": True, "clicked": {"x": 120, "y": 80}}

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    await macos_computer.macos_click(7, 42, 20, 30, context=context(), coord_space="window")
    await macos_computer.macos_click(7, 42, 500, 500, context=context(), coord_space="normalized")
    assert seen[0]["coordSpace"] == "window"
    assert seen[1]["coordSpace"] == "normalized"


@pytest.mark.asyncio
async def test_macos_act_executes_batch_and_refreshes_post_observation(monkeypatch):
    seen = {}

    async def bridge(command, payload, context=None):
        seen.update(command=command, payload=payload)
        return {
            "ok": True,
            "completed": 3,
            "results": [
                {"type": "click", "status": "executed"},
                {"type": "type", "status": "executed"},
                {"type": "key", "status": "executed"},
            ],
            "postObservation": {
                "ok": True,
                "windowId": 7,
                "pid": 42,
                "windowFrame": {"x": 100, "y": 50, "width": 800, "height": 600},
                "nodes": [{"role": "AXButton", "_pressSignature": {"role": "AXButton", "title": "Next"}}],
                "dataUrl": "data:image/jpeg;base64,POST",
                "mime": "image/jpeg",
            },
        }

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    ctx = context()
    blocks = await macos_computer.macos_act(
        7,
        42,
        [
            {"type": "click", "x": 100, "y": 200},
            {"type": "type", "text": "你好世界"},
            {"type": "key", "key": "return"},
        ],
        context=ctx,
    )
    assert seen["command"] == "macos_act"
    assert seen["payload"]["coordSpace"] == "window"
    assert seen["payload"]["observeAfter"] is True
    assert isinstance(blocks, list)
    assert blocks[1]["image_url"]["url"] == "data:image/jpeg;base64,POST"
    assert '"needs_observation": false' in blocks[0]["text"]
    # Post-observation refreshed the coordinate budget so another click can follow immediately!
    assert len(ctx.metadata["_macos_batch_observation"]) == 3
    assert len(ctx.metadata["_macos_press_targets"]) == 1


@pytest.mark.asyncio
async def test_macos_act_takeover_does_not_trip_failure_breaker(monkeypatch):
    async def bridge(command, payload, context=None):
        return {"ok": False, "status": "takeover", "error": "USER_TAKEOVER: mouse_move", "results": []}

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    ctx = context()
    session = ComputerSession()
    ctx.metadata["_computer_session"] = session
    result = json.loads(
        await macos_computer.macos_act(7, 42, [{"type": "click", "x": 10, "y": 10}], context=ctx)
    )
    assert result["status"] == "takeover"
    assert session.failures == 0


@pytest.mark.asyncio
async def test_macos_annotate_and_clear_overlay(monkeypatch):
    calls = []

    async def bridge(command, payload, context=None):
        calls.append((command, payload))
        return {"ok": True, "annotated": len(payload.get("annotations", []))}

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    ctx = fresh_context()
    res = json.loads(
        await macos_computer.macos_annotate(
            [{"kind": "circle", "x": 120, "y": 80, "label": "Click here"}],
            context=ctx,
            window_id=7,
            ttl_seconds=10,
        )
    )
    assert res["ok"] is True
    assert calls[0] == (
        "macos_overlay_annotate",
        {
            "annotations": [{"kind": "circle", "x": 120, "y": 80, "label": "Click here"}],
            "coordSpace": "window",
            "ttlSeconds": 10.0,
            "windowId": 7,
        },
    )
    await macos_computer.macos_annotate([], context=ctx)
    assert calls[1] == ("macos_overlay_clear", {})


@pytest.mark.asyncio
async def test_macos_annotate_supports_ocr_match_text_and_summary_card(monkeypatch):
    calls = []

    async def bridge(command, payload, context=None):
        calls.append((command, payload))
        return {"ok": True, "annotated": len(payload.get("annotations", [])), "ocrSnapped": 1}

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    ctx = fresh_context()
    res = json.loads(
        await macos_computer.macos_annotate(
            [
                {
                    "kind": "box",
                    "match_text": "Apple智能",
                    "match_end_text": "阿里千问",
                    "label": "标题",
                    "color": "blue",
                },
                {
                    "kind": "card",
                    "x": 1100,
                    "y": 120,
                    "title": "新闻总结",
                    "bullets": ["要点一", "要点二"],
                    "footer": "注意：暂不含海外版 Siri",
                    "color": "orange",
                },
            ],
            context=ctx,
            window_id=7,
        )
    )
    assert res["ocrSnapped"] == 1
    assert calls[0][1]["ttlSeconds"] == 30.0
    assert calls[0][1]["annotations"][0]["match_text"] == "Apple智能"
    assert calls[0][1]["annotations"][1]["kind"] == "card"


@pytest.mark.asyncio
async def test_macos_act_reuses_cross_turn_visual_checkpoint_when_unchanged(monkeypatch):
    """A follow-up user turn on the same unchanged screen executes immediately without STALE_OBSERVATION."""
    macos_computer._SESSION_VISUAL_CACHE.clear()
    calls = []
    frame = {"x": -1920, "y": 30, "width": 1920, "height": 1170}
    img = "data:image/jpeg;base64,SAME_IMAGE"

    async def bridge(command, payload, context=None):
        calls.append(command)
        if command == "macos_observe_visual":
            return {
                "ok": True,
                "backend": "macos-visual",
                "windowId": 7,
                "pid": 42,
                "windowFrame": frame,
                "nodes": [],
                "dataUrl": img,
                "mime": "image/jpeg",
            }
        return {
            "ok": True,
            "completed": 1,
            "results": [{"type": "click", "status": "executed"}],
            "postObservation": {
                "ok": True,
                "backend": "macos-visual",
                "windowId": 7,
                "pid": 42,
                "windowFrame": frame,
                "nodes": [],
                "dataUrl": "data:image/jpeg;base64,AFTER_CLICK",
                "mime": "image/jpeg",
            },
        }

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    # Turn 1 observes window 7 in session "s1"
    turn1 = SimpleNamespace(metadata={"session_id": "s1", "branch_id": "main"}, confirm_callback=None)
    await macos_computer.macos_observe(7, 42, context=turn1, with_screenshot=True)

    # Turn 2 gets a brand-new AgentContext (no _macos_batch_observation) and calls macos_act directly.
    turn2 = SimpleNamespace(metadata={"session_id": "s1", "branch_id": "main"}, confirm_callback=None)
    blocks = await macos_computer.macos_act(7, 42, [{"type": "click", "x": 1422, "y": 20}], context=turn2)
    assert calls == ["macos_observe_visual", "macos_observe_visual", "macos_act"]
    assert isinstance(blocks, list)
    assert blocks[1]["image_url"]["url"] == "data:image/jpeg;base64,AFTER_CLICK"


@pytest.mark.asyncio
async def test_macos_act_returns_fresh_screenshot_instead_of_error_when_screen_changed_or_unobserved(monkeypatch):
    """When screen changed across turns or has no observation yet, macos_act refreshes gracefully without raising."""
    macos_computer._SESSION_VISUAL_CACHE.clear()
    calls = []
    frame = {"x": 0, "y": 0, "width": 1200, "height": 800}

    async def bridge(command, payload, context=None):
        calls.append(command)
        if command == "macos_observe_visual":
            return {
                "ok": True,
                "backend": "macos-visual",
                "windowId": 7,
                "pid": 42,
                "windowFrame": frame,
                "nodes": [],
                "dataUrl": "data:image/jpeg;base64,CHANGED" if len(calls) > 1 else "data:image/jpeg;base64,BEFORE",
                "mime": "image/jpeg",
            }
        return {"ok": True, "completed": 1, "results": [{"type": "key", "status": "executed"}]}

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    # 1. Cross-turn screen changed -> returns fresh screenshot without clicking or raising
    t1 = SimpleNamespace(metadata={"session_id": "s2", "branch_id": "main"}, confirm_callback=None)
    await macos_computer.macos_observe(7, 42, context=t1, with_screenshot=True)
    t2 = SimpleNamespace(metadata={"session_id": "s2", "branch_id": "main"}, confirm_callback=None)
    blocks = await macos_computer.macos_act(7, 42, [{"type": "click", "x": 100, "y": 100}], context=t2)
    assert calls == ["macos_observe_visual", "macos_observe_visual"]
    assert isinstance(blocks, list) and "NOT_EXECUTED" in blocks[0]["text"]
    assert t2.metadata["_macos_batch_observation"][:2] == (7, 42)

    # 2. Brand-new session with no prior observation + non-coordinate key step -> auto-observes and executes
    t3 = SimpleNamespace(metadata={"session_id": "s3", "branch_id": "main"}, confirm_callback=None)
    raw_out = await macos_computer.macos_act(
        7, 42, [{"type": "key", "key": "cmd+w"}], context=t3, observe_after=False
    )
    out = json.loads(raw_out)
    assert out["ok"] is True
    assert calls[-2:] == ["macos_observe_visual", "macos_act"]


@pytest.mark.parametrize("batch", [False, True])
async def test_slow_key_revalidates_without_renewing_coordinates(monkeypatch, batch):
    ctx = context()
    stamp = (7, 42, macos_computer.time.monotonic() - 39)
    ctx.metadata["_macos_batch_observation"] = stamp
    calls = []

    async def bridge(command, payload, context=None):
        calls.append(command)
        return {"ok": True, "windows": [{"windowId": 7, "pid": 42}]}

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    if batch:
        await macos_computer.macos_act(7, 42, [{"type": "key", "key": "cmd+k"}], context=ctx, observe_after=False)
    else:
        await macos_computer.macos_key(7, "cmd+k", ctx)
    assert calls == ["macos_windows", "macos_act" if batch else "macos_key"]
    assert ctx.metadata["_macos_batch_observation"] == stamp
    with pytest.raises(RuntimeError, match="STALE_OBSERVATION"):
        macos_computer._input_preconditions(ctx, 7, 42)


@pytest.mark.parametrize("age", [35, 95])
async def test_slow_key_rejects_replaced_window_or_expired_grace(monkeypatch, age):
    ctx = context()
    ctx.metadata["_macos_batch_observation"] = (7, 42, macos_computer.time.monotonic() - age)

    async def bridge(command, payload, context=None):
        assert command == "macos_windows" and age == 35
        return {"ok": True, "windows": [{"windowId": 7, "pid": 99}]}

    monkeypatch.setattr(macos_computer, "_call_bridge", bridge)
    with pytest.raises(RuntimeError, match="STALE_OBSERVATION"):
        await macos_computer.macos_key(7, "cmd+k", ctx)
