import asyncio
import logging
import os
import shlex
import subprocess
import sys
import tempfile
import time
from typing import Any

from crabagent.core.agent.tools.path_utils import get_workspace_root, resolve_tool_path
from crabagent.core.agent.tools.registry import registry
from crabagent.core.agent.tools.sandbox import truncate_output, validate_command
from crabagent.core.agent.tools.text_encoding import StreamDecoder, windows_output_encoding

logger = logging.getLogger(__name__)

# ── Platform detection ─────────────────────────────────────────────────
IS_WINDOWS = sys.platform == "win32"

# Emit BASH_OUTPUT events at most every N seconds
_EMIT_INTERVAL = 0.15

# When reading stream chunks, timeout per individual read() call.
# Prevents hanging if the process stalls without producing output.
_CHUNK_READ_TIMEOUT = 60

_ENCODING = windows_output_encoding()

def _build_subprocess_kwargs(workdir: str | None = None) -> dict:
    """Build platform-appropriate kwargs for subprocess creation."""
    kwargs: dict[str, Any] = {}
    if workdir:
        kwargs["cwd"] = workdir
    if IS_WINDOWS:
        # CREATE_NEW_PROCESS_GROUP allows Ctrl-Break; CREATE_NO_WINDOW
        # suppresses the console popup on GUI-launched processes.
        kwargs["creationflags"] = (
            subprocess.CREATE_NEW_PROCESS_GROUP
            | getattr(subprocess, "CREATE_NO_WINDOW", 0)
        )
    else:
        kwargs["start_new_session"] = True
    return kwargs


def _with_profile(command: str, workdir: str | None) -> str:
    """Restore the requested cwd after sourcing profiles that may run cd."""
    profile = (
        "export SHELL=$(echo $SHELL 2>/dev/null || echo /bin/sh); "
        "[ -f ~/.zprofile ] && . ~/.zprofile; "
        "[ -f ~/.bash_profile ] && . ~/.bash_profile; "
        "[ -f ~/.profile ] && . ~/.profile; "
    )
    if workdir:
        profile += f"cd {shlex.quote(workdir)} || exit 1; "
    return profile + command


def _get_subprocess_env() -> dict[str, str]:
    """Return an environment dict that encourages UTF-8 output."""
    env = os.environ.copy()
    if IS_WINDOWS:
        # Force Python child processes to use UTF-8, and set the console
        # codepage to 65001 (UTF-8).  Non-Python programs may still emit
        # the OEM codepage, which _ENCODING handles.
        env["PYTHONIOENCODING"] = "utf-8"
        env["PYTHONUTF8"] = "1"
    return env


async def _emit_bash_output(context: Any, text: str, tool_call_id: str = "") -> None:
    """Emit a BASH_OUTPUT SSE event for real-time frontend display."""
    if not context or not hasattr(context, "event_bus") or not context.event_bus:
        return
    from crabagent.core.event import AgentEvent, EventType

    await context.event_bus.emit(
        AgentEvent(
            type=EventType.BASH_OUTPUT,
            data={"text": text, "tool_call_id": tool_call_id},
        )
    )


if IS_WINDOWS:
    _TOOL_DESCRIPTION = (
        "Execute a shell command (Windows cmd.exe / PowerShell). "
        "For long-running services (dev servers, watchers), "
        "set background=true to run in background and return immediately. "
        "Use Windows commands: dir, type, tasklist, taskkill, etc."
    )
else:
    _TOOL_DESCRIPTION = (
        "Execute a bash command. For long-running services (dev servers, watchers), "
        "set background=true to run in background and return immediately. "
        "Do NOT use osascript or open new Terminal windows."
    )


