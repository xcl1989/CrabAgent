"""Translate between OpenAI chat format and Gemini ``generateContent`` format.

The Gemini subscription backend speaks the Vertex/Gemini native wire format
(``contents`` / ``systemInstruction`` / ``tools[].functionDeclarations``) and
streams SSE frames of ``GenerateContentResponse``. ``loop.py`` on the other
hand consumes litellm-style ``ModelResponse`` chunks. This module provides:

* :func:`build_request` — OpenAI messages + tools → Code Assist request body
* :func:`stream_chat` — async iterator producing litellm-like chunks

Tool calls in Gemini arrive *complete* in a single chunk (no argument
deltas like OpenAI), so each call is emitted as one delta with the full JSON
arguments and the ``ToolCallStream`` assembler in ``tool_call_stream.py``
puts them together unchanged.

On top of the bare ``generateContent`` body, ``build_request`` wraps the
request in the **Antigravity agent envelope** (``userAgent`` / ``requestType``
/ ``requestId`` / ``request.sessionId`` / ``request.labels``) that the Hub
sends and Google's consumer endpoint expects — see CLIProxyAPI
``helps.ApplyAntigravityAgentEnvelope``.

Reasoning (``thought`` parts on Gemini 3) is surfaced as
``delta.reasoning_content`` so the existing THINKING_DELTA UI path works.
"""

from __future__ import annotations

import asyncio
import json
import logging
import random
import re
import time
import uuid
from collections.abc import AsyncIterator
from dataclasses import dataclass, field
from typing import Any

import httpx

from crabagent.core.gemini_subscription.client import (
    CODE_ASSIST_ENDPOINT,
    CodeAssistClient,
    UserData,
    ensure_ready,
    resolve_model_id,
)
from crabagent.core.gemini_subscription.oauth import GeminiAuthError

logger = logging.getLogger(__name__)

# Names the Gemini API refuses for tools; sanitize to something it accepts.
_IDENT_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_.:-]{0,63}$")


# ── Chunk shapes consumed by loop.py ─────────────────────────────────────


@dataclass
class _Function:
    name: str | None = None
    arguments: str | None = None


@dataclass
class _ToolCall:
    id: str
    index: int
    type: str = "function"
    function: _Function = field(default_factory=_Function)


@dataclass
class _Delta:
    content: str | None = None
    reasoning_content: str | None = None
    tool_calls: list[_ToolCall] | None = None


@dataclass
class _Choice:
    index: int
    delta: _Delta
    finish_reason: str | None = None


@dataclass
class _TokenDetails:
    reasoning_tokens: int = 0
    cached_tokens: int = 0


@dataclass
class _Usage:
    """Mirrors the litellm ``Usage`` attributes the agent loop reads."""

    prompt_tokens: int = 0
    completion_tokens: int = 0
    total_tokens: int = 0
    reasoning_tokens: int = 0
    cached_tokens: int = 0

    def __post_init__(self) -> None:
        self.completion_tokens_details = _TokenDetails(reasoning_tokens=self.reasoning_tokens)
        self.prompt_tokens_details = _TokenDetails(cached_tokens=self.cached_tokens)


@dataclass
class Chunk:
    """Minimal litellm ``ModelResponse`` stand-in (attribute access only)."""

    choices: list[_Choice]
    usage: _Usage | None = None
    model: str = ""


# ── Request construction ─────────────────────────────────────────────────


def _part(text: str) -> dict[str, Any]:
    return {"text": text}


def _inline_image(url: str) -> dict[str, Any] | None:
    """Convert a ``data:image/...;base64,...`` URL into an ``inlineData`` part."""
    match = re.match(r"^data:([\w.+-]+/[\w.+-]+);base64,(.+)$", url, re.S)
    if not match:
        return None
    return {"inlineData": {"mimeType": match.group(1), "data": match.group(2)}}


