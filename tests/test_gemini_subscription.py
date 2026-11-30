"""Gemini subscription provider — OAuth, Code Assist client and format conversion.

All network calls are mocked; these tests exercise the pure logic that
``loop.py`` depends on: request construction, SSE → chunk translation, tool
call emission, error mapping, and the provider catalog entry.
"""

from __future__ import annotations

import json
from dataclasses import dataclass, field
from typing import Any

import httpx
import pytest

from crabagent.core.gemini_subscription import client as ca
from crabagent.core.gemini_subscription import converter, oauth
from crabagent.core.gemini_subscription.client import GEMINI_SUBSCRIPTION_MODELS
from crabagent.core.gemini_subscription.converter import Chunk, build_request, to_litellm_error
from crabagent.core.gemini_subscription.oauth import GeminiAuthError
from crabagent.core.provider_store import (
    PROVIDER_CATALOG,
    ProviderInfo,
    build_litellm_params,
    resolve_model_for_provider,
)

# ── helpers ──────────────────────────────────────────────────────────────

# Withdrawn from ``PROVIDER_CATALOG`` in 0.19.6 (Google's Antigravity ToS
# forbids third-party clients on an Antigravity OAuth login). Rows created by
# earlier versions carry this base_url in the database, which is what these
# tests model.
_GEMINI_SUBSCRIPTION_BASE_URL = "https://daily-cloudcode-pa.googleapis.com/v1internal"


def _provider() -> ProviderInfo:
    return ProviderInfo(
        name="gemini-pro",
        display_name="Gemini 订阅",
        provider_type="gemini-subscription",
        api_key="oauth-managed",
        base_url=_GEMINI_SUBSCRIPTION_BASE_URL,
        is_default=False,
        enabled=True,
        extra={},
    )


def test_gemini_subscription_withdrawn_from_catalog_but_still_oauth() -> None:
    """0.19.6: the provider can no longer be created, yet existing rows keep
    rendering as OAuth (no masked key, OAuth badge)."""
    from crabagent.serve.api.provider import _OAUTH_PROVIDER_TYPES, _RETIRED_OAUTH_PROVIDER_TYPES

    assert "gemini-subscription" not in PROVIDER_CATALOG
    assert "gemini-subscription" in _RETIRED_OAUTH_PROVIDER_TYPES
    assert "gemini-subscription" in _OAUTH_PROVIDER_TYPES


async def _collect(agen) -> list[Chunk]:
    return [c async for c in agen]


# ── provider catalog / litellm bypass ────────────────────────────────────


def test_gemini_subscription_not_in_catalog_but_model_registry_intact():
    """0.19.6 withdrew the provider from the catalog; the model registry the
    implementation (and existing rows' model picker) relies on stays intact."""
    assert "gemini-subscription" not in PROVIDER_CATALOG
    # Antigravity serves consumers from the "daily" host, not the CLI one.
    assert _GEMINI_SUBSCRIPTION_BASE_URL.startswith("https://daily-cloudcode-pa.googleapis.com/")
    assert "gemini-4-neon" in GEMINI_SUBSCRIPTION_MODELS
    assert "gemini-3.8-flash" in GEMINI_SUBSCRIPTION_MODELS
    assert "claude-opus-5-5" in GEMINI_SUBSCRIPTION_MODELS  # third-party models ship with AI Pro
    assert not any(m.endswith(("-high", "-xhigh")) for m in GEMINI_SUBSCRIPTION_MODELS)  # levels are not model names


def test_build_litellm_params_is_empty_for_gemini_subscription():
    # loop.py dispatches on provider_type before litellm; params must be inert.
    assert build_litellm_params(_provider(), proxy="http://p:1") == {}


def test_resolve_model_keeps_bare_slug_for_gemini_subscription():
    assert resolve_model_for_provider(_provider(), "gemini-3.5-flash") == "gemini-3.5-flash"
    assert resolve_model_for_provider(_provider(), "openai/gpt-4o") == "openai/gpt-4o"


# ── request construction ─────────────────────────────────────────────────


def test_build_request_folds_tool_turns_into_gemini_structure():
    messages = [
        {"role": "system", "content": "be brief"},
        {"role": "user", "content": "read a.py"},
        {
            "role": "assistant",
            "content": "",
            "tool_calls": [
                {"id": "call_1", "type": "function", "function": {"name": "read", "arguments": '{"path": "a.py"}'}},
            ],
        },
        {"role": "tool", "tool_call_id": "call_1", "content": "file body"},
        {"role": "assistant", "content": "done"},
    ]
    tools = [
        {
            "type": "function",
            "function": {
                "name": "read",
                "description": "Read a file",
                "parameters": {
                    "type": "object",
                    "properties": {"path": {"type": "string"}},
                    "additionalProperties": False,
                },
            },
        }
    ]
    body = build_request("gemini-3.5-flash", messages, tools, project="proj", session_id="s", max_tokens=64)
    assert body["model"] == "gemini-3.5-flash"
    assert body["project"] == "proj"
    req = body["request"]
    assert req["systemInstruction"]["parts"][0]["text"] == "be brief"
    assert req["generationConfig"]["maxOutputTokens"] == 64
    roles = [c["role"] for c in req["contents"]]
    assert roles == ["user", "model", "user", "model"]
    call = req["contents"][1]["parts"][0]["functionCall"]
    assert call == {"name": "read", "args": {"path": "a.py"}}
    fr = req["contents"][2]["parts"][0]["functionResponse"]
    assert fr["name"] == "read"
    assert fr["response"]["result"] == "file body"
    decl = req["tools"][0]["functionDeclarations"][0]
    assert decl["name"] == "read"
    # additionalProperties is not part of Gemini's schema subset → stripped
    assert "additionalProperties" not in decl["parameters"]


def test_build_request_merges_parallel_tool_responses_into_one_turn():
    messages = [
        {"role": "user", "content": "two files"},
        {
            "role": "assistant",
            "content": "",
            "tool_calls": [
                {"id": "a", "type": "function", "function": {"name": "read", "arguments": "{}"}},
                {"id": "b", "type": "function", "function": {"name": "grep", "arguments": "{}"}},
            ],
        },
        {"role": "tool", "tool_call_id": "a", "content": "A"},
        {"role": "tool", "tool_call_id": "b", "content": "B"},
        {"role": "assistant", "content": "both done"},
    ]
    req = build_request("gemini-3.5-flash", messages, None, project="p")["request"]
    # user, model(calls), user(both responses), model → 4 turns, responses merged
    assert [c["role"] for c in req["contents"]] == ["user", "model", "user", "model"]
    responses = req["contents"][2]["parts"]
    assert [p["functionResponse"]["name"] for p in responses] == ["read", "grep"]


def test_build_request_drops_dangling_tool_call_turn():
    messages = [
        {"role": "user", "content": "x"},
        {
            "role": "assistant",
            "content": "",
            "tool_calls": [
                {"id": "a", "type": "function", "function": {"name": "read", "arguments": "{}"}},
            ],
        },
    ]
    req = build_request("gemini-3.5-flash", messages, None, project="p")["request"]
    assert [c["role"] for c in req["contents"]] == ["user"]


