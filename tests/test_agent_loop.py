from __future__ import annotations

import asyncio
from pathlib import Path
from types import SimpleNamespace

import pytest

import crabagent.core.agent.loop as loop
from crabagent.core.agent.context import AgentContext
from crabagent.core.agent.tools.registry import ToolRegistry
from crabagent.core.event import EventType


@pytest.mark.asyncio
async def test_resolve_provider_uses_instance_name(monkeypatch: pytest.MonkeyPatch):
    requested = []
    providers = {
        "zhipu-work": SimpleNamespace(name="zhipu-work", api_key="work-key", enabled=True),
        "zhipu-personal": SimpleNamespace(name="zhipu-personal", api_key="personal-key", enabled=True),
    }

    async def fake_get_provider(name):
        requested.append(name)
        return providers.get(name)

    monkeypatch.setattr(loop, "get_provider", fake_get_provider)

    first = await loop._resolve_provider("zhipu-work")
    second = await loop._resolve_provider("zhipu-personal")

    assert requested == ["zhipu-work", "zhipu-personal"]
    assert first.api_key == "work-key"
    assert second.api_key == "personal-key"


@pytest.mark.asyncio
async def test_run_agent_hides_generic_vision_mcp_for_multimodal_model(monkeypatch: pytest.MonkeyPatch):
    registry = ToolRegistry()

    @registry.register(
        name="read",
        description="read",
        parameters={},
    )
    async def read(context=None):
        return ""

    @registry.register(
        name="mcp__zai-vision__analyze_image",
        description="generic image analysis",
        parameters={},
        metadata={"source": "mcp", "original_tool_name": "analyze_image"},
    )
    async def analyze_image(context=None):
        return ""

    context = AgentContext(workspace=Path.cwd(), tool_registry=registry, model="gpt-4o", max_iterations=1)
    received = {}

    async def fake_provider(provider_name=None):
        return SimpleNamespace(name="openai", provider_type="openai", api_key="k", base_url="", enabled=True)

    async def fake_acompletion(**kwargs):
        received["tools"] = kwargs["tools"]
        return _stream([_chunk(delta=_delta(content="done"), finish_reason="stop", usage=_usage())])

    monkeypatch.setattr(loop, "_resolve_provider", fake_provider)
    monkeypatch.setattr(
        loop,
        "litellm",
        SimpleNamespace(acompletion=fake_acompletion, exceptions=loop.litellm.exceptions),
    )
    monkeypatch.setattr("crabagent.core.proxy.resolve_llm_proxy", _async_return(""))

    await loop.run_agent(context, "inspect an image")

    names = {tool["function"]["name"] for tool in received["tools"]}
    assert "read" in names
    assert "mcp__zai-vision__analyze_image" not in names
    assert context.tool_registry.get("mcp__zai-vision__analyze_image") is not None


@pytest.mark.asyncio
async def test_run_agent_uses_saved_default_model_and_provider(monkeypatch: pytest.MonkeyPatch):
    context = AgentContext(workspace=Path.cwd(), max_iterations=1)
    received = {}

    async def fake_settings():
        return "configured-model", "configured-provider"

    async def fake_provider(provider_name=None):
        received["provider_name"] = provider_name
        return SimpleNamespace(
            name="configured-provider",
            provider_type="openai",
            api_key="k",
            base_url="",
            enabled=True,
        )

    async def fake_acompletion(**kwargs):
        received["model"] = kwargs["model"]
        return _stream([_chunk(delta=_delta(content="done"), finish_reason="stop", usage=_usage())])

    monkeypatch.setattr(loop, "_get_default_model_settings", fake_settings)
    monkeypatch.setattr(loop, "_resolve_provider", fake_provider)
    monkeypatch.setattr(
        loop,
        "litellm",
        SimpleNamespace(acompletion=fake_acompletion, exceptions=loop.litellm.exceptions),
    )
    monkeypatch.setattr("crabagent.core.proxy.resolve_llm_proxy", _async_return(""))

    await loop.run_agent(context, "hello")

    assert received["provider_name"] == "configured-provider"
    assert received["model"] == "openai/configured-model"


def test_preview_result_handles_text_lists_and_images():
    result = loop._preview_result(
        [
            {"type": "text", "text": "hello"},
            {"type": "image_url", "image_url": {"url": "data:image/png;base64,xxx"}},
            {"type": "image_url", "image_url": {"url": "https://example.com/a.png"}},
        ]
    )

    assert "hello" in result
    assert "[image embedded]" in result
    assert "https://example.com" in result


