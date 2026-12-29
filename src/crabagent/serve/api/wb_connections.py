"""Private workbench connections; discovery never invokes external tools."""

import asyncio
import base64
import binascii
import os
import tempfile
from datetime import datetime

from fastapi import APIRouter, Depends, HTTPException, Request
from pydantic import Field
from sqlalchemy import delete as sql_delete
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from crabagent.core.database import User, WorkbenchState, get_db
from crabagent.serve.deps import get_current_user
from crabagent.serve.services import workbench_sources as sources

router = APIRouter(prefix="/connections", tags=["workbench connections"])


class Upload(sources.Strict):
    filename: str = Field(min_length=1, max_length=255)
    content: str = Field(max_length=6_666_668)


@router.get("")
async def list_connections(request: Request, user: User = Depends(get_current_user)):
    manager = getattr(request.app.state, "mcp_manager", None)
    catalog = sources.catalog(user.id, manager)
    return [{"id": k, **v} for k, v in catalog.items() if v["type"] != "builtin"]


@router.post("/import")
async def upload(req: Upload, user: User = Depends(get_current_user)):
    try:
        content = base64.b64decode(req.content, validate=True)
    except (ValueError, binascii.Error):
        raise HTTPException(422, "文件编码无效") from None
    return await asyncio.to_thread(sources.import_table, user.id, req.filename, content)


@router.delete("/{source_id}")
async def delete(source_id: str, user: User = Depends(get_current_user), db: AsyncSession = Depends(get_db)):
    if source_id.startswith("bash:"):
        scripts = sources.workbench_bash
        ref = scripts.references(user.id).get(source_id)
        if not ref:
            raise HTTPException(404, "数据源不存在")
        await db.execute(sql_delete(WorkbenchState).where(WorkbenchState.key == scripts.grant_key(user.id, ref.id)))
        await db.commit()
        (scripts.directory(user.id) / (ref.id + ".json")).unlink(missing_ok=True)
    elif source_id.startswith("managed:"):
        sources.provision.remove(user.id, source_id)
    else:
        sources.remove_import(user.id, source_id)
    return {"ok": True}


@router.post("/{source_id}/validate")
async def validate_connection(source_id: str, request: Request, user: User = Depends(get_current_user)):
    manager = getattr(request.app.state, "mcp_manager", None)
    spec = sources.catalog(user.id, manager).get(source_id)
    if not spec or spec["type"] == "builtin":
        raise HTTPException(404, "数据源不存在或未授权")
    if not spec["online"]:
        raise HTTPException(409, "数据源未连接或未声明只读")
    return {"id": source_id, **spec, "valid": True}


