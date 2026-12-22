"""Opt-in foreground supervisor. The base pip installation is never overwritten."""

from __future__ import annotations

import hashlib
import http.client
import json
import os
import re
import secrets
import sqlite3
import subprocess
import sys
import tempfile
import time
import uuid
from contextlib import closing
from pathlib import Path

import httpx

from crabagent import __version__, settings

ROOT = Path.home() / ".crabagent" / "link-updates"
DB = ROOT.parent / "crabagent.db"
SWITCH = 73
ENTRY = """import sys,runpy
if sys.argv[1]: sys.path.insert(0,sys.argv[1])
del sys.argv[1]
runpy.run_module('crabagent',run_name='__main__')"""


def version(value):
    if not re.fullmatch(r"[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}", value):
        raise ValueError("Expected a stable version")
    return tuple(map(int, value.split(".")))


def release():
    with httpx.Client(timeout=12, trust_env=False) as client:
        reply = client.get("https://pypi.org/pypi/crabagent/json")
        reply.raise_for_status()
        data = reply.json()
    target = data["info"]["version"]
    version(target)
    for item in data["urls"]:
        if item["filename"] == f"crabagent-{target}-py3-none-any.whl" and not item["yanked"]:
            digest = item["digests"]["sha256"]
            if re.fullmatch("[0-9a-f]{64}", digest):
                return target, digest
    raise ValueError("No compatible wheel")


def save(name, data):
    path = ROOT / name
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(data), encoding="utf8")
    tmp.replace(path)


def read(name):
    path = ROOT / name
    return json.loads(path.read_text(encoding="utf8")) if path.exists() else {}


def reconcile():
    """Only the new supervisor, holding the exclusive lock, may close stale work."""
    history = read("history.json")
    if history and history[0]["phase"] in ("preparing", "cancelling", "switching"):
        last = history[0]
        record("interrupted", last["target"], last["user"])
    (ROOT / "pending.json").unlink(missing_ok=True)


def record(phase, target, user):
    event = dict(phase=phase, target=target, user=user, at=int(time.time()))
    save("history.json", [event, *list(read("history.json"))[:29]])


def slot_path(slot):
    if not re.fullmatch("[0-9a-f]{32}", slot):
        raise ValueError("Invalid slot")
    return ROOT / slot


def stage(target, digest):
    if version(target) <= version(__version__) or release() != (target, digest):
        raise ValueError("Release changed")
    slot = uuid.uuid4().hex
    dest = slot_path(slot)
    # Only the selected universal wheel. Inherit existing dependencies, never
    # install arbitrary requirements into the running interpreter.
    pip = [sys.executable, "-P", "-E", "-m", "pip", "--isolated", "--disable-pip-version-check", "--no-input"]
    with tempfile.TemporaryDirectory(dir=ROOT) as folder:
        wheel = Path(folder) / f"crabagent-{target}-py3-none-any.whl"
        result = httpx.get(f"https://pypi.org/pypi/crabagent/{target}/json", timeout=15, trust_env=False)
        result.raise_for_status()
        url = next(x["url"] for x in result.json()["urls"] if x["filename"] == wheel.name and not x["yanked"])
        if not url.startswith("https://files.pythonhosted.org/packages/"):
            raise ValueError("Unexpected wheel origin")
        h = hashlib.sha256()
        with httpx.stream("GET", url, timeout=30, trust_env=False) as response, wheel.open("xb") as out:
            response.raise_for_status()
            for block in response.iter_bytes():
                h.update(block)
                out.write(block)
                if out.tell() > 256 * 1024 * 1024:
                    raise ValueError("Oversized wheel")
        if h.hexdigest() != digest:
            raise ValueError("Wheel mismatch")
        subprocess.run(
            [*pip, "install", "--no-index", "--no-deps", "--target", str(dest), str(wheel)], check=True, timeout=180
        )
    check = """import sys
sys.path.insert(0,sys.argv[1])
from importlib.metadata import distribution, version
from packaging.requirements import Requirement
for raw in distribution('crabagent').requires or []:
    req=Requirement(raw)
    if req.marker is None or req.marker.evaluate({'extra':''}):
        if not req.specifier.contains(version(req.name),prereleases=True): raise RuntimeError('dependency mismatch')
from crabagent import __version__
from crabagent.serve.app import create_app
from crabagent.cli.link_update import SWITCH
if __version__ != sys.argv[2] or SWITCH != 73: raise RuntimeError('incompatible')
create_app()"""
    subprocess.run([sys.executable, "-P", "-E", "-c", check, str(dest), target], check=True, timeout=90)
    return slot


