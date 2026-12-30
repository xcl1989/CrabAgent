"""Tailscale discovery for the mobile-link setup (roadmap: iOS F1)."""

from __future__ import annotations

import json

import pytest

from crabagent.serve.api import tailscale as ts

STATUS = json.dumps(
    {
        "Self": {"DNSName": "macbook-pro.tailabc.ts.net.", "Online": True},
        "CurrentTailnet": {"MagicDNSSuffix": "tailabc.ts.net"},
    }
)


@pytest.fixture
def fake_cli(monkeypatch, tmp_path):
    """Fake `tailscale` binary recorded as a list of (args, stdout, code)."""
    calls: list[tuple[str, ...]] = []
    responses: dict[str, tuple[int, str]] = {}

    async def run(cli, *args):
        calls.append(args)
        key = args[0] if args else ""
        code, out = responses.get(key, (0, ""))
        return code, out

    binary = tmp_path / "tailscale"
    binary.write_text("#!/bin/sh\n")
    monkeypatch.setattr(ts, "find_cli", lambda: str(binary))
    monkeypatch.setattr(ts, "_run", run)
    return calls, responses


@pytest.mark.asyncio
async def test_detects_magic_dns_name_and_reports_serve_missing(fake_cli):
    calls, responses = fake_cli
    responses["status"] = (
        0,
        json.dumps(
            {
                "Self": {
                    "DNSName": "macbook-pro.tailabc.ts.net.",
                    "TailscaleIPs": ["100.88.1.2", "fd7a:115c:a1e0::1"],
                    "Online": True,
                },
                "CurrentTailnet": {"MagicDNSSuffix": "tailabc.ts.net"},
            }
        ),
    )
    responses["serve"] = (0, "No serve config")

    info = await ts.tailscale_status(_=None)

    assert info.installed and info.logged_in
    assert info.server_url == "https://macbook-pro.tailabc.ts.net"
    assert info.http_url == f"http://macbook-pro.tailabc.ts.net:{ts.settings.serve_port}"
    assert info.tailscale_ip_url == f"http://100.88.1.2:{ts.settings.serve_port}"
    assert info.serve_configured is False
    assert "一键开启" in info.hint


@pytest.mark.asyncio
async def test_serve_pointing_at_app_port_is_reported_ready(fake_cli, monkeypatch):
    calls, responses = fake_cli
    monkeypatch.setattr(ts.settings, "serve_port", 5210)
    responses["status"] = (0, STATUS)
    responses["serve"] = (0, "| macbook-pro.tailabc.ts.net | https://127.0.0.1:5210 |\n")

    info = await ts.tailscale_status(_=None)

    assert info.serve_configured is True
    assert info.hint == ""
    assert info.serve_target == "https://macbook-pro.tailabc.ts.net"
    assert info.lan_url  # LAN is still reported alongside Tailscale


@pytest.mark.asyncio
async def test_serve_for_another_port_is_not_ready(fake_cli, monkeypatch):
    calls, responses = fake_cli
    monkeypatch.setattr(ts.settings, "serve_port", 5210)
    responses["status"] = (0, STATUS)
    responses["serve"] = (0, "https://127.0.0.1:3000")

    info = await ts.tailscale_status(_=None)
    assert info.serve_configured is False


@pytest.mark.asyncio
async def test_missing_cli_is_reported_not_installed(monkeypatch):
    monkeypatch.setattr(ts, "find_cli", lambda: None)
    monkeypatch.setattr(ts, "_lan_ip", lambda: "")
    info = await ts.tailscale_status(_=None)
    assert info.installed is False
    assert info.server_url == ""
    assert info.lan_url == ""
    assert "手动填写" in info.hint  # nothing usable was found


@pytest.mark.asyncio
async def test_logged_out_has_no_server_url(fake_cli):
    calls, responses = fake_cli
    responses["status"] = (1, "Tailscale is not logged in")
    info = await ts.tailscale_status(_=None)
    assert info.installed is True
    assert info.logged_in is False
    assert info.server_url == ""


@pytest.mark.asyncio
async def test_enable_serve_is_idempotent_when_already_on(fake_cli, monkeypatch):
    calls, responses = fake_cli
    monkeypatch.setattr(ts.settings, "serve_port", 5210)
    responses["status"] = (0, STATUS)
    responses["serve"] = (0, "| macbook-pro.tailabc.ts.net | https://127.0.0.1:5210 |")

    result = await ts.enable_serve(_=None)

    assert result["status"] == "ok"
    # Already configured: nothing should have been launched.
    assert all(c[0] != "serve" or c[1] == "status" for c in calls)


@pytest.mark.asyncio
async def test_enable_serve_refuses_when_logged_out(fake_cli):
    calls, responses = fake_cli
    responses["status"] = (1, "not logged in")
    with pytest.raises(Exception) as exc:
        await ts.enable_serve(_=None)
    assert "未登录" in str(exc.value)
    assert all(c[0] != "serve" for c in calls)