def test_attach_images_from_structured_tool_result(tmp_path: Path):
    from PIL import Image

    image = tmp_path / "generated.png"
    Image.new("RGB", (10, 10), "blue").save(image)
    context = AgentContext(workspace=tmp_path)

    result = loop.attach_images_from_tool_result(f'{{"images":[{{"path":"{image}"}}]}}', context)

    assert isinstance(result, list)
    assert result[1]["type"] == "image_url"


def test_split_tool_dict_result_serializes_as_json():
    result, images = loop.split_multimodal_tool_result({"status": "ok", "count": 2})

    assert '"status": "ok"' in result
    assert images == []


def test_split_multimodal_tool_result_moves_images_out_of_tool_content():
    result, images = loop.split_multimodal_tool_result(
        [
            {"type": "text", "text": "screenshot ready"},
            {"type": "image_url", "image_url": {"url": "data:image/png;base64,abc"}},
        ]
    )

    assert result == "screenshot ready"
    assert images[0]["type"] == "image_url"


def test_split_multimodal_tool_result_drops_empty_data_url():
    result, images = loop.split_multimodal_tool_result(
        [
            {"type": "text", "text": "screenshot unavailable"},
            {"type": "image_url", "image_url": {"url": "data:image/jpeg;base64,"}},
        ]
    )

    assert result == "screenshot unavailable"
    assert images == []


def test_truncate_result_truncates_text_blocks_only():
    out = loop._truncate_result(
        [
            {"type": "text", "text": "A" * 50},
            {"type": "image_url", "image_url": {"url": "https://example.com/a.png"}},
        ],
        10,
    )

    assert out[0]["text"].endswith("[truncated]")
    assert out[1]["image_url"]["url"] == "https://example.com/a.png"


def test_build_messages_converts_multimodal_content_for_non_vision_model():
    context = AgentContext(
        workspace=Path.cwd(),
        model="deepseek-chat",
        system_prompt="system",
        messages=[
            {
                "role": "user",
                "content": [
                    {"type": "text", "text": "look"},
                    {"type": "image_url", "file_path": "/tmp/a.png", "mime": "image/png", "size_kb": 9},
                ],
                "agent": "default",
            },
            {"role": "stats", "content": "skip me"},
        ],
    )

    messages = loop._build_messages(context)

    assert messages[0] == {"role": "system", "content": "system"}
    assert "[Attached image: /tmp/a.png (image/png, 9KB)]" in messages[1]["content"]
    assert all(msg["role"] != "stats" for msg in messages)


def test_build_messages_strips_orphan_tool_calls():
    context = AgentContext(
        workspace=Path.cwd(),
        model="gpt-4o",
        messages=[
            {
                "role": "assistant",
                "content": "",
                "tool_calls": [{"id": "call_1", "type": "function", "function": {"name": "x", "arguments": "{}"}}],
            },
            {"role": "user", "content": "next"},
        ],
    )

    messages = loop._build_messages(context)

    assert "tool_calls" not in messages[0]


def test_build_messages_keeps_multimodal_content_for_vision_model():
    context = AgentContext(
        workspace=Path.cwd(),
        model="gpt-4o",
        messages=[
            {
                "role": "user",
                "content": [
                    "prefix",
                    {"type": "text", "text": "look"},
                    {"type": "image_url", "image_url": {"url": "https://example.com/a.png"}, "file_path": "/tmp/a.png"},
                ],
                "agent": "default",
            },
            {"role": "compress", "content": None},
        ],
    )

    messages = loop._build_messages(context)

    assert messages[0]["content"][0] == {"type": "text", "text": "prefix"}
    assert messages[0]["content"][2] == {"type": "image_url", "image_url": {"url": "https://example.com/a.png"}}
    assert messages[1] == {"role": "user", "content": ""}


def test_build_messages_drops_empty_persisted_image_for_vision_model():
    context = AgentContext(
        workspace=Path.cwd(),
        model="glm-5.3-flash",
        messages=[
            {
                "role": "user",
                "content": [
                    {"type": "text", "text": "screenshot"},
                    {"type": "image_url", "image_url": {"url": "data:image/jpeg;base64,"}},
                ],
            }
        ],
    )

    messages = loop._build_messages(context)

    assert messages == [{"role": "user", "content": [{"type": "text", "text": "screenshot"}]}]


def test_validate_tool_calls_keeps_assistant_when_tool_response_exists():
    messages = [
        {"role": "assistant", "content": "", "tool_calls": [{"id": "call_1", "type": "function"}]},
        {"role": "tool", "content": "ok", "tool_call_id": "call_1"},
    ]

    validated = loop._validate_tool_calls(messages)

    assert "tool_calls" in validated[0]
    assert validated[1]["tool_call_id"] == "call_1"


