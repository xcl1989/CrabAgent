"""Mobile companion capability discovery and safe proxy endpoints (iOS Phase 2).

- ``GET /api/mobile/capabilities`` — workspaces, enabled agents (including ACP
  readiness), and optional desktop features (SearXNG, OfficeCLI) in one call.
- ``POST /api/mobile/web-search`` — delegates a web query to the desktop's
  configured SearXNG instance without exposing desktop files or API keys.
"""

from __future__ import annotations

import ipaddress
import logging
from urllib.parse import urlparse

from fastapi import APIRouter, Depends, HTTPException, Request
from pydantic import BaseModel
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from crabagent.core.database import AgentProfile, AppSetting, User, get_db
from crabagent.serve.api.pairing import resolve_mobile_workspaces
from crabagent.serve.deps import get_current_user

router = APIRouter(prefix="/mobile", tags=["mobile"])


@router.get("/dashboard")
async def mobile_dashboard(
    request: Request,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
    task_status: str = "pending",
    include_sessions: bool = False,
    include_curtain: bool = False,
    session_limit: int = 50,
):
    """A missing section is stale, not empty. Never share an AsyncSession concurrently."""
    from crabagent.core.task.request_service import list_pending_requests
    from crabagent.core.task.store import list_tasks
    from crabagent.serve.api.agent import monitor_agents

    user_id = user.id
    safe_task_status = task_status if task_status in {"all", "pending", "done", "overdue"} else "pending"
    clamped_limit = max(1, min(200, int(session_limit or 50)))

    loaders: list[tuple[str, object]] = [
        ("requests", lambda: list_pending_requests(db, user_id)),
        ("running", lambda: monitor_agents(request, user, db)),
        ("tasks", lambda: list_tasks(db, user_id, safe_task_status)),
    ]
    if include_sessions:
        from crabagent.serve.api.session import _conv_to_response
        from crabagent.serve.services import conversation as conv_svc

        async def _load_sessions():
            convs = await conv_svc.list_conversations(db, user_id, limit=clamped_limit)
            return [_conv_to_response(c).model_dump() for c in convs]

        loaders.append(("sessions", _load_sessions))
    if include_curtain:
        from crabagent.serve.api.curtain import get_curtain_status

        async def _load_curtain():
            try:
                res = await get_curtain_status(user)
            except HTTPException as exc:
                raise RuntimeError(str(exc.detail)) from exc
            return res.get("curtain") if isinstance(res, dict) else res

        loaders.append(("curtain", _load_curtain))

    errors: list[str] = []
    result: dict = {"errors": errors}
    for key, load in loaders:
        try:
            async with db.begin_nested():
                rows = await load()
            result[key] = rows
        except HTTPException:
            raise
        except Exception:
            logging.getLogger(__name__).exception("Mobile dashboard section failed: %s", key)
            errors.append(key)
    return result


class MobileAgentCapability(BaseModel):
    name: str
    display_name: str
    icon: str
    runtime: str
    enabled: bool
    availability: str | None = None


class MobileFeatures(BaseModel):
    searxng: bool = False
    web_search: bool = True
    officecli: bool = False


class MobileCapabilitiesResponse(BaseModel):
    default_workspace: str
    recent_workspaces: list[str]
    agents: list[MobileAgentCapability]
    features: MobileFeatures


class MobileWebSearchRequest(BaseModel):
    query: str
    limit: int = 6


class MobileWebSearchHit(BaseModel):
    title: str
    url: str
    snippet: str = ""


class MobileWebSearchResponse(BaseModel):
    results: list[MobileWebSearchHit]


class MobileWebFetchRequest(BaseModel):
    url: str
    max_length: int = 10_000


class MobileWebFetchResponse(BaseModel):
    title: str
    url: str
    text: str


def _is_allowed_public_url(raw_url: str) -> bool:
    parsed = urlparse(raw_url.strip())
    if parsed.scheme not in {"http", "https"} or not parsed.hostname:
        return False
    host = parsed.hostname.lower().strip("[]")
    if host in {"localhost", "::1"} or host.endswith(".local") or host.endswith(".internal"):
        return False
    try:
        ip = ipaddress.ip_address(host)
        if ip.is_private or ip.is_loopback or ip.is_link_local or ip.is_multicast or ip.is_reserved:
            return False
        # Tailscale / RFC6598 CGNAT 100.64.0.0/10
        if isinstance(ip, ipaddress.IPv4Address) and ip in ipaddress.IPv4Network("100.64.0.0/10"):
            return False
    except ValueError:
        pass
    return True


