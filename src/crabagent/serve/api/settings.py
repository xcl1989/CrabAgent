from __future__ import annotations

from fastapi import APIRouter, Depends
from pydantic import BaseModel
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from crabagent.core.config import settings as app_settings
from crabagent.core.database import AppSetting, UserPreference, get_db
from crabagent.serve.deps import get_current_user

router = APIRouter(prefix="/settings", tags=["settings"])


@router.get("")
async def get_settings(
    user=Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
):
    result = await db.execute(select(AppSetting))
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
    user_setting_keys = {"conversation_history_tool_enabled"}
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

    # Invalidate the sub-agent model map cache if it was touched.
    if "sub_agent_model_map" in req.settings:
        from crabagent.core.agent.agents import invalidate_sub_agent_model_map

        invalidate_sub_agent_model_map()

    result = await db.execute(select(AppSetting))
    values = {row.key: row.value for row in result.scalars().all()}
    preferences = await db.execute(select(UserPreference).where(UserPreference.user_id == user.id))
    values.update({row.key: row.value for row in preferences.scalars().all()})
    return values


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