def test_validate_tool_calls_drops_responses_for_incomplete_tool_block():
    messages = [
        {
            "role": "assistant",
            "content": "",
            "tool_calls": [{"id": "call_1", "type": "function"}, {"id": "call_2", "type": "function"}],
        },
        {"role": "tool", "content": "ok", "tool_call_id": "call_1"},
        {"role": "user", "content": "continue"},
    ]

    validated = loop._validate_tool_calls(messages)

    assert validated == [
        {"role": "assistant", "content": ""},
        {"role": "user", "content": "continue"},
    ]


def test_validate_tool_calls_drops_standalone_tool_response():
    messages = [
        {"role": "user", "content": "hello"},
        {"role": "tool", "content": "stale", "tool_call_id": "call_stale"},
        {"role": "user", "content": "continue"},
    ]

    validated = loop._validate_tool_calls(messages)

    assert validated == [
        {"role": "user", "content": "hello"},
        {"role": "user", "content": "continue"},
    ]


@pytest.mark.asyncio
async def test_emit_retry_with_countdown_emits_retry_and_countdown_events():
    context = AgentContext(workspace=Path.cwd())
    events = []
    context.event_bus.subscribe(lambda event: events.append(event))

    await loop._emit_retry_with_countdown(
        context,
        message="retry",
        error_detail="boom",
        attempt=1,
        max_attempts=3,
        delay_seconds=2.2,
    )

    assert events[0].type == EventType.LLM_RETRY
    assert events[0].data["phase"] == "retrying"
    assert any(event.data.get("phase") == "countdown" for event in events[1:])


@pytest.mark.asyncio
@pytest.mark.parametrize("visual", [False, True])
async def test_run_agent_executes_tool_call_and_appends_tool_message(monkeypatch: pytest.MonkeyPatch, visual):
    registry = ToolRegistry()

    @registry.register(
        name="echo_tool",
        description="echo",
        parameters={"type": "object", "properties": {"text": {"type": "string"}}},
    )
    async def echo_tool(text: str, context=None):
        if visual:
            return [{"type": "image_url", "image_url": {"url": "data:image/png;base64,AAAA"}}]
        return "X" * (loop._MAX_TOOL_RESULT_CHARS + 50)

    context = AgentContext(workspace=Path.cwd(), tool_registry=registry, model="gpt-4o", max_iterations=3)
    events = []
    context.event_bus.subscribe(lambda event: events.append(event))

    chunks = [
        _chunk(delta=_delta(tool_calls=[_tool_call("call_1", "echo_tool", '{"text": "hi"}')]), finish_reason=None),
        _chunk(delta=_delta(content="done"), finish_reason="stop", usage=_usage()),
    ]

    async def fake_acompletion(**kwargs):
        # One tool call followed by one final response, not a repeated tool loop.
        return _stream([chunks.pop(0)])

    async def fake_provider(provider_name=None):
        return SimpleNamespace(name="mock", provider_type="openai", api_key="k", base_url="", enabled=True)

    monkeypatch.setattr(loop, "_resolve_provider", fake_provider)
    monkeypatch.setattr(
        loop, "litellm", SimpleNamespace(acompletion=fake_acompletion, exceptions=loop.litellm.exceptions)
    )
    monkeypatch.setattr("crabagent.core.proxy.resolve_llm_proxy", _async_return(""))

    messages = await loop.run_agent(context, "hello")

    assert any(msg.get("role") == "tool" for msg in messages)
    tool_msg = next(msg for msg in messages if msg.get("role") == "tool")
    if visual:
        visual_messages = [m for m in context.messages if m.get("internal")]
        assert len(visual_messages) == 1
        assert visual_messages[0]["content"][1]["type"] == "image_url"
        assert visual_messages[0]["content"][0]["visual_call_id"] == tool_msg["tool_call_id"]
        assert [
            e.data["message"] for e in events
            if e.type == EventType.MESSAGE_CREATED and e.data["message"].get("internal")
        ] == visual_messages
    else:
        assert "[truncated" in tool_msg["content"]
    assert any(event.type == EventType.TOOL_CALL for event in events)
    assert any(event.type == EventType.TOOL_RESULT for event in events)


@pytest.mark.asyncio
async def test_run_agent_reads_usage_after_finish_chunk(monkeypatch: pytest.MonkeyPatch):
    context = AgentContext(workspace=Path.cwd(), model="gpt-4o", max_iterations=2)

    async def fake_provider(provider_name=None):
        return SimpleNamespace(name="mock", provider_type="openai", api_key="k", base_url="", enabled=True)

    async def fake_acompletion(**kwargs):
        return _stream(
            [
                _chunk(delta=_delta(content="done"), finish_reason="stop"),
                _usage_only_chunk(usage=_usage()),
            ]
        )

    monkeypatch.setattr(loop, "_resolve_provider", fake_provider)
    monkeypatch.setattr(
        loop, "litellm", SimpleNamespace(acompletion=fake_acompletion, exceptions=loop.litellm.exceptions)
    )
    monkeypatch.setattr("crabagent.core.proxy.resolve_llm_proxy", _async_return(""))

    messages = await loop.run_agent(context, "hello")

    assert messages[-1]["content"] == "done"
    assert context.total_tokens == 15
    assert context.visible_tokens == 14
    assert context.usage_records == [
        {
            "iteration": 1,
            "prompt_tokens": 10,
            "cached_tokens": 2,
            "non_cached_tokens": 8,
            "completion_tokens": 5,
            "reasoning_tokens": 1,
            "context_tokens": 14,
            "context_limit": 128_000,
        }
    ]


