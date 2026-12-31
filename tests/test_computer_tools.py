from __future__ import annotations

import json
from types import SimpleNamespace

import pytest

from crabagent.core.agent.tools import computer
from crabagent.core.computer.session import ComputerSession


def context(confirm=None):
    return SimpleNamespace(
        metadata={"_collab_browser_observation_id": "obs", "_collab_browser_page_version": 1}, confirm_callback=confirm
    )


@pytest.mark.asyncio
async def test_observe_returns_image_and_metadata(monkeypatch):
    monkeypatch.setattr(
        computer,
        "_bridge_request",
        lambda *_, **kwargs: {
            "observation_id": "new",
            "page_version": 2,
            "data_url": "data:image/jpeg;base64,AA",
            "mime": "image/jpeg",
        },
    )
    ctx = context()
    result = await computer.computer_observe(context=ctx)
    assert result[1]["type"] == "image_url"
    assert ctx.metadata["_collab_browser_observation_id"] == "new"
    assert "data_url" not in result[0]["text"]


@pytest.mark.asyncio
async def test_observe_rejects_empty_data_url(monkeypatch):
    monkeypatch.setattr(
        computer,
        "_bridge_request",
        lambda *_, **kwargs: {
            "observation_id": "new",
            "page_version": 2,
            "data_url": "data:image/jpeg;base64,",
            "mime": "image/jpeg",
        },
    )
    ctx = context()

    with pytest.raises(RuntimeError, match="CAPTURE_FAILED"):
        await computer.computer_observe(context=ctx)


@pytest.mark.asyncio
async def test_point_click_confirmation_is_per_action(monkeypatch):
    commands = []

    def bridge(command, payload=None, **kwargs):
        commands.append(command)
        if command == "point":
            return {"confirmation_required": True, "pending_action_id": "ticket", "label": "Delete"}
        return {"performed": "click"}

    monkeypatch.setattr(computer, "_bridge_request", bridge)

    async def approve(_name, _args):
        return True

    result = json.loads(
        await computer.computer_act("obs", [{"type": "click_point", "x": 10, "y": 10}], context(approve))
    )
    assert result["actions"][0]["status"] == "executed"
    assert commands == ["point", "commit_point"]


@pytest.mark.asyncio
async def test_unapproved_point_stops_batch(monkeypatch):
    calls = []

    def bridge(command, payload=None, **kwargs):
        calls.append(command)
        return {"confirmation_required": True, "pending_action_id": "ticket"}

    monkeypatch.setattr(computer, "_bridge_request", bridge)
    actions = [{"type": "click_point", "x": 10, "y": 10}, {"type": "move", "x": 20, "y": 20}]
    result = json.loads(await computer.computer_act("obs", actions, context()))
    assert [item["status"] for item in result["actions"]] == ["blocked", "not_executed"]
    assert calls == ["point"]


@pytest.mark.asyncio
async def test_stale_and_budget_rejected_without_bridge(monkeypatch):
    monkeypatch.setattr(computer, "_bridge_request", lambda *_, **kwargs: pytest.fail("bridge must not be reached"))
    ctx = context()
    with pytest.raises(RuntimeError, match="STALE_OBSERVATION"):
        await computer.computer_act("old", [{"type": "move", "x": 1, "y": 1}], ctx)
    ctx.metadata["_computer_session"] = ComputerSession(actions=60)
    with pytest.raises(RuntimeError, match="BUDGET_EXCEEDED"):
        await computer.computer_act("obs", [{"type": "move", "x": 1, "y": 1}], ctx)


@pytest.mark.asyncio
async def test_page_version_is_accepted_as_observation_id(monkeypatch):
    # Models regularly pass page_version where observation_id is expected because both
    # are prominent in the observe result. The current page_version must be accepted.
    monkeypatch.setattr(computer, "_bridge_request", lambda *_, **kwargs: {"performed": "move"})
    ctx = context()
    ctx.metadata["_collab_browser_page_version"] = 7
    result = json.loads(await computer.computer_act("7", [{"type": "move", "x": 1, "y": 1}], ctx))
    assert result["actions"][0]["status"] == "executed"


