"""Offline ACP handshake probe: launch `agy acp`, send initialize, print the response.

Purely local: only talks stdio to the child process, never contacts Google.
Run: python3 scripts/acp_handshake_check.py
"""

import asyncio
import json
import os
import shutil
import sys


async def main() -> int:
    agy = shutil.which("agy") or "/opt/homebrew/bin/agy"
    proc = await asyncio.create_subprocess_exec(
        agy,
        "acp",
        "--stdio",
        stdin=asyncio.subprocess.PIPE,
        stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.PIPE,
        cwd=os.path.expanduser("~"),
    )

    init = {
        "jsonrpc": "2.0",
        "id": 1,
        "method": "initialize",
        "params": {
            "protocolVersion": 1,
            "clientCapabilities": {
                "fs": {"readTextFile": False, "writeTextFile": False},
                "terminal": False,
            },
            "clientInfo": {"name": "crabagent-probe", "version": "0.0.1"},
        },
    }
    proc.stdin.write((json.dumps(init) + "\n").encode())
    await proc.stdin.drain()

    deadline = asyncio.get_event_loop().time() + 20
    while asyncio.get_event_loop().time() < deadline:
        line = await asyncio.wait_for(
            proc.stdout.readline(), timeout=max(0.1, deadline - asyncio.get_event_loop().time())
        )
        if not line:
            break
        text = line.decode(errors="replace").rstrip()
        if not text:
            continue
        try:
            msg = json.loads(text)
        except json.JSONDecodeError:
            print(f"[stdout non-json] {text[:300]}")
            continue
        if msg.get("id") == 1:
            print("=== initialize response ===")
            print(json.dumps(msg, indent=2, ensure_ascii=False))
            break
        print(f"[other] {json.dumps(msg, ensure_ascii=False)[:300]}")

    proc.stdin.close()
    try:
        proc.terminate()
    except ProcessLookupError:
        pass
    try:
        err = await asyncio.wait_for(proc.stderr.read(), timeout=3)
        if err:
            print("=== stderr (tail) ===")
            print(err.decode(errors="replace")[-2000:])
    except TimeoutError:
        proc.kill()
    return 0


if __name__ == "__main__":
    sys.exit(asyncio.run(main()))