def _content_to_parts(content: Any, vision: bool = True) -> list[dict[str, Any]]:
    if content is None:
        return []
    if isinstance(content, str):
        return [_part(content)] if content else []
    parts: list[dict[str, Any]] = []
    for block in content if isinstance(content, list) else [content]:
        if isinstance(block, str):
            parts.append(_part(block))
            continue
        if not isinstance(block, dict):
            continue
        kind = block.get("type")
        if kind == "text":
            parts.append(_part(str(block.get("text", ""))))
        elif kind == "image_url":
            url = block.get("image_url", {})
            url = url.get("url", "") if isinstance(url, dict) else str(url)
            inline = _inline_image(url) if vision else None
            if inline:
                parts.append(inline)
            elif url.startswith("http://") or url.startswith("https://"):
                # Gemini supports fileData for GCS URLs only; pass HTTP URLs as
                # text so the model at least knows an attachment existed.
                parts.append(_part(f"[Attached image: {url}]"))
            elif url:
                parts.append(_part("[Attached image could not be decoded]"))
    return parts


def _tool_call_parts(tool_calls: list[dict]) -> list[dict[str, Any]]:
    parts: list[dict[str, Any]] = []
    for tc in tool_calls or []:
        fn = tc.get("function") or {}
        name = fn.get("name") or ""
        raw = fn.get("arguments") or "{}"
        try:
            args = json.loads(raw) if isinstance(raw, str) else dict(raw)
        except json.JSONDecodeError:
            args = {"_raw": raw}
        call: dict[str, Any] = {"name": name, "args": args if isinstance(args, dict) else {"value": args}}
        # Gemini 4 / Antigravity require the ``thoughtSignature`` that accompanied
        # the original functionCall to be echoed back on the next turn; omitting
        # it is a hard 400 ("Function call is missing a thought_signature").
        # The field lives on the *part*, next to ``functionCall`` — putting it
        # inside ``functionCall`` is rejected as an unknown field. Tool-call dicts
        # in the message list only carry id/name/arguments, so the real signature
        # is looked up by the call id recorded when the call was parsed; when it
        # cannot be found (history replayed from DB after a restart, ids rewritten
        # by compression, calls first made through another provider…) fall back
        # to Google's documented escape hatch instead of failing the whole turn.
        part: dict[str, Any] = {"functionCall": call}
        part["thoughtSignature"] = _get_thought_signature(tc.get("id")) or _SKIP_SIGNATURE
        parts.append(part)
    return parts


# Google's documented bypass when a real signature is unavailable. It trades
# some reasoning continuity for not failing; see "Thought signatures" docs.
_SKIP_SIGNATURE = "skip_thought_signature_validator"
# ``tool_call_id`` → ``thoughtSignature`` from the frame that produced the call.
# Not consumed on read: context compression / retries may replay the same
# assistant turn more than once. Bounded like ``_envelopes``.
_THOUGHT_SIGNATURES_MAX = 2048
_thought_signatures: dict[str, str] = {}


def _remember_thought_signature(call_id: str | None, signature: str | None) -> None:
    if not call_id or not signature:
        return
    if len(_thought_signatures) >= _THOUGHT_SIGNATURES_MAX:
        _thought_signatures.clear()
    _thought_signatures[call_id] = signature


def _get_thought_signature(call_id: str | None) -> str | None:
    if not call_id:
        return None
    return _thought_signatures.get(call_id)


