"""Chat-created Bash connections: explicit persistent execution grant, not a layout command."""

import asyncio
import hashlib
import json
import os
import re
import tempfile
from uuid import uuid4

from fastapi import HTTPException
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import select

from crabagent.core.database import Conversation, User, WorkbenchState
from crabagent.serve.services import workbench_external as external
from crabagent.serve.services import workbench_provision as provision


class ScriptRequest(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True)
    label: str = Field(min_length=1, max_length=80)
    script: str = Field(min_length=1, max_length=4096)
    columns: list[str] = Field(default_factory=list, max_length=32)
    path: list[str] = Field(default_factory=list, max_length=6)


class Reference(external.Source):
    digest: str = Field(pattern="^[0-9a-f]{64}$")


def directory(uid):
    return provision.directory(uid) / "approved"


def references(uid):
    result = {}
    for path in directory(uid).glob("*.json"):
        try:
            if path.is_symlink() or not path.is_file():
                continue
            ref = Reference.model_validate_json(path.read_bytes())
            if ref.users == [uid] and ref.id == path.stem:
                result["bash:" + ref.id] = ref
        except (ValueError, OSError):
            continue
    return result


def grant_key(uid, ident):
    return f"wb_bash:{uid}:{ident}"


async def admin(db, uid, sid):
    return await db.scalar(
        select(User.id)
        .join(Conversation, Conversation.user_id == User.id)
        .where(Conversation.session_id == sid, User.id == uid, User.enabled.is_(True), User.role == "admin")
    )


async def run(req):
    try:
        async with asyncio.timeout(30):
            text = await external.run_script(("set -eo pipefail\n" + req.script + "\n").encode(), [], business=True)
        rows = json.loads(text)
        for key in req.path:
            rows = rows[key]
        if isinstance(rows, dict):
            rows = [rows]
        if not isinstance(rows, list) or len(rows) > 5000 or not all(isinstance(r, dict) for r in rows):
            raise ValueError()
        return rows
    except TimeoutError:
        raise HTTPException(504, "Bash 取数超过 30 秒") from None
    except (ValueError, TypeError, KeyError, IndexError, OSError, RecursionError):
        raise HTTPException(
            422, "Bash 试读失败。检查 CLI 登录、退出码、JSON 路径；stdout 仅输出 JSON 对象数组，最多 5000 行、1 MB。"
        ) from None


def digest(payload):
    return hashlib.sha256(payload.encode()).hexdigest()


async def collect(db, uid, ref):
    payload = await db.scalar(
        select(WorkbenchState.value).where(
            WorkbenchState.key == grant_key(uid, ref.id),
            select(User.id).where(User.id == uid, User.role == "admin", User.enabled.is_(True)).exists(),
        )
    )
    if not payload or digest(payload) != ref.digest:
        raise HTTPException(403, "脚本未获批准或授权已失效")
    req = ScriptRequest.model_validate_json(payload)
    if req.columns != ref.columns:
        raise HTTPException(403, "授权字段已变化")
    return await run(req)


async def register(db, uid, sid, data, context):
    from crabagent.serve.services.workbench_sources import project

    if not await admin(db, uid, sid):
        raise HTTPException(403, "仅管理员可批准服务器上的业务脚本")
    if (
        not getattr(context, "confirm_callback", None)
        or not getattr(context, "tool_registry", None)
        or not context.tool_registry.get("bash")
        or context.tool_permissions.get("bash") == "deny"
        or context.metadata.get("_agent_origin")
    ):
        raise HTTPException(403, "请在启用 Bash 且可人工确认的主对话中创建连接")
    req = ScriptRequest.model_validate(data)
    if (
        not req.label.strip()
        or not req.script.strip()
        or any(not c.strip() or len(c) > 80 for c in req.columns)
        or len(set(req.columns)) != len(req.columns)
        or any(len(k) > 80 for k in req.path)
        or re.search(r"[\x00-\x08\x0b-\x1f\x7f\u202a-\u202e\u2066-\u2069]", req.script + req.label)
    ):
        raise HTTPException(422, "请检查脚本、名称和列名")
    if re.search(r"(?i)(--api-key\b|authorization\s*:|(?:password|api[_-]?key|token)\s*=\s*[^$\s])", req.script):
        raise HTTPException(422, "请使用 CLI 本机登录配置，不能在脚本中写入凭证")
    await db.rollback()
    notice = (
        "授权试读并保存为可重复执行的数据源。看板打开、手动或后台刷新时将再次执行，直到删除连接。"
        "脚本以本机服务账号运行，非沙箱，请审核全部命令。\n"
        f"名称：{req.label}\n字段：{req.columns or '自动识别所有公共标量列'}\n路径：{req.path}\n"
        f"工作目录：/\nset -eo pipefail\n{req.script}"
    )
    if not await context.confirm("workbench_bash_source", {"command": notice}):
        raise HTTPException(403, "未批准，不执行、不保存。请勿自动重试。")
    if not await admin(db, uid, sid):
        raise HTTPException(403, "授权已失效")
    await db.rollback()
    rows = await run(req)
    if not req.columns and rows:
        req.columns = [
            k
            for k in rows[0]
            if k
            and k == k.strip()
            and len(k) <= 80
            and all(k in r and not isinstance(r[k], (list, dict)) for r in rows)
        ]
    if not 1 <= len(req.columns) <= 32 or any(k != k.strip() for k in req.columns):
        raise HTTPException(422, "请明确指定 1–32 个公共列名，空结果也需给出 columns")
    try:
        project(rows, req.columns)
    except (ValueError, KeyError, TypeError):
        raise HTTPException(422, "输出缺少指定字段，或字段不是标量") from None
    if not await admin(db, uid, sid):
        raise HTTPException(403, "授权已失效")
    ident = "b" + uuid4().hex
    payload = req.model_dump_json()
    ref = Reference(id=ident, users=[uid], label=req.label, columns=req.columns, readOnly=True, digest=digest(payload))
    root = directory(uid)
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    target = root / (ident + ".json")
    db.add(WorkbenchState(key=grant_key(uid, ident), value=payload))
    try:
        with tempfile.NamedTemporaryFile(dir=root, delete=False) as f:
            f.write(ref.model_dump_json().encode())
        os.replace(f.name, target)
        await db.commit()
    except Exception:
        target.unlink(missing_ok=True)
        await db.rollback()
        raise
    return {
        "id": "bash:" + ident,
        "type": "bash",
        "label": ref.label,
        "columns": ref.columns,
        "total": len(rows),
        "next": "使用返回的 id 作为 source，调用 create_live 或 update，再 refresh。不要改用 demo。",
    }
