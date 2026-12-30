# 🦀 CrabAgent

**A local-first AI work assistant for conversations, files, browsers, meetings, and the desktop.**

English | [中文](README.zh-CN.md) · [Changelog](CHANGELOG.md) · [Python 3.12+](https://www.python.org/downloads/) · [License](LICENSE)

CrabAgent brings AI chat, autonomous task execution, personal apps, and a live workspace together. Ask an agent to research a topic, edit code or Office documents, run a meeting recap, navigate a browser, or operate an authorized native macOS app. Use **Chat Mode** for discussion and **Work Mode** to inspect documents, code, meeting notes, and prototypes side by side.

## Highlights

- **Chat & live workspace**: warm-neutral dual-theme UI (with a Classic Warm preset), `⌘K` / `Ctrl+K` Command Palette, branch-aware conversation timeline, collapsible turn-activity digests, sticky Pending Action Dock for approvals and questions, per-turn token stats with immutable Molt diffs, interactive drag-and-drop Calendar, and unified provider quota/balance cards. Responses render streaming zoomable Mermaid diagrams, 9 chart types, sparkline KPI cards, searchable/sortable data tables (with CSV/TSV export), timelines, collapsible diffs, KaTeX math formulas, audio/narration, and inline workspace media previews.
- **Agent team, goals & memory**: built-in researcher, analyst, coder, writer, and planner roles supporting sync/parallel/pipeline/background delegation (including restricted workspace `read` or SSRF-guarded public web research), Goal Mode with criterion-by-criterion verification, and relevance-only hybrid (keyword + semantic) project memory.
- **Workbench & personal apps**: build and run multi-page personal apps combining live metrics, trends, goals, local records, and approval-gated record actions (tasks, calendar events, report drafts, and push notifications), editable via studio or chat with configuration history.
- **Real-time meeting assistant**: macOS dual-channel capture (microphone + system audio with echo suppression), live transcription (Apple dictation or local Qwen3-ASR), five structured minute templates, AI meeting Copilot, audio retention, and Markdown export.
- **Files, Office & audio**: persistent workspace file tree with Git marks, favorites, drag-and-drop chat referencing, Word/Excel/PowerPoint editing & preview, snapshot rollback, plus Edge TTS narration (`narration_generate`) and OpenAI Sound generation (`audio_generate`).
- **CrabClaw (Browser, macOS control & voice)**: shared-login collaboration browser (`computer_act`), opt-in macOS desktop automation (`macos_observe`, `macos_act`, OCR-snapped `macos_annotate`), and Push-to-Talk voice control with floating HUD and instant physical mouse / double-Esc takeover.
- **External agents (ACP)**: select Antigravity (Gemini) directly in the chat header or delegate to it via unmodified `agy acp` — no OAuth token touches CrabAgent — with streaming replies, normal approval cards, quota display, and inline generated images.
- **iOS companion (`ios/`)**: standalone iPhone assistant with a **Today** screen, on-device agent execution & `SKILL.md` Python skills, Share Extension with OCR/scanning, multi-desktop switcher over LAN/Tailscale, unified Live Activity, and desktop quota/usage views.

## Two Work Modes

| | Chat Mode | Work Mode |
|---|---|---|
| Best for | Questions, discussion, search, and planning | Creating or changing files while inspecting results |
| Layout | Session list, conversation, and timeline rail | AI sidebar with document, code, meeting, browser, or prototype canvas |
| Typical actions | Switch models, delegate to agents, track goals | Preview Office/media files, edit Markdown/code, record meetings |

## Quick Start

Requires Python 3.12 or later.

```bash
pip install crabagent
crabagent init

crabagent                            # interactive TUI
crabagent --serve                    # Web UI: http://localhost:5210
crabagent "organize this directory"  # single CLI request
```

Configure a model provider when prompted, or manage API keys, ChatGPT subscription login, MCP servers, and integrations in **Settings**. For Gemini models, use a Google AI Studio API key (or Antigravity via ACP). Optional browser automation:

```bash
pip install 'crabagent[browser]'
playwright install chromium
```

Upgrade an existing installation with `python -m pip install -U crabagent` and restart the service (existing databases migrate automatically; packaged desktop apps must be rebuilt or reinstalled separately). See [CHANGELOG.md](CHANGELOG.md) for release notes and upgrade details.

## Key Capabilities

### Workbench & Personal Apps

- **Run directly**: Workbench opens a pinned dashboard or your most recent personal app; enter Studio only to edit layout, tables, or actions.
- **Metrics to controlled actions**: combine live metrics, goals, and local records across pages, then trigger record-level **tasks, calendar events, report drafts, or push notifications** through a preview → confirm/reject flow with durable receipts and revocation.
- **Chat-assisted editing**: propose schema, layout, or action changes in chat with preview, confirmation, and configuration history rollback (without rolling back business records).

### Real-Time Meeting Assistant

Open the Meeting panel in Work Mode to capture microphone and system audio on macOS (with loudspeaker echo suppression and local Qwen3-ASR / Apple dictation), follow live transcripts, ask the meeting Copilot mid-call, generate structured minutes from built-in templates, export Markdown, and save follow-ups to memory.

### Agent Team, Goals & Memory

- **Delegation & background tasks**: delegate synchronously, in parallel, via pipelines, or asynchronously in the background. Background sub-agents disable tools by default and only allow explicit opt-in to restricted workspace `read` **or** public-web research (`web_search` / SSRF-guarded `web_scrape`, mutually exclusive with `read`), monitored from the unified Agent Run Board.
- **Goal Mode**: start via the target button or `/goal <objective>` with acceptance criteria, checkpoints, and bounded Auto Continue that audits criterion-by-criterion evidence before declaring completion.
- **Project memory**: all memories are recalled strictly by relevance (whole-word segmentation + corpus-frequency filtering + embedding RRF fusion) with session deduplication; always-on conventions belong in the workspace `AGENTS.md`. Use **Memory** to preview fresh-turn recall, pause entries, and inspect embedding health.
- **Project collaboration**: advisory editing intentions and optimistic version checks coordinate parallel sessions of the same user (cooperative coordination, not an OS file lock).

### CrabClaw: Browser, Desktop Control & Voice

- **Collaboration browser**: shares login state in an embedded browser with multi-step `computer_act` macros; logins, CAPTCHA, and MFA remain human-only.
- **macOS control**: opt-in per-app automation requiring Accessibility and Screen Recording permissions, offering Set-of-Mark `macos_observe`, frame-settling `macos_act`, Vision OCR `macos_annotate`, and live HUD progress. Moving the physical mouse, clicking, or double-pressing Esc immediately pauses automation.
- **Voice assistant (macOS)**: hold **right Option** to speak and release to submit, with live Apple captions and optional local Qwen3-ASR finalization (0.6B / 1.7B on Apple Silicon macOS 26+, automatic Apple fallback). Supports app-scoped session routing (`新任务` / `接着刚才的` / `接着当前对话`) and ready ACP agents.

### Accounts, Multi-Device Link & Remote Access

- **Accounts & invitations**: public sign-up is closed by default. Change the initial administrator password (`crabagent --set-admin-password` or **Settings → Account Security**) and generate single-use 24-hour invitation codes for trusted members. Members see password and theme settings only; note that invitations do not provide multi-tenant host isolation.
- **Remote access & notifications**: the Web server listens on `0.0.0.0:5210` by default — reach it over a private network such as Tailscale rather than exposing it to the public internet. Configure Bark / ntfy task push, WeChat, email, MCP servers, or custom `.crabagent/tools/` in Settings.
- **Link devices & supervised updates (experimental)**: pair trusted Tailscale IPv4 nodes in **Settings → 设备互联** using short-lived single-use invitations with separate scopes for status, task delegation, approvals, and updates. For pip-based Web servers, `crabagent --serve --link-updates` enables an opt-in supervised wheel updater verified via terminal approval code and SQLite snapshot (keep independent backups).

## Desktop & iOS Apps

- **Desktop (macOS / Windows)**: run `crabagent --build-desktop` after pip install, or `make desktop` (macOS) / `scripts/build-desktop.ps1` (Windows) from source. Includes an optional tray-controlled status pet.
- **iOS (`ios/`)**: standalone Swift/xcodegen iPhone app with on-device agent execution, Today view (calendar, reminders, todos), Share Extension (OCR & scanning), on-device Python `SKILL.md` runtime (`ios/scripts/prepare_python.sh`), bidirectional memory sync, multi-desktop switching (Tailscale / LAN), unified Live Activity, and Mac provider quota/balance stats. Build with `swift test` in `ios/Packages/CrabAgentCore` or `scripts/build_ios_archive.sh`.

## Configuration & Commands

Environment variables use the `CRAB_` prefix (via environment or `.env`):

| Setting | Default | Purpose |
|---|---|---|
| `CRAB_SERVE_HOST` / `CRAB_SERVE_PORT` | `0.0.0.0` / `5210` | Web server listening address and port |
| `CRAB_DB_URL` | SQLite URL for `~/.crabagent/crabagent.db` | Database connection |
| `CRAB_MAX_ITERATIONS` / `CRAB_MAX_TOKENS` | `200` / `16384` | Agent iteration and response token limits |
| `CRAB_WEB_PROXY` | empty | Proxy for web search and scraping |

Use `/help` in the TUI for interactive commands (`/model`, `/sessions`, `/new`, `/agents`, `/memory`, `/skills`, `/molt`, `/todo`, `/goal`).

## Development

```bash
make install                  # build frontend and install in editable mode
ruff check src/ tests/
pytest tests/
cd frontend && npm run build  # build frontend only
```

Key directories: `src/crabagent/core/` (agent & services), `src/crabagent/serve/` (FastAPI backend), `frontend/` (React Web UI), `src/crabagent/electron/` (desktop shell), and `ios/` (iOS companion).

## License

Non-commercial use is covered by AGPL-3.0; commercial use requires a separate license. See [LICENSE](LICENSE) for full terms.
