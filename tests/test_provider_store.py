from __future__ import annotations

from crabagent.core.provider_store import ProviderInfo, build_litellm_params, resolve_model_for_provider


def test_build_litellm_params_for_chatgpt_provider_omits_api_key():
    provider = ProviderInfo(
        name="gptplus",
        display_name="ChatGPT",
        provider_type="chatgpt",
        api_key="oauth-managed",
        base_url="",
        is_default=False,
        enabled=True,
        extra={},
    )

    params = build_litellm_params(provider)

    assert params == {}


def test_build_litellm_params_for_openai_compatible_provider_includes_api_key_and_base():
    provider = ProviderInfo(
        name="opencodeGO",
        display_name="OpenCode Go",
        provider_type="opencode-go",
        api_key="sk-test",
        base_url="https://example.com/v1",
        is_default=True,
        enabled=True,
        extra={},
    )

    params = build_litellm_params(provider)

    # OpenCode Go requires a stable x-opencode-session header on every request.
    headers = params.pop("extra_headers")
    assert params == {
        "api_key": "sk-test",
        "api_base": "https://example.com/v1",
        "custom_llm_provider": "openai",
    }
    assert headers["x-opencode-session"]
    assert headers["User-Agent"].startswith("crabagent/")


def test_opencode_session_id_is_used_when_provided():
    provider = ProviderInfo(
        name="opencodeGO",
        display_name="OpenCode Go",
        provider_type="opencode-go",
        api_key="sk-test",
        base_url="https://example.com/v1",
        is_default=False,
        enabled=True,
        extra={},
    )

    params = build_litellm_params(provider, session_id="conv-123")
    headers = params["extra_headers"]

    assert headers["x-opencode-session"] == "conv-123"


def test_non_opencode_providers_have_no_extra_headers():
    provider = ProviderInfo(
        name="deepseek",
        display_name="DeepSeek",
        provider_type="deepseek",
        api_key="sk-test",
        base_url="https://api.deepseek.com/v1",
        is_default=False,
        enabled=True,
        extra={},
    )

    assert "extra_headers" not in build_litellm_params(provider)


def test_same_type_providers_keep_separate_api_keys():
    first = ProviderInfo(
        name="zhipu-work",
        display_name="智谱 GLM",
        provider_type="zhipu",
        api_key="work-key",
        base_url="https://open.bigmodel.cn/api/paas/v4",
        is_default=True,
        enabled=True,
        extra={},
    )
    second = ProviderInfo(
        name="zhipu-personal",
        display_name="智谱 GLM",
        provider_type="zhipu",
        api_key="personal-key",
        base_url="https://open.bigmodel.cn/api/paas/v4",
        is_default=False,
        enabled=True,
        extra={},
    )

    assert build_litellm_params(first)["api_key"] == "work-key"
    assert build_litellm_params(second)["api_key"] == "personal-key"


def test_resolve_model_for_provider_adds_chatgpt_prefix():
    provider = ProviderInfo(
        name="gptplus",
        display_name="ChatGPT",
        provider_type="chatgpt",
        api_key="oauth-managed",
        base_url="",
        is_default=False,
        enabled=True,
        extra={},
    )

    assert resolve_model_for_provider(provider, "gpt-5.4") == "chatgpt/gpt-5.4"


def test_resolve_model_for_provider_keeps_existing_prefix():
    provider = ProviderInfo(
        name="gptplus",
        display_name="ChatGPT",
        provider_type="chatgpt",
        api_key="oauth-managed",
        base_url="",
        is_default=False,
        enabled=True,
        extra={},
    )

    assert resolve_model_for_provider(provider, "chatgpt/gpt-5.4") == "chatgpt/gpt-5.4"


