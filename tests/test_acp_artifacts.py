"""Local image paths in the external agent's prose become inline Markdown.

Antigravity reports the file it wrote as ``路径：`/abs/path.jpg` `` — backticks
included. The rewrite has to take the backticks with it, otherwise the Markdown
lands *inside* inline code and renders as literal text (which is exactly what
happened on the first attempt).
"""

from __future__ import annotations

import json
from pathlib import Path

from crabagent.core.acp.artifacts import inline_local_images


def _touch(path: Path) -> str:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(b"\x89PNG")
    return str(path)


def test_backtick_wrapped_path_takes_the_backticks_with_it(tmp_path: Path):
    img = _touch(tmp_path / "brain" / "8520" / "vintage_modern_world_globe_1796374482045.jpg")
    text = (
        "地球仪图片已生成并保存到本地：\n\n"
        f"文件：`vintage_modern_world_globe_1796374482045.jpg`\n"
        f"路径：`{img}`\n\n"
        "这是一张 4:3 写实风格的书桌地球仪照片。如需调整风格可以继续告诉我。"
    )
    out = inline_local_images(text)
    assert f"路径：![vintage_modern_world_globe_1796374482045.jpg]({img})" in out
    assert "`![" not in out, "Markdown must not end up inside inline code"
    # A bare file name without a directory is not a path we can resolve → untouched.
    assert "文件：`vintage_modern_world_globe_1796374482045.jpg`" in out
    assert out.count("![") == 1


def test_bare_absolute_path_becomes_markdown(tmp_path: Path):
    img = _touch(tmp_path / "brain" / "abc" / "earth_from_space.jpg")
    text = f"地球图片已生成并保存到本地：\n\n文件：earth_from_space.jpg\n路径：{img}\n\n如果需要调整风格，告诉我即可。"
    out = inline_local_images(text)
    assert f"![earth_from_space.jpg]({img})" in out
    assert out.count("![") == 1
    assert out.startswith("地球图片已生成并保存到本地：")
    assert out.endswith("告诉我即可。")


def test_double_backtick_and_file_url(tmp_path: Path, monkeypatch):
    home = tmp_path / "home"
    monkeypatch.setenv("HOME", str(home))
    img = _touch(home / ".gemini" / "antigravity-cli" / "brain" / "x" / "a.png")
    out = inline_local_images(f"see ``~/.gemini/antigravity-cli/brain/x/a.png`` and file://{img}")
    assert "![a.png](~/.gemini/antigravity-cli/brain/x/a.png)" in out
    assert f"![a.png]({img})" in out
    assert "`" not in out


def test_missing_or_non_image_files_are_left_alone(tmp_path: Path):
    missing = tmp_path / "nope.jpg"
    txt = _touch(tmp_path / "notes.jpg.txt")  # .txt suffix → not an image
    for src in (f"{missing} {txt}", f"`{missing}`"):
        assert inline_local_images(src) == src


def test_already_markdown_is_not_double_wrapped(tmp_path: Path):
    img = _touch(tmp_path / "a.jpg")
    src = f"![a.jpg]({img})"
    assert inline_local_images(src) == src
    # Idempotent on our own output.
    once = inline_local_images(f"路径：`{img}`")
    assert inline_local_images(once) == once


def test_remote_urls_and_schemes_are_untouched(tmp_path: Path):
    _touch(tmp_path / "a.jpg")
    for src in (
        "https://example.com/a.jpg",
        "http://example.com/path/a.png?x=1",
        "![x](https://example.com/a.jpg)",
    ):
        assert inline_local_images(src) == src


def test_path_with_spaces(tmp_path: Path):
    img = _touch(tmp_path / "my images" / "earth 2.png")
    out = inline_local_images(f"路径：`{img}`")
    assert f"![earth 2.png]({img})" in out


def test_fenced_code_blocks_are_never_rewritten(tmp_path: Path):
    img = _touch(tmp_path / "a.jpg")
    src = f"before\n```bash\nopen {img}\n```\nafter"
    assert inline_local_images(src) == src
    src2 = f"~~~\n`{img}`\n~~~"
    assert inline_local_images(src2) == src2
    # An unterminated fence protects the rest of the text rather than crashing.
    assert inline_local_images(f"```python\nprint('{img}')") == f"```python\nprint('{img}')"


def test_extension_check_uses_suffix_not_substring(tmp_path: Path):
    assert inline_local_images("see /etc/a.jpg.conf") == "see /etc/a.jpg.conf"


def test_empty_and_plain_text(tmp_path: Path):
    assert inline_local_images("") == ""
    assert inline_local_images("hello world") == "hello world"


