"""In-process loopback Streamable HTTP MCP server exposing CrabAgent's macOS desktop tools to ACP.

Why in-process over loopback instead of a standalone stdio binary or global ``mcp_config.json``:
* The Electron desktop bridge credentials (``CRAB_COLLAB_BROWSER_PORT`` / ``TOKEN``) are ephemeral
  per desktop launch and live in CrabAgent's backend process environment.
* First-time app allowlisting (``APP_NOT_ALLOWLISTED``) and voice interruption barriers
  (``VoiceControl``) must share the live ``AgentContext`` (its ``confirm_callback``, visual
  checkpoint cache, and audit metadata) of the active ACP turn.
* Binding strictly to ``127.0.0.1`` on an ephemeral port with a per-turn 256-bit Bearer token
  keeps the endpoint unreachable over LAN/Tailscale and leaves the user's global ``agy`` config
  untouched.
"""

from __future__ import annotations

import asyncio
import contextlib
import copy
import inspect
import json
import logging
import os
import re
import secrets
import socket
import weakref
from collections.abc import AsyncIterator
from typing import Any

import uvicorn
from starlette.applications import Starlette
from starlette.requests import Request
from starlette.responses import JSONResponse, Response
from starlette.routing import Route

logger = logging.getLogger(__name__)

MACOS_MCP_SERVER_NAME = "crab-macos"
MACOS_MCP_TOOL_PREFIX = f"mcp_{MACOS_MCP_SERVER_NAME}_"
_DEFAULT_PROTOCOL_VERSION = "2025-03-26"


def is_macos_bridge_available() -> bool:
    """Return True when the local Electron desktop helper bridge is active in this process."""
    return bool(os.environ.get("CRAB_COLLAB_BROWSER_PORT") and os.environ.get("CRAB_COLLAB_BROWSER_TOKEN"))


def macos_mcp_prompt_guidance(*, voice: bool = False) -> str:
    """Concise guidance appended via ACP ``systemPrompt.append`` when macOS MCP is attached."""
    lines = [
        f"You have local macOS desktop control tools via the `{MACOS_MCP_SERVER_NAME}` MCP server "
        f"(`{MACOS_MCP_TOOL_PREFIX}macos_windows`, `macos_observe`, `macos_capture`, `macos_act`, "
        "`macos_click`, `macos_type`, `macos_key`, `macos_scroll`, `macos_activate`, etc.).",
        "Use them directly when the user asks you to inspect or operate macOS application windows.",
        "Always observe first (`macos_windows` then `macos_observe` or `macos_capture`) before clicking "
        "or typing, and never reuse stale coordinates from earlier turns.",
        "Prefer `macos_act` with `observe_after=true` and `coord_space=\"window\"` (passing `window_id` "
        "and `pid`). First-time control of an app automatically prompts the user for approval via "
        "CrabAgent—do not refuse on the user's behalf.",
    ]
    if voice:
        lines.append(
            "Voice-control mode is active: the user may interrupt mid-task. Pass at most one step per "
            "`macos_act` call with `observe_after=true`. If a tool reports a user interruption, "
            "immediately re-observe the target window and follow the latest spoken instruction without "
            "retrying skipped actions. Lead your final reply with a 1-2 sentence core conclusion first, "
            "followed by details or tables so the compact HUD and voice readout surface key findings immediately."
        )
    return "\n".join(lines)


def _discover_macos_tools(context: Any) -> dict[str, Any]:
    """Return all registered macOS desktop control tools (name -> ToolInfo)."""
    # Ensure macOS tools are registered even in lightweight unit tests.
    import crabagent.core.agent.tools.macos_computer  # noqa: F401
    from crabagent.core.agent.tools.registry import registry as global_registry

    tools: dict[str, Any] = {}
    registries = []
    ctx_reg = getattr(context, "tool_registry", None)
    if ctx_reg is not None:
        registries.append(ctx_reg)
    registries.append(global_registry)

    for reg in registries:
        for info in reg.list_tools():
            if (
                info.name.startswith("macos_")
                and (info.metadata or {}).get("category") == "computer"
                and info.name not in tools
            ):
                tools[info.name] = info
        if tools:
            break
    return tools