@pytest.mark.asyncio
async def test_enable_serve_opens_consent_page_when_tailnet_has_not_enabled_serve(fake_cli, monkeypatch):
    """The tailnet must enable Serve once in the browser; open that page for them."""
    calls, responses = fake_cli
    monkeypatch.setattr(ts.settings, "serve_port", 5210)
    monkeypatch.setattr(ts.sys, "platform", "darwin")
    responses["status"] = (0, STATUS)
    responses["serve"] = (0, "No serve config")
    opened: list[str] = []
    monkeypatch.setattr(ts, "_open_in_browser", opened.append)
    # Terminal runs the command; it reports the consent URL and nothing changes.
    monkeypatch.setattr(ts, "_run_in_terminal", lambda *a: None)
    monkeypatch.setattr(
        ts, "_wait_for_log",
        lambda *a, **k: _async_value("Serve is not enabled on your tailnet.\nTo enable, visit:\n\n https://login.tailscale.com/f/serve?node=nrWJ26BWsq11CNTRL"),
    )
    polls = {"n": 0}

    async def fake_sleep(_):
        polls["n"] += 1
        # Stop polling quickly: still not configured after one round.
        responses["serve"] = (0, "No serve config")

    monkeypatch.setattr(ts.asyncio, "sleep", fake_sleep)
    # Make the poll loop exit after the first iteration.
    monkeypatch.setattr(ts, "_serve_configured", _always_false)

    result = await ts.enable_serve(_=None)

    assert result["status"] == "needs_consent"
    assert "login.tailscale.com/f/serve" in result["command"]
    assert opened and "login.tailscale.com/f/serve" in opened[0]


async def _async_value(v):
    return v


async def _always_false(cli, port):
    return False

# ---------------------------------------------------------------------------
# LAN fallback: users without Tailscale must still get a working address
# ---------------------------------------------------------------------------


@pytest.mark.asyncio
async def test_without_tailscale_the_lan_address_is_offered(monkeypatch):
    monkeypatch.setattr(ts, "find_cli", lambda: None)
    monkeypatch.setattr(ts, "_lan_ip", lambda: "192.168.1.20")
    monkeypatch.setattr(ts.settings, "serve_port", 5210)

    info = await ts.tailscale_status(_=None)

    assert info.installed is False
    assert info.lan_url == "http://192.168.1.20:5210"
    assert info.server_url == ""
    assert info.hint == ""  # LAN works; nothing to fix


@pytest.mark.asyncio
async def test_tailscale_without_https_still_exposes_lan(fake_cli, monkeypatch):
    """Serve not enabled yet: the user must not be stuck — LAN is still there."""
    _, responses = fake_cli
    monkeypatch.setattr(ts, "_lan_ip", lambda: "10.0.0.7")
    responses["status"] = (0, STATUS)
    responses["serve"] = (0, "No serve config")

    info = await ts.tailscale_status(_=None)

    # Both addresses are reported; the UI offers them side by side.
    assert info.lan_url == "http://10.0.0.7:5210"
    assert info.server_url == "https://macbook-pro.tailabc.ts.net"
    assert info.serve_configured is False
    assert "一键开启" in info.hint


@pytest.mark.asyncio
async def test_no_address_at_all_tells_the_user_to_type_one(monkeypatch):
    monkeypatch.setattr(ts, "find_cli", lambda: None)
    monkeypatch.setattr(ts, "_lan_ip", lambda: "")

    info = await ts.tailscale_status(_=None)

    assert info.lan_url == ""
    assert "手动填写" in info.hint


def test_lan_ip_prefers_the_default_route_interface(monkeypatch):
    import socket as _socket

    class FakeSock:
        def __init__(self, ip): self._ip = ip
        def __enter__(self): return self
        def __exit__(self, *a): return False
        def settimeout(self, t): pass
        def connect(self, addr): pass
        def getsockname(self): return (self._ip, 0)

    monkeypatch.setattr(_socket, "socket", lambda *a, **k: FakeSock("172.16.7.94"))
    assert ts._lan_ip() == "172.16.7.94"

    monkeypatch.setattr(_socket, "socket", lambda *a, **k: FakeSock("127.0.0.1"))
    monkeypatch.setattr(_socket, "gethostname", lambda: "this-mac")
    monkeypatch.setattr(_socket, "getaddrinfo", lambda *a, **k: [(None, None, None, "", ("10.1.2.3", 0))])
    assert ts._lan_ip() == "10.1.2.3"


@pytest.mark.asyncio
async def test_cli_subprocess_gets_a_term(monkeypatch):
    """The GUI-build Tailscale CLI tries to launch the app when TERM is unset.

    Packaged-app backends have no TERM, which made `tailscale status` fail with
    "The Tailscale GUI failed to start" and the panel report "not logged in".
    """
    seen: dict = {}

    class FakeProc:
        returncode = 0

        async def communicate(self):
            return (b'{"Version":"x"}', b"")  # noqa: RUF003

        async def wait(self):
            return 0

    async def fake_exec(cli, *args, **kwargs):
        seen.update(kwargs)
        return FakeProc()

    monkeypatch.setattr(ts.asyncio, "create_subprocess_exec", fake_exec)
    monkeypatch.delenv("TERM", raising=False)

    code, out = await ts._run("/fake/tailscale", "status", "--json")

    assert code == 0 and "Version" in out
    assert seen["env"].get("TERM") == "dumb"

    monkeypatch.setenv("TERM", "xterm-256color")
    await ts._run("/fake/tailscale", "status", "--json")
    assert seen["env"].get("TERM") == "xterm-256color", "an inherited TERM is kept, not clobbered"
