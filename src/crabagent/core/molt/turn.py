"""Bounded, immutable turn diffs. Never compare past turns to the live workspace."""

from __future__ import annotations

from difflib import unified_diff
from pathlib import Path
from threading import Lock


class TurnChanges:
    def __init__(self, workspace: Path):
        self.lock = Lock()
        self.workspace = workspace.resolve()
        self.files: dict[str, tuple[bytes | None, bytes] | None] = {}
        self.size = 0
        self.incomplete = False

    def record(self, path: Path, old: bytes | None, new: bytes) -> None:
        with self.lock:
            self._record(path, old, new)

    def _record(self, path, old, new):
        try:
            rel = path.relative_to(self.workspace).as_posix()
        except ValueError:
            self.incomplete = True
            return
        if rel not in self.files and len(self.files) >= 80:
            self.incomplete = True
            return
        if path.name.startswith(".env") or path.suffix.lower() in {".pem", ".key", ".p12"}:
            self.files[rel] = None
            return
        previous = self.files.get(rel)
        if rel in self.files:
            if previous is None or previous[1] != old:
                self.files[rel] = None  # Another writer intervened.
                return
            self.size -= len(previous[0] or b"") + len(previous[1])
            old = previous[0]
        size = len(old or b"") + len(new)
        if size > 512000 or self.size + size > 2000000:
            self.files[rel] = None
            return
        self.size += size
        self.files[rel] = old, new

    def freeze(self, snapshot: str | None) -> dict:
        rows = []
        budget = 24000
        for name, pair in self.files.items():
            row = {"file": name}
            if pair is None:
                rows.append(row)
                continue
            old, new = pair
            if old == new:
                continue
            try:
                a, b = [data.decode("utf-8").splitlines(keepends=True) for data in (old or b"", new)]
            except UnicodeDecodeError:
                rows.append(row)
                continue
            if len(a) + len(b) > 20000 or b"\0" in (old or b"") + new:
                rows.append(row)
                continue
            lines = list(unified_diff(a, b, n=2, lineterm=""))[2:]
            text = "\n".join(line.rstrip("\r\n") for line in lines)
            limit = min(8000, budget)
            rows.append(
                dict(
                    row,
                    created=old is None,
                    added=sum(s.startswith("+") for s in lines),
                    removed=sum(s.startswith("-") for s in lines),
                    diff=text[:limit],
                    truncated=len(text) > limit,
                )
            )
            budget -= min(limit, len(text))
        return {"files": rows, "incomplete": self.incomplete, "molt_id": snapshot}
