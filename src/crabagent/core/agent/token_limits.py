from __future__ import annotations

import re

from crabagent.core.config import settings

DEFAULT_MODEL_TOKEN_LIMITS: dict[str, int] = {
    "deepseek-chat": 1_000_000,
    "deepseek-reasoner": 64_000,
    "deepseek-flash": 1_000_000,
    "deepseek-v4-flash": 1_000_000,
    "deepseek-v4.1-flash": 1_000_000,
    "deepseek-v4.1-flash-fast": 1_000_000,
    "deepseek-v4-pro": 1_000_000,
    "gpt-4o": 128_000,
    "gpt-4o-mini": 128_000,
    "gpt-4.1": 1_000_000,
    "gpt-4.1-mini": 1_000_000,
    "gpt-4.1-nano": 1_000_000,
    "gpt-4-turbo": 128_000,
    "gpt-4": 8_000,
    "gpt-3.5-turbo": 16_000,
    "o3": 200_000,
    "o4-mini": 200_000,
    # GPT-6 family: 872K context (reported by GET /codex/models, 2026-12).
    # gpt-6.1-sol was listed as 1_000_000 until 2026-12-14 but the live API
    # reports 872_000 like the rest of the family.
    "gpt-6.3-astra": 872_000,
    "gpt-6.2-sol": 872_000,
    "gpt-6.2-astra": 872_000,
    "gpt-6.1-sol": 872_000,
    "gpt-6-astra": 872_000,
    "gpt-6.1-terra": 872_000,
    "gpt-6-sol": 872_000,
    "gpt-6-luna": 872_000,
    "gpt-reserve": 872_000,
    "gpt-5.6-sol": 872_000,
    "gpt-5.6-terra": 872_000,
    "gpt-5.6-luna": 872_000,
    "gpt-5.5": 270_000,
    "gpt-5.5-pro": 270_000,
    "gpt-5.4": 270_000,
    "gpt-5.4-pro": 270_000,
    "gpt-5.4-mini": 270_000,
    "gpt-5.3-codex": 128_000,
    "gpt-5.3-codex-spark": 128_000,
    "gpt-5.3-instant": 128_000,
    "gpt-5.3-chat-latest": 128_000,
    "gpt-5.2-codex": 128_000,
    "gpt-5.2": 128_000,
    "gpt-5.1-codex-max": 128_000,
    "gpt-5.1-codex-mini": 128_000,
    "claude-sonnet-4-20250514": 200_000,
    "claude-opus-4-20250115": 200_000,
    "claude-3-5-sonnet-20241022": 200_000,
    "claude-3-haiku-20240307": 200_000,
    "glm-4": 128_000,
    "glm-4-flash": 128_000,
    "glm-4-plus": 128_000,
    "glm-5": 200_000,
    "glm-5-turbo": 200_000,
    "glm-5.1": 200_000,
    "glm-5.2": 1_000_000,
    "glm-5.3": 1_000_000,
    "glm-5.3-flash": 1_000_000,
    "glm-5.4": 1_000_000,
    "qwen-turbo": 1_000_000,
    "qwen-plus": 128_000,
    "qwen-max": 32_000,
    "qwen-long": 1_000_000,
    "minimax-01": 1_000_000,
    "moonshot-v1-8k": 8_000,
    "moonshot-v1-32k": 32_000,
    "moonshot-v1-128k": 128_000,
    "moonshot-v1-8k-vision-preview": 8_000,
    "moonshot-v1-32k-vision-preview": 32_000,
    "moonshot-v1-128k-vision-preview": 128_000,
    "kimi-latest": 128_000,
    "kimi-k2": 128_000,
    "kimi-k2.5": 256_000,
    "kimi-k2.6": 256_000,
    "kimi-k2.7-code": 256_000,
    "kimi-k2.7-code-highspeed": 256_000,
    "kimi-for-coding": 256_000,
    # StepFun (阶跃星辰)。旧模型名自带窗口标识（8k/16k/32k/128k）；
    # step-5-preview 官方口径 1M 上下文；step-3.7-flash 官方口径 256k 上下文。
    "step-5-preview": 1_000_000,
    "step-3.7-flash": 256_000,
    "step-1-8k": 8_000,
    "step-1-32k": 32_000,
    "step-1-128k": 128_000,
    "step-2-16k": 16_000,
    "step-1v-8k": 8_000,
    "step-1v-32k": 32_000,
    "step-1o-8k": 8_000,
    "step-1o-32k": 32_000,
    "step-1o-128k": 128_000,
    # Google Gemini (2.5 / 3.x / 4 family): 1M input tokens across the board.
    # The gemini- prefix rule below also covers ids with a thinking-level suffix.
    "gemini-2.5-flash": 1_048_576,
    "gemini-3-flash": 1_048_576,
    "gemini-3.1-flash-lite": 1_048_576,
    "gemini-3.5-flash-lite": 1_048_576,
    "gemini-3.8-flash": 1_048_576,
    "gemini-4-neon": 1_048_576,
    "gemini-4-hydrogen": 1_048_576,
    # Antigravity third-party models (reported by the quota buckets, 2026-11)
    "claude-opus-5-5": 200_000,
    "claude-sonnet-5-5": 200_000,
    "gpt-oss-120b": 114_000,
}

