"""Voice preview must never issue input, including on malformed or late results."""

import json
from types import SimpleNamespace

import pytest

from crabagent.core.agent.tools import macos_computer as mac
from crabagent.core.agent.tools import macos_target as target
from crabagent.core.agent.voice_control import VoiceControl

STEP = {
    "type": "click_target",
    "target": {"kind": "page_number", "text": "2", "region": "bottom_right"},
    "expect": {"kind": "page_selected", "value": "2"},
}


@pytest.fixture
def voice(monkeypatch):
    monkeypatch.setenv("CRAB_MACOS_TARGET_PREVIEW", "1")
    gate = VoiceControl("clip")
    ctx = SimpleNamespace(metadata={"_voice_control": gate}, confirm_callback=None)
    calls = []

    def bridge(command, payload, context):
        calls.append(command)
        assert command in {"macos_observe", "macos_capture", "macos_observe_visual"}
        if "previewQuery" in payload:
            assert payload["expectedFrame"]["x"] == -1920
            if ctx.metadata.get("late"):
                gate.apply("pause", ctx.metadata)
                gate.apply("resume", ctx.metadata)
            return {"ok": True, "candidateCount": ctx.metadata.get("count", 1), "previewEpoch": payload["previewEpoch"]}
        data = {
            "ok": True,
            "windowId": 7,
            "pid": 42,
            "nodes": [],
            "windowFrame": {"x": -1920, "y": 30, "width": 1920, "height": 1170},
        }
        if command != "macos_observe":
            data["dataUrl"] = "data:image/jpeg;base64,QQ"
        if "targetPreview" in payload and not ctx.metadata.get("old"):
            data.update(targetPreview=1, targetEpoch=payload["targetEpoch"])
        return data

    monkeypatch.setattr(mac, "_bridge_request", bridge)
    return ctx, calls


async def observe(ctx):
    return json.loads(await mac.macos_observe(7, 42, context=ctx)).get("observation_id")


async def preview(ctx, token, step=STEP):
    return json.loads(await mac.macos_act(7, 42, [step], context=ctx, observation_id=token))


@pytest.mark.parametrize("count", [0, 1, 2])
async def test_readonly(voice, count):
    ctx, calls = voice
    ctx.metadata["count"] = count
    token = await observe(ctx)
    tools = mac.registry.tool_defs()
    target.extend_tools(tools, ctx)
    assert "click_target" in str(tools) and "click_target" not in str(mac.registry.tool_defs())
    result = await preview(ctx, token)
    assert result["execution"] == "not_executed" and result["attempts"] == 0 and result["candidate_count"] == count
    assert result["verification"] == ("not_checked" if count == 1 else "ambiguous")
    with pytest.raises(ValueError):
        await preview(ctx, token)
    assert calls == ["macos_observe"] * 2


@pytest.mark.parametrize("mode", ["old", "off", "chat"])
async def test_hidden(voice, monkeypatch, mode):
    ctx, calls = voice
    if mode == "off":
        monkeypatch.delenv("CRAB_MACOS_TARGET_PREVIEW")
    if mode == "chat":
        ctx.metadata.clear()
    ctx.metadata[mode] = True
    assert await observe(ctx) is None
    with pytest.raises(ValueError):
        await preview(ctx, "forged")
    assert calls == ["macos_observe"]


@pytest.mark.parametrize("mode", ["new", "late", "pause", "wrong_pid", "expired", "scroll", "correction"])
async def test_stale(voice, mode):
    ctx, calls = voice
    token = await observe(ctx)
    gate = ctx.metadata["_voice_control"]
    if mode == "new":
        await observe(ctx)
    if mode == "pause":
        gate.apply("pause", ctx.metadata)
    if mode == "late":
        ctx.metadata["late"] = True
    if mode == "expired":
        ctx.metadata["_macos_batch_observation"] = (7, 42, 0)
    if mode == "scroll":
        target.prepare(ctx, "macos_scroll", {})
    if mode == "correction":
        gate.apply("speech", ctx.metadata, "翻到第三页")
        gate.stale = False
    with pytest.raises((RuntimeError, ValueError)):
        await mac.macos_act(7, 41 if mode == "wrong_pid" else 42, [STEP], context=ctx, observation_id=token)
    assert len(calls) == (2 if mode in {"new", "late"} else 1)


@pytest.mark.parametrize(
    "change",
    [
        {"x": 1},
        {"expect": {"kind": "page_selected", "value": "3"}},
        {"target": dict(STEP["target"], text="02")},
        {"type": "click"},
    ],
)
async def test_invalid(voice, change):
    ctx, calls = voice
    token = await observe(ctx)
    with pytest.raises(ValueError):
        await preview(ctx, token, {**STEP, **change})
    assert len(calls) == 1


async def test_visual(voice):
    ctx, _ = voice
    for blocks in [
        await mac.macos_capture(7, context=ctx),
        await mac.macos_observe(7, 42, context=ctx, with_screenshot=True),
    ]:
        assert "observation_id" in blocks[0]["text"]
    result = await preview(
        ctx,
        target.current(ctx)[0],
        {"type": "click_target", "target": {"kind": "text", "text": "报表", "region": "window"}},
    )
    assert result["preview_only"]


