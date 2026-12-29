"""On-demand, user-scoped sources. Planning never performs I/O against proposed targets."""

import asyncio
import ipaddress
import json
import os
import re
import socket
import tempfile
from pathlib import Path
from typing import Literal
from uuid import uuid4

import httpx
from fastapi import HTTPException
from pydantic import BaseModel, ConfigDict, Field, model_validator

from crabagent.serve.services import workbench_external as ext

RECIPES = {
    "disk": """set -eo pipefail
/bin/df -Pk / | /usr/bin/awk 'NR==2 {
printf "[{\\"mount\\":\\"/\\",\\"totalKiB\\":%s,\\"usedKiB\\":%s,\\"freeKiB\\":%s,\\"usedPercent\\":%d}]",
$2,$3,$4,$5}' """,
    "load": """set -eo pipefail
/usr/bin/uptime | /usr/bin/awk '{gsub(/,/,"");
printf "[{\\"minute1\\":%.2f,\\"minute5\\":%.2f,\\"minute15\\":%.2f}]",
$(NF-2),$(NF-1),$NF}' """,
}


class Proposal(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True, str_strip_whitespace=True)
    type: Literal["api", "bash"]
    label: str = Field(min_length=1, max_length=80)
    url: str = Field(default="", max_length=2048)
    path: list[str] = Field(default_factory=list, max_length=6)
    recipe: Literal["disk", "load"] | None = None

    @model_validator(mode="after")
    def check(self):
        if self.type == "bash":
            if not self.recipe or self.url or self.path:
                raise ValueError("选择只读本机采集器")
            return self
        if self.recipe or any(not k or len(k) > 80 for k in self.path):
            raise ValueError("无效接口配置")
        if not self.url:
            return self
        try:
            u = httpx.URL(self.url)
        except httpx.InvalidURL as exc:
            raise ValueError("接口地址无效") from exc
        if (
            u.scheme != "https"
            or not u.host
            or u.port not in (None, 443)
            or u.userinfo
            or u.fragment
            or "\\" in self.url
            or "%" in u.host
            or any(re.search("token|secret|password|key|auth|sign", k, re.I) for k in u.params)
        ):
            raise ValueError("仅支持不含密钥的公开 HTTPS GET 接口")
        return self


class Managed(ext.Source):
    proposal: Proposal

    @property
    def type(self):
        return self.proposal.type


def directory(uid):
    return Path.home() / ".crabagent" / "workbench-managed" / str(int(uid))


def managed(uid):
    result = {}
    for path in directory(uid).glob("*.json"):
        try:
            if path.is_symlink():
                continue
            src = Managed.model_validate_json(path.read_bytes())
            if src.users == [uid] and src.id == path.stem:
                result["managed:" + src.id] = src
        except (OSError, ValueError):
            continue
    return result


def remove(uid, key):
    if key not in managed(uid):
        raise HTTPException(404, "数据源不存在")
    (directory(uid) / (key.split(":")[1] + ".json")).unlink(missing_ok=True)


def persist(uid, proposal, cols):
    root = directory(uid)
    root.mkdir(parents=True, mode=0o700, exist_ok=True)
    src = Managed(
        id="s" + uuid4().hex, users=[uid], label=proposal.label, columns=cols, proposal=proposal, readOnly=True
    )
    with tempfile.NamedTemporaryFile(dir=root, delete=False) as f:
        f.write(src.model_dump_json().encode())
    os.replace(f.name, root / (src.id + ".json"))
    return "managed:" + src.id


async def public_json(url):
    u = httpx.URL(url)
    answers = await asyncio.get_running_loop().getaddrinfo(u.host, 443, type=socket.SOCK_STREAM)
    ips = [ipaddress.ip_address(r[4][0]) for r in answers]
    if not ips or any(
        not ip.is_global or ip.is_multicast or ip.is_reserved or getattr(ip, "ipv4_mapped", None) for ip in ips
    ):
        raise ValueError("非公网地址")
    # Pin the vetted address and keep TLS certificate verification against the original name.
    host = u.raw_host.decode("ascii")
    headers = {"Host": u.netloc.decode("ascii"), "Accept": "application/json", "Accept-Encoding": "identity"}
    async with httpx.AsyncClient(trust_env=False, follow_redirects=False, timeout=10) as client:
        async with client.stream(
            "GET", u.copy_with(host=str(ips[0])), headers=headers, extensions={"sni_hostname": host}
        ) as r:
            if r.status_code != 200 or r.headers.get("content-encoding", "identity") != "identity":
                raise ValueError("接口响应异常")
            buf = bytearray()
            async for part in r.aiter_bytes(65536):
                if len(buf) + len(part) > ext.LIMIT:
                    raise ValueError("接口响应过大")
                buf.extend(part)
            return json.loads(buf)


async def read(proposal):
    try:
        async with asyncio.timeout(12):
            if proposal.type == "bash":
                raw = await ext.run_script(RECIPES[proposal.recipe].encode(), [])
                rows = json.loads(raw)
            else:
                if not proposal.url:
                    raise ValueError()
                rows = await public_json(proposal.url)
                for k in proposal.path:
                    rows = rows[k]
            if isinstance(rows, dict):
                rows = [rows]
            if not isinstance(rows, list) or len(rows) > 5000 or not all(isinstance(r, dict) for r in rows):
                raise ValueError()
            return rows
    except Exception:
        raise ValueError("取数失败，请核对公网 HTTPS 地址、返回路径或本机工具") from None
