# Data Analytics iOS Probe

Proves that the existing `data-analytics` skill runs its own scripts inside an
iOS process with an embedded CPython, without a Mac or a remote execution
server. This experiment does not change or build the main CrabAgent app.

## What was verified (2026-12-07)

| Check | Simulator (iOS 27.2) | Physical iPhone (iOS 27.0.1) |
|---|---|---|
| Embedded CPython 3.13.18 runs original `calculator.py` | PASS | PASS |
| OpenSSL runtime initializes (3.5.9) | PASS | PASS |
| `mcp` + `requests` import, both CLI `--help` entry points | PASS | not run |
| Live read-only query: `information_get.py` lists models | PASS (10 models) | not run |
| Live read-only query: `execute_dsl_query.py` monthly aggregate | PASS | not run |
| Live `calculator.py` month-over-month growth | PASS | not run |

The live run used the unmodified skill scripts against the "和创科技" tenant
and returned the same rows as the same scripts on macOS. Device testing was
limited to the calculator and TLS checks.

## Dependencies

`pydantic-core` has no iOS wheels on PyPI. It was cross-compiled from the
`2.27.2` sdist with `maturin` against the BeeWare slice, and unpacked into
`app_packages` together with 21 pure-Python wheels. `mcp` is pinned to `1.9.4`
with `pydantic==2.10.6`; newer `mcp` releases reject this server's tool schema
(`required` is an array, not an object), so do not upgrade it for this skill.

## Reproduce

1. Download and extract `Python-3.13-iOS-support.b18.tar.gz` from the BeeWare
   `Python-Apple-support` release `3.13-b18`.
2. Set `PYTHON_IOS_SUPPORT` to the extracted directory. Optionally set
   `DATA_ANALYTICS_SKILL` to a different local skill directory.
3. Run `./run.sh 'platform=iOS Simulator,id=<SIMULATOR_UDID>'`. The script
   prints a temporary directory containing `probe.xcresult`.
4. Optional: set `APP_PACKAGES` to a directory of dependencies unpacked for the
   destination. This adds the `mcp`/`requests` import checks.
5. Optional: set `API_CONFIG_FILE` to a single-tenant `api_config.json` to run
   the live read-only query. This sends real requests to the business API.

## Safety notes

- `TEST_BUNDLE_ID` must never be the shipping app id (`com.crabagent.ios`).
  `xcodebuild` installs the test host under that id and replaces the real
  CrabAgent on the device. The script rejects it.
- The skill directory's `api_config.json` is never copied by default. Only an
  explicit `API_CONFIG_FILE` is staged, and it is embedded in the built bundle,
  so delete the work directory after a live run.
- `runpy` runs Python with the host app's permissions and mutates process-wide
  state. The test runner is not an isolation boundary for arbitrary skills; the
  probe executes only the known skill's selected entry points.