@pytest.mark.asyncio
async def test_stale_bridge_error_does_not_trip_breaker(monkeypatch):
    # STALE_PAGE from the Bridge is a coordination signal: re-observing recovers it.
    # Counting it as a failure would trip the 3-strike breaker and lock the session.
    def bridge(command, payload=None, **kwargs):
        raise RuntimeError(
            'Collaboration browser rejected click: {"detail":"STALE_PAGE: observe the page again before acting"}'
        )

    monkeypatch.setattr(computer, "_bridge_request", bridge)
    ctx = context()
    session = ComputerSession()
    ctx.metadata["_computer_session"] = session
    for _ in range(4):
        result = json.loads(await computer.computer_act("obs", [{"type": "move", "x": 1, "y": 1}], ctx))
        assert result["actions"][0]["status"] == "failed"
        ctx.metadata["_collab_browser_observation_id"] = "obs"
    assert session.failures == 0
    # A real page-action failure is still counted.
    monkeypatch.setattr(computer, "_bridge_request", lambda *_, **kwargs: {"status": "failed"})
    await computer.computer_act("obs", [{"type": "move", "x": 1, "y": 1}], ctx)
    assert session.failures == 1


@pytest.mark.asyncio
async def test_observe_stale_error_does_not_trip_breaker(monkeypatch):
    def bridge(command, payload=None, **kwargs):
        raise RuntimeError(
            "Collaboration browser rejected computer_observe: "
            '{"detail":"STALE_PAGE: viewport changed during screenshot"}'
        )

    monkeypatch.setattr(computer, "_bridge_request", bridge)
    ctx = context()
    session = ComputerSession()
    ctx.metadata["_computer_session"] = session
    for _ in range(3):
        with pytest.raises(RuntimeError, match="STALE_PAGE"):
            await computer.computer_observe(context=ctx)
    assert session.failures == 0
    # The dead observation id is dropped so the next call is told to re-observe.
    assert "_collab_browser_observation_id" not in ctx.metadata


@pytest.mark.asyncio
async def test_observe_puts_identifiers_first(monkeypatch):
    # The observe result must lead with observation_id/page_version so the model does not
    # miss them under the long element list.
    monkeypatch.setattr(
        computer,
        "_bridge_request",
        lambda *_, **kwargs: {
            "elements": [{"index": 1, "text": "x" * 2000}],
            "observation_id": "obs-uuid",
            "page_version": 3,
            "url": "https://example.com/",
            "data_url": "data:image/jpeg;base64,AA",
            "mime": "image/jpeg",
        },
    )
    result = await computer.computer_observe(context=context())
    assert result[0]["text"].index('"observation_id"') < result[0]["text"].index('"elements"')


@pytest.mark.asyncio
@pytest.mark.parametrize("first", ["move", "scroll", "wait"])
async def test_batch_never_reuses_observation_after_first_action(monkeypatch, first):
    calls = []

    def bridge(command, payload=None, **kwargs):
        calls.append(command)
        return {"performed": first}

    monkeypatch.setattr(computer, "_bridge_request", bridge)
    actions = [{"type": first, "x": 10, "y": 10, "amount": 40}, {"type": "keypress", "key": "Tab"}]
    result = json.loads(await computer.computer_act("obs", actions, context()))
    assert len(calls) == 1
    assert [item["status"] for item in result["actions"]] == ["executed", "not_executed"]


@pytest.mark.asyncio
async def test_action_invalidates_python_observation(monkeypatch):
    calls = []

    def bridge(command, payload=None, **kwargs):
        calls.append(command)
        return {"performed": "move"}

    monkeypatch.setattr(computer, "_bridge_request", bridge)
    ctx = context()
    await computer.computer_act("obs", [{"type": "move", "x": 10, "y": 10}], ctx)
    assert "_collab_browser_observation_id" not in ctx.metadata
    with pytest.raises(RuntimeError, match="STALE_OBSERVATION"):
        await computer.computer_act("obs", [{"type": "move", "x": 10, "y": 10}], ctx)
    assert calls == ["point"]