async def _searxng_url(db: AsyncSession) -> str:
    row = (await db.execute(select(AppSetting).where(AppSetting.key == "searxng_url"))).scalar_one_or_none()
    if row and row.value and row.value.strip():
        return row.value.strip()
    from crabagent.core.config import settings

    return (getattr(settings, "searxng_url", "") or "").strip()


@router.get("/capabilities", response_model=MobileCapabilitiesResponse)
async def get_mobile_capabilities(
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> MobileCapabilitiesResponse:
    default_workspace, workspaces = await resolve_mobile_workspaces(db, user.id)

    # Always expose the built-in default main assistant first.
    agents: list[MobileAgentCapability] = [
        MobileAgentCapability(
            name="main",
            display_name="默认助手",
            icon="🦀",
            runtime="llm",
            enabled=True,
            availability="ready",
        )
    ]

    profiles = (
        await db.execute(
            select(AgentProfile)
            .where(AgentProfile.user_id == user.id, AgentProfile.name != "__default__")
            .order_by(AgentProfile.id.asc())
        )
    ).scalars().all()
    for prof in profiles:
        if not prof.enabled:
            continue
        runtime = prof.runtime or "llm"
        availability: str | None = "ready"
        if runtime == "acp":
            from crabagent.core.acp.setup import evaluate_availability

            availability = evaluate_availability(prof)
        agents.append(
            MobileAgentCapability(
                name=prof.name,
                display_name=prof.display_name or prof.name,
                icon=prof.icon or "🤖",
                runtime=runtime,
                enabled=bool(prof.enabled),
                availability=availability,
            )
        )

    searxng = bool(await _searxng_url(db))
    officecli = False
    try:
        from crabagent.core.office.manager import office_manager

        officecli = bool(office_manager.available)
    except Exception:
        officecli = False

    return MobileCapabilitiesResponse(
        default_workspace=default_workspace,
        recent_workspaces=workspaces[:30],
        agents=agents,
        features=MobileFeatures(searxng=searxng, web_search=True, officecli=officecli),
    )


@router.post("/web-search", response_model=MobileWebSearchResponse)
async def mobile_web_search(
    req: MobileWebSearchRequest,
    user: User = Depends(get_current_user),
    db: AsyncSession = Depends(get_db),
) -> MobileWebSearchResponse:
    _ = user
    query = req.query.strip()
    if not query:
        raise HTTPException(status_code=400, detail="搜索关键词不能为空")
    limit = max(1, min(10, req.limit))
    url = await _searxng_url(db)

    from crabagent.core.agent.tools.web import _normalize_results, search_web_results

    raw, errors = await search_web_results(query, limit=limit, searxng_url=url or None)
    normalized = _normalize_results(raw, limit)
    if not normalized and errors:
        # Distinguish genuine empty results from provider errors so iOS can fall back cleanly.
        if any(not err.endswith("returned no results") for err in errors):
            raise HTTPException(status_code=502, detail=f"搜索失败：{'; '.join(errors)}")

    return MobileWebSearchResponse(
        results=[
            MobileWebSearchHit(
                title=item.get("title", ""),
                url=item.get("url", ""),
                snippet=item.get("snippet", ""),
            )
            for item in normalized
        ]
    )


@router.post("/web-fetch", response_model=MobileWebFetchResponse)
async def mobile_web_fetch(
    req: MobileWebFetchRequest,
    user: User = Depends(get_current_user),
) -> MobileWebFetchResponse:
    _ = user
    url = req.url.strip()
    if not _is_allowed_public_url(url):
        raise HTTPException(status_code=400, detail="出于安全限制，不允许抓取内网或无效地址")
    max_length = max(500, min(30_000, req.max_length))

    from crabagent.core.agent.tools.web import web_scrape

    scraped = await web_scrape(url=url, max_length=max_length)
    if scraped.startswith("Error fetching URL:"):
        raise HTTPException(status_code=502, detail=scraped)

    title = urlparse(url).netloc or url
    body = scraped
    lines = scraped.splitlines()
    if lines and lines[0].startswith("# "):
        title = lines[0][2:].strip() or title
        # Skip "# title", URL line, and blank separator when present.
        rest_start = 2 if len(lines) > 1 and lines[1].strip().startswith(("http://", "https://")) else 1
        body = "\n".join(lines[rest_start:]).strip()
    elif lines and lines[0].strip().startswith(("http://", "https://")):
        body = "\n".join(lines[1:]).strip()

    if not body:
        raise HTTPException(status_code=502, detail="未能从该页面提取可读正文")

    return MobileWebFetchResponse(title=title[:120], url=url, text=body[:max_length])
