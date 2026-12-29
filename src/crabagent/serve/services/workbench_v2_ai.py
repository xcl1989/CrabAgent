"""Produce validated V2 application proposals without exposing live data to the model."""

import json
import re

from crabagent.core.apps.definition import Spec, check_evolution
from crabagent.serve.services import workbench_ai


def _validate(spec: Spec, bindings: list[dict]) -> Spec:
    for page in spec.pages:
        live = {b.id: b for b in page.blocks if b.kind == "live"}
        for block in page.blocks:
            if block.kind == "live" and block.index >= len(bindings):
                raise ValueError("实时组件下标超出数据连接范围")
            if block.kind == "goal":
                index = live[block.ref].index
                if bindings[index]["kind"] not in ("count", "metric"):
                    raise ValueError("目标只能关联指标组件")
    return spec


def _vehicle() -> Spec:
    return Spec.model_validate(
        {
            "schemaVersion": 2,
            "title": "家庭车辆管理",
            "tables": [
                {
                    "id": "vehicles",
                    "label": "车辆",
                    "fields": [
                        {"id": "vehicle_name", "label": "车辆名称", "type": "text", "required": True},
                        {"id": "vehicle_plate", "label": "车牌", "type": "text"},
                    ],
                },
                {
                    "id": "maintenance",
                    "label": "保养",
                    "fields": [
                        {"id": "maintenance_vehicle", "label": "车辆", "type": "text", "required": True},
                        {"id": "maintenance_date", "label": "保养日期", "type": "date"},
                        {"id": "maintenance_note", "label": "保养内容", "type": "note"},
                    ],
                },
                {
                    "id": "insurance",
                    "label": "保险",
                    "fields": [
                        {"id": "insurance_vehicle", "label": "车辆", "type": "text", "required": True},
                        {"id": "insurance_expiry", "label": "到期日期", "type": "date"},
                        {"id": "insurance_note", "label": "保险说明", "type": "note"},
                    ],
                },
            ],
            "pages": [
                {
                    "id": "page_" + name,
                    "label": label,
                    "blocks": [
                        {"id": "records_" + name, "label": label, "kind": "records", "ref": name},
                        *[
                            {
                                "id": "jump_" + name + "_" + other,
                                "label": "查看" + other_label,
                                "kind": "jump",
                                "ref": "page_" + other,
                            }
                            for other, other_label in [
                                ("vehicles", "车辆"),
                                ("maintenance", "保养"),
                                ("insurance", "保险"),
                            ]
                            if other != name
                        ],
                    ],
                }
                for name, label in [("vehicles", "车辆"), ("maintenance", "保养"), ("insurance", "保险")]
            ],
        }
    )


def _business(bindings: list[dict]) -> Spec:
    if not bindings:
        raise ValueError("创建经营助手需要非空数据连接")
    pages = []
    for page_id, label, selected in [
        ("overview", "总览", [(i, b) for i, b in enumerate(bindings) if b["kind"] in ("count", "metric")]),
        ("analysis", "分析", [(i, b) for i, b in enumerate(bindings) if b["kind"] not in ("count", "metric")]),
    ]:
        blocks = [
            {"id": f"live_{i}", "label": b["caption"] or f"组件 {i + 1}", "kind": "live", "index": i}
            for i, b in selected
        ]
        blocks.extend(
            [
                {"id": f"filter_{page_id}", "label": "筛选跟进记录", "kind": "filter"},
                {"id": f"records_{page_id}", "label": "跟进记录", "kind": "records", "ref": "followups"},
                {
                    "id": f"jump_{page_id}",
                    "label": "查看分析" if page_id == "overview" else "返回总览",
                    "kind": "jump",
                    "ref": "analysis" if page_id == "overview" else "overview",
                },
            ]
        )
        pages.append({"id": page_id, "label": label, "blocks": blocks})
    return Spec.model_validate(
        {
            "schemaVersion": 2,
            "title": "增值服务经营助手",
            "tables": [
                {
                    "id": "followups",
                    "label": "跟进记录",
                    "fields": [
                        {"id": "followup_subject", "label": "跟进对象", "type": "text", "required": True},
                        {"id": "followup_date", "label": "跟进日期", "type": "date"},
                        {"id": "followup_note", "label": "跟进内容", "type": "note"},
                    ],
                }
            ],
            "pages": pages,
        }
    )


def _ids(spec: Spec) -> set[str]:
    return (
        {t.id for t in spec.tables}
        | {f.id for t in spec.tables for f in t.fields}
        | {p.id for p in spec.pages}
        | {b.id for p in spec.pages for b in p.blocks}
    )