@registry.register(
    name="bash",
    description=_TOOL_DESCRIPTION,
    parameters={
        "type": "object",
        "properties": {
            "command": {
                "type": "string",
                "description": "The shell command to execute.",
            },
            "workdir": {
                "type": "string",
                "description": "Defaults to the session workspace. Relative paths are resolved from that workspace.",
            },
            "timeout": {
                "type": "integer",
                "description": "Timeout in milliseconds. Default: 120000.",
                "default": 120000,
            },
            "background": {
                "type": "boolean",
                "description": (
                    "Set true for long-running commands (dev servers, watchers, etc.). "
                    "Runs in background, returns immediately with PID."
                ),
                "default": False,
            },
        },
        "required": ["command"],
    },
    requires_permission=True,
)
async def bash_command(
    command: str,
    workdir: str | None = None,
    timeout: int = 120000,
    background: bool = False,
    context: Any = None,
) -> str:
    block_reason = validate_command(command)
    if block_reason:
        if block_reason.startswith("NEED_CONFIRM:"):
            detail = block_reason[len("NEED_CONFIRM:"):]
            if context and context.confirm_callback:
                approved = await context.confirm("bash", {
                    "command": command,
                    "warning": detail,
                })
                if not approved:
                    return f"Command denied by user: {detail}"
            else:
                return f"⚠️ 安全提醒：该命令需要您确认 — {detail}\n\n是否允许执行？请回复 yes/no。"
        else:
            return block_reason

    # Never silently fall back to the server cwd for a malformed workspace.
    if getattr(context, "workspace", None) and get_workspace_root(context) is None:
        return f"Error: invalid workspace: {context.workspace}"
    directory, error = resolve_tool_path(workdir or ".", context)
    if error:
        return error
    if directory is None or not directory.is_dir():
        return f"Error: working directory does not exist or is not a directory: {directory}"
    workdir = str(directory)
    if background:
        return await _run_background(command, workdir, context)

    full_command = command if IS_WINDOWS else _with_profile(command, workdir)

    try:
        proc = await asyncio.create_subprocess_shell(
            full_command,
            stdin=subprocess.DEVNULL,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
            env=_get_subprocess_env(),
            **_build_subprocess_kwargs(workdir),
        )

        timeout_sec = timeout / 1000.0
        collected_stdout: list[str] = []
        collected_stderr: list[str] = []

        # Try to extract tool_call_id from context for SSE event correlation
        tool_call_id = ""
        if context and hasattr(context, "metadata"):
            tool_call_id = context.metadata.get("current_tool_call_id", "")

        try:
            await asyncio.wait_for(
                _stream_output(
                    proc,
                    collected_stdout,
                    collected_stderr,
                    context,
                    tool_call_id,
                ),
                timeout=timeout_sec,
            )
            # Process completed within timeout
            await proc.wait()
            full_out = "".join(collected_stdout)
            full_err = "".join(collected_stderr)
            return _format_result(full_out, full_err, proc.returncode)

        except TimeoutError:
            # Process still running after timeout → auto-background
            return await _auto_background(
                proc, collected_stdout, collected_stderr, command, timeout_sec, context
            )

    except Exception as e:
        return f"Error executing command: {e}"


async def _stream_output(
    proc: asyncio.subprocess.Process,
    stdout_sink: list[str],
    stderr_sink: list[str],
    context: Any,
    tool_call_id: str = "",
) -> None:
    """Read stdout/stderr in chunks, emit BASH_OUTPUT events in real-time."""

    async def _read_stream(
        stream: asyncio.StreamReader,
        sink: list[str],
        label: str,
    ) -> None:
        buf = ""
        decoder = StreamDecoder(_ENCODING)
        last_emit = 0.0
        while True:
            try:
                chunk = await asyncio.wait_for(
                    stream.read(4096), timeout=_CHUNK_READ_TIMEOUT
                )
            except TimeoutError:
                # No data for a while, but process may still be running
                # Emit whatever we have buffered
                if buf:
                    await _emit_bash_output(context, buf, tool_call_id)
                    buf = ""
                    last_emit = time.monotonic()
                continue
            except Exception:
                break

            if not chunk:
                break

            text = decoder.decode(chunk)
            sink.append(text)
            buf += text

            now = time.monotonic()
            # Emit when buffer accumulates enough or enough time has passed
            if len(buf) >= 4096 or (now - last_emit) >= _EMIT_INTERVAL:
                await _emit_bash_output(context, buf, tool_call_id)
                buf = ""
                last_emit = now

        tail = decoder.decode(b"", final=True)
        sink.append(tail)
        buf += tail
        # Flush remaining buffer
        if buf:
            await _emit_bash_output(context, buf, tool_call_id)

    await asyncio.gather(
        _read_stream(proc.stdout, stdout_sink, "stdout"),
        _read_stream(proc.stderr, stderr_sink, "stderr"),
    )