def backup(db, path):
    with closing(sqlite3.connect(db.as_uri() + "?mode=ro", uri=True)) as source, closing(sqlite3.connect(path)) as dest:
        deadline = time.monotonic() + 120

        def limit(status, remaining, total):
            if time.monotonic() > deadline:
                raise TimeoutError("SQLite snapshot timeout")

        source.backup(dest, pages=512, progress=limit)
        if dest.execute("PRAGMA quick_check").fetchone() != ("ok",):
            raise RuntimeError("Backup verification failed")


def launch(args, active):
    folder = str(slot_path(active["slot"])) if active else ""
    return subprocess.Popen(
        [sys.executable, "-P", "-E", "-c", ENTRY, folder, "--serve", "--host", args.host, "--port", str(args.port)],
        env={**os.environ, "CRAB_LINK_PARENT": str(os.getpid())},
    )


def healthy(child, args, target, timeout=90):
    end = time.monotonic() + timeout
    host = {"0.0.0.0": "127.0.0.1", "::": "::1"}.get(args.host, args.host)
    while child.poll() is None and time.monotonic() < end:
        conn = http.client.HTTPConnection(host, args.port, timeout=2)
        try:
            conn.request("GET", "/health")
            response = conn.getresponse()
            data = json.loads(response.read(65536))
            if (
                response.status == 200
                and data.get("status") == "ok"
                and data.get("version") == target
                and data.get("ready") is True
                and child.poll() is None
            ):
                return True
        except (OSError, ValueError, http.client.HTTPException):
            pass
        finally:
            conn.close()
        time.sleep(1)
    return False


def switch(args, active, next_slot):
    target, user = next_slot["target"], next_slot["user"]
    child = None
    try:
        backup(DB, slot_path(next_slot["slot"]).with_suffix(".sqlite3"))
        child = launch(args, next_slot)
        if not healthy(child, args, target):
            raise RuntimeError("Health check failed")
        save("active.json", next_slot)
    except Exception:
        if child is not None and child.poll() is None:
            child.terminate()
            child.wait(timeout=30)
        # Never replace a live database or discard writes made during startup.
        child = launch(args, active)
        restored = healthy(child, args, active.get("target", __version__))
        record("rolled_back" if restored else "recovery_failed", target, user)
        return child, active
    record("completed", target, user)
    return child, next_slot


def supervise(args):
    if getattr(sys, "frozen", False) or settings.db_url != f"sqlite+aiosqlite:///{DB}":
        raise SystemExit("Link requires pip and the default SQLite database")
    if len(settings.jwt_secret) < 32:
        raise SystemExit("Set a private CRAB_JWT_SECRET (at least 32 characters) before enabling Link")
    if not sys.stdout.isatty():
        raise SystemExit("Start Link in an interactive terminal to receive the approval code")
    ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
    with (ROOT / "supervisor.lock").open("a+b") as lock:
        if os.name == "nt":
            import msvcrt

            lock.seek(0)
            msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
        else:
            import fcntl

            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        reconcile()
        key = secrets.token_urlsafe(18)
        print(f"Link approval code (private, valid until supervisor exits): {key}", flush=True)
        os.environ["CRAB_LINK_APPROVAL_HASH"] = hashlib.sha256(key.encode()).hexdigest()
        active = read("active.json")
        if active and version(active["target"]) <= version(__version__):
            active = {}
        child = launch(args, active)
        try:
            while True:
                code = child.wait()
                if code != SWITCH:
                    raise SystemExit(code)
                pending = read("pending.json")
                if pending.get("pid") != child.pid:
                    raise SystemExit("Invalid update receipt")
                (ROOT / "pending.json").unlink()
                child, active = switch(args, active, pending)
        except KeyboardInterrupt:
            if child.poll() is None:
                child.terminate()
                child.wait()
