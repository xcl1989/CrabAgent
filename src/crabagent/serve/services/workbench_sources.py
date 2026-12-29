"""Validated live layouts. Only deployment-approved adapters can invoke an MCP tool."""

import asyncio
import json
import math
from collections import Counter
from pathlib import Path
from typing import Literal

from fastapi import HTTPException
from pydantic import BaseModel, ConfigDict, Field, ValidationError

from crabagent.core.agent.skill.loader import discover_skills
from crabagent.core.config import settings
from crabagent.serve.services import workbench_ai, workbench_bash, workbench_home
from crabagent.serve.services import workbench_external as external
from crabagent.serve.services import workbench_provision as provision
from crabagent.serve.services.workbench_metrics import Measure, calculate, validate_measure


class Strict(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True, str_strip_whitespace=True)


class Adapter(Strict):
    id: str = Field(pattern=r"^[a-z][a-z0-9_-]{0,39}$")
    label: str = Field(min_length=1, max_length=80)
    users: list[int] = Field(min_length=1)
    server: str = Field(min_length=1)
    tool: str = Field(min_length=1)
    arguments: dict = Field(default_factory=dict)
    path: list[str] = Field(default_factory=list, max_length=6)
    columns: list[str] = Field(min_length=1, max_length=8)
    skill: str | None = None
    readOnly: Literal[True]


Width = Literal["quarter", "third", "half", "two_thirds", "full"]


class Binding(Measure):
    width: Width | None = None
    source: str = Field(min_length=1, max_length=64)
    kind: Literal["count", "table", "bar", "metric", "rank", "trend", "projects"]
    field: str | None = None


class Layout(Strict):
    dailyRefresh: bool = False
    title: str = Field(min_length=1, max_length=80)
    refreshSeconds: Literal[300, 900, 3600, 86400] = 300
    bindings: list[Binding] = Field(min_length=1, max_length=16)


class LayoutUpdate(Layout):
    revision: int = Field(ge=1, le=2147483646)


BUILTINS = {
    "tasks": ("待处理任务", ["title", "due", "priority", "status", "overdue"]),
    "todos": ("会话待办", ["title"]),
    "events": ("今日日程", ["title", "start", "end", "allDay"]),
}


def config_path():
    return Path.home() / ".crabagent" / "workbench-sources.json"


def adapters(uid: int, manager):
    try:
        entries = json.loads(config_path().read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}
    result = {}
    if not isinstance(entries, list):
        return result
    skills = None
    for entry in entries:
        try:
            if not isinstance(entry, dict) or entry.get("readOnly") is not True:
                continue
            kind = entry.get("type")
            if kind in ("bash", "api"):
                adapter = (external.Bash if kind == "bash" else external.API).model_validate(entry)
                if uid in adapter.users:
                    result[f"{kind}:{adapter.id}"] = adapter
                continue
            if manager is None:
                continue
            a = Adapter.model_validate(entry)
        except ValidationError:
            continue
        if uid not in a.users or entry["readOnly"] is not True or not all(a.columns):
            continue
        if a.skill:
            if skills is None:
                skills = discover_skills(settings.skill_discovery_dirs())
            if a.skill not in skills:
                continue
        key = ("skill:" if a.skill else "mcp:") + a.id
        result[key] = a
    return result


def connection(manager, a):
    conn = manager.get_connection(a.server)
    if conn and conn.is_connected and any(t.name == a.tool and t.read_only for t in conn._tools):
        return conn
    return None


def catalog(uid, manager):
    result = {k: {"label": v[0], "columns": v[1], "type": "builtin", "online": True} for k, v in BUILTINS.items()}
    for k, a in adapters(uid, manager).items():
        if isinstance(a, external.Source):
            result[k] = {"label": a.label, "columns": a.columns, "type": a.type, "online": external.ready(a)}
            continue
        result[k] = {
            "label": a.label,
            "columns": a.columns,
            "type": "skill" if a.skill else "mcp",
            "skill": a.skill,
            "online": bool(connection(manager, a)),
        }
    for k, a in workbench_bash.references(uid).items():
        result[k] = {"label": a.label, "columns": a.columns, "type": "bash", "online": True, "managed": True}
    for k, a in provision.managed(uid).items():
        result[k] = {"label": a.label, "columns": a.columns, "type": a.type, "online": True, "managed": True}
    for k, data in imported(uid).items():
        result[k] = {"label": data["label"], "columns": data["columns"], "type": "file", "online": True}
    return result


def validate(layout, available, require_online=True):
    if sum(b.kind == "projects" for b in layout.bindings) > 1:
        raise HTTPException(422, "每个看板只能添加一个项目任务组件")
    for b in layout.bindings:
        if b.kind == "projects" and (b.source != "tasks" or b.width not in (None, "full")):
            raise HTTPException(422, "项目任务组件必须使用 tasks 数据源与全宽布局")
        spec = available.get(b.source)
        if not spec:
            raise HTTPException(403, "数据源不存在或未授权")
        if require_online and not spec["online"]:
            raise HTTPException(409, "数据源未连接或未声明只读")
        validate_measure(b, spec)
    return layout


