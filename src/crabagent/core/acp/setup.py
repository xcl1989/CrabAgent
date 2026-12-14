"""Setup state and launch identity for managed external (ACP) agents.

Three independent facts decide whether an external agent may run:

* ``enabled``          — the user's intent (plain profile flag; never starts a process).
* launch identity      — hash of the resolved executable + argv + file identity, so a
                         replaced binary or an edited launch config invalidates prior checks.
* ``acp_check``        — ``"<status>:<identity>"`` written only by an explicit connection
                         check. A status only counts while its identity still matches.

Nothing here reads, writes or migrates the official CLI's own credentials; a check simply
launches the agent the same way a real turn would and lets it use its existing login.
"""

from __future__ import annotations

import asyncio
import hashlib
import json
import os
import tempfile
from pathlib import Path

from crabagent.core.acp.client import PROTOCOL_VERSION, ACPAuthRequired, ACPClient, ACPError
from crabagent.core.acp.manager import DEFAULT_ARGS, DEFAULT_COMMAND, find_executable

PRESET_AGENT = "antigravity"
CHECK_STATUSES = frozenset({"ready", "auth_required", "verification_required", "check_failed"})


def launch_fields(name: str, config: dict) -> dict:
    """The effective launch config.

    For the preset Antigravity agent the *arguments* are owned by the code, so an
    upgrade that adds ``--sandbox`` reaches installs whose stored argv predates it.
    Its command still comes from the profile (defaulting to ``agy``) so tests can point
    the preset at a stand-in binary. Custom agents use exactly what the user approved.
    """
    if name == PRESET_AGENT:
        command = str(config.get("command") or DEFAULT_COMMAND)
        # The official binary is launched with the code-owned argv, so an upgrade that
        # adds ``--sandbox`` reaches installs whose stored argv predates it. A profile
        # that points at some other program keeps its own args: a stand-in for tests
        # must not be handed agy's flags.
        args = list(DEFAULT_ARGS) if command == DEFAULT_COMMAND else list(config.get("args") or [])
        return {"command": command, "args": args}
    return {"command": config.get("command", ""), "args": config.get("args", [])}


def parse_check(raw: str | None) -> tuple[str, str]:
    status, _, identity = (raw or "").partition(":")
    return (status if status in CHECK_STATUSES else ""), identity


def launch_identity(name: str, config: dict) -> tuple[list[str], str] | None:
    """Resolved argv plus a fingerprint binding the config to the on-disk program.

    ``None`` when the command is invalid, not an absolute path (custom agents) or absent.
    Custom agents require an absolute executable so a PATH change cannot silently
    swap the program the user approved.
    """
    fields = launch_fields(name, config)
    command, args = fields["command"], fields["args"]
    if not isinstance(command, str) or not command or not isinstance(args, list):
        return None
    if not all(isinstance(a, str) for a in args):
        return None
    if name != PRESET_AGENT and not os.path.isabs(command):
        return None
    try:
        found = find_executable(command)
        if not found:
            return None
        path = Path(found).resolve(strict=True)
        if not path.is_file() or not os.access(path, os.X_OK):
            return None
        st = path.stat()
    except (OSError, ValueError, RuntimeError):
        return None
    argv = [str(path), *args]
    # ``env`` changes how the program behaves, so it is part of what the user approved.
    # Key-sorted for a stable hash; values never leave this function.
    extra_env = config.get("env") if isinstance(config.get("env"), dict) else {}
    env_fingerprint = {str(k): str(v) for k, v in extra_env.items()}
    file_identity = [st.st_dev, st.st_ino, st.st_size, st.st_mtime_ns, st.st_ctime_ns]
    material = json.dumps([fields, argv, env_fingerprint, file_identity], sort_keys=True)
    return argv, hashlib.sha256(material.encode()).hexdigest()


def availability(enabled: bool, checked: str | None, identity: str | None) -> str:
    """One of ``disabled`` / ``missing_binary`` / ``unchecked`` / a known check status."""
    if not enabled:
        return "disabled"
    if identity is None:
        return "missing_binary"
    status, bound = parse_check(checked)
    return status if status and bound == identity else "unchecked"


def describe(name: str, config: dict, *, enabled: bool, checked: str | None) -> dict:
    """Public projection used by the API and the gate. Never includes env values.

    ``argv`` is the resolved launch command; ``identity`` is the fingerprint a recorded
    check must match; ``trusted`` is True only when they do.
    """
    launch = launch_identity(name, config)
    identity = launch[1] if launch else None
    status, bound = parse_check(checked)
    return {
        "availability": availability(enabled, checked, identity),
        "identity": identity,
        "argv": launch[0] if launch else None,
        # A stale check (config or binary changed since) is reported but not trusted.
        "check_status": status if status and bound == identity else None,
        "trusted": bool(launch and bound == identity and status),
    }


