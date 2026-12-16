"""Opt-in foreground smoke test. Requires explicit user consent and preexisting grants.

Usage: python native.py --foreground-approved /path/to/signed/macos-helper
Launches a disposable offline Chrome profile, drives one window through the real daemon and closes it.
"""

import json
import os
import secrets
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from page import HTML
from playwright.sync_api import sync_playwright

CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
CONFIG = Path.home() / "Library/Application Support/crabagent-desktop/macos-computer-config.json"
ARGS = [
    "--disable-background-networking",
    "--disable-sync",
    "--no-first-run",
    "--force-renderer-accessibility",
    "--no-default-browser-check",
    "--window-size=1150,800",
]


def main():
    assert sys.argv[1] == "--foreground-approved", "refusing to run without foreground consent"
    config = json.loads(CONFIG.read_text())
    assert config["inputEnabled"] is True, "macOS input is not enabled"
    assert "com.google.Chrome" in config["allowlist"], "Chrome is not allowlisted"
    owner = secrets.token_hex(16)
    helper = subprocess.Popen(
        [sys.argv[2], "--daemon", "--secret", secrets.token_hex(32)],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        text=True,
        env={**os.environ, "CRAB_MACOS_INPUT": "1"},
    )
    assert json.loads(helper.stdout.readline())["event"] == "daemon_ready"
    secret = json.loads(json.dumps(helper.args[helper.args.index("--secret") + 1]))

    def call(command, **args):
        assert command in ("windows", "permissions", "observe_visual", "observe", "nav_commit")
        helper.stdin.write(
            json.dumps(
                dict(command=command, secret=secret, allowlist=["com.google.Chrome"], id="t", navOwner=owner, **args)
            )
            + "\n"
        )
        helper.stdin.flush()
        out = json.loads(helper.stdout.readline())
        if not out.get("ok"):
            raise RuntimeError(out.get("error", out.get("event")))
        return out

    try:
        check(call)
    finally:
        helper.stdin.close()
        helper.wait(timeout=8)


def check(call):
    perm = call("permissions")["permissions"]
    assert perm["accessibility"] and perm["screenRecording"] and not perm["secureInput"], perm
    with tempfile.TemporaryDirectory() as tmp, sync_playwright() as pw:
        marker = "NavTest-" + secrets.token_hex(4)
        path = Path(tmp) / "fixture.html"
        path.write_text("<title>" + marker + "</title>" + HTML)
        ctx = pw.chromium.launch_persistent_context(
            str(Path(tmp) / "profile"),
            executable_path=CHROME,
            headless=False,
            args=ARGS,
            no_viewport=True,
            offline=True,
        )
        try:
            page = ctx.pages[0]
            page.goto(path.as_uri())
            page.bring_to_front()
            page.wait_for_timeout(1000)
            entries = [
                w for w in call("windows")["windows"] if marker in w["title"] and w["bundleId"] == "com.google.Chrome"
            ]
            assert len(entries) == 1, f"fixture window not unique: {entries}"
            win = {k: entries[0][k] for k in ("windowId", "pid")}
            for epoch, n in enumerate([2, 2, 1], 1):
                start = time.monotonic()
                obs = call("observe_visual", **win, targetPreview=1, targetEpoch=epoch, som=True)
                print(
                    "observe nodes",
                    len(obs["nodes"]),
                    "truncated",
                    obs["truncated"],
                    "ms",
                    round((time.monotonic() - start) * 1000),
                    flush=True,
                )
                q = {"kind": "page_number", "region": "bottom_right", "text": str(n)}
                b = dict(**win, expectedFrame=obs["windowFrame"], previewEpoch=epoch, navID=obs["navID"])
                loc = call("observe", **b, previewQuery=q)
                print("locate", loc["source"], loc["candidateCount"], loc["canCommit"], flush=True)
                assert loc["canCommit"] and loc["candidateCount"] == 1 and loc["source"] == "ax", loc
                before = page.evaluate("clicks")
                out = call("nav_commit", **b, navQuery=q, targetEpoch=epoch, som=True)
                print(
                    out["execution"],
                    out["verification"],
                    out["attempts"],
                    bool(out.get("postObservation")),
                    round((time.monotonic() - start) * 1000),
                    "ms",
                    flush=True,
                )
                assert out["verification"] == "verified" and out["attempts"] == int(epoch != 2), out
                assert page.evaluate("clicks") == before + int(epoch != 2)
                assert page.locator("[role=cell]").inner_text() == f"第{n}页内容"
        finally:
            ctx.close()


if __name__ == "__main__":
    main()
