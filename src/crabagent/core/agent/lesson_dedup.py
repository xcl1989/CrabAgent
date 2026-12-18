from __future__ import annotations

import re
from difflib import SequenceMatcher

_WRITE_ONLY_PATTERNS = [
    re.compile(r"^(?:the .{1,32} detail is the most distinctive:|the distinct element here:)", re.I),
    re.compile(r"^\d+\. .*\bmaybe previously\b.*\bthis suggests the lesson:", re.I),
    re.compile(r"^(?:possible lesson:|hmm, is that specific enough|actually, the output explicitly notes)", re.I),
    re.compile(r"^when .*`pip install [^`]+$", re.I),
    re.compile(r"^(?:none|skip|n/a|todo|ok|when|if|待定|无|暂无)[。.!]?$", re.I),
    re.compile(r"^slug:\s*something like\b", re.I),
    re.compile(r"^category:\s*(?:general|code)\s*(?:\(|$)", re.I),
    re.compile(r"^(?:actually, wait\s*[—-]|let me pick something specific:|another: when\b|another possible$)", re.I),
    re.compile(r"^(?:\d+\.\s*)?(?:for|when)\b[^,\n]*,$", re.I),
    re.compile(r"^when\s+`[^`]+$", re.I),
    re.compile(r"^when (?:a|the) (?:\w+ ){0,3}mirror \([^()]+\)$", re.I),
]

_META_LESSON_PATTERNS = [
    re.compile(
        r"^(?:[-*]\s*)?(?:alternatively[,:]|another angle:|candidate:|or:|"
        r"the lesson (?:could|might) be|候选经验[：:])",
        re.I,
    ),
    re.compile(r"</?think>|<｜(?:begin|end)▁of▁thinking｜>", re.I),
    re.compile(r"^\{one sentence of actionable advice\}\"?$", re.IGNORECASE),
    re.compile(
        r"^(we are given:|we are asked to extract one concrete lesson|the user wants to extract one concrete lesson)",
        re.IGNORECASE,
    ),
    re.compile(r"^我们需要?从提供的.?completed task.?中提取", re.IGNORECASE),
    re.compile(r"^我们需要?(分析|提取).*(教训|lesson)", re.IGNORECASE),
    re.compile(r"^(thinking\.|we need to extract one concrete lesson)", re.IGNORECASE),
    re.compile(r"^1\.\s+\*\*analyze the request:\*\*", re.IGNORECASE),
]


def normalize_lesson_text(text: str) -> str:
    """Normalize lesson text before duplicate comparison."""
    return " ".join((text or "").lower().split())


def looks_like_meta_lesson(text: str) -> bool:
    """Detect analysis traces and placeholders that should never be persisted."""
    content = (text or "").strip()
    if not content:
        return True
    return any(pattern.search(content) for pattern in _META_LESSON_PATTERNS)


def reject_lesson_write(text: str) -> bool:
    """Reject generation debris without changing recall of previously reviewed rows."""
    content = (text or "").strip()
    return (
        looks_like_meta_lesson(content)
        or not any(ch.isalnum() for ch in content)
        or any(pattern.search(content) for pattern in _WRITE_ONLY_PATTERNS)
    )


def string_similarity_score(left: str, right: str) -> float:
    """Fast lexical similarity used before the more expensive embedding check."""
    if not left or not right:
        return 0.0
    if left == right:
        return 1.0
    if left in right or right in left:
        return min(len(left), len(right)) / max(len(left), len(right))
    return SequenceMatcher(None, left, right).ratio()


async def embedding_similarity_score(left: str, right: str) -> float:
    """Semantic similarity fallback when lexical matching is inconclusive."""
    from crabagent.core.memory_embed import cosine_similarity, encode_query

    left_vec = await encode_query(left)
    if left_vec is None:
        return 0.0
    right_vec = await encode_query(right)
    if right_vec is None:
        return 0.0
    return cosine_similarity(left_vec, right_vec)


# Only accept complete statements. Unknown qualifiers, commands, arguments and
# additional checks fall back to the ordinary signature, not a fuzzy match.
_DEV_INSTALL = r"`pip install -e (?:'\.\[dev\]'|\"\.\[dev\]\")`"
_EN_INSTALL = rf"(?:run|execute) {_DEV_INSTALL} (?:from|against) the official PyPI index"
_ZH_INSTALL = rf"从\s*PyPI\s*官方源\s*(?:执行|运行)\s*{_DEV_INSTALL}"
_PACKAGING = re.compile(
    rf"(?:(?:Before packaging, (?:first )?|When packaging, first ){_EN_INSTALL}"
    rf"|(?:Run|Execute) {_DEV_INSTALL} (?:from|against) the official PyPI index before packaging)\.?"
    rf"|(?:打包前[，,]?\s*先?{_ZH_INSTALL}|{_ZH_INSTALL}\s*[，,](?:然后|再)打包)"
)


def lesson_signature(text: str) -> str:
    """Fold prose variants, never case-fold commands, paths or version numbers."""
    text = text.strip().rstrip("。")
    if "\n" in text or text.count("`") % 2:
        return text
    parts = text.split("`")
    for i in range(0, len(parts), 2):
        prose = re.sub(r"(?<=[\u4e00-\u9fff]) +(?=[\u4e00-\u9fff])", "", parts[i])
        prose = re.sub(r"[，,]\s*(?:然后|接着|再)(?=构建|打包|安装|复制|执行)", "，再", prose)
        prose = re.sub(r"(?<=从)(?:官方 PyPI 源|官方PyPI源|PyPI 官方源)", "PyPI官方源", prose)
        prose = re.sub(r"\b(?:and then|followed by)\b", "then", prose)
        prose = re.sub(r"\bofficial PyPI (?:index|source)\b", "official PyPI index", prose)
        parts[i] = prose
    normalized = "`".join(parts)
    if "pip install -e" in normalized and _PACKAGING.fullmatch(normalized):
        return "Before packaging, run `pip install -e '.[dev]'` from the official PyPI index."
    return normalized