async def plan(question, available, current=None, discover=False):
    sources = {k: v for k, v in available.items() if v["online"]}
    raw = await workbench_ai.complete(
        (
            "优先用已有来源，不得编造数据。若缺少来源，请仅返回 proposal 对象，例如 "
            '{"proposal":{"type":"api","label":"订单","url":"","path":["data","rows"]}}。'
            "API 必须是公开HTTPS GET，用户未给地址则留空让用户填写；path 是定位记录数组的键路径。"
            '本机磁盘或负载用 {"proposal":{"type":"bash","label":"磁盘","recipe":"disk"}}，recipe 仅 disk 或 load。'
            "不得生成任意命令或凭据。不匹配就返回 {}。"
            if discover
            else "仅使用已有来源，不能满足则返回 {}。"
        )
        + "正常情况下返回 JSON 看板配置。示例："
        '{"title":"任务概览","refreshSeconds":300,"bindings":[{"source":"tasks","kind":"count"},'
        '{"source":"tasks","kind":"bar","field":"status"},{"source":"tasks","kind":"table"}]}。'
        "source 必须是 sources 的键。1至16个组件。count 总条数、table 明细、bar 按 field 分组计数，"
        '如需交互式项目管理、任务详情或新建任务，使用 {"kind":"projects","source":"tasks","width":"full"}，最多一个。'
        "另支持 metric 数值、rank 分组降序前12、trend 按月趋势。三者都必须 field 数值列名，op 为 sum/avg/diff/ratio。"
        "diff 是两列合计相减，ratio 是合计相除乘100，二者必须 other 第二列。rank 必须 group 列名。"
        "可选 caption 指标名、where 列名和 equals 精确字符串、dateField 日期列及 "
        "start/end 日期 YYYY-MM-DD；trend 必须 dateField。"
        "严格使用同源 columns，遵循 types。利润需收入与成本，回款率=收款/合同额，不将净现金流称利润。"
        "组件 width 可选 quarter(1/4)、third(1/3)、half(1/2)、two_thirds(2/3) 或 full(全宽)。"
        "刷新秒数仅可选300、900、3600、86400。"
        "若提供current则增量修改，保留未提及的组件及设置。",
        {"question": question, "sources": sources, **({"current": current.model_dump()} if current else {})},
    )
    try:
        result = json.loads(raw.strip().removeprefix("```json").removesuffix("```").strip())
        if discover and isinstance(result, dict) and "proposal" in result:
            proposal = provision.Proposal.model_validate(result["proposal"])
            if proposal.url and proposal.url not in question:
                proposal.url = ""
            return {"proposal": proposal, "script": provision.RECIPES.get(proposal.recipe)}
        layout = Layout.model_validate(result)
    except (ValueError, TypeError):
        raise HTTPException(422, "无法用已授权的数据源生成此看板，请更换需求或手动选择。") from None
    layout.dailyRefresh = bool(current and current.dailyRefresh)
    return validate(layout, sources)


def project(rows, columns):
    if not isinstance(rows, list) or len(rows) > 5000:
        raise ValueError("expected a bounded array")
    projected = []
    for row in rows:
        if not isinstance(row, dict):
            raise ValueError("expected objects")
        item = {}
        for col in columns:
            value = row[col]
            if isinstance(value, str):
                value = value[:160]
            elif isinstance(value, float) and not math.isfinite(value):
                raise ValueError("nonfinite")
            elif value is not None and not isinstance(value, (int, float, bool)):
                raise ValueError("expected scalar")
            item[col] = value
        projected.append(item)
    return projected


async def collect(db, uid, now, layout, manager):
    approved = adapters(uid, manager)
    personal = provision.managed(uid)
    scripts = workbench_bash.references(uid)
    local = None
    files = imported(uid)
    output = {}
    for key in dict.fromkeys(b.source for b in layout.bindings):
        if key in BUILTINS:
            if local is None:
                local = await workbench_home.collect(db, uid, now, limit=5000)
            label, columns = BUILTINS[key]
            rows = local[key]
            if key == "todos":
                rows = [{"title": s} for s in rows]
            total = local["counts"][key]
        elif key in scripts:
            ref = scripts[key]
            rows = await workbench_bash.collect(db, uid, ref)
            label, columns, total = ref.label, ref.columns, len(rows)
        elif key.startswith("managed:"):
            if key not in personal:
                raise HTTPException(403, "数据源已撤销")
            a = personal[key]
            rows = await provision.read(a.proposal)
            label, columns, total = a.label, a.columns, len(rows)
        elif key.startswith("file:"):
            if key not in files:
                raise HTTPException(403, "数据源不存在或未授权")
            data = files[key]
            label, columns, rows = data["label"], data["columns"], data["rows"]
            total = len(rows)
        else:
            if key not in approved:
                raise HTTPException(403, "数据源不存在或未授权")
            a = approved[key]
            if isinstance(a, external.Source):
                raw = await external.fetch(a)
            else:
                conn = connection(manager, a)
                if not conn:
                    raise ValueError("unavailable")
                async with asyncio.timeout(12):
                    raw = await conn.call_tool(a.tool, a.arguments)
            if not isinstance(raw, str) or len(raw) > 1_000_000:
                raise ValueError("expected bounded JSON")
            rows = json.loads(raw)
            for part in a.path:
                rows = rows[part]
            label, columns = a.label, a.columns
            total = len(rows)
        rows = project(rows, columns)
        groups = {}
        measures = {}
        for i, b in enumerate(layout.bindings):
            if b.source != key:
                continue
            if b.kind in ("metric", "rank", "trend"):
                if total > len(rows):
                    raise ValueError("partial source")
                measures[str(i)] = calculate(rows, b)
            elif b.field:
                counts = Counter("未填写" if r[b.field] is None else str(r[b.field]) for r in rows)
                groups[b.field] = [list(pair) for pair in counts.most_common(12)]
        # Do not send raw rows to chat for aggregate-only bindings.
        detail = any(b.source == key and b.kind == "table" for b in layout.bindings)
        output[key] = {
            "label": label,
            "columns": columns,
            "total": total,
            "rows": rows[:12] if detail else [],
            "groups": groups,
            "measures": measures,
            "sampleSize": len(rows),
        }
    return output