@pytest.mark.asyncio
async def test_run_agent_reasoning_only_reply_not_duplicated(monkeypatch: pytest.MonkeyPatch):
    """Providers that stream the reply only as reasoning_content must not
    produce the same text twice (thinking block + assistant message)."""
    context = AgentContext(workspace=Path.cwd(), model="glm-5.3-flash", max_iterations=2)
    events = []
    context.event_bus.subscribe(lambda event: events.append(event))

    async def fake_provider(provider_name=None):
        return SimpleNamespace(name="mock", provider_type="openai", api_key="k", base_url="", enabled=True)

    async def fake_acompletion(**kwargs):
        return _stream([_chunk(delta=_delta(reasoning_content="final answer text"), finish_reason="stop")])

    monkeypatch.setattr(loop, "_resolve_provider", fake_provider)
    monkeypatch.setattr(
        loop, "litellm", SimpleNamespace(acompletion=fake_acompletion, exceptions=loop.litellm.exceptions)
    )
    monkeypatch.setattr("crabagent.core.proxy.resolve_llm_proxy", _async_return(""))

    messages = await loop.run_agent(context, "hello")

    assistant = messages[-1]
    assert assistant["content"] == "final answer text"
    # The reply is the reasoning text itself — no duplicate reasoning copy.
    assert "reasoning_content" not in assistant
    assert not any(event.type == EventType.THINKING_DONE for event in events)


@pytest.mark.asyncio
async def test_run_agent_keeps_reasoning_out_of_content_on_tool_call_turn(monkeypatch: pytest.MonkeyPatch):
    """An intermediate tool-call turn may legitimately carry reasoning but no
    content. That reasoning must stay in reasoning_content — it is not the
    reply — otherwise it is persisted as the assistant body and the thinking
    block disappears after reload (glm-5.4 does this on most first turns)."""
    registry = ToolRegistry()

    @registry.register(name="echo_tool", description="echo", parameters={"type": "object", "properties": {}})
    async def echo_tool(context=None):
        return "ok"

    context = AgentContext(workspace=Path.cwd(), tool_registry=registry, model="glm-5.4", max_iterations=3)
    events = []
    context.event_bus.subscribe(lambda event: events.append(event))

    call_count = 0

    async def fake_acompletion(**kwargs):
        nonlocal call_count
        call_count += 1
        if call_count == 1:
            # Turn 1: reasoning only + tool call, no content.
            return _stream([
                _chunk(delta=_delta(reasoning_content="The user wants X. Let me call the tool.")),
                _chunk(delta=_delta(tool_calls=[_tool_call("call_1", "echo_tool", "{}")]), finish_reason="tool_calls"),
                _usage_only_chunk(_usage()),
            ])
        # Turn 2: a real reply.
        return _stream([_chunk(delta=_delta(content="done"), finish_reason="stop", usage=_usage())])

    async def fake_provider(provider_name=None):
        return SimpleNamespace(name="mock", provider_type="zhipu", api_key="k", base_url="", enabled=True)

    monkeypatch.setattr(loop, "_resolve_provider", fake_provider)
    monkeypatch.setattr(
        loop, "litellm", SimpleNamespace(acompletion=fake_acompletion, exceptions=loop.litellm.exceptions)
    )
    monkeypatch.setattr("crabagent.core.proxy.resolve_llm_proxy", _async_return(""))

    messages = await loop.run_agent(context, "hello")

    first_assistant = next(msg for msg in messages if msg.get("role") == "assistant")
    assert first_assistant["tool_calls"][0]["function"]["name"] == "echo_tool"
    # Reasoning stays where it belongs; content is left empty for the tool turn.
    assert first_assistant["reasoning_content"] == "The user wants X. Let me call the tool."
    assert first_assistant["content"] == ""
    assert any(
        event.type == EventType.THINKING_DONE
        and event.data["text"] == "The user wants X. Let me call the tool."
        for event in events
    )
    # The final reply is unaffected.
    assert messages[-1]["content"] == "done"


