"""Private, bounded V2 documents. Each write replaces one state via compare-and-swap."""

import json
from time import time
from uuid import uuid4

from fastapi import HTTPException
from pydantic import BaseModel, ConfigDict, Field, ValidationError
from sqlalchemy import select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from crabagent.core.apps.definition import Spec, check_evolution, validate_values
from crabagent.core.database import User, WorkbenchApp
from crabagent.core.database import WorkbenchState as State
from crabagent.serve.services import workbench_v2_ai as ai
from crabagent.serve.services.workbench_actions import _restore, _token


class Strict(BaseModel):
    model_config = ConfigDict(strict=True, extra="forbid")


class Source(Strict):
    id: str = Field(pattern="^[a-f0-9]{32}$")
    revision: int = Field(ge=1)


class Version(Strict):
    id: str = Field(pattern="^([a-f0-9]{32})?$")
    revision: int = Field(ge=0)
    dataRevision: int = Field(ge=0)


class Proposal(Version):
    draft: Spec | None = None
    source: Source | None = None
    question: str | None = Field(None, max_length=2000)
    spec: Spec | None = None
    restore: int | None = Field(None, ge=1)


class Row(Version):
    table: str
    rowId: str
    values: dict[str, str]
    archived: bool


class Confirmation(Strict):
    token: str = Field(max_length=400000)


def key(uid, ident):
    return f"personal-v2:{uid}:{ident}"


async def load(db, uid, ident):
    raw = await db.scalar(select(State.value).where(State.key == key(uid, ident)))
    if not raw:
        raise HTTPException(404, "应用不存在")
    return raw, json.loads(raw)


def public(doc):
    spec = doc["history"][-1]
    rows = {}
    for table in spec["tables"]:
        visible = {f["id"] for f in table["fields"]}
        rows[table["id"]] = [
            {**r, "values": {k: v for k, v in r["values"].items() if k in visible}}
            for r in doc["rows"].get(table["id"], [])
        ]
    return {
        **doc,
        "spec": spec,
        "rows": rows,
        "history": [{"revision": i + 1, "title": s["title"]} for i, s in enumerate(doc["history"])],
    }


def conflict():
    raise HTTPException(409, "版本已变化，请重新打开应用并预览")


async def existing(db, uid, req):
    raw, doc = await load(db, uid, req.id)
    if (doc["revision"], doc["dataRevision"]) != (req.revision, req.dataRevision):
        conflict()
    return raw, doc


async def store(db, uid, raw, doc):
    value = json.dumps(doc, ensure_ascii=False, separators=(",", ":"))
    if len(value.encode()) > 8_000_000:
        raise HTTPException(413, "已达应用容量上限 8 MB")
    name = key(uid, doc["id"])
    if raw is None:
        db.add(State(key=name, value=value))
    else:
        changed = await db.execute(update(State).where(State.key == name, State.value == raw).values(value=value))
        if changed.rowcount != 1:
            conflict()
    try:
        await db.commit()
    except IntegrityError:
        await db.rollback()
        conflict()
    return public(doc)


async def bindings(db, user, manager, source):
    if not source:
        return []
    from crabagent.serve.services import workbench_sources as sources

    app = await db.get(WorkbenchApp, source.id)
    if not app or app.user_id != user.id or app.data.get("kind") != "live":
        raise HTTPException(404, "实时应用不可用")
    if app.revision != source.revision:
        conflict()
    available = sources.catalog(user.id, manager)
    layout = sources.validate(
        sources.Layout.model_validate({k: app.data[k] for k in sources.Layout.model_fields if k in app.data}),
        available,
        False,
    )
    if {b.source: available[b.source]["columns"] for b in layout.bindings} != app.data["schema"]:
        raise HTTPException(409, "数据源字段已变更，请重新创建绑定")
    return [{"kind": b.kind, "caption": b.caption or b.field or b.kind} for b in layout.bindings]


def describe(spec):
    items = {"@": ("应用", spec.title)}
    for group, children, name in [(spec.pages, "blocks", "页面"), (spec.tables, "fields", "表")]:
        for i, obj in enumerate(group):
            items[obj.id] = (name, obj.label, i)
            for j, item in enumerate(getattr(obj, children)):
                items[item.id] = ("字段" if children == "fields" else "组件", item.label, obj.id, j, item.model_dump())
    for action in spec.actions:
        items[action.id] = ("动作", action.label, action.table, 0, action.model_dump())
    return items