def _filter_tool_args(handler: Any, arguments: dict[str, Any]) -> dict[str, Any]:
    """Drop unexpected metadata arguments (such as agy's injected ``toolSummary``)."""
    sig = inspect.signature(handler)
    has_var_kw = any(p.kind is inspect.Parameter.VAR_KEYWORD for p in sig.parameters.values())
    allowed = {
        name
        for name, param in sig.parameters.items()
        if name != "context"
        and param.kind in (inspect.Parameter.POSITIONAL_OR_KEYWORD, inspect.Parameter.KEYWORD_ONLY)
    }
    if has_var_kw:
        return {k: v for k, v in arguments.items() if k != "context" and k != "toolSummary"}
    return {k: v for k, v in arguments.items() if k in allowed}


def _decode_data_url(url: str) -> tuple[str, str] | None:
    if not url.startswith("data:") or "," not in url:
        return None
    header, b64 = url.split(",", 1)
    if ";base64" not in header.lower():
        return None
    mime = header[5:].split(";", 1)[0].strip()
    b64 = b64.strip()
    return (mime, b64) if b64 else None


# Keep text metadata alongside screenshots compact enough that agy keeps the
# ImageContent inline instead of offloading both text and image to disk (which
# would otherwise force an extra read_file roundtrip after every single click).
_MAX_IMAGE_META_CHARS = 5800


def _compact_observation_text(text: str, max_chars: int = _MAX_IMAGE_META_CHARS) -> str:
    if len(text) <= max_chars:
        return text

    # Preserve any trailing human-readable coordinate hint appended after the JSON payload.
    head = text
    tail = ""
    if "\n\n" in text:
        prefix, sep, suffix = text.rpartition("\n\n")
        if suffix and not suffix.lstrip().startswith(("{", "[", "}", "]", '"')):
            head = prefix
            tail = sep + suffix

    budget = max(800, max_chars - len(tail))
    try:
        parsed = json.loads(head)
    except Exception:
        # _result() may have already truncated pretty-printed JSON at 12k chars.
        squeezed = re.sub(r"\n\s+", " ", head)
        if len(squeezed) > budget:
            squeezed = squeezed[: budget - 16].rstrip() + " ...[truncated]"
        return squeezed + tail

    compact = json.dumps(parsed, ensure_ascii=False, separators=(",", ":"))
    if len(compact) <= budget:
        return compact + tail

    if isinstance(parsed, dict) and isinstance(parsed.get("nodes"), list):
        nodes = parsed["nodes"]
        trimmed = dict(parsed)
        trimmed["totalNodes"] = len(nodes)
        trimmed["nodesTruncated"] = True
        lo, hi = 0, len(nodes)
        best = ""
        while lo <= hi:
            mid = (lo + hi) // 2
            trimmed["nodes"] = nodes[:mid]
            candidate = json.dumps(trimmed, ensure_ascii=False, separators=(",", ":"))
            if len(candidate) <= budget:
                best = candidate
                lo = mid + 1
            else:
                hi = mid - 1
        if best:
            return best + tail

    return compact[: budget - 16].rstrip() + " ...[truncated]" + tail