def test_build_request_sanitizes_tool_names_and_schemas():
    tools = [
        {
            "type": "function",
            "function": {
                "name": "my-tool.v2",
                "description": "d",
                "parameters": {
                    "type": "object",
                    "properties": {
                        "x": {"type": "string", "anyOf": [{"type": "null"}, {"type": "string", "description": "real"}]},
                    },
                },
            },
        }
    ]
    decl = build_request("m", [{"role": "user", "content": "hi"}], tools)["request"]["tools"][0][
        "functionDeclarations"
    ][0]
    assert decl["name"] == "my-tool.v2"
    # union collapsed to the first non-null variant
    assert decl["parameters"]["properties"]["x"] == {"type": "string", "description": "real"}


def test_build_request_converts_inline_images():
    messages = [
        {
            "role": "user",
            "content": [
                {"type": "text", "text": "see"},
                {"type": "image_url", "image_url": {"url": "data:image/png;base64,AAAA"}},
            ],
        }
    ]
    parts = build_request("m", messages, None)["request"]["contents"][0]["parts"]
    assert parts[0] == {"text": "see"}
    assert parts[1] == {"inlineData": {"mimeType": "image/png", "data": "AAAA"}}


@pytest.mark.parametrize(
    ("model", "effort", "expected"),
    [
        ("gemini-4-neon", "high", "gemini-4-neon-high"),
        ("gemini-4-neon", "xhigh", "gemini-4-neon-xhigh"),
        ("gemini-4-argon", "xhigh", "gemini-4-argon-high"),  # unsupported → nearest
        ("gemini-3.8-flash", "medium", "gemini-3.8-flash-medium"),
        ("gemini-3-flash", "high", "gemini-3-flash"),  # no levels → effort ignored
        ("claude-opus-5-5", "low", "claude-opus-5-5-low"),
        ("gpt-oss-120b", "high", "gpt-oss-120b-medium"),  # only medium exists
        ("gemini-4-neon-xhigh", "low", "gemini-4-neon-xhigh"),  # explicit level in id wins
        ("gemini-9-future", "high", "gemini-9-future"),  # unknown → verbatim
        # No effort: levelled models still need a suffix (bare ids 404 on Antigravity)
        ("gemini-4-neon", None, "gemini-4-neon-medium"),
        ("gemini-3-flash", None, "gemini-3-flash"),  # no levels → nothing to add
        ("gpt-oss-120b", None, "gpt-oss-120b-medium"),  # only medium exists
        ("", None, ""),
    ],
)
def test_build_request_folds_reasoning_effort_into_model_id(model, effort, expected):
    body = build_request(model, [{"role": "user", "content": "x"}], None, reasoning_effort=effort)
    assert body["model"] == expected
    # the level lives in the id only — never double-applied via thinkingConfig
    assert "thinkingConfig" not in body["request"].get("generationConfig", {})


def test_supported_efforts_matches_registry():
    assert ca.supported_efforts("gemini-4-neon") == ["low", "medium", "high", "xhigh"]
    assert ca.supported_efforts("gemini-4-argon") == ["low", "medium", "high"]
    assert ca.supported_efforts("gemini-3-flash") == []
    assert ca.supported_efforts("unknown-model") == []


def test_antigravity_envelope_is_stable_per_conversation():
    msgs = [{"role": "user", "content": "x"}]
    a = build_request("gemini-4-neon", msgs, None, session_id="conv-1")
    b = build_request("gemini-4-neon", msgs, None, session_id="conv-1")
    c = build_request("gemini-4-neon", msgs, None, session_id="conv-2")
    la, lb, lc = a["request"]["labels"], b["request"]["labels"], c["request"]["labels"]
    assert la["cascade_id"] == lb["cascade_id"] != lc["cascade_id"]
    assert la["trajectory_id"] == lb["trajectory_id"] != lc["trajectory_id"]
    assert a["request"]["sessionId"] == b["request"]["sessionId"] != c["request"]["sessionId"]
    # anonymous calls get a fresh envelope every time
    anon1 = build_request("m", msgs, None)
    anon2 = build_request("m", msgs, None)
    assert anon1["request"]["labels"]["cascade_id"] != anon2["request"]["labels"]["cascade_id"]


def test_antigravity_envelope_shape_and_step_counting():
    msgs = [
        {"role": "user", "content": "read a.py"},
        {
            "role": "assistant",
            "content": "",
            "tool_calls": [
                {"id": "c1", "type": "function", "function": {"name": "read", "arguments": "{}"}},
            ],
        },
        {"role": "tool", "tool_call_id": "c1", "content": "body"},
        {"role": "assistant", "content": "done"},
    ]
    body = build_request("gemini-4-neon", msgs, None, project="aicode-consumers", session_id="s")
    assert body["userAgent"] == "antigravity"
    assert body["requestType"] == "agent"
    assert body["project"] == "aicode-consumers"
    assert "user_prompt_id" not in body
    labels = body["request"]["labels"]
    # 1 model turn with text ("done"), 1 functionCall → last_step = 2, step = 3
    assert labels["last_step_index"] == "2"
    assert labels["request_id"] == f"{labels['trajectory_id']}-1"
    assert (
        body["requestId"]
        == f"agent/{labels['cascade_id']}/{body['requestId'].split('/')[2]}/{labels['trajectory_id']}/3"
    )
    assert body["request"]["sessionId"].isdigit()
    assert labels["root_cascade_id"] == labels["cascade_id"]
    assert labels["used_claude"] == "false" and labels["used_non_gemini_model"] == "false"


def test_antigravity_request_headers_carry_hub_user_agent():
    c = ca.CodeAssistClient("tok")
    h = c._headers()
    assert h["User-Agent"].startswith("antigravity/hub/")
    assert "cl=" in h["User-Agent"]
    assert h["Authorization"] == "Bearer tok"
    h2 = c._headers(ca.ANTIGRAVITY_NODE_UA, {"X-Goog-Api-Client": ca.ANTIGRAVITY_GOOG_API_CLIENT})
    assert "google-api-nodejs-client" in h2["User-Agent"]
    assert h2["X-Goog-Api-Client"] == "gl-node/22.21.1"


# ── SSE → chunk translation ──────────────────────────────────────────────


@dataclass
class FakeStreamClient:
    frames: list[dict[str, Any]]
    calls: list[dict[str, Any]] = field(default_factory=list)

    async def stream(self, method: str, body: dict[str, Any]):
        self.calls.append({"method": method, **body})
        for frame in self.frames:
            yield frame


async def test_consume_emits_text_reasoning_tool_calls_and_usage():
    frames = [
        {"candidates": [{"content": {"parts": [{"thought": True, "text": "thinking..."}]}}]},
        {"candidates": [{"content": {"parts": [{"text": "Hello "}]}}]},
        {
            "candidates": [
                {"content": {"parts": [{"text": "world"}, {"functionCall": {"name": "read", "args": {"path": "x"}}}]}}
            ]
        },
        {"candidates": [{"finishReason": "STOP"}]},
        {"usageMetadata": {"promptTokenCount": 12, "candidatesTokenCount": 7, "thoughtsTokenCount": 3}},
    ]
    client = FakeStreamClient(frames)
    chunks = await _collect(converter._consume(client, {"model": "m", "project": "p"}, "gemini-3.5-flash"))

    reasoning = "".join(c.choices[0].delta.reasoning_content or "" for c in chunks if c.choices)
    text = "".join(c.choices[0].delta.content or "" for c in chunks if c.choices)
    assert reasoning == "thinking..."
    assert text == "Hello world"

    tool_chunks = [c for c in chunks if c.choices and c.choices[0].delta.tool_calls]
    assert len(tool_chunks) == 1
    tc = tool_chunks[0].choices[0].delta.tool_calls[0]
    assert tc.function.name == "read"
    assert json.loads(tc.function.arguments) == {"path": "x"}
    assert tc.id.startswith("call_")

    finish = [c for c in chunks if c.choices and c.choices[0].finish_reason]
    assert finish[-1].choices[0].finish_reason == "tool_calls"

    usage = next(c for c in chunks if c.usage is not None).usage
    assert usage.prompt_tokens == 12
    assert usage.completion_tokens == 10  # 7 visible + 3 thoughts
    assert usage.completion_tokens_details.reasoning_tokens == 3


