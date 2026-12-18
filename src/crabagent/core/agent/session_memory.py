"""Persisted user-turn memory batches and fail-closed transport admission."""

from __future__ import annotations

import asyncio
import json
import logging
import threading
from collections import OrderedDict
from dataclasses import dataclass, field

from sqlalchemy import func, select, text

from crabagent.core.agent.memory_lifecycle import classify
from crabagent.core.agent.memory_ranking import _normalize_query, _terms, fuse, intent_pool, rank_keywords
from crabagent.core.config import settings
from crabagent.core.database import AgentMemory as Source
from crabagent.core.database import Conversation, Message, _memory_visible, async_session_factory
from crabagent.core.database import ConversationMemoryAnchor as Anchor
from crabagent.core.database import ConversationMemoryInjection as Snapshot

logger = logging.getLogger(__name__)
ANCHOR_ID = "_session_memory_anchor"
TURN_BUDGET = 6000
ITEM_BUDGET = 2400


async def _vector_hits(visible, query: str, limit: int, excluded: set[str]) -> dict[str, float]:
    """Semantic recall over pre-computed embeddings → ``{memory_uid: similarity}``.

    Returns an empty mapping when the embedding model or vectors are
    unavailable so keyword ranking keeps working on its own.
    """
    from crabagent.core.database import agent_memory_vector_candidates

    try:
        rows = await agent_memory_vector_candidates(query, limit * 3, visible=visible)
    except Exception:
        logger.debug("vector recall unavailable", exc_info=True)
        return {}
    return {
        row["memory_uid"]: row["similarity"] for row in rows if row["memory_uid"] and row["memory_uid"] not in excluded
    }


_TERMS_CACHE_MAX = 4096
_TERMS_CACHE: OrderedDict[tuple[str, int], frozenset[str]] = OrderedDict()
_TERMS_CACHE_LOCK = threading.Lock()


def _source_terms(source) -> frozenset[str]:
    """Tokenise *source* once per ``(memory_uid, content_revision)``.

    ``content_revision`` is bumped by SQLite trigger whenever ``key`` or
    ``content`` changes, so cached token sets never go stale.
    """
    uid = getattr(source, "memory_uid", None)
    rev = getattr(source, "content_revision", None)
    if uid and isinstance(rev, int):
        cache_key = (uid, rev)
        with _TERMS_CACHE_LOCK:
            cached = _TERMS_CACHE.get(cache_key)
            if cached is not None:
                _TERMS_CACHE.move_to_end(cache_key)
                return cached
        tokens = frozenset(_terms(f"{source.key or ''} {source.content or ''}"[:4096]))
        with _TERMS_CACHE_LOCK:
            _TERMS_CACHE[cache_key] = tokens
            if len(_TERMS_CACHE) > _TERMS_CACHE_MAX:
                _TERMS_CACHE.popitem(last=False)
        return tokens
    return frozenset(_terms(f"{source.key or ''} {source.content or ''}"[:4096]))


def _rank_keyword_candidates(pool, query, excluded, workspace, limit):
    return rank_keywords(pool, query, excluded, workspace, limit, _source_terms)


def _encoded(data: dict) -> str:
    return json.dumps(data, ensure_ascii=False, separators=(",", ":")).replace("<", r"\u003c").replace(">", r"\u003e")


def _cost(payload: str) -> int:
    return len(payload.encode("utf-8")) + 4


