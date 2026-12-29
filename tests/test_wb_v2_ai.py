import json

import pytest

from crabagent.serve.services import workbench_v2_ai as ai

BINDINGS = [
    {"kind": "bar", "caption": "分布"},
    {"kind": "metric", "caption": "收入"},
    {"kind": "count", "caption": "数量"},
]


@pytest.mark.asyncio
async def test_vehicle_offline():
    spec = await ai.propose("家庭车辆管理", None, [])
    assert len(spec.tables) == len(spec.pages) == 3
    assert {t.label for t in spec.tables} == {"车辆", "保养", "保险"}


@pytest.mark.asyncio
async def test_business_indices_and_local_edits():
    spec = await ai.propose("创建副本", None, BINDINGS)
    lives = [b for p in spec.pages for b in p.blocks if b.kind == "live"]
    assert sorted(b.index for b in lives) == [0, 1, 2]
    assert all({"records", "filter", "jump"} <= {b.kind for b in p.blocks} for p in spec.pages)
    assert not any(b.kind == "goal" for p in spec.pages for b in p.blocks)
    renamed = await ai.propose("已有应用改名为测试", spec, BINDINGS)
    assert renamed.title == "测试"
    updated = await ai.propose("设置首个指标目标为400", renamed, BINDINGS)
    goal = next(b for p in updated.pages for b in p.blocks if b.kind == "goal")
    assert goal.target == 400 and goal.ref == "live_1"
    again = await ai.propose("设置首个指标目标为500", updated, BINDINGS)
    assert [b.target for p in again.pages for b in p.blocks if b.kind == "goal"] == [500]


@pytest.mark.asyncio
async def test_empty_bindings_and_ambiguous():
    with pytest.raises(ValueError):
        await ai.propose("创建副本", None, [])
    with pytest.raises(ValueError):
        await ai.propose("修改", None, [])


@pytest.mark.asyncio
async def test_model_metadata_only_and_stable_ids(monkeypatch):
    original = await ai.propose("创建副本", None, BINDINGS)
    seen = {}

    async def complete(system, payload):
        seen.update(payload)
        data = payload["current"]
        data["title"] = "新名称"
        return json.dumps(data, ensure_ascii=False)

    monkeypatch.setattr(ai.workbench_ai, "complete", complete)
    result = await ai.propose(
        "请将标题调整成新名称", original, [{**b, "rows": [{"secret": "private"}]} for b in BINDINGS]
    )
    assert result.title == "新名称"
    assert "private" not in json.dumps(seen)
    assert ai._ids(result) == ai._ids(original)


@pytest.mark.asyncio
async def test_model_rejects_invalid_and_id_loss(monkeypatch):
    original = await ai.propose("家庭车辆管理", None, [])

    async def broken(system, payload):
        data = payload["current"]
        data["pages"][0]["id"] = "changed"
        return json.dumps(data)

    monkeypatch.setattr(ai.workbench_ai, "complete", broken)
    with pytest.raises(ValueError):
        await ai.propose("请美化这个应用", original, [])
