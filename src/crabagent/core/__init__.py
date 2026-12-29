import logging

import litellm

logger = logging.getLogger(__name__)


_CHATGPT_MINIMAL_INSTRUCTIONS = "You are CrabAgent, an AI assistant."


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
