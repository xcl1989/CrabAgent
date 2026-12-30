"""Strict, in-memory AppSpec V2 validation; this module performs no persistence.

Evolution checks compare two snapshots only. Callers retaining deleted data must
also retain historical IDs if they need to prevent reuse in later revisions.
"""

from datetime import date
from decimal import Decimal, InvalidOperation
from typing import Annotated, Literal

from pydantic import BaseModel, ConfigDict, model_validator
from pydantic import Field as PField

Slug = Annotated[str, PField(min_length=1, max_length=64, pattern=r"^[A-Za-z0-9_-]+$")]
Label = Annotated[str, PField(min_length=1, max_length=200)]


class _Strict(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True, allow_inf_nan=False)


class Field(_Strict):
    id: Slug
    label: Label
    type: Literal["text", "number", "date", "note"]
    required: bool = False


class Table(_Strict):
    id: Slug
    label: Label
    fields: list[Field] = PField(max_length=100)


class Block(_Strict):
    id: Slug
    label: Label
    kind: Literal["live", "records", "goal", "jump", "filter", "note"]
    ref: str = PField(default="", max_length=64)
    index: int | None = PField(default=None, ge=0, le=10000)
    target: float | None = PField(default=None, gt=0, allow_inf_nan=False)
    text: str = PField(default="", max_length=10000)

    @model_validator(mode="after")
    def validate_payload(self):
        if self.kind in ("records", "jump", "goal"):
            if not self.ref:
                raise ValueError("block requires a reference")
        elif self.ref:
            raise ValueError("reference not allowed for this block kind")
        if (self.kind == "live") != (self.index is not None):
            raise ValueError("index is required only for live blocks")
        if (self.kind == "goal") != (self.target is not None):
            raise ValueError("target is required only for goal blocks")
        if self.kind not in ("goal", "note") and self.text:
            raise ValueError("text is allowed only for goal and note blocks")
        return self


class Action(_Strict):
    id: Slug
    label: Label
    kind: Literal["task", "calendar", "report", "push"]
    table: Slug
    titleField: Slug
    fields: list[Slug] = PField(max_length=100)
    dateField: str = PField(default="", max_length=64)


class Page(_Strict):
    id: Slug
    label: Label
    blocks: list[Block] = PField(max_length=100)


class Spec(_Strict):
    schemaVersion: Literal[2]
    title: Label
    tables: list[Table] = PField(max_length=100)
    pages: list[Page] = PField(max_length=100)
    actions: list[Action] = PField(default_factory=list, max_length=100)

    @model_validator(mode="after")
    def validate_graph(self):
        ids: set[str] = set()

        def add(identifier: str):
            if identifier in ids:
                raise ValueError(f"duplicate id: {identifier}")
            ids.add(identifier)

        for table in self.tables:
            add(table.id)
            for field in table.fields:
                add(field.id)
        for page in self.pages:
            add(page.id)
            for block in page.blocks:
                add(block.id)
        for action in self.actions:
            add(action.id)
        tables_by_id = {t.id: t for t in self.tables}
        record_tables = {b.ref for p in self.pages for b in p.blocks if b.kind == "records"}
        for action in self.actions:
            if action.table not in tables_by_id or action.table not in record_tables:
                raise ValueError(f"action requires a table with a records block: {action.table}")
            fields = {f.id: f for f in tables_by_id[action.table].fields}
            if action.titleField not in fields or fields[action.titleField].type != "text":
                raise ValueError("action titleField must reference a text field in its table")
            if len(set(action.fields)) != len(action.fields) or any(f not in fields for f in action.fields):
                raise ValueError("invalid action fields")
            if action.dateField and (
                action.kind not in ("task", "calendar")
                or action.dateField not in fields
                or fields[action.dateField].type != "date"
            ):
                raise ValueError("invalid action dateField")
        tables = {t.id for t in self.tables}
        pages = {p.id for p in self.pages}
        for page in self.pages:
            live = {b.id for b in page.blocks if b.kind == "live"}
            for block in page.blocks:
                if block.kind == "records" and block.ref not in tables:
                    raise ValueError(f"unknown table: {block.ref}")
                if block.kind == "jump" and block.ref not in pages:
                    raise ValueError(f"unknown page: {block.ref}")
                if block.kind == "goal" and block.ref not in live:
                    raise ValueError(f"goal must reference a live block on the same page: {block.ref}")
        return self


def validate_values(table: Table, values: dict[str, str], partial: bool = False) -> None:
    """Validate a record or partial update without converting or modifying it."""
    if not isinstance(values, dict):
        raise ValueError("values must be a dictionary")
    fields = {field.id: field for field in table.fields}
    if any(not isinstance(k, str) or k not in fields for k in values):
        raise ValueError("unknown field ID")
    for field in table.fields:
        if field.id not in values:
            if field.required and not partial:
                raise ValueError(f"missing required field: {field.id}")
            continue
        value = values[field.id]
        if not isinstance(value, str) or len(value) > (10000 if field.type == "note" else 1000):
            raise ValueError(f"invalid value for {field.id}")
        if not value.strip():
            if field.required:
                raise ValueError(f"empty required field: {field.id}")
            continue
        if field.type == "number":
            try:
                number = Decimal(value)
                if not number.is_finite():
                    raise ValueError("number must be finite")
            except InvalidOperation as exc:
                raise ValueError(f"invalid number: {field.id}") from exc
        elif field.type == "date":
            try:
                if len(value) != 10 or date.fromisoformat(value).isoformat() != value:
                    raise ValueError("expected YYYY-MM-DD")
            except ValueError as exc:
                raise ValueError(f"invalid date: {field.id}") from exc


def check_evolution(old: Spec, new: Spec) -> None:
    """Reject incompatible ID reuse between two valid snapshots."""

    def registry(spec: Spec):
        result = {}
        for table in spec.tables:
            result[table.id] = ("table", None, None)
            for field in table.fields:
                result[field.id] = ("field", table.id, field.type)
        for page in spec.pages:
            result[page.id] = ("page", None, None)
            for block in page.blocks:
                result[block.id] = ("block", None, None)
        for action in spec.actions:
            result[action.id] = ("action", action.table, action.kind)
        return result

    before, after = registry(old), registry(new)
    for identifier in before.keys() & after.keys():
        if before[identifier] != after[identifier]:
            raise ValueError(f"incompatible reuse of id: {identifier}")