@pytest.mark.parametrize(
    "mode",
    [
        "success",
        "already",
        "ambiguous",
        "ocr",
        "ocr_unchanged",
        "ocr_blocked",
        "high_risk",
        "text_heading",
        "text_selected",
        "wrong_window",
        "lost",
        "hold",
        "old",
        "post",
        "unchanged",
    ],
)
async def test_navigation(monkeypatch, mode):
    monkeypatch.setenv("CRAB_MACOS_TARGET_NAVIGATION", "1")
    gate = VoiceControl("clip")
    ctx = SimpleNamespace(
        metadata={"_voice_control": gate, "_voice_window": (7, 41 if mode == "wrong_window" else 42)},
        confirm_callback=None,
    )
    calls = []
    is_text = mode in ("high_risk", "text_heading", "text_selected")
    step = (
        {
            "type": "click_target",
            "target": {
                "kind": "text",
                "text": "删除" if mode == "high_risk" else ("设置" if mode == "text_selected" else "业务部门考试分析"),
                "region": [0, 100, 600, 700],
            },
        }
        if is_text
        else STEP
    )

    def bridge(command, payload, context):
        calls.append(command)
        assert command in {"macos_observe", "macos_nav_commit"}
        data = {
            "ok": True,
            "windowId": 7,
            "pid": 42,
            "nodes": [],
            "windowFrame": {"x": -1920, "y": 30, "width": 1920, "height": 1170},
            "targetPreview": 1,
            "targetEpoch": 1,
        }
        if mode != "old":
            data.update(navProtocol=2, navID="private")
        if command == "macos_nav_commit":
            assert payload["navID"] == "private" and "steps" not in payload
            assert payload.get("navPoint") == {"x": 1756, "y": 1144}
            if mode == "lost":
                raise TimeoutError
            if mode == "hold":
                gate.apply("hold", ctx.metadata)
            if mode in ("ocr", "ocr_unchanged"):
                reply = {
                    "ok": True,
                    "execution": "executed",
                    "verification": "unchanged" if mode == "ocr_unchanged" else "unverified",
                    "attempts": 1,
                    "source": "ocr",
                    "evidence": {
                        "visual_changed": mode == "ocr",
                        "settled": True,
                        "settled_ms": 520,
                        "clicked": {"x": 1756, "y": 1144},
                    },
                    "postObservation": {**data, "navID": "new-ocr", "dataUrl": "data:image/jpeg;base64,QQ"},
                }
                return reply
            if mode == "text_heading":
                evidence = {"target_heading": "业务部门考试分析", "list_ready": True}
            elif mode == "text_selected":
                evidence = {"target_selected": "设置", "list_ready": True}
            else:
                evidence = {"selected_page": "2", "list_ready": True}
            reply = {
                "ok": True,
                "execution": "not_executed" if mode == "already" else "executed",
                "verification": "unchanged" if mode == "unchanged" else "verified",
                "attempts": int(mode != "already"),
                "source": "ax",
                "evidence": evidence,
            }
            if mode == "post":
                reply["postObservation"] = {**data, "navID": "new", "dataUrl": "data:image/jpeg;base64,QQ"}
            return reply
        if "previewQuery" in payload:
            assert payload["navID"] == "private"
            res = {
                "ok": True,
                "candidateCount": 2 if mode == "ambiguous" else 1,
                "previewEpoch": 1,
                "source": "ocr" if mode in ("ocr", "ocr_unchanged", "ocr_blocked") else "ax",
                "candidates": [{"x": 1756, "y": 1144}],
                "canCommit": mode not in ("ambiguous", "ocr_blocked", "high_risk"),
            }
            if mode == "high_risk":
                res["blocked"] = "high_risk"
            return res
        return data

    monkeypatch.setattr(mac, "_bridge_request", bridge)
    token = await observe(ctx)
    if mode == "old":
        assert token is None
        return
    out = await mac.macos_act(7, 42, [step], context=ctx, observation_id=token)
    if mode == "post":
        assert "private" not in str(out) and "navID" not in str(out)
        assert target.current(ctx)[0] != token and target.current(ctx)[5] == "new"
        return
    if mode in ("ocr", "ocr_unchanged"):
        assert calls.count("macos_nav_commit") == 1
        assert isinstance(out, list) and out[1]["type"] == "image_url"
        assert target.current(ctx)[5] == "new-ocr"
        if mode == "ocr_unchanged":
            assert '"verification": "unchanged"' in out[0]["text"]
        else:
            assert '"verification": "unverified"' in out[0]["text"] and '"source": "ocr"' in out[0]["text"]
        return
    result = json.loads(out)
    if mode in ("ambiguous", "ocr_blocked", "high_risk", "wrong_window"):
        assert result["attempts"] == 0 and "macos_nav_commit" not in calls
        if mode == "high_risk":
            assert result["verification"] == "not_checked" and result.get("blocked") == "high_risk"
    else:
        assert calls.count("macos_nav_commit") == 1
        if mode in ("lost", "hold"):
            assert result["verification"] == "unverified"
        elif mode == "unchanged":
            assert result["verification"] == "unchanged"
        else:
            assert result["verification"] == "verified" and result["attempts"] == int(mode != "already")
    assert not target.current(ctx)


@pytest.mark.parametrize(
    "region", [[0, 0, 0, 1], [1, 1, 1000, 12], ["0", 0, 10, 10], [True, 1, 20, 20], [-1, 0, 20, 20]]
)
def test_bad_region(region):
    with pytest.raises(ValueError):
        target.validate({**STEP, "target": {**STEP["target"], "region": region}})


def test_region_and_context():
    query = {"kind": "text", "text": "日报表", "region": [100, 200, 900, 800], "context": "甲组"}
    assert target.validate({"type": "click_target", "target": query}) == query
