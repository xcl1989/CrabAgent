"""Tests for GET /providers/{name}/models fallback behaviour.

Regression (2026-12-14): when the upstream ``/models`` call failed and the
provider had ``extra_models``, the handler silently returned the stale
hand-typed list *and cached it*, so the model picker showed an outdated set
(e.g. only glm-5.2/glm-5.3 while the account actually offered glm-5.4) with
no error anywhere. The fallback must (a) be logged and (b) not be cached.
"""

from __future__ import annotations

from types import SimpleNamespace

import httpx
import pytest

from crabagent.serve.api import provider as provider_api


def _fake_provider(name: str = "ZAI", extra: dict | None = None) -> SimpleNamespace:
    return SimpleNamespace(
        name=name,
        provider_type="zhipu",
        base_url="https://open.bigmodel.cn/api/coding/paas/v4",
        api_key="k",
        extra=extra if extra is not None else {"extra_models": ["glm-5.2", "glm-5.3"]},
    )


@pytest.mark.asyncio
async def test_models_fallback_is_not_cached_when_upstream_fails(monkeypatch: pytest.MonkeyPatch):
    provider_api._models_cache.clear()
    monkeypatch.setattr(provider_api, "get_provider", lambda _n: _coro(_fake_provider()))
    monkeypatch.setattr("crabagent.core.proxy.resolve_llm_proxy", lambda _p: _coro(""))

    class _FailingClient:
        def __init__(self, **_kw):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *a):
            return False

        async def get(self, *_a, **_k):
            raise httpx.ConnectError("boom")

    monkeypatch.setattr(provider_api.httpx, "AsyncClient", _FailingClient)

    models = await provider_api.get_provider_models("ZAI", user=SimpleNamespace(id=1))

    # Fallback returns the hand-typed extras so the picker is not empty …
    assert [m["id"] for m in models] == ["glm-5.2", "glm-5.3"]
    # … but it must NOT be cached (otherwise a transient error pins the
    # stale list for the whole TTL).
    assert all(k[0] != "ZAI" for k in provider_api._models_cache)


@pytest.mark.asyncio
async def test_models_merges_extra_and_caches_when_upstream_succeeds(monkeypatch: pytest.MonkeyPatch):
    provider_api._models_cache.clear()
    monkeypatch.setattr(provider_api, "get_provider", lambda _n: _coro(_fake_provider()))
    monkeypatch.setattr("crabagent.core.proxy.resolve_llm_proxy", lambda _p: _coro(""))

    class _OkClient:
        def __init__(self, **_kw):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *a):
            return False

        async def get(self, *_a, **_k):
            return SimpleNamespace(
                raise_for_status=lambda: None,
                json=lambda: {"data": [{"id": "glm-5.4", "owned_by": "z-ai"}, {"id": "glm-5.2", "owned_by": "z-ai"}]},
            )

    monkeypatch.setattr(provider_api.httpx, "AsyncClient", _OkClient)

    models = await provider_api.get_provider_models("ZAI", user=SimpleNamespace(id=1))

    ids = [m["id"] for m in models]
    assert "glm-5.4" in ids
    # extra_models merged, no duplicates
    assert ids.count("glm-5.2") == 1
    assert "glm-5.3" in ids
    # success path is cached
    assert any(k[0] == "ZAI" for k in provider_api._models_cache)


@pytest.mark.asyncio
async def test_models_raises_502_when_upstream_fails_and_no_extras(monkeypatch: pytest.MonkeyPatch):
    from fastapi import HTTPException

    provider_api._models_cache.clear()
    monkeypatch.setattr(provider_api, "get_provider", lambda _n: _coro(_fake_provider(extra={})))
    monkeypatch.setattr("crabagent.core.proxy.resolve_llm_proxy", lambda _p: _coro(""))

    class _FailingClient:
        def __init__(self, **_kw):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *a):
            return False

        async def get(self, *_a, **_k):
            raise httpx.ConnectError("boom")

    monkeypatch.setattr(provider_api.httpx, "AsyncClient", _FailingClient)

    with pytest.raises(HTTPException) as exc:
        await provider_api.get_provider_models("ZAI", user=SimpleNamespace(id=1))
    assert exc.value.status_code == 502


@pytest.mark.asyncio
async def test_models_fetch_disables_trust_env_and_honours_explicit_proxy(monkeypatch: pytest.MonkeyPatch):
    provider_api._models_cache.clear()
    captured_kwargs: list[dict] = []

    class _CapturingClient:
        def __init__(self, **kw):
            captured_kwargs.append(kw)

        async def __aenter__(self):
            return self

        async def __aexit__(self, *a):
            return False

        async def get(self, *_a, **_k):
            return SimpleNamespace(
                raise_for_status=lambda: None,
                json=lambda: {"data": [{"id": "glm-5.4", "owned_by": "z-ai"}]},
            )

    monkeypatch.setattr(provider_api, "get_provider", lambda _n: _coro(_fake_provider(extra={})))
    monkeypatch.setattr(provider_api.httpx, "AsyncClient", _CapturingClient)

    # Direct mode (no proxy): must pass trust_env=False so dead OS/env proxy is ignored.
    monkeypatch.setattr("crabagent.core.proxy.resolve_llm_proxy", lambda _p: _coro(""))
    await provider_api.get_provider_models("ZAI", user=SimpleNamespace(id=1))
    assert captured_kwargs[-1]["trust_env"] is False
    assert "proxy" not in captured_kwargs[-1]

    # Proxied mode: must pass both trust_env=False and explicit proxy URL.
    provider_api._models_cache.clear()
    monkeypatch.setattr("crabagent.core.proxy.resolve_llm_proxy", lambda _p: _coro("http://127.0.0.1:17890"))
    await provider_api.get_provider_models("ZAI", user=SimpleNamespace(id=1))
    assert captured_kwargs[-1]["trust_env"] is False
    assert captured_kwargs[-1]["proxy"] == "http://127.0.0.1:17890"


async def _coro(value):
    return value