async def test_consume_plain_stop_finishes_with_stop():
    frames = [
        {"candidates": [{"content": {"parts": [{"text": "ok"}]}}]},
        {"candidates": [{"finishReason": "STOP"}]},
    ]
    chunks = await _collect(converter._consume(FakeStreamClient(frames), {"model": "m"}, "m"))
    finishes = [c.choices[0].finish_reason for c in chunks if c.choices and c.choices[0].finish_reason]
    assert finishes == ["stop"]


async def test_consume_missing_finish_reason_defaults_to_stop():
    chunks = await _collect(
        converter._consume(FakeStreamClient([{"candidates": [{"content": {"parts": [{"text": "x"}]}}]}]), {}, "m")
    )
    assert chunks[-1].choices[0].finish_reason == "stop"


async def test_consume_emits_last_cumulative_usage_once():
    """Antigravity repeats usageMetadata with running totals on every SSE frame.

    Only the final frame is authoritative; emitting the first one under-counts
    (seen live: frame1 candidates=8, frame2 candidates=9). Exactly one usage
    chunk must be produced, carrying the *last* numbers, and it may follow the
    finish_reason chunk (the loop accepts trailing usage-only chunks).
    """
    frames = [
        {
            "candidates": [{"content": {"parts": [{"text": "你好"}]}}],
            "usageMetadata": {"promptTokenCount": 35, "candidatesTokenCount": 8, "thoughtsTokenCount": 145},
        },
        {
            "candidates": [{"content": {"parts": [{"text": "！"}]}}],
            "usageMetadata": {"promptTokenCount": 35, "candidatesTokenCount": 9, "thoughtsTokenCount": 145},
        },
        {
            "candidates": [{"finishReason": "STOP"}],
            "usageMetadata": {
                "promptTokenCount": 35,
                "candidatesTokenCount": 9,
                "thoughtsTokenCount": 145,
                "promptTokenDetails": {"cachedContentTokenCount": 5},
            },
        },
    ]
    chunks = await _collect(converter._consume(FakeStreamClient(frames), {}, "m"))
    usage_chunks = [c for c in chunks if c.usage is not None]
    assert len(usage_chunks) == 1
    u = usage_chunks[0].usage
    assert u.prompt_tokens == 35
    assert u.completion_tokens == 9 + 145
    assert u.completion_tokens_details.reasoning_tokens == 145
    assert u.prompt_tokens_details.cached_tokens == 5
    # usage-only chunk sits after the finish chunk; the loop tolerates that
    finishes = [i for i, c in enumerate(chunks) if c.choices and c.choices[0].finish_reason]
    assert finishes and finishes[0] < chunks.index(usage_chunks[0])


# ── SSE line parsing (CodeAssistClient.stream) ───────────────────────────


class _FakeHTTP:
    def __init__(
        self, lines: list[str], status: int = 200, *, content_type: str = "text/event-stream", body: str | None = None
    ) -> None:
        self.lines = lines
        self.status = status
        self.content_type = content_type
        self.body = body if body is not None else "\n".join(lines)

    def stream(self, *args, **kwargs):
        self.stream_kwargs = kwargs
        _Ctx.last_url = args[1] if len(args) > 1 else kwargs.get("url")
        return _Ctx(self)

    async def __aenter__(self):
        return self

    async def __aexit__(self, *exc) -> None:
        return None


class _Resp:
    def __init__(self, owner: _FakeHTTP) -> None:
        self.owner = owner
        self.status_code = owner.status
        self.text = owner.body
        self.headers = {"content-type": owner.content_type}

    def json(self) -> dict[str, Any]:
        return {}

    async def aread(self) -> bytes:
        return b""

    async def aiter_lines(self):
        for line in self.owner.lines:
            yield line

    def __aenter__(self):
        return self

    async def __aexit__(self, *exc) -> None:
        return None


class _Ctx:
    last_url: str | None = None

    def __init__(self, owner: _FakeHTTP) -> None:
        self.resp = _Resp(owner)

    async def __aenter__(self):
        return self.resp

    async def __aexit__(self, *exc) -> None:
        return None


def _antigravity_frame(text: str, *, finish: str | None = None, usage: dict | None = None) -> str:
    """One Antigravity SSE event: ``data: {"response": {...}, "traceId": ...}``."""
    cand: dict[str, Any] = {"content": {"role": "model", "parts": [{"text": text}]}}
    if finish:
        cand["finishReason"] = finish
    resp: dict[str, Any] = {"candidates": [cand]}
    if usage:
        resp["usageMetadata"] = usage
    return "data: " + json.dumps({"response": resp, "traceId": "t1", "metadata": {}})


async def test_client_stream_still_accepts_legacy_sse_arrays(monkeypatch):
    """Classic Code Assist shape (``data: [frame, …]``, top-level candidates) keeps working."""
    lines = [
        'data: [{"candidates":{"content":{"parts":[{"text":"a"}]}}}]',
        "",
        'data: [{"candidates":{"content":{"parts":[{"text":"b"}]}}}]',
        "data: [DONE]",
    ]
    monkeypatch.setattr(ca, "_http_client", lambda proxy="": _FakeHTTP(lines))
    c = ca.CodeAssistClient("tok")
    frames = [f async for f in c.stream("streamGenerateContent", {})]
    assert [f["candidates"]["content"]["parts"][0]["text"] for f in frames] == ["a", "b"]


async def test_client_stream_requests_sse_and_unwraps_antigravity_envelope(monkeypatch):
    """Live Antigravity shape (2026-11-29): ``?alt=sse`` + ``{"response": …}`` wrapper.

    Before the fix the URL had no ``alt=sse``, Google answered with a JSON
    array, the parser found no ``data:`` lines and every reply came back
    empty with 0 tokens.
    """
    lines = [
        _antigravity_frame("你好！"),
        _antigravity_frame(
            "", finish="STOP", usage={"promptTokenCount": 35, "candidatesTokenCount": 9, "thoughtsTokenCount": 23}
        ),
        "",
    ]
    fake = _FakeHTTP(lines)
    monkeypatch.setattr(ca, "_http_client", lambda proxy="": fake)
    c = ca.CodeAssistClient("tok")
    frames = [f async for f in c.stream("streamGenerateContent", {})]
    assert _Ctx.last_url.endswith(":streamGenerateContent?alt=sse")
    assert [f["candidates"][0]["content"]["parts"][0]["text"] for f in frames] == ["你好！", ""]
    assert frames[1]["candidates"][0]["finishReason"] == "STOP"
    assert frames[1]["usageMetadata"]["promptTokenCount"] == 35
    # the wrapper is stripped: no stale "response"/"traceId" keys leak through
    assert "response" not in frames[0] and "traceId" not in frames[0]