def test_build_litellm_params_for_chatgpt_sets_stable_session_affinity():
    import uuid

    provider = ProviderInfo(
        name="gptplus",
        display_name="ChatGPT",
        provider_type="chatgpt",
        api_key="oauth-managed",
        base_url="",
        is_default=False,
        enabled=True,
        extra={},
    )

    # Non-UUID CrabAgent session IDs (e.g. 16-char hex) are deterministically mapped
    # to a canonical RFC-4122 hyphenated UUID (required by Codex cache routing).
    params = build_litellm_params(provider, proxy="http://127.0.0.1:7890", session_id="31a8543d03f74ce9")
    derived = params["extra_headers"]["session_id"]
    assert str(uuid.UUID(derived)) == derived
    assert params == {
        "metadata": {"session_id": derived},
        "extra_headers": {"session_id": derived},
        "prompt_cache_key": derived,
        "proxy": "http://127.0.0.1:7890",
    }
    # Deterministic across calls for the same session_id.
    assert build_litellm_params(provider, session_id="31a8543d03f74ce9")["prompt_cache_key"] == derived

    # Existing RFC-4122 UUIDs are preserved verbatim (lowercased canonical form).
    existing_uuid = "6649911f-10df-41ab-921e-06fbbbfdd529"
    assert build_litellm_params(provider, session_id=existing_uuid)["extra_headers"]["session_id"] == existing_uuid

    # Non-ASCII session IDs also map to a valid canonical UUID.
    non_ascii = build_litellm_params(provider, session_id="会话-123")
    assert str(uuid.UUID(non_ascii["extra_headers"]["session_id"])) == non_ascii["extra_headers"]["session_id"]
    assert non_ascii["prompt_cache_key"] == non_ascii["extra_headers"]["session_id"]


def test_configure_litellm_preserves_chatgpt_session_header_and_prompt_cache_key():
    import asyncio
    from unittest.mock import patch

    import litellm
    from litellm.llms.custom_httpx.http_handler import AsyncHTTPHandler

    from crabagent.core import _CHATGPT_MINIMAL_INSTRUCTIONS, configure_litellm

    configure_litellm()

    provider = ProviderInfo(
        name="gptplus",
        display_name="ChatGPT",
        provider_type="chatgpt",
        api_key="oauth-managed",
        base_url="",
        is_default=False,
        enabled=True,
        extra={},
    )
    params = build_litellm_params(provider, session_id="31a8543d03f74ce9")
    expected_uuid = params["prompt_cache_key"]
    captured: list[dict] = []

    async def fake_post(self, url, **kwargs):
        captured.append({"headers": dict(kwargs.get("headers") or {}), "json": kwargs.get("json")})
        raise RuntimeError("STOP_CAPTURE")

    fake_jwt = (
        "eyJhbGciOiJub25lIn0."
        "eyJodHRwczovL2FwaS5vcGVuYWkuY29tL2F1dGgiOnsiY2hhdGdwdF9hY2NvdW50X2lkIjoiYWNjXzEyMyJ9fQ."
    )

    async def _run():
        with (
            patch.object(AsyncHTTPHandler, "post", fake_post),
            patch("litellm.llms.chatgpt.authenticator.Authenticator.get_access_token", return_value=fake_jwt),
            patch("litellm.llms.chatgpt.authenticator.Authenticator.get_account_id", return_value="acc_123"),
        ):
            for idx in range(2):
                try:
                    await litellm.acompletion(
                        model="chatgpt/gpt-6.3-astra",
                        messages=[
                            {"role": "system", "content": "Long cacheable system prompt"},
                            {"role": "user", "content": f"hello {idx}"},
                        ],
                        stream=True,
                        **{k: (dict(v) if isinstance(v, dict) else v) for k, v in params.items()},
                    )
                except Exception as exc:
                    assert "STOP_CAPTURE" in str(exc)

    asyncio.run(_run())
    assert len(captured) == 2
    for call in captured:
        assert call["headers"]["session_id"] == expected_uuid
        assert call["json"]["prompt_cache_key"] == expected_uuid
        assert call["json"]["instructions"] == _CHATGPT_MINIMAL_INSTRUCTIONS
        # System prompt moved to input[0] as role="developer" so Codex caches it.
        assert call["json"]["input"][0] == {
            "type": "message",
            "role": "developer",
            "content": [{"type": "input_text", "text": "Long cacheable system prompt"}],
        }


