import asyncio
import copy

import pytest
from pydantic import ValidationError

from crabagent.core.apps.definition import Spec, check_evolution
from crabagent.serve.services import workbench_v2_ai as ai
from crabagent.serve.services.workbench_personal import assess


def test_default_and_validation():
    spec = ai._vehicle()
    assert spec.actions == []
    data = spec.model_dump()
    data["actions"] = [
        {
            "id": "act",
            "label": "任务",
            "kind": "task",
            "table": "vehicles",
            "titleField": "vehicle_name",
            "fields": ["vehicle_plate"],
        }
    ]
    assert Spec.model_validate(data).actions[0].dateField == ""
    for key, value in [
        ("id", "vehicles"),
        ("titleField", "maintenance_vehicle"),
        ("fields", ["maintenance_note"]),
        ("dateField", "vehicle_plate"),
        ("table", "maintenance"),
    ]:
        invalid = copy.deepcopy(data)
        invalid["actions"][0][key] = value
        with pytest.raises(ValidationError):
            Spec.model_validate(invalid)
    invalid = copy.deepcopy(data)
    invalid["actions"][0].update(
        kind="report", dateField="maintenance_date", table="maintenance", titleField="maintenance_vehicle", fields=[]
    )
    with pytest.raises(ValidationError):
        Spec.model_validate(invalid)
    invalid = copy.deepcopy(data)
    invalid["pages"] = [p for p in invalid["pages"] if p["id"] != "page_vehicles"]
    for page in invalid["pages"]:
        page["blocks"] = [b for b in page["blocks"] if b["ref"] != "page_vehicles"]
    with pytest.raises(ValidationError):
        Spec.model_validate(invalid)


def test_edit_and_diff():
    original = ai._vehicle()
    result = asyncio.run(ai.propose("给车辆添加全部动作", original, []))
    assert {a.kind for a in result.actions} == {"task", "calendar", "report", "push"}
    changes, warnings = assess({"history": [original.model_dump()], "rows": {}}, result, [])
    assert any("titleField" in change and "vehicles" in change for change in changes)
    assert any("逐次确认" in warning for warning in warnings)
    single = asyncio.run(ai.propose("给vehicles添加跟进任务", original, []))
    assert len(single.actions) == 1
    removed = asyncio.run(ai.propose("给车辆移除全部动作", result, []))
    assert not removed.actions
    changed = single.model_dump()
    changed["actions"][0]["kind"] = "push"
    with pytest.raises(ValueError):
        check_evolution(single, Spec.model_validate(changed))


async def test_offline_binding_edit():
    spec = await ai.propose("给保险添加日程", ai._vehicle(), [])
    assert spec.actions[0].dateField == "insurance_expiry"
    spec = await ai.propose("给车辆添加推送", spec, [])
    changed = await ai.propose("把车辆的推送的正文改为车牌、车辆名称", spec, [])
    assert changed.actions[-1].fields == ["vehicle_plate", "vehicle_name"]
    assert changed.actions[-1].id == spec.actions[-1].id
    with pytest.raises(ValueError):
        await ai.propose("把车辆的推送的日期改为车牌", spec, [])