def build_request(
    model: str,
    messages: list[dict],
    tools: list[dict] | None = None,
    *,
    project: str | None = None,
    session_id: str | None = None,
    max_tokens: int | None = None,
    reasoning_effort: str | None = None,
    temperature: float | None = None,
) -> dict[str, Any]:
    """Build the Code Assist ``generateContent`` request body.

    ``reasoning_effort`` is folded into the model id (``gemini-4-neon`` +
    ``high`` → ``gemini-4-neon-high``) because Antigravity bills each thinking
    level as its own model; models without levels ignore it. OpenAI's flat
    message list is folded into Gemini's turn structure: consecutive ``tool``
    messages are merged into the ``user`` turn that answers the preceding
    ``functionCall`` parts, because Gemini requires every ``functionCall`` to
    be followed immediately by its ``functionResponse`` parts (one per call)
    in the *next* content.
    """
    model = resolve_model_id(model, reasoning_effort)
    system_text = "\n\n".join(
        m["content"]
        for m in messages
        if m.get("role") == "system" and isinstance(m.get("content"), str) and m["content"]
    )
    contents: list[dict[str, Any]] = []
    pending_tool_calls: list[dict] = []
    pending_tool_ids: set[str] = set()

    def push(role: str, parts: list[dict[str, Any]]) -> None:
        if not parts:
            return
        # Gemini only knows "user" and "model"; merge same-role neighbours.
        if contents and contents[-1]["role"] == role:
            contents[-1]["parts"].extend(parts)
        else:
            contents.append({"role": role, "parts": parts})

    for msg in messages:
        role = msg.get("role")
        if role == "system":
            continue
        if role == "assistant":
            # A tool-call turn: emit text first (if any), then the calls.
            text_parts = _content_to_parts(msg.get("content"), vision=False)
            call_parts = _tool_call_parts(msg.get("tool_calls") or [])
            if text_parts or call_parts:
                push("model", [*text_parts, *call_parts])
            if call_parts:
                pending_tool_calls = list(msg.get("tool_calls") or [])
                pending_tool_ids = {tc.get("id") for tc in pending_tool_calls if tc.get("id")}
            continue
        if role == "tool":
            tool_call_id = msg.get("tool_call_id")
            call = next((tc for tc in pending_tool_calls if tc.get("id") == tool_call_id), None)
            name = (call or {}).get("function", {}).get("name") or msg.get("name") or "tool"
            payload = msg.get("content")
            if isinstance(payload, list):
                payload = "".join(b.get("text", "") if isinstance(b, dict) else str(b) for b in payload)
            if not isinstance(payload, str):
                payload = json.dumps(payload, ensure_ascii=False)
            try:
                response: Any = json.loads(payload) if payload.strip().startswith(("{", "[")) else payload
            except json.JSONDecodeError:
                response = payload
            part = {"functionResponse": {"name": name, "response": {"result": response}}}
            push("user", [part])
            if tool_call_id in pending_tool_ids:
                pending_tool_ids.discard(tool_call_id)
            continue
        # user / anything else → user turn
        push("user", _content_to_parts(msg.get("content")))

    # Gemini rejects a history that ends with unanswered functionCalls; drop
    # the dangling model turn so the request stays valid.
    if pending_tool_ids and contents and contents[-1]["role"] == "model":
        contents.pop()

    generation_config: dict[str, Any] = {}
    if max_tokens:
        generation_config["maxOutputTokens"] = max_tokens
    if temperature is not None:
        generation_config["temperature"] = temperature
    # No thinkingConfig here: on Antigravity the thinking level lives in the
    # model id (resolve_model_id above); sending both would double-apply it.

    request: dict[str, Any] = {"contents": contents}
    if system_text:
        request["systemInstruction"] = {"parts": [_part(system_text)]}
    if generation_config:
        request["generationConfig"] = generation_config
    if tools:
        request["tools"] = [{"functionDeclarations": [_declaration(t) for t in tools]}]
        request["toolConfig"] = {"functionCallingConfig": {"mode": "AUTO"}}

    # ── Antigravity agent envelope (CLIProxyAPI helps.ApplyAntigravityAgentEnvelope) ──
    # The Hub tags every request with a per-conversation cascade/trajectory and a
    # monotonically increasing step so the backend can correlate multi-turn
    # agent sessions. All three ids are stable for one conversation.
    envelope = _envelope_for(session_id)
    turns, results = _agent_progress(contents)
    last_step = turns + results
    request["sessionId"] = envelope["session_id"]
    request["labels"] = {
        "cascade_id": envelope["cascade"],
        "root_cascade_id": envelope["cascade"],
        "trajectory_id": envelope["trajectory"],
        "request_id": f"{envelope['trajectory']}-{turns}",
        "last_step_index": str(last_step),
        "used_claude": "false",
        "used_claude_conservative": "false",
        "used_non_gemini_model": "false",
    }

    body: dict[str, Any] = {
        "model": model,
        "userAgent": "antigravity",
        "requestType": "agent",
        "requestId": f"agent/{envelope['cascade']}/{int(time.time() * 1000)}/{envelope['trajectory']}/{last_step + 1}",
        "request": request,
    }
    # ``project`` is optional on the wire; Google-managed accounts onboard
    # without one and sending "" is not the same as omitting it.
    if project:
        body["project"] = project
    return body