def test_classify_rate_limit_distinguishes_model_permission_from_throttling():
    denied = loop._classify_rate_limit_error(RuntimeError("OpenAIException - 当前订阅套餐暂未开放GLM-5.3-FlashX权限"))
    throttled = loop._classify_rate_limit_error(RuntimeError("429 Too Many Requests"))

    assert denied["code"] == "model_access_denied"
    assert denied["retryable"] is False
    assert denied["message"] == "当前订阅套餐暂未开放GLM-5.3-FlashX权限"
    assert throttled["code"] == "rate_limited"
    assert throttled["retryable"] is True


@pytest.mark.asyncio
async def test_run_agent_reports_model_access_denied_without_retry(monkeypatch: pytest.MonkeyPatch):
    context = AgentContext(workspace=Path.cwd(), model="glm-5.3-flashx", max_iterations=2)
    events = []
    calls = 0
    context.event_bus.subscribe(lambda event: events.append(event))

    async def fake_provider(provider_name=None):
        return SimpleNamespace(name="组织", provider_type="zhipu", api_key="k", base_url="", enabled=True)

    async def fake_acompletion(**kwargs):
        nonlocal calls
        calls += 1
        raise loop.litellm.exceptions.RateLimitError(
            message="当前订阅套餐暂未开放GLM-5.3-FlashX权限",
            llm_provider="openai",
            model="glm-5.3-flashx",
        )

    monkeypatch.setattr(loop, "_resolve_provider", fake_provider)
    monkeypatch.setattr(
        loop, "litellm", SimpleNamespace(acompletion=fake_acompletion, exceptions=loop.litellm.exceptions)
    )
    monkeypatch.setattr("crabagent.core.proxy.resolve_llm_proxy", _async_return(""))

    await loop.run_agent(context, "hello")

    error_event = next(event for event in events if event.type == EventType.AGENT_ERROR)
    assert calls == 1
    assert error_event.data["error"] == "当前套餐不支持此模型"
    assert error_event.data["error_info"]["code"] == "model_access_denied"
    assert "切换" in error_event.data["error_info"]["action"]


@pytest.mark.asyncio
async def test_run_agent_emits_auth_error_and_stops(monkeypatch: pytest.MonkeyPatch):
    context = AgentContext(workspace=Path.cwd(), model="gpt-4o", max_iterations=1)
    events = []
    context.event_bus.subscribe(lambda event: events.append(event))

    async def fake_provider(provider_name=None):
        return SimpleNamespace(name="mock", provider_type="openai", api_key="k", base_url="", enabled=True)

    async def fake_acompletion(**kwargs):
        raise loop.litellm.exceptions.AuthenticationError(
            message="bad key",
            llm_provider="openai",
            model="gpt-4o",
        )

    monkeypatch.setattr(loop, "_resolve_provider", fake_provider)
    monkeypatch.setattr(
        loop, "litellm", SimpleNamespace(acompletion=fake_acompletion, exceptions=loop.litellm.exceptions)
    )
    monkeypatch.setattr("crabagent.core.proxy.resolve_llm_proxy", _async_return(""))

    messages = await loop.run_agent(context, "hello")

    assert messages[0]["role"] == "user"
    assert any(event.type == EventType.AGENT_ERROR for event in events)
    error_event = next(event for event in events if event.type == EventType.AGENT_ERROR)
    assert "API 密钥" in error_event.data["error"]


@pytest.mark.asyncio
async def test_run_agent_emits_budget_exhausted_and_grace_call(monkeypatch: pytest.MonkeyPatch):
    context = AgentContext(workspace=Path.cwd(), model="gpt-4o", max_iterations=0)
    events = []
    context.event_bus.subscribe(lambda event: events.append(event))

    async def fake_grace(context_arg, llm, model):
        context_arg.messages.append(
            {"role": "assistant", "content": "grace summary", "agent": context_arg.current_agent}
        )

    monkeypatch.setattr(loop, "_grace_call", fake_grace)

    messages = await loop.run_agent(context, "hello")

    assert messages[0]["role"] == "user"
    assert messages[-1]["content"] == "grace summary"
    assert any(event.type == EventType.BUDGET_EXHAUSTED for event in events)