def _format_result(
    stdout: str,
    stderr: str,
    returncode: int,
    timed_out: bool = False,
    timeout_sec: float = 0,
) -> str:
    """Format command output into a string result."""
    parts: list[str] = []
    if stdout:
        parts.append(stdout)
    if stderr:
        parts.append(f"[stderr]\n{stderr}")
    if returncode != 0:
        parts.append(f"[exit code: {returncode}]")
    if timed_out:
        parts.append(f"[timed out after {timeout_sec:.0f}s]")
    output = "\n".join(parts) if parts else "[no output]"
    return truncate_output(output)


# ── Platform-specific helpers ──────────────────────────────────────────


async def _check_process_alive(pid: int | str) -> str:
    """Check if a process is still running. Returns command-line or empty."""
    if IS_WINDOWS:
        cmd = f'tasklist /FI "PID eq {pid}" /FO CSV /NH'
    else:
        cmd = f"ps -p {pid} -o pid=,command="
    try:
        check = await asyncio.create_subprocess_shell(
            cmd,
            stdin=subprocess.DEVNULL,
            stdout=asyncio.subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            **_build_subprocess_kwargs(),
        )
        out, _ = await asyncio.wait_for(check.communicate(), timeout=5)
        text = out.decode(_ENCODING, errors="replace").strip()
        if IS_WINDOWS:
            # tasklist output: "python.exe","1234","Console","1","1,234 KB"
            # Return the image name
            if text and "INFO:" not in text:
                return text.split(",")[0].strip('"')
            return ""
        return text
    except Exception:
        return ""


async def _auto_background(
    proc: asyncio.subprocess.Process,
    collected_stdout: list[str],
    collected_stderr: list[str],
    command: str,
    timeout_sec: float,
    context: Any,
) -> str:
    """Process exceeded timeout — redirect remaining output to a log file and return."""

    pid = proc.pid
    log_dir = tempfile.gettempdir()
    log_file = os.path.join(log_dir, f"crabagent-bg-{pid}.log")

    # Write already-collected output to log file
    try:
        with open(log_file, "w", encoding="utf-8") as f:
            f.write("".join(collected_stdout))
            if collected_stderr:
                f.write("\n[stderr]\n")
                f.write("".join(collected_stderr))
    except Exception:
        pass

    # Redirect process remaining output to log file (append mode)
    for stream, prefix in ((proc.stdout, b""), (proc.stderr, b"[stderr] ")):
        if not stream:
            continue
        try:
            log_fd = os.open(log_file, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o644)
        except OSError:
            continue
        drain = _drain_to_fd(stream, log_fd, prefix=prefix)
        try:
            asyncio.ensure_future(drain)
        except Exception:
            drain.close()
            os.close(log_fd)

    # Emit final event to inform frontend
    try:
        tool_call_id = ""
        if context and hasattr(context, "metadata"):
            tool_call_id = context.metadata.get("current_tool_call_id", "")
        await _emit_bash_output(
            context,
            (
                f"\n⏳ 命令执行超过 {timeout_sec:.0f}s，已自动转入后台\n"
                f"   PID: {pid}\n"
                f"   日志: {log_file}\n"
            ),
            tool_call_id,
        )
    except Exception:
        pass

    # Check if process is still alive
    await asyncio.sleep(1)
    alive_info = await _check_process_alive(pid)
    status_line = f"  command: {alive_info}\n" if alive_info else ""

    partial_out = "".join(collected_stdout)
    partial_err = "".join(collected_stderr)
    result = _format_result(partial_out, partial_err, -1)

    # Platform-specific tail/kill hints
    if IS_WINDOWS:
        tail_hint = f"  查看最新输出: powershell -c \"Get-Content -Tail 50 '{log_file}'\"\n"
        kill_hint = f"  终止: taskkill /PID {pid} /F\n"
    else:
        tail_hint = f"  查看最新输出: tail -50 {log_file}\n"
        kill_hint = f"  终止: kill {pid}\n"

    return (
        f"{result}\n"
        f"[auto-background] 命令超过 {timeout_sec:.0f}s 仍在运行，已转入后台\n"
        f"  PID: {pid}\n"
        f"{status_line}"
        f"  日志: {log_file}\n"
        f"{tail_hint}"
        f"{kill_hint}"
    )


