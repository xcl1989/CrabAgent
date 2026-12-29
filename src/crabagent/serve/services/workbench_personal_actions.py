"""Conversation-bound app operations. Preview tokens never enter the model context."""

import json

from fastapi import HTTPException
from pydantic import Field
from sqlalchemy import select

from crabagent.core.apps.definition import Table, validate_values
from crabagent.core.database import Conversation, User
from crabagent.serve.services import workbench_personal as service


class Page(service.Strict):
    table: str
    offset: int = Field(default=0, ge=0)
    limit: int = Field(default=20, ge=1, le=50)


def summary(doc):
    return {
        **{k: doc[k] for k in ("id", "revision", "dataRevision", "source")},
        "title": doc["spec"]["title"],
        "link": "#/apps/personal/" + doc["id"],
    }


async def identity(db, uid, sid):
    user = await db.scalar(
        select(User)
        .join(Conversation, Conversation.user_id == User.id)
        .where(User.id == uid, User.enabled.is_(True), Conversation.session_id == sid)
        .execution_options(populate_existing=True)
    )
    if not user:
        raise HTTPException(403, "会话授权已失效")
    return user


async def run(db, uid, sid, action, app_id, data, context):
    if not isinstance(data, dict) or "id" in data:
        raise HTTPException(422, "请使用 app_id 指定应用")
    user = await identity(db, uid, sid)
    manager = context.metadata.get("_mcp_manager")
    if action == "personal_list":
        return [{**app, "link": "#/apps/personal/" + app["id"]} for app in await service.apps(db, user)]
    doc = await service.read(app_id, db, user) if app_id else None
    if action in ("personal_get", "personal_rows", "personal_row") and not doc:
        raise HTTPException(422, "需要 app_id")
    if action == "personal_get":
        return {
            **summary(doc),
            "spec": doc["spec"],
            "history": doc["history"],
            "counts": {k: len(v) for k, v in doc["rows"].items()},
        }
    if action == "personal_rows":
        page = Page.model_validate(data)
        rows = doc["rows"].get(page.table)
        if rows is None:
            raise HTTPException(404, "表不存在")
        return {
            **summary(doc),
            "total": len(rows),
            "offset": page.offset,
            "rows": rows[page.offset : page.offset + page.limit],
        }
    if action not in ("personal_preview", "personal_save", "personal_row"):
        raise HTTPException(422, "未知个人应用操作")
    if action != "personal_preview" and (
        not getattr(context, "confirm_callback", None) or context.metadata.get("_agent_origin")
    ):
        raise HTTPException(403, "写入需要支持人工确认的主对话")
    if action == "personal_row":
        row = service.Row.model_validate({**data, "id": app_id})
        if (row.revision, row.dataRevision) != (doc["revision"], doc["dataRevision"]):
            service.conflict()
        table = next((t for t in doc["spec"]["tables"] if t["id"] == row.table), None)
        if not table:
            raise HTTPException(404, "表不存在")
        before = next((r for r in doc["rows"][row.table] if r["id"] == row.rowId), None)
        if row.rowId and not before:
            raise HTTPException(404, "记录不存在")
        try:
            validate_values(Table.model_validate(table), row.values)
        except ValueError as exc:
            raise HTTPException(422, str(exc)) from exc
        verb = (
            "归档" if row.archived else "恢复并更新" if before and before["archived"] else "更新" if before else "新增"
        )
        notice = {
            "summary": f"{verb}个人应用记录：{doc['spec']['title']} / {table['label']}",
            "record": row.rowId,
            "fields": [
                {
                    "字段": f["label"],
                    "原值": before["values"].get(f["id"]) if before else None,
                    "保存值": row.values[f["id"]],
                }
                for f in table["fields"]
                if f["id"] in row.values
            ],
        }
    else:
        defaults = {"source": doc["source"]} if doc else {"revision": 0, "dataRevision": 0}
        proposal = service.Proposal.model_validate({**defaults, **data, "id": app_id})
        plan = await service.preview(proposal, manager, db, user)
        if action == "personal_preview":
            return {**{k: plan[k] for k in ("changes", "warnings")}, "spec": plan["spec"].model_dump(), "saved": False}
        verb = f"恢复版本 {proposal.restore}" if proposal.restore else "更新" if doc else "创建"
        notice = {
            "summary": f"{verb}个人应用：{plan['spec'].title}",
            "app_id": app_id,
            "source": proposal.source.model_dump() if proposal.source else None,
            "changes": plan["changes"],
            "warnings": plan["warnings"],
        }
    if len(json.dumps(notice, ensure_ascii=False)) > 20000:
        raise HTTPException(413, "变更过长，请使用工作室预览确认")
    await db.rollback()
    if not await context.confirm("workbench_personal_write", notice):
        raise HTTPException(403, "未批准，未写入，请勿自动重试")
    user = await identity(db, uid, sid)
    if action == "personal_row":
        saved = await service.save_row(row, db, user)
        return {**summary(saved), "rowId": row.rowId or saved["rows"][row.table][-1]["id"]}
    return summary(await service.apply(service.Confirmation(token=plan["token"]), manager, db, user))
