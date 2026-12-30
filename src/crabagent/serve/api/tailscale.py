"""Tailscale discovery for the mobile-link setup (roadmap: iOS F1).

The phone reaches the desktop over the user's own tailnet. Asking them to type
``https://<mac>.<tailnet>.ts.net`` by hand is busywork: the CLI already knows
the machine's MagicDNS name. These endpoints read it, tell whether HTTPS
ingress (``tailscale serve``) points at this app, and can turn it on in one
step — all via the local ``tailscale`` binary. Nothing here talks to the
Tailscale control plane beyond what the CLI does on this machine.
"""

from __future__ import annotations

import asyncio
import logging
import os
import re
import shutil
import socket
import subprocess
import sys
from pathlib import Path

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel

from crabagent.core.config import settings
from crabagent.core.database import User
from crabagent.serve.deps import get_current_user

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/tailscale", tags=["tailscale"])

_CLI_CANDIDATES = (
    "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
    "/opt/homebrew/bin/tailscale",
    "/usr/local/bin/tailscale",
    r"C:\Program Files\Tailscale\tailscale.exe",
    r"C:\Program Files (x86)\Tailscale\tailscale.exe",
)

# The CLI talks to the local daemon; a hang here would hang the request.
_TIMEOUT = 8.0


def find_cli() -> str | None:
    for candidate in _CLI_CANDIDATES:
        if Path(candidate).is_file():
            return candidate
    return shutil.which("tailscale")


async def _run(cli: str, *args: str) -> tuple[int, str]:
    # The GUI-build CLI refuses to run without a TERM in the environment
    # ("The Tailscale GUI failed to start") — it tries to launch the app
    # instead of talking to the daemon. A dumb terminal value keeps it headless.
    env = {**os.environ, "TERM": os.environ.get("TERM") or "dumb"}
    proc = await asyncio.create_subprocess_exec(
        cli, *args, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.STDOUT, env=env
    )
    try:
        stdout, _ = await asyncio.wait_for(proc.communicate(), timeout=_TIMEOUT)
    except TimeoutError:
        proc.kill()
        await proc.wait()
        return 124, "tailscale CLI timed out"
    return proc.returncode or 0, stdout.decode(errors="replace")


def _lan_ip() -> str:
    """Best-effort primary LAN IPv4 of this machine.

    Opens a UDP socket "toward" a public address (no packets are sent) so the
    OS picks the interface that owns the default route, then reads the local
    address. Falls back to a link-local probe when there is no default route.
    """

    for target in (("10.255.255.255", 1), ("8.8.8.8", 53)):
        try:
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
                sock.settimeout(0.5)
                sock.connect(target)
                ip = sock.getsockname()[0]
                if ip and not ip.startswith("127."):
                    return ip
        except OSError:
            continue
    try:
        host = socket.gethostname()
        for info in socket.getaddrinfo(host, None, family=socket.AF_INET):
            ip = info[4][0]
            if not ip.startswith("127."):
                return ip
    except OSError:
        pass
    return ""


class TailnetInfo(BaseModel):
    installed: bool
    logged_in: bool
    server_url: str
    dns_name: str
    magic_dns_suffix: str
    """HTTPS ingress state."""
    serve_configured: bool
    serve_target: str
    """Direct Tailscale HTTP endpoints (work immediately without `tailscale serve`)."""
    http_url: str = ""
    tailscale_ip_url: str = ""
    """LAN fallback (always probed; used when Tailscale is unavailable)."""
    lan_url: str
    """Suggested fix, if any."""
    hint: str


def _parse_status(json_text: str) -> dict:
    import json

    try:
        return json.loads(json_text)
    except Exception:
        return {}


@router.get("/status", response_model=TailnetInfo)
async def tailscale_status(_: User = Depends(get_current_user)) -> TailnetInfo:
    """Both addresses the phone could use.

    The LAN address is always probed — it works for anyone on the same Wi-Fi
    with no extra software. The Tailscale address is additive: when the user
    runs Tailscale it reaches the Mac from any network, encrypted. The UI
    shows both and lets the user pick; neither is a "fallback" for the other.
    """

    lan_ip = _lan_ip()
    lan_url = f"http://{lan_ip}:{settings.serve_port}" if lan_ip else ""

    cli = find_cli()
    if not cli:
        return TailnetInfo(
            installed=False, logged_in=False, server_url="", dns_name="", magic_dns_suffix="",
            serve_configured=False, serve_target="", lan_url=lan_url,
            hint="" if lan_url else "没有找到 Tailscale，也未能识别局域网地址。请手动填写。",
        )
    code, out = await _run(cli, "status", "--json")
    if code != 0:
        # Tailscale is installed but not usable from this process (not logged
        # in, GUI-only build the CLI cannot reach, …). Say so; LAN still works.
        return TailnetInfo(
            installed=True, logged_in=False, server_url="", dns_name="", magic_dns_suffix="",
            serve_configured=False, serve_target="", lan_url=lan_url,
            hint="Tailscale 已安装但当前不可用（未登录，或需要在 Tailscale App 里登录一次）。",
        )
    data = _parse_status(out)
    self_node = data.get("Self") or {}
    suffix = (data.get("CurrentTailnet") or {}).get("MagicDNSSuffix") or data.get("MagicDNSSuffix") or ""
    dns_name = (self_node.get("DNSName") or "").rstrip(".")
    ts_ips = self_node.get("TailscaleIPs") or []
    ts_ipv4 = next((ip for ip in ts_ips if isinstance(ip, str) and "." in ip and not ip.startswith("127.")), "")
    logged_in = bool(dns_name or ts_ipv4) and self_node.get("Online") is not False
    port = settings.serve_port
    server_url = f"https://{dns_name}" if logged_in and dns_name and suffix else ""
    http_url = f"http://{dns_name}:{port}" if logged_in and dns_name else ""
    tailscale_ip_url = f"http://{ts_ipv4}:{port}" if logged_in and ts_ipv4 else ""

    serve_code, serve_out = await _run(cli, "serve", "status")
    serve_text = serve_out if serve_code == 0 else ""
    serve_configured = f"127.0.0.1:{port}" in serve_text or f"localhost:{port}" in serve_text

    hint = ""
    if not suffix:
        hint = (
            "Tailnet 未启用 MagicDNS，将使用 Tailscale IP 直连。"
            if tailscale_ip_url
            else "Tailnet 未启用 MagicDNS，无法生成 https 地址。"
        )
    elif not serve_configured:
        direct_target = http_url or tailscale_ip_url
        hint = f"尚未开启 HTTPS 入口；当前已支持通过 {direct_target} 直连，也可点「一键开启」启用 HTTPS。"
    return TailnetInfo(
        installed=True, logged_in=logged_in, server_url=server_url, dns_name=dns_name,
        magic_dns_suffix=suffix, serve_configured=serve_configured,
        serve_target=f"https://{dns_name}" if serve_configured else "",
        http_url=http_url,
        tailscale_ip_url=tailscale_ip_url,
        lan_url=lan_url, hint=hint,
    )