async def propose(question: str, current: Spec | None, bindings: list[dict]) -> Spec:
    """Return an unsaved, strictly validated proposal; bindings contain metadata only."""
    if not isinstance(question, str) or not question.strip() or len(question) > 2000:
        raise ValueError("请输入明确的应用需求")
    question = question.strip()
    if not isinstance(bindings, list) or len(bindings) > 100:
        raise ValueError("数据连接格式无效")
    metadata = []
    for item in bindings:
        if (
            not isinstance(item, dict)
            or not isinstance(item.get("kind"), str)
            or not isinstance(item.get("caption"), str)
        ):
            raise ValueError("数据连接元数据无效")
        if not item["kind"] or len(item["kind"]) > 64 or len(item["caption"]) > 200:
            raise ValueError("数据连接元数据无效")
        metadata.append({"kind": item["kind"], "caption": item["caption"]})
    if current is not None:
        current = _validate(Spec.model_validate(current.model_dump()), metadata)
    if current is None and question == "家庭车辆管理":
        return _vehicle()
    if current is None and question in ("创建副本", "增值服务经营助手", "创建增值服务经营助手"):
        return _validate(_business(metadata), metadata)
    if current is not None:
        rename = re.fullmatch(
            r"(?:将应用|应用|把应用|已有应用)?(?:改名|重命名)(?:为|成|叫)\s*[「“\"\']?(.+?)[」”\"\']?", question
        )
        if rename:
            data = current.model_dump()
            data["title"] = rename.group(1).strip()
            return _validate(Spec.model_validate(data), metadata)
        goal = re.fullmatch(r"(?:设置|将)?首个指标(?:的)?目标(?:设置)?(?:为|成)\s*(\d+(?:\.\d+)?)", question)
        if goal:
            data = current.model_dump()
            for page in data["pages"]:
                for block in page["blocks"]:
                    if block["kind"] == "live" and metadata[block["index"]]["kind"] in ("count", "metric"):
                        existing = next(
                            (b for b in page["blocks"] if b["kind"] == "goal" and b["ref"] == block["id"]), None
                        )
                        if existing:
                            existing["target"] = float(goal.group(1))
                        else:
                            used = _ids(current)
                            suffix = 1
                            while f"goal_{suffix}" in used:
                                suffix += 1
                            page["blocks"].append(
                                {
                                    "id": f"goal_{suffix}",
                                    "label": block["label"] + "目标",
                                    "kind": "goal",
                                    "ref": block["id"],
                                    "target": float(goal.group(1)),
                                }
                            )
                        return _validate(Spec.model_validate(data), metadata)
            raise ValueError("没有可设置目标的指标")
    if question in {"修改", "调整", "优化", "创建", "新建", "帮我修改", "做一个", "好", "继续"} or len(question) < 4:
        raise ValueError("需求不明确，请说明要创建或修改的内容")
    response = await workbench_ai.complete(
        '你是应用结构设计器。只输出单个 JSON 对象，严格符合给定 JSON Schema；需求不明确时输出 {"error":"需求不明确"}。'
        "bindings 仅为元数据，live.index 使用原始下标；goal 必须引用同页 count 或 metric live，目标必须由用户明确给出。"
        "编辑时保留未更改元素的 ID，不得凭空重建；只有明确要求删除时才删除。不要输出数据行。",
        {
            "question": question,
            "current": current.model_dump() if current else None,
            "bindings": metadata,
            "schema": Spec.model_json_schema(),
        },
    )
    try:
        raw = json.loads(response.strip().removeprefix("```json").removeprefix("```").removesuffix("```").strip())
        if not isinstance(raw, dict) or "error" in raw:
            raise ValueError("需求不明确或模型无法完成")
        result = _validate(Spec.model_validate(raw), metadata)
        if current:
            check_evolution(current, result)
            if not re.search(r"删除|移除|去掉|取消", question) and not _ids(current).issubset(_ids(result)):
                raise ValueError("模型更改了已有元素 ID")
        old_goals = {b.id: b.target for p in current.pages for b in p.blocks if b.kind == "goal"} if current else {}
        numbers = {float(n) for n in re.findall(r"[0-9]+(?:\.[0-9]+)?", question)}
        for page in result.pages:
            for b in page.blocks:
                if (
                    b.kind == "goal"
                    and b.target != old_goals.get(b.id)
                    and ("目标" not in question or b.target not in numbers)
                ):
                    raise ValueError("不能编造目标")
        return result
    except (TypeError, ValueError, AttributeError) as exc:
        raise ValueError("模型结果无效或需求不明确") from exc