async def test_client_stream_falls_back_to_json_array_body(monkeypatch):
    """Without SSE negotiation Google returns one pretty-printed JSON array."""
    body = json.dumps(
        [
            {"response": {"candidates": [{"content": {"parts": [{"text": "a"}]}}]}},
            {
                "response": {"candidates": [{"finishReason": "STOP"}]},
                "usageMetadata": {"promptTokenCount": 3, "candidatesTokenCount": 1},
            },
        ],
        indent=2,
    )
    fake = _FakeHTTP([], content_type="application/json; charset=UTF-8", body=body)
    monkeypatch.setattr(ca, "_http_client", lambda proxy="": fake)
    c = ca.CodeAssistClient("tok")
    frames = [f async for f in c.stream("streamGenerateContent", {})]
    assert len(frames) == 2
    assert frames[0]["candidates"][0]["content"]["parts"][0]["text"] == "a"
    assert frames[1]["usageMetadata"]["promptTokenCount"] == 3


async def test_client_stream_surfaces_non_json_body(monkeypatch):
    """A truncated/HTML body must raise, not end the stream silently."""
    fake = _FakeHTTP([], content_type="text/html", body="<html>502 Bad Gateway</html>")
    monkeypatch.setattr(ca, "_http_client", lambda proxy="": fake)
    c = ca.CodeAssistClient("tok")
    with pytest.raises(GeminiAuthError, match="non-JSON stream body"):
        async for _ in c.stream("streamGenerateContent", {}):
            pass


async def test_http_error_unwraps_antigravity_list_body():
    """Antigravity 404s as ``[{"error": {...}}]`` — the bare-name model case."""
    resp = httpx.Response(
        404, json=[{"error": {"code": 404, "message": "Requested entity was not found.", "status": "NOT_FOUND"}}]
    )
    err = ca._http_error("streamGenerateContent", resp)
    assert err.status_code == 404
    assert "Requested entity was not found" in str(err)
    assert "模型不存在" in str(err)


async def test_client_stream_raises_auth_error_on_401(monkeypatch):
    monkeypatch.setattr(ca, "_http_client", lambda proxy="": _FakeHTTP([], status=401))
    c = ca.CodeAssistClient("tok")
    with pytest.raises(GeminiAuthError) as ei:
        async for _ in c.stream("streamGenerateContent", {}):
            pass
    assert ei.value.status_code == 401
    assert "log in again" in str(ei.value)


async def test_http_error_extracts_google_error_message():
    resp = httpx.Response(429, json={"error": {"message": "Quota exceeded", "code": 429}})
    err = ca._http_error("generateContent", resp)
    assert err.status_code == 429
    assert "Quota exceeded" in str(err)


async def test_http_error_adds_subscription_hint_on_permission_denied():
    resp = httpx.Response(403, text="Permission denied on project")
    err = ca._http_error("loadCodeAssist", resp)
    assert "Google AI Pro / Ultra" in str(err)


# ── setup (loadCodeAssist / onboardUser) ─────────────────────────────────


class FakeSetupClient:
    """Records control-plane calls; ``post`` accepts the kwargs the real client passes."""

    def __init__(self, responses: dict[str, dict]) -> None:
        self.responses = responses
        self.calls: list[tuple[str, dict, str]] = []

    async def post(self, method: str, body: dict[str, Any], *, user_agent: str = "", extra_headers=None):
        self.calls.append((method, body, user_agent))
        if method not in self.responses:
            raise AssertionError(f"unexpected call {method}")
        return self.responses[method]


# Real shape returned by the Antigravity "daily" endpoint for a Google AI Pro
# consumer account (captured 2026-11-29).
ANTIGRAVITY_LOAD_PRO = {
    "currentTier": {"id": "free-tier", "name": "Antigravity"},
    "allowedTiers": [
        {"id": "free-tier", "name": "Antigravity", "isDefault": True},
        {"id": "standard-tier", "name": "Antigravity", "userDefinedCloudaicompanionProject": True},
    ],
    "cloudaicompanionProject": "aicode-consumers",
    "gcpManaged": False,
    "paidTier": {"id": "g1-pro-tier", "name": "Google AI Pro"},
}


async def test_setup_user_reads_project_from_load_and_prefers_paid_tier():
    """An onboarded account already names its project; onboardUser is skipped."""
    ca.reset_setup_cache()
    client = FakeSetupClient({"loadCodeAssist": ANTIGRAVITY_LOAD_PRO})
    user = await ca.setup_user(client)
    assert user.project == "aicode-consumers"
    assert user.tier == "g1-pro-tier"
    assert user.tier_name == "Google AI Pro"
    assert [c[0] for c in client.calls] == ["loadCodeAssist"]
    body = client.calls[0][1]
    assert body == {"metadata": {"ideType": "ANTIGRAVITY"}}
    ca.reset_setup_cache()


async def test_setup_user_onboards_when_project_missing_with_antigravity_shape():
    ca.reset_setup_cache()
    load = {**ANTIGRAVITY_LOAD_PRO, "cloudaicompanionProject": None, "paidTier": {}}
    client = FakeSetupClient(
        {
            "loadCodeAssist": load,
            "onboardUser": {"done": True, "response": {"cloudaicompanionProject": {"id": "new-proj"}}},
        }
    )
    user = await ca.setup_user(client)
    assert user.project == "new-proj"
    assert user.tier == "free-tier"
    method, body, ua = client.calls[1]
    assert method == "onboardUser"
    # snake_case body + Node.js UA, exactly like the Hub's control plane
    assert body["tier_id"] == "free-tier"
    assert body["metadata"] == {
        "ide_type": "ANTIGRAVITY",
        "ide_version": ca.ANTIGRAVITY_VERSION,
        "ide_name": "antigravity",
    }
    assert "cloudaicompanionProject" not in body  # consumer tier must not send one
    assert "google-api-nodejs-client" in ua
    ca.reset_setup_cache()


async def test_setup_user_maps_paid_tier_id_for_onboarding():
    """g1-pro-tier is a reporting id; onboardUser only knows free/standard."""
    ca.reset_setup_cache()
    load = {**ANTIGRAVITY_LOAD_PRO, "cloudaicompanionProject": "user-proj"}
    client = FakeSetupClient(
        {
            "loadCodeAssist": load,
            "onboardUser": {"done": True, "response": {}},
        }
    )
    # project present in load → no onboarding at all
    user = await ca.setup_user(client)
    assert user.project == "user-proj"
    assert all(c[0] != "onboardUser" for c in client.calls)
    assert ca._onboard_tier_id("g1-pro-tier") == "standard-tier"
    assert ca._onboard_tier_id("g1-ultra-tier") == "standard-tier"
    assert ca._onboard_tier_id("free-tier") == "free-tier"
    ca.reset_setup_cache()