_PREFIX_MATCH_ORDER = [
    "claude-sonnet-5",
    "claude-opus-5",
    "claude-sonnet-4",
    "claude-opus-4",
    "claude-3-5-sonnet",
    "claude-3-haiku",
    "deepseek-v4",
    "gemini-",
    "gpt-4.1",
    "gpt-4o",
    "gpt-4-turbo",
    "glm-4",
    "glm-5",
    "qwen-",
    "moonshot-",
    "kimi-",
    "gpt-oss",
]

_FALLBACK = 1_000_000

VISION_UNSUPPORTED_EXACT = {
    "deepseek-chat",
    "deepseek-reasoner",
    "deepseek-v4-pro",
    "o3-mini",
    "o1-mini",
    "o1-preview",
    "gpt-3.5-turbo",
    "qwen-turbo",
    "qwen-plus",
    "qwen-max",
    "qwen-long",
    "glm-4",
    "glm-4-flash",
    "glm-4-plus",
    "glm-4-long",
    "glm-5",
    "glm-5-turbo",
    "glm-5.1",
    "glm-4.5",
    "glm-4.6",
    "glm-4.7",
    "glm-5.2",
    "glm-5.3",
    "minimax-01",
}

VISION_UNSUPPORTED_PREFIXES = [
    "deepseek-",
    "minimax-",
    "gpt-3.5-",
    "o1-",
    "kimi-",
    "moonshot-v1-",
]

# Explicit capabilities take precedence over legacy family-level deny rules.
# - 智谱：仅 glm-5.3-flash / glm-5.4 支持图片输入；glm-5.3（非 flash）不支持。
# - DeepSeek：deepseek-flash / deepseek-v4-flash / deepseek-v4.1-flash（含 -fast 等变体后缀及后续 v4.x-flash）
#   原生支持图片输入；deepseek-chat / deepseek-reasoner / deepseek-v4-pro 仍为纯文本。
VISION_SUPPORTED_EXACT = {
    "glm-5.3-flash",
    "glm-5.4",
    "deepseek-flash",
    "deepseek-v4-flash",
    "deepseek-v4.1-flash",
}

_DEEPSEEK_FLASH_VISION_RE = re.compile(r"^deepseek-(?:v\d+(?:\.\d+)?-)?flash(?:$|[-:])")

# Model name fragments that unambiguously indicate vision capability.
# Checked BEFORE the unsupported lists so e.g. "moonshot-v1-8k-vision-preview"
# or "kimi-vl-..." are still treated as vision-capable.
VISION_SUPPORTED_FRAGMENTS = [
    "vision",
    "kimi-vl",
    "-vl",
    "vl-",
    "omni",
]


def is_vision_model(model: str) -> bool:
    clean = model.rsplit("/", 1)[-1] if "/" in model else model
    low = clean.lower()
    if low in VISION_SUPPORTED_EXACT:
        return True
    if _DEEPSEEK_FLASH_VISION_RE.match(low):
        return True
    for fragment in VISION_SUPPORTED_FRAGMENTS:
        if fragment in low:
            return True
    if low in VISION_UNSUPPORTED_EXACT:
        return False
    for prefix in VISION_UNSUPPORTED_PREFIXES:
        if low.startswith(prefix):
            return False
    return True


def get_model_token_limit(model: str) -> int:
    clean = model.rsplit("/", 1)[-1] if "/" in model else model

    if settings.model_token_limits and clean in settings.model_token_limits:
        return settings.model_token_limits[clean]

    if clean in DEFAULT_MODEL_TOKEN_LIMITS:
        return DEFAULT_MODEL_TOKEN_LIMITS[clean]

    for prefix in _PREFIX_MATCH_ORDER:
        if clean.startswith(prefix):
            for key, val in DEFAULT_MODEL_TOKEN_LIMITS.items():
                if key.startswith(prefix):
                    return val

    return _FALLBACK
