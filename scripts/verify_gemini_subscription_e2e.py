"""End-to-end check for the Gemini subscription provider against a running server.

Verifies that an *un-logged-in* Gemini provider surfaces a clear, actionable
error through the normal prompt path (instead of a litellm stack trace), and
that the provider panel API contract is intact. Run against a throwaway DB:

    CRAB_DB_URL="sqlite+aiosqlite:///./_gemini_test.db" crabagent --serve --port 5299 &
    python3 scripts/verify_gemini_subscription_e2e.py http://127.0.0.1:5299
"""

from __future__ import annotations

import asyncio
import json
import sys

import httpx

BASE = sys.argv[1].rstrip("/") if len(sys.argv) > 1 else "http://127.0.0.1:5299"


async def main() -> int:
    async with httpx.AsyncClient(base_url=BASE, timeout=30) as c:
        tok = (await c.post("/api/auth/login", json={"username": "admin", "password": "xcl1989"})).json()[
            "access_token"
        ]
        c.headers["Authorization"] = f"Bearer {tok}"

        # Provider must exist and be default so the prompt path picks it.
        providers = (await c.get("/api/providers")).json()
        if not any(p["type"] == "gemini-subscription" for p in providers):
            r = await c.post("/api/providers", json={"name": "gemini-pro", "type": "gemini-subscription"})
            assert r.status_code == 201, r.text
        name = next(p["name"] for p in (await c.get("/api/providers")).json() if p["type"] == "gemini-subscription")
        r = await c.patch(f"/api/providers/{name}", json={"is_default": True})
        assert r.status_code == 200 and r.json()["is_default"], r.text
        print(f"[ok] provider {name!r} is default (type gemini-subscription)")

        status = (await c.get("/api/gemini/auth/status")).json()
        assert status["authenticated"] is False, status
        print("[ok] gemini auth status: not logged in")

        # Create the conversation first, then subscribe to events, then prompt.
        created = await c.post("/api/sessions", json={"title": "gemini e2e", "model": "gemini-3.5-flash"})
        assert created.status_code in (200, 201), created.text
        session = created.json()
        sid = session.get("session_id") or session.get("id")
        assert sid, session
        print(f"[ok] session {sid[:8]}… created (model gemini-3.5-flash)")

        events: list[dict] = []
        stop = asyncio.Event()

        async def reader() -> None:
            try:
                async with c.stream("GET", f"/api/events?session_id={sid}&token={tok}") as resp:
                    async for line in resp.aiter_lines():
                        if line.startswith("data:"):
                            try:
                                events.append(json.loads(line[5:]))
                            except json.JSONDecodeError:
                                pass
                        if stop.is_set():
                            break
            except Exception:
                pass

        task = asyncio.create_task(reader())
        await asyncio.sleep(0.5)

        r = await c.post(f"/api/sessions/{sid}/prompt", json={"message": "hello"})
        assert r.status_code == 202, (r.status_code, r.text)
        print("[ok] prompt accepted (202)")

        # Wait for the error event to arrive.
        deadline = asyncio.get_event_loop().time() + 20
        found = None
        while asyncio.get_event_loop().time() < deadline:
            for ev in events:
                blob = json.dumps(ev, ensure_ascii=False)
                if "Gemini subscription not logged in" in blob or "Login with Google" in blob:
                    found = ev
                    break
            if found:
                break
            await asyncio.sleep(0.5)
        stop.set()
        task.cancel()
        try:
            await task
        except (asyncio.CancelledError, Exception):
            pass

        if not found:
            print("[FAIL] no login error surfaced in the event stream. Events seen:")
            for ev in events[:15]:
                print("   ", json.dumps(ev, ensure_ascii=False)[:200])
            return 1
        print("[ok] clear error surfaced via events:", json.dumps(found, ensure_ascii=False)[:220])
        return 0


if __name__ == "__main__":
    raise SystemExit(asyncio.run(main()))
