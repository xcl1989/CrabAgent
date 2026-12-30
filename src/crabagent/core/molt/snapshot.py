from __future__ import annotations

import asyncio
import logging
import shutil
import time as _time

logger = logging.getLogger(__name__)

_next_seq: int = 0


def _molt_id() -> str:
    """Return a unique molt ID using timestamp + counter to survive server restarts."""
    global _next_seq
    _next_seq += 1
    ts = _time.time_ns() // 1000  # microseconds
    return f"molt_{ts}_{_next_seq:04d}"


async def take_snapshot(context, filepaths: list[str], description: str = "") -> dict | None:
    workspace = context.workspace.resolve()
    mid = _molt_id()
    md = workspace / ".crabagent" / "molts" / mid
    try:
        md.mkdir(parents=True, exist_ok=True)
    except OSError:
        logger.warning("Cannot create molt directory %s (read-only filesystem)", md)
        return None

    is_git = (workspace / ".git").exists()
    saved_files: list[str] = []
    method = "copy"

    if is_git:
        try:
            diff_lines: list[str] = []
            for fp in filepaths:
                target = workspace / fp
                if not target.exists():
                    continue

                proc = await asyncio.create_subprocess_exec(
                    "git",
                    "diff",
                    "--",
                    fp,
                    stdout=asyncio.subprocess.PIPE,
                    stderr=asyncio.subprocess.PIPE,
                    cwd=str(workspace),
                )
                try:
                    stdout, _ = await asyncio.wait_for(proc.communicate(), timeout=10)
                    if stdout and stdout.strip():
                        diff_lines.append(f"--- {fp}\n{stdout.decode('utf-8', errors='replace')}")
                except TimeoutError:
                    proc.kill()

            if diff_lines:
                method = "git"
                # store diff
                diff_path = md / "diff.txt"
                diff_path.write_text("\n".join(diff_lines), encoding="utf-8")
                # also store file copies for reliable rollback
                for fp in filepaths:
                    target = workspace / fp
                    if target.exists():
                        dst = md / fp
                        dst.parent.mkdir(parents=True, exist_ok=True)
                        shutil.copy2(str(target), str(dst))
                        saved_files.append(fp)
        except Exception as e:
            logger.warning("git diff failed, falling back to copy: %s", e)
            method = "copy"

    if method == "copy":
        for fp in filepaths:
            target = workspace / fp
            if target.exists():
                dst = md / fp
                dst.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(str(target), str(dst))
                saved_files.append(fp)

    if not saved_files:
        shutil.rmtree(str(md), ignore_errors=True)
        return None

    # Never guess the owner from the latest running row in the conversation.
    try:
        from crabagent.core.database import async_session_factory
        from crabagent.core.task.run_recovery import link_molt_to_run
        from crabagent.core.task.service import owns_active_run

        meta = getattr(context, "metadata", None) or {}
        binding = meta.get("_task_binding")
        if binding and binding.task_id and len(binding.run_ids) == 1 and meta.get("user_id"):
            run_id = binding.run_ids[0]
            async with async_session_factory() as db:
                if await owns_active_run(db, binding.task_id, int(meta["user_id"]), run_id):
                    await link_molt_to_run(db, run_id, mid)
    except Exception:
        logger.debug("Molt-run link skipped (non-fatal)", exc_info=True)

    return {
        "molt_id": mid,
        "description": description or f"Before: {', '.join(saved_files)}",
        "method": method,
        "files": saved_files,
        "snapshot_dir": str(md),
    }