def evaluate_availability(profile) -> str:
    """Compute availability for an ``AgentProfile`` ORM row or agent dict.

    Matches the desktop Agents API (``_agent_state``) so mobile capabilities
    and handoff see the exact same ``ready`` / ``unchecked`` / ``disabled``
    status as the desktop UI.
    """
    from crabagent.core.acp.manager import runtime_config_of

    if isinstance(profile, dict):
        name = str(profile.get("name") or "")
        enabled = bool(profile.get("enabled", False))
        checked = profile.get("acp_check")
        raw_cfg = profile.get("runtime_config")
    else:
        name = str(getattr(profile, "name", "") or "")
        enabled = bool(getattr(profile, "enabled", False))
        checked = getattr(profile, "acp_check", None)
        raw_cfg = getattr(profile, "runtime_config", None)
    state = describe(
        name,
        runtime_config_of({"runtime_config": raw_cfg}),
        enabled=enabled,
        checked=checked,
    )
    return str(state["availability"])


def gate(agent_def: dict) -> str | None:
    """Return a user-facing reason when this external agent must not run, else ``None``.

    Shared by chat turns, sync delegation and background delegation so every entry
    point refuses for the same reason.
    """
    if agent_def.get("runtime") != "acp":
        return None
    from crabagent.core.acp.manager import runtime_config_of

    config = runtime_config_of(agent_def)
    state = describe(
        agent_def["name"],
        config,
        enabled=bool(agent_def.get("enabled")),
        checked=agent_def.get("acp_check"),
    )
    reason = {
        "disabled": "is disabled. Enable it on the Agents page.",
        "missing_binary": "binary not found. Install the CLI on the host running CrabAgent.",
        "unchecked": "has not been checked yet. Run a connection check on the Agents page first.",
        "auth_required": "needs sign-in. Run the official CLI login once on this machine.",
        "verification_required": "needs Google account verification. Open its settings on the Agents page.",
        "check_failed": "failed its last connection check. Re-run the check on the Agents page.",
    }.get(state["availability"])
    return f"External agent '{agent_def['name']}' {reason}" if reason else None


async def lookup_agent_for_gate(name: str) -> dict | None:
    """Fetch any ACP profile by name, including disabled ones (the registry hides those).

    Returns ``None`` for unknown names and for ordinary LLM agents so callers can keep
    their existing "not found" behaviour for those.
    """
    from sqlalchemy import select

    from crabagent.core.acp.manager import runtime_config_of
    from crabagent.core.database import AgentProfile, async_session_factory

    try:
        async with async_session_factory() as db:
            row = (await db.execute(select(AgentProfile).where(AgentProfile.name == name))).scalar_one_or_none()
    except Exception:
        return None
    if row is None or (row.runtime or "llm") != "acp":
        return None
    return {
        "name": row.name,
        "runtime": "acp",
        "enabled": bool(row.enabled),
        "acp_check": row.acp_check or "",
        "runtime_config": runtime_config_of({"runtime_config": row.runtime_config}),
    }


async def check_connection(argv: list[str]) -> str:
    """Short handshake (initialize + session/new) in an empty temp dir; no prompt is sent.

    Returns ``ready`` / ``auth_required`` / ``check_failed``. Uses the agent's own
    stored login; never calls ``authenticate`` and never touches credentials.
    """
    client: ACPClient | None = None
    try:
        with tempfile.TemporaryDirectory(prefix="crabagent-acp-check-") as cwd:
            try:
                async with asyncio.timeout(20):
                    client = await ACPClient.connect(argv, cwd)
                    info = client.initialize_result
                    if not isinstance(info, dict) or info.get("protocolVersion") != PROTOCOL_VERSION:
                        return "check_failed"
                    session = await client.request("session/new", {"cwd": cwd, "mcpServers": []})
                    if not isinstance(session, dict) or not session.get("sessionId"):
                        return "check_failed"
                    caps = info.get("agentCapabilities") or {}
                    if "close" in ((caps.get("sessionCapabilities") or {}) if isinstance(caps, dict) else {}):
                        try:
                            await client.request("session/close", {"sessionId": session["sessionId"]}, timeout=2)
                        except ACPError:
                            pass
                    return "ready"
            finally:
                if client is not None:
                    await client.close()
    except ACPAuthRequired:
        return "auth_required"
    except (ACPError, OSError, TimeoutError, ValueError):
        return "check_failed"
    except Exception:  # a broken agent binary must not break the settings page
        return "check_failed"
