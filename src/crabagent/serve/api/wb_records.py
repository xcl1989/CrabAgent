"""User-isolated record apps and optimistic-concurrency record operations."""

import json
from datetime import date

from fastapi import APIRouter, Depends, HTTPException
from pydantic import Field, ValidationError
from sqlalchemy import func, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from crabagent.core.database import User, WorkbenchApp, WorkbenchRecord, get_db
from crabagent.serve.deps import get_current_user
from crabagent.serve.services import workbench_ai
from crabagent.serve.services.workbench_records import Definition, Strict, create, validate_values

router = APIRouter()


class Values(Strict):
    values: list[str] = Field(max_length=12)


class Change(Values):
    revision: int = Field(ge=1, le=2147483646)
    archived: bool


def row_output(row):
    return {"id": row.id, "revision": row.revision, "values": row.values_json, "archived": row.archived}


async def owned_app(db, uid, app_id, lock=False):
    if lock:
        # A write lock serializes the count/insert even on SQLite, where FOR UPDATE is ignored.
        result = await db.execute(
            update(WorkbenchApp)
            .where(WorkbenchApp.id == app_id, WorkbenchApp.user_id == uid)
            .values(revision=WorkbenchApp.revision)
            .execution_options(synchronize_session=False)
        )
        if result.rowcount != 1:
            raise HTTPException(404, "记录应用不存在")
    app = await db.scalar(
        select(WorkbenchApp)
        .where(WorkbenchApp.id == app_id, WorkbenchApp.user_id == uid)
        .execution_options(populate_existing=True)
    )
    if not app or not isinstance(app.data, dict) or app.data.get("kind") != "records":
        raise HTTPException(404, "记录应用不存在")
    try:
        return Definition.model_validate({k: v for k, v in app.data.items() if k != "kind"})
    except ValidationError:
        raise HTTPException(409, "记录应用配置无效") from None


def check_values(definition, values):
    try:
        validate_values(definition, values)
    except ValueError as exc:
        raise HTTPException(422, str(exc)) from None


@router.post("/records")
async def create_records(req: Definition, user: User = Depends(get_current_user), db: AsyncSession = Depends(get_db)):
    return await create(db, user.id, req)


@router.post("/records/plan")
async def plan_records(req: workbench_ai.Brief, user: User = Depends(get_current_user)):
    text = await workbench_ai.complete(
        '根据需求设计记录应用，仅返回 JSON 对象 {"title":字符串,"fields":['
        '{"label":字符串,"type":"text|number|date|select|note","required":布尔值,"options":字符串数组}],'
        '"dueIndex":日期字段零起索引或null}。'
        "字段1至12个，首字段为必填text；select有2至20个不重复选项，其他字段options为空数组。不得生成代码或其他内容。",
        req.model_dump(),
    )
    try:
        data = json.loads(text.removeprefix("```json").removeprefix("```").removesuffix("```").strip())
        return Definition.model_validate(data).model_dump()
    except (ValueError, TypeError, ValidationError):
        raise HTTPException(502, "模型返回的配置无效，未保存") from None


@router.get("/{app_id}/records")
async def list_records(app_id: str, user: User = Depends(get_current_user), db: AsyncSession = Depends(get_db)):
    await owned_app(db, user.id, app_id)
    rows = (
        await db.scalars(
            select(WorkbenchRecord)
            .where(WorkbenchRecord.app_id == app_id, WorkbenchRecord.user_id == user.id)
            .order_by(WorkbenchRecord.id)
        )
    ).all()
    return {"rows": [row_output(row) for row in rows], "today": date.today().isoformat()}


@router.post("/{app_id}/records")
async def add_record(
    app_id: str, req: Values, user: User = Depends(get_current_user), db: AsyncSession = Depends(get_db)
):
    try:
        definition = await owned_app(db, user.id, app_id, lock=True)
        check_values(definition, req.values)
        count = await db.scalar(
            select(func.count())
            .select_from(WorkbenchRecord)
            .where(WorkbenchRecord.app_id == app_id, WorkbenchRecord.user_id == user.id)
        )
        if count >= 500:
            raise HTTPException(409, "每个应用最多保存 500 条记录，包括已归档记录")
        row = WorkbenchRecord(app_id=app_id, user_id=user.id, revision=1, values_json=req.values, archived=False)
        db.add(row)
        await db.flush()
        result = row_output(row)
        await db.commit()
        return result
    except Exception:
        await db.rollback()
        raise


@router.put("/{app_id}/records/{row_id}")
async def change_record(
    app_id: str, row_id: int, req: Change, user: User = Depends(get_current_user), db: AsyncSession = Depends(get_db)
):
    try:
        definition = await owned_app(db, user.id, app_id, lock=True)
        check_values(definition, req.values)
        result = await db.execute(
            update(WorkbenchRecord)
            .where(
                WorkbenchRecord.id == row_id,
                WorkbenchRecord.app_id == app_id,
                WorkbenchRecord.user_id == user.id,
                WorkbenchRecord.revision == req.revision,
            )
            .values(values_json=req.values, archived=req.archived, revision=WorkbenchRecord.revision + 1)
            .execution_options(synchronize_session=False)
        )
        if result.rowcount != 1:
            exists = await db.scalar(
                select(WorkbenchRecord.id).where(
                    WorkbenchRecord.id == row_id, WorkbenchRecord.app_id == app_id, WorkbenchRecord.user_id == user.id
                )
            )
            raise HTTPException(
                409 if exists is not None else 404, "记录已更改" if exists is not None else "记录不存在"
            )
        await db.commit()
        return {"id": row_id, "revision": req.revision + 1, "values": req.values, "archived": req.archived}
    except Exception:
        await db.rollback()
        raise
