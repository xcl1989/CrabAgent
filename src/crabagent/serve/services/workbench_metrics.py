"""Bounded, non-executable financial measures on a single source."""

from collections import defaultdict
from datetime import date
from decimal import ROUND_HALF_UP, Decimal, InvalidOperation
from typing import Literal

from fastapi import HTTPException
from pydantic import BaseModel, ConfigDict, Field


class Measure(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True, str_strip_whitespace=True)
    op: Literal["sum", "avg", "diff", "ratio"] = "sum"
    other: str | None = None
    group: str | None = None
    where: str | None = None
    equals: str | None = Field(default=None, max_length=160)
    dateField: str | None = None
    start: str | None = None
    end: str | None = None
    caption: str | None = Field(default=None, max_length=64)


def validate_measure(b, spec):
    cols = spec["columns"]
    types = spec.get("types", {})
    refs = [b.field, b.other, b.group, b.where, b.dateField]
    bad = any(k is not None and k not in cols for k in refs)
    if b.kind not in ("metric", "rank", "trend"):
        bad |= bool(
            b.other or b.group or b.where or b.equals or b.dateField or b.start or b.end or b.caption or b.op != "sum"
        )
        bad |= (b.kind == "bar") != bool(b.field)
    else:
        bad |= spec.get("type") == "builtin"
        bad |= not b.field or (b.op in ("diff", "ratio")) != bool(b.other) or (b.kind == "rank") != bool(b.group)
        bad |= any(types.get(k, "number") != "number" for k in [b.field, b.other] if k)
        bad |= bool(b.where) != bool(b.equals) or bool(b.start or b.end or b.kind == "trend") and not b.dateField
        bad |= bool(b.dateField and types and types.get(b.dateField) != "date")
        try:
            for value in [b.start, b.end]:
                if value and date.fromisoformat(value).isoformat() != value:
                    bad = True
            if b.start and b.end and b.start > b.end:
                bad = True
        except ValueError:
            bad = True
    if bad:
        raise HTTPException(422, "检查指标列、分组、筛选条件及日期范围")


def amount(v):
    if v is None or v == "":
        return None
    try:
        n = Decimal(str(v))
    except InvalidOperation:
        raise ValueError("not numeric") from None
    if not n.is_finite() or abs(n) >= Decimal("1e21"):
        raise ValueError("invalid amount")
    return n


def calculate(rows, b):
    blocks = defaultdict(list)
    skipped = 0
    for r in rows:
        if b.where and (r[b.where] is None or str(r[b.where]) != b.equals):
            continue
        if b.dateField and (b.start or b.end or b.kind == "trend"):
            try:
                day = date.fromisoformat(str(r[b.dateField])[:10]).isoformat()
            except ValueError:
                skipped += 1
                continue
            if (b.start and day < b.start) or (b.end and day > b.end):
                continue
        key = day[:7] if b.kind == "trend" else str(r[b.group]) if b.group and r[b.group] is not None else "未填写"
        blocks[key].append(r)

    def value(group):
        a = [v for r in group if (v := amount(r[b.field])) is not None]
        if not a:
            return None
        n = sum(a)
        if b.op == "avg":
            n /= len(a)
        if b.other:
            other = [v for r in group if (v := amount(r[b.other])) is not None]
            if not other or (b.op == "ratio" and not sum(other)):
                return None
            n = n - sum(other) if b.op == "diff" else n * 100 / sum(other)
        return str(n.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP))

    pairs = [(k, value(g)) for k, g in blocks.items()]
    if b.kind == "rank":
        pairs = sorted((p for p in pairs if p[1] is not None), key=lambda p: Decimal(p[1]), reverse=True)[:12]
    if b.kind == "trend":
        pairs = sorted(pairs)[-36:]
    return {
        "value": pairs[0][1] if pairs and b.kind == "metric" else None,
        "points": [list(p) for p in pairs] if b.kind != "metric" else [],
        "matched": sum(map(len, blocks.values())),
        "skipped": skipped,
        "definition": b.model_dump(exclude_none=True),
    }