_ENVELOPE_MAX = 512
_envelopes: dict[str, dict[str, str]] = {}


def _new_envelope() -> dict[str, str]:
    return {
        "cascade": str(uuid.uuid4()),
        "trajectory": str(uuid.uuid4()),
        # ``request.sessionId`` is a numeric string in the Hub's wire format.
        "session_id": str(random.randint(10**9, 10**10 - 1)),
    }


def _envelope_for(session_id: str | None) -> dict[str, str]:
    """Stable envelope ids per conversation; a fresh one for anonymous calls."""
    if not session_id:
        return _new_envelope()
    envelope = _envelopes.get(session_id)
    if envelope is None:
        if len(_envelopes) >= _ENVELOPE_MAX:
            _envelopes.clear()
        envelope = _new_envelope()
        _envelopes[session_id] = envelope
    return envelope


def _agent_progress(contents: list[dict[str, Any]]) -> tuple[int, int]:
    """Count model turns and tool results the way the Hub's ``antigravityAgentProgress`` does."""
    turns = results = 0
    for content in contents:
        is_model = content.get("role") == "model"
        generated = False
        for part in content.get("parts") or []:
            if "functionCall" in part:
                results += 1
            elif is_model:
                generated = True
        if generated:
            turns += 1
    return turns, results


def _declaration(tool: dict) -> dict[str, Any]:
    fn = tool.get("function") if tool.get("type") == "function" else tool
    fn = fn or {}
    name = fn.get("name") or "tool"
    if not _IDENT_RE.match(name):
        safe = re.sub(r"[^A-Za-z0-9_.:-]", "_", name)[:64] or "tool"
        logger.warning("Sanitizing tool name %r → %r for Gemini", name, safe)
        name = safe
    schema = fn.get("parameters") or {"type": "object", "properties": {}}
    # Gemini's Schema subset has no $ref/$defs/allOf support and rejects
    # unknown keywords such as `additionalProperties`/`default` in some
    # versions; strip the ones that are known to break requests.
    schema = _clean_schema(schema)
    declaration: dict[str, Any] = {"name": name, "description": fn.get("description", ""), "parameters": schema}
    return declaration


_SCHEMA_DROP = {
    "additionalProperties",
    "default",
    "$schema",
    "$id",
    "examples",
    "exclusiveMaximum",
    "exclusiveMinimum",
    "const",
}


def _clean_schema(schema: Any) -> Any:
    if isinstance(schema, list):
        return [_clean_schema(item) for item in schema]
    if not isinstance(schema, dict):
        return schema
    out: dict[str, Any] = {}
    for key, value in schema.items():
        if key in _SCHEMA_DROP:
            continue
        if key == "$ref":
            continue
        if key in ("anyOf", "oneOf", "allOf"):
            # Collapse unions to the first non-null variant; Gemini has no union type.
            variants = [v for v in value if isinstance(v, dict) and v.get("type") != "null"]
            if variants:
                out.update(_clean_schema(variants[0]))
            continue
        out[key] = _clean_schema(value)
    return out


# ── Streaming ────────────────────────────────────────────────────────────

