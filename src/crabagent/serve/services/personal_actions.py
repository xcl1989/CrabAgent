"""One-shot record actions. Local effects and receipts share a transaction."""

import hashlib
import json
from datetime import UTC, datetime
from time import time
from urllib.parse import urlsplit
from uuid import uuid4

from fastapi import HTTPException
from pydantic import Field
from sqlalchemy import select, update

from crabagent.core.apps.definition import Slug, Spec
from crabagent.core.database import AppSetting, CalendarEvent, Task, User
from crabagent.core.database import WorkbenchState as State
from crabagent.core.push import client
from crabagent.core.push.config import PushConfig
from crabagent.serve.services import workbench_personal as apps
from crabagent.serve.services.workbench_actions import _restore, _token


class Selection(apps.Version):
    actionId: Slug
    rowId: str = Field(pattern="^[a-f0-9]{32}$")
    date: str = Field(default="", pattern=r"^(\d{4}-\d{2}-\d{2})?$")


class Decision(apps.Strict):
    token: str = Field(max_length=4096)
    approve: bool


SCOPES = {
    "task": "在我的任务中创建一条跟进任务",
    "calendar": "在我的日历中添加一个全天日程",
    "report": "保存为本应用的私有报告草稿，不外发",
    "push": "将标题和正文发送至系统共享推送通道",
}


def prefix(uid, ident):
    return f"pa:{uid}:{ident}:"


async def lock(db, uid, ident):
    # Serialize decisions, revocation and app CAS writes, including on SQLite.
    stmt = update(State).where(State.key == apps.key(uid, ident)).values(value=State.value)
    if (await db.execute(stmt)).rowcount != 1:
        raise HTTPException(404, "应用不存在")


async def resolve(db, uid, req):
    _, doc = await apps.existing(db, uid, req)
    spec = Spec.model_validate(doc["history"][-1])
    action = next((a for a in spec.actions if a.id == req.actionId), None)
    if not action:
        raise HTTPException(404, "动作不存在")
    table = next(t for t in spec.tables if t.id == action.table)
    row = next((r for r in doc["rows"].get(table.id, []) if r["id"] == req.rowId and not r["archived"]), None)
    if not row:
        raise HTTPException(404, "记录不存在或已归档")
    values = row["values"]
    kind = action.kind
    name = values.get(action.titleField, "").strip()
    if not name:
        raise HTTPException(422, "请先填写标题绑定字段")
    title = f"{action.label} · {name}"
    labels = {f.id: f.label for f in table.fields}
    body = "\n".join(f"{labels[k]}：{values.get(k) or '未填写'}" for k in action.fields)
    date = req.date or values.get(action.dateField, "").strip()
    if date and kind not in ("calendar", "task"):
        raise HTTPException(422, "该动作不支持日期")
    try:
        if date or kind == "calendar":
            datetime.strptime(date, "%Y-%m-%d")
    except ValueError:
        raise HTTPException(422, "请指定有效日期 YYYY-MM-DD") from None
    if kind == "report":
        body = (
            f"来源：{spec.title} / {table.label} · 数据版本 {req.dataRevision}\n\n"
            f"{labels[action.titleField]}：{name}\n{body}\n\n后续计划：待补充"
        )
    if len(title) > (200 if kind == "push" else 500) or len(body) > (2000 if kind == "push" else 50000):
        raise HTTPException(422, "内容超出动作长度限制，请缩短标题或减少绑定字段")
    user = await db.scalar(select(User).where(User.id == uid).execution_options(populate_existing=True))
    if not user or not user.enabled:
        raise HTTPException(403, "账号不可用")
    scope = f"{spec.title} / {table.label} · 仅当前记录 · {SCOPES[kind]}"
    cfg = None
    if kind == "push":
        if user.role != "admin":
            raise HTTPException(403, "系统共享推送仅限管理员使用")
        raw = await db.scalar(select(AppSetting.value).where(AppSetting.key == "push_config").with_for_update())
        cfg = PushConfig.from_dict(json.loads(raw or "{}"))
        if not cfg.enabled or cfg.provider not in ("ntfy", "bark"):
            raise HTTPException(409, "请先在设置中启用手机推送")
        server, key = (
            (cfg.bark_server, cfg.bark_device_key) if cfg.provider == "bark" else (cfg.ntfy_server, cfg.ntfy_topic)
        )
        if not key or not urlsplit(server).hostname:
            raise HTTPException(409, "请先配置推送目标")
        scope += f" · {cfg.provider} / {urlsplit(server).hostname} · 目标尾号 {key[-4:] if len(key) > 6 else '已隐藏'}"
    params = dict(kind=kind, title=title, body=body, date=date, scope=scope)
    binding = [params, doc.get("actionEpoch"), user.token_version, cfg.to_dict() if cfg else None]
    digest = hashlib.sha256(json.dumps(binding, sort_keys=True).encode()).hexdigest()
    return params, digest, cfg


