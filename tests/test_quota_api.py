from types import SimpleNamespace

import pytest
from fastapi import HTTPException

from crabagent.serve.api import quota as quota_api


@pytest.mark.asyncio
async def test_zhipu_standard_provider_rejects_coding_plan_quota(monkeypatch: pytest.MonkeyPatch):
    provider = SimpleNamespace(
        name="zhipu-org",
        provider_type="zhipu",
        api_key="org-key",
        base_url="https://open.bigmodel.cn/api/paas/v4",
    )

    async def fake_get_provider(name: str):
        assert name == "zhipu-org"
        return provider

    monkeypatch.setattr(quota_api, "get_provider", fake_get_provider)

    with pytest.raises(HTTPException) as exc_info:
        await quota_api.get_provider_quota(name="zhipu-org", user=SimpleNamespace(id=1))

    assert exc_info.value.status_code == 400
    assert "only available for personal Coding Plan" in exc_info.value.detail


@pytest.mark.asyncio
async def test_zhipu_coding_provider_queries_its_own_key(monkeypatch: pytest.MonkeyPatch):
    provider = SimpleNamespace(
        name="zhipu-personal",
        provider_type="zhipu",
        api_key="personal-key",
        base_url="https://open.bigmodel.cn/api/coding/paas/v4",
    )
    captured = {}

    async def fake_get_provider(name: str):
        assert name == "zhipu-personal"
        return provider

    async def fake_query(base_url: str, api_key: str):
        captured.update(base_url=base_url, api_key=api_key)
        return {"data": {"level": "pro", "limits": []}}

    monkeypatch.setattr(quota_api, "get_provider", fake_get_provider)
    monkeypatch.setattr(quota_api, "_query_zhipu_quota", fake_query)

    result = await quota_api.get_provider_quota(name="zhipu-personal", user=SimpleNamespace(id=1))

    assert captured == {
        "base_url": "https://open.bigmodel.cn/api/coding/paas/v4",
        "api_key": "personal-key",
    }
    assert result["summary"] == {"level": "pro", "token_limits": [], "time_limit": None}


@pytest.mark.asyncio
async def test_opencode_go_quota_uses_provider_key(monkeypatch: pytest.MonkeyPatch):
    provider = SimpleNamespace(provider_type="opencode-go", api_key="test-key")
    usage = {name: {"percent": 25, "status": "ok", "resetsAt": None} for name in ("rolling", "weekly", "monthly")}

    async def fake_get_provider(name):
        return provider

    async def fake_query(key):
        assert key == "test-key"
        return {"usage": usage}

    monkeypatch.setattr(quota_api, "get_provider", fake_get_provider)
    monkeypatch.setattr(quota_api, "_query_opencode_go_quota", fake_query)
    result = await quota_api.get_provider_quota(name="go", user=SimpleNamespace(id=1))
    assert result["summary"] == usage


@pytest.mark.asyncio
async def test_opencode_go_rejects_incomplete_usage(monkeypatch: pytest.MonkeyPatch):
    async def fake_get_provider(name):
        return SimpleNamespace(provider_type="opencode-go", api_key="test-key")

    async def fake_query(key):
        return {"usage": {}}

    monkeypatch.setattr(quota_api, "get_provider", fake_get_provider)
    monkeypatch.setattr(quota_api, "_query_opencode_go_quota", fake_query)
    with pytest.raises(HTTPException) as exc:
        await quota_api.get_provider_quota(name="go", user=SimpleNamespace(id=1))
    assert exc.value.status_code == 502


@pytest.mark.asyncio
async def test_opencode_go_request_headers(monkeypatch: pytest.MonkeyPatch):
    import httpx

    def handler(request):
        assert str(request.url) == "https://opencode.ai/zen/go/v1/usage"
        assert request.headers["authorization"] == "Bearer test-key"
        assert request.headers["user-agent"].startswith("crabagent")
        assert request.headers["x-opencode-session"]
        return httpx.Response(200, json={"usage": {}})

    original = httpx.AsyncClient
    monkeypatch.setattr(
        quota_api.httpx, "AsyncClient",
        lambda **kwargs: original(transport=httpx.MockTransport(handler), **kwargs),
    )
    assert await quota_api._query_opencode_go_quota("test-key") == {"usage": {}}