def batch_snapshot():
    return {
        "url": "https://example.test/",
        "page_version": 1,
        "viewport": {"width": 800, "height": 600, "scrollY": 0},
        "elements": [
            {
                "index": i,
                "fingerprint": f"INPUT|text|field{i}",
                "bounds": {"x": i * 20},
                "tag": "input",
                "type": "text",
                "sensitive": False,
            }
            for i in (1, 2, 3)
        ],
    }


@pytest.mark.asyncio
async def test_independent_fields_are_refreshed_between_actions(monkeypatch):
    calls = []

    def bridge(command, payload=None, **kwargs):
        calls.append((command, payload))
        if command == "observe":
            return {**batch_snapshot(), "observation_id": "fresh"}
        return {"typed": payload["index"]}

    monkeypatch.setattr(computer, "_bridge_request", bridge)
    ctx = context()
    ctx.metadata["_computer_batch_snapshot"] = batch_snapshot()
    result = json.loads(
        await computer.computer_act(
            "obs",
            [
                {"type": "type_text", "index": 1, "text": "a"},
                {"type": "type_text", "index": 2, "text": "b"},
            ],
            ctx,
            observe_after=False,
        )
    )
    assert [a["status"] for a in result["actions"]] == ["executed", "executed"]
    assert [c[0] for c in calls] == ["type", "observe", "type"]
    assert calls[-1][1]["observation_id"] == "fresh"
    assert "_collab_browser_observation_id" not in ctx.metadata


@pytest.mark.asyncio
async def test_batch_stops_when_field_changes(monkeypatch):
    calls = []

    def bridge(command, payload=None, **kwargs):
        calls.append(command)
        if command == "observe":
            snapshot = batch_snapshot()
            snapshot["elements"][1]["fingerprint"] = "changed"
            return {**snapshot, "observation_id": "fresh"}
        return {"typed": 1}

    monkeypatch.setattr(computer, "_bridge_request", bridge)
    ctx = context()
    ctx.metadata["_computer_batch_snapshot"] = batch_snapshot()
    result = json.loads(
        await computer.computer_act(
            "obs",
            [
                {"type": "type_text", "index": 1, "text": "a"},
                {"type": "type_text", "index": 2, "text": "b"},
            ],
            ctx,
            observe_after=False,
        )
    )
    assert [a["status"] for a in result["actions"]] == ["executed", "not_executed"]
    assert calls == ["type", "observe"]


@pytest.mark.asyncio
async def test_hold_game_keys_consumes_observation_and_dispatches(monkeypatch):
    calls = []

    def bridge(command, payload=None, **kwargs):
        calls.append((command, payload))
        return {"released": True}

    monkeypatch.setattr(computer, "_bridge_request", bridge)
    ctx = context()
    result = json.loads(await computer.computer_hold_game_keys("obs", ["KeyW", "ArrowRight"], 100, ctx))
    assert result["released"] and result["needs_observation"]
    assert calls[0][0] == "hold_game_keys"
    assert "_collab_browser_observation_id" not in ctx.metadata


@pytest.mark.asyncio
async def test_hold_game_keys_rejects_invalid_and_stale(monkeypatch):
    monkeypatch.setattr(computer, "_bridge_request", lambda *a, **k: pytest.fail("bridge reached"))
    with pytest.raises(ValueError):
        await computer.computer_hold_game_keys("obs", ["Command"], 100, context())
    with pytest.raises(RuntimeError, match="STALE_OBSERVATION"):
        await computer.computer_hold_game_keys("old", ["KeyW"], 100, context())


@pytest.mark.asyncio
async def test_type_text_chains_with_keypress_after_reobserve(monkeypatch):
    calls = []

    def bridge(command, payload=None, **kwargs):
        calls.append((command, payload))
        if command == "observe":
            snapshot = batch_snapshot()
            snapshot["elements"][0]["focused"] = True
            return {**snapshot, "observation_id": "fresh-obs"}
        if command == "press_key":
            return {"pressed": payload["key"]}
        return {"typed": payload["index"]}

    monkeypatch.setattr(computer, "_bridge_request", bridge)
    ctx = context()
    ctx.metadata["_computer_batch_snapshot"] = batch_snapshot()
    result = json.loads(
        await computer.computer_act(
            "obs",
            [
                {"type": "type_text", "index": 1, "text": "skydive"},
                {"type": "keypress", "key": "Enter"},
            ],
            ctx,
            observe_after=False,
        )
    )
    assert [a["status"] for a in result["actions"]] == ["executed", "executed"]
    assert [c[0] for c in calls] == ["type", "observe", "press_key"]
    assert calls[-1][1]["observation_id"] == "fresh-obs"