# finishReason → OpenAI finish_reason
_FINISH_MAP = {
    "STOP": "stop",
    "MAX_TOKENS": "length",
    "SAFETY": "content_filter",
    "RECITATION": "content_filter",
    "OTHER": "stop",
}


def _chunk(delta: _Delta, finish_reason: str | None = None) -> Chunk:
    return Chunk(choices=[_Choice(index=0, delta=delta, finish_reason=finish_reason)])


async def stream_chat(
    model: str,
    messages: list[dict],
    tools: list[dict] | None = None,
    *,
    session_id: str | None = None,
    proxy: str | None = None,
    max_tokens: int | None = None,
    reasoning_effort: str | None = None,
    temperature: float | None = None,
    user_data: UserData | None = None,
) -> AsyncIterator[Chunk]:
    """Call ``streamGenerateContent`` and yield litellm-style chunks.

    ``proxy=None`` (default) resolves the Gemini proxy settings on every
    attempt; pass an explicit string to pin one. ``user_data`` (resolved
    project) may be passed by callers that already ran :func:`ensure_ready`;
    otherwise it is resolved here. A 401 from the backend (token rotated
    server-side) is retried once with a refreshed token before giving up.
    """
    attempt = 0
    while True:
        attempt += 1
        if user_data is not None and attempt == 1:
            from crabagent.core.gemini_subscription.client import new_client

            client = await new_client(proxy)
            project = user_data.project
        else:
            client, resolved = await ensure_ready(proxy)
            project = resolved.project
        body = build_request(
            model,
            messages,
            tools,
            project=project,
            session_id=session_id,
            max_tokens=max_tokens,
            reasoning_effort=reasoning_effort,
            temperature=temperature,
        )
        try:
            async for chunk in _consume(client, body, model):
                yield chunk
            return
        except GeminiAuthError as e:
            if e.status_code == 401 and attempt == 1:
                logger.warning("Gemini Code Assist returned 401; refreshing token and retrying once")
                from crabagent.core.gemini_subscription.client import reset_setup_cache

                reset_setup_cache()
                continue
            raise to_litellm_error(e) from e
        except httpx.HTTPError as e:
            raise to_litellm_error(
                GeminiAuthError(f"Gemini Code Assist request failed: {e}", status_code=None), cause=e
            ) from e


def to_litellm_error(error: GeminiAuthError, *, cause: BaseException | None = None) -> Exception:
    """Map ``GeminiAuthError`` onto the litellm exception the agent loop expects.

    ``loop.py`` decides retry/backoff/user-facing messages by exception class
    (RateLimitError → classified 429, AuthenticationError → "key invalid",
    ServiceUnavailableError → retry with backoff…). Returning the litellm
    classes keeps that whole chain working without special-casing Gemini.
    Network errors from httpx are wrapped as ``APIConnectionError``/``Timeout``.
    """
    import litellm

    status = error.status_code
    message = str(error)
    underlying = cause or error.__cause__
    # litellm's PermissionDeniedError insists on an ``httpx.Response``; the
    # Code Assist client only keeps the text, so synthesise a minimal one.
    synthetic = (
        httpx.Response(status_code=status or 403, request=httpx.Request("POST", CODE_ASSIST_ENDPOINT))
        if status == 403
        else None
    )
    if status == 429:
        return litellm.exceptions.RateLimitError(message=message, llm_provider="gemini", model="code-assist")
    if status == 401:
        return litellm.exceptions.AuthenticationError(message=message, llm_provider="gemini", model="code-assist")
    if status == 403:
        assert synthetic is not None
        return litellm.exceptions.PermissionDeniedError(
            message=message, llm_provider="gemini", model="code-assist", response=synthetic
        )
    if status == 404:
        return litellm.exceptions.NotFoundError(message=message, llm_provider="gemini", model="code-assist")
    if status is not None and status >= 500:
        return litellm.exceptions.ServiceUnavailableError(message=message, llm_provider="gemini", model="code-assist")
    if status is not None and status >= 400:
        return litellm.exceptions.BadRequestError(message=message, llm_provider="gemini", model="code-assist")
    if isinstance(underlying, (httpx.TimeoutException, asyncio.TimeoutError)):
        return litellm.exceptions.Timeout(message=message, model="code-assist", llm_provider="gemini")
    return litellm.exceptions.APIConnectionError(message=message, model="code-assist", llm_provider="gemini")


