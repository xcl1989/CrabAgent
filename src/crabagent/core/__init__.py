import asyncio
import contextvars
import logging
import weakref
from typing import Any

import litellm

logger = logging.getLogger(__name__)


_CHATGPT_MINIMAL_INSTRUCTIONS = "You are CrabAgent, an AI assistant."
_BRIDGE_CLIENT: contextvars.ContextVar[Any] = contextvars.ContextVar("_crabagent_responses_bridge_client", default=None)
_BRIDGE_PROXY: contextvars.ContextVar[str | None] = contextvars.ContextVar(
    "_crabagent_responses_bridge_proxy", default=None
)
_OPENAI_HTTP_CLIENTS: "weakref.WeakKeyDictionary[asyncio.AbstractEventLoop, dict[str, Any]]" = (
    weakref.WeakKeyDictionary()
)
_LITELLM_HTTP_HANDLERS: "weakref.WeakKeyDictionary[asyncio.AbstractEventLoop, dict[str, Any]]" = (
    weakref.WeakKeyDictionary()
)
_ISOLATED_LITELLM_HTTP_HANDLER_CLS: type[Any] | None = None


def _patch_litellm_chatgpt_responses_cache() -> None:
    """Fix ChatGPT Codex Responses API prompt caching in LiteLLM.

    Two LiteLLM behaviors break prompt caching on ``chatgpt.com/backend-api/codex/responses``:
    1. ``ChatGPTResponsesAPIConfig.transform_responses_api_request`` strips
       ``prompt_cache_key`` via a narrow ``allowed_keys`` whitelist.
    2. LiteLLM moves the leading ``system`` message into top-level ``instructions``
       and prepends its 1.6k-token ``CHATGPT_DEFAULT_INSTRUCTIONS``. On Codex
       models (e.g. ``gpt-6.3-astra``), ``request_fields.instructions`` is never
       KV-cached (0% hit rate), whereas placing the system prompt in ``input[0]``
       with ``role="developer"`` and keeping ``instructions`` minimal caches both
       the system prompt and tool definitions (~98%+ hit rate).
    """
    try:
        from litellm.llms.chatgpt.responses.transformation import ChatGPTResponsesAPIConfig
    except Exception:
        return

    original = ChatGPTResponsesAPIConfig.transform_responses_api_request
    if getattr(original, "_crabagent_cache_patched", False):
        return

    def _wrapped_transform(
        self,
        model,
        input,
        response_api_optional_request_params,
        litellm_params,
        headers,
    ):
        opt_params = (
            dict(response_api_optional_request_params)
            if isinstance(response_api_optional_request_params, dict)
            else response_api_optional_request_params
        )
        caller_instructions = opt_params.pop("instructions", None) if isinstance(opt_params, dict) else None
        forwarded_input = input
        if isinstance(caller_instructions, str) and caller_instructions.strip():
            dev_item = {
                "type": "message",
                "role": "developer",
                "content": [{"type": "input_text", "text": caller_instructions}],
            }
            if isinstance(input, str):
                forwarded_input = [
                    dev_item,
                    {"type": "message", "role": "user", "content": [{"type": "input_text", "text": input}]},
                ]
            elif isinstance(input, list):
                forwarded_input = [dev_item, *input]

        result = original(self, model, forwarded_input, opt_params, litellm_params, headers)
        if isinstance(result, dict):
            result["instructions"] = _CHATGPT_MINIMAL_INSTRUCTIONS
            if "prompt_cache_key" not in result:
                key = None
                if isinstance(opt_params, dict):
                    key = opt_params.get("prompt_cache_key")
                if not key and litellm_params is not None:
                    key = (
                        litellm_params.get("prompt_cache_key")
                        if isinstance(litellm_params, dict)
                        else getattr(litellm_params, "prompt_cache_key", None)
                    )
                if isinstance(key, str) and key:
                    result["prompt_cache_key"] = key
        return result

    _wrapped_transform._crabagent_cache_patched = True  # type: ignore[attr-defined]
    ChatGPTResponsesAPIConfig.transform_responses_api_request = _wrapped_transform  # type: ignore[method-assign]


