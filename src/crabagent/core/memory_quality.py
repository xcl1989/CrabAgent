"""Read-only quality scan for automatically extracted memories.

Produces the evidence a human needs to triage legacy rows. It never mutates
anything; deletion stays a user decision made in the Memory page.

Detected issues
---------------
``assistant_behaviour``
    A "preference" that describes what the assistant did or should do rather
    than something the user demonstrated. Heuristic on the content prefix.
``random_key``
    Key carries a hash suffix, i.e. the extractor minted a new key instead of
    refining an existing one. Paired with the nearest same-type neighbour so
    the user can see whether it is a duplicate.
``lesson_overflow``
    An agent holds more than ``LESSON_CAP`` lessons; a reporting threshold, not an eviction policy.
"""

from __future__ import annotations

import asyncio
import re
from collections import defaultdict
from datetime import datetime

from sqlalchemy import select

from crabagent.core.agent import lesson_metrics
from crabagent.core.agent.lesson_dedup import lesson_signature, string_similarity_score
from crabagent.core.database import AgentMemory, async_session_factory

LESSON_CAP = 40
NEIGHBOUR_SIMILARITY = 0.55
DUPLICATE_SIMILARITY = 0.85
MAX_ROWS_PER_TYPE = 2000
MAX_PAIRWISE = 600  # per-bucket guard: larger buckets keep only flagged keys
CONTAINMENT_MIN_BYTES = 40

# Row shapes that need a human look. Two distinct patterns:
#   assistant_behaviour — describes the assistant's conduct, not the user.
#   conditional_rule    — "When X happens, do Y": a stable habit or a one-off
#                         instruction; the report cannot tell, the user can.
_ASSISTANT_PREFIX = re.compile(
    r"^(when\s+(the\s+)?(assistant|ai|agent|model)\b"
    r"|the\s+(assistant|ai|agent|model)\s+(should|must|is\s+expected|will|needs?\s+to)\b"
    r"|(助手|模型|ai)(应|需要|会|必须))",
    re.IGNORECASE,
)
_CONDITIONAL_PREFIX = re.compile(
    r"^(when\s+(the\s+)?user\b|when\s+(a|an|the|asking|preparing|running|working|using|testing)\b|if\s+the\s+user\b)",
    re.IGNORECASE,
)
_RANDOM_SUFFIX = re.compile(r":[0-9a-f]{8,}$")


def classify_preference(content: str) -> str | None:
    """Return the issue kind for a preference row, or ``None`` when it reads
    as a genuine user preference."""
    text = (content or "").strip()
    if not text:
        return None
    if _ASSISTANT_PREFIX.match(text):
        return "assistant_behaviour"
    if _CONDITIONAL_PREFIX.match(text):
        return "conditional_rule"
    return None


def has_random_suffix(key: str) -> bool:
    return bool(_RANDOM_SUFFIX.search(key or ""))


_WORD = re.compile(r"[a-z0-9]{3,}|[\u4e00-\u9fff]{2}")
JACCARD_PREFILTER = 0.15


def _words(text: str) -> set[str]:
    return set(_WORD.findall(text.lower()))


def _nearest(key: str, content: str, pool: list[tuple[str, str]]) -> dict | None:
    """Nearest neighbour by lexical similarity.

    A word-set Jaccard prefilter keeps the O(n·m) ``SequenceMatcher`` for
    plausible pairs only; on the live table this cuts ~32k pairs to a few
    hundred and the whole scan from ~10s to well under a second.
    """
    lowered = content.lower()
    words = _words(lowered)
    lowered_bytes = len(lowered.encode())
    candidates: list[tuple[float, str, str, bool]] = []
    for other_key, other_content in pool:
        if other_key == key:
            continue
        other_lowered = other_content.lower()
        # Byte-based floor: CJK carries ~3 bytes per character, so a character
        # count would silently exclude short Chinese rows from containment.
        contains = (lowered_bytes >= CONTAINMENT_MIN_BYTES
                    and len(other_lowered.encode()) >= CONTAINMENT_MIN_BYTES
                    and (lowered in other_lowered or other_lowered in lowered))
        if contains:
            candidates.append((1.0, other_key, other_lowered, True))
            continue
        other_words = _words(other_lowered)
        if not words or not other_words:
            continue
        jaccard = len(words & other_words) / len(words | other_words)
        if jaccard >= JACCARD_PREFILTER:
            candidates.append((jaccard, other_key, other_lowered, False))
    best, best_score, best_contains = None, 0.0, False
    for _, other_key, other_lowered, contains in candidates:
        score = string_similarity_score(lowered, other_lowered)
        # "same text plus a trailing detail" is the typical extractor duplicate;
        # the substring branch of the similarity helper under-scores it, so
        # treat containment as a duplicate in its own right.
        if score > best_score or (contains and not best_contains):
            best, best_score, best_contains = other_key, score, contains
    if best is None or (best_score < NEIGHBOUR_SIMILARITY and not best_contains):
        return None
    return {"key": best, "similarity": round(best_score, 2),
            "duplicate": best_contains or best_score >= DUPLICATE_SIMILARITY}


