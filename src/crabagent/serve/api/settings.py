from __future__ import annotations

from pathlib import Path

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from crabagent.core.agent import subagent_limit
from crabagent.core.config import settings as app_settings
from crabagent.core.database import AppSetting, UserPreference, get_db
from crabagent.serve.deps import get_current_user
from crabagent.serve.services.invitations import INVITE_KEY

router = APIRouter(prefix="/settings", tags=["settings"])


@router.get("")
async def get_settings(
    user=Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    query = select(AppSetting).where(AppSetting.key != INVITE_KEY)
    if user.role != "admin":
        query = query.where(AppSetting.key.in_(("default_model", "default_model_provider")))
    result = await db.execute(query)
    values = {row.key: row.value for row in result.scalars().all()}
    preferences = await db.execute(select(UserPreference).where(UserPreference.user_id == user.id))
    values.update({row.key: row.value for row in preferences.scalars().all()})
    return values


class UpdateSettingsRequest(BaseModel):
    settings: dict[str, str]


@router.put("")
async def update_settings(
    req: UpdateSettingsRequest,
    user=Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    if INVITE_KEY in req.settings:
        raise HTTPException(403, "Reserved setting")
    user_setting_keys = {"conversation_history_tool_enabled"}
    if user.role != "admin":
        user_setting_keys.add("language")
        if not req.settings.keys() <= user_setting_keys:
            raise HTTPException(403, "Administrator required")
    limit = req.settings.get(subagent_limit.KEY)
    if limit is not None and limit not in {str(n) for n in range(1, subagent_limit.MAXIMUM + 1)}:
        raise HTTPException(422, f"Sub-agent concurrency must be 1–{subagent_limit.MAXIMUM}")
    for key, value in req.settings.items():
        if key in user_setting_keys:
            result = await db.execute(
                select(UserPreference).where(UserPreference.user_id == user.id, UserPreference.key == key)
            )
            row = result.scalar_one_or_none()
            if row:
                row.value = value
            else:
                db.add(UserPreference(user_id=user.id, key=key, value=value))
            continue
        result = await db.execute(select(AppSetting).where(AppSetting.key == key))
        row = result.scalar_one_or_none()
        if row:
            row.value = value
        else:
            db.add(AppSetting(key=key, value=value))
    await db.commit()

    if limit is not None:
        subagent_limit.configure(int(limit))

    # Invalidate the sub-agent model map cache if it was touched.
    if "sub_agent_model_map" in req.settings:
        from crabagent.core.agent.agents import invalidate_sub_agent_model_map

        invalidate_sub_agent_model_map()

    return await get_settings(user=user, db=db)


class TestSearxngRequest(BaseModel):
    url: str


@router.post("/test-searxng")
async def test_searxng(
    req: TestSearxngRequest,
    user=Depends(get_current_user),
):
    import httpx

    from crabagent.core.agent.tools.web import _is_loopback_url
    from crabagent.core.proxy import resolve_category_proxy

    url = req.url.rstrip("/") + "/search?q=test&format=json&categories=general"
    try:
        client_kwargs = {"timeout": 10.0}
        if not _is_loopback_url(req.url):
            proxy = await resolve_category_proxy("web")
            if proxy:
                client_kwargs["proxy"] = proxy
        async with httpx.AsyncClient(**client_kwargs) as client:
            resp = await client.get(url)
            resp.raise_for_status()
            data = resp.json()
            count = len(data.get("results", []))
            return {"success": True, "result_count": count}
    except Exception as e:
        return {"success": False, "error": str(e)}


class TestProxyRequest(BaseModel):
    proxy: str


@router.post("/test-proxy")
async def test_proxy(
    req: TestProxyRequest,
    user=Depends(get_current_user),
):
    """Test proxy connectivity. Returns latency and detected IP."""
    import time

    import httpx

    if not req.proxy:
        return {"success": False, "error": "Proxy URL is empty"}
    try:
        t0 = time.time()
        async with httpx.AsyncClient(proxy=req.proxy, timeout=10.0) as client:
            resp = await client.get("https://httpbin.org/ip")
            resp.raise_for_status()
        latency = round((time.time() - t0) * 1000)
        origin = ""
        try:
            origin = resp.json().get("origin", "")
        except Exception:
            pass
        return {"success": True, "latency_ms": latency, "ip": origin}
    except Exception as e:
        return {"success": False, "error": str(e)}


@router.get("/skills")
async def list_skills(user=Depends(get_current_user)):
    """返回当前已发现的所有 skill 列表。"""
    from crabagent.core.agent.skill.loader import discover_skills

    skill_dirs = app_settings.skill_discovery_dirs()
    skills = discover_skills(skill_dirs)
    return [
        {
            "name": s.name,
            "description": s.description,
            "location": str(s.location),
            "auxiliary_files": [
                str(f.relative_to(s.location)) if f.is_relative_to(s.location) else str(f)
                for f in s.auxiliary_files
            ],
        }
        for s in sorted(skills.values(), key=lambda s: s.name)
    ]


@router.get("/skills/{name}")
async def get_skill_detail(name: str, user=Depends(get_current_user)):
    """返回指定 skill 的完整内容。"""
    from crabagent.core.agent.skill.loader import discover_skills

    skill_dirs = app_settings.skill_discovery_dirs()
    skills = discover_skills(skill_dirs)
    skill = skills.get(name)
    if not skill:
        from fastapi import HTTPException

        raise HTTPException(status_code=404, detail=f"Skill '{name}' not found")
    return {
        "name": skill.name,
        "description": skill.description,
        "content": skill.content,
        "location": str(skill.location),
        "auxiliary_files": [
            str(f.relative_to(skill.location)) if f.is_relative_to(skill.location) else str(f)
            for f in skill.auxiliary_files
        ],
    }


# --- Skill bundles (iOS local script execution) -----------------------------
# The iOS app runs a skill's own scripts inside an embedded CPython. It syncs
# the user's own skill directory from their paired Mac (including skill config
# such as `api_config.json` and `.env`), excluding only logs, caches and VCS.
_SKILL_BUNDLE_EXCLUDED_DIRS = {"logs", "__pycache__", ".git", ".venv", "node_modules", ".hypothesis"}
_SKILL_BUNDLE_EXCLUDED_FILES = {".DS_Store"}
_SKILL_BUNDLE_MAX_BYTES = 8 * 1024 * 1024
_SKILL_BUNDLE_MAX_FILES = 200


def _skill_bundle_files(skill_dir: Path) -> list[tuple[Path, str]]:
    """Absolute path and archive name of files in a skill that are safe to export."""
    files: list[tuple[Path, str]] = []
    for child in sorted(skill_dir.rglob("*")):
        if not child.is_file() or child.is_symlink():
            continue
        rel = child.relative_to(skill_dir)
        if any(part in _SKILL_BUNDLE_EXCLUDED_DIRS for part in rel.parts[:-1]):
            continue
        if rel.name in _SKILL_BUNDLE_EXCLUDED_FILES or rel.name.endswith((".pyc", ".pyo")):
            continue
        files.append((child, rel.as_posix()))
        if len(files) >= _SKILL_BUNDLE_MAX_FILES:
            break
    return files


@router.get("/skills/{name}/bundle")
async def get_skill_bundle(name: str, user=Depends(get_current_user)):
    """Return a skill directory as an uncompressed tar so a paired iPhone can run its scripts.

    Tar (not zip) is deliberate: the iOS side parses it with ~30 lines of
    Foundation, with no compression library and no hand-written DEFLATE.
    """
    import io
    import tarfile

    from fastapi import HTTPException
    from fastapi.responses import Response

    from crabagent.core.agent.skill.loader import discover_skills

    if not name or "/" in name or "\\" in name or name in (".", ".."):
        raise HTTPException(status_code=400, detail="Invalid skill name")
    skill_dirs = app_settings.skill_discovery_dirs()
    skill = discover_skills(skill_dirs).get(name)
    if not skill:
        raise HTTPException(status_code=404, detail=f"Skill '{name}' not found")

    files = _skill_bundle_files(skill.location)
    if not files:
        raise HTTPException(status_code=404, detail=f"Skill '{name}' has no files to export")
    total = sum(path.stat().st_size for path, _ in files)
    if total > _SKILL_BUNDLE_MAX_BYTES:
        raise HTTPException(
            status_code=413,
            detail=f"技能包 {total // 1024} KB 超过 {_SKILL_BUNDLE_MAX_BYTES // 1024} KB 上限",
        )

    buffer = io.BytesIO()
    # Explicitly no compression and only regular files, so the phone never has
    # to deal with symlinks, devices or a DEFLATE implementation.
    with tarfile.open(fileobj=buffer, mode="w", format=tarfile.USTAR_FORMAT) as archive:
        for path, arcname in files:
            info = archive.gettarinfo(str(path), arcname=arcname)
            info.uid = info.gid = 0
            info.uname = info.gname = ""
            info.mode = 0o644
            with path.open("rb") as handle:
                archive.addfile(info, handle)
    return Response(
        content=buffer.getvalue(),
        media_type="application/x-tar",
        headers={"Content-Disposition": f'attachment; filename="{name}.tar"'},
    )
