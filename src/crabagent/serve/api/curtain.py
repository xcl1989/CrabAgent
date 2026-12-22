"""Privacy Curtain API for unattended macOS GUI automation (M2).

Exposes status, enter, and remote exit+lock controls for both the desktop UI
and mobile remote console (/m via Tailscale). Deliberately NOT registered as
an LLM tool so prompt injection cannot autonomously lock or conceal the display.
"""

from __future__ import annotations

import asyncio
import os
from typing import Any

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field

from crabagent.core.agent.tools.collaboration_browser import _bridge_request
from crabagent.core.database import User
from crabagent.serve.deps import get_current_user

router = APIRouter(prefix="/computer/curtain", tags=["computer-curtain"])


class CurtainEnterRequest(BaseModel):
    ttl_seconds: int = Field(default=7200, ge=60, le=8 * 3600)
    delay_ms: int = Field(default=3000, ge=0, le=10000)
    subtitle: str = Field(default="", max_length=200)


class CurtainExitRequest(BaseModel):
    lock_screen: bool = True


def _bridge_available() -> bool:
    return bool(os.environ.get("CRAB_COLLAB_BROWSER_PORT") and os.environ.get("CRAB_COLLAB_BROWSER_TOKEN"))


async def _call_curtain_bridge(command: str, payload: dict[str, Any] | None = None) -> dict[str, Any]:
    if not _bridge_available():
        if command == "macos_curtain_status":
            return {
                "ok": True,
                "supported": False,
                "curtain": {"active": False, "remainingSeconds": 0, "trippedReason": ""},
            }
        raise HTTPException(
            status_code=503,
            detail="Privacy Curtain is only available in the CrabAgent macOS desktop app.",
        )
    try:
        return await asyncio.to_thread(_bridge_request, command, payload or {})
    except RuntimeError as exc:
        raise HTTPException(status_code=502, detail=str(exc)) from exc


@router.get("")
async def get_curtain_status(user: User = Depends(get_current_user)):
    del user
    return await _call_curtain_bridge("macos_curtain_status")


@router.post("/enter")
async def enter_curtain(req: CurtainEnterRequest, user: User = Depends(get_current_user)):
    del user
    result = await _call_curtain_bridge(
        "macos_curtain_enter",
        {"ttlSeconds": req.ttl_seconds, "delayMs": req.delay_ms, "subtitle": req.subtitle},
    )
    if not result.get("ok"):
        raise HTTPException(status_code=400, detail=str(result.get("error") or "Failed to enter Privacy Curtain"))
    return result


@router.post("/exit")
async def exit_curtain(req: CurtainExitRequest, user: User = Depends(get_current_user)):
    del user
    return await _call_curtain_bridge("macos_curtain_exit", {"lockScreen": req.lock_screen})
