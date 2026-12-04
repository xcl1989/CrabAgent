"""End-to-end check for the mobile-link (iOS F1) desktop side.

Boots a throwaway ``crabagent --serve`` on an isolated DB/HOME, then walks:
pairing code -> unauthenticated redeem -> single-use rejection -> device token on
a normal endpoint -> revoke -> immediate 401 -> push deep-link validation.

Run from the repo root:  python3 scripts/verify_mobile_link_e2e.py
Exits non-zero on the first failed assertion. Never touches the real DB.
"""

import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PORT = 5299
BASE = f"http://127.0.0.1:{PORT}"


def request(method: str, path: str, body=None, token=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(BASE + path, data=data, method=method)
    req.add_header("Content-Type", "application/json")
    if token:
        req.add_header("Authorization", "Bearer " + token)
    try:
        with urllib.request.urlopen(req, timeout=10) as resp:
            raw = resp.read()
            return resp.status, (json.loads(raw) if raw else None)
    except urllib.error.HTTPError as exc:
        raw = exc.read()
        try:
            return exc.code, (json.loads(raw) if raw else None)
        except json.JSONDecodeError:
            return exc.code, {"_raw": raw[:200].decode(errors="replace")}


def wait_for_health(log_path: Path, proc: subprocess.Popen) -> None:
    for _ in range(60):
        try:
            if request("GET", "/health")[0] == 200:
                return
        except Exception:
            pass
        time.sleep(0.5)
    print("serve did not start")
    print(log_path.read_text()[-2000:])
    proc.kill()
    sys.exit(1)


def main() -> None:
    tmp = Path(tempfile.mkdtemp(prefix="crab-pair-"))
    (tmp / "ws").mkdir()
    (tmp / "home" / ".crabagent").mkdir(parents=True)
    env = {
        **os.environ,
        "CRAB_DB_URL": f"sqlite+aiosqlite:///{tmp}/t.db",
        "CRAB_JWT_SECRET": "e2e-secret",
        "HOME": str(tmp / "home"),
    }
    log = open(tmp / "serve.log", "w")  # noqa: SIM115
    proc = subprocess.Popen(
        [sys.executable, "-m", "crabagent", "--serve", "--port", str(PORT)],
        cwd=ROOT / "src",
        env=env,
        stdout=log,
        stderr=subprocess.STDOUT,
    )
    try:
        wait_for_health(tmp / "serve.log", proc)

        request("POST", "/api/auth/register", {"username": "e2e", "password": "e2epass123"})
        status, tok = request("POST", "/api/auth/login", {"username": "e2e", "password": "e2epass123"})
        assert status == 200 and tok["access_token"], (status, tok)
        tok = tok["access_token"]

        # Handoff refuses before a default workspace is configured.
        status, resp = request("POST", "/api/handoff", {"message": "hello"}, tok)
        assert status == 400 and "默认工作区" in resp["detail"], (status, resp)

        status, cfg = request(
            "PUT",
            "/api/pairing/config",
            {"server_url": "https://mac.example.ts.net/", "default_workspace": str(tmp / "ws")},
            tok,
        )
        assert status == 200 and cfg["server_url"] == "https://mac.example.ts.net", (status, cfg)
        status, bad = request(
            "PUT", "/api/pairing/config", {"server_url": "mac.example.ts.net", "default_workspace": ""}, tok
        )
        assert status == 400, bad

        # Pairing code -> QR carries the server address.
        status, pair = request("POST", "/api/pairing/code", {}, tok)
        assert status == 200 and pair["code"], (status, pair)
        assert pair["qr_svg"].startswith("<svg") and pair["server_url"] == "https://mac.example.ts.net", pair

        # The phone redeems without any prior auth; the code is the credential.
        status, redeemed = request(
            "POST", "/api/pairing/redeem", {"code": pair["code"], "device_name": "我的 iPhone"}
        )
        assert status == 200 and redeemed["access_token"], (status, redeemed)
        assert redeemed["default_workspace"] == str(tmp / "ws"), redeemed
        device_token = redeemed["access_token"]

        # Single use.
        status, again = request("POST", "/api/pairing/redeem", {"code": pair["code"]})
        assert status == 400, (status, again)

        # Device token works on ordinary endpoints.
        status, tasks = request("GET", "/api/tasks", None, device_token)
        assert status == 200 and isinstance(tasks, list), (status, tasks)
        status, devices = request("GET", "/api/pairing/devices", None, tok)
        assert status == 200 and devices[0]["name"] == "我的 iPhone", (status, devices)

        # Revoke -> refused on the very next request (no cache window).
        status, _ = request("DELETE", f"/api/pairing/devices/{redeemed['device_id']}", None, tok)
        assert status == 200
        status, denied = request("GET", "/api/tasks", None, device_token)
        assert status == 401 and "revoked" in denied["detail"], (status, denied)
        # The owner's own token is unaffected.
        status, _ = request("GET", "/api/tasks", None, tok)
        assert status == 200

        # Native deep links are validated.
        status, pc = request(
            "PUT", "/api/push/config", {"deep_link_target": "native", "native_scheme": "crabagent"}, tok
        )
        assert status == 200 and pc["config"]["deep_link_target"] == "native", (status, pc)
        status, bad = request("PUT", "/api/push/config", {"deep_link_target": "weird"}, tok)
        assert status == 400, bad
        status, bad = request("PUT", "/api/push/config", {"deep_link_target": "native", "native_scheme": ""}, tok)
        assert status == 400, bad

        print("E2E OK:", json.dumps({"device_id": redeemed["device_id"], "revoked_status": 401}))
    finally:
        proc.terminate()
        try:
            proc.wait(5)
        except Exception:
            proc.kill()
        log.close()


if __name__ == "__main__":
    main()
