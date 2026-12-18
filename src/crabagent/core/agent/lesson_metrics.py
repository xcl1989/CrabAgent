"""Account-local counters for automatic lesson decisions, reset on process restart."""

from collections import Counter, defaultdict
from threading import Lock

_FIELDS = ("added", "distinct", "duplicate", "invalid", "protected")
_counts: dict[int, Counter] = defaultdict(Counter)
_lock = Lock()


def record(user_id: int, decision: str) -> None:
    if user_id:
        with _lock:
            _counts[user_id][decision] += 1


def snapshot(user_id: int) -> dict[str, int]:
    with _lock:
        counts = _counts.get(user_id, {})
        return {key: counts.get(key, 0) for key in _FIELDS}
