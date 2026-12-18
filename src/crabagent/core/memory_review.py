"""Local suggestions from existing vectors. No remote calls or implicit writes."""

import base64
import math

from sqlalchemy import func, select

from crabagent.core.database import AgentMemory as M
from crabagent.core.database import MemoryEmbedding as E
from crabagent.core.memory_embed import cosine_similarity, decode_embedding, get_model_name


def same_scope(row):
    scope = row.scope or ""
    clauses = [
        M.user_id == row.user_id,
        func.coalesce(M.scope, "") == scope,
        func.coalesce(M.workspace_path, "") == (row.workspace_path or ""),
    ]
    if scope in ("", "agent"):
        clauses.append(func.coalesce(M.agent_name, "") == (row.agent_name or ""))
    return clauses


def _vector(blob):
    return decode_embedding(base64.b64decode(blob, validate=True))


async def suggestions(db, row):
    if row.recall_policy == "manual":
        return []
    model = get_model_name()
    blob = await db.scalar(select(E.embedding).where(E.memory_id == row.id, E.model_name == model))
    try:
        vector = _vector(blob) if blob else None
    except (ValueError, TypeError, ImportError):
        vector = None
    stmt = (
        select(M, E.embedding)
        .outerjoin(E, (E.memory_id == M.id) & (E.model_name == model))
        .where(
            *same_scope(row),
            M.id != row.id,
            M.memory_uid.is_not(None),
            func.coalesce(M.recall_policy, "").in_(("", "query_only", "always")),
        )
    )
    if vector is None:
        stmt = stmt.where(M.key == row.key)
    matches = []
    for candidate, encoded in await db.execute(stmt):
        score = None
        if vector is not None and encoded:
            try:
                other = _vector(encoded)
                if len(vector) == len(other):
                    value = cosine_similarity(vector, other)
                    if math.isfinite(value) and -1.001 <= value <= 1.001:
                        score = min(1.0, value)
            except (ValueError, TypeError, ImportError):
                pass
        if row.key == candidate.key or (score is not None and score >= 0.90):
            matches.append((candidate, score))
    matches.sort(key=lambda p: (p[0].key != row.key, -(p[1] or 0), p[0].id))
    return matches[:12]
