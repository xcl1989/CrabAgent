from types import SimpleNamespace

from crabagent.core.agent import token_limits
from crabagent.core.agent.token_limits import (
    DEFAULT_MODEL_TOKEN_LIMITS,
    get_model_token_limit,
    is_vision_context,
    is_vision_model,
)


class TestTokenLimits:
    def test_exact_match(self):
        assert get_model_token_limit("deepseek-chat") == 1_000_000
        assert get_model_token_limit("gpt-4o") == 128_000
        assert get_model_token_limit("gpt-4") == 8_000
        assert get_model_token_limit("o3") == 200_000
        assert get_model_token_limit("qwen-turbo") == 1_000_000
        assert get_model_token_limit("glm-5.3") == 1_000_000
        assert get_model_token_limit("glm-5.3-flash") == 1_000_000
        assert get_model_token_limit("glm-5.4") == 1_000_000
        assert get_model_token_limit("zhipu/glm-5.4") == 1_000_000

    def test_prefix_match(self):
        assert get_model_token_limit("claude-sonnet-4-custom") == 200_000
        assert get_model_token_limit("gpt-4o-custom") == 128_000

    def test_litellm_prefix_stripped(self):
        assert get_model_token_limit("openai/gpt-4o") == 128_000
        assert get_model_token_limit("openai/deepseek-chat") == 1_000_000

    def test_custom_override_from_settings(self, monkeypatch):
        monkeypatch.setattr(token_limits, "settings", SimpleNamespace(model_token_limits={"gpt-4o": 999}))

        assert get_model_token_limit("gpt-4o") == 999

    def test_unknown_model_fallback(self):
        assert get_model_token_limit("totally-unknown-model") == 1_000_000

    def test_gpt_6_family_context(self):
        # Live GET /codex/models reports 872_000 for the whole GPT-6 family
        # (2026-12), including gpt-6.1-sol which was previously 1_000_000.
        assert get_model_token_limit("gpt-6.1-sol") == 872_000
        assert get_model_token_limit("chatgpt/gpt-6.1-sol") == 872_000
        assert get_model_token_limit("gpt-6.3-astra") == 872_000
        assert get_model_token_limit("gpt-6.2-sol") == 872_000
        assert get_model_token_limit("gpt-5.6-luna") == 872_000

    def test_future_model_fallback(self):
        assert get_model_token_limit("chatgpt/gpt-9-future") == 1_000_000
        assert get_model_token_limit("openai/new-model") == 1_000_000

    def test_new_model_custom_override(self, monkeypatch):
        monkeypatch.setattr(token_limits, "settings", SimpleNamespace(model_token_limits={"gpt-6.1-sol": 500_000}))

        assert get_model_token_limit("chatgpt/gpt-6.1-sol") == 500_000

    def test_all_models_have_positive_limit(self):
        for model, limit in DEFAULT_MODEL_TOKEN_LIMITS.items():
            assert limit > 0, f"{model} has non-positive limit {limit}"

    def test_is_vision_model_rejects_exact_unsupported_models(self):
        assert is_vision_model("deepseek-chat") is False
        assert is_vision_model("openai/qwen-turbo") is False

    def test_is_vision_model_rejects_unsupported_prefixes(self):
        assert is_vision_model("deepseek-anything") is False
        assert is_vision_model("openai/o1-preview-extended") is False

    def test_is_vision_model_accepts_supported_models(self):
        assert is_vision_model("gpt-4o") is True
        assert is_vision_model("openai/claude-sonnet-4-20250514") is True

    def test_is_vision_model_accepts_glm_53_flash(self):
        assert is_vision_model("glm-5.3-flash") is True
        assert is_vision_model("openai/GLM-5.3-Flash") is True

    def test_is_vision_model_accepts_glm_54(self):
        assert is_vision_model("glm-5.4") is True
        assert is_vision_model("zhipu/glm-5.4") is True
        assert is_vision_model("Zhipu/GLM-5.4") is True

    def test_glm_53_rejects_vision_but_flash_accepts(self):
        # glm-5.3 本体不支持看图，仅 glm-5.3-flash 支持
        assert is_vision_model("glm-5.3") is False
        assert is_vision_model("zhipu/glm-5.3") is False
        assert is_vision_model("glm-5.3-flash") is True

    def test_glm_52_still_rejects_vision(self):
        assert is_vision_model("glm-5.2") is False

    def test_deepseek_v4_flash_accepts_vision(self):
        assert is_vision_model("deepseek-flash") is True
        assert is_vision_model("deepseek-flash-fast") is True
        assert is_vision_model("deepseek-v4-flash") is True
        assert is_vision_model("deepseek-v4-flash-fast") is True
        assert is_vision_model("deepseek-v4.1-flash") is True
        assert is_vision_model("deepseek-v4.1-flash-fast") is True
        assert is_vision_model("openai/deepseek-v4.1-flash") is True
        assert is_vision_model("openai/deepseek-v4.1-flash-fast") is True
        assert is_vision_model("openrouter/deepseek/deepseek-v4.1-flash") is True
        assert is_vision_model("openrouter/deepseek/deepseek-v4.1-flash:free") is True
        assert is_vision_model("deepseek-v4.2-flash") is True
        assert is_vision_model("deepseek-v4.2-flash-fast") is True
        assert is_vision_model("deepseek-v4-pro") is False
        assert is_vision_model("deepseek-v4-pro-fast") is False
        assert is_vision_model("deepseek-reasoner") is False
        assert is_vision_model("deepseek-flashback") is False
        assert get_model_token_limit("deepseek-v4.1-flash") == 1_000_000
        assert get_model_token_limit("deepseek-v4.1-flash-fast") == 1_000_000
        assert get_model_token_limit("openrouter/deepseek/deepseek-v4.1-flash") == 1_000_000

    def test_vision_model_config_overrides_and_precedence(self, monkeypatch):
        # Per-model override beats hardcoded deny lists and defaults, with or without prefixes.
        monkeypatch.setattr(
            token_limits,
            "settings",
            SimpleNamespace(
                model_vision_support={
                    "deepseek-local-pool": True,
                    "openai/my-text-lane": False,
                },
                supports_vision=None,
            ),
        )
        assert is_vision_model("deepseek-local-pool") is True
        assert is_vision_model("openai/deepseek-local-pool") is True
        assert is_vision_model("openai/my-text-lane") is False
        assert is_vision_model("my-text-lane") is False
        assert is_vision_model("deepseek-chat") is False

        # Provider-level supports_vision applies when per-model override is absent,
        # while per-model override still takes precedence over provider-level flag.
        assert is_vision_model("deepseek-chat", supports_vision=True) is True
        assert is_vision_model("gpt-4o", supports_vision=False) is False
        assert is_vision_model("deepseek-local-pool", supports_vision=False) is True
        assert is_vision_model("my-text-lane", supports_vision=True) is False

        # Global settings.supports_vision acts as fallback after per-model & provider overrides.
        monkeypatch.setattr(
            token_limits,
            "settings",
            SimpleNamespace(
                model_vision_support={"my-text-lane": False},
                supports_vision=True,
            ),
        )
        assert is_vision_model("deepseek-custom-alias") is True
        assert is_vision_model("deepseek-custom-alias", supports_vision=False) is False
        assert is_vision_model("my-text-lane") is False

    def test_is_vision_context_prefers_resolved_model_and_provider_flag(self, monkeypatch):
        from crabagent.core.agent.tools.browser import _is_vision_model_context

        monkeypatch.setattr(
            token_limits,
            "settings",
            SimpleNamespace(model_vision_support={}, supports_vision=None),
        )
        # Browser context should follow _resolved_model even if context.model is text-only.
        ctx = SimpleNamespace(
            model="deepseek-chat",
            metadata={"_resolved_model": "henry-local-vision"},
        )
        assert is_vision_context(ctx) is True
        assert _is_vision_model_context(ctx) is True

        # Provider-level supports_vision flag propagated in metadata overrides blacklisted aliases.
        ctx_provider = SimpleNamespace(
            model="deepseek-local-pool",
            metadata={"_resolved_model": "deepseek-local-pool", "_provider_supports_vision": True},
        )
        assert is_vision_context(ctx_provider) is True
        assert _is_vision_model_context(ctx_provider) is True

        # Empty context without overrides stays False.
        assert is_vision_context(None) is False
        assert _is_vision_model_context(SimpleNamespace(model="", metadata={})) is False