def test_configure_litellm_enforces_proxy_and_direct_isolation_for_openai_compat(monkeypatch):
    import asyncio
    from unittest.mock import patch

    import httpx
    import litellm
    from openai import AsyncOpenAI

    from crabagent.core import configure_litellm

    configure_litellm()
    monkeypatch.setenv("HTTP_PROXY", "http://127.0.0.1:1")
    monkeypatch.setenv("HTTPS_PROXY", "http://127.0.0.1:1")

    seen_clients: list[AsyncOpenAI] = []

    async def fake_openai_acompletion(self, *args, **kwargs):
        client = kwargs.get("client")
        assert isinstance(client, AsyncOpenAI)
        seen_clients.append(client)
        raise RuntimeError("STOP_OPENAI")

    provider = ProviderInfo(
        name="deepseek",
        display_name="DeepSeek",
        provider_type="deepseek",
        api_key="sk-test",
        base_url="https://api.deepseek.com/v1",
        is_default=False,
        enabled=True,
        extra={},
    )

    async def _run():
        with patch("litellm.llms.openai.openai.OpenAIChatCompletion.acompletion", fake_openai_acompletion):
            # 1. Explicit proxy: must route via explicit proxy, ignoring poisoned env proxy.
            proxied_params = build_litellm_params(provider, proxy="http://127.0.0.1:17890")
            try:
                await litellm.acompletion(
                    model="openai/deepseek-chat",
                    messages=[{"role": "user", "content": "hi"}],
                    **proxied_params,
                )
            except Exception as exc:
                assert "STOP_OPENAI" in str(exc)

            # 2. Direct (no proxy): must ignore poisoned env proxy via trust_env=False + no proxy mount.
            direct_params = build_litellm_params(provider, proxy="")
            try:
                await litellm.acompletion(
                    model="openai/deepseek-chat",
                    messages=[{"role": "user", "content": "hi"}],
                    **direct_params,
                )
            except Exception as exc:
                assert "STOP_OPENAI" in str(exc)

    asyncio.run(_run())
    assert len(seen_clients) == 2

    proxied_http = seen_clients[0]._client
    assert isinstance(proxied_http, httpx.AsyncClient)
    assert proxied_http._trust_env is False
    # httpx.AsyncClient(proxy=...) installs an AsyncHTTPTransport in _mounts["all://"].
    mount_transports = list(proxied_http._mounts.values())
    assert len(mount_transports) == 1
    proxied_pool = getattr(mount_transports[0], "_pool", None)
    assert proxied_pool is not None
    proxy_url = getattr(proxied_pool, "_proxy_url", None)
    assert proxy_url is not None
    assert (proxy_url.scheme, proxy_url.host, proxy_url.port) == (b"http", b"127.0.0.1", 17890)

    direct_http = seen_clients[1]._client
    assert isinstance(direct_http, httpx.AsyncClient)
    assert direct_http._trust_env is False
    assert direct_http._mounts == {}
    direct_pool = getattr(direct_http._transport, "_pool", None)
    assert getattr(direct_pool, "_proxy_url", None) is None


