"""One-way desktop links. Dedicated opaque credentials never authorize regular API routes."""

import asyncio
import hashlib
import ipaddress
import json
import re
import secrets
import time
from datetime import datetime, timedelta
from typing import Literal
from urllib.parse import urlsplit

import httpx
from fastapi import APIRouter, Depends, HTTPException, Request
from pydantic import BaseModel, ConfigDict, Field, SecretStr, ValidationError
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError

from crabagent.core.database import LinkPeer, LinkReceipt, Task, TaskRequest, User, get_db
from crabagent.core.provider_store import _get_fernet
from crabagent.serve.api import link_update as updates
from crabagent.serve.api.handoff import _run_handoff
from crabagent.serve.api.task_request import DecisionRequest, _decide

router = APIRouter(prefix="/link/devices", tags=["link"])
Scope = Literal["delegate", "approve", "update"]
TAILNET = ipaddress.ip_network("100.64.0.0/10")


def origin(value):
    try:
        parsed = urlsplit(value.strip())
        addr = ipaddress.IPv4Address(parsed.hostname or "")
        if (
            addr in TAILNET
            and parsed.scheme == "http"
            and parsed.port == 5210
            and value.strip().rstrip("/") == f"http://{addr}:5210"
        ):
            return f"http://{addr}:5210"
    except ValueError:
        pass
    raise HTTPException(400, "仅支持 Tailscale IPv4 节点，格式 http://<地址>:5210")


class Strict(BaseModel):
    model_config = ConfigDict(extra="forbid")


class Invite(Strict):
    name: str = Field(min_length=1, max_length=80)
    scopes: list[Scope] = Field(default_factory=list, max_length=3)


class Connect(Strict):
    name: str = Field(min_length=1, max_length=80)
    address: str = Field(max_length=100)
    code: SecretStr


class Action(Strict):
    action: Literal[
        "status",
        "info",
        "task",
        "result",
        "update/latest",
        "send",
        "approve",
        "reject",
        "update",
        "update/check",
        "update/apply",
        "update/cancel",
        "disconnect",
    ]
    data: dict = Field(default_factory=dict)


class Work(Strict):
    operation: str = Field(pattern="^[0-9a-f]{32}$")
    message: str = Field(min_length=1, max_length=4000)


class TaskLookup(Strict):
    task_id: int = Field(strict=True, gt=0, le=2**63 - 1)


class Vote(Strict):
    key: str = Field(min_length=1, max_length=64)
    version: str = Field(max_length=200)


def digest(value):
    return hashlib.sha256(value.encode()).hexdigest()


def public(peer):
    return dict(id=peer.id, name=peer.name, origin=peer.origin, scopes=peer.scopes, last_seen=peer.last_seen)


async def owner(user=Depends(updates.admin)):
    if len(updates.settings.jwt_secret) < 32:
        raise HTTPException(403, "设备互联需先设置独立的强 CRAB_JWT_SECRET（至少 32 字符）")
    return user


@router.get("")
async def peers(uid=Depends(owner), db=Depends(get_db)):
    rows = await db.scalars(
        select(LinkPeer)
        .where(LinkPeer.user_id == uid, LinkPeer.revoked.is_(False))
        .order_by(LinkPeer.created_at.desc())
    )
    return [public(row) for row in rows]


@router.post("/invite")
async def invite(req: Invite, request: Request, uid=Depends(owner)):
    state = request.app.state
    if not hasattr(state, "link_invites"):
        state.link_invites = {}
    code = secrets.token_urlsafe(32)
    state.link_invites[uid] = (digest(code), time.monotonic() + 300, req)
    return dict(code=code)


class Redeem(Strict):
    code: SecretStr


@router.post("/redeem")
async def redeem(req: Redeem, request: Request, db=Depends(get_db)):
    invites = getattr(request.app.state, "link_invites", {})
    hashed = digest(req.code.get_secret_value())
    for uid, (expected, until, invite_data) in list(invites.items()):
        if secrets.compare_digest(hashed, expected) and time.monotonic() < until:
            del invites[uid]
            key = secrets.token_urlsafe(36)
            peer = LinkPeer(user_id=uid, name=invite_data.name, scopes=invite_data.scopes, credential=digest(key))
            db.add(peer)
            await db.commit()
            return dict(key=f"{peer.id}.{key}", scopes=peer.scopes)
    raise HTTPException(403, "配对码无效或已过期")


async def verify_destination(address):
    # CGNAT addresses alone do not establish that traffic uses a tailnet.
    from crabagent.serve.api import tailscale

    cli = tailscale.find_cli()
    if cli:
        code, text = await tailscale._run(cli, "status", "--json")
        state = tailscale._parse_status(text) if not code else {}
        if state.get("BackendState") == "Running" and any(
            urlsplit(address).hostname in (peer.get("TailscaleIPs") or [])
            for peer in (state.get("Peer") or {}).values()
        ):
            return
    raise HTTPException(403, "目标不是当前 Tailscale 对端，或无法读取 Tailscale 状态")