def _get_pooled_openai_httpx_client(proxy: str):
    """Return a per-event-loop pooled httpx.AsyncClient with trust_env=False."""
    import httpx

    loop = asyncio.get_running_loop()
    pool = _OPENAI_HTTP_CLIENTS.setdefault(loop, {})
    client = pool.get(proxy)
    if client is not None and not client.is_closed:
        return client
    kwargs: dict[str, Any] = {"trust_env": False, "follow_redirects": True}
    if proxy:
        kwargs["proxy"] = proxy
    client = httpx.AsyncClient(**kwargs)
    pool[proxy] = client
    return client


def _get_isolated_litellm_http_handler_cls():
    """Return an AsyncHTTPHandler subclass compatible across LiteLLM versions.

    Older LiteLLM releases (e.g. 1.90.x, matching ``litellm>=1.40``) do not accept a
    ``transport`` kwarg in ``AsyncHTTPHandler.__init__`` and construct their internal
    ``httpx.AsyncClient`` with ``trust_env=True``. Overriding ``create_client`` works
    identically on both older and newer LiteLLM releases, ensuring explicit proxies and
    strict direct connections always use ``trust_env=False`` (including if LiteLLM
    recreates a closed client later).
    """
    global _ISOLATED_LITELLM_HTTP_HANDLER_CLS
    if _ISOLATED_LITELLM_HTTP_HANDLER_CLS is not None:
        return _ISOLATED_LITELLM_HTTP_HANDLER_CLS

    import httpx
    from litellm.llms.custom_httpx import http_handler as litellm_http_handler
    from litellm.llms.custom_httpx.http_handler import AsyncHTTPHandler

    class _IsolatedAsyncHTTPHandler(AsyncHTTPHandler):
        def __init__(self, proxy: str = "", **kwargs: Any) -> None:
            self._crabagent_proxy = proxy
            super().__init__(**kwargs)

        def create_client(
            self,
            timeout=None,
            event_hooks=None,
            ssl_verify=None,
            shared_session=None,
            **_extra: Any,
        ) -> httpx.AsyncClient:
            default_timeout = getattr(
                litellm_http_handler,
                "_DEFAULT_TIMEOUT",
                httpx.Timeout(timeout=600.0, connect=5.0),
            )
            default_headers_fn = getattr(litellm_http_handler, "get_default_headers", None)
            default_headers = default_headers_fn() if callable(default_headers_fn) else None
            blocked_cookie_jar_fn = getattr(litellm_http_handler, "blocked_cookie_jar", None)
            transport_kwargs: dict[str, Any] = {"proxy": self._crabagent_proxy or None}
            if ssl_verify is not None:
                transport_kwargs["verify"] = ssl_verify
            client_kwargs: dict[str, Any] = {
                "transport": httpx.AsyncHTTPTransport(**transport_kwargs),
                "event_hooks": event_hooks,
                "timeout": timeout if timeout is not None else default_timeout,
                "follow_redirects": True,
                "trust_env": False,
            }
            if default_headers:
                client_kwargs["headers"] = default_headers
            if callable(blocked_cookie_jar_fn):
                client_kwargs["cookies"] = blocked_cookie_jar_fn()
            return httpx.AsyncClient(**client_kwargs)

    _ISOLATED_LITELLM_HTTP_HANDLER_CLS = _IsolatedAsyncHTTPHandler
    return _ISOLATED_LITELLM_HTTP_HANDLER_CLS


def _get_pooled_litellm_http_handler(proxy: str):
    """Return a per-event-loop pooled LiteLLM AsyncHTTPHandler with trust_env=False."""
    loop = asyncio.get_running_loop()
    pool = _LITELLM_HTTP_HANDLERS.setdefault(loop, {})
    handler = pool.get(proxy)
    if handler is not None and not handler.client.is_closed:
        return handler
    handler_cls = _get_isolated_litellm_http_handler_cls()
    handler = handler_cls(proxy=proxy)
    pool[proxy] = handler
    return handler


def _build_litellm_request_client(
    *,
    model: str,
    custom_llm_provider: str | None,
    api_base: str | None,
    api_key: str | None,
    proxy: str,
):
    """Build the appropriate per-request async HTTP client for LiteLLM."""
    resolved_provider = custom_llm_provider or ""
    if not resolved_provider and model:
        try:
            _, resolved_provider, _, _ = litellm.get_llm_provider(
                model=model,
                custom_llm_provider=custom_llm_provider,
                api_base=api_base,
            )
        except Exception:
            resolved_provider = ""

    if resolved_provider == "openai":
        from openai import AsyncOpenAI

        http_client = _get_pooled_openai_httpx_client(proxy)
        oai_kwargs: dict[str, Any] = {"http_client": http_client}
        if api_key is not None:
            oai_kwargs["api_key"] = api_key
        if api_base:
            oai_kwargs["base_url"] = api_base
        return AsyncOpenAI(**oai_kwargs)

    return _get_pooled_litellm_http_handler(proxy)


