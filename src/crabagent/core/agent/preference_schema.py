"""Closed vocabulary for automatically extracted user preferences (P1).

Free-form categories were the root cause of the duplicate explosion: the
extractor invented ~200 one-off tags, ``merge_preference`` bailed out on
``general``, and every candidate minted a fresh ``user_pref:<tag>:<md5>`` key.
This module replaces that with a fixed vocabulary plus an evidence gate, so a
candidate either fits a known bucket with a quotable user statement or is not
written at all.
"""

from __future__ import annotations

import re

# Closed set. The extractor must pick one; anything else is rejected.
CATEGORIES = (
    "language",
    "response_style",
    "code_style",
    "tooling",
    "workflow",
    "delivery_format",
    "safety",
    "collaboration",
    "memory",
    "cost",
    "testing",
    "other",
)

# Accepted evidence, with the importance each one earns. Importance is derived
# rather than model-chosen: the model has no basis for estimating it.
EVIDENCE_KINDS = {
    "standing_rule": 0.8,  # "以后都…" / "from now on" / "always"
    "correction": 0.7,  # user corrects the assistant's behaviour
    "explicit_choice": 0.6,  # user picks between options or rejects one
    "repeated_request": 0.6,  # same ask appears in >=2 user turns
}

# Rejected shapes. Kept as named constants so logs and tests can refer to them.
REJECTED_KINDS = ("assistant_behaviour", "single_instruction", "inferred")

MIN_EVIDENCE_BYTES = 3
MAX_EVIDENCE_CHARS = 300
MIN_CONTENT_BYTES = 12  # ~4 Chinese characters; character counts penalise CJK
MAX_CONTENT_CHARS = 500
MIN_SLUG_CHARS = 3
MAX_SLUG_CHARS = 48

# A slug must identify a subject; these do not.
GENERIC_SLUGS = frozenset(
    {
        "general",
        "misc",
        "other",
        "none",
        "null",
        "miscellaneous",
        "various",
        "preference",
        "preferences",
        "user",
        "userpref",
        "note",
        "notes",
        "tmp",
    }
)

_SLUG_RE = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+)*$")


def derive_importance(kind: str) -> float:
    return EVIDENCE_KINDS.get(kind, 0.6)


def normalize_slug(raw: str) -> str:
    """Reduce a model-proposed subject to a stable kebab-case slug."""
    slug = re.sub(r"[^a-z0-9]+", "-", (raw or "").strip().lower()).strip("-")
    if len(slug) > MAX_SLUG_CHARS:
        slug = slug[:MAX_SLUG_CHARS].rstrip("-")
    return slug


def build_key(slug: str) -> str:
    """The key is the slug alone.

    Category is deliberately excluded: it is model-assigned metadata that can be
    revised, and including it fragmented one subject across rows whenever the
    model picked a different tag (see MEMORY-KEYS.md).
    """
    return f"user_pref:{slug}"


_ONE_OFF = re.compile(
    r"这次|本次|此次|这一?回|临时|暂时|今天|这[个份条张篇]|这一次|本轮|仅此|先帮我|"
    r"\b(?:this (?:time|one|file|task)|just once|today|temporarily|for now)\b",
    re.I,
)
_RULE = re.compile(
    r"以后|今后|始终|一直|一律|总是|每次|永远|默认|通常|偏好|习惯|喜欢|记住|"
    r"请(?:使用|用).{1,12}(?:回复|回答)|\b(?:always|never|prefer|by default|from now on|going forward)\b",
    re.I,
)
_CORRECTION = re.compile(
    r"不是|不对|纠正|改用|改成|应该|不要|别再|别用|禁止|\b(?:instead|stop|no|not|rather|wrong)\b", re.I
)
_CHOICE = re.compile(r"我选|选择|就用|更喜欢|倾向|拒绝|不要用|不用|\b(?:choose|prefer|opt for|reject)\b", re.I)
_REPEATABLE = re.compile(
    r"回复|回答|输出|格式|简洁|简短|语言|注释|先给结论|\b(?:answer|respond|format|concise|reply)\b", re.I
)
_CONSTRAINT = re.compile(
    r"\d|[零一二三四五六七八九十百千万两]+(?:次|天|秒|分|个|条|轮)|不|别|无须|禁止|严禁|避免|不能|仅|只|除非|如果|当|项目|仓库|环境|工作区|前提|"
    r"\b(?:no|not|never|without|avoid|except|only|if|when|unless|project|repo|workspace|before|after)\b|n[’\']t\b",
    re.I,
)


