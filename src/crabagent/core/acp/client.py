"""Line-delimited JSON-RPC 2.0 client for an ACP agent subprocess.

ACP (https://agentclientprotocol.com) is the mirror image of MCP: here *we* are the
client and the agent (``agy acp``) is the server. Two properties drive this module's
shape:

* ``session/prompt`` is a long-lived request. While it is open the agent pushes
  ``session/update`` notifications, which we hand to ``on_notification``.
* Permission requests are **reverse RPC**: the agent sends a request *with an id*
  (``session/request_permission``, ``fs/read_text_file``, ...) and blocks until we
  answer. The reader loop therefore has to serve both directions; a client that only
  pairs responses will hang forever on the first tool call.
"""

from __future__ import annotations

import asyncio
import json
import logging
from collections.abc import Awaitable, Callable
from dataclasses import dataclass, field
from typing import Any

logger = logging.getLogger(__name__)

PROTOCOL_VERSION = 1

NotificationHandler = Callable[[str, dict[str, Any]], Awaitable[None]]
"""``async (method, params)`` for agent notifications (``session/update`` etc.)."""

RequestHandler = Callable[[str, dict[str, Any]], Awaitable[Any]]
"""``async (method, params) -> result`` for reverse RPC requests from the agent."""


class ACPError(Exception):
    """A JSON-RPC error response or a protocol-level failure."""

    def __init__(self, code: int, message: str, data: Any = None):
        super().__init__(f"ACP error {code}: {message}")
        self.code = code
        self.message = message
        self.data = data


class ACPAuthRequired(ACPError):
    """The agent has no cached credentials (code -32000, 'Authentication required')."""


AUTH_REQUIRED_CODE = -32000


def unwrap_update(params: dict[str, Any]) -> dict[str, Any]:
    """Normalise ``session/update`` params across ACP implementations.

    The spec places ``sessionUpdate`` and its fields directly under ``params``; the
    Antigravity server (1.5.x) nests them under ``params.update``. Merge both so
    handlers can read ``sessionUpdate`` / ``content`` / ``toolCallId`` from one dict.
    ``sessionId`` stays top-level in both shapes.
    """
    update = params.get("update")
    if isinstance(update, dict):
        merged = {k: v for k, v in params.items() if k != "update"}
        merged.update(update)
        return merged
    return params