def _patch_litellm_proxy_support() -> None:
    """Make per-request ``proxy`` and direct (``trust_env=False``) work in LiteLLM.

    Two LiteLLM gaps broke CrabAgent's opt-in LLM proxy design:
    1. ``litellm.acompletion(..., proxy=...)`` silently drops ``proxy`` (with
       ``litellm.drop_params = True``) and falls back to clients created with
       ``trust_env=True``. That meant enabling a per-provider proxy never took
       effect for chat completions, while disabling it still broke whenever the
       OS/environment had a stale or dead proxy (e.g. Windows system proxy left
       pointing at a stopped Clash port).
    2. ``ResponsesToCompletionBridgeHandler.acompletion`` omits ``client`` when
       calling ``transform_request`` (unlike sync ``.completion``), dropping any
       custom ``AsyncHTTPHandler`` passed for ChatGPT or Responses-mode models.
    """
    try:
        from litellm.completion_extras.litellm_responses_transformation.handler import (
            ResponsesToCompletionBridgeHandler,
        )
        from litellm.completion_extras.litellm_responses_transformation.transformation import (
            LiteLLMResponsesTransformationHandler,
        )
        from litellm.llms.custom_httpx.http_handler import AsyncHTTPHandler
    except Exception:
        ResponsesToCompletionBridgeHandler = None
        LiteLLMResponsesTransformationHandler = None
        AsyncHTTPHandler = None

    if ResponsesToCompletionBridgeHandler is not None and LiteLLMResponsesTransformationHandler is not None:
        orig_bridge_acompletion = ResponsesToCompletionBridgeHandler.acompletion
        if not getattr(orig_bridge_acompletion, "_crabagent_proxy_patched", False):

            async def _wrapped_bridge_acompletion(self, *args, **kwargs):
                client = kwargs.get("client")
                if client is None or (AsyncHTTPHandler is not None and not isinstance(client, AsyncHTTPHandler)):
                    bridge_proxy = _BRIDGE_PROXY.get()
                    if bridge_proxy is not None:
                        client = _get_pooled_litellm_http_handler(bridge_proxy)
                token = _BRIDGE_CLIENT.set(client)
                try:
                    return await orig_bridge_acompletion(self, *args, **kwargs)
                finally:
                    _BRIDGE_CLIENT.reset(token)

            _wrapped_bridge_acompletion._crabagent_proxy_patched = True  # type: ignore[attr-defined]
            ResponsesToCompletionBridgeHandler.acompletion = _wrapped_bridge_acompletion  # type: ignore[method-assign]

        orig_transform_request = LiteLLMResponsesTransformationHandler.transform_request
        if not getattr(orig_transform_request, "_crabagent_proxy_patched", False):

            def _wrapped_transform_request(self, *args, **kwargs):
                if kwargs.get("client") is None:
                    forwarded = _BRIDGE_CLIENT.get()
                    if forwarded is not None:
                        kwargs["client"] = forwarded
                return orig_transform_request(self, *args, **kwargs)

            _wrapped_transform_request._crabagent_proxy_patched = True  # type: ignore[attr-defined]
            LiteLLMResponsesTransformationHandler.transform_request = _wrapped_transform_request  # type: ignore[method-assign]

    orig_acompletion = litellm.acompletion
    if getattr(orig_acompletion, "_crabagent_proxy_patched", False):
        return

    async def _wrapped_acompletion(*args, **kwargs):
        raw_proxy = kwargs.pop("proxy", None)
        proxy = raw_proxy.strip() if isinstance(raw_proxy, str) else ""
        if kwargs.get("client") is None:
            model = kwargs.get("model")
            if not isinstance(model, str):
                model = args[0] if args and isinstance(args[0], str) else ""
            kwargs["client"] = _build_litellm_request_client(
                model=model,
                custom_llm_provider=kwargs.get("custom_llm_provider"),
                api_base=kwargs.get("api_base") or kwargs.get("base_url"),
                api_key=kwargs.get("api_key"),
                proxy=proxy,
            )
        token = _BRIDGE_PROXY.set(proxy)
        try:
            return await orig_acompletion(*args, **kwargs)
        finally:
            _BRIDGE_PROXY.reset(token)

    _wrapped_acompletion._crabagent_proxy_patched = True  # type: ignore[attr-defined]
    litellm.acompletion = _wrapped_acompletion  # type: ignore[assignment]


