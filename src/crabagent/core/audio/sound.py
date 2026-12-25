"""OpenAI Sound hosted connector. Never expose RPC bodies or signed resource URLs."""

from __future__ import annotations

import asyncio
import io
import json
import wave
from urllib.request import getproxies, proxy_bypass
from uuid import uuid4

import httpx

_ENDPOINT = "https://chatgpt.com/backend-api/ps/mcp"
_MAX_WAV = 16 * 1024 * 1024
_lock = asyncio.Lock()


class SoundError(Exception):
    """A fixed, model-safe error code, never a server-provided message."""


async def _read(response: httpx.Response, limit: int) -> bytes:
    data = bytearray()
    async for chunk in response.aiter_bytes(chunk_size=65536):
        if len(data) + len(chunk) > limit:
            raise SoundError("response_too_large")
        data.extend(chunk)
    return bytes(data)


def _result(body: bytes, content_type: str, request_id: str) -> dict:
    text = body.decode("utf-8-sig").replace("\r\n", "\n")
    if "text/event-stream" in content_type.lower():
        events = [
            "\n".join(line[5:].lstrip() for line in block.splitlines() if line.startswith("data:"))
            for block in text.split("\n\n")
        ]
    else:
        events = [text]
    replies = []
    for event in events:
        if not event.strip() or event.strip() == "[DONE]":
            continue
        msg = json.loads(event)
        if isinstance(msg, dict) and msg.get("id") == request_id:
            replies.append(msg)
    if len(replies) != 1:
        raise SoundError("unknown")
    reply = replies[0]
    result = reply.get("result")
    if reply.get("error") or (isinstance(result, dict) and result.get("isError")):
        raise SoundError("sound_rejected")
    if not isinstance(result, dict) or not isinstance(result.get("content"), list):
        raise SoundError("unknown")
    clips = [
        item
        for item in result["content"]
        if isinstance(item, dict)
        and item.get("type") == "resource_link"
        and ("wav" in str(item.get("mimeType")).lower() or str(item.get("name")).lower().endswith(".wav"))
    ]
    if len(clips) != 1:
        raise SoundError("unexpected_resources")
    return clips[0]


async def _transport(host: str) -> httpx.AsyncHTTPTransport:
    from crabagent.core.proxy import resolve_category_proxy

    proxy = await resolve_category_proxy("audio")
    if not proxy and not proxy_bypass(host):
        proxies = getproxies()
        proxy = proxies.get("https") or proxies.get("all")
    return httpx.AsyncHTTPTransport(proxy=proxy or None)


async def _submit(caption: str, seconds: int) -> dict:
    from crabagent import __version__
    from crabagent.serve.api.chatgpt_auth import get_codex_request_headers

    try:
        auth = await get_codex_request_headers()
    except Exception:
        raise SoundError("login_required") from None
    headers = {k: v for k, v in auth.items() if k.lower() in {"authorization", "chatgpt-account-id"}}
    headers.update({"User-Agent": f"CrabAgent/{__version__}", "Accept": "application/json, text/event-stream"})
    request_id = uuid4().hex
    payload = {
        "jsonrpc": "2.0",
        "id": request_id,
        "method": "tools/call",
        "params": {
            "name": "sound.generate_audio",
            "arguments": {"caption": {"description": caption}, "seconds": seconds},
        },
    }
    async with httpx.AsyncClient(
        timeout=185, follow_redirects=False, transport=await _transport("chatgpt.com")
    ) as client:
        async with client.stream("POST", _ENDPOINT, headers=headers, json=payload) as response:
            if response.status_code != 200:
                raise SoundError(
                    {401: "login_required", 403: "access_denied", 429: "rate_limited"}.get(
                        response.status_code, "unknown"
                    )
                )
            return _result(await _read(response, 2 * 1024 * 1024), response.headers.get("content-type", ""), request_id)


async def _download(item: dict) -> bytes:
    meta = item.get("_meta")
    raw = meta.get("openai/downloadUrl") if isinstance(meta, dict) else None
    if not isinstance(raw, str):
        raise SoundError("missing_resource")
    url = httpx.URL(raw)
    if (
        url.scheme != "https"
        or url.port not in (None, 443)
        or url.userinfo
        or url.fragment
        or not (
            url.host == "chatgpt.com"
            or url.host.endswith((".openai.com", ".oaiusercontent.com", ".blob.core.windows.net", ".chatgpt.com"))
        )
    ):
        raise SoundError("untrusted_resource")
    size = item.get("size")
    if size is not None and (type(size) is not int or not 44 <= size <= _MAX_WAV):
        raise SoundError("invalid_size")
    # Use a separate transport: no login headers, cookies, redirects or httpx INFO logging of signed URLs.
    async with await _transport(url.host) as transport:
        request = httpx.Request("GET", url, headers={"Accept-Encoding": "identity"})
        response = await transport.handle_async_request(request)
        try:
            if response.status_code != 200:
                raise SoundError("download_failed")
            data = await _read(response, _MAX_WAV)
        finally:
            await response.aclose()
    if size is not None and len(data) != size:
        raise SoundError("invalid_size")
    return data


def inspect_wav(data: bytes) -> dict:
    try:
        with wave.open(io.BytesIO(data)) as wav:
            channels, width, rate, frames, _, _ = wav.getparams()
            if not (1 <= channels <= 8 and 1 <= width <= 4 and 8000 <= rate <= 192000 and 0 < frames <= rate * 31):
                raise SoundError("invalid_wav")
            pcm = wav.readframes(frames)
            if len(pcm) != frames * channels * width:
                raise SoundError("invalid_wav")
    except (EOFError, wave.Error, ValueError):
        raise SoundError("invalid_wav") from None
    return {
        "seconds": round(frames / rate, 4),
        "sample_rate": rate,
        "channels": channels,
        "bits": width * 8,
        "bytes": len(data),
        "silent": pcm.count(128 if width == 1 else 0) == len(pcm),
    }


async def generate(caption: str, seconds: int) -> tuple[bytes, dict]:
    # One account, one submission at a time. No automatic regeneration on ambiguous outcomes.
    async with _lock:
        stage = "unknown"
        try:
            async with asyncio.timeout(200):
                item = await _submit(caption, seconds)
            stage = "download_failed"
            async with asyncio.timeout(60):
                data = await _download(item)
            stage = "invalid_wav"
            return data, inspect_wav(data)
        except SoundError:
            raise
        except Exception:
            raise SoundError(stage) from None