@pytest.mark.asyncio
async def test_quota_queries_honour_provider_proxy_and_disable_trust_env(monkeypatch: pytest.MonkeyPatch):
    captured: list[dict] = []

    class _FakeClient:
        def __init__(self, **kwargs):
            captured.append(kwargs)

        async def __aenter__(self):
            return self

        async def __aexit__(self, *a):
            return False

        async def get(self, *_a, **_k):
            return SimpleNamespace(
                raise_for_status=lambda: None,
                json=lambda: {"is_available": True, "balance_infos": []},
            )

    ds_provider = SimpleNamespace(
        name="ds",
        display_name="DeepSeek",
        provider_type="deepseek",
        api_key="k",
        base_url="https://api.deepseek.com/v1",
        extra={"proxy_enabled": True, "proxy_url": "http://127.0.0.1:17890"},
    )
    monkeypatch.setattr(quota_api, "get_provider", lambda _n: _async_val(ds_provider))
    monkeypatch.setattr(quota_api.httpx, "AsyncClient", _FakeClient)

    await quota_api.get_provider_quota(name="ds", user=SimpleNamespace(id=1))
    assert captured[-1]["trust_env"] is False
    assert captured[-1]["proxy"] == "http://127.0.0.1:17890"

    ds_provider.extra = {"proxy_enabled": False}
    await quota_api.get_provider_quota(name="ds", user=SimpleNamespace(id=1))
    assert captured[-1]["trust_env"] is False
    assert "proxy" not in captured[-1]


@pytest.mark.asyncio
async def test_normalized_quota_and_balance_separation(monkeypatch: pytest.MonkeyPatch):
    # 1. DeepSeek returns kind == "balance" (monetary, no percentage windows)
    ds_provider = SimpleNamespace(
        name="ds", display_name="DeepSeek", provider_type="deepseek", api_key="k", base_url=""
    )
    monkeypatch.setattr(quota_api, "get_provider", lambda _n: _async_val(ds_provider))
    monkeypatch.setattr(
        quota_api,
        "_query_deepseek_balance",
        lambda _k: _async_val({
            "is_available": True,
            "balance_infos": [
                {
                    "currency": "CNY",
                    "total_balance": "42.50",
                    "topped_up_balance": "40.00",
                    "granted_balance": "2.50",
                }
            ],
        }),
    )
    ds_res = await quota_api.get_provider_quota(name="ds", user=SimpleNamespace(id=1))
    assert ds_res["normalized"]["kind"] == "balance"
    assert ds_res["normalized"]["windows"] == []
    assert ds_res["normalized"]["balances"][0]["total"] == "42.50"

    # 2. Zhipu Coding Plan returns kind == "quota" with remaining-first percentages and MCP counts
    zp_provider = SimpleNamespace(
        name="zp",
        display_name="智谱",
        provider_type="zhipu",
        api_key="k",
        base_url="https://open.bigmodel.cn/api/coding/paas/v4",
    )
    monkeypatch.setattr(quota_api, "get_provider", lambda _n: _async_val(zp_provider))
    monkeypatch.setattr(
        quota_api,
        "_query_zhipu_quota",
        lambda _u, _k: _async_val({
            "data": {
                "level": "pro",
                "limits": [
                    {"type": "TOKENS_LIMIT", "unit": 3, "number": 5, "percentage": 22.5, "nextResetTime": 1800000000},
                    {"type": "TIME_LIMIT", "percentage": 12, "usage": 100, "currentValue": 12, "remaining": 88},
                ],
            }
        }),
    )
    zp_res = await quota_api.get_provider_quota(name="zp", user=SimpleNamespace(id=1))
    norm = zp_res["normalized"]
    assert norm["kind"] == "quota"
    assert norm["status"] == "ok"
    assert norm["windows"][0]["remaining_percent"] == 77.5
    assert norm["windows"][0]["used_percent"] == 22.5
    assert norm["windows"][1]["remaining_value"] == 88
    assert norm["windows"][1]["limit_value"] == 100


@pytest.mark.asyncio
async def test_batch_list_provider_quotas_isolates_failures(monkeypatch: pytest.MonkeyPatch):
    p_ok = SimpleNamespace(
        name="ds", display_name="DeepSeek", provider_type="deepseek", api_key="k", base_url="", enabled=True
    )
    p_fail = SimpleNamespace(
        name="go", display_name="OpenCode Go", provider_type="opencode-go", api_key="k", base_url="", enabled=True
    )
    monkeypatch.setattr(quota_api, "list_providers", lambda: _async_val([p_ok, p_fail]))
    monkeypatch.setattr(
        quota_api,
        "_query_deepseek_balance",
        lambda _k: _async_val({
            "is_available": True,
            "balance_infos": [
                {
                    "currency": "CNY",
                    "total_balance": "10.00",
                    "topped_up_balance": "10.00",
                    "granted_balance": "0",
                }
            ],
        }),
    )

    async def boom(_k):
        raise RuntimeError("timeout")

    monkeypatch.setattr(quota_api, "_query_opencode_go_quota", boom)

    res = await quota_api.list_provider_quotas(include_acp=False, user=SimpleNamespace(id=1))
    assert len(res["items"]) == 1
    assert res["items"][0]["kind"] == "balance"
    assert len(res["errors"]) == 1
    assert res["errors"][0]["provider_name"] == "go"


async def _async_val(v):
    return v