@dataclass
class SessionMemory:
    user_id: int
    conversation_id: int
    branch_id: str
    workspace: str
    pending: set[int] = field(default_factory=set)

    def _branch(self, model):
        return model.conversation_id == self.conversation_id, model.branch_id == self.branch_id

    def _visible(self, agent):
        return (
            Source.user_id == self.user_id,
            _memory_visible(self.workspace, agent),
            func.coalesce(Source.recall_policy, "").in_(("", "always", "query_only")),
        )

    async def _batches(self, db, ids, agent):
        return (
            await db.execute(
                select(Snapshot, Source, Anchor)
                .join(Source, Source.memory_uid == Snapshot.memory_uid)
                .join(
                    Anchor,
                    (Anchor.anchor_message_id == Snapshot.anchor_message_id)
                    & (Anchor.conversation_id == Snapshot.conversation_id)
                    & (Anchor.branch_id == Snapshot.branch_id),
                )
                .join(Message, Message.id == Snapshot.anchor_message_id)
                .join(Conversation, Conversation.id == Message.conversation_id)
                .where(
                    *self._branch(Snapshot),
                    *self._branch(Message),
                    Message.role == "user",
                    Message.compressed.is_(False),
                    Conversation.user_id == self.user_id,
                    Snapshot.anchor_message_id.in_(ids),
                    Snapshot.visibility_epoch == Source.visibility_epoch,
                    Snapshot.render_version == 1,
                    *self._visible(agent),
                )
                .order_by(Message.sequence, Message.id, Snapshot.ordinal, Snapshot.memory_uid)
            )
        ).all()

    async def _ranked(self, db, query, agent, excluded, *, trace=None, lessons_only=False):
        limit = max(0, min(4, settings.memory_max_inject))
        if not limit:
            return []
        query = _normalize_query(query)
        visible = self._visible(agent)
        if lessons_only:
            visible += (Source.memory_type.in_(("lesson", "agent_lesson")),)
        stmt = select(Source).where(*visible, Source.memory_uid.is_not(None))
        candidates = await db.stream_scalars(stmt.execution_options(yield_per=64))
        pool: dict[str, Source] = {}
        try:
            async for source in candidates:
                if not source.memory_uid:
                    continue
                pool[source.memory_uid] = source
        finally:
            await candidates.close()
        pool = await asyncio.to_thread(intent_pool, pool, query)
        # Run jieba tokenization, corpus DF, and per-candidate ranking off the
        # asyncio event loop so cold jieba dictionary loads never stall HTTP/SSE.
        query_terms, ranked = await asyncio.to_thread(
            _rank_keyword_candidates,
            pool,
            query,
            excluded,
            self.workspace,
            limit,
        )
        vector = await _vector_hits(visible, query, limit, excluded) if query_terms and pool else {}
        return fuse(pool, ranked, vector, self.workspace, limit, settings.memory_vector_threshold, trace=trace)

    @classmethod
    def _budgeted(cls, ranked, remaining):
        for source in ranked:
            payload = cls._excerpt(source, min(ITEM_BUDGET, remaining))
            if payload is not None:
                remaining -= _cost(payload)
                yield source, payload

    async def fresh_turn(self, db, query, agent, *, trace=None, lessons_only=False):
        """Read-only first-turn selection without anchors, receipts or access updates."""
        if not settings.memory_auto_recall or not query.strip():
            return []
        ranked = await self._ranked(db, query, agent, set(), trace=trace, lessons_only=lessons_only)
        return list(self._budgeted(ranked, TURN_BUDGET))

    async def prepare(self, anchor_id: int, query: str, historical: set[int], agent: str) -> bool:
        try:
            async with async_session_factory() as db:
                rows = await self._batches(db, historical, agent) if historical else []
                active = [
                    snap
                    for snap, source, batch in rows
                    if snap.content_revision == source.content_revision
                    and (
                        snap.admitted or (not batch.first_admission_recorded and snap.anchor_message_id in self.pending)
                    )
                ]
                remaining = min(TURN_BUDGET, 20000 - sum(snap.token_count_estimate for snap in active))
                if remaining <= 0:
                    return False
                ranked = await self._ranked(db, query, agent, {snap.memory_uid for snap in active})
            selected = list(self._budgeted(ranked, remaining))
            if not selected:
                return False
            async with async_session_factory() as db:
                await db.execute(text("BEGIN IMMEDIATE"))
                anchor = await db.scalar(
                    select(Message.id)
                    .join(Conversation, Conversation.id == Message.conversation_id)
                    .where(
                        Message.id == anchor_id,
                        *self._branch(Message),
                        Message.role == "user",
                        Message.compressed.is_(False),
                        Conversation.user_id == self.user_id,
                    )
                )
                if anchor is None or await db.get(Anchor, (self.conversation_id, self.branch_id, anchor_id)):
                    return False
                current = {
                    uid: (revision, epoch)
                    for uid, revision, epoch in await db.execute(
                        select(Source.memory_uid, Source.content_revision, Source.visibility_epoch).where(
                            *self._visible(agent), Source.memory_uid.in_([r.memory_uid for r, _ in selected])
                        )
                    )
                }
                selected = [
                    (r, value)
                    for r, value in selected
                    if current.get(r.memory_uid) == (r.content_revision, r.visibility_epoch)
                ]
                if not selected:
                    return False
                db.add(
                    Anchor(conversation_id=self.conversation_id, branch_id=self.branch_id, anchor_message_id=anchor_id)
                )
                for ordinal, (source, payload) in enumerate(selected):
                    db.add(
                        Snapshot(
                            conversation_id=self.conversation_id,
                            branch_id=self.branch_id,
                            anchor_message_id=anchor_id,
                            memory_uid=source.memory_uid,
                            content_revision=source.content_revision,
                            visibility_epoch=source.visibility_epoch,
                            ordinal=ordinal,
                            snapshot_payload=payload,
                            token_count_estimate=_cost(payload),
                        )
                    )
                await db.commit()
            self.pending.add(anchor_id)
            return True
        except Exception:
            logger.warning("Session memory preparation failed; using original turn", exc_info=True)
            return False

    @staticmethod
    def _payload(source):
        data = {
            "id": source.memory_uid,
            "revision": source.content_revision,
            "key": source.key,
            "content": source.content or "",
        }
        life = classify(source)
        if life.mixed or life.kind == "temporary":
            data["status_hint"] = "历史记录中的进度或状态可能已变，先核实当前情况。"
            if life.age_days is not None:
                data["record_created"] = source.created_at.date().isoformat()
        return _encoded(data)

    async def receipts(self, db, ids, agent):
        """Return visible, admitted titles without exposing the snapshot bodies.

        Each entry is ``{key, summary, memory_type}`` so the UI can show *what*
        was injected (digest, type badge) instead of a bare key.  Only the
        stored one-line ``summary`` is exposed — never the injected body, which
        may contain content the user did not ask to surface.
        """
        if not ids:
            return {}
        receipts: dict[int, list[dict]] = {}
        for snap, source, _ in await self._batches(db, ids, agent):
            if snap.admitted and snap.content_revision == source.content_revision:
                payload = json.loads(snap.snapshot_payload)
                key = payload.get("key")
                if not isinstance(key, str):
                    continue
                receipts.setdefault(snap.anchor_message_id, []).append(
                    {
                        "key": key,
                        "summary": (getattr(source, "summary", "") or "").strip(),
                        "memory_type": source.memory_type or "",
                    }
                )
        return receipts

    @classmethod
    def _excerpt(cls, source, budget):
        payload = cls._payload(source)
        if _cost(payload) <= budget:
            return payload
        data = json.loads(payload)
        content = data.pop("content") or ""
        data["truncated"] = True
        low, high = 0, len(content)
        while low < high:
            mid = (low + high + 1) // 2
            if _cost(_encoded(dict(data, content=content[:mid]))) <= budget:
                low = mid
            else:
                high = mid - 1
        return _encoded(dict(data, content=content[:low])) if low else None

    async def complete(self, ids, agent, retry, build, send):
        """Check, record admission and enqueue under SQLite's writer lock."""
        limit = retry.allowed
        task = None
        try:
            async with async_session_factory() as db:
                await db.execute(text("BEGIN IMMEDIATE"))
                rows = await self._batches(db, ids, agent)
                fresh = self.pending & ids
                first = set()
                for anchor_id in fresh:
                    anchor = await db.get(Anchor, (self.conversation_id, self.branch_id, anchor_id))
                    if anchor and not anchor.first_admission_recorded:
                        anchor.first_admission_recorded = True
                        first.add(anchor_id)
                eligible = [
                    (snap, source)
                    for snap, source, _ in rows
                    if snap.content_revision == source.content_revision
                    and (snap.admitted or (snap.anchor_message_id in first and limit is None))
                    and (limit is None or (snap.anchor_message_id, snap.memory_uid) in limit)
                ]
                blocks = {}
                receipts: dict[int, list[dict]] = {}
                retry.allowed = set()
                for snap, source in eligible:
                    if snap.anchor_message_id in first:
                        snap.admitted = True
                        source.access_count = (source.access_count or 0) + 1
                    retry.allowed.add((snap.anchor_message_id, snap.memory_uid))
                    blocks.setdefault(snap.anchor_message_id, []).append(snap.snapshot_payload)
                    key = source.key
                    try:
                        payload_data = json.loads(snap.snapshot_payload)
                        if isinstance(payload_data, dict) and isinstance(payload_data.get("key"), str):
                            key = payload_data["key"]
                    except (ValueError, TypeError):
                        pass
                    if isinstance(key, str) and key:
                        receipts.setdefault(snap.anchor_message_id, []).append(
                            {
                                "key": key,
                                "summary": (getattr(source, "summary", "") or "").strip(),
                                "memory_type": source.memory_type or "",
                            }
                        )
                retry.receipts = receipts
                # Flush before enqueue: if the write fails, no snapshot is handed off.
                await db.flush()
                task = asyncio.create_task(send(build(blocks)))
                self.pending.difference_update(fresh)
                await db.commit()
        except asyncio.CancelledError:
            if task is not None:
                task.cancel()
            raise
        except Exception:
            if task is not None:
                return await task
            logger.warning("Session memory admission failed; sending without snapshots", exc_info=True)
            retry.allowed = set()
            retry.receipts = {}
            self.pending.difference_update(ids)
            return await send(build({}))
        return await task


@dataclass
class Admission:
    allowed: set[tuple[int, str]] | None = None
    receipts: dict[int, list[dict]] = field(default_factory=dict)
