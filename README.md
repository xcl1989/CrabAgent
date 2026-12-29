# 🦀 CrabAgent

**A local-first AI work assistant for conversations, files, browsers, and the desktop.**

English | [中文](README.zh-CN.md) · [Python 3.12+](https://www.python.org/downloads/) · [License](LICENSE)

CrabAgent brings AI chat, task execution, and a live workspace together. Ask an agent to research a question, edit code or Office documents, navigate a browser, or operate an authorized native macOS app. Use Chat Mode for discussion and Work Mode to inspect documents, code, and prototypes as you work.

## Highlights

- **Chat and workspace**: multiple conversations and workspaces in a warm-neutral dual-theme UI (with a one-click Classic Warm preset), `⌘K` / `Ctrl+K` Command Palette, chronologically grouped sessions, collapsible turn-activity digests, sticky Pending Action Dock for tool approvals and questions, per-turn token breakdown with immutable Managed Changes (Molt) diffs, Markdown, code editing, document preview, and prototypes. Responses can include Mermaid diagrams, charts, and KPI cards. Sessions can be renamed, pinned, archived, or duplicated together with the active branch history.
- **Agent team and project memory**: delegate research, analysis, coding, or writing when useful; run parallel tasks or pipelines, hand off work, and retain project knowledge and preferences across sessions.
- **Goals and tasks**: track objectives, acceptance criteria, and progress alongside tasks, calendars, scheduled jobs, and meeting action items.
- **Files and documents**: full-featured workspace file tree with persistent expansion, Git marks, Favorites/Recent lists, inline create/rename/delete, drag-and-drop move, one-click hover or multi-select chat path referencing, plus creating, editing, and previewing Word, Excel, and PowerPoint documents. Snapshots support rollback.
- **CrabClaw (Browser and macOS control)**: CrabAgent's Computer Use engine — the collaboration browser shares login state with multi-step `computer_act` macros; opt-in macOS control adds fused Set-of-Mark observation, `macos_act` macros with frame-settle detection, Vision OCR screen annotations (`macos_annotate`), Push-to-Talk voice control with floating HUD and mid-task interruption, and instant physical mouse / double-Esc takeover. You handle CAPTCHA, MFA, and other human-only steps.
- **Integrations**: MCP, custom tools, email, WeChat, remote access through Tailscale, and task notifications via Bark or ntfy are available with their respective configuration.
- **External agents over ACP**: pick Antigravity (Gemini) in the chat header, or delegate to it like any team member. Google's official `agy acp` runs unmodified as a child process — no OAuth token touches CrabAgent — streams into the conversation, asks permission through the normal confirmation card, resumes across turns, and shows the account's remaining quota in the model picker. Images it generates render inline.
- **Project collaboration**: editing intentions are advisory; shared files show current intentions and saved changes, while version checks prevent stale saves.
- **iOS companion (`ios/`)**: a standalone iPhone app built around a **Today** screen — calendar, one-tap system reminders, and todos — with on-device agent execution, approval-gated write tools, a personal memory you confirm, rich Markdown chat, notes, a morning briefing, hybrid web search, Spotlight and reusable `SKILL.md` skills (load on demand, create with approval). Calendar data never leaves the device. It pairs with the desktop over your own network (QR code; LAN or Tailscale, whichever answers) and hands work to the Mac when a request needs the computer — the assistant decides, you tap which machine on an inline card. A Share Extension brings text, PDFs, Office files and images in from other apps, with on-device OCR and document scanning.

## Two Work Modes

| | Chat Mode | Work Mode |
|---|---|---|
| Best for | Questions, discussion, search, and planning | Creating or changing files while inspecting results |
| Layout | Session list and conversation | AI sidebar with a document, code, or prototype workspace |
| Typical actions | Switch models, use tools, delegate to agents | Preview Office files, edit Markdown, inspect code and meeting notes |

Switch modes in the interface; opening or creating a file can also bring up the workspace. The conversation remains available throughout.

**For example**, ask an agent to summarize a spreadsheet and create a report, or inspect a codebase, explain changes, and run tests. Check sources and results when working with real business data.

## Quick Start

Requires Python 3.12 or later.

```bash
pip install crabagent
crabagent init

crabagent                         # interactive TUI
crabagent --serve                 # Web UI: http://localhost:5210
crabagent "organize this directory"  # single CLI request
```

Configure a model provider when prompted, or use Settings for ChatGPT subscription login, MCP, and other integrations. For Gemini models, add a provider with a Google AI Studio API key. Optional browser automation dependencies:

```bash
pip install 'crabagent[browser]'
playwright install chromium
```

The Web server listens on `0.0.0.0:5210` by default and may be reachable from other devices. Review authentication, network access, and firewall settings before remote use.

### Workbench and personal apps (0.22.4)

- **Open apps directly**: Workbench honors a pinned dashboard, otherwise opening the most recent personal app when available. Enter the studio only to edit. Start independently or create a copy linked to an existing live dashboard.
- **Follow up on metrics**: Combine live metrics, trends, goals and local records across pages. Select a ranking to filter related local records, not underlying contract data. Expand metric details to inspect how a value was computed.
- **Edit in chat**: Preview layout and field changes, confirm writes and restore past configurations without rolling back records. Live references are revision-bound; review them if the source layout changes.

Upgrade with `python -m pip install -U crabagent==0.22.4` and restart the service. Existing databases do not need rebuilding. Standalone desktop installations require a separate update.

### Conversation navigation, usage analytics and local file links (0.22.3)

- **Revisit a question.** In Chat or Work Mode, hover over a dot on the right to preview a question and click to jump. On narrow screens, tap the timeline icon. The gap below a dot estimates relative output and tool activity, not time or cost. Browse in either direction, then return to your previous position or the latest messages.
- **Investigate token usage.** Check peaks and rankings in Overview, then search by title or ID in session details. Search and sorting cover all sessions in the selected project and period. Expand a session for model totals and call history. The yearly heatmap has its own view.
- **Open local files.** Chat routes supported `file:///` links to the workspace. Line fragments such as `#L48-L77` are stripped when resolving a path; they do not move the editor cursor.

Upgrade the frontend and backend together and restart the service. Keep your existing database. Rebuild or reinstall packaged desktop apps.

### Audio and tool permissions (0.22.2)

- **Narration and subtitles:** Ask “Use Edge TTS with en-US-JennyNeural at −10% speed and include subtitles.” `narration_generate` sends up to 20,000 characters of plain text to Microsoft's online speech service and returns an MP3, an SRT file and duration. Voice, rate, volume and pitch are adjustable. No Edge browser is required. Only submit text you can share with Microsoft.
- **Effects and music:** `audio_generate` uses the signed-in ChatGPT account to request 1–30 seconds of WAV effects, ambience or instrumental music from OpenAI Sound. Availability depends on your account and may consume quota. Check for an existing result before resubmitting an unconfirmed request.
- Outputs live in `.crabagent/assets/audio/` in the workspace. Click audio links in chat to listen. Select a permission count in an agent profile to inspect explicit rules. The editor includes tool defaults and supports filtering by name, category, description or permission.

Upgrade with `python -m pip install -U crabagent`. Rebuild or reinstall the desktop app to update its bundled dependencies; upgrading system Python alone does not change them.

### Accounts and invitations (0.22.1)

Existing accounts can still sign in after upgrading. **Public sign-up is closed.** Change the default administrator password in Settings → Account Security, then generate an invitation code. Share it privately with a trusted member, who can refresh the login page to sign up. Copy the code when it appears: it expires after 24 hours or one successful registration. Only one code is active at a time. Replacing or revoking it invalidates the previous code.

Members see only password and theme settings. Changing your password keeps the current browser signed in and invalidates previous web tokens. Manage paired devices separately. Invitations do not provide tenant isolation: global events and host tools may be shared. Invite only trusted users.

### Link updates (experimental, pip Web server only)

Install a release containing this feature locally first. Use a private network with protected transport, a non-default administrator password and a private random `CRAB_JWT_SECRET` of at least 32 characters. Changing the JWT secret invalidates existing sessions and device tokens. Keep a separate recovery path and use only the default local SQLite database, one instance per user profile.

Run `crabagent --serve --link-updates` in an interactive terminal and keep it open. Save the private approval code shown there until the supervisor exits; do not paste it into chat. Open that node's Web UI as an administrator, then Settings → General → 节点升级. Check PyPI and confirm within two minutes. Paired-device tokens cannot apply updates. The initiating administrator can cancel during preparation. Cancellation waits for preparation to finish and prevents the switch; it cannot stop a switch already in progress. An interrupted operation is marked on the next supervised startup and is never automatically resubmitted. Avoid updates while jobs, scheduled writes or other clients are active.

Only a newer stable universal wheel with compatible installed dependencies and the supervisor protocol is accepted. The base pip package is unchanged: keep using `--link-updates` to load the active slot. Plain `--serve` starts the base version. After the old process exits the supervisor snapshots SQLite, starts the candidate and checks `/health`. On failure it attempts to restart the previous program, **not restore the database**. Incompatible migrations, loss of power or a failed fallback may require local recovery. Keep independent backups of configuration, keys and data. Slots and database snapshots under `~/.crabagent/link-updates` are not automatically pruned. Check the node's version and history after reconnecting.

### Link devices (experimental)

Both nodes must run a build with Link. On each, change the initial admin password with `crabagent --set-admin-password` in a local terminal and rotate the JWT secret before enabling access. Use unique, random secrets per node. Limit network access to trusted Tailscale peers; the controller checks `tailscale status --json` before sending to an IPv4 peer on port 5210. Do not use an untrusted proxy. Link is for devices under common administration, not a sandbox for third parties.

In Settings → 设备互联 on the target, generate a five-minute single-use invitation. Status is the default. Grant task delegation, approvals and update management separately. Use 连接设备 on the controller; the reverse direction requires a separate invitation. Remove access at the target to revoke credentials, even if the controller is offline. Removing only a local record does not revoke the remote grant.

Tasks use the target's default workspace from 手机联动 and its existing tool policy. The controller polls the last 15 task summaries and pending approvals for its own delegations. An iPhone paired **directly to the target** can use the existing approval inbox. Approving a tool does not grant OS privileges. Updates require the target's managed process and terminal code; confirm separately per node. No auto-installation, remote shell endpoint, or automatic retries of uncertain submissions.

### Link in chat

Direct administrator Web chats with outgoing pairings can discover `link_list_devices`, `link_device_status`, `link_delegate_task`, `link_task_status`, `link_task_result` and `link_check_updates`. Ask for a device by name; the tool uses its exact pairing ID. Each new outbound text task requires confirmation. Repeated identical submissions in one turn reuse a receipt. Check the target panel before retrying a lost response. Results are untrusted summaries, not file transfers. Update checks do not issue or invalidate upgrade tickets. No tool accepts a raw URL, approves requests or installs upgrades. Sub-agents, remote handoffs, automatic turns and paired phone tokens do not receive these tools.

## Desktop App

The desktop app supports macOS and Windows. After installing CrabAgent, build it with:

```bash
crabagent --build-desktop
```

From source, use `make desktop` on macOS or `scripts/build-desktop.ps1` on Windows. The desktop app also includes an optional status pet controlled from the tray or app menu.

## iOS App (Source)

`ios/` contains a standalone personal-assistant app for iPhone (Swift packages + an xcodegen project). It does not need the Mac app at runtime: the agent loop, tools, approvals and storage run on the device, and the model is reached through the same provider catalog as desktop (API key).

- **Today** is the home screen: the day's calendar (off / busy blocks only / details; in detailed mode, date-range queries can send titles, locations, calendar names and up to 80 characters of notes to the model; busy-only mode omits these fields), a one-tap **system reminder** saved to iOS Reminders, and **Continue working** for open todos.
- **Assistant → desktop**: when a request needs the computer, the assistant calls `handoff_to_desktop`; an inline card lists the paired Macs and tapping one sends the work. One phone conversation maps to one desktop session; the reply comes back into the chat, and a Live Activity follows the desktop task. Desktop sessions on iPhone also support attaching photos, camera captures, scanned documents, and files alongside paginated message history. Pair from desktop **Settings → 手机联动** with a QR code — the phone probes both the Tailscale and LAN addresses and keeps whichever answers.
- **Share Extension**: share text, a PDF, a Word / Excel file or an image from any app; it lands in its own conversation with the attachment ready. Images and scanned pages are OCR'd on device; Office files are read with a built-in extractor. A system document scanner turns paper pages into a PDF.
- **Chat** renders Markdown (headings, lists, tables, code blocks with copy), accepts image attachments (downscaled, location metadata stripped), and keeps a local context budget with rolling summaries so a long conversation never fails on context length.
- **Notes, briefings, search**: a Notes manager; a morning briefing that turns today's schedule, todos and recent notes into a few actionable suggestions; a weekly review; hybrid web search that prefers the paired desktop's SearXNG and falls back to on-device search; Spotlight over notes and archived summaries (never over raw chats or memories).
- **Assistant** is the natural-language entry point. Starter chips only fill the draft. The model can read documents you imported into the current conversation and can create artifacts or reminders only after you approve a dialog that shows what will be written.
- **Skills run on the device.** Skills synced from the Mac are full packages (`SKILL.md`, `scripts/`, `references/`). When a skill says to run `python3 scripts/xxx.py`, `run_skill_script` runs it on the iPhone with no Mac online (approval required first). Skills that depend on desktop commands or unpackaged native libraries still need a handoff to the computer.
- **Memory** about you is stored on the device, proposed into a pending inbox, and only sent to the model after you confirm it. With a paired desktop, confirmed memories sync both ways (`POST /api/memory/sync`, conflicts surfaced for you to resolve).

Build and test it with `swift test` inside `ios/Packages/CrabAgentCore` and `xcodebuild -project ios/App/CrabAgent.xcodeproj -scheme CrabAgent -destination 'platform=iOS Simulator,name=<simulator name>' build`. The script runtime is not checked in: run `ios/scripts/prepare_python.sh` first to download CPython and the dependencies and to cross-compile `pydantic-core` (needs Rust and `uv`), then `xcodegen generate`. Builds without the runtime still work; they just do not offer `run_skill_script`. `scripts/build_ios_archive.sh` runs the provider-catalog contract check, the package tests, `xcodegen` and a Release archive for TestFlight.

## Agent Team, Goals, and Memory

Built-in agents include a researcher, data analyst, coding expert, writer, and planner. Choose a role in conversation or let the agent delegate, run independent work in parallel, or connect steps in a pipeline. For straightforward tasks, the current agent can work alone. When a synchronously delegated sub-agent hits an action that needs approval, the confirmation card appears in the current conversation labelled with its origin, and the sub-agent continues once approved; it can also ask you questions.

Goal Mode tracks ongoing work: use the target button or `/goal <objective>` to create a goal with acceptance criteria, constraints, and checkpoints. Pause, resume, or inspect progress as needed. Auto Continue is bounded by the goal state and configured budgets. The agent may only declare completion with criterion-by-criterion evidence, or declare the goal unmet with a concrete blocker — pausing and giving up stay with you, and each continuation first audits the evidence for every criterion before doing new work. Questions support a recommended answer: the agent's suggestion is listed first and highlighted for one-click acceptance.

Project memory retains workspace context, shared knowledge, preferences, and lessons for later sessions. Relevant memories are injected automatically with each user turn: Chinese queries are segmented into whole words, generic terms are filtered by corpus frequency, and keyword hits are fused with semantic (embedding) hits so paraphrases recall as well as exact identifiers. Every memory is recalled on relevance only — nothing is injected unconditionally — and the same memory is not repeated within a session; knowledge that must be known on every turn belongs in the workspace `AGENTS.md`. Use the task board, calendar, and scheduled tasks for ongoing work; meeting notes can be used to extract action items.

In **Memory**, preview a fresh turn for a workspace and agent without incrementing access counts. Pausing stops future automatic recall without deleting content. Confirming a replacement pauses the previous entry. Revision history is not a full backup; back up existing databases before upgrading.

The health view shows embedding coverage, similarity candidates and write counters. Counters are per account and process and reset on restart. Similarity is not proof of equivalence. See the [changelog](CHANGELOG.md).

## CrabClaw: Browser and Desktop Control

The **collaboration browser** shares its embedded browser login state with you. An agent can navigate, chain up to 4 actions with `computer_act` (with optional `observe_after` refresh), fill non-sensitive fields, and inspect pages; you handle logins, CAPTCHA, and MFA. Sensitive input and high-risk actions remain subject to safeguards.

**macOS control** is opt-in and requires application authorization. Grant Accessibility and Screen Recording permissions when prompted; the persistent helper daemon provides fused Set-of-Mark screenshots + AX trees (`macos_observe`), window-coordinate `macos_act` macros with automatic frame-settle waiting, OCR-snapped transparent screen annotations (`macos_annotate`), live floating HUD progress for both Push-to-Talk voice tasks and chat-triggered macOS actions (with pause, stop, and mid-task voice corrections), plus opt-in AX + local Vision OCR semantic targeting via `CRAB_MACOS_TARGET_NAVIGATION=1`. Moving the physical mouse, clicking, or double-pressing Esc immediately takes over and pauses automation. Availability depends on the operating system and target application.

### Voice assistant and settings

On supported macOS desktop builds, enable voice from the navigation bar or tray. Hold **right Option** to speak and release to submit. Startup activation is opt-in. Voice tasks can run without replacing the chat you are viewing.

On Apple Silicon Macs running macOS 26 or newer, choose Apple dictation, Qwen3-ASR Precise (1.7B, about 1.61 GB) or Light (0.6B, about 713 MB) in **Settings → Voice Assistant → Local speech recognition** or the tray menu. Skip Qwen on first manual activation to use Apple alone. Allow 4 GB of free space for installation. Runtime setup needs access to sources including PyPI and GitHub. Model files use ModelScope with automatic Hugging Face fallback. Weights are not bundled with the Python package.

Apple provides live captions. On release, optional local Qwen transcription falls back to Apple on timeout or failure, and the floating HUD displays the active engine, latency, and any fallback reason. Recognition runs locally; submitted text still goes to the selected agent. Settings allow cancellation, resumption, repair and removal. Removing a model keeps the shared runtime under `~/.crabagent/asr/`. Ready ACP agents are also available for voice tasks.

- By default, commands resume a conversation for the same app within 15 minutes of task completion. Prefix a command with `新任务` (new task), `接着刚才的` (resume recent), or `接着当前对话` (use the visible chat) to override routing.
- New tasks use `~/Documents/CrabAgent/个人助手` by default, with separate directories for additional users. You can follow the main window or choose a workspace. Select a model, reasoning effort and agent under **Settings → 语音助手**. Resumed tasks retain their configuration.
- Answer questions in the floating panel or say `第二个` (second choice), `按推荐的来` (recommended), or `全选` (all choices for multi-select). Speech, playback speed and panel timeout are configurable.

Search desktop settings by category or keyword. A dot marks categories with pending changes; **Save Settings** applies them together. Voice preferences save locally as you edit. Narrow windows use a grouped menu instead of the sidebar.

## Project Collaboration and Safety

Conversations belonging to the same user can share collaboration records. A session with an explicit valid workspace can automatically join its project; unlinking opts the session out. An editing intention describes a file or directory and what you plan to change. Overlap is shown but never blocks editing. File reads and editor panels show relevant intentions and saved-change summaries, with text diffs available on demand. Managed saves check the version and reject stale writes; reread before reapplying a change. Sessions without a project do not send project collaboration tools to the model.

This is **cooperative coordination, not an operating-system file lock**. Bash no longer automatically claims the entire working directory, but shell commands, background processes, and external editors are not forcibly excluded from writing; version checks detect only some external changes. Records are isolated by user, not shared across accounts.

## Remote Access and Integrations

- **Remote access**: use a controlled network such as Tailscale to reach the Web UI. Check the listening address, authentication, and firewall rules first; do not expose the service directly to the public internet.
- **Notifications and channels**: configure Bark or ntfy in Settings for task events. WeChat and email integrations require separate configuration and authorization.
- **Extensions**: connect MCP servers in Settings or add custom tools under `.crabagent/tools/`. Configure tool and external-service permissions for your use case.

## Configuration and Commands

Environment variables use the `CRAB_` prefix and can be supplied through the environment or `.env`. Model providers and integrations can also be managed in Settings.

| Setting | Default | Purpose |
|---|---|---|
| `CRAB_SERVE_HOST` / `CRAB_SERVE_PORT` | `0.0.0.0` / `5210` | Web server listening address and port |
| `CRAB_DB_URL` | SQLite URL for `~/.crabagent/crabagent.db` | Database connection |
| `CRAB_MAX_ITERATIONS` / `CRAB_MAX_TOKENS` | `200` / `16384` | Agent iteration and response token limits |
| `CRAB_WEB_PROXY` | empty | Proxy for web search and scraping |

Use `/help` in the TUI to list commands. Common commands include `/model`, `/sessions`, `/new`, `/agents`, `/memory`, `/skills`, `/molt`, and `/todo`.

## Development

```bash
make install                  # build the frontend and install in editable mode
ruff check src/ tests/
pytest tests/

cd frontend && npm run build  # build the frontend
```

Key directories: `src/crabagent/core/` (agent and core services), `src/crabagent/serve/` (API), `frontend/` (web UI), and `src/crabagent/electron/` (desktop app).

## License

Non-commercial use is covered by AGPL-3.0; commercial use requires a separate license. See [LICENSE](LICENSE) for the full terms.