def assess(doc, spec, metadata):
    ai._validate(spec, metadata)
    if not spec.pages or any(not t.fields for t in spec.tables) or any(not p.blocks for p in spec.pages):
        raise ValueError("请至少建立一个页面，每页需要组件，每张表需要字段")
    if len(spec.model_dump_json().encode()) > 200000:
        raise ValueError("定义过大")
    before = {}
    for prev in doc["history"]:
        old = Spec.model_validate(prev)
        check_evolution(old, spec)
    if doc["history"]:
        before = describe(old)
    after = describe(spec)
    if any(k in ("__proto__", "constructor", "prototype") or not v[1].strip() for k, v in after.items()):
        raise ValueError("名称为空或 ID 无效")
    changes = []
    warnings = []
    for k, v in after.items():
        if before.get(k) != v:
            detail = ""
            if len(v) == 5:
                detail = " · " + json.dumps(
                    {a: b for a, b in v[4].items() if a not in ("id", "label") and b not in (None, "")},
                    ensure_ascii=False,
                )
            changes.append(("新增" if k not in before else "调整") + v[0] + "：" + v[1] + detail)
    for k in before.keys() - after.keys():
        v = before[k]
        detail = " · " + json.dumps(v[4], ensure_ascii=False) if v[0] == "动作" else ""
        changes.append("移除" + v[0] + "：" + v[1] + detail)
        if v[0] in ("字段", "表"):
            warnings.append(v[1] + " 将归档，记录值保留，恢复原 ID 可见")
    for t in spec.tables:
        missing = sum(
            any(f.required and not r["values"].get(f.id, "").strip() for f in t.fields)
            for r in doc["rows"].get(t.id, [])
        )
        if missing:
            warnings.append(f"{t.label} 有 {missing} 条旧记录缺少必填值，编辑时需补齐")
    if spec.actions or any(v[0] == "动作" for v in before.values()):
        warnings.append("动作仅作用于绑定表的所选记录；每次执行均需逐次确认。")
    if metadata:
        warnings.append("引用原实时应用及版本，不复制业务数据；原应用变更后需重新核对绑定。")
    return changes, warnings


async def apps(db: AsyncSession, user: User):
    values = await db.scalars(
        select(State.value).where(State.key.startswith(key(user.id, ""))).order_by(State.id.desc())
    )
    return [{"id": d["id"], "title": d["history"][-1]["title"]} for d in map(json.loads, values)]


async def read(ident: str, db: AsyncSession, user: User):
    return public((await load(db, user.id, ident))[1])


async def preview(req: Proposal, manager, db: AsyncSession, user: User):
    if sum(x is not None for x in (req.question, req.spec, req.restore)) != 1:
        raise HTTPException(422, "请仅提交一种变更")
    uid = user.id
    source = req.source.model_dump() if req.source else None
    if req.id:
        _, doc = await existing(db, uid, req)
        if doc["source"] != source:
            conflict()
    else:
        if req.revision or req.dataRevision:
            conflict()
        doc = {"id": uuid4().hex, "history": [], "rows": {}}
    metadata = await bindings(db, user, manager, req.source)
    await db.rollback()  # no database transaction during model inference
    try:
        if req.restore:
            if req.restore > len(doc["history"]):
                raise ValueError("无此历史版本")
            spec = Spec.model_validate(doc["history"][req.restore - 1])
        elif req.spec is not None:
            spec = req.spec
        else:
            current = Spec.model_validate(doc["history"][-1]) if req.id else None
            if req.draft is not None:
                assess(doc, req.draft, metadata)
                current = req.draft
            spec = await ai.propose(req.question, current, metadata)
        changes, warnings = assess(doc, spec, metadata)
    except ValidationError as exc:
        raise HTTPException(422, "应用结构无效，请调整字段或引用") from exc
    except ValueError as exc:
        raise HTTPException(422, str(exc)) from exc
    payload = {
        "expires": time() + 900,
        "id": doc["id"],
        "revision": req.revision,
        "dataRevision": req.dataRevision,
        "source": source,
        "spec": spec.model_dump(),
    }
    return {"changes": changes, "warnings": warnings, "spec": spec, "token": _token(uid, "v2-preview", 2, payload)}


async def apply(req: Confirmation, manager, db: AsyncSession, user: User):
    data = _restore(req.token, user.id, "v2-preview", 2)
    if data.pop("expires") < time():
        raise HTTPException(409, "预览已过期")
    proposal = Proposal.model_validate(data)
    if proposal.revision:
        raw, doc = await existing(db, user.id, proposal)
    else:
        raw = None
        doc = {**data, "rows": {}, "history": []}
        doc.pop("spec")
    metadata = await bindings(db, user, manager, proposal.source)
    ai._validate(proposal.spec, metadata)
    doc["history"].append(data["spec"])
    doc["revision"] += 1
    return await store(db, user.id, raw, doc)


async def save_row(req: Row, db: AsyncSession, user: User):
    raw, doc = await existing(db, user.id, req)
    table = next((t for t in Spec.model_validate(doc["history"][-1]).tables if t.id == req.table), None)
    if not table:
        raise HTTPException(404, "表不存在")
    rows = doc["rows"].setdefault(table.id, [])
    if req.rowId:
        row = next((r for r in rows if r["id"] == req.rowId), None)
        if row is None:
            raise HTTPException(404, "记录不存在")
    else:
        row = {"id": uuid4().hex, "values": {}}
        rows.append(row)
    try:
        validate_values(table, req.values)
    except ValueError as exc:
        raise HTTPException(422, str(exc)) from exc
    row["values"].update(req.values)
    row["archived"] = req.archived
    doc["dataRevision"] += 1
    return await store(db, user.id, raw, doc)
