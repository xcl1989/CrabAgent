"""Tests for desktop pet monitor summary wording and tool-name normalization."""

from crabagent.serve.api.agent import (
    _format_working_tool_message,
    _normalize_monitor_tool_name,
    _summary_message,
)


def test_acp_execute_long_command_becomes_concise_message():
    raw = (
        "execute:DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer "
        "xcodebuild build -project /Users/xiecongling/Documents/Coding/CrabAgent/ios/App/CrabAgent.xcodeproj "
        "-scheme CrabAgent -configuration Debug -allowProvisioningUpdates"
    )
    assert _format_working_tool_message(raw) == "正在执行命令"
    assert _normalize_monitor_tool_name(raw) == "execute"
    assert _summary_message("working", 1, {"tool_name": raw}) == "正在执行命令"


def test_acp_other_kinds_map_to_friendly_labels():
    assert _format_working_tool_message("read:/Users/foo/bar.swift") == "正在查看文件"
    assert _format_working_tool_message("edit:/Users/foo/bar.swift") == "正在修改文件"
    assert _format_working_tool_message("search:FoundationModels iOS 27.3") == "正在搜索资料"
    assert _format_working_tool_message("fetch:https://example.com/a/b/c") == "正在获取网页"
    assert _format_working_tool_message("think:analyzing") == "正在整理思路"
    assert _format_working_tool_message("other:生成图表") == "正在使用 生成图表"
    assert _format_working_tool_message("other:/very/long/path/with=flags") == "正在处理任务"


def test_builtin_and_mcp_tools_format_cleanly():
    assert _format_working_tool_message("bash") == "正在执行命令"
    assert _format_working_tool_message("office_batch_edit") == "正在编辑文档"
    assert _format_working_tool_message("office_read") == "正在查看文档"
    assert _format_working_tool_message("web_search") == "正在搜索资料"
    assert _format_working_tool_message("macos_click") == "正在操作桌面应用"
    assert _format_working_tool_message("computer_act") == "正在操作共享浏览器"
    assert _format_working_tool_message("delegate_task") == "正在协作处理子任务"
    assert _format_working_tool_message("mcp__lark__send_message") == "正在调用 send_message"
    assert (
        _format_working_tool_message("custom_super_extremely_long_tool_identifier_name")
        == "正在使用 custom_super_extr…"
    )


def test_multi_session_working_ignores_single_tool_name():
    assert _summary_message("working", 2, {"tool_name": "execute:ls"}) == "2 个会话正在执行任务"
