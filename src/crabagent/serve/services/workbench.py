"""Validated, user-scoped workbench data and atomic revision updates."""

from typing import Literal
from uuid import uuid4

from fastapi import HTTPException
from pydantic import BaseModel, ConfigDict, Field, StrictBool, field_validator
from sqlalchemy import delete, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from crabagent.core.database import WorkbenchApp, WorkbenchSnapshot


class Item(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True, allow_inf_nan=False)
    label: str = Field(min_length=1, max_length=120)
    values: list[float] = Field(min_length=1, max_length=500)


class Tile(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True, str_strip_whitespace=True)
    kind: Literal["metric", "line", "bar", "table", "note", "timeline"]
    title: str = Field(min_length=1, max_length=80)
    series: int = Field(default=0, ge=0, lt=50)
    width: Literal["quarter", "third", "half", "two_thirds", "full"] = "half"
    text: str = Field(default="", max_length=1200)


class AppInput(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True, allow_inf_nan=False)
    title: str = Field(min_length=1, max_length=200)
    chart: Literal["line", "bar"]
    items: list[Item] = Field(min_length=1, max_length=50)
    unit: str = Field(max_length=80)
    demo: StrictBool
    tiles: list[Tile] = Field(default_factory=list, max_length=12)

    @field_validator("tiles")
    @classmethod
    def valid_tiles(cls, tiles, info):
        for tile in tiles:
            if tile.kind in ("note", "timeline"):
                if not tile.text:
                    raise ValueError("text required")
            elif tile.kind != "table" and tile.series >= len(info.data.get("items", [])):
                raise ValueError("unknown series")
        return tiles

    @field_validator("title")
    @classmethod
    def title_nonblank(cls, value):
        if not value.strip():
            raise ValueError("title cannot be blank")
        return value


class AppUpdate(AppInput):
    revision: int = Field(ge=1, le=2147483646)


def output(row: WorkbenchApp) -> dict:
    return {"id": row.id, "revision": row.revision, **row.data}


async def list_apps(db: AsyncSession, user_id: int) -> list[dict]:
    rows = (
        await db.scalars(select(WorkbenchApp).where(WorkbenchApp.user_id == user_id).order_by(WorkbenchApp.id))
    ).all()
    return [output(row) for row in rows]


async def create_app(db: AsyncSession, user_id: int, req: AppInput) -> dict:
    row = WorkbenchApp(id=uuid4().hex, user_id=user_id, revision=1, data=req.model_dump())
    db.add(row)
    await db.commit()
    return output(row)


async def update_app(db: AsyncSession, user_id: int, app_id: str, req: AppUpdate) -> dict:
    data = req.model_dump(exclude={"revision"})
    result = await db.execute(
        update(WorkbenchApp)
        .where(
            WorkbenchApp.id == app_id,
            WorkbenchApp.user_id == user_id,
            WorkbenchApp.revision == req.revision,
            WorkbenchApp.data["kind"].as_string().is_(None),
            ~select(WorkbenchSnapshot.app_id).where(WorkbenchSnapshot.app_id == app_id).exists(),
        )
        .execution_options(synchronize_session=False)
        .values(data=data, revision=WorkbenchApp.revision + 1)
    )
    if result.rowcount != 1:
        exists = await db.scalar(
            select(WorkbenchApp.id).where(WorkbenchApp.id == app_id, WorkbenchApp.user_id == user_id)
        )
        await db.rollback()
        raise HTTPException(
            status_code=409 if exists else 404, detail="Revision conflict" if exists else "Application not found"
        )
    await db.commit()
    return {"id": app_id, "revision": req.revision + 1, **data}


async def delete_app(db: AsyncSession, user_id: int, app_id: str) -> dict:
    row = await db.get(WorkbenchApp, app_id)
    if not row or row.user_id != user_id:
        raise HTTPException(status_code=404, detail="Application not found")
    await db.execute(
        delete(WorkbenchSnapshot).where(
            WorkbenchSnapshot.app_id == app_id,
            WorkbenchSnapshot.user_id == user_id,
        )
    )
    from crabagent.core.database import WorkbenchRecord, WorkbenchState

    await db.execute(
        delete(WorkbenchRecord).where(WorkbenchRecord.app_id == app_id, WorkbenchRecord.user_id == user_id)
    )

    await db.execute(delete(WorkbenchState).where(WorkbenchState.key == f"wb_alert:{user_id}:{app_id}"))
    await db.delete(row)
    await db.commit()
    return {"ok": True, "id": app_id}