async def _drain_to_fd(
    stream: asyncio.StreamReader,
    fd: int,
    max_bytes: int = 500_000,
    prefix: bytes = b"",
) -> None:
    """Drain remaining stream output to a file descriptor."""
    collected = 0
    wrote_prefix = not prefix  # Skip prefix on first write if empty
    try:
        while collected < max_bytes:
            try:
                chunk = await asyncio.wait_for(stream.read(4096), timeout=5)
            except Exception:
                break
            if not chunk:
                break
            if not wrote_prefix:
                os.write(fd, prefix)
                wrote_prefix = True
            os.write(fd, chunk)
            collected += len(chunk)
    except Exception:
        pass
    finally:
        try:
            os.close(fd)
        except Exception:
            pass


async def _run_background(
    command: str, workdir: str | None = None, context: Any = None
) -> str:
    """Start command in background and return immediately."""

    log_dir = tempfile.gettempdir()
    pid = os.getpid()
    log_file = os.path.join(log_dir, f"crabagent-bg-{pid}.log")

    if IS_WINDOWS:
        # Windows: use START /B to launch in background.
        # We run a small wrapper via cmd.exe that echoes the PID.
        # Use PowerShell for reliable PID capture.
        wrapped = (
            f'$ErrorActionPreference="SilentlyContinue"; '
            f'$p = Start-Process -FilePath "cmd.exe" '
            f'-ArgumentList "/c {command}" '
            f'-WindowStyle Hidden -PassThru '
            f'-RedirectStandardOutput "{log_file}" '
            f'-RedirectStandardError "{log_file}.err"; '
            f'Write-Output $p.Id'
        )
        shell_executable = "powershell"
        shell_prefix = ["-NoProfile", "-Command", wrapped]
    else:
        script = _with_profile(command, workdir)
        wrapped = f"nohup /bin/sh -c {shlex.quote(script)} > {shlex.quote(log_file)} 2>&1 & echo $!"
        shell_executable = None
        shell_prefix = None

    try:
        spawn_kwargs = _build_subprocess_kwargs(workdir)
        spawn_kwargs["stdin"] = subprocess.DEVNULL
        spawn_kwargs["stdout"] = asyncio.subprocess.PIPE
        spawn_kwargs["stderr"] = asyncio.subprocess.PIPE
        spawn_kwargs["env"] = _get_subprocess_env()

        if IS_WINDOWS:
            # Use create_subprocess_exec to invoke powershell explicitly
            proc = await asyncio.create_subprocess_exec(
                shell_executable, *shell_prefix,
                **spawn_kwargs,
            )
        else:
            proc = await asyncio.create_subprocess_shell(
                wrapped,
                **spawn_kwargs,
            )

        stdout, stderr = await asyncio.wait_for(proc.communicate(), timeout=10)

        pid_str = stdout.decode(_ENCODING, errors="replace").strip()
        err_str = stderr.decode(_ENCODING, errors="replace").strip()

        if proc.returncode != 0 or not pid_str:
            return f"[background] failed to start\n{err_str}"

        # Emit event for frontend
        await _emit_bash_output(
            context,
            f"[background] PID={pid_str} — process started\n  log: {log_file}\n",
        )

        await asyncio.sleep(1)
        alive_info = await _check_process_alive(pid_str)
        if alive_info:
            if IS_WINDOWS:
                tail_hint = f"  powershell: Get-Content -Tail 20 '{log_file}'"
            else:
                tail_hint = f"  tail: tail -f {log_file}"
            return (
                f"[background] PID={pid_str} — process is running\n"
                f"  command: {alive_info}\n"
                f"  log: {log_file}\n"
                f"  {tail_hint}"
            )

        if IS_WINDOWS:
            return f"[background] PID={pid_str}\n  log: {log_file}\n  check: tasklist /FI \"PID eq {pid_str}\""
        else:
            return f"[background] PID={pid_str}\n  log: {log_file}\n  check: ps -p {pid_str}"
    except TimeoutError:
        try:
            proc.kill()
            await asyncio.wait_for(proc.wait(), timeout=3)
        except Exception:
            pass
        return "[background] error: shell timed out starting background process"
    except Exception as e:
        return f"[background] error: {e}"