@pytest.mark.asyncio
@pytest.mark.parametrize("options", [{}, {"observe_after": True}])
async def test_observe_after_returns_fresh_screenshot_and_keeps_observation_live(monkeypatch, options):
    calls = []

    def bridge(command, payload=None, **kwargs):
        calls.append(command)
        if command == "computer_observe":
            return {
                "observation_id": "post-obs",
                "page_version": 2,
                "url": "https://example.test/next",
                "title": "Next",
                "elements": [],
                "data_url": "data:image/jpeg;base64,AA",
                "mime": "image/jpeg",
            }
        return {"clicked": 1}

    monkeypatch.setattr(computer, "_bridge_request", bridge)
    ctx = context()
    ctx.metadata["_computer_batch_snapshot"] = batch_snapshot()
    handler = computer.registry.get("computer_act").handler
    assert handler is computer.computer_act
    blocks = await handler(
        "obs",
        [{"type": "click_element", "index": 1}],
        ctx,
        **options,
    )
    assert isinstance(blocks, list)
    assert blocks[1]["type"] == "image_url"
    assert '"needs_observation": false' in blocks[0]["text"]
    assert "post-obs" in blocks[0]["text"]
    assert ctx.metadata["_collab_browser_observation_id"] == "post-obs"
    assert calls == ["click", "computer_observe"]


def test_build_messages_prunes_older_tool_screenshots_but_keeps_user_images(monkeypatch):
    from crabagent.core.agent import loop

    monkeypatch.setattr("crabagent.core.agent.token_limits.is_vision_model", lambda _m: True)
    user_img = {"type": "image_url", "image_url": {"url": "data:image/png;base64,USER"}}
    messages = [{"role": "user", "content": [{"type": "text", "text": "look"}, user_img]}]
    for i in range(5):
        call_id = f"call_{i}"
        messages.append(
            {
                "role": "assistant",
                "content": "",
                "tool_calls": [
                    {"id": call_id, "type": "function", "function": {"name": "computer_observe", "arguments": "{}"}}
                ],
            }
        )
        messages.append(
            {
                "role": "tool",
                "tool_call_id": call_id,
                "content": [
                    {"type": "text", "text": f"frame {i}"},
                    {"type": "image_url", "image_url": {"url": f"data:image/jpeg;base64,FRAME{i}"}},
                ],
            }
        )
    ctx = SimpleNamespace(
        model="gpt-4o",
        system_prompt="sys",
        messages=messages,
        metadata={"_resolved_model": "gpt-4o"},
    )
    built = loop._build_messages(ctx)
    # User image must remain intact
    user_msg = [m for m in built if m["role"] == "user"][0]
    assert any(b.get("type") == "image_url" for b in user_msg["content"])
    tool_msgs = [m for m in built if m["role"] == "tool"]
    assert len(tool_msgs) == 5
    # First 2 tool screenshots pruned; last 3 kept
    for older in tool_msgs[:2]:
        assert not any(b.get("type") == "image_url" for b in older["content"])
        assert any("Earlier screenshot omitted" in b.get("text", "") for b in older["content"])
    for recent in tool_msgs[2:]:
        assert any(b.get("type") == "image_url" for b in recent["content"])


def test_session_allows_up_to_60_observations():
    session = ComputerSession(observations=59)
    session.check(observe=True)
    session.observations = 60
    with pytest.raises(RuntimeError, match="BUDGET_EXCEEDED"):
        session.check(observe=True)