async def scan_user_preferences(user_id: int) -> list[dict]:
    async with async_session_factory() as db:
        rows = (await db.execute(
            select(AgentMemory)
            .where(AgentMemory.user_id == user_id, AgentMemory.memory_type == "user_preference")
            .order_by(AgentMemory.updated_at.desc())
            .limit(MAX_ROWS_PER_TYPE)
        )).scalars().all()
    pool = [(r.key, r.content or "") for r in rows]

    findings: list[dict] = []
    for row in rows:
        issues = []
        pref_issue = classify_preference(row.content)
        if pref_issue:
            issues.append(pref_issue)
        if has_random_suffix(row.key):
            issues.append("random_key")
        if not issues:
            continue
        item = {
            "id": row.id,
            "key": row.key,
            "category": row.category or "",
            "content": row.content or "",
            "importance": row.importance,
            "source_session": row.source_session or "",
            "created_at": row.created_at.isoformat() if row.created_at else "",
            "issues": issues,
        }
        if "random_key" in issues:
            item["nearest"] = _nearest(row.key, row.content or "", pool)
        findings.append(item)
    findings.sort(key=lambda f: (-len(f["issues"]), -max(
        (f.get("nearest") or {}).get("similarity", 0.0), f["importance"] or 0.0)))
    return findings


async def _lesson_report(user_id: int) -> tuple[list[dict], list[dict]]:
    async with async_session_factory() as db:
        rows = (await db.execute(
            select(AgentMemory)
            .where(AgentMemory.user_id == user_id, AgentMemory.memory_type == "agent_lesson")
            .order_by(AgentMemory.agent_name, AgentMemory.importance.desc(), AgentMemory.id)
        )).scalars().all()
    by_agent: dict[str, list[AgentMemory]] = defaultdict(list)
    for row in rows:
        by_agent[row.agent_name or ""].append(row)
    overflow = []
    stats = []
    for agent, items in by_agent.items():
        active = [row for row in items if row.recall_policy != "manual"]
        distinct = {(row.workspace_path or "", row.scope or "agent", lesson_signature(row.content))
                    for row in active}
        stats.append(dict(agent=agent, total=len(items), active=len(active), paused=len(items)-len(active),
                          repeats=len(active)-len(distinct), overflow=max(0, len(items)-LESSON_CAP)))
        if len(items) <= LESSON_CAP:
            continue
        for row in items[LESSON_CAP:]:
            overflow.append({
                "id": row.id, "key": row.key, "agent_name": agent, "category": row.category or "",
                "content": row.content or "", "importance": row.importance,
                "access_count": row.access_count or 0,
                "created_at": row.created_at.isoformat() if row.created_at else "",
                "paused": row.recall_policy == "manual", "issues": ["lesson_overflow"],
            })
    return overflow, stats


async def scan_lessons(user_id: int) -> list[dict]:
    return (await _lesson_report(user_id))[0]