@dataclass
class ACPClient:
    """Owns one agent subprocess and multiplexes JSON-RPC over its stdio."""

    process: asyncio.subprocess.Process
    on_notification: NotificationHandler | None = None
    on_request: RequestHandler | None = None
    client_name: str = "crabagent"

    initialize_result: dict[str, Any] | None = None
    _next_id: int = 1
    _pending: dict[int, asyncio.Future[Any]] = field(default_factory=dict)
    _reader_task: asyncio.Task | None = None
    _stderr_task: asyncio.Task | None = None
    _stderr_tail: list[str] = field(default_factory=list)
    _closed: bool = False

    # ── lifecycle ──────────────────────────────────────────────────────────

    @classmethod
    async def connect(
        cls,
        argv: list[str],
        cwd: str,
        *,
        on_notification: NotificationHandler | None = None,
        on_request: RequestHandler | None = None,
        env: dict[str, str] | None = None,
        client_name: str = "crabagent",
        client_version: str = "0.0.0",
    ) -> ACPClient:
        proc = await asyncio.create_subprocess_exec(
            *argv,
            stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
            cwd=cwd,
            env=env,
            limit=64 * 1024 * 1024,  # tool_call_update content can be large
        )
        client = cls(process=proc, on_notification=on_notification, on_request=on_request, client_name=client_name)
        client._reader_task = asyncio.create_task(client._read_loop(), name="acp-reader")
        client._stderr_task = asyncio.create_task(client._drain_stderr(), name="acp-stderr")
        try:
            client.initialize_result = await client.initialize(client_version)
        except BaseException:
            await client.close()
            raise
        return client

    async def initialize(self, client_version: str = "0.0.0") -> dict[str, Any]:
        """Handshake. Purely local — the agent answers from its own binary."""
        return await self.request(
            "initialize",
            {
                "protocolVersion": PROTOCOL_VERSION,
                # We deliberately do not advertise fs/terminal capabilities: the agent
                # operates the workspace itself. Declaring one would obligate us to
                # answer the matching reverse requests (fs/read_text_file, ...).
                "clientCapabilities": {"fs": {"readTextFile": False, "writeTextFile": False}, "terminal": False},
                "clientInfo": {"name": self.client_name, "version": client_version},
            },
        )

    async def close(self) -> None:
        if self._closed:
            return
        self._closed = True
        for fut in self._pending.values():
            if not fut.done():
                fut.cancel()
        self._pending.clear()
        for task in (self._reader_task, self._stderr_task):
            if task and not task.done():
                task.cancel()
        try:
            if self.process.stdin:
                self.process.stdin.close()
        except Exception:
            pass
        try:
            self.process.terminate()
        except ProcessLookupError:
            pass
        try:
            await asyncio.wait_for(self.process.wait(), timeout=3)
        except TimeoutError:
            self.process.kill()
            await self.process.wait()
        except Exception:
            pass

    @property
    def stderr_tail(self) -> str:
        return "".join(self._stderr_tail[-20:])

    # ── outgoing ───────────────────────────────────────────────────────────

    async def request(self, method: str, params: dict[str, Any] | None = None, *, timeout: float | None = None) -> Any:
        if self._closed:
            raise ACPError(-1, "client closed")
        req_id = self._next_id
        self._next_id += 1
        fut: asyncio.Future[Any] = asyncio.get_running_loop().create_future()
        self._pending[req_id] = fut
        payload = {"jsonrpc": "2.0", "id": req_id, "method": method}
        if params is not None:
            payload["params"] = params
        try:
            self.process.stdin.write((json.dumps(payload, ensure_ascii=False) + "\n").encode())
            await self.process.stdin.drain()
        except Exception as exc:
            self._pending.pop(req_id, None)
            raise ACPError(-1, f"failed to send {method}: {exc}") from exc
        try:
            return await asyncio.wait_for(fut, timeout) if timeout else await fut
        except TimeoutError as exc:
            self._pending.pop(req_id, None)
            raise ACPError(-2, f"{method} timed out after {timeout}s") from exc

    def notify(self, method: str, params: dict[str, Any] | None = None) -> None:
        """Fire-and-forget message (used for ``session/cancel``)."""
        payload: dict[str, Any] = {"jsonrpc": "2.0", "method": method}
        if params is not None:
            payload["params"] = params
        try:
            self.process.stdin.write((json.dumps(payload, ensure_ascii=False) + "\n").encode())
        except Exception:
            logger.debug("ACP notify %s failed (process gone?)", method)

    # ── incoming ───────────────────────────────────────────────────────────

    async def _read_loop(self) -> None:
        assert self.process.stdout is not None
        try:
            while True:
                line = await self.process.stdout.readline()
                if not line:
                    break
                text = line.decode("utf-8", errors="replace").strip()
                if not text:
                    continue
                try:
                    msg = json.loads(text)
                except json.JSONDecodeError:
                    logger.debug("ACP non-JSON stdout line: %s", text[:200])
                    continue
                if "method" in msg and "id" in msg:
                    # Reverse RPC requests may await user confirmation; run concurrently so
                    # the reader loop keeps draining stdout without deadlocking.
                    asyncio.create_task(self._dispatch(msg))
                else:
                    # Preserve strict FIFO order between session/update notifications and
                    # responses so trailing text chunks never race past session/prompt.
                    await self._dispatch(msg)
        except asyncio.CancelledError:
            raise
        except Exception:
            logger.exception("ACP reader loop crashed")
        finally:
            # Process exited: fail every in-flight request so callers do not hang.
            for fut in self._pending.values():
                if not fut.done():
                    fut.set_exception(ACPError(-3, "agent process closed stdout"))
            self._pending.clear()

    async def _dispatch(self, msg: dict[str, Any]) -> None:
        if "method" in msg:
            params = msg.get("params") or {}
            if "id" in msg:
                # Reverse RPC request from the agent — must be answered.
                req_id = msg["id"]
                try:
                    if self.on_request is None:
                        raise ACPError(-32601, f"method not supported: {msg['method']}")
                    result = await self.on_request(msg["method"], params)
                    response: dict[str, Any] = {"jsonrpc": "2.0", "id": req_id, "result": result}
                except ACPError as exc:
                    response = {"jsonrpc": "2.0", "id": req_id, "error": {"code": exc.code, "message": exc.message}}
                except Exception as exc:
                    response = {"jsonrpc": "2.0", "id": req_id, "error": {"code": -32603, "message": str(exc)}}
                try:
                    self.process.stdin.write((json.dumps(response, ensure_ascii=False) + "\n").encode())
                    await self.process.stdin.drain()
                except Exception:
                    logger.debug("ACP: failed to answer reverse request %s", msg.get("method"))
            elif self.on_notification is not None:
                try:
                    await self.on_notification(msg["method"], unwrap_update(params))
                except Exception:
                    logger.exception("ACP notification handler failed for %s", msg["method"])
            return

        req_id = msg.get("id")
        fut = self._pending.pop(req_id, None) if isinstance(req_id, int) else None
        if fut is None or fut.done():
            return
        if "error" in msg:
            err = msg["error"] or {}
            code = int(err.get("code", 0))
            message = str(err.get("message", "unknown error"))
            exc_cls = ACPAuthRequired if (code == AUTH_REQUIRED_CODE and "auth" in message.lower()) else ACPError
            fut.set_exception(exc_cls(code, message, err.get("data")))
        else:
            fut.set_result(msg.get("result"))

    async def _drain_stderr(self) -> None:
        assert self.process.stderr is not None
        try:
            while True:
                line = await self.process.stderr.readline()
                if not line:
                    break
                text = line.decode("utf-8", errors="replace")
                self._stderr_tail.append(text)
                if len(self._stderr_tail) > 20:
                    del self._stderr_tail[:-20]
                logger.debug("ACP stderr: %s", text.rstrip()[:300])
        except asyncio.CancelledError:
            raise
        except Exception:
            pass