# Imported datasets are private to the authenticated user. Files are normalized JSON,
# never executable spreadsheets, and identifiers are server-generated UUIDs.
def imports_dir(uid):
    return Path.home() / ".crabagent" / "workbench-imports" / str(int(uid))


def imported(uid):
    import re

    result = {}
    root = imports_dir(uid)
    if not root.is_dir():
        return result
    for f in root.glob("*.json"):
        if not re.fullmatch(r"[0-9a-f]{32}\.json", f.name) or f.is_symlink():
            continue
        try:
            data = json.loads(f.read_text(encoding="utf-8"))
            if not isinstance(data["label"], str) or not isinstance(data["columns"], list):
                continue
            project(data["rows"], data["columns"])
            result["file:" + f.stem] = data
        except (OSError, ValueError, KeyError, TypeError):
            continue
    return result


def import_table(uid, filename, content):
    import csv
    import io
    import os
    import uuid
    import zipfile
    from datetime import date, datetime

    if len(content) > 5_000_000:
        raise HTTPException(413, "文件超过 5 MB")
    suffix = Path(filename).suffix.lower()
    try:
        if suffix == ".csv":
            table = list(csv.reader(io.StringIO(content.decode("utf-8-sig"), newline=""), strict=True))
        elif suffix == ".xlsx":
            with zipfile.ZipFile(io.BytesIO(content)) as archive:
                infos = archive.infolist()
                if len(infos) > 1000 or sum(i.file_size for i in infos) > 25_000_000:
                    raise ValueError("expanded file too large")
            try:
                import openpyxl
            except ImportError:
                raise HTTPException(503, "Excel 导入需要安装 openpyxl") from None
            book = openpyxl.load_workbook(io.BytesIO(content), read_only=True, data_only=False, keep_links=False)
            try:
                sheet = book.active
                if sheet.max_row > 5001 or sheet.max_column > 8:
                    raise ValueError("sheet too large")
                table = []
                for row in sheet.iter_rows():
                    if any(c.data_type == "f" for c in row):
                        raise ValueError("formula not allowed")
                    table.append([c.value for c in row])
            finally:
                book.close()
        else:
            raise HTTPException(422, "仅支持 CSV 和 XLSX")
        if not table or len(table) > 5001:
            raise ValueError("row limit")
        columns = table[0]
        if not 1 <= len(columns) <= 8 or any(not isinstance(c, str) or not c.strip() or len(c) > 80 for c in columns):
            raise ValueError("invalid columns")
        columns = [c.strip() for c in columns]
        if len(set(columns)) != len(columns):
            raise ValueError("duplicate columns")
        rows = []
        for values in table[1:]:
            if len(values) > len(columns):
                raise ValueError("too many cells")
            values = list(values) + [None] * (len(columns) - len(values))
            values = [v.isoformat() if isinstance(v, (date, datetime)) else v for v in values]
            rows.append(dict(zip(columns, values)))
        rows = project(rows, columns)
    except HTTPException:
        raise
    except Exception:
        raise HTTPException(422, "文件格式或数据无效；最多 5000 行、8 列，不支持公式") from None
    label = Path(filename.replace("\\", "/")).name[:80] or "导入数据"
    data = {"label": label, "columns": columns, "rows": rows}
    root = imports_dir(uid)
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    ident = uuid.uuid4().hex
    path = root / (ident + ".json")
    with os.fdopen(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, allow_nan=False)
    return {"id": "file:" + ident, "label": label, "columns": columns, "total": len(rows)}


def remove_import(uid, key):
    import re

    if not re.fullmatch(r"file:[0-9a-f]{32}", key):
        raise HTTPException(404, "数据源不存在")
    path = imports_dir(uid) / (key[5:] + ".json")
    if path.is_symlink() or not path.is_file():
        raise HTTPException(404, "数据源不存在")
    path.unlink()