def test_configure_litellm_forwards_proxy_client_through_chatgpt_responses_bridge(monkeypatch):
    import asyncio
    from unittest.mock import patch

    import litellm
    from litellm.llms.custom_httpx.http_handler import AsyncHTTPHandler

    from crabagent.core import configure_litellm

    configure_litellm()
    monkeypatch.setenv("HTTP_PROXY", "http://127.0.0.1:1")
    monkeypatch.setenv("HTTPS_PROXY", "http://127.0.0.1:1")

    seen_handlers: list[AsyncHTTPHandler] = []

    async def fake_post(self, url, **kwargs):
        seen_handlers.append(self)
        raise RuntimeError("STOP_CHATGPT_PROXY")

    fake_jwt = (
        "eyJhbGciOiJub25lIn0."
        "eyJodHRwczovL2FwaS5vcGVuYWkuY29tL2F1dGgiOnsiY2hhdGdwdF9hY2NvdW50X2lkIjoiYWNjXzEyMyJ9fQ."
    )
    provider = ProviderInfo(
        name="gptplus",
        display_name="ChatGPT",
        provider_type="chatgpt",
        api_key="oauth-managed",
        base_url="",
        is_default=False,
        enabled=True,
        extra={},
    )

    async def _run():
        with (
            patch.object(AsyncHTTPHandler, "post", fake_post),
            patch("litellm.llms.chatgpt.authenticator.Authenticator.get_access_token", return_value=fake_jwt),
            patch("litellm.llms.chatgpt.authenticator.Authenticator.get_account_id", return_value="acc_123"),
        ):
            for proxy_url in ("http://127.0.0.1:17890", ""):
                params = build_litellm_params(provider, proxy=proxy_url, session_id="s-proxy-test")
                try:
                    await litellm.acompletion(
                        model="chatgpt/gpt-6.3-astra",
                        messages=[{"role": "user", "content": "hi"}],
                        stream=True,
                        **params,
                    )
                except Exception as exc:
                    assert "STOP_CHATGPT_PROXY" in str(exc)

    asyncio.run(_run())
    assert len(seen_handlers) == 2

    proxied_client = seen_handlers[0].client
    assert proxied_client._trust_env is False
    cg_proxy_url = getattr(proxied_client._transport._pool, "_proxy_url", None)
    assert cg_proxy_url is not None
    assert (cg_proxy_url.scheme, cg_proxy_url.host, cg_proxy_url.port) == (b"http", b"127.0.0.1", 17890)

    direct_client = seen_handlers[1].client
    assert direct_client._trust_env is False
    assert getattr(direct_client._transport._pool, "_proxy_url", None) is None


def test_pooled_litellm_http_handler_compatible_with_legacy_async_http_handler(monkeypatch):
    """Ensure _get_pooled_litellm_http_handler does not rely on AsyncHTTPHandler(transport=...)."""
    import asyncio

    from litellm.llms.custom_httpx import http_handler as litellm_http_handler
    from litellm.llms.custom_httpx.http_handler import AsyncHTTPHandler

    import crabagent.core as core_mod

    orig_init = AsyncHTTPHandler.__init__

    def legacy_init(
        self,
        timeout=None,
        event_hooks=None,
        concurrent_limit=None,
        client_alias=None,
        ssl_verify=None,
        shared_session=None,
    ):
        return orig_init(
            self,
            timeout=timeout,
            event_hooks=event_hooks,
            concurrent_limit=concurrent_limit,
            client_alias=client_alias,
            ssl_verify=ssl_verify,
            shared_session=shared_session,
        )

    monkeypatch.setattr(litellm_http_handler.AsyncHTTPHandler, "__init__", legacy_init)
    monkeypatch.setattr(core_mod, "_ISOLATED_LITELLM_HTTP_HANDLER_CLS", None)

    async def _run():
        proxied = core_mod._get_pooled_litellm_http_handler("http://127.0.0.1:17891")
        direct = core_mod._get_pooled_litellm_http_handler("")
        assert isinstance(proxied, AsyncHTTPHandler)
        assert isinstance(direct, AsyncHTTPHandler)
        assert proxied.client._trust_env is False
        assert direct.client._trust_env is False
        proxy_url = getattr(proxied.client._transport._pool, "_proxy_url", None)
        assert proxy_url is not None
        assert (proxy_url.scheme, proxy_url.host, proxy_url.port) == (b"http", b"127.0.0.1", 17891)
        assert getattr(direct.client._transport._pool, "_proxy_url", None) is None

    asyncio.run(_run())
