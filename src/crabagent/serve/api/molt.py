from __future__ import annotations

from pathlib import Path

from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy.ext.asyncio import AsyncSession

from crabagent.core.database import User, get_db
from crabagent.serve.deps import get_current_user, get_owned_conversation

router = APIRouter(prefix="/sessions/{session_id}/molts", tags=["molts"])


async def _owned_molt(db: AsyncSession, session_id: str, molt_id: str, workspace: Path):
    """Require the snapshot itself to belong to this session and workspace."""
    from crabagent.core.molt.store import get_molt as _get_molt

    m = await _get_molt(db, molt_id)
    if (not m or m["session_id"] != session_id or
            (m.get("workspace") and Path(m["workspace"]).resolve() != workspace)):
        raise HTTPException(status_code=404, detail="Molt not found")
    return m


@router.get("")
async def list_molts(
    session_id: str,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    await get_owned_conversation(db, session_id, user)
    from crabagent.core.molt.store import list_molts as _list_molts

    return await _list_molts(db, session_id)


@router.get("/{molt_id}")
async def get_molt(
    session_id: str,
    molt_id: str,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    conv = await get_owned_conversation(db, session_id, user)
    workspace = Path(conv.workspace).resolve() if conv.workspace else Path.cwd().resolve()
    from crabagent.core.molt.store import list_molt_files

    m = await _owned_molt(db, session_id, molt_id, workspace)
    m["files"] = await list_molt_files(molt_id, workspace=workspace)
    return m


@router.get("/{molt_id}/diff")
async def get_molt_diff(
    session_id: str,
    molt_id: str,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    from crabagent.core.molt.store import get_current_content, get_snapshot_content, list_molt_files

    conv = await get_owned_conversation(db, session_id, user)
    workspace = Path(conv.workspace).resolve() if conv.workspace else Path.cwd().resolve()
    await _owned_molt(db, session_id, molt_id, workspace)

    files = await list_molt_files(molt_id, workspace=workspace)
    if not files:
        raise HTTPException(status_code=404, detail="Molt not found")

    diffs = []
    for fp in files:
        if fp == "diff.txt":
            continue
        old = get_snapshot_content(molt_id, fp, workspace=workspace)
        new = get_current_content(workspace, fp)
        if old != new:
            from difflib import unified_diff

            diff = list(unified_diff(old.splitlines(), new.splitlines(), lineterm=""))
            diffs.append({"file": fp, "diff": "\n".join(diff)})
    return {"molt_id": molt_id, "diffs": diffs}


@router.post("/{molt_id}/rollback")
async def rollback_molt(
    session_id: str,
    molt_id: str,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    from crabagent.core.molt.rollback import rollback as _rollback
    from crabagent.core.molt.store import list_molt_files

    conv = await get_owned_conversation(db, session_id, user)
    workspace = Path(conv.workspace).resolve() if conv.workspace else Path.cwd().resolve()
    await _owned_molt(db, session_id, molt_id, workspace)

    files = await list_molt_files(molt_id, workspace=workspace)
    if not files:
        raise HTTPException(status_code=404, detail="Molt not found")

    restored = await _rollback(molt_id, workspace)
    return {"molt_id": molt_id, "restored": len(restored), "files": restored}