_CONSENT_URL = re.compile(r"https://login\.tailscale\.com/f/serve\?node=[A-Za-z0-9]+")


def _open_in_browser(url: str) -> None:
    """Open ``url`` in the user's default browser. macOS only; no-op elsewhere."""

    if sys.platform != "darwin":
        return
    try:
        subprocess.Popen(["open", url], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except OSError:
        logger.warning("could not open browser for %s", url)


def _terminal_log(port: int) -> Path:
    import tempfile

    return Path(tempfile.gettempdir()) / f"crabagent-tailscale-serve-{port}.log"


def _run_in_terminal(command: str, log: Path) -> None:
    """Run ``command`` in the user's Terminal session via AppleScript.

    The GUI build of Tailscale routes *write* operations through Tailscale.app
    via LaunchServices, so it needs a real GUI session — a daemon has none,
    which is why `serve` hangs or fails there even though `status` works.
    Terminal has the session; its output goes to ``log`` so we can read it.
    """

    log.write_text("")
    # AppleScript string escaping: backslash and double-quote only.
    escaped = command.replace("\\", "\\\\").replace('"', '\\"')
    script = f'tell application "Terminal" to do script "{escaped} > {log} 2>&1"'
    subprocess.Popen(
        ["/usr/bin/osascript", "-e", script], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL
    )


async def _wait_for_log(log: Path, timeout: float = 12.0) -> str:
    for _ in range(int(timeout * 2)):
        await asyncio.sleep(0.5)
        try:
            text = log.read_text(errors="replace")
        except OSError:
            continue
        if text.strip():
            return text
    return ""


async def _serve_status_text(cli: str) -> str:
    code, out = await _run(cli, "serve", "status")
    return out if code == 0 else ""


async def _serve_configured(cli: str, port: int) -> bool:
    text = await _serve_status_text(cli)
    return f"127.0.0.1:{port}" in text or f"localhost:{port}" in text


@router.post("/enable-serve")
async def enable_serve(_: User = Depends(get_current_user)) -> dict:
    """Turn on Tailscale Serve for this app, end to end — no terminal needed.

    - already on → ok
    - tailnet has not enabled Serve → open Tailscale's consent page in the
      browser, then poll until the user clicks Enable and apply the config
    - anything else → report the CLI's real message
    """
    cli = find_cli()
    if not cli:
        raise HTTPException(status_code=400, detail="没有找到 Tailscale")
    code, out = await _run(cli, "status", "--json")
    if code != 0 or not _parse_status(out).get("Self", {}).get("DNSName"):
        raise HTTPException(status_code=400, detail="Tailscale 未登录")

    port = settings.serve_port
    if await _serve_configured(cli, port):
        return {"status": "ok", "command": "", "output": "HTTPS 入口已就绪。"}

    # serve listens on HTTPS for the tailnet; the backend itself is plain HTTP,
    # so the proxy target must be http:// (https+insecure would 502).
    target = f"http://127.0.0.1:{port}"
    if sys.platform == "darwin":
        log = _terminal_log(port)
        _run_in_terminal(f'"{cli}" serve --bg --yes {target}', log)
        out = await _wait_for_log(log)
    else:
        _, out = await _run(cli, "serve", "--bg", "--yes", target)

    if await _serve_configured(cli, port):
        return {"status": "ok", "command": "", "output": "已开启。"}

    consent = _CONSENT_URL.search(out)
    if consent:
        _open_in_browser(consent.group(0))
        # Poll only the status (no extra Terminal windows) while the user
        # approves in the browser.
        for _ in range(40):
            await asyncio.sleep(3.0)
            if await _serve_configured(cli, port):
                return {"status": "ok", "command": "", "output": "已授权并开启。"}
        return {
            "status": "needs_consent",
            "command": consent.group(0),
            "output": "已打开 Tailscale 授权页。点「Enable Serve」后回到这里，点「刷新状态」。",
        }

    logger.warning("tailscale serve failed: %s", out.strip())
    raise HTTPException(status_code=400, detail=out.strip()[:300] or "tailscale serve 执行失败")