def configure_litellm() -> None:
    """Centralised litellm initialisation for all entry points (CLI + Serve)."""
    from crabagent.core.config import settings
    from crabagent.core.provider_store import CHATGPT_IMAGE_MODELS, CHATGPT_MODELS

    litellm.set_verbose = False
    litellm.num_retries = 0  # disable litellm's built-in retry — we handle retries in loop.py
    litellm.request_timeout = settings.llm_request_timeout
    litellm.drop_params = True
    litellm.suppress_debug_info = True
    _patch_litellm_chatgpt_responses_cache()
    _patch_litellm_proxy_support()

    # Register ChatGPT subscription models in litellm's model_cost dict.
    # These models have no per-token cost (they use subscription quota), but litellm
    # requires them to be registered or it raises "model not mapped" errors.
    # GPT-6 family: 872K context (per GET /codex/models, 2026-09), 128K max output.
    # GPT-5.6 family: 1.05M context, 128K max output.
    # Legacy models: 270K context, 128K max output.
    _CHATGPT_CTX_OVERRIDES = {
        "gpt-6-astra": 872_000,
        "gpt-6.1-terra": 872_000,
        "gpt-6-sol": 872_000,
        "gpt-6-luna": 872_000,
        "gpt-reserve": 872_000,
        "gpt-5.6-sol": 1_050_000,
        "gpt-5.6-terra": 1_050_000,
        "gpt-5.6-luna": 1_050_000,
    }
    for m in CHATGPT_MODELS:
        key = f"chatgpt/{m}"
        max_input = _CHATGPT_CTX_OVERRIDES.get(m, 270_000)
        # Always set to ensure correct values even if litellm has built-in entries
        litellm.model_cost[key] = {
            "max_tokens": 128_000,
            "max_input_tokens": max_input,
            "output_cost_per_token": 0.0,
            "input_cost_per_token": 0.0,
            "mode": "responses",
            "litellm_provider": "chatgpt",
        }

    # Register ChatGPT subscription image models in litellm's model_cost.
    for m in CHATGPT_IMAGE_MODELS:
        key = f"chatgpt/{m}"
        if key not in litellm.model_cost:
            litellm.model_cost[key] = {
                "input_cost_per_token": 0.0,
                "output_cost_per_token": 0.0,
                "mode": "image_generation",
                "litellm_provider": "chatgpt",
            }

    logging.getLogger("LiteLLM").setLevel(logging.WARNING)
    logging.getLogger("primp").setLevel(logging.WARNING)
    logger.debug(
        "litellm configured: retries=0 (handled in loop), timeout=%ds, %d chatgpt models + %d image models registered",
        settings.llm_request_timeout,
        len(CHATGPT_MODELS),
        len(CHATGPT_IMAGE_MODELS),
    )


import crabagent.core.agent.tools.audio  # noqa: F401
import crabagent.core.agent.tools.narration  # noqa: F401
import crabagent.core.agent.tools.bash  # noqa: F401
import crabagent.core.agent.tools.conversation  # noqa: F401
import crabagent.core.agent.tools.edit  # noqa: F401
import crabagent.core.agent.tools.glob  # noqa: F401
import crabagent.core.agent.tools.grep  # noqa: F401
import crabagent.core.agent.tools.image  # noqa: F401
import crabagent.core.agent.tools.memory  # noqa: F401
import crabagent.core.agent.tools.office  # noqa: F401
import crabagent.core.agent.tools.read  # noqa: F401
import crabagent.core.agent.tools.shared  # noqa: F401
import crabagent.core.agent.tools.collaboration  # noqa: F401
import crabagent.core.agent.tools.web  # noqa: F401
import crabagent.core.agent.tools.write  # noqa: F401
from crabagent.core.agent.context import AgentContext
from crabagent.core.agent.loop import run_agent
from crabagent.core.agent.tools.registry import registry as tool_registry
from crabagent.core.config import settings

__all__ = ["settings", "AgentContext", "run_agent", "tool_registry"]

import crabagent.core.agent.tools.workbench  # noqa: F401
