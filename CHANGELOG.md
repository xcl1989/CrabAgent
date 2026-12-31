# Changelog

All notable changes to CrabAgent are documented in this file.

The format is loosely based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

中文版本：[CHANGELOG.zh-CN.md](CHANGELOG.zh-CN.md)

---

## [0.22.8] — Major iOS companion upgrade (rich charts, live personal apps, meetings, Molt rollback, FoundationModels), DOM-first collaboration browser & meeting fixes (2026-12-31)

### iOS Companion Upgrade
- **Rich Visualizations**: Added native Swift Charts renderers (`RichVisualization.swift`, `RichVisualizationViews.swift`, `MarkdownBlockParser.swift`, `MarkdownMessageView.swift`) for `crab-chart` (9 chart types) and `crab-kpi` (with sparklines), searchable/sortable `crab-table` with CSV copy, `crab-timeline`, sandboxed `WKWebView` `mermaid` diagrams with source fallback, and Bearer-authenticated desktop workspace Markdown images.
- **Personal Apps V2 & Live Workbench Dashboards**: Added the "Apps" segment in the Desktop tab (`DesktopLink+PersonalApps.swift`, `DesktopPersonalAppsView.swift`), fetching `/api/workbench/v2/apps`, `/api/workbench`, and `/api/workbench/{id}/refresh` snapshots to render 2-column KPI tiles with units, monotone interactive Swift Charts trend graphs with smart X-axis thinning and touch scrubbing, ranked bar lists with record drill-down, goal progress bars, data table previews, quick row editing, and controlled action preview/decide/history.
- **Meeting Assistant Sync & Molt Rollback**: Connected phone voice notes (`VoiceNoteSheet.swift`) to `/api/meetings` with template selection and auto-analysis, added the "Meetings" segment (`DesktopLink+Meetings.swift`, `DesktopMeetingsView.swift`) with Copilot Q&A and action-item/decision persistence, and added session/task-run Molt unified diff viewing and 409-conflict-aware rollback (`DesktopLink+Molt.swift`, `DesktopMoltSheet.swift`).
- **On-Device FoundationModels, Today Resume Card, Snap Organize & iPad Split Layout**: Integrated iOS 26+ `FoundationModels` (`OnDeviceFoundationTransport.swift`, `FallbackTextTransport`) with configurable fallback policies, added the cross-device "Resume from Desktop" card (`TodayResumeCard.swift`), added Vision OCR + structured "Snap Organize" templates for business cards, whiteboards, and receipts (`PhotoCaptureStructure.swift`, `SnapOrganizeSheet.swift`), enabled adaptive iPad `NavigationSplitView` in `RootView.swift`, split oversized files (`DesktopLink` and `DesktopSessionView`), updated `scripts/sync_version.py` to keep `ios/App/project.yml` in sync, and refreshed `contracts/provider/catalog.json`.

### Collaboration Browser & Desktop Stability
- Added `core/computer/browser_feedback.py` and upgraded `core/agent/tools/computer.py`, `core/agent/loop.py`, and `electron/main.js` with DOM-first `computer_observe` (`mode="auto"|"dom"|"visual"` and cropped `region` capture), incremental snapshot deltas, unique `label` element resolution, repeat-click loop guards, main-process bounded quiet waits, lower reasoning effort on routine DOM steps, and safer backend port probing (removing `lsof` port enumeration that could stall on hung macOS volumes). Added `tests/test_computer_tools.py` and `electron/test/computer-type.test.js` coverage.

### Meeting Assistant Fixes
- Added resilient JSON repair (`repair_minutes_dict` / `_repair_json_text`) in `core/meeting/service.py`, `serve/api/meetings.py`, and `frontend/src/components/MeetingPanel.tsx` so truncated or trailing-comma LLM minute outputs still parse into structured summaries, action items (with priority badges and checkboxes), and decisions, plus double-click summary editing (`tests/test_meetings.py`, `MeetingPanel.test.tsx`).
- Fixed silent microphone capture on Apple Silicon / multi-channel aggregate audio devices in `electron/helper/macos-helper.swift` by removing `setVoiceProcessingEnabled(true)` (keeping echo deduplication in `meeting-bridge.js`) and explicitly mapping >2-channel inputs via `channelMap = [0]`.

---

## [0.22.7] — LiteLLM AsyncHTTPHandler compatibility fix for ChatGPT & non-OpenAI providers (2026-12-30)

### Bug Fixes
- Fixed `TypeError: AsyncHTTPHandler.__init__() got an unexpected keyword argument 'transport'` on older LiteLLM versions (such as `litellm 1.90.x`, matching `litellm>=1.40`): replaced `AsyncHTTPHandler(transport=...)` in `core/__init__.py` (`_get_pooled_litellm_http_handler`) with an `AsyncHTTPHandler` subclass overriding `create_client()`, preserving `trust_env=False` and per-provider proxy isolation across LiteLLM versions (`tests/test_provider_store.py`).

---

## [0.22.6] — Rich visualization suite, interactive calendar, strict task ownership and LLM proxy fixes (2026-12-30)

### Rich Content & Data Visualization
- Expanded `RichMarkdown` with five new structured renderers: interactive searchable/sortable data tables (`crab-table` / `DataTableBlock`, up to 200 rows × 30 columns with typed formatting, scope badges, and formula-safe CSV/TSV export), chronological timelines (`crab-timeline` / `TimelineBlock`), collapsible syntax-colored unified diffs (`diff` / `patch` / `DiffBlock`), lazy-loaded KaTeX LaTeX math (`MathBlock` & `remarkMathInline`, distinguishing inline `$...$` formulas from currency), and enhanced native Markdown tables (`MarkdownTableBlock`) with collapse, fullscreen modal, and CSV/TSV export.
- Upgraded `crab-chart` (`chartSchema.ts`, `ChartCanvas.tsx`, `ChartBlock.tsx`) with `composed`, `radar`, `funnel`, and `treemap` chart types alongside horizontal layouts, dual Y-axes, stacked series (`stackId`), and reference lines; extended `crab-kpi` cards with `sentiment` (decoupling color from trend direction), `period`, `baseline`, `description`, and inline `sparkline` charts.
- Upgraded `MermaidDiagram` and `VisualizationFrame` with theme-aware palettes, automatic diagram title/type detection, interactive wheel-zoom and drag-pan (`MermaidViewport`), Portal fullscreen expansion, and theme-matched PNG export. Unified `MarkdownPanel`, `ResultCompare`, and `MobileTimeline` on `RichMarkdown`, and documented the new block schemas in the system prompt (`serve/api/prompt.py`).

### Calendar Overhaul
- Rebuilt `CalendarPage` with a dedicated scheduling engine (`pages/calendar/schedule.ts`, `Grid.tsx`, `calendar.css`) supporting multi-lane conflict layout, drag-and-drop rescheduling and edge resizing (preserving wall-clock times across DST boundaries), live current-time indicators, keyboard shortcuts, and direct "Ask in chat" handoff (`DesktopApp.tsx`).
- Fixed `core/calendar/store.py` so updating an event's `start_time` automatically re-arms `reminder_sent` when the start time actually changes.

### LLM Proxy & Direct-Connection Reliability
- Patched LiteLLM (`core/__init__.py`: `_patch_litellm_proxy_support`) with per-event-loop pooled `httpx.AsyncClient` / `AsyncHTTPHandler` instances using `trust_env=False` and context-bridged Responses API clients, fixing silent drops of per-request `proxy` settings and preventing stale OS/environment proxies from breaking direct connections.
- Added `build_llm_httpx_kwargs` (`core/proxy.py`) and routed model discovery (`provider_store.py`, `serve/api/provider.py`), quota/balance checks (`serve/api/quota.py`), and ChatGPT subscription OAuth/usage calls (`serve/api/chatgpt_auth.py`) through explicit per-provider proxy or strict direct connections.

### Task Ownership & Lifecycle Isolation
- Enforced single-task ownership per turn across `TaskLifecycleLinker`, `RunRecorder`, `artifact_service`, `completion.py`, `molt/snapshot.py`, and `serve/api/prompt.py`: ordinary chats start unbound so progress queries never mutate pending tasks; only explicit tool actions (`task_add(execute_now=true)`, `task_update(status="in_progress")`) or validated server-side handoffs attach a run.
- Serialized concurrent task tool calls (`_serialize_binding`), rejected duplicate active starts with HTTP 409, scoped artifacts, auto-checks, Molt snapshots, and verdicts strictly to `owns_active_run`, removed cross-sibling summary fallbacks in `recovery.py`, and ensured startup/handoff failures close only their own `run_id` (`tests/test_task_ownership.py`).

---

## [0.22.5] — Meeting assistant, personal app actions, unified provider quotas and streaming/background UX (2026-12-30)

### Meeting Assistant
- Added end-to-end Meeting Assistant (`core/meeting/service.py`, `/api/meetings`, `MeetingPanel.tsx`) with persistent meeting records, live transcript updates, five structured minute templates (general, weekly, review, 1v1, retro), an AI meeting Copilot, Markdown export, transcript import, audio retention, and follow-up persistence to memory.
- Added macOS dual-channel audio capture (`electron/meeting-bridge.js`, `macos-helper.swift`) recording microphone and system audio simultaneously with acoustic echo suppression (`isEchoDuplicate`), pause/mute controls, and local Qwen3-ASR / Apple dictation integration.

### Workbench Personal Apps — Controlled Actions
- Added `Spec.actions` (`task`, `calendar`, `report`, `push`) with a strict record → preview → confirm/reject workflow (`/api/workbench/v2/apps/actions/preview|decide|revoke` and action history). Previews expire after 10 minutes or restart and re-verify user, revision, record state, revocation, and targets upon confirmation.
- Local tasks, calendar events, and private report drafts commit atomically with receipts; shared Bark/ntfy push is restricted to administrators with durable acceptance before delivery. Studio and chat share preview-and-save flows for configuring actions (models propose definitions only and never execute actions).

### Unified Provider Quota & Balance
- Upgraded `/api/providers/.../quota` with a normalized remaining-first schema separating periodic usage windows (`kind="quota"`, covering ChatGPT, Zhipu Coding Plan, OpenCode Go, and ready ACP agents such as Antigravity) from monetary balances (`kind="balance"`, DeepSeek), paired with `ProviderQuotaCard` countdowns on Web and Usage Stats on iOS.

### Agent Execution, Background Web Research & Streaming UX
- Enabled `web_search` and SSRF-guarded `web_scrape` (`core/agent/background_web.py`) for unattended background delegations (`delegate_background` and `background_group_start`), validating initial targets and HTTP redirects against loopback/private/link-local/CGNAT addresses while remaining compatible with TUN fake-ip proxies. Enforced mutual exclusion between `read` and web tools in the same task, added schema `enum` constraints, and improved unsupported-tool error messages.
- Rendered Mermaid diagrams immediately when their fenced code block closes during streaming (`streamingCodeBlock.ts`), preloading the Mermaid engine while open and keeping `<pre>` component identity stable via Context + `memo` to prevent remount flicker on subsequent prose deltas or stream end.
- Refreshed `AgentRunBoard`, `AgentRunCard`, `SubAgentCard`, and `BackgroundTasks` (`useBackgroundTasks`) into a cohesive run view; unmatched `/api/*` paths now return HTTP 404 instead of falling back to SPA HTML.

### iOS Companion & Connectivity
- Added a unified iOS Live Activity coordinator (`BackgroundRunManager.swift`, `DesktopTaskLiveActivity.swift`) spanning phone assistant runs, desktop sessions, and desktop tasks with anti-flicker delay and background promotion.
- Added a horizontal multi-desktop switcher with live online indicators, Mac provider quota/balance cards in `UsageStatsView`, and improved desktop session/settings/pairing flows.
- Improved Tailscale discovery (`serve/api/tailscale.py`, `MobileLinkPanel.tsx`) to advertise direct `http://<dns>:5210` and Tailscale IP addresses when HTTPS Serve is not configured, and fixed non-macOS `tailscale serve` enablement.

---

## [0.22.4] — Workbench and personal apps (2026-12-29)

- Added the unified workbench, data connections, record forms, configuration history and chat operations. Personal app writes require confirmation, authorization and revision checks.
- Foreground and background subagents share a concurrency limit (default 4, range 1–32). Mobile dashboards can filter tasks and optionally include sessions. Improved desktop connectivity and notification links.
- Added Excel reading dependencies and HTTPX SOCKS support.

---

## [0.22.3] — Conversation timeline, usage analytics and local file links (2026-12-28)

### Conversation timeline
- Added a branch-specific timeline in Chat and Work Mode with date groups, active-question highlighting, hover previews, first/latest shortcuts and a compact list on narrow screens. The rail uses more vertical space and smaller 6 px dots.
- Reply length, tool calls, iterations and result volume determine spacing (16–56 px on desktop, at least 36 px on narrow screens). The last segment can grow during execution. Previews show tool counts and recorded duration when available.
- Added `/api/sessions/{session_id}/outline` with incremental refresh, compressed history and attribution of tool-generated images to the originating reply rather than a new user turn. Virtualize timeline nodes and jump directly to a cursor page. Historical browsing is separate from live output, with bidirectional paging, lazy images and return to the prior position. Session and branch changes cancel stale requests.

### Usage analytics
- Split Overview, session details and the yearly heatmap into separate views. Load details and the heatmap on demand. Added trend legends, peaks and exact-value tooltips, disambiguated same-name projects and improved narrow layouts. Search and sort persist across views.
- Filter by project, period and session title or ID before pagination. Stable server-side sorting by tokens, recent activity, cache hit rate or call count now covers all matching sessions, not just loaded rows.
- Aligned date filtering across totals, lists and expanded details. Desktop and narrow layouts show model totals and progressively reveal recent records with time, agent, model, input, output and cached tokens.

### Workspace and maintenance
- Resolve local `file:///` links and line/column fragments in Markdown before detecting videos. Invalid links and remote file URIs no longer produce clickable empty anchors.
- Added regression tests for timeline indexing and positioning, usage filters, workspace links and media previews. Ignore local audio test outputs and refresh localized UI strings and bundled frontend assets.

## [0.22.2] — Audio generation, workspace previews and tool permissions (2026-12-25)

### Added
- `audio_generate` uses OpenAI Sound for 1–30 second WAV effects, ambience and instrumental music, with download and audio validation.
- `narration_generate` produces MP3 narration and synchronized SRT subtitles with Edge TTS. Adjust voice, speed, volume and pitch, and read the measured duration. Task artifacts use the actual output paths for audio and subtitles.

### Interface and workspace
- Agent profiles summarize explicit permissions, including denied tools. Creation, editing and default permissions share searchable, collapsible categories, status filters and a responsive grid. Updated English and Chinese labels.
- Chat links, the file tree and the file browser share workspace routing for code, Markdown, HTML and Office panels. Images, audio and video share a preview dialog; other files can be downloaded. Fixed mobile panel navigation, repeated previews and stale preview responses.

### Fixes and packaging
- Titles, reflections and delegated work prefer the resolved provider. Preference extraction and memory merging keep provider parameters and model routing together to avoid sending ChatGPT subscription requests to the ordinary API without credentials. Retired subscription providers are skipped.
- macOS, Windows and `--build-desktop` share a dependency manifest and use the same interpreter for installation and freezing. Both desktop specs include WAV, narration and duration support with dependency checks. Require `edge-tts` 7.4.2 or newer to avoid the handshake 403 seen with 7.2.8. Rebuild or update existing desktop installations.
- Added media, permission, audio tool and packaging regression tests; updated offline provider mocks for background jobs.

## [0.22.1] — Invitation-only registration, account security and desktop fixes (2026-12-24)

### Accounts and access
- **Upgrade note:** Public sign-up is closed. Administrators can generate, copy, replace or revoke a single-use, 24-hour code in Settings → Account Security. The server stores only a digest and redeems the code atomically with account creation. Registration is limited to ten attempts per source IP per minute.
- Change passwords in the web UI with current-password verification and session token rotation. An automatic database migration adds token versioning. File, event reconnect, replay and pet endpoints check session versions. Paired devices remain separate.
- Members see only password and theme settings. The general settings API restricts global configuration reads and writes. Global events and host tools are not fully isolated between users.