async def test_setup_user_without_any_project_continues_empty():
    ca.reset_setup_cache()
    client = FakeSetupClient(
        {
            "loadCodeAssist": {"allowedTiers": [{"id": "free-tier", "isDefault": True}]},
            "onboardUser": {"done": True, "response": {"cloudaicompanionProject": {}}},
        }
    )
    user = await ca.setup_user(client)
    assert user.project == ""
    assert user.tier == "free-tier"
    ca.reset_setup_cache()


def test_extract_project_accepts_string_or_object():
    assert ca._extract_project({"cloudaicompanionProject": "p"}) == "p"
    assert ca._extract_project({"cloudaicompanionProject": {"id": "q"}}) == "q"
    assert ca._extract_project({}) == ""


async def test_build_request_omits_empty_project():
    body = build_request("gemini-3.5-flash", [{"role": "user", "content": "x"}], None, project="")
    assert "project" not in body
    body = build_request("gemini-3.5-flash", [{"role": "user", "content": "x"}], None, project="p")
    assert body["project"] == "p"


async def test_fetch_quota_without_project_returns_empty():
    class NeverCalled:
        async def post(self, method, body):  # pragma: no cover - must not be hit
            raise AssertionError("retrieveUserQuota must not be called without a project")

    assert await ca.fetch_quota(NeverCalled(), "") == {
        "buckets": [],
        "groups": [],
        "summary": None,
        "window_reset_time": "",
        "raw": {},
    }


async def test_setup_user_surfaces_unsupported_client_verdict(monkeypatch):
    """Google retired 'Code Assist for individuals' (2026-10): every model then
    fails with 403 SUBSCRIPTION_REQUIRED. The ineligibleTiers verdict must be
    reported verbatim instead of a misleading subscription hint."""
    ca.reset_setup_cache()
    client = FakeSetupClient(
        {
            "loadCodeAssist": {
                "allowedTiers": [{"id": "standard-tier", "isDefault": True}],
                "ineligibleTiers": [
                    {
                        "tierId": "free-tier",
                        "tierName": "Gemini Code Assist for individuals",
                        "reasonCode": "UNSUPPORTED_CLIENT",
                        "reasonMessage": "This client is no longer supported ... migrate to Antigravity",
                    }
                ],
            },
        }
    )
    with pytest.raises(GeminiAuthError) as ei:
        await ca.setup_user(client)
    assert ei.value.status_code == 403
    assert "Antigravity" in str(ei.value)
    ca.reset_setup_cache()


async def test_setup_user_surfaces_validation_required(monkeypatch):
    ca.reset_setup_cache()
    client = FakeSetupClient(
        {
            "loadCodeAssist": {
                "ineligibleTiers": [
                    {
                        "reasonCode": "VALIDATION_REQUIRED",
                        "reasonMessage": "Verify your account",
                        "validationUrl": "https://example.google/verify",
                    }
                ],
            },
        }
    )
    with pytest.raises(GeminiAuthError) as ei:
        await ca.setup_user(client)
    assert "example.google/verify" in str(ei.value)
    ca.reset_setup_cache()


# ── OAuth flow ───────────────────────────────────────────────────────────


def test_start_auth_builds_antigravity_pkce_url(monkeypatch):
    monkeypatch.setattr(oauth, "_pending", {})
    monkeypatch.setattr(oauth, "_loopback_port_free", lambda: True)
    started = oauth.start_auth()
    url = started["auth_url"]
    assert url.startswith(oauth.GEMINI_AUTH_URL)
    assert "code_challenge_method=S256" in url
    # Antigravity's registered loopback redirect (URL-encoded in the query).
    assert "redirect_uri=http%3A%2F%2Flocalhost%3A51121%2Foauth-callback" in url
    assert f"client_id={oauth.ANTIGRAVITY_CLIENT_ID}" in url
    # the aicode scope is what the retired CLI login lacked
    assert "auth%2Faicode" in url
    assert started["loopback"] is True
    assert started["redirect_uri"] == "http://localhost:51121/oauth-callback"
    assert started["state"] in oauth._pending
    assert oauth._pending[started["state"]].code_verifier


def test_start_auth_reports_loopback_unavailable_when_port_busy(monkeypatch):
    monkeypatch.setattr(oauth, "_pending", {})
    monkeypatch.setattr(oauth, "_loopback_port_free", lambda: False)
    assert oauth.start_auth()["loopback"] is False


async def test_exchange_code_rejects_unknown_state():
    with pytest.raises(GeminiAuthError) as ei:
        await oauth.exchange_code("bogus", "abc")
    assert ei.value.status_code == 400


async def test_exchange_code_persists_tokens(monkeypatch, tmp_path):
    monkeypatch.setattr(oauth, "GEMINI_TOKEN_DIR", str(tmp_path))
    monkeypatch.setattr(oauth, "GEMINI_AUTH_FILE", str(tmp_path / "auth.json"))
    monkeypatch.setattr(oauth, "_pending", {})
    started = oauth.start_auth()

    data_sent: dict[str, Any] = {}

    class TokenClient:
        async def post(self, url, data=None, headers=None):
            data_sent["data"] = dict(data)
            return httpx.Response(
                200, json={"access_token": "AT", "refresh_token": "RT", "expires_in": 3600, "scope": "s"}
            )

    monkeypatch.setattr(oauth, "_http_client", lambda proxy="": _AsyncCtx(TokenClient()))
    await oauth.exchange_code(started["state"], " the-code ")
    stored = json.loads((tmp_path / "auth.json").read_text())
    assert stored["access_token"] == "AT"
    assert stored["refresh_token"] == "RT"
    assert stored["expires_at"] > 0
    # the issuing client is recorded so a later refresh never mixes apps
    assert stored["client_id"] == oauth.ANTIGRAVITY_CLIENT_ID
    assert started["state"] not in oauth._pending
    sent = data_sent["data"]
    assert sent["client_id"] == oauth.ANTIGRAVITY_CLIENT_ID
    assert sent["redirect_uri"] == oauth.ANTIGRAVITY_REDIRECT_URI


async def test_get_access_token_refreshes_when_expired(monkeypatch, tmp_path):
    monkeypatch.setattr(oauth, "GEMINI_TOKEN_DIR", str(tmp_path))
    monkeypatch.setattr(oauth, "GEMINI_AUTH_FILE", str(tmp_path / "auth.json"))
    oauth._write_auth(
        {"access_token": "OLD", "refresh_token": "RT", "expires_at": 1, "client_id": oauth.ANTIGRAVITY_CLIENT_ID}
    )

    class RefreshClient:
        async def post(self, url, data=None, headers=None):
            assert data["grant_type"] == "refresh_token"
            return httpx.Response(200, json={"access_token": "NEW", "expires_in": 3600})

    monkeypatch.setattr(oauth, "_http_client", lambda proxy="": _AsyncCtx(RefreshClient()))
    token = await oauth.get_access_token()
    assert token == "NEW"
    # refresh_token is kept because Google omits it on refresh responses
    assert json.loads((tmp_path / "auth.json").read_text())["refresh_token"] == "RT"


async def test_get_access_token_requires_login(monkeypatch, tmp_path):
    monkeypatch.setattr(oauth, "GEMINI_AUTH_FILE", str(tmp_path / "missing.json"))
    with pytest.raises(GeminiAuthError) as ei:
        await oauth.get_access_token()
    assert ei.value.status_code == 401
    assert "Login with Google" in str(ei.value)


