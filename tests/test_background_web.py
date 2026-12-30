from __future__ import annotations

import socket

import httpx
import pytest

from crabagent.core.agent import agents, background, background_group, background_web
from crabagent.core.agent.tools.registry import registry as builtin_registry
from tests.test_background_delegation import context, session_factory  # noqa: F401


def test_is_public_url_blocks_internal_and_invalid_targets():
    assert background_web.is_public_url("https://docs.openclaw.ai/heartbeat") is True
    assert background_web.is_public_url("http://93.184.216.34/index.html") is True

    blocked = [
        "",
        "file:///etc/passwd",
        "ftp://example.com/a",
        "https://user:pass@example.com/",
        "http://localhost:5210/api/health",
        "http://sub.localhost/",
        "http://service.local/",
        "http://meta.internal/",
        "http://127.0.0.1:5210/",
        "http://0.0.0.0/",
        "http://10.0.0.1/",
        "http://172.16.0.1/",
        "http://192.168.1.1/",
        "http://169.254.169.254/latest/meta-data/",
        "http://100.64.0.5/",
        "http://198.18.0.1/",
        "http://[::1]/",
        "http://[::ffff:127.0.0.1]/",
    ]
    for url in blocked:
        assert background_web.is_public_url(url) is False, f"Expected blocked: {url}"


async def test_dns_check_blocks_private_resolution_but_allows_tun_fake_ip(monkeypatch):
    import asyncio

    loop = asyncio.get_running_loop()

    async def fake_resolve(ip: str):
        async def _getaddrinfo(host, port, *args, **kwargs):
            family = socket.AF_INET6 if ":" in ip else socket.AF_INET
            return [(family, socket.SOCK_STREAM, 6, "", (ip, port))]

        monkeypatch.setattr(loop, "getaddrinfo", _getaddrinfo)
        return await background_web._check_public_target("https://docs.example.org/guide", using_proxy=False)

    for private_ip in ("127.0.0.1", "10.0.0.5", "169.254.169.254", "100.64.0.10", "::1", "::ffff:127.0.0.1"):
        err = await fake_resolve(private_ip)
        assert err is not None and "blocked" in err

    assert await fake_resolve("93.184.216.34") is None
    assert await fake_resolve("198.18.0.5") is None


async def test_safe_web_scrape_blocks_redirect_to_loopback_and_allows_public_redirect(monkeypatch):
    from crabagent.core import proxy as proxy_mod

    async def no_proxy(_category: str):
        return None

    monkeypatch.setattr(proxy_mod, "resolve_category_proxy", no_proxy)

    async def fake_check(url: str, *, using_proxy: bool):
        if not background_web.is_public_url(url):
            return "Error fetching URL: background web_scrape only allows public http:// or https:// URLs."
        return None

    monkeypatch.setattr(background_web, "_check_public_target", fake_check)

    def handler(request: httpx.Request) -> httpx.Response:
        if str(request.url) == "https://public.example/evil-redirect":
            return httpx.Response(302, headers={"location": "http://127.0.0.1:5210/api/secret"})
        if str(request.url) == "https://public.example/good-redirect":
            return httpx.Response(302, headers={"location": "/final"})
        if str(request.url) == "https://public.example/final":
            return httpx.Response(
                200,
                headers={"content-type": "text/html; charset=utf-8"},
                text=(
                    "<html><head><title>Doc</title></head>"
                    "<body><h1>Heartbeat</h1><p>Mechanism details</p></body></html>"
                ),
            )
        raise AssertionError(f"Unexpected request to {request.url}")

    real_async_client = httpx.AsyncClient

    def patched_client(**kwargs):
        kwargs["transport"] = httpx.MockTransport(handler)
        return real_async_client(**kwargs)

    monkeypatch.setattr(httpx, "AsyncClient", patched_client)

    blocked_res = await background_web.safe_web_scrape("https://public.example/evil-redirect")
    assert blocked_res.startswith("Error fetching URL:")

    ok_res = await background_web.safe_web_scrape("https://public.example/good-redirect")
    assert "Heartbeat" in ok_res
    assert "Mechanism details" in ok_res


async def test_background_web_tools_permission_isolation_and_mutual_exclusion(
    session_factory,  # noqa: F811
    monkeypatch,
):
    async def get_agent(name):
        if name == "researcher":
            return {
                "name": "researcher",
                "tool_permissions": {"web_search": "auto", "web_scrape": "auto", "read": "auto"},
            }
        return {"name": "writer", "tool_permissions": {"web_search": "auto", "web_scrape": "deny", "read": "auto"}}

    async def spawn(name, task, ctx, **kwargs):
        assert set(ctx.tool_registry._tools) == {"web_search", "web_scrape"}
        assert ctx.tool_registry.get("web_scrape").handler is background_web.safe_web_scrape
        assert ctx.tool_registry.get("web_scrape").handler is not builtin_registry.get("web_scrape").handler
        assert ctx.tool_registry.get("web_search").handler is background_web.safe_web_search
        return agents.BackgroundAgentResult("succeeded", "ok")

    monkeypatch.setattr(agents, "get_agent", get_agent)
    monkeypatch.setattr(agents, "spawn_sub_agent", spawn)

    ctx = context()
    # Parent registry missing web tools -> denied.
    with pytest.raises(ValueError, match="permission"):
        await background.start(ctx, "researcher", "task", ["web_search", "web_scrape"])

    ctx.tool_registry._tools["web_search"] = builtin_registry.get("web_search")
    ctx.tool_registry._tools["web_scrape"] = builtin_registry.get("web_scrape")
    ctx.tool_registry._tools["read"] = builtin_registry.get("read")

    # Agent profile denies web_scrape -> denied.
    with pytest.raises(ValueError, match="web_scrape.*permission"):
        await background.start(ctx, "writer", "task", ["web_search", "web_scrape"])

    # Combining read with web tools in one background task -> denied.
    with pytest.raises(ValueError, match="cannot combine 'read' with web tools"):
        await background.start(ctx, "researcher", "task", ["read", "web_search"])
    with pytest.raises(ValueError, match="cannot combine 'read' with web tools"):
        await background_group.start(
            ctx,
            [{"id": "s1", "agent_name": "researcher", "task": "task", "allowed_tools": ["read", "web_scrape"]}],
        )

    # Unsupported tool error lists tool names and guidance.
    with pytest.raises(ValueError, match="Unsupported background tool\\(s\\): bash"):
        await background.start(ctx, "researcher", "task", ["bash"])

    # Allowed researcher web task succeeds with safe wrappers.
    job = await background.start(ctx, "researcher", "task", ["web_search", "web_scrape"])
    assert (await background.wait(ctx, job, 2))["status"] == "succeeded"


def test_rebuild_context_supports_web_tools_and_rejects_read_web_mix():
    base_payload = {
        "workspace": "/tmp",
        "model": "gpt-test",
        "provider_name": "openai",
        "max_iterations": 10,
        "locale": "zh-CN",
        "agent_name": "researcher",
        "task": "research",
    }
    isolated, agent_name, task = background._rebuild_context(
        {**base_payload, "allowed_tools": ["web_search", "web_scrape"]},
        (1, "s1", "main"),
    )
    assert agent_name == "researcher" and task == "research"
    assert set(isolated.tool_registry._tools) == {"web_search", "web_scrape"}
    assert isolated.tool_registry.get("web_scrape").handler is background_web.safe_web_scrape

    with pytest.raises(ValueError, match="Invalid forwarded payload"):
        background._rebuild_context(
            {**base_payload, "allowed_tools": ["read", "web_search"]},
            (1, "s1", "main"),
        )