### Chat, models and desktop
- Preview and download workspace videos in chat. Fixed duplicate workspace references in messages and stalled wheel scrolling during streaming.
- Added vision capability overrides for custom model aliases and unified vision checks across prompts, browser and file tools (#1).
- Discard invalid stored tokens and reconnect the global event stream on token changes. Improved desktop pet startup, transparency and authentication after admin password changes.

### Builds and versions
- Fixed desktop nodes reporting `v0.0.0`. Source checkouts read `pyproject.toml`, pip installs use distribution metadata and frozen builds use their bundled version. Both desktop build paths check Electron version consistency. Run `python3 scripts/sync_version.py --check` for a read-only check.

## [0.22.0] — Major Web UI & Workspace Overhaul: Warm-Neutral Redesign, Command Palette, Activity Grouping, Pending Action Dock, Per-Turn Managed Diffs & File Tree Upgrade (2026-12-23)

### Major Frontend Redesign & Chat Experience
- **Warm-neutral visual system & desktop chrome:** Refreshed the default dual-theme design system (`index.css`, `theme.tsx`, `theme-colors.ts`) to a calmer Warm Stone Dark (`#141413`) and Warm Alabaster Light (`#faf9f7`) palette with restrained teal accents, while keeping the previous warm-brown theme available as a one-click **Classic Warm** preset in Theme Settings. Unified headers across management pages (`ManagementHeader`), refined the navigation bar (`NavBar`) with an inline full-text indexing indicator (`FtsStatusBar`), and enabled macOS `hiddenInset` titlebar integration in Electron (`electron/main.js`).
- **Global Command Palette (`⌘K` / `Ctrl+K`):** Added `CommandPalette` (reachable from the top bar or via `⌘K` / `Ctrl+K`) for fast page navigation, quick actions (new chat, providers, MCP, skills, tasks, scheduled jobs, theme toggle), workspace switching, recent sessions, and full-text conversation search.
- **Turn activity grouping & reading ergonomics:** Added `TurnActivityGroup` (`turnActivity.ts`) to fold consecutive intermediate tool calls, thinking traces, and file edits into a compact, scannable digest with inline file-change chips. Added an isolated `ModelWait` status indicator during idle model waits, preserved reading scroll positions across session switches, and grouped the session sidebar chronologically (`sessionGroups.ts`: Pinned, Today, Yesterday, This Week, Last Week, Earlier, and Voice Tasks).
- **Sticky Pending Action Dock (`PendingActionDock`):** Anchored unresolved tool approvals and agent questions directly above the composer so prompts are never buried while scrolling history, complete with multi-request switching, per-prompt draft preservation, and keyboard shortcuts (`⌘↵` / `Ctrl+↵` to approve, `Esc` to deny).
- **Unified Composer Bar & draft resilience (`ChatComposerBar` / `chatDraft.ts`):** Consolidated agent, model, and reasoning selectors alongside attachment and workspace file-reference chips, drag-and-drop handling, and automatic draft restoration if sending fails.
- **Turn stats, live context occupancy & on-demand screenshots:** Replaced inline stats pills with `TurnStats` displaying the latest LLM call's input/cached/output token breakdown (with a multi-iteration cumulative tooltip), tool count, and an expandable **Managed Changes (Molt)** unified diff viewer. Persisted `context_tokens` and `context_limit` in `TokenUsage` (for both native loop and ACP turns) to power accurate context occupancy percentages in `SessionStatsBar` (resetting cleanly after compression). Compacted tool screenshots into a lazy-loaded `ToolVisualButton` modal with retry support.
- **Task result cards & reply locator:** Upgraded `TaskResultItem` with `TaskResultSummary` (collapsible inert Markdown preview + full-screen Reading View modal), factual verification and check badges, and a "Go to reply" locator that scrolls directly to the originating assistant message without leaving click-focus rings on normal message clicks.
- **Agent Run Board & sub-agent UX:** Refreshed `AgentRunBoard`, `AgentRunCard`, and `SubAgentCard` with status filters (`All` / `Running` / `Done` / `Failed`), live elapsed timers, cleaner task/step labels (`agentPresentation.ts`), and persisted failure cards for synchronous sub-agents.

### Workspace & File Tree Upgrade
- **Unified Work Mode canvas header (`WorkspaceCanvasHeader`):** Consolidated Documents & Code, Meeting Notes, and Collaboration Browser into segmented canvas tabs with an active file pill and workspace controls.
- **Overhauled File Browser & File Tree (`FileBrowser` / `FileTree`):** Added persistent folder expansion, lazy directory loading, file-type icons (`FileTypeIcon`), Git status indicators (`gitMarks`), collapsible Favorites and Recent lists, cache-directory visibility toggle, inline create/rename/delete, drag-and-drop moving, and Collapse All.
- **Zero-layout-shift chat file references (`workspaceReferences.ts`):** Hover any file or folder for a one-click **Add to chat** icon button, use the context menu, or drag paths directly into the composer (with lexical workspace containment checks). Multi-selecting 2+ items (`Cmd/Ctrl` or `Shift` click) opens a sticky bottom batch-action bar so expanding or clicking items never pushes the tree downward.

### Backend Reliability, Security & Tooling
- **Bounded immutable turn diffs & Molt ownership:** Added `TurnChanges` (`core/molt/turn.py`) wired into `write_file`, `edit_file`, `prompt.py`, and synchronous `spawn_sub_agent` to record immutable per-turn unified diffs (excluding shell side effects and sensitive `.env`/key files). Hardened `/api/sessions/{session_id}/molts/*` with `_owned_molt` session and workspace verification.
- **Strict `bash` workspace resolution:** Enforced session workspace resolution in `core/agent/tools/bash.py` (rejecting malformed workspaces instead of falling back to server cwd) and restored `workdir` after sourcing Unix login profiles in both foreground and background runs.
- **Task summary isolation:** Prevented `TaskLifecycleLinker` (`core/task/service.py`) from reading historical assistant messages from earlier turns when finalizing a task run.
- **macOS control window-input grace window:** Added a 90-second revalidated grace period (`_WINDOW_INPUT_TTL`) for non-coordinate window input (`macos_type`, `macos_key`, center `macos_scroll`, and non-coordinate `macos_act`) after verifying the live window/PID pair, reducing spurious `STALE_OBSERVATION` errors on slower model turns without relaxing coordinate freshness.

## [0.21.6] — Experimental Link devices, supervised pip updates and shared approvals (2026-12-22)

- **Link device pairing:** Added an opt-in 设备互联 settings page for direct CrabAgent links over IPv4 Tailscale peers on port 5210. Connections use single-use invitations and separate scopes for delegation, delegated-task approval and update management. Desktop credentials are distinct from normal session and phone tokens; outbound credentials are encrypted and incoming secrets are hashed. Revoke grants at the target, even if the controller is offline.
- **Delegation and approvals:** Delegate text tasks to a paired node's default workspace, then poll bounded recent task summaries and results. Repeated submissions use durable receipts. Shared approvals preserve the first valid decision across desktop and phone clients, verify resource versions before claiming, bind full tool arguments, and restrict remote approval to the caller's delegated tasks. Approval does not bypass OS privilege controls.
- **Managed pip updates (experimental):** `crabagent --serve --link-updates` runs an opt-in foreground supervisor; plain `--serve` keeps its original behavior. Administrators confirm a newer stable wheel with the terminal approval code and short-lived ticket. New versions load into isolated slots with dependency and start checks, a SQLite snapshot and `/health` verification. Failure attempts to restore the previous program, not the database; keep independent backups and a local recovery path. Windows end-to-end upgrades remain unverified. `crabagent --set-admin-password` changes the local initial administrator password interactively.
- **Chat tools:** Direct administrator Web chats with outgoing pairings expose six Link tools for listing devices, checking status or updates, confirming a new delegated task and reading remote task status or result summaries. Sub-agents, automatic turns, remote handoffs and phone tokens do not receive them. No tool accepts a raw URL, authorizes pairings or approves/installs updates. All Link features are experimental; cross-device and iPhone workflows need separate actual-device acceptance.

## [0.21.5] — Paginated history, mobile dashboard, voice ASR diagnostics and iOS desktop attachments (2026-12-21)

- **Chat history & streaming:** Added cursor-paginated history (`GET /api/sessions/{id}/message-page`) backed by a composite `messages(conversation_id, branch_id, sequence, id)` index. Web chat loads the latest page first, prepends older pages on demand, and catches up the tail incrementally without duplicating live items. Dropped stale SSE `text_delta` frames overtaken by `text_done` so finalized bubbles never get duplicated tails.
- **Web performance & search UX:** Code-split `DesktopApp`, `MobileConsole`, `DesktopPet`, and Recharts chart components (`ChartCanvas`, `AgentGrowthChart`) for faster initial load, and removed unused `TodoWidget`. Added unified search/filter/reset controls (`ListSearch`) and load-error recovery across Agents, Memory, Collaboration, Usage, and Calendar pages, plus expandable model/agent rankings in Usage.
- **Mobile console & uploads:** Added `GET /api/mobile/dashboard` aggregating pending requests, running agents, and tasks with per-section partial-error reporting. Switched `MobileTaskFlow` to visibility-aware polling (`useVisiblePoll`) with idle backoff and retry banner, and paused inactive `MobileTimeline` background polling. Hardened `/api/files/upload` against empty/dot filenames and same-second upload collisions.
- **Mac voice ASR diagnostics & packaging:** Fixed packaged Electron `app.asar.unpacked` resolution for `voice_asr.py`. Reported actual transcription engine (`Qwen 1.7B` / `Qwen 0.6B` / `Apple`), cold-start/fallback reasons, and latency in the voice HUD header and structured `[voice-asr]` logs without recording transcript text.
- **iOS source:** Desktop sessions now support staging and uploading photo, camera, document-scan, and file attachments (`/api/files/upload`), lazy-loaded cached thumbnails, and cursor-paginated history with fallback for older servers. Paginated on-device chat history (100 messages/page), added bounded Markdown AST/inline caches (`MarkdownRenderCache`), coalesced `DesktopLink` refreshes with TTL metadata caches, and moved ObjC/EventKit/Contacts/BGTaskScheduler/Share callbacks off `@MainActor` to prevent Swift 6 executor assertions. Updating the Python package does not update the iOS app.

## [0.21.4] — Local voice transcription, model management and ACP desktop control (2026-12-19)

- **Mac dictation:** Apple provides live captions with terminology hints. On Apple Silicon, optionally finalize speech locally with 4-bit Qwen3-ASR 1.7B or 0.6B. Audio travels through in-memory pipes. Worker errors and timeouts fall back to Apple; idle workers exit after five minutes.
- **Model management:** Skip downloads on first manual activation. Settings show file usage, source, progress, throughput and ETA. Switch, resume, repair or confirm removal of a model. Model files use ModelScope first, with Hugging Face fallback and SHA-256 verification. Added comparison tools under `scripts/asr_bench`.
- **Voice and ACP:** Select ready external agents and validate models and reasoning levels. When the desktop bridge is available, a temporary loopback MCP server connects macOS tools to ACP with shared app approvals and voice interruption controls, without changing global agent configuration.
- **Voice HUD:** Simplified tool and screenshot labels, table rendering and automatic expansion for long replies. The next clip restores the compact view.

## [0.21.3] — Memory review, offline retrieval and calendar queries (2026-12-18)

- **Memory management:** Search and paginate records, pause or resume recall, follow chat references, preview a first turn, restore revisions and confirm replacements. Health separates vector coverage, similarity candidates, reporting thresholds and write outcomes. Thresholds are not deletion recommendations.
- **Retrieval and writes:** Main and delegated tasks use relevance filtering. Reduce false matches from paths, dates and generic handoffs; age temporary state; check preference evidence and conflicts. SQLite transactions deduplicate lessons without overwriting distinct conditions. Reject reflection drafts and protect paused and linked records during compaction and batch merging.
- **Desktop builds:** CLI and Windows/macOS build scripts prepare an offline BGE ONNX encoder. Desktop builds require model assets and build dependencies; the Python wheel does not bundle weights.
- **Chat and models:** Improve scroll anchoring during streaming, nested scrolling and layout changes. Recognize more DeepSeek Flash vision variants and configure a one-million-token context for `deepseek-v4.1-flash-fast`.
- **iOS source:** Fix background task callback isolation and add date-range calendar queries. Privacy change: detailed mode can send titles, locations, calendar names and note excerpts to the model. Choose busy-only mode for times alone. Updating the Python package does not update the iOS app.

---

## [0.21.2] — Desktop pet polish, chat HUD feedback & stale request cleanup (2026-12-17)

### Added
- **Floating HUD feedback for chat-triggered macOS control**: when a regular chat session invokes `macos_*` tools on macOS, live progress frames now stream to the floating Electron HUD (`computerFeedback.ts`, `voice-bridge.js`, `voice-hud.js`) in a read-only chat mode without interfering with active voice sessions.
- **iOS `FoundationModels` diagnostic probe**: added a real-device diagnostic check under iOS **Settings → 存储与维护** (`FoundationModelsProbe.swift`, `DiagnosticsView.swift`) to inspect `SystemLanguageModel` and `PrivateCloudComputeLanguageModel` availability, capabilities, structured generation, and tool calling.

### Changed and fixed
- **Desktop pet bubble and tool status polish**: normalized ACP `kind:title` (e.g. `execute:<command>`), built-in, and MCP tool names into concise Chinese status labels in `/api/agents/monitor/summary` instead of dumping raw shell commands; mapped ACP tool kinds to expressive pet sprite animations (`petStateMachine.ts`); clamped bubble detail text to two lines with word wrapping (`pet.css`) so long strings never overflow or expand the pet window.
- **Stale pending request expiry**: added a read-time expiry sweep in `get_attention_summary` and `expire_request_by_key` hooks when live confirmation or input requests time out (`attention.py`, `request_service.py`, `confirm.py`, `input.py`), preventing timed-out requests from keeping the desktop pet or notification bell permanently stuck.
- **Hash route matching fix**: extracted `pageFromHash` and `isMobileHash` (`frontend/src/lib/routes.ts`) so `#/memory` is no longer misclassified as the `#/m` mobile console route.

## [0.21.1] — Independent voice tasks and redesigned settings (2026-12-17)

### Added
- The macOS voice assistant now runs across pages, with a tray toggle and opt-in activation at app startup. Answer questions in the HUD or by voice, including multi-select. Customize speech and automatic dismissal.
- Route voice commands by app, new task, recent task or current chat. Use a personal workspace, separate model and agent preferences, and a collapsible voice group backed by session metadata. Invalid configurations report errors instead of silently switching providers.

### Changed and fixed
- Grouped settings navigation, keyword search, pending-change indicators, persistent save controls, history navigation and a narrow-screen menu. Voice preferences are grouped and saved locally.
- macOS control briefly caches visual state per session and branch and rechecks the window before reusing coordinates across turns.
- Updated DeepSeek Flash context and image capability detection, including provider-prefixed model IDs. Improved unsupported-image fallback, image size estimates and default reasoning effort validation.
- Added regression coverage for voice routing, interaction, preferences, session lists, HUD, desktop control and model capabilities.

## [0.21.0] — CrabClaw Computer Use: voice-driven macOS control, fused SoM observation, local OCR visual targeting & chat reload reconciliation (2026-12-16)

### Added

- **macOS Push-to-Talk Voice Computer Use & mid-task interruption.**
  - Added on-device Push-to-Talk speech recognition (`VoiceClip` on macOS 26 `SpeechAnalyzer` / `DictationTranscriber`, dedicated helper process), Electron voice bridge (`voice-bridge.js`), sandboxed always-on-top `voice-hud` panel (`voice-hud.js` / `voice-hud.html`), and composer `VoiceButton` (`frontend/src/components/VoiceButton.tsx`, `voiceRun.ts`, `voiceFeedback.ts`).
  - Added `VoiceControl` dispatch barrier (`core/agent/voice_control.py`) and `POST /sessions/{id}/voice-control` (`hold`, `cancel`, `speech`, `pause`, `resume`, `stop`), wired across `loop.py`, `registry.py`, `computer.py`, `macos_computer.py`, and synchronous sub-agent delegation (`agents.py`) so spoken stop/pause/corrections immediately halt or invalidate in-flight desktop plans.
- **Persistent macOS Helper daemon, fused SoM visual observation, `macos_act` macros, screen annotations & instant user takeover.**
  - Upgraded `src/crabagent/electron/helper/macos-helper.swift` into a persistent `--daemon` with `macos_observe(with_screenshot=True, som=True)` (single-roundtrip ScreenCaptureKit capture + AX tree + Set-of-Mark numbered badges), `macos_act` (1..6 step macros defaulting to `coord_space="window"` and `observe_after=true` with two-frame settle detection reporting `settledMs` / `settled=false`), and `macos_annotate` (transparent click-through boxes, highlights, circles, and frosted summary cards snapped via Vision OCR).
  - Added `TakeoverMonitor` / `TakeoverState` (physical mouse movement, click, or double-Esc instantly pauses desktop and browser automation) together with live top-bar control and takeover banners in `frontend/src/App.tsx` and status indicators in `DesktopPet.tsx`.
- **Opt-in semantic visual targeting (`click_target`) with AX + local Vision OCR coordinate commit.**
  - Added `core/agent/tools/macos_target.py` and in-daemon `NavStore` / `NavFrame` / `NavIndex` / `NavQuery` (`CRAB_MACOS_TARGET_NAVIGATION=1`, `CRAB_MACOS_TARGET_PREVIEW=1`, `CRAB_MACOS_TARGET_PREFETCH=1`, all off by default).
  - Resolves `page_number` and `text` targets via AX first and falls back to bounded same-frame local Vision OCR (auto 3x zoom on 1x pagination crops, structural pager validation, `framesMatch` + `patchMatches` pre-click verification, settled post-action screenshot return, and HUD pointer pass-through on `macos_nav_commit`).
  - Generalized `navCommit` across all allowlisted macOS apps and interactive AX roles while enforcing a bilingual high-risk action blocklist (`isSafeNavQuery`) for destructive, financial, submission, and confirmation labels.
  - Added unit and replay suites (`tests/test_macos_target.py`, `tests/test_voice_target.py`, `tests/test_voice_interrupt.py`, `src/crabagent/electron/test/voice-bridge.test.js`, `src/crabagent/electron/test/visual-targeting/`).

### Improved

- **Collaboration browser `computer_act` ergonomics & session budget.**
  - Expanded `computer_act` up to 4 chained steps (including `type_text → keypress` and `click → wait`), added `observe_after=true` for inline post-action screenshot + DOM refresh, expanded supported keys (`Backspace`, `Space`, `PageUp`, `PageDown`, `Home`, `End`), and raised per-session observation budget from 20 to 60 (`core/computer/session.py`).
- **Multimodal context budget & coordinate freshness.**
  - Capped historical tool screenshots sent to the model to the 3 most recent turns (`_MAX_RECENT_TOOL_IMAGES = 3` in `core/agent/loop.py`) and added SHA-256 visual checkpoint refresh (`_refresh_coordinates` in `macos_computer.py`) so expired observations up to 90s can be safely validated against an unchanged window frame.

### Fixed

- **Post-run chat reload stability & deduplication.**
  - Added `reconcileMessagesAfterReload()` and `isPendingLiveInteraction()` (`frontend/src/lib/messageTransforms.ts`, `frontend/src/hooks/useChatState.ts`) so DB reloads after `agent_end` treat persisted rows as the ordered source of truth, never re-append rolled-off >1000-row messages or already-resolved cards, and preserve unchanged message object references and lazy-loaded images.
- **Browser AX tree stability and table-cell deduplication.**
  - Scoped `NavIndex.fingerprint` to the `AXWebArea` subtree to ignore Chrome window-furniture jitter, and deduplicated non-pressable container nodes (`<td>`) wrapping identically named pressable controls (`<a>`).

---

## [0.20.9] — ChatGPT subscription prompt caching fix (0% → 97%–99%) & cross-workspace Markdown images (2026-12-15)

### Fixed

- **ChatGPT subscription (Codex Responses API) prompt caching.**
  - Derived a deterministic RFC-4122 hyphenated UUID from CrabAgent's conversation `session_id` (falling back to `run_id` for sessionless runs) and forwarded it consistently via `metadata.session_id`, `extra_headers.session_id`, and `prompt_cache_key` in `core/provider_store.py`, `core/agent/loop.py`, and manual compression (`serve/api/session.py`), fixing per-call random UUID fragmentation and non-UUID rejection on `chatgpt.com/backend-api/codex/responses`.
  - Patched LiteLLM's `ChatGPTResponsesAPIConfig.transform_responses_api_request` in `core/__init__.py` to preserve `prompt_cache_key`, move CrabAgent's system prompt from uncached top-level `instructions` into `input[0]` (`role="developer"`), and keep `instructions` minimal — raising observed cache hit rates on `gpt-6.3-astra` from ~0% to 97%–99%.
- **Cross-turn prompt-prefix stability.**
  - Guarded `message_to_dict()` in `serve/services/message.py` with `_is_content_blocks()` so plain JSON array tool outputs (e.g. `[{"id": 1}]`, `["a", "b"]`, `[]`) remain strings across DB reloads instead of being stripped or mutating the cached prefix.
  - Kept the `image_edit` instruction static in `serve/api/prompt.py` so attaching an image on one turn no longer mutates `system_prompt` on the following turn, and reconciled persisted `agent_switch` messages with the filtered tool registry's capability hints.
- **Relative Markdown images in assistant replies across workspaces.**
  - Added an optional `workspace` query parameter to `GET /api/files/image` (`serve/api/files.py`) while preserving `_resolve_path()` traversal protection, and propagated the active conversation's `workspace` through `ChatPage` → `ChatPanel` → `MessageItem` → `RichMarkdown` → `markdownImageUrl` → `getImageUrl` so relative image links (e.g. `![before](shots/p22/before.png)`) load reliably when a conversation targets a directory outside the server's startup workspace.

---

## [0.20.8] — Web UI/UX & streaming reliability overhaul, mobile workspace controls & iOS desktop session upgrades (2026-12-14)

### Added

- **Mobile Link allowed-workspace whitelist and extended handoff controls.**
  - Added `allowed_workspaces` configuration to `/api/pairing/config`, shared workspace resolution (`resolve_mobile_workspaces`) across `/api/mobile/capabilities` and `/api/handoff`, and a management UI in `MobileLinkPanel.tsx`.
  - Extended `/api/handoff` (JSON and multipart) to accept `provider` and `reasoning_effort`, and aligned mobile ACP agent availability checks with desktop via `core/acp/setup.py` (`evaluate_availability`).
- **iOS (`ios/`, source only): desktop session Agent/Model/Thinking controls and inline approvals.**
  - Upgraded `DesktopSessionView`, `DesktopView`, `DesktopHandoffSheet`, `DesktopTaskView`, `DesktopLink`, and `DesktopEventStream` to support switching desktop agents (including ACP), models, and thinking levels directly inside a session, along with live inline banners for pending tool confirmations and user input prompts.

### Improved

- **Frontend chat rendering, interaction ergonomics & workspace panels.**
  - Scoped assistant message action bars (`Copy` / `Retry` / `Branch`) strictly to the end of each completed turn (with `Retry` on the latest turn and errors), localized labels, and moved the Jump-to-bottom button out of scroll flow.
  - Replaced raw character counts on thinking blocks with script-aware unit counting (`textMetrics.ts`: CJK characters vs. Latin words with explicit units) and distinguished live `Thinking…` (streaming spinner) from completed `Thought process` blocks.
  - Enhanced `CodeBlock` (long-block collapse & double-`<code>` fix), `RichMarkdown` (scrollable tables & image lightbox), `ToolResultRender` (vertical mobile diffs & expandable truncation), `ChatInput` (attachment-only send, per-session drafts, IME composition guards), `SessionList` (search/IME/touch-menu fixes), `ModelSelector` / `AcpModelPicker`, and `MessageItem` (tool/thinking status indicators & chevrons).
  - Consolidated global SSE into a single `WorkStatusProvider` stream, added SSE error/reconnect catch-up (`useSSE`), and refreshed titles live via `session_updated`.
  - Upgraded workspace & settings UI: resizable Work-mode chat sidebar, multi-tab `CodePanel` without remounting, in-place `FileTree` refresh & `ConfirmDialog`, deduped `DocumentPanel` Work-mode header & busy-pause polling, URL hash navigation sync, removal of retired `gemini-subscription` OAuth UI from `ProviderPanel`, and modal/error-state polish across `SettingsPage`, `AgentsPage`, `MemoryPage`, `UsagePage`, `CalendarPage`, `PetsSettingsPanel`, and `MobileConsole`.
- **ACP permission details and GPT-6 model catalogue updates.**
  - Extracted `CommandLine` / `path` from ACP `rawInput` in `core/acp/permission.py` so approval prompts display exact commands and target files.
  - Updated ChatGPT Plus fallback model slugs (`gpt-6.3-astra`, `gpt-6.2-sol`, `gpt-6.2-astra`) and 872K context limits in `core/provider_store.py` and `core/agent/token_limits.py`.

### Fixed

- **Backend SSE delivery, abort persistence, scheduler finalization & API edge cases.**
  - Fixed `/events/global` 120s active-stream eviction, expanded critical SSE event types so structural/lifecycle events are never dropped, and stopped evicting live queues on overflow.
  - Serialized concurrent prompt startups with `_session_locks`, finalized message persistence before emitting `AGENT_END`, preserved partial assistant text/reasoning on `asyncio.CancelledError`, expired timed-out confirm/input requests via `REQUEST_RESOLVED` with full `USER_INPUT_REQUEST` metadata, upgraded fallback session titles cleanly, and moved FTS indexing out of the flush hot path.
  - Fixed `SchedulerService` never emitting terminal `AGENT_END` / `AGENT_ERROR` events (including 600s timeouts) so scheduled runs no longer linger as phantom `running` rows; improved `recover_interrupted_state()` to borrow completed sibling task summaries for mobile handoff outer tracking tasks instead of mislabeling delivered work as failed.
  - Fixed `PATCH /providers/{name}` early-return bug, `POST /sessions/{id}/compress` SSE/session_id handling, `/files/download` null-payload & revoked-device checks with threaded uploads, and added `limit`/`offset` pagination to `GET /sessions`.

---

## [0.20.7] — Fix event-loop stalls & HTTP connection starvation, plus iOS UX overhaul (2026-12-10)

### Fixed

- **Eliminated recurring 15–17s backend event-loop stalls during background memory compaction.**
  - Offloaded the $O(N^2)$ pairwise similarity scan in `core/memory_batch_merge.py` (`_find_candidate_pairs`) to `asyncio.to_thread()` with scope pre-grouping, reused `SequenceMatcher.set_seq2()`, and mathematical length-ratio / `quick_ratio()` upper-bound pruning — cutting ~650-memory scans from ~15s on the main loop to <0.7s off-loop.
  - Hardened `_recall_without_embeddings()` and batch merge decision parsing against `content=None` reasoning-only responses, raised default `max_tokens` to 4000 to avoid JSON truncation on thinking models, and normalized reversed `[b, a]` supplied candidate pairs while keeping strict rejection of unsupplied IDs.
  - Added a 10-minute failure cooldown (`COMPACTION_FAILURE_COOLDOWN_SECONDS`) to `schedule_compaction()` in `core/memory_compaction.py` so consolidation errors cannot trigger endless retry loops on every memory write.
- **Removed remaining backend event-loop blockers and slow-subprocess leaks.**
  - Moved `/api/files/tree` directory traversal to `asyncio.to_thread()` using `os.scandir()`, skipping eager depth-2 recursion into heavy directories (`node_modules`, `build`, `dist`, etc.) with a per-directory cap; offloaded `/api/files/read` and `delete_entry` filesystem I/O to worker threads.
  - Guaranteed `git` subprocess termination and reaping on timeout/cancellation in `/api/files/git-status` and `/api/files/git-diff`.
  - Offloaded `web_scrape` HTML extraction (`Scrapling` / `lxml`) and email `test_connection` IMAP/SMTP socket checks to `asyncio.to_thread()`.
  - Added a 120s TTL cache with in-flight singleflight coalescing on `GET /api/providers/{name}/models` (invalidated on provider mutations) so window-focus refreshes do not block the connection pool.
- **Prevented Electron / Chromium HTTP/1.1 6-connection pool starvation on session & workspace switches.**
  - Fixed `FileBrowser` mounting both desktop and mobile trees simultaneously (which previously doubled `/api/files/git-status` and `/api/sessions/{id}/molts` requests on every switch), skipped `/api/files/tree` fetches while collapsed, and wired `AbortController` cancellation across `FileBrowser`, `GitChanges`, and `MoltTimeline`.
  - Added in-flight guards / hidden-tab pauses across `WorkspaceSwitcher`, `useChatState`, `DesktopPet`, `ChatPage` (ACP catalogue refresh), `useModelSelector`, and `BackgroundTasks` to prevent request pile-ups during transient slowness.

### Improved

- **iOS (`ios/`, source only): chat UI, skills workbench, desktop/today/notes/memory UX & search overhaul.**
  - Reworked `ChatView`, `MarkdownMessageView`, `SkillsPanelView`, `DesktopSessionView`, `TodayView`, `NotesPanelView`, `MemoryPanelView`, `SettingsView`, and global search, along with `AgentCore` (`SkillRuntime`, `SkillStore`, `ChatViewModel`) and `ProviderKit` (`AnthropicAdapter`, `ChatCompletionsAdapter`, `SSEParser`, `KeychainCredentials`).

---

## [0.20.6] — ACP native image forwarding, Google account verification flow & iOS fixes (2026-12-09)

### Added

- **ACP conversation native image forwarding (with local-path fallback).**
  - When chatting with an external ACP agent (such as Antigravity) that advertises `agentCapabilities.promptCapabilities.image`, pasted/uploaded screenshots (`req.images`) and local image paths in the prompt are now encoded as standard ACP `{"type": "image", "mimeType", "data"}` blocks (up to 15 MB inline) and sent directly with `session/prompt`, so the agent sees images on the first turn without extra file-read calls.
  - When an external agent does not advertise image capability (or an image exceeds the inline cap), CrabAgent appends the saved temporary `file_path` to the prompt text so the agent can still read it. Non-resumed transcript replay also preserves `[图片: <file_path>]` markers for prior multimodal turns.
- **Antigravity ACP Google account verification guidance (`verification_required`).**
  - Detects Google account verification challenges returned by `agy usage`, strictly validates that any surfaced verification link matches the official `accounts.google.com/v3/signin/continue` flow (never persisted; returned with `Cache-Control: no-store`), and exposes `availability: "verification_required"` on agent status and model catalogue endpoints.
  - Chat `AcpModelPicker` displays a direct **Verify Google Account** action that opens the Antigravity settings panel on `AgentsPage` to complete verification and re-check the connection.

### Fixed

- **iOS (`ios/`, source only): skill script argument hints and prompt guardrails.**
  - Rewrote `SkillPackageStore.argumentHint(_:)` to parse multi-line `parser.add_argument(...)` calls (e.g. `data-analytics`'s `--tenant` / `--list-tenants`), short-before-long flags, and comments while stopping at keyword arguments (`help=...`) so flags mentioned in doc/help text are never misread.
  - Tightened `run_skill_script` tool and system prompt instructions so models pass only declared arguments and do not invent flags such as `--check`.
- **iOS (`ios/`, source only): Briefing sheet Close button.**
  - `BriefingCard` now dismisses the sheet via `@Environment(\.dismiss)` while `RootView` clears `BriefingStore` in `.sheet(..., onDismiss:)`, fixing the bug where tapping "关闭" cleared the top local event card while leaving the sheet stuck open.

---

## [0.20.5] — Full-stack performance & anti-jank optimization (2026-12-08)

### Performance

- **SSE & network responsiveness.**
  - Fixed a 0–3s stall when delivering critical cards (`tool_confirm_request`, `user_input_request`, `memory_references`) on an idle stream: `serve/api/event.py` now waits concurrently on both `critical_queue` and `stream_queue` with zero message loss instead of blocking in `wait_for(stream_queue.get(), timeout=3.0)`.
  - Stopped broadcasting high-frequency streaming deltas (`text_delta`, `thinking_delta`, `sub_agent_text_delta`, `compress_delta`, `bash_output`, `doc_op_delta`, `doc_op_preview`) to `/api/events/global`, preventing global SSE queue saturation and cross-window churn.
  - Deduplicated per-window global SSE connections into a shared reference-counted singleton (`connectGlobalSSE`), and moved `WorkStatusProvider` out of the desktop pet window and login page — freeing HTTP/1.1 connection pool slots in Electron.
  - Subscribed `_sse_forward` first on `EventBus` (`prepend=True`) so streaming tokens and UI events are forwarded ahead of database persistence/recorder listeners.
- **Frontend rendering, streaming & typing smoothness.**
  - Restored `React.memo` effectiveness on `MessageItem`: memoized callbacks in `ChatPage`, switched `ChatPanel` tool pairing from $O(N^2)$ to $O(N)$ with `WeakMap`-stabilized tuple references, cached `citationsByMessage` by structural signature (`citationsSignature`), hoisted `ExecutionTreeToggle`, and stopped the 300ms sub-agent polling interval for completed historical sub-agent cards.
  - Eliminated idle full-tree re-renders caused by `/health` (3s) and `/agents/monitor` (5s) polling: state updates now skip unchanged values, `/health` stops polling after startup grace once FTS is idle, and background polls pause while the tab is hidden.
  - Skipped synchronous `rehype-highlight` tokenization during streaming (`isStreaming === true`) in `RichMarkdown` (hoisting plugin arrays and wrapping in `React.memo`), running full syntax highlighting once streaming completes.
  - Fixed `sseEventToMessages` cloning the `messages` array on unhandled SSE events and added `compress_delta` to `createStreamEventBatcher`.
  - Replaced $O(N^2)$ slice-based ANSI/OSC parsing in `terminalOutput` with linear sticky/indexed regexes and an $O(1)$ fast path for plain text.
  - Eliminated per-keystroke forced synchronous layout reflow in `Textarea` (`autoGrow` now coalesces via `requestAnimationFrame` and only resets height when shrinking), coalesced `ChatPanel` auto-scroll / `ResizeObserver` into a single `rAF`, and scoped `background-attachment: fixed` strictly to `html[data-custom-bg="true"]` while removing global `text-rendering: optimizeLegibility`.
- **Electron main process.**
  - Replaced per-line synchronous `fs.appendFileSync` on Python stdout/stderr with batched async log writes (flushed synchronously on quit) and debounced main-window `resize`/`move` state writes (`window-state.json`).
- **Backend SQLite, caching & event-loop offloading.**
  - Added per-connection SQLite `connect` PRAGMAs (`synchronous=NORMAL`, `cache_size=-32000`, `temp_store=MEMORY`, `busy_timeout=30000`) and 9 composite indexes across `messages`, `conversations`, `token_usage`, `agent_runs`, `background_start_commands`, and `tasks`.
  - Batched `PersistenceListener._flush()` into a single `commit()` per batch (`save_message(..., commit=False)`), and throttled paired mobile device `last_used_at` writes to once every 60s while preserving per-request revocation checks.
  - Added in-memory caching for encryption key / `Fernet`, 5s mtime throttling for `i18n._load()`, single-copy `ToolRegistry.tool_defs()`, and mtime-keyed caching + `asyncio.to_thread` offloading for `discover_skills()`.
  - Offloaded `SessionMemory._ranked()` (`jieba` tokenization, corpus DF, candidate scoring, with `_query_word_order` hoisted out of the candidate loop), memory vector cosine scoring (plus bulk `access_count` `UPDATE`), and FTS query segmentation to `asyncio.to_thread`; skipped redundant full-table `LIKE '%q%'` scans when FTS5 already fills `limit` distinct sessions.

### Improved

- **Chat stats bar live refresh:** Refreshes on usage and turn-completion events with debouncing instead of lagging behind until turn end.
- **iOS (`ios/`, source only):** Multi-day schedule support, inline approvals with skill trust, and relaxed run limits.

---

## [0.20.4] — On-device skill scripts on iOS, Antigravity usage accounting fix (2026-12-07)

### Added

- **iOS: run a skill's own Python scripts on the device, with no Mac online.** The iPhone app embeds CPython 3.13. When a skill says to run `python3 scripts/xxx.py`, the new `run_skill_script` tool runs it on the device and returns the output (user approval required). The model picks from entry points discovered on disk; it cannot supply a path or a shell command. Arguments are passed straight to `sys.argv` as an array. A script that exceeds its timeout is interrupted and the interpreter recovers; runs are serialised within the process.
  - First verified with `data-analytics`: unmodified scripts in the simulator reached the business API, listed 10 data models, pulled monthly collections and computed month-over-month growth with the original calculator, returning the same rows as the same scripts on macOS.
  - `pydantic-core` has no iOS wheels on PyPI, so `ios/scripts/prepare_python.sh` cross-compiles it with `maturin` and packages it with 21 pure-Python dependencies. `mcp` is pinned to `1.9.4`: newer releases validate tool schemas strictly and reject this server's response, where `required` is an array.
  - Packaging is done by the "Process Python libraries" build phase in `project.yml` (BeeWare's `utils.sh`): it copies the stdlib into the bundle and repacks native extensions as frameworks. The phase runs before Xcode copies resources, so it copies the dependencies itself. Builds without the prepared runtime keep working and simply do not offer the tool.
- **Skill bundle sync.** The Mac gains `GET /api/settings/skills/{name}/bundle`, which packs a skill directory as an uncompressed tar. The iPhone downloads the full package when syncing skills, including `SKILL.md`, `scripts/`, `references/` and the skill's own config. **Note: `api_config.json` and `.env` inside the skill directory are exported to the paired phone** — this is deliberate, because otherwise skills could not work while the Mac is off. The endpoint requires login and only moves data between the user's own devices; logs, caches and version-control files are never exported. If a bundle carries no `api_config.json`, the copy already on the phone is kept.

### Fixed

- **Antigravity conversations showed cumulative call volume as "context used".** Every step's tokens were summed, so a twenty-step turn reached millions while the model's window was far from full. The value now comes from the actual context occupancy reported by `usage_update` (`used / size`), falling back to the cumulative figure only when a turn emitted no usage updates. `AGENT_START` carries the model actually in effect for the turn, and the run record stores it.
- **A multi-step Antigravity turn counted as one call.** Call counts and per-call averages on the usage page now reflect real internal steps (`token_usage.call_count`) instead of recording a twenty-step turn as 1. The normal chat loop still reports 1.
- **The chat stats bar lagged one step behind at the end of a turn.** Token usage is now written to the database before `AGENT_END`, so the row is there when the frontend receives the event.

### Changed

- **iOS: reasoning, intermediate remarks and tool calls within one reply are shown in chronological order.** A multi-step task used to keep only the last reasoning block and overwrite the rest. Every step now lands in a tappable timeline.
- **iOS: the desktop link fails over between addresses.** When the Tailscale address is unreachable or times out, `DesktopLink` GET requests retry against another saved address (for example the LAN one). An older desktop without `/bundle` answers with the frontend page (200 plus HTML); that is now reported as an error instead of being treated as a corrupt skill bundle.

---

## [0.20.3] — Memory recall quality, iOS settings rework, Antigravity quota badge (2026-12-05)

### Fixed

- **Antigravity model picker showed the wrong quota.** The collapsed badge took the lowest remaining percentage across *all* quota pools, so selecting a Claude or GPT model still displayed Gemini's number (82% next to "Claude Opus 5.5" while the Claude+GPT pool sat at 100%). The badge now reads the pool the selected model draws from (`Gemini Models` vs `Claude and GPT models`, matched by model family), its tooltip names the pool and the window (weekly / five-hour) with the reset time, and every row in the dropdown shows that model's own pool minimum so the pressure is visible before switching. Covered by `AcpModelPicker.test.tsx`.
- **Pairing codes advertised nothing without Tailscale.** A phone on the same Wi-Fi could not pair unless a Tailscale address had been configured first. The pairing code and the redeem response now append the Mac's live LAN address (`http://<lan-ip>:<port>`) as a fallback server URL; the iOS client probes every candidate with `/health` in parallel and fails over automatically when the network changes. `tests/test_mobile_link.py` pins the LAN probe so it no longer depends on the host's network.
- Memory recall no longer mixes embeddings from different models: rows embedded by a previous `CRAB_MEMORY_EMBEDDING_MODEL` are ignored by the vector channel and re-embedded by the startup backfill, and vectors of a different dimension are skipped instead of producing a bogus similarity.
- Cross-workspace memories need a higher cosine margin before they can enter through the vector channel, and topic-less acknowledgements ("好的", "不用。") skip the vector channel entirely. Keyword-only matches fill the remaining slots after high-similarity vector hits rather than displacing them.
- The memory page creates `agent_lesson` / `user_preference` rows with the right memory type per tab instead of always writing `team`, and the receipts strip accepts both the rich `{key, summary, memory_type}` shape and legacy bare keys.

### Changed

- **Embedding model switched to `BAAI/bge-small-zh-v1.5`** (512-dim, ~95 MB; previously `paraphrase-multilingual-MiniLM-L12-v2`, 384-dim). Chinese retrieval is noticeably better; `memory_vector_threshold` is recalibrated to 0.58 because bge cosine scores sit ~0.12 higher. Configurable via `CRAB_MEMORY_EMBEDDING_MODEL`. The model loads offline-first, falls back to `hf-mirror.com` when the default Hugging Face endpoint fails and `HF_ENDPOINT` is not set, and **never blocks a chat turn**: hot paths return `None` (keyword recall) while a single background task downloads the model, with a cooldown on repeated failures instead of locking the process out.
- Memory compaction runs in the background once the user reaches the high-water mark, so multi-round semantic consolidation no longer stalls the turn that saved the memory.
- Automatically extracted preferences are merged conservatively: a similarity floor (0.72) *and* an explicit model decision are both required, and the merge fails closed.

### Added

- **iOS: redesigned Settings** (`ios/`, source only — not part of the pip package). One screen with the live connection status up top (Mac online / connecting / paired), provider and desktop link entries, and secondary preferences tucked into subpages: sharing ("open the app after sharing"), the assistant name with the Siri shortcut guide, and per-kind suggestion toggles (event / follow-up / memory inbox) with a debug status. The four former inline sections (`AssistantNameSection`, `ShareSettingsSection`, `SuggestionSettingsSection`, `ShortcutGuide`) are folded into `SettingsView.swift`.
- **iOS: skills panel and `skill` / `create_skill` tools.** A `SkillStore` reads and writes standard `SKILL.md` files (YAML frontmatter + Markdown, compatible with the desktop `core/agent/skill/loader.py`). The read-only `skill` tool lists the available skills and loads one on demand (no approval); `create_skill` saves or updates a skill and requires user approval.
- **iOS: local-network pairing.** `NSLocalNetworkUsageDescription` and `NSAllowsLocalNetworking` are declared so the app can reach a Mac on the same Wi-Fi; `DesktopLink` stores every known address (Tailscale HTTPS + LAN HTTP) and switches to whichever answers `/health`.

---

## [0.20.2] — iOS companion upgrade, Antigravity stream clean-up (2026-12-05)

### Fixed

- **Antigravity tool cards showed raw JSON as their title.** agy fills a tool call's `title` with a plain description for ordinary tools, but for its own orchestration tools it serialises the whole task list instead — the card header read `tool [{"status":"done","title":"Reproduce web` and was cut off mid-string. A title that parses as JSON is now reduced to its sub-task names (`Reproduce web crash / Fix it`, long lists folded to `+N`); every other title is untouched. Applies to both the conversation and the delegation path, and to the persisted rows so the card reads the same after a reload.
- **Antigravity replies stuttered across tool cards.** agy sometimes announces a half sentence, dispatches a sub-task in between, and then says the whole sentence again — the chat showed "Swift 全部" followed by "Swift 全部 118 个测试通过…". When a new text bubble *starts with* the whole previous bubble (and that one is long enough to be a half sentence), the repeated prefix is dropped from the bubble's closing `TEXT_DONE` and from the stored message. A deliberate recap that is not a verbatim prefix is left alone.
- **Chat stats bar for external agents.** Antigravity reports context-window occupancy while the turn runs and only persists usage when it ends, so the bar stayed empty throughout a long turn. It now shows the live occupancy mid-turn (labelled as such) and the real totals once the turn ends.
- Tool card headers for external agents show a verb plus the step (`run`, `read`, `edit`…) instead of agy's internal `execute:…`; agy's machinery flags (`BypassSandbox`, `WaitMsBeforeAsync`, `Cwd`…) no longer leak into the header as a bare "true". Long results collapse behind "Show all N lines".
- **Web search bypassed the proxy for the wrong host.** The category proxy was applied to every search, including a SearXNG instance on `localhost` / `127.0.0.1` — which a proxy cannot reach. Loopback SearXNG URLs now connect directly; remote ones keep the proxy. The SearXNG → DuckDuckGo fallback moved into a reusable `search_web_results()` (used by the mobile search proxy), with a shorter connect timeout.

### Added

- **iOS companion upgrade** (`ios/`, source only — not part of the pip package):
  - **Richer chat**: a block-level Markdown renderer (headings, lists, tables, fenced code with copy, blockquotes), image attachments (downscaled, EXIF/GPS stripped), a local context-window budget with rolling summarisation so a long conversation never hits a context-length error, and a typed SSE stream from the desktop (`/api/events`) for live task progress.
  - **Notes, briefings, search**: a first-class Notes manager; a morning briefing that correlates schedule, todos and recent notes into ≤ 3 actionable insights; a weekly review in Markdown; hybrid web search that uses the paired desktop's SearXNG first and falls back to on-device search; Spotlight indexing for notes and archived summaries (never for raw chats or memories).
  - **Documents**: a system document scanner that combines pages into a PDF for OCR, on-device text extraction from `.docx` / `.xlsx`, Quick Look previews, and `CFBundleDocumentTypes` registration so Word / Excel files can be opened with the app from Files.
  - **Settings**: usage statistics by day and model (local accounting only) and a diagnostics screen with SQLite / FTS metrics, container footprint, index rebuild and a sanitised report (no keys, tokens, memories or chat bodies). A privacy manifest (`PrivacyInfo.xcprivacy`) is bundled.
  - **Widgets**: a Live Activity for desktop tasks and home / lock-screen widgets for todos and the assistant.
  - **Providers**: an Anthropic adapter (`/v1/messages`) and model discovery; the provider catalog contract gains `protocol`, `preset_models`, `supports_vision` and `supports_reasoning_effort`.
  - `scripts/build_ios_archive.sh` runs the catalog contract check, the Swift package tests, `xcodegen` and a Release `xcarchive` for TestFlight.
- **Mobile companion endpoints** for the iOS app (desktop side): `GET /api/mobile/capabilities` (workspaces, agents with ACP readiness, feature flags), `POST /api/mobile/web-search` and `/api/mobile/web-fetch` (private hosts blocked), and `POST /api/memory/sync` (bidirectional incremental memory sync with conflict detection). Handoff accepts an optional workspace (default or a known user workspace only — arbitrary directories are refused) and a desktop agent / model. Device-scoped tokens are rejected on the next request after the device is revoked. Covered by `tests/test_mobile_link.py`.

---

## [0.20.1] — Agent team: own vs. external, fix the silent permission denial (2026-12-05)

### Fixed

- **Antigravity commands were refused with no approval card.** `AgentContext.confirm()` takes `(tool_name, args)` and reads the origin from its own metadata; the permission bridge passed a third positional argument whenever an origin existed, so every request raised `TypeError` — which was swallowed into a denial. The user saw "permission check failed" and the turn ended, with no card ever rendered. The bridge now honours the confirm channel's real arity, and a failure in the bridge is logged instead of masquerading as a user denial.
- **`--sandbox` never reached existing installs.** The preset's launch arguments were read from the stored profile, so an upgrade that added `--sandbox` did nothing for anyone who already had the `antigravity` row (seeded with the older argv). The preset's arguments are now owned by the code, while a profile pointing at a different binary keeps its own — so tests can still substitute a stand-in.
- **Reported token counts were context occupancy, not cost.** agy's `totalTokens` is how full the context window is (accumulated history plus every file it read); it was shown as the turn's usage and written to `agent_runs.tokens_used`, which made a turn that spent a few thousand read as 815,510. Both conversation and delegation paths now report `inputTokens + outputTokens` (cached counted once).
- **External agents were missing from token usage.** The ACP path never wrote `token_usage`, so the chat stats bar rendered empty and the usage page had no external-agent rows. Each ACP turn now emits a usage record through the same pipeline as the LLM loop, labelled with `agent_name` and `provider="antigravity-acp"`.
- Selecting an external agent no longer shows the internal agent's model: the pickers keep separate state per runtime, and a stale provider model is never sent to an ACP agent. The Agent / model / effort dropdowns are now mutually exclusive, and the quota reset time no longer renders a literal `{time}`.
- The approval card no longer dumps the raw payload. It shows the command in a code block (with the bridge's duplicated tool name removed), collapses long commands, and keeps `tool_call_id` and friends behind a "Details" toggle.

### Added

- **Agent team split into own and external agents.** The Agents page groups them, and an external agent's availability is one of `disabled` / `missing_binary` / `unchecked` / `ready` / `auth_required` / `check_failed`. Only a `ready` agent appears in the chat picker, the delegate list and the team prompt; an unverified one is never probed and never starts a process.
- **Explicit connection check** (`POST /agents/{name}/acp/check`). It launches the agent's own binary briefly in an empty directory — no prompt, no `authenticate`, credentials untouched — and records the result bound to a launch fingerprint (resolved path, argv, file identity, env). Changing the command, the env or the session mode, replacing the binary, or disabling the agent invalidates the check. Existing sign-ins are reused, so upgrading never asks the user to log in again.
- **Custom external agents** for host administrators: an absolute executable path plus per-item args, no shell. Registered profiles are disabled and unverified until checked.
- **Session mode** per external agent (`default` / `accept-edits` / `auto`), chosen on the Agents page. It is a profile setting, not a per-call override, since it decides how much the agent does unasked. The preset now launches with `--sandbox`, so commands run inside agy's terminal sandbox; anything leaving it still comes back as an approval card.
- Approval is remembered per action kind for the rest of the session, matching how the built-in `bash` tool asks once and then trusts `approved_tools`. A denial is never remembered.

### Changed

- `AgentProfile` gains `acp_check` (via `ensure_column`); `GET /api/agents` returns `availability`, `is_preset` and a `launch` block (resolved argv, fingerprint, check status — env values are never echoed).
- The bundled `antigravity` profile is seeded **disabled** on new installs. Existing rows keep their enabled flag and sign-in.
- Background delegation refuses external agents unconditionally: nobody may be watching to approve a shell command.

---

## [0.20.0] — Antigravity as a conversational agent (ACP) (2026-12-04)

### Added

- **Antigravity (Gemini) as an agent you can pick in the chat header.** `agy acp` — Google's official Agent Client Protocol server — is launched as an unmodified child process over stdio JSON-RPC, so a subscription account can be used the way Google's terms allow (the same shape as Zed / JetBrains / Xcode): no OAuth token is ever read by CrabAgent and no Google endpoint is called. A new agent profile kind, `runtime="acp"`, can be delegated to like any other agent (`delegate_task(agent_name="antigravity", options={"model": "gemini-4-carbon", "thinking_level": "low"})`) **or selected in the chat header**, in which case the external agent owns the whole turn: it streams, asks for permission, edits files and resumes across turns (`session/resume`; the session id is stored on the conversation). The header's model and effort pickers switch to the agent's own catalogue (`agy models`), and the picker shows the account's remaining quota — weekly and five-hour windows per pool, with reset times — from `agy usage`. Agents marked `runtime="acp"` are badged **External · ACP** on the Agents page, where their default model and thinking level are editable.
- **Permission bridge.** The agent's `session/request_permission` calls are answered by the same confirmation card as every other tool: reads and searches are auto-allowed, edits and commands ask the user, and with no interactive channel (background execution) they are refused. Execution mode is pinned to `default` so the agent never skips the ask.
- Images the agent writes (`~/.gemini/antigravity-cli/brain/…`) are shown inline in the conversation: the path the agent reports is rewritten into a Markdown image served through the authenticated file API, so nothing is base64-encoded into the database.
- `GET /agents/acp/models` (catalogue + usage for the picker) and `GET /agents/acp/usage`.

### Fixed

- **ACP conversation mode: persisted turns now match the live stream.** All three symptoms shared one root cause — only `MESSAGE_CREATED` is persisted, while the bridge used to rely on `TEXT_DONE` / `TOOL_CALL` / `TOOL_RESULT` events, which render live but write nothing. Tool calls and results are now written as the same rows `run_agent` produces (an assistant row declaring the call, then a `tool` row per call), so cards survive a reload; text is closed with one `TEXT_DONE` per bubble instead of one for the whole turn (which made the frontend paint the full reply into every open bubble — the "reply doubles, then looks right after refresh" bug); image paths wrapped in backticks by the agent are unwrapped together with the backticks (the first attempt left the Markdown inside inline code, rendering as literal text). `TaskService` joins the per-segment assistant rows so task summaries still hold the whole turn.
- `create_session` / `duplicate_session` rolled back the request's DB session while binding a workspace (`BEGIN IMMEDIATE` for the write lock), expiring the cached `User` and making an immediate first prompt fail with `DetachedInstanceError`. Both now bind in their own session. Regression: `tests/test_session_binding_isolation.py`.

### Changed

- `AgentProfile` gains `runtime` and `runtime_config` (JSON: `command`, `args`, `default_model`, `thinking_level`, `env`); `conversations.agent_state` stores the external session id. Both added with `ensure_column`, no data migration.
- The `antigravity` profile is seeded on first start; it is disabled until the `agy` binary is found (`brew install --cask antigravity-cli`).

---

## [0.19.9] — iOS ↔ Desktop Link, Share Extension, OCR (2026-12-04)

### Added

- **Desktop ↔ iPhone link (F1).** The iPhone app can now pair with the desktop CrabAgent and hand work to it. Pairing is a one-time QR code (`crabagent://pair?code=…&server=…`) minted in the desktop's new **Settings → 手机联动** panel; the phone probes every address the code carries (Tailscale HTTPS first, then the LAN IP) and keeps the one that answers, so the user never chooses — it works on the same Wi-Fi without Tailscale and from anywhere with it. Desktop side: `POST /api/pairing/code`, `POST /api/pairing/redeem` (unauthenticated; the code is the credential, single-use, 10-minute expiry), `GET/DELETE /api/pairing/devices`. Device tokens are JWTs carrying a `dev` claim; `get_current_user` checks them **before** the 60-second user cache, so revoking a device takes effect on the very next request. `paired_devices` is a new table.
- **`handoff_to_desktop` tool on the phone.** The assistant decides when a request needs the computer — "look at the files on my Mac", "run this", "tidy that folder" — and calls the tool instead of answering "I can't see that". The desktop appears as an **inline card in the conversation** listing every paired computer; tapping one sends the work (no modal, no second sheet). One phone conversation maps to one desktop session, so repeated handoffs append rather than piling up sessions; the desktop agent's reply is read back and shown in the chat. The tool is only registered when a desktop is paired, and `list_documents` is only offered when the conversation actually has documents, so the model is never tempted by a tool that cannot help.
- **Share Extension (P3.4).** Share text, a PDF or an image from any app into CrabAgent; the extension writes to an App Group inbox and the main app imports it on next launch into its own conversation with the attachment ready. No model call on import.
- **On-device OCR.** Images and text-less PDF pages are recognised locally with Vision (zh-Hans + en-US), capped at 12 scanned pages per PDF; the recognised text is cached beside the snapshot so reopening a conversation does not re-run OCR.
- **Tailscale address auto-detection.** The 手机联动 panel reads the machine's MagicDNS name and LAN IP itself and pre-fills the address; `GET /api/tailscale/status` and `POST /api/tailscale/enable-serve` turn on `tailscale serve` end to end — opening Tailscale's consent page in the browser when the tailnet has not enabled Serve yet, then polling until it is applied. No terminal, no copy-paste.
- **Push deep links can target the native app.** "Open notification" in 手机推送 now chooses between the web console (default, unchanged for existing users) and the native app (`crabagent://task?id=…` / `?request=…`).

### Fixed

- A linked task no longer spins forever when the agent run dies before its first event (e.g. no provider configured): it is marked `failed` with the reason, so the phone shows why instead of an endless "in progress".
- The Tailscale CLI reports "not logged in" from a packaged-app backend because the GUI build needs a `TERM` in the environment to run headless; the probe now sets `TERM=dumb` for the child process.
- `tailscale serve` was pointed at `https+insecure://127.0.0.1:5210`, which 502s because the backend is plain HTTP. It now uses `http://`.
- The pairing QR was cropped (no `viewBox`, so CSS resizing clipped the three finder patterns); the SVG is now pure `viewBox` and the frontend also normalises SVGs from older backends.
- The QR scanner locked up after the first frame: a failed parse was memoised as "seen", and bindings written through a copied struct were never observed by SwiftUI. Both fixed; the scanner now reports permission/denied/no-camera states instead of showing a silent black box.
- `curl`-style `%`-encoding bug in the pairing payload when the server URL contains reserved characters.

### Changed

- `segno` is a new runtime dependency (QR generation).

---

## [0.19.8] — iOS Companion (Today / Reminders), Web Citations (2026-12-03)

### Added

- **CrabAgent iOS — a personal assistant app for iPhone (first public source drop, `ios/`).** A standalone Swift/SwiftUI app: the agent loop, tool registry, task/run/approval state machine and SQLite persistence run on the device, while the model is reached through the same provider catalog as desktop (API key or subscription; no Mac required). The default screen is **Today**: your calendar for the day (two on-device privacy tiers — busy blocks only, or titles/locations/attendees shown locally and marked privacy-sensitive), a one-tap **system reminder** (EventKit; works without a model), and **Continue working** (conversations you flagged for follow-up, completable with one tap). **Assistant** is the natural-language entry point: starter chips only fill the draft and never auto-send; memory (profile / state / episode / preference, with a pending inbox you confirm), artifacts with versions and share-sheet export, multi-conversation list, import of PDF/TXT/MD/CSV/JSON, and a real stop button. The model can call `list/read/search_document` (current conversation only) and `create_artifact` / `create_reminder`, both behind an L2 approval dialog; it never sees calendar data, reminders, paths, or other apps. `contracts/stream/tool_calls.json` is consumed by both the Python and Swift tool-call assemblers, and `contracts/provider/catalog.json` is exported from `PROVIDER_CATALOG` by `scripts/export_provider_catalog.py` (`--check` runs in CI). CI: `.github/workflows/ios.yml` (Swift package tests, contract parity, simulator build).
- **Web citations in chat.** `web_search` results are no longer truncated in the SSE tool preview, so the frontend can verify every `[source](url)` the model writes against the actual search results; citations render as a distinct link with the source title and snippet, and a citation whose URL was not in the results is not decorated as one. The system prompt carries the citation rule.
- `scripts/export_provider_catalog.py` — exports the desktop `PROVIDER_CATALOG` to the iOS contract file with explicit iOS eligibility/billing policy; `--check` fails CI when the desktop catalog changes without re-exporting.

### Changed

- iOS `MemoryStore` persists to an atomically written, protected `memories.json` instead of living in memory (previously a restart lost all memories while the extraction cursor still advanced, so they were never re-mined). A failed save does not advance the cursor.
- iOS personal context is injected only into the current request and is no longer stored inside the persisted transcript; legacy injected blocks are stripped when an old transcript is replayed.
- iOS `create_reminder` requires an explicit approval and shows the title plus local time; the model path never triggers a system permission prompt (an explanatory error is returned instead).

### Known issues

- `tests/test_background_group.py::test_validation_and_cancel` is flaky (a cancel-vs-spawn race in the background-group test; passes and fails on an unchanged checkout). Not addressed in this release.

---

## [0.19.7] — Session Menu: Rename / Pin / Archive / Duplicate (2026-12-02)

### Added
- **Per-session rename, pin, archive and duplicate.** Each sidebar row now collapses into a single "…" menu (rename, pin/unpin, archive/unarchive, duplicate, history-search toggle, delete) instead of several side-by-side hover icons; double-clicking the title enters inline rename (Enter commits, Escape cancels), and a manually chosen title is never overwritten by the automatic title generator. Pinned sessions always sort to the top with a pin marker; archived sessions are hidden from the list by default and surface in a collapsed "Archived" section at the bottom of the sidebar where they can be restored or deleted; archiving the currently open session moves you to the next one.
- **Duplicate a session** (`POST /sessions/{id}/duplicate`): copies the session settings (model, agent, workspace, system prompt) and clones every message of the **active branch** into a new session — `branch_id` is reset to `main`, the `parent_id` chain is rebuilt against the new message ids, and memory-injection anchors/snapshots follow along; the source session is untouched. With `deep=false` only the settings are copied.
- **Ordering and filtering are owned by the server**: `pinned DESC, updated_at DESC`, and `GET /sessions?include_archived=true` includes archived rows. The CLI gets the same ordering and archived-hiding without any change.

### Changed
- `conversations` gains `pinned`, `archived` and `title_source` (`""` / `auto` / `manual`) columns; `init_db()` migrates automatically and legacy rows with `title_source=""` behave as auto.
- `PATCH /sessions/{id}` accepts `pinned` and `archived`; titles are validated (empty or over 200 characters → 400, surrounding whitespace trimmed).
- `update_conversation` refuses automatic `title` writes (first-message fallback and the title middleware alike) once `title_source="manual"`; `title_middleware` additionally guards on `title_source`.
- The memory-anchor copy routine from `branch.py` moves to `serve/services/session_copy.py` and is shared by branch forking and cross-session duplication.

---

## [0.19.6] — Gemini Subscription Provider Withdrawn (2026-11-30)

### Removed

- **The Gemini subscription provider can no longer be added.** Google's Antigravity Terms of Service name "using third party software, tools, or services to access the Service … with Antigravity OAuth" as a breach of agreement, and Google began enforcing it against individual accounts in November 2026 (HTTP 403 "This service has been disabled in this account for violation of Terms of Service"). The suspension is account-level — the official Antigravity IDE is blocked as well — and Google grants each account a single appeal; a second suspension is permanent. A fresh install of the official Antigravity IDE reproduced the same 403 on the account that had only been used through CrabAgent, which confirmed the cause. The provider is therefore withdrawn from the catalog: it no longer appears in the "add provider" list and `POST /api/providers` answers 410 for it. The implementation (`core/gemini_subscription/`, the `/api/gemini/*` routes, the `loop.py` dispatch and the settings-panel OAuth block) is kept in place so that rows created by earlier versions keep rendering and can still be deleted. Use a Google AI Studio API key provider for Gemini models instead; that is the path Google itself recommends in the appeal form.

### Changed

- `POST /api/providers` now rejects provider types that are not in the catalog with a 400 instead of silently creating an API-key provider with the given name.

---

## [0.19.5] — Gemini Subscription Provider (Antigravity), Weekly Quota (2026-11-29)

### Added
- **Gemini subscription provider (`provider_type="gemini-subscription"`).** Use a personal Google AI Pro / Ultra account as an LLM provider without an API key. Google retired the Gemini CLI / Code Assist channel for individual tiers on 2026-06-18 (`SUBSCRIPTION_REQUIRED` on every request), so the provider speaks the **Antigravity** protocol: `daily-cloudcode-pa.googleapis.com/v1internal`, the Antigravity OAuth client (scope `aicode` is mandatory — without it `generateContent` answers 403), loopback redirect on `localhost:51121` with paste-the-code fallback, `ideType=ANTIGRAVITY`, the `antigravity/hub` user agent and the agent envelope (`requestType` / `requestId` / `request.sessionId` / `request.labels`). The whole stack lives in `core/gemini_subscription/` (`oauth.py` / `client.py` / `converter.py`) and bypasses litellm entirely; `loop.py`, `compress.py` and `semantic_summary.py` dispatch on `resolved_provider_type`. Endpoints: `/api/gemini/auth/{status,start,wait,exchange,logout}`, `/api/gemini/account`, `/api/gemini/models`. Settings → Providers gets a "Google account login" block, an account card with tier badge and quota bars, and the model picker lists the 15 base models with their thinking levels (the level is appended to the model id at request time because Antigravity bills each level separately).
- **Weekly and five-hour quota from `retrieveUserQuotaSummary`.** This is the RPC the Antigravity UI itself reads (found via the `Henrik-3/AntigravityQuota` extension, which calls it on the local language server; it is also exposed on the Cloud Code `v1internal` host). Google returns two groups — *Gemini Models* and *Claude and GPT models* — each with a `weekly` and a `5h` bucket; the settings panel shows one bar per (group, window) with its own countdown and Google's own description. `retrieveUserQuota` (the per-model × thinking-level buckets) is still fetched for the expandable detail list and is the fallback when the summary RPC is unavailable.
- **Quota pools are merged.** Live data showed the 41 fine-grained buckets are not independent quotas: the 32 Gemini buckets share one fraction and one reset time, the 7 third-party buckets share another. `group_quota_buckets` therefore folds by (pool, reset time) instead of by hard-coded model family, so the fallback view shows two rows rather than six.
- Scripts: `scripts/verify_gemini_stream_e2e.py` (live text / reasoning / tool-call / multi-turn check), `scripts/verify_gemini_subscription_e2e.py` (login error reaches the UI).

### Fixed
- **Gemini replies came back empty ("completed, 0 tokens, no error").** Four independent protocol bugs, every one reproduced against the live API and covered by a regression test:
  1. `streamGenerateContent` was requested without `?alt=sse`, so Google answered with a plain JSON array; the parser only looked for `data:` lines, found zero frames and the stream ended silently. The client now negotiates SSE, still accepts the JSON-array body, and raises on a non-JSON body instead of swallowing it.
  2. Antigravity wraps every frame as `{"response": {...}, "traceId": ...}`; the envelope is now unwrapped in one place (errors arrive as a one-element array `[{"error": {...}}]` and are unwrapped the same way — previously the 404 handler itself crashed with `AttributeError`, which surfaced as *no error at all* in the UI).
  3. Levelled models reject bare ids (`gemini-4-neon` → 404, `gemini-4-neon-medium` → 200). `resolve_model_id` now appends the default level when `reasoning_effort` is missing, and a 404 explains itself.
  4. Gemini 4 requires the `thoughtSignature` that accompanied a `functionCall` to be echoed on the next turn (400 otherwise, i.e. the second turn of any tool call failed). The converter records the real signature by call id and puts it back on the *part*; when it cannot be found (history replayed from the DB, ids rewritten by compression) it falls back to Google's documented `skip_thought_signature_validator`.
  Usage is now taken from the *last* frame (Antigravity repeats `usageMetadata` with running totals; the first frame under-counts).

### Changed
- `GEMINI_MODEL_LEVELS` registry (15 base models), `DEFAULT_GEMINI_SUBSCRIPTION_MODEL = gemini-3.8-flash`; the `/v1/models` entry always carries `reasoning_efforts` (empty list = no levels) so the picker can disable the effort button instead of guessing low/medium/high.
- `build_litellm_params` returns `{}` for the subscription provider (it resolves its own proxy); pre-flight login failures are emitted as `AGENT_ERROR` events before raising so the UI shows them.

### Tests
- New `tests/test_gemini_subscription.py` (84): OAuth PKCE / loopback / token file, Antigravity envelope, request building (tool turns, images, schema sanitising, effort folding), SSE and JSON-array parsing, envelope unwrapping, 404 list body, `thoughtSignature` round-trip and fallback, usage last-frame, quota pool folding, `retrieveUserQuotaSummary` parsing / projection / fallback.

---

## [0.19.4] — Collaboration Browser & macOS Control: No More False "Observe Again" (2026-11-26)

### Fixed
- **Collaboration browser no longer reports `STALE_PAGE` right after a successful observe.** Three independent causes, all reproduced on airchina.com.cn before the fix and gone after (6/6 observe→act pairs succeed, verified on the packaged app):
  1. *Every loading signal bumped `page_version`.* Heavy SPA sites fetch carousel images, analytics beacons and lazy fragments for minutes; each one fired `did-start-loading` / `did-navigate-in-page` and invalidated the observation before the model could act (observed: `page_version 5 → 7` within one observe/act pair). Only a real document navigation (`did-navigate`, or `did-start-loading` while the main frame is loading) invalidates now; hash / `replaceState` / title / subresource events are state updates only.
  2. *Hash routes counted as navigation.* SPA `history.replaceState('#/step2')` changed `webContents.getURL()`, so the recorded URL never matched even though the DOM was untouched. URL comparison now ignores the hash (`comparableUrl`); per-element fingerprint checks before dispatch still catch a route swap that rebuilt the DOM, and a real navigation still fails with `STALE_PAGE`.
  3. *First action after switching to the browser page always failed.* The view moving from the background window (1200×800) to the visible one (1114×782) updates `view.getBounds()` immediately but the renderer's `innerWidth/innerHeight` ~100 ms later; the strict equality check in `requireCurrentPageVersion` and the post-screenshot viewport check both hit that window. Viewport comparison is now renderer-vs-renderer with a 4 px tolerance, and `observe` waits briefly only when bounds and renderer disagree.
- **macOS control: `macos_click` → `macos_type` no longer fails with `STALE_OBSERVATION`.** `_input_preconditions` consumed the observation after *every* input action, so the common "click the field, then type" pair always broke on the second call (a dedicated `macos_click_and_type` compound tool existed only to work around this). Typing, key presses and scrolling do not depend on element coordinates, so they keep the observation alive within the 30 s TTL; coordinate actions still spend it — marked `coordinate_spent`, a second coordinate click requires a fresh observe, and the helper still enforces allowlist / frontmost / secure-input on every call. Verified end to end on the packaged app against Console: `macos_click(1156, 206)` → `macos_type("凭证诊断代码")` → screenshot shows the text in the search field.
- **Stale / coordination errors no longer trip the 3-strike breaker.** `STALE_PAGE`, `STALE_OBSERVATION`, `WINDOW_NOT_FRONTMOST`, `WINDOW_NOT_FOUND`, `APP_NOT_ALLOWLISTED` and helper `ok:false` coordination replies were counted as failures; three in a row locked the browser or macOS session with `BUDGET_EXCEEDED` for good, so the "observe again" loop could never recover. They are now treated like `TASK_MISMATCH` / `STOPPED`: recoverable, not counted. Genuine action failures still count.
- **`observation_id` mix-ups are actionable.** Models regularly passed `page_version` where `observation_id` was expected because the UUID was buried under the long element list. `computer_observe` now leads with `observation_id` / `page_version` / `url` / `title`, the current `page_version` is accepted as an alias for the id, and a genuine mismatch reports the current id and version instead of a bare "call computer_observe again". `computer_observe` also drops a dead observation id when the Bridge rejects it.

### Changed
- **Background executor lock is cross-platform.** `_claim_executor` used `fcntl.flock` unconditionally, which does not exist on Windows; the lock now uses `msvcrt.locking` on the first byte on Windows and `fcntl.flock` elsewhere, with the errno mapping kept (`EACCES` / `EAGAIN` / `EDEADLK` → "owned by another process").
- Tool descriptions for `macos_click` / `macos_type` now state which actions spend the observation and which may follow directly, so the model does not insert unnecessary re-observes.

### Tests
- New `electron/test/computer-stale-regression.js` (headless, isolated profile): SPA background noise must not bump `page_version`, an action after hash changes must succeed, a real navigation must still be `STALE_PAGE`.
- `electron/test/computer-integration.js` gains the same assertions inside the existing fixture run.
- `tests/test_computer_tools.py` +4 (page_version alias, stale does not trip breaker, observe stale drops id, identifiers first); `tests/test_macos_computer_tools.py` +2 (separate click→type→key→scroll without re-observe, stale does not trip breaker).

---

## [0.19.3] — Sub-agent Permission Bubbling, Non-abandonable Goals, Richer ask_question (2026-11-26)

### Added
- **Sub-agent permission bubbling.** A synchronously delegated sub-agent now inherits the parent conversation's confirm and ask channels: when it calls a confirmation-gated tool, the approval card appears in the parent conversation labelled "from Code Expert", and the sub-agent continues once approved. Previously the sub-agent's `confirm_callback` was `None`, and `registry.execute` treats that as "no channel → allow" — so the same coder profile asked once in the main conversation but wrote silently as a sub-agent. Background sub-agents are unchanged (their tool pool already excludes confirmation-gated tools). `AgentContext` gained `confirm()` / `ask()` entry points that inspect the callback's arity statically: serve callbacks take `origin`, legacy CLI callbacks degrade automatically. No try/except `TypeError` probing — a `TypeError` raised *inside* a callback would otherwise be mistaken for an arity mismatch and re-prompt.
- **`ask_question` gains a recommended answer and a title.** New `recommended` (must be one of `options`; dropped otherwise) and `header` (card title). The UI moves the recommended option first with a brand-coloured border and a "Recommended" badge; `header` renders as a small caption for navigating multi-question interviews. The tool description now says "one question at a time, 3–4 options each, next question depends on the answer", so the agent can run a continuous interview without a new mode. Sub-agents can ask too (`ask_question` removed from `_DELEGATION_TOOLS`).

### Changed
- **Goals can no longer be paused or prematurely abandoned by the agent.** `update_goal` exposes only `complete` / `unmet` to the agent; `paused` / `active` are rejected with "pausing is a user action". Declaring `unmet` on an `auto_continue` goal before turn 2 is blocked with a nudge to try a workaround or call `ask_question` — the goal stays active while waiting. Previously the agent could escape forced continuation by calling `paused`. `_goal_status_updated` is now set only after success, otherwise the soft guard's rejection would skip the finalization checkpoint.
- **Goal continuation prompt is now an audit.** Instead of "continue from the latest checkpoint", the agent must first map every success criterion to concrete evidence (file paths / test output / command results), then decide between `complete` and continuing; steps that already have evidence must not be repeated. The system prompt adds "effort ≠ completion", "ask_question instead of unmet when you need something", and "do not pause the goal yourself".

---

## [0.19.2] — Relevance-Only Memory & Reasoning Persistence (2026-11-25)

### Fixed
- **Thinking no longer persisted as the reply body.** When a model emits reasoning *and* a tool call but no prose (glm-5.4 does this on most intermediate turns), the loop treated the empty content as a "reasoning-only reply", moved the thinking into `content` and skipped `reasoning_content`. The chat showed the thinking block live, then re-rendered it as a normal assistant message after reload. The fallback now applies only to a final turn without tool calls.

### Changed
- **No memory is injected unconditionally any more.** `recall_policy=always` is retired: the resident slot in `session_memory.py`, the fixed "team knowledge" block in `agents.py`, and the `always` default for `convention` / `decision` entries in `memory_save` are gone. Every memory is recalled on relevance alone; `scope` (global / workspace / agent) only decides visibility. Knowledge that must be known on every turn belongs in the workspace `AGENTS.md`, which is user-visible and editable.
- **Per-session recall de-duplication.** `SessionMemory.prepare()` adds admitted snapshots to `excluded`, so the same memory is not injected twice within one session; a new session recalls afresh.
- Memory reference cards are a single line (type badge + digest, key in the tooltip); the resident marker is removed since nothing is resident.

---

## [0.19.1] — Memory Recall Hardening (2026-11-24)

### Changed
- **Auto-recall matching rewritten.** Chinese queries are now segmented with jieba into whole words instead of a sliding-window bigram, which removed the cross-word fragments ("个文", "建一", "能用") that matched almost anything. A single distinctive word ("大屏") is now enough to recall, where the old "two overlapping bigrams" rule dropped it.
- **Corpus-level generic-word filter.** A word appearing in a corpus-dependent share of visible memories ("可能", "文件") is treated as generic and can no longer trigger a recall on its own. The threshold scales with the corpus (`df/N`, floored and capped), so "发布" stays a real topic in a project that ships weekly instead of being generic at any corpus size. Tiny corpora fall back to the static stop list.
- **Weak single-word matches rejected.** When a multi-word query matches a memory on exactly one word, that word must be rare enough to name the subject (not a tool name like "electron" or "python"), and must sit early in the query where Chinese puts the subject. This stopped a release note from being recalled into an offscreen-rendering question.
- **Acknowledgement-only turns recall nothing.** "不用。", "好的" and friends carry no topic; keyword matching is skipped and such turns rely on the semantic channel only. A single shared word ("分支" in "怎么会分支的") no longer pulls an unrelated memory in.
- **Workspace affinity.** Memories recorded in the current workspace rank above global ones; cross-project leakage ("大屏" pulling in a wolfkill speech note) is fixed by scope-correcting mis-stored memories rather than by the ranker.
- **IDF-weighted coverage ranking.** Coverage (matched weight over the query's total weight, BM25-style IDF) leads the rank tuple, so a memory matching the subject beats one matching an incidental rare word; 1/df gave absent-from-corpus words the maximum weight.
- **Semantic recall wired into auto-injection.** Keyword hits and vector hits are fused by Reciprocal Rank Fusion, so a memory surfaces when *either* signal is strong. Paraphrases with zero lexical overlap ("文档预览里直接改文字" → `feature:quick_edit`) now recall. Hits below `memory_vector_threshold` (0.45) are ignored.
- **Resident ("always") entries bounded.** Only concise entries stay resident, capped at four per turn; a long convention with a one-line `summary` stays resident via its digest while the full text remains available through `memory_recall`. When the user actually asks about a resident entry, the full text is injected instead of the digest.
- `memory_save` accepts an optional `summary` for long `convention` / `decision` entries.
- Embeddings are backfilled in the background at startup; `agent_memory_backfill_embeddings` is idempotent and safe to re-run.

### Added
- Memory reference cards in the chat now show a type badge (convention / decision / preference / lesson), the one-line digest, and a resident marker instead of a bare key. Legacy rows and live SSE events that carry plain key strings are normalised on the client.
- **Live receipts during streaming.** The memory card used to appear only after the post-run reload: the user turn still carries its optimistic `u-<ts>` id while streaming, so matching the anchor by DB id failed and the card was silently dropped. When an optimistic turn exists the card attaches to the last user turn instead; a receipt whose turn has scrolled out of view is still dropped.
- `agent_memory_vector_candidates` for visibility-scoped cosine search, and a `summary` column on `agent_memory`.

### Fixed
- `scripts/sync_version.py` no longer aborts when one Electron `package.json` is unreadable (for example a leftover merge conflict); the remaining files are still synced.
- Memory reference receipts never expose the injected body — only the stored digest.

### Tests
- Added `tests/test_memory_recall_quality.py` covering resident demotion and promotion, generic-word filtering, single distinctive-word recall, vector fusion and threshold, backfill idempotence, and summary injection. Extended with acknowledgement-only turns, incidental single-word rejection, subject-word recall and workspace-scope isolation.
- Updated session-memory receipt tests for the richer reference format.
- Aligned `test_reflect.py` preference-extraction tests with the P1 evidence gate (`Kind` / `Slug` / verbatim `Evidence`), and added coverage for rejecting invented quotes and `assistant_behaviour` candidates.
- Updated the Responses-stream adapter test for litellm's signature change (`output_index` is now mapped internally; the external index map argument is gone).

---

## [0.18.9] — Sequential Writer Tools Within One Message (2026-11-23)

### Fixed
- When a single assistant message carries multiple tool calls and any of them is a mutating tool (write/edit/office_*), the whole batch now runs sequentially in order. Previously parallel execution let two edits of the same file each verify against the version they read, so the later committer falsely failed with "changed during editing" and its content only survived in a `~/.crabagent/collaboration-conflicts/` copy. The executor no longer depends on how the model distributes its calls; read-only batches still run in parallel.
- Writer and reader tool sets promoted to module-level constants `registry.WRITER_TOOL_NAMES` / `READER_TOOL_NAMES`, shared as a single source of truth by the agent loop and the tool executor.
- The file browser no longer reads image files as text on click (avoiding the guaranteed 400 for binary files) and previews them via `/files/image` instead.
- Rebuilt frontend static assets and tidied `.gitignore`.

### Tests
- Added regression tests: two edits in one batch run serially (concurrency count 1, call order preserved); two reads in one batch stay parallel (concurrency count 2).

---

## [0.18.7] — Parallel Tool Calls, Session Memory and macOS Controls (2026-11-19)

### Added
- Opt-in session memory for explicitly allowed provider/model pairs. Relevant memory is captured per user turn and branch, with revision checks before injection; it is not enabled by default.
- macOS accessibility element activation with short-lived, single-use references tied to the observed window and process.

### Fixed
- Assemble parallel streamed tool arguments by call identity. For ChatGPT Responses streams, preserve complete arguments from the final event before the adapter can discard them. Ambiguous calls are not executed; valid batches still execute in parallel.
- Do not display a fabricated shell exit code when a command was never executed.
- Revalidate macOS observations and input targets and prevent bridge payloads from overriding the selected command.
- Share chat prompt construction across entry points and keep session-memory anchors aligned with message persistence and branch operations.

---

## [0.18.6] — Non-exclusive Collaboration and Session Isolation (2026-11-18)

- Make editing claims advisory, show overlapping editing intentions and file changes, and retain stale-version checks for managed saves.
- Skip collaboration tools and activity polling for ordinary sessions outside collaboration; persist explicit unbinding.

---

## [0.18.5] — Cross-Session Collaboration, CLI Overhaul and Memory Consolidation Tasks (2026-11-17)

### Added
- Cross-session collaboration: collaboration projects, session bindings, file claims with conflict warnings, an event feed, and a write coordinator shared by all sessions of a user. Write/edit/office-mutation tools surface competing-claim warnings before touching files; unmanaged shell usage during a bound collaboration raises an explicit coordination warning. New collaboration agent tool, `/api/collaboration` endpoints, and a frontend collaboration page.
- Per-user background memory consolidation tasks with staged progress reporting and status tracking (`memory_consolidation_tasks`).
- Documents API and Office tools gained read tracking and mutation guards, with expanded API test coverage.
- Files API hardening and extended regression tests.

### Changed
- CLI overhaul: standard argv parsing for subcommands (`crabagent skill list/show`, `models`, `init`) while keeping the legacy quoted form; `--query TEXT` bypasses command dispatch. The broken `provider` CLI entry now fails fast with a clear message (exit code 2) instead of crashing on a missing import.
- Unified `--max-iterations` precedence across one-off runs and TUIs (explicit flag > configured default) with input validation.
- Session resume and workspace handling unified: one-off runs and TUIs share the `cli_user` identity so sessions resume across modes; the saved workspace applies unless `--workspace` is given explicitly.
- Non-interactive safety: TUI and provider configuration prompts refuse to start without a TTY; API key input is no longer echoed.

### Fixed
- Login rejects the historical fixed CLI password (`cli`) for the two CLI usernames only; changed passwords and other users are unaffected, and all existing data is preserved.
- Failure paths now write to stderr with non-zero exit codes (`skill show`, `models`, provider entry) so scripts can detect errors reliably.

---

## [0.18.4] — Memory Management and Semantic Consolidation (2026-11-16)

### Added
- Memory management now offers semantic consolidation and archive browsing with individual recovery.
- Batch semantic consolidation scopes candidates by user and workspace, confirms matches with a model, and archives originals before merging. SQLite users reaching 600 memories are consolidated and archived down to 300; automatic compaction stops if the model is unavailable.

### Fixed
- Fix memory prompt injection argument mismatch, log failures, and preserve compatibility with legacy scope values.
- Improve workspace and agent visibility, ambiguous-key handling, embedding invalidation, and search filtering.
- Add regression coverage for memory archives, recovery, consolidation, and scope isolation.

---

## [0.18.3] — Bounded Game Input for Browser and macOS (2026-11-13)

### Added
- Game key tools for the collaboration browser: `computer_hold_game_keys` and `computer_game_plan` hold 1–4 whitelisted keys (or a bounded plan of holds and waits, at most 8 steps / 2 s) inside the visible browser, with per-step focus checks and reverse-order best-effort key-up.
- Native macOS game keys: `macos_hold_game_keys` and `macos_game_plan` run the same bounded plans inside one Swift helper process, with plan-level cancellation via a dedicated bridge command, parent-disconnect and focus-loss abort, and pre-allocated reverse release events.
- Safety gates verified in the packaged app: injections are refused while a sensitive input field has focus (`UNSAFE_GAME_TARGET`), stale observations must be refreshed before input, duplicate action ids are rejected, and helper hangs fall back to a bounded cancel-then-kill path that reports unconfirmed releases.
- Integration coverage: plan validation unit tests, Node tests for the key transaction module, browser bridge integration including cancellation and duplicate-id refusal, and a native bridge integration script (`src/crabagent/electron/test/macos-game-bridge.js`).

### Changed
- `computer_act` may now chain independent `type_text`/`select_option` fields in one call after automatic target revalidation; other actions still end the batch.
- New `macos_click_and_type` tool performs an observed click and single-line typing in one operation.

---

## [0.18.2] — Background Task Visibility and ChatGPT Proxy (2026-11-13)

### Changed
- Hide the background task panel when the current branch has no tasks, groups, deliveries, or errors; show it automatically when work appears.

### Fixed
- Forward the configured proxy to the ChatGPT provider to prevent connection failures on restricted networks.

---

## [0.18.1] — Asynchronous Sub-Agent Teams (2026-11-12)

### Added
- Background task groups: durable DAGs with dynamic dependency scheduling, per-group cancellation, resource budgets (active groups, step/group/dependency input sizes) and dependency-failure propagation.
- Opt-in, explicitly authorized semantic summaries of completed groups: provider+model consent binding, re-authentication, independent state machine with run-id fencing, retry after failure/cancel, and local deletion of terminal summaries.
- Transactional opt-in delivery outbox and desktop/mobile result cards; background results never enter model messages.
- Cross-process start forwarding: non-executor processes persist authorized start commands (single tasks, groups, semantic summaries) that the executor-owning process claims and runs; flock is the fence and orphan recovery marks interrupted work.

### Changed
- Background waits poll the database with a bounded timeout; single tasks, groups and semantic summaries accept cross-process cancellation via persisted `cancelling` states.
- Semantic summaries now use exactly the same provider path as regular chats (all provider types including ChatGPT; consent binds provider configuration and model only).

### Fixed
- Cancellation racing: cancel requests are bound to run ids and cleaning tasks, stale cancels cannot overwrite retried runs, and terminal states are only committed after cleanup finishes.
- Group coordinator no longer fails when the active branch switches while it runs.

---
## [0.18.0] — Language Synchronization

### Added
- Custom theme settings with background images and system theme mode; searchable skill browser with Markdown and raw views.

### Fixed
- Record usage for scheduled agent runs.
- Persist account language changes reliably and synchronize the selected language on login and when rebuilding a session prompt.
- Preserve image and file attachments when sending through the language mismatch dialog; report synchronization failures.

---

## [0.17.8] — Image Routing and Chat Image Loading (2026-11-05)

### Changed
- Image generation selects GPT Image 2.6 Flare for simple requests and Sunburst for complex requests; image edits request Sunburst. The `task_complexity` argument controls model selection.
- Chat history loads images when messages become visible, with a bounded, cancellable queue and lazy rendering.

### Limitations
- Model names indicate requests, not verified execution: the ChatGPT subscription endpoint may ignore model selection, and OpenAI API access has not been tested. Packaged desktop builds require rebuilding.

---

## [0.17.7] — Mobile Optimization and Model List Fixes (2026-11-04)

### Added
- Full-app mobile optimization: horizontally scrollable narrow-screen nav, single-line chat input layout, single-pane work-mode toggle on phones; Agents page becomes list/detail single column, Calendar shows an agenda list on mobile, Usage page uses expandable session cards, Settings uses a category picker.
- New-session button added to the mobile session drawer; it closes the drawer automatically after creating a session.
- New `scheduled_task_get` tool returns the full prompt of a scheduled task; list output now truncates prompts.
- Electron tray and app menu gained "Reload UI" and "Force Reload (ignore cache)" actions, restoring the Ctrl/Cmd+R accelerator for refreshing stale frontend caches.

### Fixed
- Desktop workspace-switcher dropdown no longer clipped by the chat toolbar: the menu renders into body and repositions on scroll/resize.
- ChatGPT model list: visibility check now matches both `hidden`/`hide` so internal models no longer leak into the selectable list; failed live fetches retry after 60s instead of locking the static fallback for the full TTL (e.g. `gpt-6.1-terra` no longer disappears for ten minutes after a startup network blip); static fallback list adds `gpt-6.1-terra`.
- Bash streaming output and the read tool now share a unified text-decoding module: incremental decoding for multibyte encodings (UTF-16/32, GB18030, etc.), BOM detection, and binary files are no longer decoded as text.

### Improved
- Frontend static assets rebuilt and synced; regression tests added for mobile interactions, layouts and the workspace menu (60 frontend tests passing).

### Limitations
- Mobile layouts are covered by component tests and builds, but soft-keyboard, safe-area and touch behavior still need on-device verification; the packaged desktop app must be rebuilt to pick up the new frontend and Electron menu changes.

---

## [0.17.6] — WeChat Session Controls and Model Reasoning (2026-10-29)

### Added
- WeChat commands for model, workspace and session selection, status and help; workspace access is explicitly configured.
- Transactional long-session compaction for SQLite and a local process lock for the WeChat polling loop.
- Model-specific reasoning effort options, including capabilities supplied by ChatGPT models.

### Changed
- Single WeChat binding accepts messages from any non-empty sender received by the bound bot when the channel and auto-reply are enabled; it is not limited to the scanning account. Existing sender allowlists are cleared on migration or rebinding.
- WeChat switch commands received during a run wait for it to finish; the in-memory queue is lost on restart.
- Improved session restoration, follow-up ordering and desktop session-opening behavior.

### Limitations
- WeChat has not been validated end to end with a live account. The process lock coordinates compatible processes on the same host and SQLite database only.

---

## [0.17.5] — Browser Reliability and Tool Improvements (2026-10-28)

### Fixed
- Keep collaboration browser actions available when the browser page is hidden; preserve a background viewport and release task bindings when an agent run ends.
- Isolate agent tool profiles and derive sub-agent tools from the unfiltered registry.
- Decode streamed bash output incrementally and associate output with the correct tool call.

### Changed
- Support ordered multiple reference images in image editing and improve tool summary metadata compatibility.
- Refresh frontend assets and expand regression coverage. Background rendering still uses a transparent off-screen window; a native offscreen alternative remains under evaluation.

---

## [0.17.4] — Live Conversation Steering and WeChat Reliability (2026-10-26)

### Added
- **Follow-ups during desktop agent runs** — type and send additional instructions without stopping the agent. Follow-ups queue on the active context and are consumed at safe iteration boundaries.
- **Readable tool summaries** — tools expose a short `_summary` field; the chat UI prefers it over raw arguments and removes it before invoking local or MCP handlers.

### Fixed
- **WeChat token accounting** — persist usage incrementally and flush remaining records on exit with retry-safe cursors. Finalize message persistence and continue sequence numbers across turns.
- **Running state after switching sessions** — include an authoritative running snapshot in the initial SSE event; remove the stale monitor request that could overwrite it.
- **Oversized WeChat history** — strip embedded base64 image data and cap individual historical messages. Retry provider-specific prompt-length errors after automatic context compression.
- **Desktop process cleanup** — wait for the backend to exit and terminate its child processes, including MCP servers, instead of leaving orphan processes.

### Changed
- Rebuilt frontend assets and added regression coverage for follow-ups, SSE snapshots, token persistence, tool summaries, and process cleanup.

---

## [0.17.3] — Mobile Console `/m` (2026-10-22)

### Added
- **Mobile console at `#/m`** — an Omnara-style phone UI that runs alongside the desktop app (desktop UI untouched): task stream with approval/question cards, live session timeline over SSE, quick "steer" input bar. Registered as a PWA (`manifest.json` + generated icon), so "Add to Home Screen" gives a fullscreen standalone app. Route: `#/m` (tasks), `#/m/chat` (timeline), `#/m/approve/<request_key>` (deep link).
- **Session controls on mobile** — create sessions, switch workspace / model (grouped by enabled provider) / agent via bottom sheets; selection syncs from the active session.
- **Image attachments on mobile** — pick photos from the phone (base64 data URLs, same limits as desktop: ≤5 images, ≤5 MB each) with preview and remove; sent through the same prompt API.
- **Markdown rendering for assistant messages on mobile** — react-markdown with GFM tables and syntax highlighting, styled by a mobile-tuned dark theme (`mobile.css`).
- **Push notifications now fire at request-creation time** — chat-level `ask_question` / tool approvals (which have no task id and never emit `task_updated`) reach the phone via Bark/ntfy, deep-linked straight to the request card (`url` / `Click` header). Deduped against the task-level `waiting_user` push (10-minute window) so both paths never double-push.

### Fixed
- **Mobile timeline events were silently ignored** — the SSE wire format uses lowercase event types (`text_delta`, `tool_call`, …) while the mobile handler matched Python enum names (`TEXT_DELTA`), so no live event ever applied. Delta chunks now append (matching desktop semantics), `text_done` refreshes from the DB and clears the live buffer to avoid duplicates, and empty tool-round assistant bubbles are filtered.
- **Cross-surface decisions now propagate** — deciding a request from the mobile console (or the task-requests API) broadcasts `REQUEST_RESOLVED` to the session's SSE stream, so the desktop chat clears its pending card instead of waiting forever.
- **Gzip no longer risks stalling SSE streams** — static assets are still compressed (~75 % smaller bundles, fixing very slow first loads over Tailscale DERP relays), but `/api/events*` is exempted from compression via `_SSEAwareGZipMiddleware` so streaming responses are never buffered by the compress middleware.

### Changed
- Design docs: `docs/mobile-console-design.md` and interactive prototype `docs/mockups/m-console-v2.html`.

---

## [0.17.2] — Session Switch Performance (2026-10-22)

### Fixed
- **Switching sessions or workspaces no longer stalls while an agent is running** — `selectSession` used to block on the `/agents/monitor` request before returning, so every switch waited for the slowest busy-agent lookup. The running state is now seeded from the monitor snapshot already held in the frontend and reconciled with a background request; model/agent selection returns immediately.
- **Stale view requests are aborted on switch** — a per-view `AbortController` cancels the previous session's message list, lazy-image and session-list fetches, so they stop competing with the running agent for HTTP connections and SQLite. Late responses can no longer paint the wrong conversation.
- **Orphaned sub-agent events no longer leak into the new session** — pending buffered sub-agent events and the stream batcher are cleared on every switch.

### Changed
- **Streaming SSE deltas are coalesced (~50 ms)** — consecutive `text_delta` / `thinking_delta` / `bash_output` events are batched before touching React state (typically cutting renders during an active run by an order of magnitude). Structural events (tool calls, results, confirms) still apply immediately and in order.
- **Message list callbacks are stable** — inline handlers in the chat panel were recreated on every render, defeating `React.memo` on historical messages; they are now memoized, so an active run only re-renders the message that actually changed.
- **Lazy images load through a 2-slot concurrent queue** — instead of firing one request per message (which saturated the browser connection pool), keeping connections free for SSE and navigation.
- New `streamEventBatcher` unit tests: coalescing, ordering around structural events, stale-session drop on switch, and multi-stream separation.

---

## [0.17.1] — Desktop Pet Attention Fixes (2026-10-21)

### Fixed
- **Partially-completed tasks no longer show the failure animation** — The desktop pet mapped persistent `partial_tasks` attention to the error state, so any task finishing as "partial" kept the pet in the failed pose (and survived restarts by design). Partial results now map to the celebrate state; only real failures show the failure animation.
- **"Partial completion" reminders now clear after viewing the result** — The `partial_tasks` attention query ignored `result_viewed_at`, so a viewed partial delivery kept surfacing forever (bubble, badges) until the task status changed. The query now filters on `result_viewed_at IS NULL`, matching the `unread_results` rule.
- **Completion bubble no longer lingers while idle** — After the 6-second celebrate window the pet calms to idle but kept the bubble text; combined with persistent unread results this left "完成啦 / 新成果…" on screen indefinitely. The bubble now resets to the idle text together with the animation. Unread results remain accessible via the notification bell and task panel badges, and viewing the result clears all reminders.

### Changed
- Rebuilt and synchronized frontend assets; added a partial-attention lifecycle regression test (`test_partial_tasks_stop_after_result_viewed`).

---

## [0.17.0] — Remote Access: Tailscale + Bark/ntfy Push (2026-10-20)

### Added
- **Push notification channel (`core/push/`)** — Bark (iOS, APNs) and ntfy (Android/self-hosted) providers with a stateless HTTP client each. `PushConfig` persists to the `app_settings` table (`push_config` key, same JSON-blob pattern as `wechat_config`); secrets are masked in API responses. `PushNotification` facade never raises: provider failures degrade to `False` + warning log.
- **Task events push to the phone automatically** — `notify_task_event` hooks into the task domain-event broadcaster (`serve/app.py`): task transitions to done/partial/failed/cancelled push a summary, `waiting_user` pushes a time-sensitive notification that breaks through iOS Focus. Same (task_id, status) repeats within 10 minutes are deduplicated.
- **`/api/push` endpoints** — `GET status` (masked config), `PUT config` (masked echo-back guard keeps stored secrets when clients round-trip), `POST test`. All JWT-protected.
- **Push settings panel** — New "手机推送" tab in Settings: enable toggle, Bark/ntfy provider switch, per-event toggles (task done / task waiting / scheduled results / email digest), deep-link URL for tap-through navigation, and a one-click test send. No default addresses are pre-filled.
- **Dual-channel notifications in scheduler** — System notifications, scheduled-task results, morning brief, and reminders now fan out to WeChat and push channels in parallel; each channel is independent (WeChat no longer being logged in doesn't affect push).
- **Tailscale remote access guide** — `docs/remote-access-tailscale-bark.md` documents exposing the local Agent UI to your phone via a Tailscale WireGuard tunnel (the backend already listens on `0.0.0.0:5210`), with verification checklists and hardening notes.

### Changed
- Frontend build assets synchronized; push module covered by 18 new tests (config round-trip/masking, provider error paths, facade gating, event dedup) — full suite at 702 passing.

---

## [0.16.6] — Desktop Pet Authentication and WeChat Self-Healing (2026-10-08)

### Fixed
- **Selected desktop pet remained the built-in crab** — The pet renderer now obtains its authentication token before mounting React API consumers, preventing startup 401 responses from clearing the shared session and repeatedly reloading the window.
- **Unauthenticated polling and event streams** — Work-status polling and global SSE connections no longer start without a token. A 401 only reloads the page when an existing session expires; SSE consumers safely handle an absent connection.
- **Renderer authentication after reload** — Electron re-injects the desktop authentication token on each page load and avoids duplicate listeners.
- **WeChat stopped receiving messages after repeated connection failures** — After five consecutive poll errors, the message loop requests a rebuild with a fresh HTTP client. Successful polls reset the error counter; rebuilding runs in a separate task to avoid a stop/await deadlock, with an in-app recovery notification.

### Changed
- Added desktop pet authentication bootstrap regression tests and WeChat self-healing tests.
- Synchronized desktop version metadata and bundled frontend assets.

---

## [0.16.4] — Collaboration Browser Screenshots Work Outside the Browser Page

### Fixed
- **`collab_browser_screenshot` returned an empty image** — When the chat ran outside the Collaboration Browser page, the shared `WebContentsView` was detached from the main window; `capturePage()` then returned an empty `NativeImage`, `toJPEG()` produced a zero-byte buffer, and the tool happily persisted `data:image/jpeg;base64,` into conversation history. On the next turn, LiteLLM converted the invalid image into a `file` content block without `file_data` and the request was rejected (`messages[0].content[0].file 必须传入 file_id、file_url、file_data 至少之一`), bricking the session.
- **Screenshots now work while the browser page is not visible** — When the view is detached, the bridge temporarily composites it into a hidden `BrowserWindow` (`backgroundThrottling: false`, `paintWhenInitiallyHidden: true`), captures, restores the original bounds and detaches again. Login state and page state are untouched.
- **Empty captures are rejected at three layers** — Electron checks view attachment, `NativeImage.isEmpty()`, dimensions and JPEG byte length; the Python screenshot tools (`collab_browser_screenshot`, `computer_observe`) refuse empty data URLs; message-history serialization drops invalid image blocks so already-polluted sessions keep working.

### Changed
- Electron integration test now asserts non-empty Base64 payloads and covers detached-view capture; the test sandbox provides `__dirname` for the full main-process script.

---

## [0.16.0] — macOS Computer Use and Collaboration Browser Hardening

### Added
- **macOS computer use (opt-in)** — A native Swift helper gives the agent the ability to observe and operate native macOS applications: AX-tree observation (roles, labels, values, frames, up to 300 nodes), per-window capture via ScreenCaptureKit, and CGEvent input (click, Unicode text typing including CJK and emoji, named keys and modifier combos, scroll). Apps can be activated and auto-launched by bundle ID; windowless apps get a window created automatically (Cmd+N convention).
- **Four-layer input safety** — Input is gated by an explicit opt-in toggle (Settings → macOS 控制), a per-app allowlist, frontmost-app verification before every action, and Secure Input / lock-screen refusal. Escape paths (`Cmd+Q`, `Cmd+Tab`) are denied. All enforcement lives in the helper and Electron main process, not in prompts.
- **Dynamic app allow flow** — When the agent targets an app that is not allowlisted, the user receives a confirmation card ("AI 请求获得对该应用窗口的键鼠控制权限"); approval persists the app to the allowlist and retries the action once. Denial blocks without retry.
- **Python tool layer** — `macos_activate/windows/observe/capture/click/type/key/scroll` tools with the same budget and audit pipeline as the browser tools (60 actions / 20 observations / 15 min / 3 consecutive failures).
- **Settings → macOS 控制** — Live TCC permission status (Accessibility, Screen Recording) with deep links into System Settings, the input opt-in toggle, and allowlist management.
- **Stable TCC identity** — The helper runs from `~/.crabagent/bin` (outside the app bundle) signed with a code-signing certificate, so Accessibility and Screen Recording grants persist across repacks. `npm run build-helper` compiles and signs.
- **Collaboration browser hardening** — The collaboration browser now routes all traffic through a per-launch authenticated local proxy with DNS-rebinding protection (validated IP pinned at connect time), system-proxy chaining (`PROXY`/`SOCKS5`), and rewritten private-network checks for IPv4/IPv6. Chromium error pages no longer wedge the observe loop; clicks on buttons covered by overlays are refused by hit-testing.
- **Collaboration browser pause/resume** — The browser toolbar gains pause/resume controls for AI actions, surfaced via `collaboration-browser-state`.

### Fixed
- **`net.BlockList` false positives** — Adding the IPv4-mapped IPv6 range (`::ffff:0:0/96`) to a `net.BlockList` made every plain IPv4 address match, blocking all websites. Private-network checks are now implemented explicitly for v4 and v6.
- **System proxy was bypassed** — The collaboration browser forced direct connections, breaking sites behind Clash/Corporate proxies. `resolveProxy` is now honored per-URL with two-token parsing (`PROXY host:port`), falling back to pinned direct connections.
- **Chromium error pages wedged the observe loop** — A failed navigation (e.g. offline start page) made `location.href` (`chrome-error://…`) disagree with `webContents.getURL()` forever, so every observation failed and the 3-strike budget locked the whole feature. Error pages are now recognized as observable state and the AI can navigate away.
- **Collaboration browser tab/UX** — Settings tabs no longer wrap character-by-character (nowrap + horizontal scroll, container widened to `max-w-5xl`); the browser toolbar gains a paused indicator; the "去授权" deep link raises System Settings to the front.
- **`electron.log` could grow unbounded** (reached 7.6 GB) — the log now rotates at launch and every 2,000 lines once it exceeds 50 MB.

---

## [0.15.2] — Reliable Live Streaming and Message Loading

### Fixed
- **Live updates stopped arriving after ~60s of idle ("zombie" SSE connections)** — The SSE forwarder garbage-collected per-connection queues that had been idle for more than 60 seconds, but the liveness timestamp was only refreshed when an event was actually forwarded. Keepalives are emitted by each connection's own consumer loop and never pass through the forwarder, so an open-but-idle connection was silently unsubscribed while staying connected: the client looked online, received no `text_delta`/`tool_call` events, and the chat appeared frozen until the run ended and a database reload repainted the whole conversation at once. The consumer loop now refreshes its queue timestamp whenever it emits a keepalive, so active connections are never collected. The global event stream (`/events/global`, used by the desktop pet and notifications) had the same flaw with a 120s threshold and is fixed the same way.
- **Conversation content occasionally blank until the session was re-selected** — The frontend message-loading pipeline silently discarded valid loads when the mutable active-session reference was clobbered by concurrent effects (workspace auto-load, ref-sync), the workspace auto-loader could override a manual session selection when its slower response arrived, and delayed reloads (`agent_end`, monitor) could paint another session's messages after a switch. Message loads are now arbitrated by a monotonic load token plus an active-session check, manual selections can no longer be overridden, and message fetches retry once on transient failure (e.g. SQLite busy during a long agent run).

### Changed
- Context for the above: removing the idle reconnect loop ("重新连接中" every ~40s) unmasked the zombie-connection bug — the frequent reconnects had been accidentally re-registering queues and restoring event delivery. Both sides are now correct: reconnects only happen for genuinely dead connections, and the GC only collects genuinely dead queues.

## [0.15.1] — Startup Freeze Fix

### Fixed
- Post-launch freeze eliminated (Electron startup path, FTS query hardening, scheduler and provider-store robustness).

## [0.15.0] — Trusted Work System

### Added
- Persistent cross-session work tracking: task domain events, chat result cards, task timeline and detail drawer, notification-bell waiting marker.
- Run-level recovery and retry for agent runs; desktop pet and workspace switcher consume persistent attention state.

---

## [0.14.0] — Resilient ChatGPT Image Editing

### Fixed
- **`image_edit` tool returned no image** — The ChatGPT Codex backend now gates every request by the client version embedded in the `User-Agent`. The hardcoded `codex_cli_rs/0.0.0` became too old, so all requests failed with HTTP 400 and a misleading "model is not supported when using Codex with a ChatGPT account" message, regardless of the model slug actually sent. The client version has been bumped and the retired `gpt-5.4` model replaced.
- **Repaired corrupted file tails** — `chatgpt_auth.py` and `pets/generation.py` contained broken duplicated fragments at the end of the files from a previous edit accident; both files now compile cleanly again.

### Changed
- **Centralized Codex API integration** — New shared helpers in `chatgpt_auth` (`CODEX_CLIENT_VERSION`, `build_codex_headers`, `get_codex_request_headers`, `get_codex_model`). The Codex model slug is now resolved dynamically from `GET /codex/models` with a 10-minute cache, falling back to `gpt-6-astra`, so future model retirements no longer require code changes. The pet animation image-edit path shares the same fix.
- **Actionable error logging** — The image-edit tool now logs the response body on non-200 replies and warns when a 200 response contains no image data, instead of failing silently with "no image data".

---

## [0.13.9] — Native Multimodal Image Inspection

### Added
- **Direct local image inspection** — When the active model supports vision, the built-in `read` tool now embeds local PNG, JPEG, WebP, GIF, BMP, and TIFF files into the next model request instead of returning only binary-file metadata.
- **Image resizing and format normalization** — Oversized or unsupported image formats are converted to bounded JPEG payloads before being added to the model context, reducing request size while preserving visual access.
- **Multimodal tool result support** — Built-in and MCP tools can return structured text and image blocks. Tool protocol messages remain text-only, while images are delivered in a protocol-safe follow-up message for direct model inspection.

### Changed
- **Native vision takes priority over generic MCP analysis** — For vision-capable models, generic MCP `analyze_image` tools are hidden from that request so the model uses `read` and its native visual understanding. Specialized OCR, UI extraction, diagram, chart, comparison, and video tools remain available.
- **Localized tool guidance** — English and Simplified Chinese `read` descriptions now explicitly direct vision models to inspect existing image paths without a generic image-analysis tool.

### Fixed
- **Capability fallback remains recoverable** — If a provider rejects multimodal content despite the selected model being classified as vision-capable, CrabAgent persists text-only mode for the run and makes generic MCP image analysis available again on the retry.
- **Browser screenshot delivery** — Browser screenshots use the same bounded multimodal pipeline instead of being discarded when they exceed the former 200 KB embedding limit.

---

## [0.13.8] — Text-Only Model Compatibility Fix

### Fixed
- **Fatal error when text-only models reject multimodal content** — Sessions whose history contained images (screenshots, uploads, etc.) would fail irrecoverably on text-only models (e.g. the kimi-k2 family, non-vision moonshot-v1) with `BadRequestError: messages.content.type invalid, allowed values ['text']`.
- **Improved vision model detection** — Added a `VISION_SUPPORTED_FRAGMENTS` whitelist (`vision`, `-vl`, `omni` fragments) checked before the blacklist, so `moonshot-v1-*-vision-preview`, `kimi-vl-*`, and `qwen-omni-*` remain vision-capable; the `kimi-` and `moonshot-v1-` prefixes are now on the vision-unsupported blacklist.
- **Automatic text-only fallback** — When the provider rejects multimodal content blocks with a `BadRequestError`, the agent automatically rebuilds messages with image blocks replaced by `[Attached image: path (mime, size)]` placeholders and retries immediately instead of aborting the session. The flag is stored in `context.metadata["_force_text_only"]` and persists across iterations and the budget-exhausted grace call.

---

## [0.13.7] — Execution Trace & Insights

### Added
- **Execution trace tree** — Every agent run now records a structured span tree (LLM calls, tool calls, agent delegations) with per-step token usage, duration, and status. Spans are persisted to the `execution_spans` database table and visualized as a collapsible tree in the chat panel.
- **Trace panel** — Click the "Trace" link on the stats bar to open a side panel showing the full execution tree with color-coded span types, token share bars, duration highlights, and expandable details (provider, token breakdown, summary, errors).
- **Automated insights engine** — After each run, spans are analyzed for: tool call loops (same tool called 5+ times), token hotspots (one LLM call consuming 60%+ of prompt tokens), context bloat (prompt tokens growing 30%+ per iteration), error concentration, and slow tool calls (>30s).
- **Real-time loop detection** — When an agent calls the same tool 5 times, a `BUDGET_WARNING` event is emitted via SSE to alert the user immediately.
- **Provider attribution** — LLM spans display the real provider name (e.g. `ZAI`, `openai`) rather than litellm's internal routing prefix.
- **Execution API** — Five new REST endpoints under `/api/execution/` for querying runs, span trees, and insights.

### Changed
- `AgentContext` now carries a `spans` list and `_span_counter` for lightweight in-memory span collection during agent runs.
- `init_db()` adds the `execution_spans` table and `provider` column migration for existing databases.

---

## [0.13.6] — Collaboration Browser as Chat Work Mode

### Changed
- **Browser is now a chat work mode** — The collaboration browser is no longer a standalone page with its own session management, SSE subscription, and message list. It is now a workspace type inside the chat page, alongside document editing, code editing, and meeting notes. The browser view (address bar, back/forward, reload) lives in the content area while the existing chat panel handles all session context, messages, tool confirmations, and input.
- **Shared session context** — Discussing requirements in chat and then switching to browser mode keeps the same conversation, message history, and agent context. No more disconnected sessions or cross-session message leaks.

### Added
- **Page version safety** — All browser interactions (click, type, scroll, select) are now bound to a page version returned by `collab_browser_observe`. Stale-page operations are rejected at the Electron Bridge level, forcing a re-observe before acting.
- **Sensitive field blocking** — Password, hidden, file upload, OTP, CVV, and payment fields are hard-blocked in the Electron Bridge. The AI cannot type into them regardless of tool arguments.
- **High-risk click interception** — Elements matching payment, delete, send, submit, or transfer patterns return `confirmation_required` instead of executing, routing through `collab_browser_wait_for_user`.
- **New browser tools** — `collab_browser_select`, `collab_browser_press_key`, and `collab_browser_wait_for` (network idle / text appears / URL match).
- **Browser task persistence** — `BrowserTask` and `BrowserTaskEvent` models with REST API for task lifecycle and redacted audit timeline.
- **Session filtering by browser tasks** — `GET /sessions?browser_only=true` returns only sessions that have collaboration browser tasks.

### Removed
- **Standalone BrowserCollaborationPage** — The old independent browser page with duplicate session/SSE/message management has been removed. All browser collaboration now flows through the unified chat experience.
- **Per-tool confirmation prompts** — `requires_permission` removed from all collaboration browser tools. Safety is enforced at the Bridge level instead of interrupting the user for every action.

### Fixed
- **Cross-session message contamination** — Eliminated the root cause where the browser page's independent SSE connection and session state could receive events from other sessions.
- **Dropdown z-index over native web view** — Moved all session/workspace/task controls into the chat sidebar, removing the layering conflict between DOM menus and the native `WebContentsView`.

---

### Fixed
- **Localized desktop system prompts** — The PyInstaller desktop build now packages the dynamically loaded `en.json` and `zh-CN.json` translation resources. The pip-installed desktop build path also rewrites the i18n data path for its flat package layout, preventing English fallback text and raw `team_prompt.*` keys in localized prompts.

---

## [0.13.4] — Usage Insights

### Added
- **Usage insights dashboard** — Token Usage now leads with period totals, calls, cache health, and active sessions. It adds focused trend modes, model and agent rankings, and searchable, sortable session diagnostics with expandable summaries.

### Fixed
- **Consistent usage filtering** — The selected time range now applies to both overview metrics and the session list. Trend-chart Y-axis labels reserve enough space and no longer clip at the left edge.

---

## [0.13.3] — File Workspace & Reliable Goal Completion

### Added
- **Complete file workspace** — The Work Mode file browser now supports creating folders at the root or inside a selected folder, cancelling creation, multi-selecting with Cmd/Ctrl or Shift, drag-and-drop batch moves, and moving items back to the workspace root.
- **File actions and preview controls** — Restored the floating context menu for copy path, download, rename, create folder, and delete. Text previews now include one-click copy-all, while `.xlsx`, `.docx`, `.pptx`, `.html`, and `.md` retain their workspace-open action.

### Fixed
- **Goal completion fallback** — When an agent finishes without recording a terminal goal status, the server now detects verified completion statements and closes the goal with evidence; otherwise it records an explicit finalization checkpoint instead of leaving stale progress silently active.
- **Safer file moves** — Batch moves validate empty or duplicate sources, destination folders, conflicts, and directory self-nesting before applying changes.

---

## [0.13.2] — Goal Mode & Autonomous Session Progress

### Added
- **Goal Mode** — Create a persistent, session-scoped objective from the target button or `/goal <objective>`. Goals record the objective, success criteria, constraints, checkpoints, status history, completion evidence, and concrete blockers while normal chat output remains in the same conversation.
- **Goal controls and timeline** — The chat UI now shows an active-goal card with pause, resume, edit, and progress actions. The progress view lists checkpoints, lifecycle events, completion evidence, and blockers.
- **Goal-aware agent tools** — Active goals are injected into agent context. Agents can inspect the goal, record meaningful checkpoints, and only mark completion with verification evidence or mark a goal unmet with a concrete blocker.
- **Controlled auto-continue** — Goals can continue in a separate session turn after a response completes. Each automatic goal gets safe defaults of 10 turns and an 80,000-token budget unless configured otherwise.

### Changed
- **Goal lifecycle events in chat** — Goal creation, checkpoints, status changes, and scheduled continuations are delivered over SSE and appear as visible conversation notices.

### Fixed
- **Stopping an agent preserves the goal** — Aborting a running goal task now pauses the goal and cancels a pending continuation instead of silently losing the objective.

---

## [0.13.1] — Reliable Context Compression & Mermaid Streaming

### Added
- **Safe context compression** — Tool calls and tool results are converted to plain-language context before summarization, avoiding provider protocol artifacts while retaining each tool's purpose and outcome. Large tool results are bounded to keep summaries practical.
- **Recent-turn preservation** — Persisted conversation compression now retains the newest context turns and places the generated summary immediately before them, so the visible chat history remains coherent.

### Fixed
- **Mermaid syntax-error SVGs during streaming** — Mermaid diagrams are deferred until streaming completes, validated before rendering, and handled as a normal parse error instead of displaying Mermaid's raw `Syntax error in text` SVG.
- **Compression concurrency and ordering** — Manual compression is rejected while the same session is processing a prompt, and message retrieval consistently uses conversation sequence order.

---

## [0.12.9] — Sub-Agent Model Mapping & Settings Cache

### Added
- **Sub-agent model mapping** — New cost-control mechanism in Settings → General: when a parent agent using model M (from provider P) delegates a sub-task, the sub-agent automatically switches to a mapped model M' (on provider P'), possibly cross-provider. Stored as `{"P|M": "P'|M'"}` JSON in app_settings. Resolution priority: map hit → sub-agent profile default → parent model fallback.
- **Sub-Agent Model Mapping editor** — New `SubAgentModelMapEditor` component with two `ModelSelector` dropdowns per row (parent → child) plus add/remove controls.

### Fixed
- **Settings page reload flash on tab switch** — `SettingsPage` is conditionally rendered, so every tab switch re-fetched `/settings`, `/providers`, and one `/providers/:name/models` per provider. Added a module-level `useSettingsData()` cache that renders instantly on re-mount and only refetches on explicit provider changes or after a save.
- **Charts/KPI stay in pending state during streaming** — Moved the `isStreaming` guard into the `catch` block of `ChartBlock`/`KpiBlock` so a visualization renders as soon as its JSON payload parses, instead of waiting for the entire assistant response to finish.

### Changed
- **Delegation uses resolved model** — Sub-agent event reporting and lesson reflection now use the sub-agent's actual resolved model/provider rather than the parent's.

---

## [0.12.8] — Rich Conversation Visualizations

### Added
- **Rich chat visualizations** — Assistant replies can now render Mermaid diagrams for flowcharts, sequence diagrams, state diagrams, ER diagrams, and architecture relationships. Mermaid loads only when a diagram is present to keep initial chat loading fast.
- **Data charts and KPI cards** — New fenced Markdown blocks render bar, line, area, pie, and scatter charts, plus KPI summary cards. Charts support zooming, copying as PNG, and downloading a high-resolution PNG for easy sharing.
- **Visualization validation tests** — Frontend schema tests cover current chart payloads, legacy saved messages, inferred category fields, invalid data rejection, and KPI parsing.

### Fixed
- **Historical chart compatibility** — Previously saved chart messages using `series: ["field"]` and `xField` are normalized and rendered alongside the current object-based schema.

## [0.12.7] — Ghosting Fix & Image Tool Enhancements

### Fixed
- **Sprite pet ghosting (叠影) in animation** — The cross-correlation alignment in `_align_frames` used `alpha_composite` which blends, not replaces, causing residual semi-transparent pixels to accumulate and create a double-image "ghost" effect. Fixed by properly clearing the canvas before compositing each aligned frame.
- **Pet generation with reference photo for ChatGPT provider** — The `_image_edit` method now detects ChatGPT subscription provider and routes to a dedicated `_chatgpt_image_edit` that calls the Codex responses API with multimodal `input_image` + `image_generation` tool, so the reference image is truly seen by the model.

### Added
- **Enhanced image generation tool** — Added support for reference-image editing (`image_edit` tool), multiple aspect ratios (1:1, 4:3, 3:2, 16:9, 9:16), and automatic style preservation via `ref-preset` mode. The tool can regenerate images with modified prompts while maintaining the original composition.
- **WeChat message processing** — New `wechat_message` tool for reading, replying to, and sending WeChat work messages. Supports message polling, attachment handling, and configurable send intervals.
- **Tool confirmation improvements** — The confirm dialog now shows tool names, execution counts, and allows batch approval. The `tool_confirm` message is persisted so the UI can re-render confirm state after reconnection.

### Changed
- **Pet generation progress bar** — Step labels now show detailed Chinese descriptions for each animation row (idle, running-right, etc.) instead of generic step numbers.
- **Static asset cache** — All frontend builds now include a unique content-hash in filenames to prevent stale cache issues.

---

## [0.12.6] — Desktop Pet Improvements

### Added
- **AI pet generation with reference photo** — When uploading a reference photo, the ChatGPT Codex backend receives the image as multimodal `input_image` content with the `image_generation` tool, so generated spritesheets faithfully reproduce the reference character's identity, colors, and style. OpenAI API providers use `litellm.aimage_edit` for the same effect.
- **ChatGPT rate limit panel overhaul** — The quota display now dynamically formats window sizes (hours/days) and reset times from raw API seconds, adapting automatically to any future window changes (5-hour, 7-day, etc.) without code updates.

### Fixed
- **Pet generation button error `[object Object]`** — The API client was JSON-serializing `FormData` objects, breaking multipart uploads. Fixed: `ApiClient` now passes `FormData` through without serialization and omits `Content-Type` (browser sets multipart boundary). Error responses with non-string `detail` are also stringified properly.
- **Desktop pet click not opening main window** — Pointer-down immediately started the drag timer, causing a tiny window displacement (screen vs client coordinate mismatch) that polluted click/drag detection. Fixed: drag timer only starts after movement exceeds the 4px threshold. Sprite pets now also call `openMain()` on click (previously only SVG pets did).
- **Sprite pet left-right jitter** — AI-generated spritesheet frames had inconsistent character positions across animation frames. Added cross-correlation frame alignment for stationary animation rows (idle, waving, waiting, working, review). Each frame is shifted to minimize pixel difference against frame 0, eliminating residual horizontal drift.
- **Sprite pet image clipping** — CSS `max-width/max-height: 100%` on the canvas caused vertical squish when the container was smaller than the 192×208 frame. Fixed: removed size clamping and enlarged the sprite-mode container to 208px height.
- **Electron pet window too small for sprite frames** — Window height increased from 276px to 320px to fully accommodate 192×208 sprite frames plus the status bubble.

### Changed
- **Pet style selector i18n** — Style labels (Pixel Art, Chibi, Plush, etc.) now support Chinese and English via the i18n system instead of hardcoded English strings.

---

## [0.12.5] — Desktop Pet

### Added
- **Desktop pet (桌宠)** — A floating, always-on-top mascot window for the Electron desktop app. It shows the current agent state (idle, thinking, working, waiting, celebrating, error) via a global SSE stream, can be dragged around the screen, and provides quick access from the tray/menu.
- **SVG mascot character** — A cute, wide-shell crab with animated eyes, claws, and legs. Breathing, blinking, working, and celebrating animations react to agent events in real time.

### Fixed
- **Desktop pet drag crash near screen edges** — Dragging the pet across display boundaries or through screen gaps no longer throws `TypeError: conversion failure` in the main process; coordinates are clamped to the active display work area.
- **Pet state stuck on "thinking" after tasks finished** — The pet now polls `/api/agents/monitor` and resets to idle when no agents are running, preventing stale state when the `agent_end` SSE event is missed.

### Changed
- **Tray & app menus** — Added "Show Desktop Pet" / "Hide Desktop Pet" entries on macOS and Windows.

---

## [0.12.4] — Lazy Image Loading & Multi-Workspace Awareness

### Added
- **Lazy image loading for sessions** — Messages API now strips base64 image data from list responses. Images are fetched on-demand via the new `GET /sessions/{id}/messages/{msg_id}/images` endpoint, reducing initial session load time from seconds to milliseconds for image-heavy conversations.
- **Multi-workspace active session awareness** — The `/agents/monitor` API now returns `workspace` and `title` for each running session. The workspace switcher shows a green badge with the total count of active sessions across all workspaces, and each workspace in the dropdown shows its own active count. Session list items display a pulsing green dot for running sessions.
- **Image placeholder with reserved space** — While images are lazy-loading, a correctly-sized skeleton placeholder is shown to prevent layout shift / scroll jumps.

### Fixed
- **Duplicate `tool_call_id` causes "no corresponding toolcall result" API error** (session 435) — When a model (e.g. kimi-k2) reuses the same `tool_call_id` across turns and the first turn was interrupted, the validation logic would incorrectly match the orphaned tool_calls with a later turn's tool result. Fixed with windowed matching: tool results are only matched within the window between the assistant message and the next user/assistant message.
- **`UnboundLocalError: reasoning_tokens`** (affects v0.11.7 ~ v0.12.3 packaged builds) — The variable was only initialized inside the usage-chunk handler, so when a streaming response (especially ChatGPT subscription with gpt-5.4) didn't include usage data, accessing it later threw `UnboundLocalError`. Fixed by initializing `reasoning_tokens = 0` at the top of the try block.
- **Office `add` command silently inserts at wrong position** — When the AI passed a specific child path (e.g. `/Sheet1/row[19]`) as `element_path` for `add`, OfficeCLI would ignore the index and append to the end. Now the parent path is automatically extracted and `--after` is set to insert at the expected position. Tool descriptions updated to clarify that `add` expects a parent container path.
- **File browser search searches entire filesystem** — When using an absolute-path workspace, the search API received an empty `path` parameter and defaulted to `/`. Fixed by passing the workspace path from the frontend. Search now also matches against file paths (not just file names).

### Changed
- **`message_to_response()` API** — New `strip_images` parameter (default `True`) controls whether base64 image data is stripped from the response. The messages list endpoint always strips; the new images endpoint uses `strip_images=False`.
- **Office tool descriptions** — Enhanced `add` command documentation with explicit warnings that `element_path` is the **parent container path**, with examples for Excel/PPT/Word.

---

## [0.12.3] — Memory Scope & Workspace Isolation

### Added
- **Memory scope system** — AgentMemory now has `scope`, `workspace_path`, and `recall_policy` fields. Memories are classified into four scopes:
  - `global` — cross-workspace knowledge (always injected into system prompt)
  - `workspace` — project-specific knowledge (injected when working in that workspace)
  - `agent` — sub-agent lessons (only recalled via semantic search, never auto-injected)
  - Auto-classification: `team` memories default to `global`, `agent_lesson` to `agent`, `user_preference` to `global`.
- **Workspace-scoped memory prompt injection** — `build_memory_prompt()` now fetches both global (`scope=global, recall_policy=always`) and workspace-scoped (`scope=workspace, recall_policy=always`) team memories, providing contextually relevant knowledge per project.
- **Memory migration script** (`scripts/migrate_memory_scope.py`) — One-time migration that backfills `scope`, `workspace_path`, and `recall_policy` for existing memories using conversation JOIN + curated key lists.

### Changed
- **Memory API** (`/api/memory`) — List endpoint now supports `scope`, `recall_policy`, and `workspace_path` filters directly on the column (previously used a JOIN through conversations). Response includes the three new fields.
- **`memory_save` tool** — Automatically sets `scope` and `recall_policy` based on `memory_type`: `team` → `global/always`, others → `agent/query_only`.
- **Lesson persistence** (`persist_lesson`, `persist_preferences`, `spawn_sub_agent` lessons) — All lesson-saving paths now propagate `workspace_path` and set appropriate `scope`/`recall_policy`.
- **ReflectMiddleware** — Extracts `workspace_path` from `context.metadata` and passes it through to lesson/preference persistence.
- **CLI** — Fixed `build_memory_prompt` calls to pass `workspace_path`; removed duplicate call in `__main__.py`; `workspace_path` now stored in `context.metadata`.
- **Vector search** (`agent_memory_search_vector`, `agent_memory_search`) — Both accept optional `scope` and `workspace_path` filters for finer-grained recall.
- **PyInstaller spec files** — Fixed i18n JSON file collection path to use `_CRABAGENT_ROOT` instead of `SRC`, ensuring correct packaging.

### Fixed
- **`init_db()` migration** — Added ALTER TABLE for `scope`, `workspace_path`, `recall_policy` columns on `agent_memory` table, so upgrades from older versions add the columns automatically.
- **CLI duplicate `build_memory_prompt` call** — The second call without `workspace_path` was overwriting the first result, losing workspace-scoped memories.

### Fixed
- **ChatGPT Rate-Limit Reset Card consumption fails with 400 error** — `_consume_reset_credit` request body was missing the required `redeem_request_id` field, causing OpenAI wham API to reject the request. Added the field to the request payload.
- **CompressMiddleware silently skipped for ChatGPT subscription** — the compression middleware would skip processing when a ChatGPT subscription model was detected, potentially exhausting context window on long sessions.

### Changed
- **Reset Card button now shows confirmation dialog** — clicking "⚡ 立即使用重置" opens a confirmation modal before consuming the reset credit, preventing accidental clicks.
- Upgrade Kimi/Moonshot model list and context window limits.

### Improved
- **SSE reconnection reliability** — pending `user_input` / `confirm` requests are replayed on SSE reconnect, eliminating up to 30s delays.
- **Memory system stability** — delayed imports for `numpy` and `memory_embed` prevent startup crashes in PyInstaller-bundled environments without numpy.
- **Compression quality** — original messages are sent as-is to leverage prompt cache, compressed instructions appended separately; compression prompt character limit enforced to prevent oversized triggers.

---

## [0.11.7] — Image Generation Persistence Fix

### Fixed
- **Generated images disappear after streaming ends** — the root cause was a chain of issues:
  - `_on_image_generated` listened to `TOOL_RESULT` events whose payload was truncated to 2k chars, causing JSON parse failures for larger results. Switched to listen on `MESSAGE_CREATED` which carries the full 20k-char result.
  - Tool messages now include the `name` field so the image handler can identify `image_generate` calls.
  - `/api/files/image` URL with token auth was unreliable for rendering persisted screenshots. Server now inlines base64 `image_data` directly in the message API response, eliminating the secondary authenticated fetch.
  - Frontend merge logic in `agent_end` caused duplicate or missing screenshots when DB already had screenshot records — now properly deduplicates.

### Added
- **`ImageGenerateRender`** — dedicated `ToolResultRender` component for `image_generate` tool results. Extracts image paths from the tool result JSON and renders them inline, providing a fallback display path even if screenshot messages are missing.

### Changed
- `message_to_response` now inlines screenshot images as base64 data URLs in the `image_data` field for direct frontend rendering.
- `Message` type updated with optional `image_data` field.

---

## [0.11.6] — GPT-5.5 Codex + Hotfixes

### Added
- **GPT-5.5 Codex support** — `gpt-5.5` and `gpt-5.4-mini` models are now available for ChatGPT Plus subscribers via Codex API
  - Plus: `gpt-5.5`, `gpt-5.4`, `gpt-5.4-mini`
  - Pro: `gpt-5.5-pro`, `gpt-5.4-pro`
- **Dynamic litellm model registration** — all `chatgpt/*` subscription models are auto-registered at startup, eliminating "model not mapped" errors

### Fixed
- Outdated ChatGPT subscription model list — verified via live Codex API calls which models actually work on Plus accounts
- `gpt-5.4-pro` removed from default Plus-accessible models (now correctly marked as Pro-only)
- Legacy models (`gpt-5.3-codex` etc.) deprecated in Codex API — kept in list for backward compatibility but noted as possibly unavailable

---

## [0.11.5] — ChatGPT Subscription Support

### Added
- **ChatGPT Plus/Pro Subscription Integration** — use your existing ChatGPT membership to call GPT-5.x Codex models, no API key needed
  - OAuth Device Code Flow: sign in with your ChatGPT account via browser, same as OpenAI Codex CLI
  - Zero API cost — all usage goes through your ChatGPT subscription, not paid API billing
  - 10 models available: `gpt-5.4`, `gpt-5.4-pro`, `gpt-5.3-codex`, `gpt-5.3-codex-spark`, `gpt-5.3-instant`, `gpt-5.3-chat-latest`, `gpt-5.2-codex`, `gpt-5.2`, `gpt-5.1-codex-max`, `gpt-5.1-codex-mini`
  - Token auto-refresh — login once, stays connected for weeks
  - Real-time usage dashboard: 5-hour and 7-day rolling window usage percentages, reset countdowns, credits balance — all from live `x-codex-*` response headers
  - New API endpoints: `POST /api/chatgpt/auth/device-code`, `POST /api/chatgpt/auth/poll`, `GET /api/chatgpt/auth/status`, `POST /api/chatgpt/auth/logout`, `GET /api/chatgpt/account`, `GET /api/chatgpt/models`
  - Provider catalog now includes `chatgpt` type with `auth_type: oauth`
- **Usage Bar Component** — visual progress bars for ChatGPT rate limits with color-coded thresholds (green < 50%, amber 50-80%, red > 80%)

### How to Use
1. Go to **Settings → Providers → Add**
2. Select **"ChatGPT 订阅 (Plus/Pro)"** as the type
3. Click **Add** — no API key required
4. In the provider list, expand the ChatGPT provider and click **"登录 ChatGPT"**
5. A device code appears — open the verification URL in your browser
6. Sign in with your ChatGPT account and enter the code
7. CrabAgent detects login automatically — done!
8. Select a model (e.g., `gpt-5.4`) and start chatting
9. Click **"查看额度"** anytime to see real-time usage and remaining quota

---

## [0.11.2] — Windows Full Compatibility

### Added
- **Windows Desktop App** — `crabagent --build-desktop` now detects the platform and produces a Windows NSIS installer (.exe) on Windows or macOS .dmg
  - New `scripts/build-desktop.ps1` PowerShell build script for Windows
  - electron-builder config: `win` target (NSIS) with desktop/start-menu shortcuts, custom install path, zh_CN + en_US installer UI
  - Electron `main.js` fully cross-platform: `netstat`+`taskkill` port cleanup, `where` path resolution, `explorer` folder open, `windowsHide` console suppression, `taskkill /T /F` process tree kill
- **OfficeCLI Windows Support** — probe paths now include `%LOCALAPPDATA%`, `%PROGRAMFILES%`, `%PROGRAMFILES(X86)%` with `.exe` suffix; install hint shows `winget install HaiYing.OfficeCLI` on Windows

### Fixed
- **bash tool on Windows** — 6 Unix-specific issues fixed:
  - Shell profile commands (`.zprofile`, `.bash_profile`) caused syntax errors in cmd.exe → platform-detected skip on Windows
  - Hardcoded `utf-8` decode caused garbled output (GBK/cp936) → dynamic encoding via `locale.getpreferredencoding()`
  - `nohup ... & echo $!` background mode failed → PowerShell `Start-Process` alternative
  - `ps -p {pid}` process check failed → `tasklist` alternative
  - `start_new_session=True` (POSIX-only) → `creationflags=CREATE_NEW_PROCESS_GROUP|CREATE_NO_WINDOW` on Windows
  - Tool description now says "shell command" instead of "bash command" on Windows
- **TUI crash on Windows** — `logging.FileHandler("/tmp/crabagent.log")` hardcoded Unix path → `tempfile.gettempdir()`
- **OfficeCLI "not installed" on Windows** — `_PROBE_LOCATIONS` were all Unix paths; `documents.py` hardcoded `/usr/local/bin/officecli` as fallback → proper 503 error
- **sandbox.py** — danger path list only had Unix paths; now includes `C:\Windows\System32`, `C:\Program Files`, Windows privilege commands (`runas`, `takeown`, `icacls`, `bcdedit`, `reg delete HKLM`), and physical drive write detection
- **files.py** — `http.server` subprocess popped up a console window on Windows → `CREATE_NO_WINDOW` flag
- **PyInstaller spec** — excluded `msvcrt`, `win32api`, `win32com`, `msilib` which are needed on Windows → conditional exclusion list

---

## [0.11.1]

### Added
- **File Tree Context Menu** — right-click any file or folder in the file browser to manage files
  - **Rename** — inline edit with Enter to confirm, Esc to cancel
  - **Delete** — confirmation dialog with folder/file distinction
  - **New file / New folder** — inline input on directory nodes, auto-expand parent
  - **Download** — browser download with token auth
  - **Copy path** — copy absolute path to clipboard
  - Backend: `DELETE /api/files/manage`, `POST /api/files/rename`, `POST /api/files/create`, `GET /api/files/download`
- **Chat File Upload** — upload any file type (not just images) from the chat input
  - Click 📎 button or drag-and-drop or paste files into the input
  - Office documents (.docx/.xlsx/.pptx), PDFs, text files supported
  - Files stored in `~/.crabagent/uploads/{user_id}/` — not in workspace
  - Uploaded file paths injected into the prompt for Agent to process
  - Pending files shown as cards with icon, name, and size
- **LLM Retry with Live Countdown** — users now see exactly what's happening when API calls fail
  - New `LLM_RETRY` SSE event with phase, attempt number, and countdown
  - Frontend retry card: spinner + message + "X秒后重试（第2/3次）" + progress bar
  - Countdown ticks at 1-second intervals for real-time feedback

### Fixed
- **grep tool** — `{ts,tsx}` brace expansion in `include` parameter silently matched zero files (fnmatch doesn't support `{a,b}`)
- **grep tool** — single-file path search returned "path does not exist" error
- **grep tool** — binary files (databases, images) returned garbled text wasting tokens
- **glob tool** — `Path.glob()` traversed node_modules before filtering (2274 files scanned, 2241 wasted); now uses `os.walk` with pre-pruning (33 files, 132x faster)
- **glob tool** — brace patterns like `*.{ts,tsx}` returned empty results
- **edit tool** — `old_string` not found raised `ValueError` crash instead of friendly error message (count check was after `index()`)
- **read tool** — directory listing hid all dotfiles (.env, .gitignore, etc.) preventing discovery of config files
- **read tool** — binary files returned garbled content instead of a "Binary file" notice
- **glob/grep/read** — inconsistent exclude directory lists across three tools; now aligned (`.crabagent` → `molts` subdirectory)
- **WeChat file download** — `.docx`/`.xlsx`/`.pdf` files from WeChat failed to download because AES decryption validation only checked image magic bytes (JPEG/PNG); now supports all common file types (ZIP/PDF/text/structured data)
- **LLM double-retry** — litellm's built-in retry (`num_retries=3`) stacked with manual loop retry, causing up to 12 actual retry attempts; litellm retry now disabled (`num_retries=0`)
- **LLM retry counter leak** — `_llm_retry_count` never reset on success, so after one failed iteration, subsequent iterations had fewer retry attempts available

### Changed
- **glob/grep/read tools** — all three now accept `context` parameter for workspace-aware path resolution
- **glob tool description** — documents brace expansion support
- **`api.del()`** — now accepts optional body parameter for DELETE requests with payload

---

## [0.11.0]

### Added
- **Office Deep Editing — Excel Table Enhancements** — full spreadsheet interaction from the preview
  - **Merge/Unmerge cells**: drag-select multiple cells in the preview (green rectangle with row background for complete coverage), then click "Merge Cells" toolbar button
  - **Insert/Delete rows & columns**: toolbar buttons for row/column operations
  - **Formula support**: set formulas via toolbar input (`SUM(A1:A10)`), read computed values back in `office_read`
  - **Direct cell editing**: double-click any cell → edit inline → save via `data-path` precise targeting
  - **Batch API**: `POST /api/documents/quick-edit/table-op` for all table operations
  - Agent tool descriptions updated to expose all merge/formula/theme/table properties to LLMs
- **PPT Theme Editor** — modify presentation theme colors and fonts from the preview
  - Backend `POST /api/documents/quick-edit/theme` supports 12 color slots + 2 font slots
  - Frontend color picker with 12 swatches (accent1~6, dk1/lt1/dk2/lt2, hyperlink/followedhyperlink)
  - Font selectors for headingFont and bodyFont with 10 font options

### Fixed
- **Excel batch operations silently failing** — `mgr.batch()` was passing JSON as a positional argument instead of `--commands` flag
- **Template literal regex escaping** — `\/` and `\d` in template literals were consumed by Vite/esbuild during compilation, causing all regex-based `parseCellPath` to fail for non-trivial spreadsheet data
- **Hardcoded sheet name** — merge/formula operations hardcoded `"Sheet1"` instead of using the actual sheet name from `data-path`
- **Cell selection visual feedback** — selection now adds both row-level background (for complete rectangle even on sparse data) and cell-level outlines

---

### Changed
- **Dual-Mode Concept — Chat Mode & Work Mode** — CrabAgent's two working modes are now the central design narrative
  - **Chat Mode 💬** — session list + full-width conversation panel. The default for asking questions, brainstorming, research, and agent delegation
  - **Work Mode 🛠️** — AI chat shrinks to a 350px sidebar, workspace panel takes over the right side with real-time document preview, code editor, prototype builder, or meeting notes
  - **Auto-switch**: when AI creates or opens a file, the interface automatically transitions from Chat Mode to Work Mode; user can switch back with one click
  - **Workspace types**: Document (Office preview + inline edit + timeline), Code (Monaco editor), Prototype (split source/preview), Meeting (structured notes + action items)

### Updated
- **README (EN & ZH)** — fully rewritten to lead with the Chat Mode / Work Mode concept, with ASCII layout diagrams, workspace type table, and real-world workflow examples
- **Platform tagline** — from "Your AI Knowledge Work Platform" to "AI Knowledge Work Platform — Chat when you need answers, Work when you need results"

---

## [0.10.4]

### Added
- **Calendar Day View — Event Layer Separation** — time-spanning events (with end_time) and time-point reminders (task deadlines, events without end_time) are now visually distinct
  - **Block events** (meetings, timed tasks): rendered as coloured blocks on the timeline, unchanged
  - **Pin events** (reminders, deadlines): rendered as floating red labels on the right side of the timeline, positioned precisely at the trigger time-point with `translateY(-50%)`
  - **Automatic layout**: block events shrink their right edge (150px) when pin events exist, preventing overlap
  - **Minimum block height**: raised from 24px to 36px for better readability of short events
  - Backend untouched — pure frontend change in `DayView` component

---

## [0.10.3]

### Fixed
- **WeChat Image Reception** — images sent by WeChat users are now correctly received, decrypted, and processed by the Agent
  - **AES key format bug**: iLink returns the key in `media.aes_key` as base64(hex_string) — a double encoding that `_normalize_key` could not parse, falling back to MD5 and producing garbage decryption. Fixed by adding a base64-of-hex decode path in `crypto.py` and preferring the top-level `aeskey` field (plain hex) in `download_media()`
  - **Image handling for non-vision models**: when the default model cannot process `image_url` content blocks, images are now saved to a local file with a text hint guiding the Agent to use any available vision tool (e.g. MCP image analysis). System prompt updated to instruct the Agent to self-discover image analysis capabilities
  - **Image dimension display**: `[图片 0x0]` placeholder replaced with `[图片]` when width/height are unavailable (iLink does not return these fields for images)

### Added
- **WeChat Conversation Archival** — automatic rollover of long WeChat conversations to prevent unbounded context growth
  - **Date trigger**: when a conversation's creation date is before today, it is archived after the user's reply is sent
  - **Volume trigger**: when prior messages exceed 150, archived as a safety net
  - **Summary injection**: old conversation is LLM-summarized (≤5000 chars), old conversation renamed to `(已归档 MM-DD HH:MM)`, new conversation created with the summary injected as initial context
  - **Zero perceived latency**: archival runs asynchronously after the reply is delivered; user never waits
  - **Graceful degradation**: if LLM summarization fails, archival is skipped and retried on the next trigger

---

## [0.10.2]

### Added
- **WeChat Channel (iLink Bot)** — full two-way WeChat integration via Tencent's iLink Bot API
  - QR code login, async long-poll message loop (35s), AES-128-ECB media encryption
  - Auto-reply to incoming WeChat messages through the Agent (with multi-turn conversation memory)
  - Configurable workspace per WeChat channel; conversations tagged with `source='wechat'` for isolation
  - REST API: `GET /api/wechat/status`, `POST /api/wechat/qrcode`, `PUT /api/wechat/config`, `POST /api/wechat/test`, `GET /api/wechat/conversations`
  - Frontend `WeChatPanel` with binding status, workspace selector, notification toggles, and conversation history
- **WeChat Notification Sync** — system notifications (scheduled task results, email summaries, email polling alerts) now auto-push to WeChat
  - Per-category toggles: task overdue, scheduled task result, email summary
  - `context_token` persistence: push target and token auto-saved on first incoming message, restored on service restart
  - Email context injection: when an email notification pushes to WeChat, the email details (sender, subject, body, draft) are injected into the WeChat conversation as context, so the user can say "reply to the email" and the Agent has full context
- **Settings Page Tab Layout** — reorganized from single-page scroll into three tabs: General / Search / WeChat
  - WeChat panel consolidated from 5 cards to 3: Account (binding + workspace + auto-reply), Notifications (toggles + push target), Conversation History (collapsible)
  - Save button only shown on General/Search tabs (WeChat settings are instant-save)

### Changed
- `_create_notification()` now accepts `category` parameter for WeChat push routing
- `WeChatNotification.send()` falls back to persisted `notify_target_user` + `cached_context_token` when memory `_context_store` is empty
- `WeChatMessageLoop.start()` restores persisted context tokens into memory cache on startup

### Fixed
- WeChat notifications silently failing with "No target user_id and no cached users" — push target now auto-persisted from first incoming message
- Email-to-WeChat context gap: user says "reply to email" in WeChat but Agent has no email context — context now injected into WeChat conversation
- Duplicate `Globe` icon for General and Search sections — replaced with `SlidersHorizontal` and `Search` icons

## [0.10.1]

### Added
- **Document Quick Edit** — double-click text in document preview to edit inline, with paragraph splitting on Enter
  - Backend `POST /api/documents/quick-edit/text` endpoint: plain text replacement (no newlines) or split paragraph into multiple paragraphs (with newlines)
  - Frontend injects editing script into preview iframe: double-click → contenteditable → click outside to save / Escape to cancel
  - Preview HTML gets `white-space: pre-wrap` CSS injected to render `\n` as visible line breaks
  - Automatic backup to `~/.crabagent/docs-backup/` before each edit

### Fixed
- `NameError: name 'json' is not defined` — added missing import

## [0.10.0]

### Added
- **Semantic Memory Search** — memory recall upgraded from SQL `LIKE` keyword matching to vector similarity search using `sentence-transformers`
  - New `MemoryEmbedding` table stores 384-dim float32 vectors (base64-encoded) for each memory entry
  - `agent_memory_search_vector()` computes cosine similarity × 0.7 + importance × 0.3 for ranking
  - Automatic fallback to LIKE search when `sentence-transformers` is not installed
  - `CRAB_MEMORY_EMBEDDING` env var controls behavior: `auto` (default) / `on` / `off`
  - New optional dependency: `pip install 'crabagent[memory]'`
- **Cross-Agent Lesson Sharing** — agents can now reuse high-quality lessons from other agents
  - When an agent's own lessons < 5, supplements with lessons from other agents where importance ≥ 0.7 and similarity ≥ 0.4
  - Enables knowledge transfer across the team (e.g., coder benefits from researcher's search strategies)
- **Memory Quality Decay** — weekly cron job automatically prunes stale memories
  - Every Monday 03:00: memories with `access_count=0` and age > 30 days get importance reduced by 0.1
  - Memories with importance < 0.2 and age > 60 days are deleted
- **Data Cleanup** — reduced memory entries from 645 → 530 (removed duplicates, low-quality entries, stale project docs)
- **Bash Streaming Output** — bash tool now streams output in real-time via SSE instead of blocking until completion
  - New `BASH_OUTPUT` / `BASH_EXIT` event types for live terminal-style display
  - Auto-background on timeout with log file path for follow-up
  - Frontend: terminal-style panel with green monospace text and pulsing indicator
- **Office Tool Fixes** — `office_read` now supports `offset` parameter; `add_element` supports `index`/`after`/`before` positioning; `office_query` auto-truncates output over 50K chars
- **Intelligent Document Processing** — AI agents can now read, create, edit, query, and render Office documents (`.docx`, `.xlsx`, `.pptx`) through five built-in tools: `office_read`, `office_create`, `office_edit`, `office_query`, `office_render`
  - Backend: `OfficeManager` wraps the OfficeCLI binary for document operations
  - Frontend: `DocumentPanel` with resize handle, maximize/restore button, and drag overlay (prevents iframe mouse-event hijacking)
  - Frontend: `DocumentPreview` with file-type icons, loading/error states, and HTML preview
  - SSE events for real-time document operation visualization: `doc_op_start`, `doc_op_delta`, `doc_op_preview`, `doc_op_done`
- **Scrapling integration for web scraping** — `web_scrape` now uses [Scrapling](https://github.com/D4Vinci/Scrapling) parser for high-quality structured HTML extraction
  - Headings → Markdown headers, `<p>` → paragraphs (with inline links), `<li>` → lists, `<tr>` → tables, `<a>` → `[text](url)`
  - New `selector` parameter for CSS-selector-based element extraction
  - Automatic noise filtering (script, style, nav, footer, sidebar, etc.)
  - Graceful fallback to lxml when Scrapling is unavailable
- **Session agent persistence** — loading a historical session now restores the last-used agent profile
  - Backend: `agent` field added to `SessionResponse`
  - Frontend: agent restored on auto-load, session select, and new session
- **Context compression quality fix** — compression summaries no longer truncated mid-sentence
  - Prompt changed from "200-500 words" to "comprehensive, no length limit, use Markdown"
  - `max_tokens` increased: 1024 → 4096
  - Input truncation relaxed: tool results 500→2000 chars, messages 1000→3000 chars

### Changed
- **Document panel layout** — default width 480→520px, dynamic max-width calculation, chat content no longer squeezed when document panel is open
- **Univer dead code cleanup** — removed `UniverEditor.tsx`, `@univerjs/*` dependencies, orphaned i18n keys, and "在线编辑" button (open-source Univer cannot import/edit existing Office files)
- **FileBrowser** — Git and Molts sections default to collapsed
- **DocumentPreview** — optimized loading/error states, type-specific file icons
- **Memory search** — `build_memory_prompt()`, `inject_agent_lessons()`, and `memory_recall` tool now use vector search with LIKE fallback
- **Team memory type fix** — fixed `team` memories never being injected (was querying `team_knowledge` instead of `team`)

### Fixed
- Document panel drag handle: iframe stealing mouse events during drag — fixed with transparent overlay
- Maximize button: couldn't restore after maximizing — fixed parent container positioning
- Chat content squeezed when document panel maximized — dynamic maxWidth calculation
- `office_read` always returning from paragraph 1 — added `offset` parameter
- Bash tool hard-coded 8s timeout cutting off normal commands — replaced with streaming + auto-background

---

## [0.9.9.post1]

### Added
- **Token Usage Tracking** — new `TokenUsage` DB model, aggregation API (`/api/token-usage/*`), and frontend `UsagePage` with daily/hourly trends, by-agent/by-model distribution, cache hit rate
- **Context Compression Streaming** — compression summary now streams token-by-token via SSE (`compress_start` / `compress_delta`), frontend renders an inline card with real-time text
- **MCP Server Edit** — MCP panel now supports editing existing servers (name, transport, command, args, env, headers) with a pencil icon
- **GLM-5 Model Support** — added token limits for glm-5, glm-5-turbo, glm-5.1
- **Compress Role in Frontend** — new `compress` message role rendered as a collapsible card with streaming indicator; i18n keys for compress summary prompt

### Changed
- **Background MCP Startup** — MCP servers now start via `asyncio.create_task` in `lifespan`, no longer blocking app startup; graceful cancellation on shutdown
- **Compression Timing Moved** — context compression check moved from before-LLM to after-LLM response, simplifying DB persistence and agent_switch message handling
- **Token Accumulation** — `AgentContext` now tracks accumulated prompt/completion/cached/reasoning tokens across all iterations; token usage persisted per-iteration
- **Agent Switch Messages Filtered** — `[Agent Switch]` / `[Agent 切换]` messages are filtered out from frontend display when loaded from DB
- **MCP Settings Removed** — SearXNG settings/test tab removed from MCP panel (moved to Settings page)
- **Compress Prompt i18n** — compression system/user prompts moved to i18n en/zh-CN locale files
- Version bumped to 0.9.9.post1

---

---

## [0.9.6]

### Added
- **i18n multi-language support** — English + Chinese (中文) with per-session language switching
- Language preference persistence across sessions
- Locale mismatch detection and rebuild prompt

### Fixed
- Language switch now properly updates `User.locale` and `AppSetting`
- Console error logging for language switch failures

---

## [0.9.5]

### Added
- **pip-installable desktop build** — `crabagent --build-desktop` from pip install
- Electron source files included in wheel

### Changed
- README updated with `--build-desktop` usage

---

## [0.9.4]

### Added
- **Desktop build pipeline** — `make desktop` builds PyInstaller binary + Electron .dmg in one command
- **Memory page** — dedicated UI for browsing/editing/searching project memory, agent lessons, user preferences
- **LLM-based dedup** — prevent duplicate lessons and preferences at extraction time
- **ChatInput component** — extracted input area to fix re-render lag with many messages

### Changed
- **UI navigation** — removed Dashboard, added Memory tab; Agents page enhanced with stats + recent runs
- **Desktop app packaging** — new `scripts/build-desktop.sh` one-command build
- **Version** — bumped to 0.9.4

### Fixed
- **grep tool** — switched from glob to os.walk with pruning, added ignore_dirs, max_depth, file limit
- **Duplicate memory entries** — lesson/preference keys now use content hash instead of timestamp
- **Agent lessons explosion** — LLM-based dedup at extraction time
- **MemoryPage layout** — only list scrolls, tabs and search bar stay fixed

---

## [0.9.1]

### Added
- **Full sub-agent content persistence** — tool calls and results from sub-agents are now saved to DB (`detail` field in sub_agent message JSON), allowing full content display after page refresh
- **Agents page redesign** — left-right split layout: compact agent list on the left, detail/edit panel on the right, with learning stats embedded
- **Page tab persistence** — replaced `react-router-dom` `<Routes>` with state + CSS `hidden`, so ChatPage state survives tab switches to Dashboard/Agents

### Changed
- **User message bubble max-width** — reduced from 720px to 520px for better CJK line breaking
- **Sidebar footer layout** — 3 tool buttons (MCP, Tasks, API Keys) now arranged horizontally instead of 2x2 grid
- **AgentBar display name** — shows full display name instead of first word only
- **Removed `react-router-dom`** dependency from production bundle (reduced vendor-react chunk from 49KB to 0.03KB)

### Fixed
- Sub-agent content not visible after page refresh — `subAgentContents` map now populated from DB on load
- Missing `sub_agent_id` on DB-loaded sub-agent messages — generates stable `db-sub-${id}` keys
- `scrollbar-none` CSS class undefined — added definition for both WebKit and Firefox
- Hardcoded Chinese string in image fallback prompt — changed to English
- Undefined `--accent-2-border` CSS variable reference — removed fallback, uses `--border` directly
- AgentsPage flashing "No agents" before load — added loading spinner state
- Inconsistent page header heights — all standardized to `h-12`
- `shadow-lg` raw Tailwind class — replaced with `shadow-[var(--shadow-lg)]` design token
- Learning stats grid overflow on small screens — changed to `grid-cols-2 sm:grid-cols-4`

### Removed
- Sidebar "Team" button — duplicated Agents page tab, now only accessible via top nav
- `AgentTeamPanel.tsx` — logic consolidated into `AgentsPage.tsx`

---

## [0.9.0]

### Added
- **Electron desktop app** — native macOS app with auto-start Python backend, auto-login, and system tray support
  - `electron/` directory with `main.js` / `preload.js` / `electron-builder` config
  - `crabagent-gui` entry point replaced by Electron (older PySide6 GUI removed)
  - macOS `.app` + `.dmg` build via `npm run build:mac`
  - Crab emoji (`🦀`) app icon rendered with native macOS CoreText
- **Multi-workspace support** — filter sessions by workspace directory
  - `GET /api/sessions?workspace=` query parameter
  - `GET /api/sessions/workspaces` endpoint — lists workspaces with session counts
  - `WorkspaceSwitcher` component in Web UI with directory picker (no more manual path entry)
  - `list_conversations()` service layer supports `workspace` filter
- **Global database migration** — `crabagent.db` auto-migrates from CWD to `~/.crabagent/` on first launch
  - `_migrate_db_to_home()` in `init_db()` detects old DB and copies it
  - `db_url` now defaults to `~/.crabagent/crabagent.db` via `model_post_init`

### Changed
- **Auth refactor** — `hash_password` / `verify_password` extracted to `core/auth_utils.py` for shared use
- **Mobile responsiveness** — NavBar icon-only on small screens, TaskBoard as bottom drawer, compact ChatPanel/InputBar
- **SSE reconnection fix** — `useSSE.ts` handles `"message_created"` event type properly

### Fixed
- Electron app window auto-closing on launch (removed `titleBarStyle: hiddenInset`, improved lifecycle)
- `QFileSystemModel` import correction (moved from `QtGui` to `QtWidgets`)

### Removed
- PySide6 GUI module (`src/crabagent/gui/`) — replaced by Electron
- `gui` optional dependencies (`PySide6`, `qasync`, `markdown2`)

---

## [0.8.1]

### Added
- **Long-term memory middleware framework** (`core/agent/middlewares/`)
  - `Middleware` protocol with `on_conversation_start` / `before_llm_call` / `on_conversation_end` hooks
  - `MiddlewareChain` runner with graceful error isolation per middleware
  - Three built-in middlewares: `CompressMiddleware`, `ReflectMiddleware`, `TitleMiddleware`
- **Main-loop auto-reflection** — the main agent now extracts lessons and user preferences after every conversation (previously only sub-agents did)
  - Rule-based + LLM-based lesson extraction
  - New `llm_extract_user_preferences()` — Lobehub-style behavioural preference mining (up to 3 prefs per conversation)
  - Persisted to `AgentMemory` table with `memory_type ∈ {agent_lesson, user_preference}`
- **Query-aware memory recall** — `build_memory_prompt(user_id, query=...)` now keyword-searches both team knowledge and past lessons relevant to the current user message and injects them into the system prompt
- **Per-agent lesson injection for the main agent** — new `inject_agent_lessons()` shared by both main loop and sub-agent delegation
- **Auto-title middleware** — first exchange of a fresh conversation is summarised into a 4-8 word title via a cheap LLM call; persisted to `conversations.title` with `auto_titled=1` flag (new column)
- **DOM-aware browser tool** — `browser_navigate` / `browser_click` / `browser_type` / `browser_scroll` now inject `data-crab-idx` attributes on every visible interactive element and return a numbered list (`[1] a "Sign in"`, `[2] input[email]`, …)
- **`browser_click_index` tool** — click by `[N]` index instead of guessing CSS selectors; far more reliable than the legacy `browser_click(selector=...)`
- **Vision screenshot embedding** — when the active model supports vision, browser tool results include base64 `image_url` blocks so the LLM literally sees the page; non-vision models still get the text preview + a path hint
- **Screenshot history rolling** — `BrowserManager` keeps the last N (default 3) screenshots to bound context size; oversized images (>200KB) auto-skip embedding
- New settings: `memory_auto_extract`, `memory_auto_recall`, `memory_max_inject`, `browser_strategy`, `browser_screenshot_to_llm`, `browser_screenshot_history`, `browser_screenshot_max_bytes`

### Changed
- Refactored `core/agent/agents.py` — `_classify_task` / `_rule_extract_lesson` / `_llm_reflect_lesson` moved to a new `core/agent/reflect.py` module; both sub-agent delegation and main-loop middleware share the same reflection logic
- Sub-agent lesson injection in `spawn_sub_agent` now delegates to the shared `inject_agent_lessons()` helper (no behaviour change)
- `loop.py` tool result handling now supports `str | list[dict]` (multimodal); list content is JSON-serialised on persistence and rehydrated on read
- `_build_messages` path in the loop now consults `MiddlewareChain.run_before_llm` when present (compress middleware), with a fallback to direct `compress_context` for contexts without middlewares attached

### Fixed
- Long-standing inline `loop.py` compression call now goes through the middleware chain when attached, enabling consistent pre-LLM hooks
- `prompt.py` now passes `query` to `build_memory_prompt` so first-message recall works

---

## [0.8.0]

### Added
- Complete Web UI redesign with new CrabAgent ocean-teal design system; full light + dark theme support with auto-detection of system preference
- Token-based design foundation — no more hardcoded hex values
- Reusable UI component library under `frontend/src/components/ui/`: Button, Input, Modal, ConfirmDialog, Toast (sonner), Tooltip (Radix), EmptyState, LoadingState, Skeleton, CodeBlock with copy + syntax highlighting
- `useThemeColors()` hook for recharts SVG strokes that automatically follow the active theme
- Mobile-responsive layout: SessionList becomes a slide-in drawer on `<md` viewports, hamburger menu button in the ChatPage toolbar (mobile only)
- AgentsPage promoted from modal overlay to dedicated inline page at `/agents`; ChatPage retains modal mode for quick access

### Changed
- Vite `manualChunks` splits vendor code into 4 chunks (react / charts / markdown / ui); largest chunk reduced from 1.22 MB to 380 kB
- DashboardPage replaces 44 inline styles and `AGENT_THEME` hardcoded hex gradients with theme-aware `agentColor()` helper + `--agent-*` CSS variables; Lucide icons replace ASCII glyphs
- TodoWidget, McpStatusBar, FileBrowser, TaskBoard refactored to use design tokens and Lucide icons

---

## [0.7.4]

### Added
- Session Agent switching — `/agent` (TUI) or `POST /api/sessions/{id}/agent` (API) switches the current agent identity mid-session; tool whitelist and model override follow the agent profile, all messages tagged with agent info for history tracking
- Agent-created custom tools — agents can write and register reusable tools via `create_tool` / `update_tool` / `delete_tool`; code is validated, saved to `.crabagent/tools/`, registered immediately, auto-loads across sessions

### Fixed
- TUI queue + history race condition where queued inputs were sent before previous rendering completed
- Message ordering in DB when loading sessions with queued messages
- TUI CJK character rendering freeze in dual-panel mode
- TUI thinking text display bugs (off-by-one, cache miss on content update, prefix loss on flush)

---

## [0.7.2]

### Added
- Dual-panel TUI based on prompt_toolkit: scrollable output panel (mouse wheel + PageUp/Down/Home/End), auto-growing input area, real-time status bar. Default mode (`crabagent`); `--old` for legacy TUI
- Mouse text selection: Shift + drag to select output text; Ctrl+C copies to clipboard (macOS pbcopy / Linux xclip)
- Interactive popup menus for `/model`, `/sessions`, `/provider` with arrow-key navigation
- Streaming thinking — `THINKING_DELTA` events render in real-time, dim italic style
- Slash command autocomplete as a floating completions menu above the input area

---

## [0.7.1]

### Added
- Pipeline dashboard — real-time pipeline visualisation with step progress, agent cards with running counts, growth charts; historical pipelines auto-collapsed
- `agent_runs` table tracks every agent / pipeline execution with full metadata (tool calls, elapsed, tokens, iterations); API endpoints for run history and per-agent growth stats
- `RunRecorder` — `EventBus` subscriber that creates `agent_runs` records for pipeline, main, and sub-agent executions in real-time

### Fixed
- `TEXT_DELTA` and `THINKING_DELTA` events no longer throttled/dropped by the SSE forwarder
- `TEXT_DONE` handler now uses full text from backend to ensure complete message display
- `delegate_parallel` arguments with nested objects no longer render `[object Object]` in the UI

---

## [0.7.0]

### Added
- Learning quality overhaul — LLM reflection now extracts actionable insights (tool tricks, pitfalls, domain tips); no more "completed in X steps" noise
- Failure learning — agents learn from mistakes too
- Web proxy support — `CRAB_WEB_PROXY=http://127.0.0.1:7890` for `web_search` / `web_scrape`
- Learning dashboard — view each agent's task stats and past lessons in the Web UI Agent Team panel
- Sub-agent persistence — completed sub-agents remain visible in the dashboard for 30 minutes after finishing
