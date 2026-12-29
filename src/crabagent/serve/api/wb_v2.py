"""HTTP surface of the personal application service."""

from typing import Annotated

from fastapi import APIRouter, Depends, Request
from sqlalchemy.ext.asyncio import AsyncSession

from crabagent.core.database import User, get_db
from crabagent.serve.deps import get_current_user
from crabagent.serve.services import workbench_personal as service

router = APIRouter(prefix="/v2/apps")
DB = Annotated[AsyncSession, Depends(get_db)]
Owner = Annotated[User, Depends(get_current_user)]


@router.get("")
async def apps(db: DB, user: Owner):
    return await service.apps(db, user)


@router.get("/{ident}")
async def read(ident: str, db: DB, user: Owner):
    return await service.read(ident, db, user)


@router.post("/preview")
async def preview(req: service.Proposal, request: Request, db: DB, user: Owner):
    return await service.preview(req, getattr(request.app.state, "mcp_manager", None), db, user)


@router.post("/apply")
async def apply(req: service.Confirmation, request: Request, db: DB, user: Owner):
    return await service.apply(req, getattr(request.app.state, "mcp_manager", None), db, user)


@router.post("/row")
async def save_row(req: service.Row, db: DB, user: Owner):
    return await service.save_row(req, db, user)