# ── agy usage parsing ──────────────────────────────────────────────────────────

_AGY_USAGE = """Gemini Models\tWeekly Limit Remaining\t98%\t2026-12-11T02:38:30Z
Gemini Models\tFive Hour Limit Remaining\t96%\t2026-12-04T12:38:30Z
Claude and GPT models\tWeekly Limit Remaining\t100%\t1970-01-01T00:00:00Z
Claude and GPT models\tFive Hour Limit Remaining\t100%\t1970-01-01T00:00:00Z
"""


def test_parse_usage_groups_by_pool_and_window():
    from crabagent.core.acp.manager import parse_usage_output

    windows = parse_usage_output(_AGY_USAGE)
    assert [(w["pool"], w["kind"], w["remaining_percent"]) for w in windows] == [
        ("Gemini Models", "weekly", 98),
        ("Gemini Models", "five_hour", 96),
        ("Claude and GPT models", "weekly", 100),
        ("Claude and GPT models", "five_hour", 100),
    ]
    # 1970 sentinel → no reset scheduled.
    assert windows[0]["resets_at"] == "2026-12-11T02:38:30Z"
    assert windows[2]["resets_at"] is None


def test_parse_usage_handles_used_labels_and_junk():
    from crabagent.core.acp.manager import parse_usage_output

    out = parse_usage_output("Pool\tWeekly Limit Used\t25%\t2026-12-11T00:00:00Z\nnoise\nPool\tX\tnot-a-percent\t\n")
    assert out == [
        {
            "pool": "Pool",
            "label": "Weekly Limit Used",
            "kind": "weekly",
            "remaining_percent": 75,
            "resets_at": "2026-12-11T00:00:00Z",
        }
    ]
    assert parse_usage_output("") == []


# ── tool title / repeated prefix (display clean-up) ──────────────────────────


def test_clean_tool_title_extracts_subtask_names_from_json():
    """Regression: agy's orchestration tools serialise the task list into ``title``;
    the card header showed ``[{"status":"done","title":"Reproduce web`` cut mid-string."""
    from crabagent.core.acp.artifacts import clean_tool_title

    raw = '[{"status":"done","title":"Reproduce web crash"},{"status":"pending","title":"Fix it"}]'
    assert clean_tool_title(raw) == "Reproduce web crash / Fix it"


def test_clean_tool_title_folds_long_task_lists_and_counts_nameless_ones():
    from crabagent.core.acp.artifacts import clean_tool_title

    many = json.dumps([{"title": f"step {i}"} for i in range(5)])
    assert clean_tool_title(many) == "step 0 / step 1 / step 2 +2"
    assert clean_tool_title('[{"status":"done"},{"status":"pending"}]') == "2 个子任务"
    assert clean_tool_title('{"title":"single object"}') == "single object"


def test_clean_tool_title_leaves_prose_and_junk_alone():
    from crabagent.core.acp.artifacts import clean_tool_title

    assert clean_tool_title("ls -la") == "ls -la"
    assert clean_tool_title("Build CrabAgent iOS app for iPhone") == "Build CrabAgent iOS app for iPhone"
    assert clean_tool_title("") == ""
    # Starts like JSON but does not parse: show it verbatim rather than hiding it.
    assert clean_tool_title('[{"status":"done","title":"Reproduce web') == '[{"status":"done","title":"Reproduce web'


def test_drop_repeated_prefix_strips_a_half_sentence_said_twice():
    """Regression: "Swift 全部" → tool card → "Swift 全部 118 个测试通过…" rendered as
    a stutter; the second bubble already contained everything the first one said."""
    from crabagent.core.acp.artifacts import drop_repeated_prefix

    prev = "Swift 全部"
    full = "Swift 全部 118 个测试通过，正在增量编译 iOS App。"
    assert drop_repeated_prefix(full, prev) == "118 个测试通过，正在增量编译 iOS App。"


def test_drop_repeated_prefix_keeps_legitimate_text():
    from crabagent.core.acp.artifacts import drop_repeated_prefix

    # Not a prefix → a deliberate recap stays intact.
    assert drop_repeated_prefix("B", "A") == "B"
    # Too short to be a half sentence → a short answer is never eaten.
    assert drop_repeated_prefix("好的，这就开始", "好的") == "好的，这就开始"
    assert drop_repeated_prefix("anything", "") == "anything"
    assert drop_repeated_prefix("", "prev") == ""
    # Identical text has nothing left to say: keep it rather than blanking the bubble.
    assert drop_repeated_prefix("Swift 全部", "Swift 全部") == "Swift 全部"