@pytest.mark.asyncio
async def test_run_agent_retries_context_window_with_compression(monkeypatch: pytest.MonkeyPatch):
    context = AgentContext(workspace=Path.cwd(), model="gpt-4o", max_iterations=3)
    events = []
    context.event_bus.subscribe(lambda event: events.append(event))
    calls = {"count": 0}

    async def fake_provider(provider_name=None):
        return SimpleNamespace(name="mock", provider_type="openai", api_key="k", base_url="", enabled=True)

    async def fake_acompletion(**kwargs):
        calls["count"] += 1
        if calls["count"] == 1:
            raise loop.litellm.exceptions.ContextWindowExceededError(
                message="too long",
                model="gpt-4o",
                llm_provider="openai",
            )
        return _stream([_chunk(delta=_delta(content="done"), finish_reason="stop", usage=_usage())])

    async def fake_compress(context_arg, llm_params, model_name):
        # Real compress_context replaces the message list, which the loop uses to
        # detect that compression actually made progress.
        context_arg.messages = [
            {"role": "compress", "content": "summary of earlier turns"},
            *context_arg.messages[-2:],
        ]
        context_arg.metadata["compressed"] = model_name

    monkeypatch.setattr(loop, "_resolve_provider", fake_provider)
    monkeypatch.setattr(loop, "compress_context", fake_compress)
    monkeypatch.setattr(
        loop, "litellm", SimpleNamespace(acompletion=fake_acompletion, exceptions=loop.litellm.exceptions)
    )
    monkeypatch.setattr("crabagent.core.proxy.resolve_llm_proxy", _async_return(""))

    messages = await loop.run_agent(context, "hello")

    assert calls["count"] == 2
    assert context.metadata["compressed"] == "openai/gpt-4o"
    assert messages[-1]["content"] == "done"
    assert any(event.type == EventType.AGENT_INFO and "自动压缩" in event.data["message"] for event in events)


class _Stream:
    def __init__(self, chunks):
        self._chunks = chunks

    def __aiter__(self):
        async def gen():
            for chunk in self._chunks:
                yield chunk

        return gen()


def _stream(chunks):
    return _Stream(chunks)


def _chunk(delta, finish_reason=None, usage=None):
    return SimpleNamespace(choices=[SimpleNamespace(delta=delta, finish_reason=finish_reason)], usage=usage)


def _usage_only_chunk(usage=None):
    return SimpleNamespace(choices=[], usage=usage)


def _delta(content=None, tool_calls=None, reasoning_content=None):
    return SimpleNamespace(content=content, tool_calls=tool_calls, reasoning_content=reasoning_content)


def _tool_call(call_id: str, name: str, arguments: str, index: int = 0):
    return SimpleNamespace(id=call_id, index=index, function=SimpleNamespace(name=name, arguments=arguments))


def _usage():
    return SimpleNamespace(
        prompt_tokens=10,
        completion_tokens=5,
        prompt_tokens_details=SimpleNamespace(cached_tokens=2),
        completion_tokens_details=SimpleNamespace(reasoning_tokens=1),
    )


def _async_return(value):
    async def inner(*args, **kwargs):
        return value

    return inner


@pytest.mark.asyncio
async def test_followup_during_final_response_gets_another_iteration(monkeypatch):
    context = AgentContext(workspace=Path.cwd(), model="test-model", max_iterations=4)
    calls = []

    async def fake_provider(provider_name=None):
        return SimpleNamespace(name="openai", provider_type="openai", api_key="k", base_url="", enabled=True)

    async def fake_acompletion(**kwargs):
        calls.append(list(kwargs["messages"]))
        if len(calls) == 1:
            context.metadata.setdefault("_pending_user_messages", []).append("follow-up")
        return _stream([_chunk(delta=_delta(content="done"), finish_reason="stop", usage=_usage())])

    events = []
    context.event_bus.subscribe(lambda event: events.append(event))
    monkeypatch.setattr(loop, "_resolve_provider", fake_provider)
    monkeypatch.setattr(loop.litellm, "acompletion", fake_acompletion)
    monkeypatch.setattr("crabagent.core.proxy.resolve_llm_proxy", _async_return(""))
    await loop.run_agent(context, "original")
    assert len(calls) == 2
    assert any(message.get("content") == "follow-up" for message in calls[1])
    assert sum(e.type == EventType.MESSAGE_CREATED and e.data["message"].get("content") == "follow-up" for e in events) == 1
    assert context.metadata["_accept_followups"] is False


def test_uploaded_image_path_survives_model_conversion_and_text_fallback(tmp_path):
    from crabagent.serve.api.prompt import _save_image_temp
    import base64

    raw = b"screenshot bytes"
    image = "data:image/png;base64," + base64.b64encode(raw).decode()
    meta = _save_image_temp(image)
    context = AgentContext(
        workspace=tmp_path,
        model="gpt-4o",
        messages=[{"role": "user", "content": [
            {"type": "text", "text": "Inspect the screenshot"},
            {"type": "image_url", "image_url": {"url": image}, **meta},
        ]}],
    )

    visual = loop._build_messages(context)[0]["content"]
    assert visual[1] == {"type": "image_url", "image_url": {"url": image}}
    assert meta["file_path"] in visual[2]["text"]
    assert Path(meta["file_path"]).read_bytes() == raw
    assert meta["file_path"] in loop._build_messages(context, text_only=True)[0]["content"]
    context.model = "deepseek-chat"
    assert meta["file_path"] in loop._build_messages(context)[0]["content"]