async def test_refresh_failure_surfaces_relogin_hint(monkeypatch, tmp_path):
    monkeypatch.setattr(oauth, "GEMINI_TOKEN_DIR", str(tmp_path))
    monkeypatch.setattr(oauth, "GEMINI_AUTH_FILE", str(tmp_path / "auth.json"))
    oauth._write_auth(
        {"access_token": "OLD", "refresh_token": "RT", "expires_at": 1, "client_id": oauth.ANTIGRAVITY_CLIENT_ID}
    )

    class FailClient:
        async def post(self, url, data=None, headers=None):
            return httpx.Response(
                400, json={"error": "invalid_grant", "error_description": "Token has been expired or revoked."}
            )

    monkeypatch.setattr(oauth, "_http_client", lambda proxy="": _AsyncCtx(FailClient()))
    with pytest.raises(GeminiAuthError) as ei:
        await oauth.get_access_token()
    assert ei.value.status_code == 401
    assert "log in to Google again" in str(ei.value)


@dataclass
class _AsyncCtx:
    inner: Any

    async def __aenter__(self):
        return self.inner

    async def __aexit__(self, *exc) -> None:
        return None


# ── litellm error mapping ────────────────────────────────────────────────


@pytest.mark.parametrize(
    ("status", "expected"),
    [
        (429, "RateLimitError"),
        (401, "AuthenticationError"),
        (403, "PermissionDeniedError"),
        (404, "NotFoundError"),
        (500, "ServiceUnavailableError"),
        (400, "BadRequestError"),
        (None, "APIConnectionError"),
    ],
)
def test_to_litellm_error_maps_status_codes(status, expected):
    err = to_litellm_error(GeminiAuthError("boom", status_code=status))
    assert type(err).__name__ == expected
    # loop.py's retry chain is driven by ``litellm.exceptions.*`` isinstance
    # checks, so the mapped type must come from that module namespace.
    import litellm

    assert getattr(litellm.exceptions, expected) is type(err)


def test_to_litellm_error_maps_timeout_exception():
    import litellm

    cause = httpx.ReadTimeout("slow")
    err = to_litellm_error(GeminiAuthError("net", status_code=None), cause=cause)
    assert isinstance(err, litellm.exceptions.Timeout)


def test_rate_limit_error_is_classified_by_loop():
    from crabagent.core.agent.loop import _classify_rate_limit_error

    # A plain 429 without quota wording → retryable rate limit.
    err = to_litellm_error(
        GeminiAuthError("Code Assist failed (429): Resource exhausted, too many requests", status_code=429)
    )
    info = _classify_rate_limit_error(err)
    assert info["code"] == "rate_limited"
    assert info["retryable"] is True


def test_quota_error_is_classified_as_exhausted():
    from crabagent.core.agent.loop import _classify_rate_limit_error

    # Gemini's quota message wording contains "quota" → not retryable.
    err = to_litellm_error(
        GeminiAuthError("Code Assist failed (429): Quota exceeded for gemini-3.1-pro-preview", status_code=429)
    )
    info = _classify_rate_limit_error(err)
    assert info["code"] == "quota_exhausted"
    assert info["retryable"] is False


def test_models_list_contains_defaults():
    assert GEMINI_SUBSCRIPTION_MODELS[0] == "gemini-4-neon"
    assert "gemini-3.8-flash" in GEMINI_SUBSCRIPTION_MODELS
    assert "gemini-3.1-flash-image" not in GEMINI_SUBSCRIPTION_MODELS  # image model, not chat
    assert not any("orchestrator" in m or "worker" in m for m in GEMINI_SUBSCRIPTION_MODELS)


# ── login precondition → user-facing AGENT_ERROR ─────────────────────────


def test_subscription_login_error_for_gemini(monkeypatch, tmp_path):
    from crabagent.core.agent.loop import _subscription_login_error

    monkeypatch.setattr(oauth, "GEMINI_AUTH_FILE", str(tmp_path / "missing.json"))
    msg = _subscription_login_error(_provider())
    assert msg is not None and "Login with Google" in msg


def test_subscription_login_error_is_none_when_logged_in(monkeypatch, tmp_path):
    from crabagent.core.agent.loop import _subscription_login_error

    monkeypatch.setattr(oauth, "GEMINI_AUTH_FILE", str(tmp_path / "auth.json"))
    oauth._write_auth(
        {"access_token": "A", "refresh_token": "R", "expires_at": 9999999999, "client_id": oauth.ANTIGRAVITY_CLIENT_ID}
    )
    assert _subscription_login_error(_provider()) is None


def test_stale_cli_token_counts_as_logged_out(monkeypatch, tmp_path):
    """A refresh token minted by the retired Gemini CLI app lacks the aicode
    scope; it must be treated as logged out so the UI asks for a fresh login
    instead of failing later with a confusing 403."""
    from crabagent.core.agent.loop import _subscription_login_error

    monkeypatch.setattr(oauth, "GEMINI_AUTH_FILE", str(tmp_path / "auth.json"))
    oauth._write_auth({"access_token": "A", "refresh_token": "R", "expires_at": 9999999999})  # no client_id
    assert oauth.is_logged_in() is False
    assert _subscription_login_error(_provider()) is not None


async def test_loopback_handler_captures_google_redirect(monkeypatch):
    """Simulate Google redirecting to localhost:51121/oauth-callback?code=…"""
    import asyncio

    monkeypatch.setattr(oauth, "_pending", {})
    monkeypatch.setattr(oauth, "_listeners", {})
    started = oauth.start_auth()
    state = started["state"]
    waiter = asyncio.create_task(oauth.wait_for_loopback_code(state, timeout=5))
    await asyncio.sleep(0.3)  # let the server bind
    try:
        reader, writer = await asyncio.open_connection("127.0.0.1", oauth.ANTIGRAVITY_CALLBACK_PORT)
        writer.write(f"GET /oauth-callback?code=XYZ%2F123&state={state} HTTP/1.1\r\nHost: localhost\r\n\r\n".encode())
        await writer.drain()
        response = await asyncio.wait_for(reader.read(4096), timeout=5)
        writer.close()
        assert b"200 OK" in response
        code = await asyncio.wait_for(waiter, timeout=5)
        assert code == "XYZ/123"
        assert oauth._pending[state].code == "XYZ/123"
    finally:
        if not waiter.done():
            waiter.cancel()
        oauth._close_listener(state)


async def test_loopback_reports_port_busy(monkeypatch):
    import asyncio

    monkeypatch.setattr(oauth, "_pending", {})
    monkeypatch.setattr(oauth, "_listeners", {})
    started = oauth.start_auth()
    blocker = await asyncio.start_server(lambda r, w: None, "127.0.0.1", oauth.ANTIGRAVITY_CALLBACK_PORT)
    try:
        with pytest.raises(GeminiAuthError) as ei:
            await oauth.wait_for_loopback_code(started["state"], timeout=2)
        assert ei.value.status_code == 409
        assert "Paste the authorization code" in str(ei.value)
    finally:
        blocker.close()


def test_subscription_login_error_ignores_api_key_providers():
    from crabagent.core.agent.loop import _subscription_login_error

    plain = ProviderInfo("x", "x", "openai", "sk", "", False, True, {})
    assert _subscription_login_error(plain) is None