async def preview(db, uid, req):
    params, digest, _ = await resolve(db, uid, req)
    data = dict(req=req.model_dump(), digest=digest, expires=time() + 600, nonce=uuid4().hex)
    return {**params, "token": _token(uid, "personal-action", 1, data)}


async def revoke(db, uid, req):
    await lock(db, uid, req.id)
    raw, doc = await apps.existing(db, uid, req)
    doc["actionEpoch"] = uuid4().hex
    await apps.store(db, uid, raw, doc)
    return {"revoked": True}


async def decide(db, uid, decision):
    data = _restore(decision.token, uid, "personal-action", 1)
    req = Selection.model_validate(data["req"])
    await lock(db, uid, req.id)
    nonce = data["nonce"]
    key = prefix(uid, req.id) + nonce
    previous = await db.scalar(select(State.value).where(State.key == key))
    if previous:
        return json.loads(previous)
    if time() >= data["expires"]:
        raise HTTPException(409, "确认已过期，请重新预览")
    p, digest, cfg = await resolve(db, uid, req)
    if digest != data["digest"]:
        raise HTTPException(409, "授权或目标已变更，请重新预览")
    kind = p["kind"]
    receipt = dict(
        id=nonce,
        kind=kind,
        actionId=req.actionId,
        rowId=req.rowId,
        at=datetime.now(UTC).isoformat(),
        resultId="",
        status="rejected",
    )
    if decision.approve:
        receipt["status"] = "done"
        title, body = p["title"], p["body"]
        when = datetime.fromisoformat(p["date"]) if p["date"] else None
        if kind in ("task", "calendar"):
            common = dict(user_id=uid, title=title, description=body, source="personal_app")
            item = (
                Task(**common, deadline=when, source_ref=f"{req.id}:{req.rowId}:{nonce}")
                if kind == "task"
                else CalendarEvent(**common, start_time=when, all_day=True)
            )
            db.add(item)
            await db.flush()
            receipt["resultId"] = str(item.id)
        elif kind == "report":
            db.add(State(key="draft:" + key, value=json.dumps(dict(title=title, body=body), ensure_ascii=False)))
            receipt["resultId"] = nonce
        elif kind == "push":
            receipt["status"] = "sending"
        else:
            raise HTTPException(422, "未注册的动作")
    db.add(State(key=key, value=json.dumps(receipt)))
    await db.commit()
    # Persist the claim BEFORE network I/O. Never retry an ambiguous delivery.
    if receipt["status"] == "sending":
        payload = client.PushPayload(title=title, body=body, sound=cfg.sound)
        try:
            if cfg.provider == "bark":
                ok = await client.send_bark(cfg.bark_server, cfg.bark_device_key, payload)
            else:
                ok = await client.send_ntfy(cfg.ntfy_server, cfg.ntfy_topic, payload)
            receipt["status"] = "done" if ok else "unknown"
        except Exception:
            receipt["status"] = "unknown"
        await db.execute(update(State).where(State.key == key).values(value=json.dumps(receipt)))
        await db.commit()
    return receipt


async def history(db, uid, ident):
    await apps.load(db, uid, ident)
    entries = await db.scalars(
        select(State.value).where(State.key.startswith(prefix(uid, ident))).order_by(State.id.desc()).limit(100)
    )
    return [json.loads(r) for r in entries]


async def report(db, uid, ident, result_id):
    await apps.load(db, uid, ident)
    raw = await db.scalar(select(State.value).where(State.key == "draft:" + prefix(uid, ident) + result_id))
    if not raw:
        raise HTTPException(404, "草稿不存在")
    return json.loads(raw)
