"""Turn file artefacts the external agent *mentions* into things the UI can show.

Antigravity's image tools report what they wrote as prose — typically::

    文件：`earth.jpg`
    路径：`/Users/xie/.gemini/antigravity-cli/brain/<id>/earth.jpg`

—which the chat renders as inline code. The frontend's Markdown renderer already
serves ``![..](/abs/path)`` through the authenticated ``/api/files/image``
endpoint, so rewriting the path into Markdown is all that is needed for the picture
to appear inline: no new event type, no base64 in the database, and the persisted
message stays a plain string.

Kept in its own module (not ``conversation``) because both the conversation mode and
the sub-agent mode need it, and ``conversation`` already imports from ``manager``.
"""

from __future__ import annotations

import json
import os
import re
from pathlib import Path

_IMAGE_SUFFIXES = {".png", ".jpg", ".jpeg", ".gif", ".webp", ".avif", ".bmp"}
_EXT = r"(?:png|jpe?g|gif|webp|avif|bmp)"
_PATH_TOKEN = r"(?:/[\w.\-]+|~)(?:/[\w.\-@+ ]+)*?\." + _EXT
# ``path`` — the agent wraps the path it reports in backticks. The backticks must
# go with it: replacing only the inner path yields `` `![..](..)` ``, i.e. Markdown
# inside inline code, which renders as literal text instead of a picture.
_CODED = re.compile(r"(?<!`)(?P<q>``|`)(?P<path>(?:file://)?" + _PATH_TOKEN + r")(?P=q)(?!`)", re.IGNORECASE)
# A bare path on its own: not preceded by ``]`` / ``)`` / quotes / ``=`` / `` ` ``
# (so an existing ``![alt](path)`` / ``href="path"`` / untouched inline code is left alone) ...
_BARE = re.compile(r"(?<![\w\]\)\"'=`])(?P<path>(?:file://)?" + _PATH_TOKEN + ")", re.IGNORECASE)
# ... and not followed by ``)`` — the tail of Markdown we already produced.
_MARKDOWN_TAIL = re.compile(r"\s*\)")
_FENCE = re.compile(r"^(```|~~~)", re.MULTILINE)


def _looks_like_image_file(path: Path) -> bool:
    try:
        return path.is_file() and path.suffix.lower() in _IMAGE_SUFFIXES
    except OSError:
        return False


def _markdown_for(raw: str) -> str | None:
    """``![name](path)`` when ``raw`` points at an existing image, else ``None``."""
    path = raw[7:] if raw.lower().startswith("file://") else raw
    if not _looks_like_image_file(Path(os.path.expanduser(path))):
        return None
    return f"![{Path(path).name}]({path})"


def _replace_coded(match: re.Match[str]) -> str:
    md = _markdown_for(match.group("path"))
    return md if md is not None else match.group(0)


def _replace_bare(match: re.Match[str]) -> str:
    if _MARKDOWN_TAIL.match(match.string, match.end()):
        return match.group(0)
    md = _markdown_for(match.group("path"))
    return md if md is not None else match.group(0)


def inline_local_images(text: str) -> str:
    """Rewrite local image paths in ``text`` — bare or in inline code — to ``![name](path)``.

    Only paths that exist and have an image extension are rewritten; URLs, missing
    files, non-image files and fenced code blocks are returned untouched.
    ``file://`` URLs are unwrapped to a plain path (the renderer rejects that
    scheme). Idempotent: text that is already Markdown is left as is.
    """
    if not text:
        return text
    lowered = text.lower()
    if not any(ext in lowered for ext in _IMAGE_SUFFIXES):
        return text

    # Fenced blocks are source code the user asked for; never rewrite inside them.
    segments: list[tuple[str, bool]] = []
    cursor = 0
    for m in _FENCE.finditer(text):
        if m.start() < cursor:
            continue
        marker = m.group(1)
        close = re.compile(r"^" + re.escape(marker), re.MULTILINE).search(text, m.end())
        end = close.end() if close else len(text)
        segments.append((text[cursor : m.start()], False))
        segments.append((text[m.start() : end], True))
        cursor = end
    segments.append((text[cursor:], False))

    out: list[str] = []
    for chunk, fenced in segments:
        if fenced or not chunk:
            out.append(chunk)
            continue
        chunk = _CODED.sub(_replace_coded, chunk)
        out.append(_BARE.sub(_replace_bare, chunk))
    return "".join(out)


# How many sub-task titles to list before folding the rest into "+N".
_MAX_SUBTASK_TITLES = 3


def clean_tool_title(title: str) -> str:
    """Human label for an ACP ``tool_call`` title; serialised JSON never reaches the UI.

    Antigravity fills ``title`` with prose for ordinary tools (``"ls -la"``), but for
    its own orchestration tools it serialises the whole task list instead::

        [{"status":"done","title":"Reproduce web crash"},{"status":"pending","title":"Fix it"}]

    Rendered as a card header that is a wall of brackets cut off mid-string. When the
    title parses as JSON we therefore keep only the sub-task titles (``"Reproduce web
    crash / Fix it"``), or fall back to a count when they carry none. Anything that is
    not JSON — i.e. every normal title — is returned unchanged, so ``kind:title``
    naming and the frontend's verb mapping keep working.
    """
    if not title:
        return title
    stripped = title.strip()
    if stripped[:1] not in "[{":
        return title
    try:
        data = json.loads(stripped)
    except (ValueError, TypeError):
        return title

    items = data if isinstance(data, list) else [data]
    names: list[str] = []
    for item in items:
        if not isinstance(item, dict):
            continue
        name = item.get("title") or item.get("name") or item.get("description")
        if isinstance(name, str) and name.strip():
            names.append(name.strip())
    if names:
        shown = " / ".join(names[:_MAX_SUBTASK_TITLES])
        rest = len(names) - _MAX_SUBTASK_TITLES
        return f"{shown} +{rest}" if rest > 0 else shown
    count = len(items)
    return f"{count} 个子任务" if count else title


# A previous bubble shorter than this is a legitimate short answer ("好的。"), not
# a half sentence the agent is about to repeat — leave those alone.
_MIN_REPEATED_PREFIX = 4


def drop_repeated_prefix(text: str, previous: str) -> str:
    """Strip ``previous`` from the start of ``text`` when it is a verbatim prefix.

    agy's orchestration flow can say a half sentence, dispatch a parallel sub-task,
    and then say the whole sentence again::

        bubble 1: "Swift 全部"
        bubble 2: "Swift 全部 118 个测试通过，正在增量编译 iOS App…"

    The second bubble already carries everything the first one said, so the pair
    renders as a stutter. When the new segment *starts with* the whole previous
    bubble we drop that prefix; any other relationship (overlap that is not a
    prefix, a previous bubble too short to be a half sentence) is left untouched,
    so a deliberate recap still reads as one.
    """
    if not text or not previous:
        return text
    prev = previous.strip()
    if len(prev) < _MIN_REPEATED_PREFIX or not text.startswith(prev):
        return text
    rest = text[len(prev) :]
    return rest.lstrip() if rest else text