# ── quota grouping (model-family pools) ──────────────────────────────────


def _bucket(model: str, frac: float, reset: str = "2026-11-29T13:57:28Z") -> dict[str, Any]:
    return {
        "model_id": model,
        "token_type": "WTUS",
        "remaining_fraction": frac,
        "remaining_amount": "",
        "reset_time": reset,
    }


def test_group_quota_buckets_folds_into_two_shared_pools():
    """Live Pro account (2026-11-29): all 32 Gemini buckets share one fraction
    and resetTime; the 7 third-party buckets share another. Two rows, not six."""
    buckets = [
        _bucket("gemini-4-neon-low", 0.987701, "2026-11-29T14:37:01Z"),
        _bucket("gemini-4-neon-high", 0.987701, "2026-11-29T14:37:01Z"),
        _bucket("gemini-4-hydrogen-xhigh", 0.987701, "2026-11-29T14:37:01Z"),
        _bucket("gemini-3.8-flash-high", 0.987701, "2026-11-29T14:37:01Z"),
        _bucket("gemini-3.1-flash-lite", 0.987701, "2026-11-29T14:37:01Z"),
        _bucket("gemini-2.5-flash", 0.987701, "2026-11-29T14:37:01Z"),
        _bucket("gemini-pro-orchestrator", 0.987701, "2026-11-29T14:37:01Z"),
        _bucket("gemini-flash-worker-agy", 0.987701, "2026-11-29T14:37:01Z"),
        _bucket("claude-opus-5-5-high", 1.0, "2026-11-29T15:50:48Z"),
        _bucket("claude-sonnet-5-5-medium", 1.0, "2026-11-29T15:50:48Z"),
        _bucket("gpt-oss-120b-medium", 1.0, "2026-11-29T15:50:48Z"),
        _bucket("tab_flash_lite_preview", 1.0, ""),  # hidden preview, no reset
        _bucket("tab_jump_flash_lite_preview", 1.0, ""),
    ]
    groups, window = ca.group_quota_buckets(buckets)
    assert [g["id"] for g in groups] == ["gemini", "third-party"]
    gemini, third = groups
    assert gemini["remaining_fraction"] == 0.987701
    assert gemini["model_count"] == 8
    assert gemini["reset_time"] == "2026-11-29T14:37:01Z"
    assert "orchestrator" in " ".join(gemini["models"])
    assert third["remaining_fraction"] == 1.0
    assert third["model_count"] == 3
    assert third["reset_time"] == "2026-11-29T15:50:48Z"
    # the five-hour label tracks the Gemini pool, not the later third-party reset
    assert window == "2026-11-29T14:37:01Z"
    # a single window per pool → no "窗口 …" suffix in the name
    assert "窗口" not in gemini["name"] and "窗口" not in third["name"]


def test_group_quota_buckets_splits_pool_when_reset_times_differ():
    """If Google ever hands one pool several windows, show them separately."""
    buckets = [
        _bucket("gemini-4-neon-high", 1.0, "2026-11-29T18:00:00Z"),
        _bucket("gemini-3.8-flash-low", 0.5, "2026-11-29T15:00:00Z"),
    ]
    groups, window = ca.group_quota_buckets(buckets)
    assert len(groups) == 2 and all(g["id"] == "gemini" for g in groups)
    # chronological
    assert [g["reset_time"] for g in groups] == ["2026-11-29T15:00:00Z", "2026-11-29T18:00:00Z"]
    assert all("窗口" in g["name"] for g in groups)
    assert groups[0]["remaining_fraction"] == 0.5
    assert window == "2026-11-29T15:00:00Z"


def test_group_quota_buckets_keeps_unknown_families_as_own_rows():
    buckets = [
        _bucket("gemini-4-neon-high", 1.0, "2026-11-29T18:00:00Z"),
        _bucket("some-future-model-x", 0.4, "2026-11-29T12:00:00Z"),
    ]
    groups, window = ca.group_quota_buckets(buckets)
    by_id = {g["id"]: g for g in groups}
    assert set(by_id) == {"gemini", "some"}
    assert by_id["some"]["name"] == "some（其他）" and by_id["some"]["remaining_fraction"] == 0.4
    # unknown families do not drive the Gemini window label
    assert window == "2026-11-29T18:00:00Z"


def test_group_quota_buckets_handles_empty_and_none_fractions():
    assert ca.group_quota_buckets([]) == ([], "")
    groups, window = ca.group_quota_buckets([{**_bucket("gemini-4-neon-high", 1.0), "remaining_fraction": None}])
    assert groups[0]["remaining_fraction"] is None and window == "2026-11-29T13:57:28Z"


async def test_fetch_quota_exposes_groups_and_window():
    class QuotaClient:
        async def post(self, method, body, **kw):
            return {
                "buckets": [
                    {
                        "modelId": "gemini-4-neon-high",
                        "tokenType": "WTUS",
                        "remainingFraction": 0.5,
                        "resetTime": "2026-11-29T18:00:00Z",
                    },
                    {
                        "modelId": "claude-opus-5-5-high",
                        "tokenType": "WTUS",
                        "remainingFraction": 1.0,
                        "resetTime": "2026-11-29T18:00:00Z",
                    },
                ]
            }

    q = await ca.fetch_quota(QuotaClient(), "aicode-consumers")
    assert len(q["buckets"]) == 2
    assert {g["id"] for g in q["groups"]} == {"gemini", "third-party"}
    assert q["window_reset_time"] == "2026-11-29T18:00:00Z"


# ── thoughtSignature round-trip (Gemini 4 / Antigravity) ─────────────────


def _tool_turn_messages(call_id: str) -> list[dict]:
    return [
        {"role": "user", "content": "北京天气"},
        {
            "role": "assistant",
            "content": "",
            "tool_calls": [
                {
                    "id": call_id,
                    "type": "function",
                    "function": {"name": "get_weather", "arguments": '{"city": "北京"}'},
                }
            ],
        },
        {"role": "tool", "tool_call_id": call_id, "name": "get_weather", "content": "晴"},
    ]


async def test_tool_call_part_echoes_real_thought_signature():
    """Gemini 4 rejects a replayed functionCall without its thoughtSignature (400).

    ``_consume`` records the signature under the call id it minted; the next
    ``build_request`` must put it back on the *part* (not inside functionCall —
    that is rejected as an unknown field).
    """
    converter._thought_signatures.clear()

    class Client:
        async def stream(self, method, body):
            yield {
                "candidates": [
                    {
                        "content": {
                            "parts": [
                                {
                                    "functionCall": {"name": "get_weather", "args": {"city": "北京"}},
                                    "thoughtSignature": "REAL_SIG",
                                }
                            ]
                        },
                        "finishReason": "STOP",
                    }
                ]
            }

    chunks = await _collect(converter._consume(Client(), {}, "m"))
    minted = next(
        tc for c in chunks if c.choices and c.choices[0].delta.tool_calls for tc in c.choices[0].delta.tool_calls
    )
    req = build_request("gemini-4-neon", _tool_turn_messages(minted.id), None)["request"]
    model_parts = next(c["parts"] for c in req["contents"] if c["role"] == "model")
    assert model_parts[0]["functionCall"]["name"] == "get_weather"
    assert model_parts[0]["thoughtSignature"] == "REAL_SIG"
    assert "thoughtSignature" not in model_parts[0]["functionCall"]
    # signature survives a replay (compression / retry) — not consumed on read
    req2 = build_request("gemini-4-neon", _tool_turn_messages(minted.id), None)["request"]
    assert req2["contents"][1]["parts"][0]["thoughtSignature"] == "REAL_SIG"


