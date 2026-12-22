"""Antigravity ACP integration (Agent Client Protocol over stdio).

Compliance note (Antigravity ToS, updated 2026-11-30, Clause 6): the only sanctioned
way for a third-party harness to use a consumer Antigravity subscription is to launch
the **unmodified** official ``agy acp`` server as a subprocess and talk ACP to it. We
never touch OAuth tokens, never call Google endpoints directly and never drive
``agy -p`` headless from inside the agent. See docs/integrations/antigravity-acp-integration.md.
"""