@router.get("/{source_id}/detail")
async def connection_detail(
    source_id: str,
    request: Request,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    manager = getattr(request.app.state, "mcp_manager", None)
    spec = sources.catalog(user.id, manager).get(source_id)
    if not spec or spec["type"] == "builtin":
        raise HTTPException(404, "数据源不存在或未授权")
    info = {"id": source_id, **spec}
    if source_id.startswith("file:"):
        data = sources.imported(user.id).get(source_id)
        if not data:
            raise HTTPException(404, "数据源不存在")
        info["total"] = len(data["rows"])
        info["sample"] = data["rows"][:10]
        return info
    if source_id.startswith("bash:"):
        ref = sources.workbench_bash.references(user.id).get(source_id)
        if ref:
            if getattr(user, "role", None) == "admin":
                payload = await db.scalar(
                    select(WorkbenchState.value).where(
                        WorkbenchState.key == sources.workbench_bash.grant_key(user.id, ref.id)
                    )
                )
                if payload and sources.workbench_bash.digest(payload) == ref.digest:
                    req = sources.workbench_bash.ScriptRequest.model_validate_json(payload)
                    info["script"] = req.script
                    info["path"] = req.path
            return info
    if source_id.startswith("managed:"):
        managed = sources.provision.managed(user.id).get(source_id)
        if managed:
            info["url"] = managed.proposal.url
            info["path"] = managed.proposal.path
            info["recipe"] = managed.proposal.recipe
            if managed.proposal.recipe:
                info["script"] = sources.provision.RECIPES.get(managed.proposal.recipe, "")
            return info
    approved = sources.adapters(user.id, manager).get(source_id)
    if approved is not None:
        if isinstance(approved, sources.external.API):
            info["url"] = approved.url
            info["path"] = approved.path
        elif isinstance(approved, sources.external.Bash):
            info["path"] = approved.path
        else:
            info["server"] = approved.server
            info["tool"] = approved.tool
            info["path"] = approved.path
    return info


@router.post("/{source_id}/preview")
async def preview_connection(
    source_id: str,
    request: Request,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    manager = getattr(request.app.state, "mcp_manager", None)
    spec = sources.catalog(user.id, manager).get(source_id)
    if not spec or spec["type"] == "builtin":
        raise HTTPException(404, "数据源不存在或未授权")
    if not spec["online"]:
        raise HTTPException(409, "数据源未连接或未声明只读")
    layout = sources.Layout(title="preview", bindings=[sources.Binding(source=source_id, kind="table")])
    try:
        result = await sources.collect(db, user.id, datetime.now(), layout, manager)
    except HTTPException:
        raise
    except (ValueError, KeyError, TypeError, TimeoutError, ArithmeticError):
        raise HTTPException(422, "试读失败，请检查数据源配置或本机环境") from None
    dataset = result[source_id]
    return {
        "id": source_id,
        "columns": dataset["columns"],
        "rows": dataset["rows"][:10],
        "total": dataset["total"],
    }


class Rename(sources.Strict):
    label: str = Field(min_length=1, max_length=80)


@router.patch("/{source_id}")
async def rename_connection(
    source_id: str,
    req: Rename,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    label = req.label.strip()
    if not label:
        raise HTTPException(422, "名称不能为空")
    if source_id.startswith("file:"):
        data = sources.imported(user.id).get(source_id)
        if not data:
            raise HTTPException(404, "数据源不存在")
        root = sources.imports_dir(user.id)
        target = root / (source_id[5:] + ".json")
        updated = {**data, "label": label}
        with tempfile.NamedTemporaryFile(dir=root, delete=False) as f:
            import json

            f.write(json.dumps(updated, ensure_ascii=False, allow_nan=False).encode("utf-8"))
        os.replace(f.name, target)
        return {"id": source_id, "label": label}
    if source_id.startswith("managed:"):
        src = sources.provision.managed(user.id).get(source_id)
        if not src:
            raise HTTPException(404, "数据源不存在")
        updated = src.model_copy(
            update={"label": label, "proposal": src.proposal.model_copy(update={"label": label})}
        )
        root = sources.provision.directory(user.id)
        with tempfile.NamedTemporaryFile(dir=root, delete=False) as f:
            f.write(updated.model_dump_json().encode("utf-8"))
        os.replace(f.name, root / (src.id + ".json"))
        return {"id": source_id, "label": label}
    if source_id.startswith("bash:"):
        scripts = sources.workbench_bash
        ref = scripts.references(user.id).get(source_id)
        if not ref:
            raise HTTPException(404, "数据源不存在")
        if getattr(user, "role", None) != "admin":
            raise HTTPException(403, "仅管理员可修改 Bash 数据源")
        state = await db.scalar(select(WorkbenchState).where(WorkbenchState.key == scripts.grant_key(user.id, ref.id)))
        if not state or scripts.digest(state.value) != ref.digest:
            raise HTTPException(403, "脚本授权已失效")
        parsed = scripts.ScriptRequest.model_validate_json(state.value)
        new_payload = parsed.model_copy(update={"label": label}).model_dump_json()
        new_ref = ref.model_copy(update={"label": label, "digest": scripts.digest(new_payload)})
        root = scripts.directory(user.id)
        target = root / (ref.id + ".json")
        state.value = new_payload
        with tempfile.NamedTemporaryFile(dir=root, delete=False) as f:
            f.write(new_ref.model_dump_json().encode("utf-8"))
        try:
            os.replace(f.name, target)
            await db.commit()
        except Exception:
            await db.rollback()
            raise
        return {"id": source_id, "label": label}
    raise HTTPException(403, "系统预置数据源不支持重命名")


class Trial(sources.Strict):
    proposal: sources.provision.Proposal
    confirmed: bool
    columns: list[str] | None = Field(default=None, min_length=1, max_length=32)


@router.post("/trial")
async def trial(req: Trial, user: User = Depends(get_current_user)):
    proposal = req.proposal
    if not req.confirmed or (proposal.type == "bash" and getattr(user, "role", None) != "admin"):
        raise HTTPException(403, "本机采集仅管理员可确认，外部读取需明确确认")
    if proposal.type == "api" and not proposal.url:
        raise HTTPException(422, "请填写公开接口地址")
    try:
        rows = await sources.provision.read(proposal)
        if not rows:
            raise ValueError("没有记录，无法推断字段")
        cols = [
            k
            for k in rows[0]
            if k.strip() and len(k) <= 80 and all(k in r and not isinstance(r[k], (list, dict)) for r in rows)
        ][:32]
        if not cols:
            raise ValueError("没有可用的公共字段，请调整返回路径")
        chosen = req.columns or cols
        if len(set(chosen)) != len(chosen) or set(chosen) - set(cols):
            raise ValueError("字段已变化，请重新试读")
        sample = sources.project(rows, chosen)
    except (ValueError, KeyError, TypeError) as e:
        raise HTTPException(422, str(e)) from None
    if not req.columns:
        return {"columns": cols, "sample": sample[:3], "total": len(rows)}
    key = sources.provision.persist(user.id, proposal, chosen)
    return {
        "id": key,
        "columns": chosen,
        "label": proposal.label,
        "type": proposal.type,
        "online": True,
        "managed": True,
    }
