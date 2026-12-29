"""Deployment-approved JSON sources. No URL, command or argument is taken from a dashboard."""

import asyncio
import hashlib
import os
import signal
from pathlib import Path
from typing import Literal
from urllib.parse import urlsplit

import httpx
from pydantic import BaseModel, ConfigDict, Field, field_validator

LIMIT = 1_000_000


class Source(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True, str_strip_whitespace=True)
    id: str = Field(pattern=r"^[a-z][a-z0-9_-]{0,39}$")
    label: str = Field(min_length=1, max_length=80)
    users: list[int] = Field(min_length=1)
    columns: list[str] = Field(min_length=1, max_length=32)
    path: list[str] = Field(default_factory=list, max_length=6)
    readOnly: Literal[True]
    timeout: int = Field(default=10, ge=1, le=30)

    @field_validator("columns")
    @classmethod
    def valid_columns(cls, cols):
        if len(set(cols)) != len(cols) or any(not c or len(c) > 80 for c in cols):
            raise ValueError("Invalid columns")
        return cols


class API(Source):
    type: Literal["api"]
    url: str = Field(max_length=2048)
    bearerEnv: str | None = Field(default=None, pattern=r"^WB_[A-Z0-9_]+$")

    @field_validator("url")
    @classmethod
    def https(cls, value):
        u = urlsplit(value)
        if u.scheme != "https" or not u.hostname or u.username is not None or u.fragment or "\\" in value:
            raise ValueError("Fixed HTTPS endpoint required")
        return value


class Bash(Source):
    type: Literal["bash"]
    script: str = Field(pattern=r"^[a-zA-Z0-9_-]+\.sh$")
    sha256: str = Field(pattern=r"^[a-f0-9]{64}$")
    args: list[str] = Field(default_factory=list, max_length=16)


def script_bytes(a: Bash):
    path = Path.home() / ".crabagent" / "workbench-scripts" / a.script
    if path.is_symlink() or not path.is_file() or path.stat().st_mode & 0o022:
        raise ValueError("Unsafe script")
    with path.open("rb") as f:
        data = f.read(131073)
    if not data or len(data) > 131072 or hashlib.sha256(data).hexdigest() != a.sha256:
        raise ValueError("Script approval mismatch")
    return data


def ready(a):
    if isinstance(a, API):
        return not a.bearerEnv or bool(os.environ.get(a.bearerEnv))
    try:
        script_bytes(a)
        return os.name == "posix" and os.access("/bin/bash", os.X_OK)
    except (OSError, ValueError):
        return False


async def fetch_api(a: API):
    headers = {"Accept": "application/json", "Accept-Encoding": "identity"}
    if a.bearerEnv:
        headers["Authorization"] = "Bearer " + os.environ[a.bearerEnv]
    async with httpx.AsyncClient(trust_env=False, follow_redirects=False, timeout=a.timeout) as client:
        async with client.stream("GET", a.url, headers=headers) as response:
            if (
                not 200 <= response.status_code < 300
                or response.headers.get("content-encoding", "identity") != "identity"
            ):
                raise ValueError("API request failed")
            data = bytearray()
            async for part in response.aiter_bytes(65536):
                if len(data) + len(part) > LIMIT:
                    raise ValueError("Oversized response")
                data.extend(part)
            return data.decode("utf-8-sig")


async def fetch_bash(a: Bash):
    return await run_script(script_bytes(a), a.args)


async def run_script(script, args, *, business=False):
    env = {"PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "C"}
    if business:
        home = Path.home()
        env.update(
            HOME=str(home),
            LANG="en_US.UTF-8",
            PATH=f"{home}/.local/bin:/opt/homebrew/bin:/usr/local/bin:" + env["PATH"],
        )
    # Run the verified bytes, not a path that may have changed since approval.
    proc = await asyncio.create_subprocess_exec(
        "/bin/bash",
        "--noprofile",
        "--norc",
        "-s",
        "--",
        *args,
        cwd="/",
        env=env,
        start_new_session=True,
        stdin=asyncio.subprocess.PIPE,
        stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.DEVNULL,
    )
    try:
        proc.stdin.write(script)
        proc.stdin.close()
        data = bytearray()
        while chunk := await proc.stdout.read(65536):
            if len(data) + len(chunk) > LIMIT:
                raise ValueError("Oversized output")
            data.extend(chunk)
        if await proc.wait() != 0:
            raise ValueError("Script failed")
        return data.decode("utf-8-sig")
    finally:
        if proc.returncode is None:
            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            await proc.communicate()


async def fetch(a):
    try:
        async with asyncio.timeout(a.timeout):
            return await (fetch_api(a) if isinstance(a, API) else fetch_bash(a))
    except Exception:
        raise ValueError("External data source unavailable") from None