@pytest.mark.asyncio
async def test_unverified_input_never_chains_enter(monkeypatch):
    calls = []

    def bridge(command, payload=None, **kwargs):
        calls.append(command)
        return {"status": "failed", "verified": False}

    monkeypatch.setattr(computer, "_bridge_request", bridge)
    ctx = context()
    ctx.metadata["_computer_batch_snapshot"] = batch_snapshot()
    actions = [{"type": "type_text", "index": 1, "text": "name"}, {"type": "keypress", "key": "Enter"}]
    result = json.loads(await computer.computer_act("obs", actions, ctx))
    assert [a["status"] for a in result["actions"]] == ["failed", "not_executed"]
    assert calls == ["type"]


@pytest.mark.asyncio
@pytest.mark.parametrize("mode", ["same", "moved", "denied", "changed_dialog"])
async def test_form_final_button_requires_fresh_target_and_approval(monkeypatch, mode):
    calls = []

    def form():
        snapshot = batch_snapshot()
        snapshot["visible_dialogs"] = 1
        snapshot["elements"][1].update(
            tag="button", type="submit", text="Save", fingerprint="BUTTON|Save", in_viewport=True
        )
        return snapshot

    def bridge(command, payload=None, **kwargs):
        calls.append(command)
        if command == "observe":
            fresh = form()
            if mode == "moved":
                fresh["elements"][1]["bounds"]["x"] += 5
            if mode == "changed_dialog":
                fresh["visible_dialogs"] = 2
            return dict(fresh, observation_id="fresh")
        if command == "click":
            return {"confirmation_required": True, "pending_action_id": "ticket"}
        return {}

    async def approve(*args):
        return mode != "denied"

    ctx = context(approve)
    ctx.metadata["_computer_batch_snapshot"] = form()
    monkeypatch.setattr(computer, "_bridge_request", bridge)
    actions = [{"type": "type_text", "index": 1, "text": "name"}, {"type": "click_element", "index": 2}]
    result = json.loads(await computer.computer_act("obs", actions, ctx, observe_after=False))
    assert calls[:2] == ["type", "observe"]
    expected = {"same": ["click", "commit_click"], "denied": ["click"]}.get(mode, [])
    assert calls[2:] == expected
    assert result["actions"][1]["status"] == {"same": "executed", "denied": "blocked"}.get(mode, "not_executed")


@pytest.mark.asyncio
async def test_effect_reports_dialog_close_and_requests_quiet(monkeypatch):
    def bridge(command, payload=None, **kwargs):
        if command == "computer_observe":
            assert payload["settle"]
            return dict(
                batch_snapshot(),
                observation_id="post",
                visible_dialogs=0,
                dom_settled=True,
                data_url="data:image/jpeg;base64,AA",
            )
        return {"clicked": 1}

    ctx = context()
    ctx.metadata["_computer_batch_snapshot"] = dict(batch_snapshot(), visible_dialogs=1)
    monkeypatch.setattr(computer, "_bridge_request", bridge)
    blocks = await computer.computer_act("obs", [{"type": "click_element", "index": 1}], ctx)
    effect = json.loads(blocks[0]["text"].split("[Post-action observation]")[0])["page_effect"]
    assert effect["changes"] == ["dialog_closed"]
    assert effect["dom_settled"] is True


@pytest.mark.asyncio
async def test_lost_focus_stops_enter(monkeypatch):
    calls = []

    def bridge(command, payload=None, **kwargs):
        calls.append(command)
        snapshot = batch_snapshot()
        snapshot["elements"][1]["focused"] = True
        return dict(snapshot, observation_id="other")

    ctx = context()
    ctx.metadata["_computer_batch_snapshot"] = batch_snapshot()
    monkeypatch.setattr(computer, "_bridge_request", bridge)
    actions = [{"type": "type_text", "index": 1, "text": "name"}, {"type": "keypress", "key": "Enter"}]
    await computer.computer_act("obs", actions, ctx, observe_after=False)
    assert calls == ["type", "observe"]