async def exchange(address, body, key=None):
    url = origin(address) + "/api/link/devices/" + ("rpc" if key else "redeem")
    await verify_destination(address)
    headers = {"X-Link-Key": key} if key else {}
    try:
        async with (
            asyncio.timeout(35),
            httpx.AsyncClient(timeout=30, trust_env=False, follow_redirects=False) as client,
        ):
            async with client.stream("POST", url, json=body, headers=headers) as response:
                if response.status_code in (401, 403):
                    raise HTTPException(403, "配对或操作授权无效，请核对目标设备")
                if response.status_code == 404:
                    raise HTTPException(404, "目标节点不支持该操作或找不到任务")
                if response.status_code == 409:
                    raise HTTPException(409, "目标节点忙、确认已失效或请求已处理，请刷新核对")
                if response.status_code == 400:
                    raise HTTPException(400, "请检查目标节点的默认工作区和请求内容")
                response.raise_for_status()
                buf = bytearray()
                async for block in response.aiter_bytes():
                    buf.extend(block)
                    if len(buf) > 1024 * 1024:
                        raise ValueError("oversize")
                result = json.loads(buf)
                if not isinstance(result, dict):
                    raise ValueError("invalid response")
                return result
    except (httpx.HTTPError, TimeoutError, ValueError) as exc:
        raise HTTPException(502, "节点未响应或结果未知，请刷新核对，勿重复提交") from exc


@router.post("/connect")
async def connect(req: Connect, uid=Depends(owner), db=Depends(get_db)):
    address = origin(req.address)
    result = await exchange(address, {"code": req.code.get_secret_value()})
    key = result.get("key", "")
    if not isinstance(key, str) or not re.fullmatch(r"[a-f0-9]{32}\.[A-Za-z0-9_-]{48}", key):
        raise HTTPException(502, "配对回执无效")
    row = LinkPeer(
        user_id=uid,
        name=req.name,
        origin=address,
        credential=_get_fernet().encrypt(key.encode()).decode(),
        scopes=[s for s in ("delegate", "approve", "update") if s in result.get("scopes", [])],
    )
    db.add(row)
    await db.commit()
    return public(row)


@router.delete("/{peer_id}")
async def revoke(peer_id: str, uid=Depends(owner), db=Depends(get_db)):
    row = await db.get(LinkPeer, peer_id)
    if not row or row.user_id != uid:
        raise HTTPException(404, "无此设备")
    row.revoked = True
    row.credential = ""
    await db.commit()
    return {"removed": True}


@router.post("/{peer_id}/call")
async def call(peer_id: str, req: Action, uid=Depends(owner), db=Depends(get_db)):
    row = await db.get(LinkPeer, peer_id)
    if not row or row.user_id != uid or not row.origin or row.revoked:
        raise HTTPException(404, "无此设备")
    key = _get_fernet().decrypt(row.credential.encode()).decode()
    result = await exchange(row.origin, req.model_dump(), key)
    if not row.last_seen or datetime.now() - row.last_seen > timedelta(minutes=1):
        row.last_seen = datetime.now()
    if req.action == "disconnect":
        row.revoked = True
        row.credential = ""
    await db.commit()
    return result


async def send(peer, user, request, db, work):
    if getattr(request.app.state, "link_busy", False):
        raise HTTPException(409, "正在升级")
    receipt = LinkReceipt(peer_id=peer.id, operation=work.operation, fingerprint=digest(work.message))
    db.add(receipt)
    ref = f"{peer.id}:{work.operation}"
    try:
        await db.commit()
    except IntegrityError:
        await db.rollback()
        prior = await db.scalar(
            select(LinkReceipt).where(LinkReceipt.peer_id == ref[:32], LinkReceipt.operation == work.operation)
        )
        if not prior or prior.fingerprint != digest(work.message) or not prior.task_id:
            raise HTTPException(409, "请求已受理或内容变化，不能重复委派")
        return {"task_id": prior.task_id}
    try:
        result = await _run_handoff(
            request=request, message=work.message, title=work.message[:60], files=[], user=user, db=db, link_ref=ref
        )
    except HTTPException as exc:
        if exc.status_code == 400:
            await db.delete(receipt)
            await db.commit()
        raise
    receipt.task_id = result.task_id
    receipt.session_id = result.session_id
    await db.commit()
    return {"task_id": result.task_id}


def owned(peer, user):
    return (
        LinkReceipt.peer_id == peer.id,
        Task.user_id == user.id,
        Task.source == "link",
        Task.source_session == LinkReceipt.session_id,
    )


