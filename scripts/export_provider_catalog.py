#!/usr/bin/env python3
"""Export ``contracts/provider/catalog.json`` from the desktop catalog.

Desktop ``core/provider_store.py::PROVIDER_CATALOG`` is the source of truth
for provider *structure* (type, display name, base URL, variants, auth).
iOS adds two policy fields that desktop does not know about:

* ``billing`` — ``usage`` or ``subscription``. Derived from the catalog's
  ``auth_type`` (oauth → subscription) with explicit overrides below.
* ``ios_status`` — the iOS admission gate from ``docs/ios-mobile/ios-roadmap.md`` §4.1.
  This is a *human* decision per provider, not something that can be
  inferred, so it lives in ``IOS_STATUS`` here and must be edited by hand
  when a provider's gate changes.

Run after editing ``PROVIDER_CATALOG``::

    python3 scripts/export_provider_catalog.py            # rewrite file
    python3 scripts/export_provider_catalog.py --check    # exit 1 if stale

``--check`` is what CI runs so the contract never silently drifts.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "src"))

from crabagent.core.provider_store import PROVIDER_CATALOG  # noqa: E402

OUTPUT = ROOT / "contracts" / "provider" / "catalog.json"

# iOS admission policy (roadmap §4.1). Keep this table authoritative; the
# exporter never guesses a status.
#
#   supported       — shipped and verified on a real device
#   gateway_required— usable only through a user-run trusted gateway
#   not_verified    — hidden from the iOS picker until its gate passes
#   retired         — withdrawn (never offered again)
IOS_STATUS: dict[str, str] = {
    "chatgpt": "not_verified",       # needs official SIWC callback + commercial agreement
    "opencode-go": "supported",
    "openai": "gateway_required",    # user must run their own trusted gateway
    "anthropic": "supported",        # AnthropicAdapter (/v1/messages) added in Phase 1.5
    "zhipu": "supported",            # standard endpoint only; Coding Plan variant stays closed
    "deepseek": "supported",
    "minimax": "supported",
    "volcengine": "supported",
    "bailian": "supported",
    "kimi": "supported",             # Moonshot open platform; Kimi Code Plan stays in CLOSED_VARIANTS
    "stepfun": "not_verified",
}

PROTOCOL: dict[str, str] = {
    "anthropic": "anthropic_messages",
}

PRESET_MODELS: dict[str, list[str]] = {
    "deepseek": ["deepseek-chat", "deepseek-reasoner"],
    "zhipu": ["glm-5.4", "glm-5.3", "glm-4.5-flash"],
    "opencode-go": ["deepseek-v4.1-flash", "kimi-k2.5", "glm-5"],
    "anthropic": ["claude-sonnet-4-5", "claude-opus-4-1", "claude-haiku-4-5"],
    "openai": ["gpt-5.4", "gpt-5.4-mini", "o4-mini"],
    "bailian": ["qwen-max", "qwen-plus", "qwen-vl-max"],
    "kimi": ["kimi-k2.6", "kimi-k2.5", "moonshot-v1-auto"],
    "volcengine": ["doubao-1-5-pro-32k", "deepseek-r1"],
    "minimax": ["MiniMax-M1", "MiniMax-Text-01"],
    "stepfun": ["step-5-preview", "step-3.7-flash"],
}

SUPPORTS_VISION: dict[str, bool] = {
    "deepseek": False,
}

SUPPORTS_REASONING_EFFORT: dict[str, bool] = {
    "openai": True,
    "anthropic": True,
    "zhipu": True,
}

# Billing channel overrides. Default: oauth → subscription, api_key → usage.
BILLING: dict[str, str] = {
    "chatgpt": "subscription",
    "opencode-go": "subscription",
    "zhipu": "usage",
    "kimi": "usage",
}

# Variants that must NOT be offered on iOS even when the parent provider
# is supported (subscription plans that require vendor approval).
CLOSED_VARIANTS: dict[str, set[str]] = {
    "zhipu": {"coding"},
    "kimi": {"coding"},
}


def build() -> dict:
    providers = []
    for ptype, entry in sorted(PROVIDER_CATALOG.items()):
        if IOS_STATUS.get(ptype) == "retired":
            continue
        if ptype not in IOS_STATUS:
            raise SystemExit(
                f"{ptype} has no ios_status in scripts/export_provider_catalog.py. "
                "Add an explicit entry (see docs/ios-mobile/ios-roadmap.md §4.1) and re-run."
            )
        variants = [
            {
                "id": v["id"],
                "display_name": v["display_name"],
                "base_url": v["base_url"],
            }
            for v in entry.get("variants", [])
            if v["id"] not in CLOSED_VARIANTS.get(ptype, set())
        ]
        providers.append(
            {
                "type": ptype,
                "display_name": entry["display_name"],
                "base_url": entry.get("base_url", ""),
                "variants": variants,
                "auth_type": entry.get("auth_type", "api_key"),
                "billing": BILLING.get(
                    ptype, "subscription" if entry.get("auth_type") == "oauth" else "usage"
                ),
                "ios_status": IOS_STATUS[ptype],
                "protocol": PROTOCOL.get(ptype, "openai_chat"),
                "preset_models": PRESET_MODELS.get(ptype, []),
                "supports_vision": SUPPORTS_VISION.get(ptype, True),
                "supports_reasoning_effort": SUPPORTS_REASONING_EFFORT.get(ptype, False),
            }
        )
    return {"version": 1, "providers": providers}


def render(doc: dict) -> str:
    return json.dumps(doc, ensure_ascii=False, indent=2) + "\n"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--check", action="store_true", help="fail if the file is out of date")
    args = parser.parse_args()

    doc = build()
    text = render(doc)
    current = OUTPUT.read_text(encoding="utf-8") if OUTPUT.exists() else ""

    if args.check:
        if current != text:
            print(f"stale: {OUTPUT.relative_to(ROOT)} differs from PROVIDER_CATALOG + policy")
            print("run: python3 scripts/export_provider_catalog.py")
            return 1
        print("up to date")
        return 0

    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT.write_text(text, encoding="utf-8")
    print(f"wrote {OUTPUT.relative_to(ROOT)} ({len(doc['providers'])} providers)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