def test_tool_call_part_falls_back_to_skip_validator_when_signature_unknown():
    """History from DB / another provider has no cached signature: use Google's escape hatch."""
    converter._thought_signatures.clear()
    req = build_request("gemini-4-neon", _tool_turn_messages("call_not_in_cache"), None)["request"]
    part = next(c["parts"][0] for c in req["contents"] if c["role"] == "model")
    assert part["thoughtSignature"] == "skip_thought_signature_validator"


# ── retrieveUserQuotaSummary (weekly + 5h, the official UI view) ─────────


_LIVE_SUMMARY = {
    "groups": [
        {
            "buckets": [
                {
                    "bucketId": "gemini-weekly",
                    "displayName": "Weekly Limit Remaining",
                    "window": "weekly",
                    "resetTime": "2026-12-06T09:37:01Z",
                    "remainingFraction": 0.997171,
                    "description": "You have used some of your weekly limit, ...",
                },
                {
                    "bucketId": "gemini-5h",
                    "displayName": "Five Hour Limit Remaining",
                    "window": "5h",
                    "resetTime": "2026-11-29T14:37:01Z",
                    "remainingFraction": 0.98868394,
                },
            ],
            "displayName": "Gemini Models",
            "description": "Models within this group: Gemini 4 Neon, ...",
        },
        {
            "buckets": [
                # untouched window: no resetTime, no remainingFraction → full
                {"bucketId": "3p-weekly", "displayName": "Weekly Limit Remaining", "window": "weekly"},
                {
                    "bucketId": "3p-5h",
                    "displayName": "Five Hour Limit Remaining",
                    "window": "5h",
                    "remainingFraction": 1,
                },
            ],
            "displayName": "Claude and GPT models",
            "description": "Models within this group: Claude Opus 5.5, ...",
        },
    ],
    "description": "Within each group, models share a weekly limit and a 5-hour limit.",
}


def test_parse_quota_summary_normalises_groups_and_windows():
    s = ca.parse_quota_summary(_LIVE_SUMMARY)
    assert s is not None and s["description"].startswith("Within each group")
    assert [g["id"] for g in s["groups"]] == ["gemini", "third-party"]
    gemini = s["groups"][0]
    assert [b["window"] for b in gemini["buckets"]] == ["weekly", "5h"]
    assert gemini["buckets"][0]["remaining_fraction"] == 0.997171
    assert gemini["buckets"][0]["reset_time"] == "2026-12-06T09:37:01Z"
    third = s["groups"][1]
    # proto3 omits remainingFraction for 0 only when a reset exists; without a
    # reset the window is untouched → treated as full (1.0)
    assert third["buckets"][0]["remaining_fraction"] == 1.0 and third["buckets"][0]["reset_time"] == ""
    assert third["buckets"][1]["remaining_fraction"] == 1.0


def test_parse_quota_summary_treats_missing_fraction_with_reset_as_exhausted():
    resp = {
        "groups": [
            {
                "displayName": "Gemini Models",
                "buckets": [{"bucketId": "gemini-5h", "window": "5h", "resetTime": "2026-11-29T14:37:01Z"}],
            }
        ]
    }
    s = ca.parse_quota_summary(resp)
    assert s["groups"][0]["buckets"][0]["remaining_fraction"] == 0.0


def test_parse_quota_summary_rejects_empty_or_malformed():
    assert ca.parse_quota_summary({}) is None
    assert ca.parse_quota_summary({"groups": []}) is None
    assert ca.parse_quota_summary({"groups": ["nope", {"displayName": "x", "buckets": []}]}) is None


def test_summary_as_groups_projects_one_row_per_window_in_order():
    rows = ca._summary_as_groups(ca.parse_quota_summary(_LIVE_SUMMARY))
    assert [(r["id"], r["window"]) for r in rows] == [
        ("gemini-weekly", "weekly"),
        ("gemini-5h", "5h"),
        ("third-party-weekly", "weekly"),
        ("third-party-5h", "5h"),
    ]
    assert rows[0]["name"] == "Gemini Models · 每周上限"
    assert rows[1]["name"] == "Gemini Models · 5 小时窗口"
    assert rows[0]["remaining_fraction"] == 0.997171
    assert rows[0]["reset_time"] == "2026-12-06T09:37:01Z"
    assert rows[2]["remaining_fraction"] == 1.0 and rows[2]["reset_time"] == ""
    assert all("description" in r for r in rows)


class _QuotaClient:
    """Answers both quota RPCs; ``summary_status`` simulates backend support."""

    def __init__(self, *, summary: dict | None, summary_error: Exception | None = None) -> None:
        self.summary = summary
        self.summary_error = summary_error
        self.calls: list[str] = []

    async def post(self, method: str, body: dict[str, Any]):
        self.calls.append(method)
        if method == "retrieveUserQuota":
            return {
                "buckets": [
                    {
                        "modelId": "gemini-4-neon-high",
                        "tokenType": "WTUS",
                        "remainingFraction": 0.98868394,
                        "resetTime": "2026-11-29T14:37:01Z",
                    },
                    {
                        "modelId": "claude-opus-5-5-high",
                        "tokenType": "WTUS",
                        "remainingFraction": 1,
                        "resetTime": "2026-11-29T15:50:48Z",
                    },
                ]
            }
        if method == "retrieveUserQuotaSummary":
            if self.summary_error:
                raise self.summary_error
            return self.summary
        raise AssertionError(f"unexpected RPC {method}")


async def test_fetch_quota_prefers_official_summary():
    c = _QuotaClient(summary=_LIVE_SUMMARY)
    q = await ca.fetch_quota(c, "p")
    assert c.calls == ["retrieveUserQuota", "retrieveUserQuotaSummary"]
    assert q["summary"] is not None and len(q["summary"]["groups"]) == 2
    # rows come from the summary (weekly + 5h), not the folded 5h pools
    assert [g["id"] for g in q["groups"]] == ["gemini-weekly", "gemini-5h", "third-party-weekly", "third-party-5h"]
    # fine-grained buckets are still exposed for the expandable list
    assert len(q["buckets"]) == 2
    # window label tracks the earliest 5h reset from the summary
    assert q["window_reset_time"] == "2026-11-29T14:37:01Z"


async def test_fetch_quota_falls_back_when_summary_rpc_missing():
    err = GeminiAuthError("Code Assist retrieveUserQuotaSummary failed (404): Not found", status_code=404)
    c = _QuotaClient(summary=None, summary_error=err)
    q = await ca.fetch_quota(c, "p")
    assert q["summary"] is None
    assert [g["id"] for g in q["groups"]] == ["gemini", "third-party"]
    assert q["window_reset_time"] == "2026-11-29T14:37:01Z"


async def test_fetch_quota_ignores_empty_summary():
    c = _QuotaClient(summary={"groups": []})
    q = await ca.fetch_quota(c, "p")
    assert q["summary"] is None
    assert [g["id"] for g in q["groups"]] == ["gemini", "third-party"]