async def build_report(user_id: int) -> dict:
    preferences, (lessons, stats), health = await asyncio.gather(
        scan_user_preferences(user_id), _lesson_report(user_id), scan_health(user_id)
    )
    duplicates = [f for f in preferences if (f.get("nearest") or {}).get("duplicate")]
    return {
        "health": health,
        "generated_at": datetime.now().isoformat(timespec="seconds"),
        "summary": {
            "preferences_flagged": len(preferences),
            "assistant_behaviour": sum("assistant_behaviour" in f["issues"] for f in preferences),
            "conditional_rule": sum("conditional_rule" in f["issues"] for f in preferences),
            "random_key": sum("random_key" in f["issues"] for f in preferences),
            "likely_duplicates": len(duplicates),
            "lesson_overflow": len(lessons),
        },
        "preferences": preferences,
        "lessons": lessons,
        "lesson_stats": stats,
        "lesson_writes": lesson_metrics.snapshot(user_id),
        "lesson_threshold": LESSON_CAP,
    }


def _counts() -> dict:
    return dict(
        total=0,
        valid=0,
        legacy=0,
        missing=0,
        invalid=0,
        paused=0,
        replaced=0,
        temporary=0,
        mixed=0,
        pairs=0,
        partial=False,
    )


def _pair_count(vectors: list) -> int | None:
    if len(vectors) < 2:
        return 0
    try:
        import numpy as np
    except ImportError:
        return None
    matrix = np.stack(vectors)
    scores = matrix @ matrix.T
    return int(np.count_nonzero(np.triu(scores >= 0.90, k=1)))


def _health(rows, runtime: dict) -> dict:
    from crabagent.core.agent.memory_lifecycle import classify
    from crabagent.core.memory_embed import _EMBEDDING_DIM, _MODEL_NAME, cosine_similarity
    from crabagent.core.memory_review import _vector

    model = runtime["configured"]
    dim = {
        _MODEL_NAME: _EMBEDDING_DIM,
        "sentence-transformers/paraphrase-multilingual-MiniLM-L12-v2": 384,
        "paraphrase-multilingual-MiniLM-L12-v2": 384,
    }.get(model)
    account = _counts()
    spaces = defaultdict(_counts)
    buckets = defaultdict(list)
    for row, name, blob in rows:
        path = row.workspace_path or ""
        life = classify(row)
        paused = row.recall_policy == "manual"
        if name is None:
            status = "missing"
        elif name != model:
            status = "legacy"
        else:
            try:
                vector = _vector(blob)
                norm = cosine_similarity(vector, vector)
                # Retrieval uses a dot product and assumes unit-normalised vectors.
                valid = (dim is None or len(vector) == dim) and 0.999 <= norm <= 1.001
            except (ValueError, TypeError, ImportError, OverflowError):
                valid = False
            status = "valid" if valid else "invalid"
            if valid and not paused:
                scope = row.scope or ""
                agent = (row.agent_name or "") if scope in ("", "agent") else ""
                bucket = buckets[path, scope, agent, len(vector)]
                if len(bucket) < MAX_PAIRWISE:
                    bucket.append(vector)
                else:
                    account["partial"] = spaces[path]["partial"] = True
        for stats in (account, spaces[path]):
            stats["total"] += 1
            stats[status] += 1
            stats["paused"] += int(paused)
            stats["replaced"] += int(bool(row.replaced_by_uid))
            stats["temporary"] += int(life.kind == "temporary")
            stats["mixed"] += int(life.mixed)
    for (path, *_), vectors in buckets.items():
        pairs = _pair_count(vectors)
        for stats in (account, spaces[path]):
            if pairs is None:
                stats["partial"] = True
            else:
                stats["pairs"] += pairs
    return dict(
        runtime=runtime,
        account=account,
        dimension=dim,
        pair_limit=MAX_PAIRWISE,
        workspaces=[dict(path=path, **counts) for path, counts in sorted(spaces.items()) if path],
    )


async def scan_health(user_id: int) -> dict:
    from crabagent.core.database import MemoryEmbedding as E
    from crabagent.core.memory_embed import runtime_status

    async with async_session_factory() as db:
        rows = (
            await db.execute(
                select(AgentMemory, E.model_name, E.embedding)
                .outerjoin(E, E.memory_id == AgentMemory.id)
                .where(AgentMemory.user_id == user_id)
                .order_by(AgentMemory.id)
            )
        ).all()
    return await asyncio.to_thread(_health, rows, runtime_status())
