"""Restricted public-web search and scrape tools for unattended background agents.

``web_search`` delegates to the configured search providers (SearXNG / DuckDuckGo).
``web_scrape`` enforces public-URL SSRF checks on both the initial target and every
HTTP redirect hop so unattended background tasks cannot probe loopback, private,
link-local, or CGNAT/Tailscale services.
"""

from __future__ import annotations

import asyncio
import ipaddress
import logging
import socket
from typing import Any
from urllib.parse import urljoin, urlparse

from crabagent.core.agent.tools.registry import ToolRegistry

logger = logging.getLogger(__name__)

_CGNAT_NET = ipaddress.IPv4Network("100.64.0.0/10")
_BENCHMARK_NET = ipaddress.IPv4Network("198.18.0.0/15")  # RFC 2544 / TUN fake-ip proxies
_BLOCKED_HOST_SUFFIXES = (".localhost", ".local", ".internal", ".home.arpa", ".lan")
_MAX_REDIRECTS = 5


def _unwrap_ip(ip: ipaddress.IPv4Address | ipaddress.IPv6Address) -> ipaddress.IPv4Address | ipaddress.IPv6Address:
    if isinstance(ip, ipaddress.IPv6Address) and ip.ipv4_mapped is not None:
        return ip.ipv4_mapped
    return ip


def _is_blocked_ip(
    ip: ipaddress.IPv4Address | ipaddress.IPv6Address,
    *,
    allow_fake_ip: bool = False,
) -> bool:
    unwrapped = _unwrap_ip(ip)
    if allow_fake_ip and isinstance(unwrapped, ipaddress.IPv4Address) and unwrapped in _BENCHMARK_NET:
        return False
    if (
        unwrapped.is_private
        or unwrapped.is_loopback
        or unwrapped.is_link_local
        or unwrapped.is_multicast
        or unwrapped.is_reserved
        or unwrapped.is_unspecified
    ):
        return True
    if isinstance(unwrapped, ipaddress.IPv4Address) and unwrapped in _CGNAT_NET:
        return True
    return not unwrapped.is_global


def is_public_url(raw_url: str) -> bool:
    """Return True if ``raw_url`` is a syntactically valid public http(s) URL."""
    if not isinstance(raw_url, str) or not raw_url.strip():
        return False
    parsed = urlparse(raw_url.strip())
    if parsed.scheme not in {"http", "https"} or not parsed.hostname:
        return False
    if parsed.username or parsed.password:
        return False
    host = parsed.hostname.lower().strip("[]").rstrip(".")
    if not host or host in {"localhost", "::1", "0.0.0.0"} or host.endswith(_BLOCKED_HOST_SUFFIXES):
        return False
    try:
        ip = ipaddress.ip_address(host)
    except ValueError:
        return True
    return not _is_blocked_ip(ip, allow_fake_ip=False)


async def _check_public_target(raw_url: str, *, using_proxy: bool) -> str | None:
    """Validate URL syntax and (when not using an HTTP proxy) resolved DNS IPs."""
    if not is_public_url(raw_url):
        return "Error fetching URL: background web_scrape only allows public http:// or https:// URLs."
    if using_proxy:
        return None
    parsed = urlparse(raw_url.strip())
    host = (parsed.hostname or "").lower().strip("[]").rstrip(".")
    try:
        ipaddress.ip_address(host)
        return None  # Already checked as a literal IP in is_public_url().
    except ValueError:
        pass

    port = parsed.port or (443 if parsed.scheme == "https" else 80)
    try:
        loop = asyncio.get_running_loop()
        infos = await loop.getaddrinfo(host, port, type=socket.SOCK_STREAM)
    except OSError:
        # Let the HTTP client report normal DNS / network failures.
        return None

    for info in infos:
        sockaddr = info[4]
        if not sockaddr:
            continue
        try:
            ip = ipaddress.ip_address(sockaddr[0])
        except ValueError:
            continue
        if _is_blocked_ip(ip, allow_fake_ip=True):
            return "Error fetching URL: background web_scrape blocked private or internal address."
    return None


