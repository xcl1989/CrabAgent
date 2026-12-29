"""Definitions and validation for user-owned, non-executable record apps."""

from datetime import date
from decimal import Decimal, InvalidOperation
from typing import Literal
from uuid import uuid4

from pydantic import BaseModel, ConfigDict, Field, model_validator
from sqlalchemy.ext.asyncio import AsyncSession

from crabagent.core.database import WorkbenchApp


class Strict(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True)


class RecordField(Strict):
    label: str = Field(min_length=1, max_length=120)
    type: Literal["text", "number", "date", "select", "note"]
    required: bool
    options: list[str] = Field(max_length=20)

    @model_validator(mode="after")
    def validate_field(self):
        if not self.label.strip():
            raise ValueError("字段名称不能为空")
        if self.type == "select":
            if not 2 <= len(self.options) <= 20 or any(not x.strip() or len(x) > 120 for x in self.options):
                raise ValueError("选择字段须有 2 至 20 个非空选项")
            if len(set(self.options)) != len(self.options):
                raise ValueError("选项不能重复")
        elif self.options:
            raise ValueError("非选择字段不能设置选项")
        return self


class Definition(Strict):
    title: str = Field(min_length=1, max_length=200)
    fields: list[RecordField] = Field(min_length=1, max_length=12)
    dueIndex: int | None

    @model_validator(mode="after")
    def validate_definition(self):
        if not self.title.strip():
            raise ValueError("标题不能为空")
        if self.fields[0].type != "text" or not self.fields[0].required:
            raise ValueError("首字段必须是必填文本")
        if self.dueIndex is not None and (
            self.dueIndex < 0 or self.dueIndex >= len(self.fields) or self.fields[self.dueIndex].type != "date"
        ):
            raise ValueError("dueIndex 必须指向日期字段")
        return self


def validate_values(definition: Definition, values: list[str]) -> None:
    if len(values) != len(definition.fields):
        raise ValueError("记录值数量必须与字段数量一致")
    for field, value in zip(definition.fields, values):
        if len(value) > 10000:
            raise ValueError("字段值过长")
        if value == "":
            if field.required:
                raise ValueError(f"{field.label} 为必填字段")
            continue
        if not value.strip():
            raise ValueError(f"{field.label} 不能为空白，请使用空字符串")
        if field.type == "select" and value not in field.options:
            raise ValueError(f"{field.label} 的选项无效")
        if field.type == "date":
            try:
                if len(value) != 10 or date.fromisoformat(value).isoformat() != value:
                    raise ValueError()
            except ValueError:
                raise ValueError(f"{field.label} 的日期须为 YYYY-MM-DD") from None
        if field.type == "number":
            try:
                number = Decimal(value)
                if not number.is_finite() or value != value.strip():
                    raise ValueError()
            except (InvalidOperation, ValueError):
                raise ValueError(f"{field.label} 的数字无效") from None


async def create(db: AsyncSession, uid: int, definition: Definition) -> dict:
    data = {"kind": "records", **definition.model_dump()}
    row = WorkbenchApp(id=uuid4().hex, user_id=uid, revision=1, data=data)
    result = {"id": row.id, "revision": row.revision, **data}
    db.add(row)
    try:
        await db.commit()
    except Exception:
        await db.rollback()
        raise
    return result
