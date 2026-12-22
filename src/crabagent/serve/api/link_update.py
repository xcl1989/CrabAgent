"""Node-local update controls. Never registered as an agent tool."""

import asyncio
import hashlib
import logging
import os
import secrets
import time

from fastapi import APIRouter, Depends, HTTPException, Request
from pydantic import BaseModel, ConfigDict, SecretStr
from sqlalchemy import select

from crabagent import __version__, settings
from crabagent.cli import link_update as updater
from crabagent.core.database import BackgroundDelegation, get_db
from crabagent.serve.deps import get_current_user, oauth2_scheme
from crabagent.serve.services.auth import decode_access_token, get_user_by_id

router = APIRouter(prefix="/link/update")


async def admin(request: Request, user=Depends(get_current_user), token=Depends(oauth2_scheme), db=Depends(get_db)):
    fresh = await get_user_by_id(db, user.id)
    payload = decode_access_token(token)
    if not fresh or not fresh.enabled or fresh.role != "admin" or not payload or payload.get("typ") == "device":
        raise HTTPException(403, "仅限管理员 Web 登录")
    if fresh.username == "admin":
        from crabagent.core.auth_utils import verify_password
        from crabagent.core.database import INITIAL_ADMIN_PASSWORD

        if await asyncio.to_thread(verify_password, INITIAL_ADMIN_PASSWORD, fresh.password_hash):
            raise HTTPException(403, "使用 Link 前请在本机运行 crabagent --set-admin-password 更改初始密码")
    return fresh.id


def enabled(request):
    return (
        hasattr(request.app.state, "link_server")
        and bool(getattr(request.app.state, "link_approval_hash", None))
        and len(settings.jwt_secret) >= 32
        and settings.db_url == f"sqlite+aiosqlite:///{updater.DB}"
    )


def actor(request, user):
    peer = getattr(getattr(request, "state", None), "link_peer_id", None)
    return f"{user}:{peer}" if peer else user


def switching():
    history = updater.read("history.json")
    return bool(history and history[0]["phase"] == "switching")


@router.get("")
async def status(request: Request, user=Depends(admin)):
    state = request.app.state
    job = getattr(state, "link_operation", None)
    return dict(
        cancellable=job["id"]
        if job
        and job["user"] == actor(request, user)
        and not job["cancel"]
        and not getattr(state, "link_switch", False)
        else None,
        current=__version__,
        enabled=enabled(request),
        history=updater.read("history.json") or [],
        busy=getattr(request.app.state, "link_busy", False),
    )


@router.post("/check")
async def check(request: Request, user=Depends(admin)):
    try:
        target, digest = await asyncio.to_thread(updater.release)
        available = updater.version(target) > updater.version(__version__)
    except Exception as exc:
        raise HTTPException(502, "无法核验 PyPI 稳定版本") from exc
    ticket = secrets.token_urlsafe(24)
    request.app.state.link_offer = (actor(request, user), target, digest, ticket, time.monotonic() + 120)
    return dict(target=target, available=available, ticket=ticket, valid_for=120)


class Approval(BaseModel):
    model_config = ConfigDict(extra="forbid")
    approval: SecretStr
    ticket: str
    target: str


async def busy(app):
    from crabagent.core.database import async_session_factory

    async with async_session_factory() as db:
        running = await db.scalar(
            select(BackgroundDelegation.id)
            .where(BackgroundDelegation.status.in_(["queued", "running", "cancelling"]))
            .limit(1)
        )
    return bool(running or app.state.active_agents or app.state.active_sub_agents)


class Cancellation(BaseModel):
    model_config = ConfigDict(extra="forbid")
    operation: str


@router.post("/cancel", status_code=202)
async def cancel(req: Cancellation, request: Request, user=Depends(admin)):
    state = request.app.state
    job = getattr(state, "link_operation", None)
    if (
        not job
        or job["id"] != req.operation
        or job["user"] != actor(request, user)
        or getattr(state, "link_switch", False)
    ):
        raise HTTPException(409, "此操作已结束或进入切换阶段")
    if not job["cancel"]:
        updater.record("cancelling", job["target"], actor(request, user))
        job["cancel"] = True
    return {"accepted": True}


async def prepare(app, target, digest, user):
    try:
        slot = await asyncio.to_thread(updater.stage, target, digest)
        running = await busy(app)
        # The worker thread may still be installing. Never cancel its asyncio
        # wrapper or release the guard before it returns. No await after this check.
        if app.state.link_operation["cancel"]:
            updater.record("cancelled", target, user)
            return
        if running:
            raise RuntimeError("Node busy")
        updater.save("pending.json", dict(pid=os.getpid(), slot=slot, target=target, user=user))
        updater.record("switching", target, user)
        app.state.link_switch = True
        app.state.link_server.should_exit = True
    except Exception:
        logging.getLogger(__name__).exception("Link update preparation failed")
        updater.record("failed", target, user)
    finally:
        if not getattr(app.state, "link_switch", False):
            app.state.link_operation = None
            app.state.link_busy = False


@router.post("/apply", status_code=202)
async def apply(req: Approval, request: Request, user=Depends(admin)):
    state = request.app.state
    if not enabled(request):
        raise HTTPException(403, "此节点未启用受管升级")
    supplied = hashlib.sha256(req.approval.get_secret_value().encode()).hexdigest()
    if not secrets.compare_digest(supplied, state.link_approval_hash):
        raise HTTPException(403, "请使用本次托管启动时终端显示的升级授权码")
    if await busy(request.app):
        raise HTTPException(409, "请等待进行中的任务完成")
    user = actor(request, user)
    offer = getattr(state, "link_offer", None)
    if (
        getattr(state, "link_busy", False)
        or switching()
        or not offer
        or offer[0] != user
        or offer[1] != req.target
        or offer[3] != req.ticket
        or time.monotonic() >= offer[4]
        or updater.version(req.target) <= updater.version(__version__)
    ):
        raise HTTPException(409, "确认已失效或版本不可用，请重新检查")
    updater.record("preparing", req.target, user)
    state.link_offer = None
    state.link_operation = dict(id=secrets.token_hex(16), target=req.target, user=user, cancel=False)
    state.link_busy = True
    state.link_job = asyncio.create_task(prepare(request.app, req.target, offer[2], user))
    return {"accepted": True}