async def _safe_fetch_html(url: str) -> tuple[str, str]:
    """Fetch bounded HTML while validating the initial URL and all redirect hops."""
    import httpx

    from crabagent.core.proxy import resolve_category_proxy

    current_url = url.strip() if isinstance(url, str) else ""
    proxy = await resolve_category_proxy("web")
    using_proxy = bool(proxy)

    err = await _check_public_target(current_url, using_proxy=using_proxy)
    if err:
        return "", err

    try:
        client_kwargs: dict[str, Any] = {
            "timeout": httpx.Timeout(20.0, connect=7.0),
            "follow_redirects": False,
            "headers": {
                "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
                "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
                "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,text/plain;q=0.8,*/*;q=0.5",
                "Accept-Language": "en-US,en;q=0.9,zh-CN;q=0.8,zh;q=0.7",
                "Accept-Encoding": "gzip, deflate",
            },
        }
        if proxy:
            client_kwargs["proxy"] = proxy

        async with httpx.AsyncClient(**client_kwargs) as client:
            for hop in range(_MAX_REDIRECTS + 1):
                resp = await client.get(current_url)
                if resp.is_redirect and resp.headers.get("location"):
                    if hop >= _MAX_REDIRECTS:
                        return "", "Error fetching URL: too many redirects."
                    next_url = urljoin(current_url, resp.headers["location"])
                    err = await _check_public_target(next_url, using_proxy=using_proxy)
                    if err:
                        return "", err
                    current_url = next_url
                    continue
                resp.raise_for_status()
                content_type = resp.headers.get("content-type", "").lower()
                if content_type and not any(kind in content_type for kind in ("text/", "html", "xml", "json")):
                    return "", f"Error fetching URL: unsupported content type {content_type}."
                return resp.text[:500_000], ""
        return "", "Error fetching URL: too many redirects."
    except httpx.HTTPError as exc:
        return "", f"Error fetching URL: {type(exc).__name__}: {exc}"
    except Exception as exc:
        logger.exception("Unexpected background web fetch failure for %s", current_url)
        return "", f"Error fetching URL: {type(exc).__name__}: {exc}"


async def safe_web_search(query: str, limit: int = 5) -> str:
    from crabagent.core.agent.tools.web import web_search

    return await web_search(query=query, limit=limit)


async def safe_web_scrape(url: str, max_length: int = 10000, selector: str | None = None) -> str:
    from crabagent.core.agent.tools import web as web_tools

    if not isinstance(url, str) or not url.strip():
        return "Error fetching URL: url must not be empty."
    max_length = max(100, min(int(max_length), 100_000))
    selector = selector.strip() if isinstance(selector, str) and selector.strip() else None

    html, error = await _safe_fetch_html(url)
    if error:
        return error

    if web_tools.SCRAPLING_AVAILABLE:
        try:
            return await asyncio.to_thread(web_tools._extract_with_scrapling, html, url, max_length, selector)
        except Exception as exc:
            logger.warning("Scrapling parsing failed in background web_scrape, falling back to lxml: %s", exc)

    return await asyncio.to_thread(web_tools._extract_with_lxml, html, url, max_length)


def register_safe_web_search(registry: ToolRegistry) -> None:
    registry.register(
        name="web_search",
        description=(
            "Search the web. Returns a list of results with titles, URLs, "
            "and snippets. Uses SearXNG if configured, otherwise falls back "
            "to DuckDuckGo (no API key needed)."
        ),
        parameters={
            "type": "object",
            "properties": {
                "query": {"type": "string", "description": "The search query."},
                "limit": {
                    "type": "integer",
                    "description": "Maximum number of results. Default 5, max 10.",
                    "default": 5,
                },
            },
            "required": ["query"],
        },
    )(safe_web_search)


def register_safe_web_scrape(registry: ToolRegistry) -> None:
    registry.register(
        name="web_scrape",
        description=(
            "Fetch and extract readable main text from a public http(s) web page URL. "
            "Loopback, private, link-local, and internal addresses are denied."
        ),
        parameters={
            "type": "object",
            "properties": {
                "url": {"type": "string", "description": "The public URL of the web page to fetch."},
                "max_length": {
                    "type": "integer",
                    "description": "Maximum length of the extracted text. Default: 10000.",
                    "default": 10000,
                },
                "selector": {
                    "type": "string",
                    "description": "Optional CSS selector to extract specific elements instead of the full page.",
                },
            },
            "required": ["url"],
        },
    )(safe_web_scrape)
