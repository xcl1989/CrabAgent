"""端到端验证修复后的 gemini 订阅链路：正文、思考、工具调用、usage。

用法：python3 scripts/verify_gemini_stream_e2e.py
"""

import asyncio
import json
import logging
import sys

sys.path.insert(0, "src")

logging.basicConfig(level=logging.WARNING)

from crabagent.core.gemini_subscription.converter import stream_chat  # noqa: E402

TOOLS = [
    {
        "type": "function",
        "function": {
            "name": "get_weather",
            "description": "查询指定城市的当前天气",
            "parameters": {
                "type": "object",
                "properties": {"city": {"type": "string", "description": "城市名"}},
                "required": ["city"],
            },
        },
    }
]


async def run(label: str, messages: list[dict], tools, effort) -> None:
    print(f"\n===== {label} | effort={effort!r} =====")
    text = reasoning = ""
    tool_calls: list = []
    finish = None
    usage = None
    n = 0
    async for ch in stream_chat("gemini-4-neon", messages, tools, session_id=f"e2e-{label}", reasoning_effort=effort):
        n += 1
        if ch.usage:
            usage = ch.usage
        if not ch.choices:
            continue
        d = ch.choices[0].delta
        if d.content:
            text += d.content
        if d.reasoning_content:
            reasoning += d.reasoning_content
        if d.tool_calls:
            tool_calls.extend(d.tool_calls)
        if ch.choices[0].finish_reason:
            finish = ch.choices[0].finish_reason
    print(f"chunks={n} finish={finish}")
    print(f"text={text!r}")
    print(f"reasoning={reasoning[:120]!r} (len={len(reasoning)})")
    for tc in tool_calls:
        print(f"tool_call: {tc.function.name} {tc.function.arguments}")
    print(f"usage={usage}")
    assert usage is not None, "usage 缺失"
    assert finish in ("stop", "tool_calls"), f"异常 finish_reason={finish}"


async def main() -> None:
    await run("plain", [{"role": "user", "content": "你好"}], None, None)
    await run("plain-medium", [{"role": "user", "content": "用一句话介绍你自己"}], None, "medium")
    await run("tool", [{"role": "user", "content": "北京现在天气怎么样？请调用工具查询。"}], TOOLS, "medium")
    # 多轮：把工具结果回传，看模型能否收尾
    await run(
        "tool-followup",
        [
            {"role": "user", "content": "北京现在天气怎么样？请调用工具查询。"},
            {
                "role": "assistant",
                "content": "",
                "tool_calls": [
                    {
                        "id": "call_e2e_1",
                        "type": "function",
                        "function": {"name": "get_weather", "arguments": json.dumps({"city": "北京"})},
                    }
                ],
            },
            {"role": "tool", "tool_call_id": "call_e2e_1", "name": "get_weather", "content": "晴，12°C，西北风 3 级"},
        ],
        TOOLS,
        "medium",
    )
    print("\n✅ E2E 全部通过")


if __name__ == "__main__":
    asyncio.run(main())
