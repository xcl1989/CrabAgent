# Shared contracts

Data here is consumed by **both** the desktop Python runtime and the iOS
Swift runtime. A fixture is a contract: changing it is a cross-platform
change and must be run against both test suites.

| Directory | Consumer (Python) | Consumer (Swift) | What it pins |
| --- | --- | --- | --- |
| `stream/tool_calls.json` | `tests/test_tool_call_stream.py` → `core/agent/tool_call_stream.py` | `ProviderKitTests/ToolCallAssemblerTests.swift` | Streamed tool-call fragments assemble to identical `(id, name, arguments)` or an `ambiguous` verdict on both platforms |
| `provider/catalog.json` | `core/provider_store.py` (reference, not yet switched) | `ProviderKit/Catalog.swift` | Provider types, variants, auth and billing channels. Desktop is still the source of truth until the iOS adapter is validated; keep entries aligned by hand for now |

Rules:
- Fixtures are synthetic. No keys, tokens, real user content or endpoints that require auth.
- `finish_reason`/completion semantics are part of the fixture, not the harness.
- Keep the format minimal; add a new file rather than overloading one.
- No CI runs the Python side (removed 2026-12-04 — the jobs never went green and
  only repeated local checks). Before committing a change to `PROVIDER_CATALOG`,
  run `python scripts/export_provider_catalog.py` and commit the result;
  `--check` verifies it is current.