def test_visual_message_keeps_each_image_path_associated():
    context = AgentContext(workspace=Path.cwd(), model="gpt-4o", messages=[{
        "role": "user", "content": [
            {"type": "image_url", "image_url": {"url": "https://example.com/1.png"}, "file_path": "/tmp/one.png"},
            {"type": "image_url", "image_url": {"url": "https://example.com/2.png"}, "file_path": "/tmp/two.png"},
        ],
    }])
    blocks = loop._build_messages(context)[0]["content"]
    assert blocks[1]["text"].endswith("/tmp/one.png]")
    assert blocks[3]["text"].endswith("/tmp/two.png]")


@pytest.mark.asyncio
@pytest.mark.parametrize("ambiguous", [False, True])
async def test_run_agent_routes_parallel_tool_arguments_by_index(monkeypatch, ambiguous):
    registry = ToolRegistry()
    executed = []

    @registry.register(name="first_tool", description="first", parameters={})
    async def first_tool(text: str):
        executed.append(("first", text))
        return "first result"

    @registry.register(name="second_tool", description="second", parameters={})
    async def second_tool(text: str):
        executed.append(("second", text))
        return "second result"

    context = AgentContext(workspace=Path.cwd(), tool_registry=registry, model="gpt-4o", max_iterations=2)
    events = []
    context.event_bus.subscribe(events.append)
    chunks = [
        _chunk(_delta(tool_calls=[_tool_call("call_second", "second_tool", "", 5)])),
        _chunk(_delta(tool_calls=[_tool_call("call_first", "first_tool", "", 2)])),
        _chunk(_delta(tool_calls=[_tool_call(None, None, '{"text":"A"}', None if ambiguous else 2)])),
        _chunk(_delta(tool_calls=[_tool_call(None, None, '{"text":"B"}', 5)])),
        _chunk(_delta(), finish_reason="tool_calls"),
    ]
    requests = []

    async def fake_acompletion(**kwargs):
        requests.append(kwargs["messages"])
        return _stream(chunks if len(requests) == 1 else [_chunk(_delta(content="done"), finish_reason="stop")])

    provider = SimpleNamespace(name="mock", provider_type="openai", api_key="k", base_url="", enabled=True)
    monkeypatch.setattr(loop, "_resolve_provider", _async_return(provider))
    monkeypatch.setattr(loop.litellm, "acompletion", fake_acompletion)
    monkeypatch.setattr("crabagent.core.proxy.resolve_llm_proxy", _async_return(""))

    await loop.run_agent(context, "execute both")

    results = [event.data for event in events if event.type == EventType.TOOL_RESULT]
    assert {result["id"] for result in results} == {"call_first", "call_second"}
    if ambiguous:
        assert not executed
        assert all("was not executed" in result["result"] for result in results)
    else:
        assert sorted(executed) == [("first", "A"), ("second", "B")]
        assert {result["id"]: result["result"] for result in results} == {
            "call_first": "first result", "call_second": "second result",
        }
    assert {msg["tool_call_id"] for msg in requests[1] if msg["role"] == "tool"} == {
        "call_first", "call_second",
    }


@pytest.mark.asyncio
async def test_run_agent_serializes_writer_tool_batch(monkeypatch):
    """Two edit calls in one assistant message must not overlap: each edit
    snapshots the file and commits under a version check, so concurrent runs
    make the loser fail with a false "changed during editing" conflict."""
    registry = ToolRegistry()
    active = 0
    max_active = 0
    order = []

    @registry.register(
        name="edit",
        description="edit",
        parameters={"type": "object", "properties": {"file_path": {"type": "string"}}},
    )
    async def edit_tool(file_path: str):
        nonlocal active, max_active
        active += 1
        max_active = max(max_active, active)
        try:
            await asyncio.sleep(0.02)
            order.append(file_path)
            return f"edited {file_path}"
        finally:
            active -= 1

    context = AgentContext(workspace=Path.cwd(), tool_registry=registry, model="gpt-4o", max_iterations=3)
    chunks = [
        _chunk(delta=_delta(tool_calls=[_tool_call("call_a", "edit", "", 0)])),
        _chunk(delta=_delta(tool_calls=[_tool_call("call_b", "edit", "", 1)])),
        _chunk(delta=_delta(tool_calls=[_tool_call(None, None, '{"file_path": "a.txt"}', 0)])),
        _chunk(delta=_delta(tool_calls=[_tool_call(None, None, '{"file_path": "b.txt"}', 1)])),
        _chunk(delta=_delta(), finish_reason="tool_calls"),
    ]
    requests = []

    async def fake_acompletion(**kwargs):
        requests.append(kwargs["messages"])
        if len(requests) == 1:
            return _stream(chunks)
        return _stream([_chunk(delta=_delta(content="done"), finish_reason="stop", usage=_usage())])

    provider = SimpleNamespace(name="mock", provider_type="openai", api_key="k", base_url="", enabled=True)
    monkeypatch.setattr(loop, "_resolve_provider", _async_return(provider))
    monkeypatch.setattr(loop.litellm, "acompletion", fake_acompletion)
    monkeypatch.setattr("crabagent.core.proxy.resolve_llm_proxy", _async_return(""))

    await loop.run_agent(context, "edit two files")

    assert max_active == 1
    assert order == ["a.txt", "b.txt"]