def labeled_page():
    return dict(
        batch_snapshot(),
        observation_mode="dom",
        visible_dialogs=1,
        dom_settled=True,
        text="Name",
        elements=[
            dict(index=1, tag="input", accessible="名称", in_viewport=True, in_dialog=True, fingerprint="private"),
            dict(index=2, tag="button", text="OK", in_viewport=True, in_dialog=True, fingerprint="ok"),
        ],
    )


@pytest.mark.asyncio
async def test_dom_delta_and_click_breaker(monkeypatch):
    ctx = context()
    calls = []

    def bridge(command, payload=None, **kwargs):
        calls.append(command)
        if command == "computer_observe":
            return dict(labeled_page(), observation_id=str(len(calls)))
        assert payload["index"] == 2
        return {"clicked": 2}

    monkeypatch.setattr(computer, "_bridge_request", bridge)
    blocks = await computer.computer_observe(ctx)
    assert len(blocks) == 1 and "private" not in blocks[0]["text"]
    assert ctx.metadata["_browser_routine"]
    actions = [{"type": "click_element", "label": "ok"}]
    for i in ("1", "3"):
        blocks = await computer.computer_act(i, actions, ctx)
        summary, snapshot = blocks[0]["text"].split("[Post-action observation]")
        assert json.loads(snapshot)["delta_from"] == i and json.loads(snapshot)["elements"] == []
        assert json.loads(summary)["stats"]["execution_pct"] == 100
        assert "_browser_routine" not in ctx.metadata
    result = json.loads(await computer.computer_act("5", actions, ctx))
    assert result["status"] == "blocked" and result["stats"]["repeat_blocks"] == 1
    assert calls.count("click") == 2
    ctx.metadata["_computer_batch_snapshot"]["text"] = "updated"
    await computer.computer_act("5", actions, ctx)
    assert calls.count("click") == 3


def test_semantic_label_dialog_sensitivity_and_ambiguity():
    from crabagent.core.computer.browser_feedback import resolve_label

    page = labeled_page()
    action = {"type": "type_text", "label": "名称"}
    page["elements"].append(dict(page["elements"][0], index=3, in_dialog=False))
    assert resolve_label(page, action)["index"] == 1
    page["elements"][-1]["in_dialog"] = True
    with pytest.raises(ValueError, match="LABEL_NOT_UNIQUE"):
        resolve_label(page, action)
    for item in page["elements"]:
        item["sensitive"] = True
    with pytest.raises(ValueError, match="LABEL_NOT_UNIQUE"):
        resolve_label(page, action)


@pytest.mark.asyncio
async def test_region_forces_visual(monkeypatch):
    area = dict(x=12, y=9, width=100, height=30)

    def bridge(command, payload, **kwargs):
        assert payload["mode"] == "visual" and payload["region"] == area
        return dict(batch_snapshot(), observation_id="new", data_url="data:image/jpeg;base64,AA")

    monkeypatch.setattr(computer, "_bridge_request", bridge)
    assert len(await computer.computer_observe(context(), region=area)) == 2
    with pytest.raises(ValueError):
        await computer.computer_observe(context(), region=dict(area, x=-1))


def test_browser_routine_scope_and_internal_frame_pruning(monkeypatch):
    from crabagent.core.agent import loop

    monkeypatch.setattr("crabagent.core.agent.token_limits.is_vision_context", lambda _: True)
    image = {"type": "image_url", "image_url": {"url": "data:image/jpeg;base64,AA"}}
    messages = [{"role": "user", "content": [image]}]
    for i in range(5):
        messages.append(
            {
                "role": "user",
                "internal": True,
                "content": [{"type": "text", "text": "frame", "visual_call_id": str(i)}, image],
            }
        )
    ctx = SimpleNamespace(model="gpt-4o", metadata={"_browser_routine": True}, system_prompt="sys", messages=messages)
    assert not loop._routine_browser_step(ctx)
    built = loop._build_messages(ctx)
    assert (
        sum(b.get("type") == "image_url" for msg in built if isinstance(msg["content"], list) for b in msg["content"])
        == 4
    )
    messages.append({"role": "tool", "name": "computer_act"})
    assert loop._routine_browser_step(ctx)
    messages.append({"role": "user", "content": "unrelated"})
    assert not loop._routine_browser_step(ctx)