async def snapshot(peer, user, db, request):
    info = await updates.status(request, user.id)
    tasks = []
    approvals = []
    if "delegate" in peer.scopes:
        rows = await db.scalars(
            select(Task)
            .join(LinkReceipt, Task.id == LinkReceipt.task_id)
            .where(*owned(peer, user))
            .order_by(Task.id.desc())
            .limit(15)
        )
        tasks = [
            dict(
                id=t.id,
                title=t.title[:100],
                status=t.status,
                result=(t.result_summary or t.warning_summary or "")[:3000],
            )
            for t in rows
        ]
    if "approve" in peer.scopes:
        rows = await db.scalars(
            select(TaskRequest)
            .join(LinkReceipt, TaskRequest.session_id == LinkReceipt.session_id)
            .join(Task, Task.id == LinkReceipt.task_id)
            .where(
                *owned(peer, user),
                TaskRequest.user_id == user.id,
                TaskRequest.status == "pending",
                TaskRequest.request_type == "approval",
                Task.active_run_id.is_not(None),
                TaskRequest.expires_at > datetime.now(),
            )
            .limit(12)
        )
        for r in rows:
            detail = (r.display_payload or {}).get("args_detail", "")
            approvals.append(
                dict(
                    key=r.request_key,
                    title=r.title,
                    description=r.description,
                    detail=detail,
                    version=r.resource_version,
                    expires=r.expires_at,
                )
            )
    return dict(version=info["current"], managed=info["enabled"], busy=info["busy"], tasks=tasks, approvals=approvals)


@router.post("/rpc")
async def rpc(req: Action, request: Request, db=Depends(get_db)):
    peer_id, _, secret = request.headers.get("X-Link-Key", "").partition(".")
    peer = await db.get(LinkPeer, peer_id)
    if not peer or peer.origin or peer.revoked or not secrets.compare_digest(peer.credential, digest(secret)):
        raise HTTPException(403, "无效设备")
    user = await db.get(User, peer.user_id)
    if not user or not user.enabled or user.role != "admin" or len(updates.settings.jwt_secret) < 32:
        raise HTTPException(403, "账户不可用")
    if not peer.last_seen or datetime.now() - peer.last_seen > timedelta(minutes=1):
        peer.last_seen = datetime.now()
        await db.commit()
    action = req.action
    if action == "disconnect":
        peer.revoked = True
        peer.credential = ""
        await db.commit()
        return {"removed": True}
    if action == "status":
        return await snapshot(peer, user, db, request)
    if action == "info":
        return dict(
            version=updates.__version__,
            managed=updates.enabled(request),
            busy=getattr(request.app.state, "link_busy", False),
        )
    scope = (
        "delegate" if action in ("send", "task", "result") else "update" if action.startswith("update") else "approve"
    )
    if scope not in peer.scopes:
        raise HTTPException(403, "未授权此能力")
    try:
        if action in ("task", "result"):
            task_id = TaskLookup(**req.data).task_id
            task = await db.scalar(
                select(Task)
                .join(LinkReceipt, Task.id == LinkReceipt.task_id)
                .where(*owned(peer, user), Task.id == task_id)
            )
            if not task:
                raise HTTPException(404, "任务不存在或不属于此设备")
            response = dict(task_id=task.id, status=task.status, verification=task.verification_status)
            if action == "result":
                response["result"] = (task.result_summary or task.warning_summary or "")[:4000]
            return response
        if action == "update/latest":
            # Read-only: never issue or invalidate a user's interactive approval ticket.
            try:
                target, _ = await asyncio.to_thread(updates.updater.release)
                current = updates.__version__
                return dict(
                    current=current,
                    target=target,
                    available=updates.updater.version(target) > updates.updater.version(current),
                )
            except Exception as exc:
                raise HTTPException(502, "无法核验稳定版") from exc
        if action == "send":
            return await send(peer, user, request, db, Work(**req.data))
        if scope == "approve":
            vote = Vote(**req.data)
            row = await db.scalar(
                select(TaskRequest)
                .join(LinkReceipt, TaskRequest.session_id == LinkReceipt.session_id)
                .join(Task, Task.id == LinkReceipt.task_id)
                .where(
                    *owned(peer, user),
                    TaskRequest.user_id == user.id,
                    TaskRequest.request_key == vote.key,
                    TaskRequest.request_type == "approval",
                    Task.active_run_id.is_not(None),
                    TaskRequest.status == "pending",
                    TaskRequest.expires_at > datetime.now(),
                )
            )
            if not row or row.resource_version != vote.version:
                raise HTTPException(409, "审批不可用")
            detail = (row.display_payload or {}).get("args_detail", "")
            if action == "approve" and (not detail or detail.endswith("...")):
                raise HTTPException(409, "参数未完整显示，请在目标节点复核")
            payload = await _decide(
                vote.key,
                action,
                DecisionRequest(resource_version=vote.version, note=f"Link:{peer.id}"),
                user,
                db,
                request.app,
            )
            return {"status": payload["status"], "resolved": payload["future_resolved"]}
        request.state.link_peer_id = peer.id
        if action == "update":
            return await updates.status(request, user.id)
        if action == "update/check":
            return await updates.check(request, user.id)
        if action == "update/apply":
            return await updates.apply(updates.Approval(**req.data), request, user.id)
        if action == "update/cancel":
            return await updates.cancel(updates.Cancellation(**req.data), request, user.id)
    except ValidationError as exc:
        raise HTTPException(422, "请求参数无效") from exc