@pytest.mark.asyncio
async def test_run_agent_keeps_read_only_batch_parallel(monkeypatch):
    """Pure read batches must keep running concurrently (no artificial
    serialization for readers)."""
    registry = ToolRegistry()
    active = 0
    max_active = 0

    @registry.register(
        name="read",
        description="read",
        parameters={"type": "object", "properties": {"file_path": {"type": "string"}}},
    )
    async def read_tool(file_path: str):
        nonlocal active, max_active
        active += 1
        max_active = max(max_active, active)
        try:
            await asyncio.sleep(0.02)
            return f"read {file_path}"
        finally:
            active -= 1

    context = AgentContext(workspace=Path.cwd(), tool_registry=registry, model="gpt-4o", max_iterations=3)
    chunks = [
        _chunk(delta=_delta(tool_calls=[_tool_call("call_a", "read", "", 0)])),
        _chunk(delta=_delta(tool_calls=[_tool_call("call_b", "read", "", 1)])),
        _chunk(delta=_delta(tool_calls=[_tool_call(None, None, '{"file_path": "a.txt"}', 0)])),
        _chunk(delta=_delta(tool_calls=[_tool_call(None, None, '{"file_path": "b.txt"}', 1)])),
        _chunk(delta=_delta(), finish_reason="tool_calls"),
    ]

    async def fake_acompletion(**kwargs):
        return _stream(chunks)

    provider = SimpleNamespace(name="mock", provider_type="openai", api_key="k", base_url="", enabled=True)
    monkeypatch.setattr(loop, "_resolve_provider", _async_return(provider))
    monkeypatch.setattr(loop.litellm, "acompletion", fake_acompletion)
    monkeypatch.setattr("crabagent.core.proxy.resolve_llm_proxy", _async_return(""))

    await loop.run_agent(context, "read two files")

    assert max_active == 2


@pytest.mark.asyncio
async def test_run_agent_passes_stable_session_affinity_for_chatgpt(monkeypatch):
    """Multi-iteration ChatGPT runs must keep a stable session_id header and
    prompt_cache_key across iterations (and fall back to run_id when sessionless)."""
    registry = ToolRegistry()

    @registry.register(name="ping", description="ping", parameters={})
    async def ping_tool():
        return "pong"

    for session_id in ("conv-chatgpt-99", None):
        context = AgentContext(workspace=Path.cwd(), tool_registry=registry, model="gpt-5.4", max_iterations=3)
        if session_id:
            context.metadata["session_id"] = session_id

        seen_kwargs: list[dict] = []

        async def fake_acompletion(**kwargs):
            seen_kwargs.append(dict(kwargs))
            if len(seen_kwargs) == 1:
                return _stream([
                    _chunk(delta=_delta(tool_calls=[_tool_call("call_1", "ping", "{}", 0)])),
                    _chunk(delta=_delta(), finish_reason="tool_calls", usage=_usage()),
                ])
            return _stream([_chunk(delta=_delta(content="all set"), finish_reason="stop", usage=_usage())])

        provider = SimpleNamespace(name="gptplus", provider_type="chatgpt", api_key="", base_url="", enabled=True)
        monkeypatch.setattr(loop, "_resolve_provider", _async_return(provider))
        monkeypatch.setattr(loop, "_subscription_login_error", lambda _p: None)
        monkeypatch.setattr(loop.litellm, "acompletion", fake_acompletion)
        monkeypatch.setattr("crabagent.core.proxy.resolve_llm_proxy", _async_return(""))

        await loop.run_agent(context, "run ping")

        assert len(seen_kwargs) == 2
        from crabagent.core.provider_store import _chatgpt_session_id

        expected_key = _chatgpt_session_id(session_id or context.metadata["_run_id"])
        for call_kwargs in seen_kwargs:
            assert call_kwargs["extra_headers"] == {"session_id": expected_key}
            assert call_kwargs["metadata"] == {"session_id": expected_key}
            assert call_kwargs["prompt_cache_key"] == expected_key