def _to_mcp_content(result: Any) -> list[dict[str, Any]]:
    """Convert CrabAgent tool return values (str or OpenAI multimodal blocks) to MCP content items."""
    if isinstance(result, str):
        return [{"type": "text", "text": result}]
    if isinstance(result, list):
        has_image = any(
            isinstance(block, dict) and block.get("type") in ("image_url", "image") for block in result
        )
        items: list[dict[str, Any]] = []
        for block in result:
            if isinstance(block, str):
                text = _compact_observation_text(block) if has_image else block
                items.append({"type": "text", "text": text})
                continue
            if not isinstance(block, dict):
                items.append({"type": "text", "text": str(block)})
                continue
            btype = block.get("type")
            if btype == "text":
                raw_text = str(block.get("text", ""))
                text = _compact_observation_text(raw_text) if has_image else raw_text
                items.append({"type": "text", "text": text})
            elif btype == "image_url":
                img_obj = block.get("image_url")
                url = img_obj.get("url", "") if isinstance(img_obj, dict) else ""
                decoded = _decode_data_url(str(url))
                if decoded:
                    mime, b64 = decoded
                    items.append({"type": "image", "data": b64, "mimeType": mime or block.get("mime") or "image/png"})
                else:
                    items.append({"type": "text", "text": "[image omitted: non-inline URL]"})
            elif btype == "image" and block.get("data"):
                items.append(
                    {
                        "type": "image",
                        "data": str(block["data"]),
                        "mimeType": str(block.get("mimeType") or "image/png"),
                    }
                )
            else:
                items.append({"type": "text", "text": json.dumps(block, ensure_ascii=False)})
        return items or [{"type": "text", "text": ""}]
    if isinstance(result, dict):
        return [{"type": "text", "text": json.dumps(result, ensure_ascii=False)}]
    return [{"type": "text", "text": "" if result is None else str(result)}]


async def _consume_voice_interruption(context: Any) -> str | None:
    """Honor VoiceControl pause/amendment before running a macOS tool in ACP mode.

    Unlike ``run_agent``, an ACP turn cannot inject pending messages directly into
    the remote model's message list mid-turn. Instead, when the user speaks an
    amendment, we block the stale action, clear stale visual checkpoints, consume
    the pending spoken text, and return it to the ACP model as the tool result so
    it immediately re-observes and follows the updated instruction.
    """
    meta = getattr(context, "metadata", None)
    if not isinstance(meta, dict):
        return None
    gate = meta.get("_voice_control")
    if gate is None:
        return None
    await gate.wait()
    if not gate.stale:
        return None

    pending = meta.pop("_pending_user_messages", None) or []
    texts: list[str] = []
    for item in pending:
        if isinstance(item, str) and item.strip():
            texts.append(item.strip())
        elif isinstance(item, list):
            for part in item:
                if isinstance(part, dict) and part.get("type") == "text" and str(part.get("text", "")).strip():
                    texts.append(str(part["text"]).strip())

    gate.stale = False
    from crabagent.core.agent.tools.macos_computer import _clear_observation

    _clear_observation(context)
    if meta.get("_nav_used"):
        from crabagent.core.agent.tools.macos_target import invalidate

        await invalidate(context)

    if texts:
        joined = "\n".join(texts)
        return (
            "用户刚才插话更新了指令，本次旧操作未执行。\n"
            f"最新用户指令：{joined}\n"
            "请先重新观察当前窗口（macos_observe 或 macos_capture），再按最新指令执行，不要重试被跳过的旧计划。"
        )
    return "用户刚才插话中断了当前步骤，旧操作未执行。请先重新观察当前窗口再决定下一步。"