def _supported(sentence: str, evidence: str, content: str, kind: str) -> bool:
    """Require extractive support; a real quote cannot license an invented suffix."""
    if evidence not in sentence or _ONE_OFF.search(sentence) or sentence.strip().endswith(("?", "？")):
        return False
    body = content.rstrip("。.!！")
    source = sentence.strip().rstrip("。.!！")
    if not body or body not in (evidence.rstrip("。.!！"), evidence.rstrip("。.!！").removeprefix("请")):
        return False
    # Don't let a short substring evade a condition or reverse a negation.
    if body != source and (_CONSTRAINT.search(source) or not source.startswith((evidence, "还是" + evidence))):
        return False
    if kind == "repeated_request":
        return bool(_REPEATABLE.search(evidence))
    signal = {"standing_rule": _RULE, "correction": _CORRECTION, "explicit_choice": _CHOICE}[kind]
    return bool(signal.search(evidence))


def safe_refinement(previous: str, incoming: str, result: str | None = None, *, semantic: bool = False) -> bool:
    """Protected facts are immutable. Without a judge require a literal extension."""
    old, new = (s.strip().removesuffix("。") for s in (previous, incoming))
    if not old or not new:
        return False
    if old == new:
        return result is None or result.strip().removesuffix("。") == old
    if _CONSTRAINT.search(old) or _CONSTRAINT.search(new):
        return False
    if not semantic:
        return new.startswith(tuple(old + separator for separator in ("，", "；", ", ", "; ")))
    if result is None:
        return True
    if _CONSTRAINT.search(result):
        return False
    # Reject unrelated rewrites and require new information from the incoming text.
    def terms(text: str) -> set[str]:
        return set(re.findall(r"[a-z]{3,}", text.casefold()))

    if re.search(r"[\u4e00-\u9fff]", old + new):
        # Single shared characters are too weak to justify a Chinese rewrite.
        return result.strip().removesuffix("。") == new and safe_refinement(old, new)
    before, after, output = map(terms, (old, new, result))
    additions = after - before
    return bool(before & output and after & output and (not additions or additions & output))


def validate(candidate: dict, user_turns: list[str] | None = None) -> tuple[dict | None, str]:
    """Return ``(cleaned, reason)``; ``cleaned`` is None when rejected.

    ``reason`` is a short machine-friendly tag used in logs and tests.
    """
    if not isinstance(candidate, dict):
        return None, "not_a_dict"

    content = (candidate.get("content") or "").strip()
    if len(content.encode()) < MIN_CONTENT_BYTES:
        return None, "content_too_short"
    if len(content) > MAX_CONTENT_CHARS:
        return None, "content_too_long"

    kind = (candidate.get("kind") or "").strip().lower()
    if kind in REJECTED_KINDS:
        return None, f"rejected_kind:{kind}"
    if kind not in EVIDENCE_KINDS:
        return None, "unknown_kind"

    evidence = (candidate.get("evidence") or "").strip()
    if len(evidence.encode()) < MIN_EVIDENCE_BYTES:
        return None, "no_evidence"
    if len(evidence) > MAX_EVIDENCE_CHARS:
        return None, "evidence_too_long"

    # The quote must actually occur in what the user said. This is what stops
    # "the assistant did X" from being recorded as a user preference.
    turns = user_turns or []
    if not any(evidence in turn for turn in turns):
        return None, "evidence_not_verbatim"

    category = (candidate.get("category") or "").strip().lower()
    if category not in CATEGORIES:
        return None, f"unknown_category:{category or '<empty>'}"

    slug = normalize_slug(candidate.get("slug") or "")
    if len(slug) < MIN_SLUG_CHARS or not _SLUG_RE.match(slug):
        return None, f"bad_slug:{slug or '<empty>'}"
    if slug in GENERIC_SLUGS:
        return None, f"generic_slug:{slug}"

    count = sum(
        any(
            _supported(sentence, evidence, content, kind)
            for sentence in re.split(r"(?<=[。！？!?\n])|(?<=\.)\s+", turn)
        )
        for turn in turns
    )
    if count < (2 if kind == "repeated_request" else 1):
        return None, "insufficient_support:" + kind

    return {
        "key": build_key(slug),
        "content": content,
        "category": category,
        "slug": slug,
        "kind": kind,
        "evidence": evidence,
        "importance": derive_importance(kind),
    }, "ok"


def parse_blocks(text: str) -> list[dict]:
    """Parse the extractor's block format into raw candidate dicts.

    Accepted line labels (English or Chinese):
        Kind / 类型, Category / 类别, Slug / 主题, Preference / 偏好, Evidence / 依据
    """
    fields = {
        "kind": ("kind", "类型"),
        "category": ("category", "类别"),
        "slug": ("slug", "主题"),
        "content": ("preference", "偏好"),
        "evidence": ("evidence", "依据", "quote", "原文"),
    }
    candidates: list[dict] = []
    for block in (b.strip() for b in text.split("\n\n")):
        if not block:
            continue
        item: dict[str, str] = {}
        for line in block.splitlines():
            if ":" not in line:
                continue
            label, value = line.split(":", 1)
            label = label.strip().lower()
            for name, aliases in fields.items():
                if label in aliases:
                    item[name] = value.strip()
                    break
        if "content" in item:
            candidates.append(item)
    return candidates