async def _consume(client: CodeAssistClient, body: dict[str, Any], model: str) -> AsyncIterator[Chunk]:
    finish_reason: str | None = None
    last_usage: dict[str, Any] | None = None
    tool_index = 0
    async for frame in client.stream("streamGenerateContent", body):
        if not isinstance(frame, dict):
            continue
        candidates = frame.get("candidates") or []
        if candidates:
            cand = candidates[0] if isinstance(candidates[0], dict) else {}
            reason = cand.get("finishReason")
            if reason:
                finish_reason = _FINISH_MAP.get(reason, "stop")
            content = (cand.get("content") or {}) if isinstance(cand.get("content"), dict) else {}
            parts = content.get("parts") or []
            text_buf: list[str] = []
            reasoning_buf: list[str] = []
            tool_calls: list[_ToolCall] = []
            for part in parts:
                if not isinstance(part, dict):
                    continue
                if part.get("thought"):
                    if part.get("text"):
                        reasoning_buf.append(part["text"])
                    continue
                if "text" in part and part.get("text"):
                    text_buf.append(part["text"])
                if "functionCall" in part:
                    call = part["functionCall"] or {}
                    args = call.get("args")
                    call_id = f"call_{uuid.uuid4().hex[:24]}"
                    _remember_thought_signature(call_id, part.get("thoughtSignature") or call.get("thoughtSignature"))
                    tool_calls.append(
                        _ToolCall(
                            id=call_id,
                            index=tool_index,
                            function=_Function(
                                name=call.get("name") or "",
                                arguments=json.dumps(args if args is not None else {}, ensure_ascii=False),
                            ),
                        )
                    )
                    tool_index += 1
            if reasoning_buf:
                yield _chunk(_Delta(reasoning_content="".join(reasoning_buf)))
            if text_buf:
                yield _chunk(_Delta(content="".join(text_buf)))
            if tool_calls:
                yield _chunk(_Delta(tool_calls=tool_calls))
            if reason and finish_reason:
                # Tool-call turns end with STOP in Gemini; report tool_calls so
                # the loop's reconciliation sees the expected finish reason.
                fr = "tool_calls" if tool_index and finish_reason == "stop" else finish_reason
                yield _chunk(_Delta(), finish_reason=fr)

        usage = frame.get("usageMetadata")
        if usage:
            # Antigravity repeats usageMetadata on every SSE frame with running
            # totals; only the final frame (the one carrying finishReason) is
            # authoritative, so keep overwriting and emit once after the loop.
            last_usage = usage
    if last_usage is not None:
        prompt = int(last_usage.get("promptTokenCount") or 0)
        completion = int(last_usage.get("candidatesTokenCount") or 0)
        thoughts = int(last_usage.get("thoughtsTokenCount") or 0)
        cached = int(((last_usage.get("promptTokenDetails") or {}).get("cachedContentTokenCount")) or 0)
        # OpenAI counts reasoning tokens inside completion_tokens and exposes
        # them via completion_tokens_details.reasoning_tokens — mirror that so
        # the loop's existing extraction works unchanged.
        yield Chunk(
            choices=[],
            usage=_Usage(
                prompt_tokens=prompt,
                completion_tokens=completion + thoughts,
                total_tokens=prompt + completion + thoughts,
                reasoning_tokens=thoughts,
                cached_tokens=cached,
            ),
            model=model,
        )
    if finish_reason is None:
        yield _chunk(_Delta(), finish_reason="stop")


__all__ = [
    "Chunk",
    "build_request",
    "stream_chat",
    "GeminiAuthError",
]