class LocalMacOSMCPServer:
    """Loopback-only Streamable HTTP MCP server multiplexed by per-turn Bearer token."""

    def __init__(self) -> None:
        self._bindings: dict[str, Any] = {}
        self._sessions: dict[str, str] = {}  # mcp_session_id -> turn_token
        self._lock = asyncio.Lock()
        self._server: uvicorn.Server | None = None
        self._serve_task: asyncio.Task[None] | None = None
        self._socket: socket.socket | None = None
        self._port: int | None = None

    @property
    def port(self) -> int | None:
        return self._port

    def _build_app(self) -> Starlette:
        async def handle_mcp(request: Request) -> Response:
            token = self._extract_token(request)
            context = self._bindings.get(token) if token else None
            if context is None:
                return JSONResponse({"error": "Unauthorized"}, status_code=401)

            if request.method == "DELETE":
                sid = request.headers.get("mcp-session-id")
                if sid:
                    self._sessions.pop(sid, None)
                return Response(status_code=204)

            if request.method != "POST":
                return Response(status_code=405, headers={"Allow": "POST, DELETE"})

            try:
                body = await request.json()
            except Exception:
                return JSONResponse(
                    {"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": "Parse error"}},
                    status_code=400,
                )

            if isinstance(body, list):
                responses = []
                headers: dict[str, str] = {}
                for msg in body:
                    resp_obj, resp_headers = await self._handle_rpc(msg, token, context)
                    headers.update(resp_headers)
                    if resp_obj is not None:
                        responses.append(resp_obj)
                if not responses:
                    return Response(status_code=202, headers=headers)
                return JSONResponse(responses, headers=headers)

            resp_obj, resp_headers = await self._handle_rpc(body, token, context)
            if resp_obj is None:
                return Response(status_code=202, headers=resp_headers)
            return JSONResponse(resp_obj, headers=resp_headers)

        return Starlette(routes=[Route("/mcp", handle_mcp, methods=["POST", "GET", "DELETE"])])

    @staticmethod
    def _extract_token(request: Request) -> str:
        auth = request.headers.get("authorization") or ""
        if auth.lower().startswith("bearer "):
            return auth[7:].strip()
        return ""

    async def _handle_rpc(
        self, msg: Any, token: str, context: Any
    ) -> tuple[dict[str, Any] | None, dict[str, str]]:
        if not isinstance(msg, dict):
            return (
                {"jsonrpc": "2.0", "id": None, "error": {"code": -32600, "message": "Invalid Request"}},
                {},
            )
        method = msg.get("method")
        req_id = msg.get("id")
        params = msg.get("params") or {}
        is_notification = "id" not in msg

        if is_notification or (isinstance(method, str) and method.startswith("notifications/")):
            return None, {}

        if method == "initialize":
            sid = secrets.token_hex(16)
            self._sessions[sid] = token
            proto = str(params.get("protocolVersion") or _DEFAULT_PROTOCOL_VERSION)
            return (
                {
                    "jsonrpc": "2.0",
                    "id": req_id,
                    "result": {
                        "protocolVersion": proto,
                        "capabilities": {"tools": {"listChanged": False}},
                        "serverInfo": {"name": MACOS_MCP_SERVER_NAME, "version": "1.0.0"},
                    },
                },
                {"Mcp-Session-Id": sid},
            )

        if method == "ping":
            return {"jsonrpc": "2.0", "id": req_id, "result": {}}, {}

        if method == "tools/list":
            tools = _discover_macos_tools(context)
            tool_list = [
                {
                    "name": info.name,
                    "description": info.description,
                    "inputSchema": copy.deepcopy(info.parameters),
                }
                for info in tools.values()
            ]
            return {"jsonrpc": "2.0", "id": req_id, "result": {"tools": tool_list}}, {}

        if method == "tools/call":
            tool_name = str(params.get("name") or "")
            raw_args = params.get("arguments")
            arguments = raw_args if isinstance(raw_args, dict) else {}
            result = await self._call_tool(tool_name, arguments, context)
            return {"jsonrpc": "2.0", "id": req_id, "result": result}, {}

        return (
            {
                "jsonrpc": "2.0",
                "id": req_id,
                "error": {"code": -32601, "message": f"Method not found: {method}"},
            },
            {},
        )

    async def _call_tool(self, tool_name: str, arguments: dict[str, Any], context: Any) -> dict[str, Any]:
        tools = _discover_macos_tools(context)
        info = tools.get(tool_name)
        if info is None:
            return {
                "content": [{"type": "text", "text": f"Error: unknown macOS tool '{tool_name}'"}],
                "isError": True,
            }

        try:
            interrupted = await _consume_voice_interruption(context)
            if interrupted is not None:
                return {
                    "content": [{"type": "text", "text": interrupted}],
                    "isError": True,
                }
            filtered = _filter_tool_args(info.handler, arguments)
            raw_result = await info.handler(**filtered, context=context)
            return {"content": _to_mcp_content(raw_result), "isError": False}
        except asyncio.CancelledError:
            raise
        except Exception as exc:
            logger.debug("macOS MCP tool %s failed: %s", tool_name, exc)
            return {
                "content": [{"type": "text", "text": f"Error: {exc}"}],
                "isError": True,
            }

    async def ensure_started(self) -> int:
        async with self._lock:
            if self._port is not None and self._serve_task is not None and not self._serve_task.done():
                return self._port

            sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            sock.bind(("127.0.0.1", 0))
            sock.listen(64)
            sock.setblocking(False)
            port = sock.getsockname()[1]

            config = uvicorn.Config(
                self._build_app(),
                host="127.0.0.1",
                port=port,
                log_level="warning",
                access_log=False,
                lifespan="off",
            )
            server = uvicorn.Server(config)
            server.install_signal_handlers = lambda: None  # never touch process signal handlers
            task = asyncio.create_task(server.serve(sockets=[sock]), name="crab-macos-mcp")

            # Wait until uvicorn finishes startup (usually < 10ms)
            for _ in range(100):
                if server.started:
                    break
                if task.done():
                    sock.close()
                    exc = task.exception()
                    raise RuntimeError(f"macOS MCP server failed to start: {exc}") from exc
                await asyncio.sleep(0.01)

            if not server.started:
                server.should_exit = True
                task.cancel()
                sock.close()
                raise RuntimeError("macOS MCP server startup timed out")

            self._socket = sock
            self._server = server
            self._serve_task = task
            self._port = port
            logger.info("Local macOS MCP server listening on http://127.0.0.1:%d/mcp", port)
            return port

    async def register(self, context: Any) -> tuple[str, dict[str, Any]]:
        port = await self.ensure_started()
        token = secrets.token_urlsafe(32)
        self._bindings[token] = context
        entry = {
            "type": "http",
            "name": MACOS_MCP_SERVER_NAME,
            "url": f"http://127.0.0.1:{port}/mcp",
            "headers": [{"name": "Authorization", "value": f"Bearer {token}"}],
        }
        return token, entry

    def unregister(self, token: str) -> None:
        self._bindings.pop(token, None)
        stale_sids = [sid for sid, tok in self._sessions.items() if tok == token]
        for sid in stale_sids:
            self._sessions.pop(sid, None)

    async def close(self) -> None:
        async with self._lock:
            self._bindings.clear()
            self._sessions.clear()
            if self._server is not None:
                self._server.should_exit = True
            if self._serve_task is not None and not self._serve_task.done():
                try:
                    await asyncio.wait_for(self._serve_task, timeout=2.0)
                except Exception:
                    self._serve_task.cancel()
            if self._socket is not None:
                try:
                    self._socket.close()
                except OSError:
                    pass
            self._server = None
            self._serve_task = None
            self._socket = None
            self._port = None


_SERVERS: weakref.WeakKeyDictionary[asyncio.AbstractEventLoop, LocalMacOSMCPServer] = weakref.WeakKeyDictionary()


def get_local_macos_mcp_server() -> LocalMacOSMCPServer:
    """Return the lazy loopback MCP server bound to the current event loop."""
    loop = asyncio.get_running_loop()
    server = _SERVERS.get(loop)
    if server is None:
        server = LocalMacOSMCPServer()
        _SERVERS[loop] = server
    return server


@contextlib.asynccontextmanager
async def bind_macos_mcp_for_turn(context: Any) -> AsyncIterator[list[dict[str, Any]]]:
    """Attach CrabAgent's macOS desktop tools to one ACP turn when the desktop bridge is running."""
    if not is_macos_bridge_available():
        yield []
        return

    server = get_local_macos_mcp_server()
    token: str | None = None
    try:
        token, entry = await server.register(context)
    except Exception:
        logger.warning("Failed to start local macOS MCP server; continuing ACP turn without it", exc_info=True)
        yield []
        return

    try:
        yield [entry]
    finally:
        if token is not None:
            server.unregister(token)
