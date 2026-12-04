"""Repair stats rows written by CrabAgent ≤ 0.20.0 for ACP conversation turns.

Those rows mapped agy's ``inputTokens`` (the turn's *uncached* input) onto
``total_prompt`` as if it were OpenAI's prompt_tokens, so ``total_non_cached``
went negative and ``total_consumed`` was wrong. Every raw value is still in the
row, so the fix is a pure recomputation:

    total_prompt     = old total_prompt + total_cached
    total_non_cached = old total_prompt
    total_consumed   = old total_prompt + total_completion

``tokens`` (agy's context-window occupancy) and completion/reasoning are already
correct and untouched. Rows are only rewritten when the identity
``tokens == prompt + output`` holds after the fix, so nothing else is touched.

Usage: python3 scripts/fix_acp_stats_usage.py [--db PATH] [--dry-run]
"""

from __future__ import annotations

import argparse
import json
import sqlite3
import sys
from pathlib import Path

DEFAULT_DB = Path.home() / ".crabagent" / "crabagent.db"


def fix_row(raw: str) -> tuple[str | None, str]:
    """Return (new_json or None, reason)."""
    try:
        d = json.loads(raw)
    except Exception:
        return None, "not json"
    keys = ("tokens", "total_prompt", "total_cached", "total_non_cached", "total_completion", "total_consumed")
    if not all(isinstance(d.get(k), int) for k in keys):
        return None, "not a stats row"
    if d["total_non_cached"] >= 0 and d["tokens"] == d["total_prompt"] + d["total_completion"]:
        return None, "already consistent"
    new_prompt = d["total_prompt"] + d["total_cached"]
    new_consumed = d["total_prompt"] + d["total_completion"]
    if d["tokens"] != new_prompt + d["total_completion"]:
        return None, f"identity does not hold ({d['tokens']} != {new_prompt}+{d['total_completion']}) — left untouched"
    d["total_prompt"] = new_prompt
    d["total_non_cached"] = d["total_prompt"] - d["total_cached"]
    d["total_consumed"] = new_consumed
    return json.dumps(d, ensure_ascii=False), "fixed"


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--db", default=str(DEFAULT_DB))
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()

    conn = sqlite3.connect(args.db)
    rows = conn.execute(
        "SELECT id, content FROM messages WHERE role='stats' AND content LIKE '%\"model\": \"gemini-%'"
    ).fetchall()
    fixed = skipped = 0
    for mid, raw in rows:
        new, reason = fix_row(raw)
        if new is None:
            if "already" not in reason:
                skipped += 1
                print(f"  skip {mid}: {reason}")
            continue
        print(f"  fix  {mid}: {reason}")
        if not args.dry_run:
            conn.execute("UPDATE messages SET content=? WHERE id=?", (new, mid))
        fixed += 1
    if not args.dry_run:
        conn.commit()
    suffix = " (dry run)" if args.dry_run else ""
    print(f"\n{fixed} fixed, {skipped} skipped, {len(rows)} ACP stats rows scanned{suffix}")
    conn.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
