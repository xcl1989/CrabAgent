# 更新日志

CrabAgent 的所有重要变更记录在此文件中。

格式参考 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)，并遵循 [语义化版本](https://semver.org/lang/zh-CN/)。

English version: [CHANGELOG.md](CHANGELOG.md)

---

## [0.22.8] — iOS 伴侣端全面升级（富图表/实时个人应用/会议/Molt 回滚/端侧模型）、DOM 优先协作浏览器与会议助手修复 (2026-12-31)

### iOS 伴侣端全面升级
- **富文本与原生图表渲染**：新增 `RichVisualization.swift`、`RichVisualizationViews.swift`、`MarkdownBlockParser.swift` 与 `MarkdownMessageView.swift`，使用 Swift Charts 原生渲染 `crab-chart`（9 类图表）与 `crab-kpi`（含迷你趋势线），支持可搜索排序与复制 CSV 的 `crab-table`、`crab-timeline`、`WKWebView` 安全渲染 `mermaid`（含源码降级）以及鉴权拉取桌面 `/api/...` Markdown 图片。
- **个人应用 V2 与实时数据看板**：在「桌面」Tab 新增「应用」分段（`DesktopLink+PersonalApps.swift`、`DesktopPersonalAppsView.swift`），完整对接 `/api/workbench/v2/apps`、`/api/workbench` 与 `/api/workbench/{id}/refresh` 实时快照，原生渲染带单位的 2 列 KPI 指标卡、可手势滑动查看任意月份的 Swift Charts 单调平滑趋势图（防重叠智能抽稀 X 轴）、排行/分布条形图下钻、目标进度条、数据表预览、快捷记录录入与受控行动预览/确认/历史。
- **会议助手跨端协同与 Molt 回滚**：手机语音速记（`VoiceNoteSheet.swift`）支持一键同步到桌面 `/api/meetings` 并选模板自动生成纪要；「桌面」Tab 新增「会议」分段（`DesktopLink+Meetings.swift`、`DesktopMeetingsView.swift`），支持纪要查阅、Copilot 追问及行动项/决策转存；新增会话级与任务运行级 Molt Unified Diff 预览及带 409 冲突检测的安全回滚（`DesktopLink+Molt.swift`、`DesktopMoltSheet.swift`）。
- **Apple 端侧模型、跨端续做卡片、拍一拍整理与 iPad 分栏**：接入 iOS 26+ `FoundationModels`（`OnDeviceFoundationTransport.swift`、`FallbackTextTransport`）支持离线兜底/优先端侧策略；在「今天」页新增跨端「接着做 · 桌面动态」卡片（`TodayResumeCard.swift`）；新增「拍一拍整理」（名片/会议白板/发票票据 Vision OCR + 结构化整理，`PhotoCaptureStructure.swift`、`SnapOrganizeSheet.swift`）；`RootView.swift` 适配 iPad `NavigationSplitView`；拆分 `DesktopLink` 与 `DesktopSessionView` 超大文件；`scripts/sync_version.py` 同步维护 `ios/App/project.yml` 版本号并刷新 `contracts/provider/catalog.json` 预设模型。

### 协作浏览器加速与桌面端稳定性
- 新增 `core/computer/browser_feedback.py`，升级 `core/agent/tools/computer.py`、`core/agent/loop.py` 与 `electron/main.js`：`computer_observe` 支持 `mode`（`auto`/`dom`/`visual`）与区域裁切 `region`，常规表单优先走 DOM 快照与增量 delta 压缩，支持 `label` 唯一标签解析、重复点击防死循环守护、主进程有界静默等待以及简单 DOM 步骤自动降低思考开销。
- 改进 Electron 后端端口检测逻辑：移除在 macOS 异常挂载卷上可能永久阻塞的 `lsof` 进程枚举，改为直接 HTTP 探活并在就绪检查前先展示窗口，避免误连无关服务；补充 `tests/test_computer_tools.py` 与 `electron/test/computer-type.test.js` 回归测试。

### 会议助手解析容错与 macOS 录音修复
- 在 `core/meeting/service.py`、`serve/api/meetings.py` 与 `frontend/src/components/MeetingPanel.tsx` 新增纪要 JSON 容错修复（`repair_minutes_dict` / `_repair_json_text`），自动修复尾逗号、截断或代码块包裹的非规范纪要输出，并新增摘要双击编辑与行动项优先级/勾选交互（补充 `tests/test_meetings.py`、`MeetingPanel.test.tsx`，已同步构建 `src/crabagent/static`）。
- 修复 `electron/helper/macos-helper.swift`（同步重编 `macos-helper`）在 Apple Silicon / 多通道聚合音频设备上启用 VPIO 导致 9 声道下混全零静音及压低通话音量的问题，改为由 `meeting-bridge.js` 做回声去重，并对 >2 通道音频显式指定 `channelMap = [0]`。

---

## [0.22.7] — 修复旧版 LiteLLM 下 ChatGPT 订阅等非 OpenAI 供应商的 AsyncHTTPHandler 兼容报错 (2026-12-30)

### 问题修复
- 修复在 `litellm 1.90.x` 等旧版本（满足 `litellm>=1.40`）中调用 ChatGPT 订阅等非 OpenAI 兼容供应商时触发 `TypeError: AsyncHTTPHandler.__init__() got an unexpected keyword argument 'transport'` 的问题：将 `core/__init__.py` 中的 `_get_pooled_litellm_http_handler()` 改为通过 `AsyncHTTPHandler` 子类覆写 `create_client()` 实现，在全版本 LiteLLM 下均保持 `trust_env=False` 与按供应商显式代理隔离，并补充旧签名回归测试（`tests/test_provider_store.py`）。

---

## [0.22.6] — 富文本可视化套件升级、交互式日历重构、任务归属权隔离与 LLM 代理修复 (2026-12-30)

### 富文本与数据可视化
- 扩展 `RichMarkdown`，新增五类结构化展示能力：可搜索/排序的交互式数据表格（`crab-table` / `DataTableBlock`，支持最高 200 行×30 列、多类型列格式化、数据范围标记及防公式注入的 CSV/TSV 导出）、里程碑/事件时间轴（`crab-timeline` / `TimelineBlock`）、带增删统计与自动折叠的统一 Diff 视图（`diff` / `patch` / `DiffBlock`）、按需加载 KaTeX 的 LaTeX 数学公式（`MathBlock`、`remarkMathInline`，精确区分 `$...$` 行内公式与货币金额），以及支持折叠、全屏与 CSV/TSV 导出的原生 Markdown 表格增强（`MarkdownTableBlock`）。
- 升级 `crab-chart`（`chartSchema.ts`、`ChartCanvas.tsx`、`ChartBlock.tsx`），新增组合图（`composed`）、雷达图（`radar`）、漏斗图（`funnel`）与矩形树图（`treemap`），并支持横向布局、双 Y 轴、堆叠分组（`stackId`）和参考线（`referenceLines`）；升级 `crab-kpi` 卡片，新增 `sentiment`（语义颜色与涨跌方向解耦）、`period`、`baseline`、`description` 与内嵌迷你趋势折线（`sparkline`）。
- 升级 `MermaidDiagram` 与 `VisualizationFrame`，支持跟随主题与自定义配色渲染、自动识别图表标题/类型、滚轮缩放与拖拽平移（`MermaidViewport`）、Portal 全屏查看及按主题背景色导出 PNG；统一将 `MarkdownPanel`、`ResultCompare` 和移动端 `MobileTimeline` 切换至 `RichMarkdown`，并在系统提示词中同步补充新块语法说明（`serve/api/prompt.py`）。

### 日历重构与交互升级
- 重构 `CalendarPage` 并拆分独立排布引擎（`pages/calendar/schedule.ts`、`Grid.tsx`、`calendar.css`），支持时间冲突多列泳道排布、拖拽改期与边缘拉伸调时长（跨夏令时保持本地墙钟时间）、实时当前时间线、键盘快捷键以及一键「发送到对话」联动（`DesktopApp.tsx`）。
- 修复 `core/calendar/store.py`：当 `update_event` 真正修改 `start_time` 时自动重置 `reminder_sent=False`，确保改期日程的提醒能重新触发。

### LLM 代理与直连可靠性修复
- 在 `core/__init__.py` 新增 `_patch_litellm_proxy_support()`，通过按事件循环池化的 `httpx.AsyncClient` / `AsyncHTTPHandler`（强制 `trust_env=False`）及 Responses 桥接上下文，解决 LiteLLM 静默丢弃单请求 `proxy` 参数以及受系统/环境残留死代理干扰直连的问题。
- 在 `core/proxy.py` 新增 `build_llm_httpx_kwargs()`，将模型列表拉取（`provider_store.py`、`serve/api/provider.py`）、额度/余额查询（`serve/api/quota.py`）与 ChatGPT 订阅 OAuth/用量接口（`serve/api/chatgpt_auth.py`）全面统一为显式供应商代理或严格直连。

### 任务归属权与生命周期隔离
- 在 `TaskLifecycleLinker`、`RunRecorder`、`artifact_service`、`completion.py`、`molt/snapshot.py` 与 `serve/api/prompt.py` 贯彻「单轮最多绑定一个活跃任务执行」约束：普通对话默认不绑定任务，避免查询进度等对话误触待办；仅显式工具动作（`task_add(execute_now=true)`、`task_update(status="in_progress")`）或服务端校验过的交接（handoff）才绑定执行。
- 为并行任务工具增加串行锁（`_serialize_binding`），重复启动活跃任务返回 HTTP 409；产物登记、自动校验、Molt 快照与结项判定全部按 `owns_active_run` 严格隔离至当前 `run_id`，移除 `recovery.py` 跨兄弟任务兜底摘要逻辑，并确保启动/交接失败时仅精确收口对应 `run_id`（新增 `tests/test_task_ownership.py` 回归测试）。

---

## [0.22.5] — 实时会议助手、个人应用受控行动、统一额度视图与流式/后台体验升级 (2026-12-30)

### 实时会议助手
- 新增完整的会议助手（`core/meeting/service.py`、`/api/meetings`、`MeetingPanel.tsx`），支持会议记录持久化、实时转写、五套纪要模板（通用/周会/评审/1v1/复盘）、会议 Copilot 问答、转写导入与 Markdown 导出、音频留存以及行动项沉淀到记忆。
- 新增 macOS 麦克风 + 系统音频双路采集（`electron/meeting-bridge.js`、`macos-helper.swift`），内置外放回声去重（`isEchoDuplicate`）、静音/暂停控制及本地 Qwen3-ASR / Apple 听写协同。

### 智能工作台个人应用 — 受控行动（阶段 2）
- 新增 `Spec.actions`（`task`、`calendar`、`report`、`push`），落实「记录 → 动作 → 预览 → 确认/拒绝」全流程（`/api/workbench/v2/apps/actions/preview|decide|revoke` 及最近 100 条历史）。预览 10 分钟有效且重启失效，确认时复核账号、版本、记录状态、撤权标记与目标。
- 本地跟进任务、全天日程与私有报告草稿与回执同事务落库；系统共享 Bark/ntfy 推送仅限管理员，先持久化受理再发送且异常不自动重发。工作室与主对话共用预览保存配置动作，模型只提议定义、不执行动作。

### 统一 Provider 额度与余额
- 升级 `/api/providers/.../quota`，新增剩余优先的标准化结构，清晰区分周期性用量窗口（`kind="quota"`，覆盖 ChatGPT、智谱 Coding Plan、OpenCode Go 及就绪的外部 ACP Agent 如 Antigravity）与现金余额（`kind="balance"`，DeepSeek）；Web 端（`ProviderQuotaCard`）与 iOS 端同步展示进度条与动态重置倒计时。

### Agent 运行、后台联网调研与流式渲染
- 后台委派（`delegate_background`、`background_group_start`）开放 `web_search` 与带 SSRF 防护的 `web_scrape`（`core/agent/background_web.py`），逐跳校验初始目标及 HTTP 重定向，拦截环回/私网/链路本地/Tailscale CGNAT 地址并兼容 TUN fake-ip 代理；同一任务内禁止混用 `read` 与联网工具防外泄，补齐参数 `enum` 与具体错误提示。
- 优化 Mermaid 流程图渲染时机（`streamingCodeBlock.ts`）：按代码块围栏闭合判定而非等待整条消息结束，未闭合时后台预加载引擎，并通过 Context + `memo` 保持组件稳定，避免正文续流与结束时重挂闪烁。
- 重构 `AgentRunBoard`、`AgentRunCard`、`SubAgentCard` 与 `BackgroundTasks`（`useBackgroundTasks`），整合前后台任务运行视图；未匹配的 `/api/*` 路径现直接返回 404 而非回退 SPA 页面。

### iOS 伴侣端与互联体验
- 新增统一 Live Activity 协调器（`BackgroundRunManager.swift`、`DesktopTaskLiveActivity.swift`），整合手机助手、桌面会话与桌面任务，支持防闪烁延迟与退后台即时拉起。
- 新增多桌面横向切换条与实时在线状态、用量统计页 Mac 额度/余额视图，并优化桌面会话、设置与配对体验。
- 改进 Tailscale 地址发现（`serve/api/tailscale.py`、`MobileLinkPanel.tsx`）：未开启 HTTPS Serve 时直接支持 `http://<dns>:5210` 与 Tailscale IP 直连，修复非 macOS 平台开启 `tailscale serve` 的逻辑。

---

## [0.22.4] — 智能工作台与个人应用 (2026-12-29)

- 新增统一工作台、数据连接、记录表单、配置历史及对话工具。写入需人工确认，并复核用户权限和配置、数据版本。
- 前后台子 Agent 共享并发限制，默认 4，可设为 1–32。移动端仪表盘支持按任务状态查询和按需加载会话；改进桌面连接及推送跳转。
- 增加 Excel 读取依赖和 HTTPX SOCKS 支持。

---

## [0.22.3] — 长会话时间轴、用量分析与本地文件链接（2026-12-28）

### 长会话导航
- 聊天和工作模式新增按分支展示的圆点时间轴、日期分组、当前问题高亮、悬停摘要及首尾快捷跳转；窄屏使用弹出列表。扩大纵向可用范围，圆点缩至 6 px。
- 根据回复长度、工具调用、迭代和结果量计算相对间距，桌面端为 16–56 px，窄屏最小 36 px。执行中末段可动态增长，预览显示工具次数及可用的耗时记录。
- 新增轻量问题索引 `/api/sessions/{session_id}/outline`，支持增量刷新、已压缩历史；工具返回的图片计入原问题的回复量，不另起提问轮次。时间轴只渲染可见范围附近的节点。跳转时按游标直接读取目标页，历史浏览与实时输出分离，支持双向翻页、图片懒加载及返回原位置。切换分支或会话会取消旧请求。

### 用量分析
- 拆分概览、会话明细和全年视图，按需加载明细与热力图。新增趋势图例、峰值与精确数值提示，改进同名项目辨识及窄屏布局；切换视图保留搜索词和排序。
- 后端先按项目、时间、会话标题或 ID 筛选，再按消耗、最近活动、缓存率或调用次数稳定排序并分页。修复仅搜索和排序已加载会话的问题。
- 统一概览、列表与展开明细的统计周期。桌面和窄屏均可查看模型汇总，并从最新记录开始逐批展开调用时间、Agent、模型、输入、输出和缓存量。

### 工作区与工程维护
- 修复 Markdown 中本地 `file:///` 链接、行列号片段和视频预览的路径解析；不再为无效链接或远程文件 URI 生成可点击的空链接。
- 补充问题索引与动态定位、用量筛选、文件链接和媒体预览回归测试；忽略本地音频测试产物，更新双语界面文案和前端构建资源。

## [0.22.2] — 音频生成、工作区预览与工具权限（2026-12-25）

### 新增
- 内置 OpenAI Sound 工具 `audio_generate`，生成 1–30 秒 WAV 音效、环境声或纯音乐，校验下载结果与音频格式。
- 内置 `narration_generate`，通过 Edge TTS 生成 MP3 和同步 SRT，支持音色、语速、音量、音调及实际时长读取。音频与字幕按实际输出路径登记为任务成果。

### 界面与工作区
- Agent 详情改为可展开的权限统计，包含拒绝项。新建、编辑和默认权限共用分类列表，支持搜索、按状态筛选和自适应多列布局；更新中英文界面。
- 聊天链接、文件树和文件浏览器统一识别工作区文件。代码、Markdown、HTML 和 Office 文件进入对应面板；图片、音频和视频使用共享预览窗口，其他文件可下载。修正移动端打开文件、重复预览及旧请求覆盖新选择的问题。

### 修复与构建
- 标题、反思和子 Agent 后台任务优先沿用实际解析的供应商；偏好提取和记忆合并统一解析模型与参数，避免 ChatGPT 订阅请求误走普通 API、提示缺少凭据。跳过已停用的订阅供应商。
- macOS、Windows 和 `--build-desktop` 共用构建依赖清单，安装与冻结使用同一解释器。两份桌面 spec 补齐 WAV 解析、旁白与时长依赖，增加缺失检查；`edge-tts` 最低版本提高到 7.4.2，修复旧版 7.2.8 的握手 403。已有桌面安装需重新构建或更新。
- 增加媒体、权限、音频工具与构建依赖回归测试，更新后台任务的离线供应商模拟。

## [0.22.1] — 邀请注册、账号安全与桌面端修复（2026-12-24）

### 账号与访问控制
- **升级注意：** 默认关闭公开注册。管理员可在「设置 → 账号安全」生成、复制、替换或撤销 24 小时单次邀请码。服务端只存摘要，创建账号与核销在同一事务内完成；同一来源每分钟最多尝试注册 10 次。
- 新增网页修改密码，校验当前密码并轮换登录凭证版本。数据库自动补列；文件访问、事件流重连、回放和桌宠接口同步校验旧凭证。已配对设备不受网页改密影响。
- 普通成员设置页仅保留修改密码和主题，限制通用设置接口的全局配置读写。此版本未实现全局事件或宿主机工具的完整用户隔离。

### 聊天、模型与桌面端
- 工作区视频链接可在聊天中打开播放器并下载。修复消息气泡重复展示工作区引用、流式输出时滚轮滚动卡住的问题。
- 自定义模型别名支持显式配置视觉能力，统一聊天、浏览器和文件读取工具的视觉判断（#1）。
- 清理无效登录值，令牌变更后重建全局事件连接。桌宠独立加载，改进透明背景、登录凭证获取和管理员改密后的启动行为。

### 构建与版本
- 修复桌面后端误报 `v0.0.0`。源码读取 `pyproject.toml`，pip 安装读取包元数据，冻结应用读取内置版本；两条桌面构建路径均校验 Electron 版本。`python3 scripts/sync_version.py --check` 可只读核对版本。

## [0.22.0] — 前端重大改版与工作区升级：全新暖中性视觉、命令面板、轮次活动折叠、悬浮待办审批坞、本轮差异视图与文件树重构 (2026-12-23)

### 前端重大改版与对话体验
- **全新暖中性设计系统与桌面外观**：默认双主题升级为更克制的暖炭黑（`#141413`）与暖雪白（`#faf9f7`）配色系统（`index.css`、`theme.tsx`、`theme-colors.ts`），同时在主题设置中保留「经典暖棕」一键预设（`CLASSIC_WARM_COLORS`）。统一了 Agents、记忆、协作、用量等管理页顶栏（`ManagementHeader`），精简顶部导航栏（`NavBar`）并内联全文索引进度条（`FtsStatusBar`），为 macOS Electron 窗口启用了 `hiddenInset` 融合标题栏（`electron/main.js`）。
- **全局命令面板（`⌘K` / `Ctrl+K`）**：新增 `CommandPalette`（支持从顶栏入口或 `⌘K` / `Ctrl+K` 随时呼出），一站式支持页面跳转、快捷操作（新对话、模型提供商、MCP、技能、任务、定时任务、明暗切换）、工作区切换、近期会话与历史会话全文检索。
- **轮次活动折叠与阅读体验**：新增 `TurnActivityGroup`（`turnActivity.ts`），将单轮连续的工具调用、思考过程与文件写入聚合成清晰紧凑的摘要条，并内联展示改动文件；新增独立计时的「等待模型响应」提示（`ModelWait`），切会话时记忆阅读滚动位置；会话侧栏升级为按时间自然分组（`sessionGroups.ts`：置顶、今天、昨天、本周、上周、更早、语音任务）。
- **悬浮待审批 / 待回答坞（`PendingActionDock`）**：将未处理的工具授权与 Agent 提问固定锚定在输入框上方，回看历史消息时也不会错过待处理请求；支持多请求切换、草稿保留以及快捷键操作（`⌘↵` / `Ctrl+↵` 同意、`Esc` 拒绝）。
- **统一输入栏与草稿容错（`ChatComposerBar` / `chatDraft.ts`）**：整合 Agent、模型、思考强度选择器以及附件、工作区文件引用标签与拖拽投递，发送失败时自动保留并合并草稿内容，防止误丢输入。
- **轮次统计、实时上下文占比与按需截图预览**：推出 `TurnStats` 展示末步调用的输入 / 缓存 / 输出明细（多步迭代悬停可看累计消耗）、工具调用次数以及可展开的「本轮受管写入（Molt）」统一差异视图；在 `TokenUsage` 中持久化 `context_tokens` 与 `context_limit`（同时覆盖标准循环与 ACP 会话），使 `SessionStatsBar` 准确反映当前上下文占用并在压缩后正确清零；工具截图改为按需懒加载的 `ToolVisualButton` 弹窗（支持失败重试），保持对话流清爽。
- **任务成果卡片与原文定位**：`TaskResultItem` 新增 `TaskResultSummary`（可折叠的惰性 Markdown 摘要 + 全屏「大窗阅读」视图）、真实校验/检查状态徽章，以及一键「定位原文」跳转（同时移除了普通点击助手消息时误触发的焦点绿框）。
- **Agent 运行看板与子 Agent 优化**：改版 `AgentRunBoard`、`AgentRunCard` 与 `SubAgentCard`，新增状态筛选（全部 / 进行中 / 完成 / 失败）、实时耗时计时、更简洁的任务与步骤文案（`agentPresentation.ts`），并在对话历史中持久化失败的同步子 Agent 卡片。

### 工作区与文件树全面升级
- **工作模式统一画布顶栏（`WorkspaceCanvasHeader`）**：将「文档与代码」「会议记录」「协作浏览器」收拢为分段标签页，配以当前打开文件胶囊与工作区切换控制。
- **文件浏览器与文件树重构（`FileBrowser` / `FileTree`）**：新增目录展开状态持久化、子目录懒加载、按扩展名区分的文件类型图标（`FileTypeIcon`）、Git 变更角标（`gitMarks`）、可折叠「收藏」与「最近打开」列表、缓存目录显隐切换、行内新建 / 重命名 / 删除、拖拽移动以及一键全部折叠。
- **零抖动文件引用体验（`workspaceReferences.ts`）**：悬停任意文件或文件夹即可通过行内「添加到对话」图标一键引用，也支持右键菜单与直接拖入输入框（带工作区路径越界校验）；按住 `Cmd/Ctrl` 或 `Shift` 多选 ≥2 项时，批量操作栏改为在文件树底部贴底浮出，展开目录或点选单项再也不会把文件树往下推。

### 后端可靠性、安全与工具加固
- **不可变本轮差异与 Molt 归属校验**：新增 `TurnChanges`（`core/molt/turn.py`），接入 `write_file`、`edit_file`、`prompt.py` 与同步 `spawn_sub_agent`，记录有界的本轮受管文件差异（自动排除终端副作用及 `.env`/密钥等敏感文件）；加固 `/api/sessions/{session_id}/molts/*`，校验快照必须归属当前会话与工作区（`_owned_molt`）。
- **`bash` 工具工作目录严格校验**：`core/agent/tools/bash.py` 强制按当前会话工作区解析 `workdir`，遇到非法工作区直接报错而非静默回退到服务端目录，并在加载 Unix 登录配置后显式恢复目标目录（覆盖前台与后台命令）。
- **任务成果摘要跨轮隔离**：修复 `TaskLifecycleLinker`（`core/task/service.py`）收尾时误回读历史轮次助手消息的问题，避免不同轮次的成果摘要串台。
- **macOS 桌面控制慢轮次输入宽限**：为不依赖坐标的窗口级输入（`macos_type`、`macos_key`、居中 `macos_scroll` 及非坐标 `macos_act`）增加 90 秒宽限期（`_WINDOW_INPUT_TTL`），在复核实时窗口与 PID 匹配后放行，减少慢响应模型触发误报 `STALE_OBSERVATION`，同时保持坐标类操作的新鲜度约束不变。

## [0.21.6] — Link 设备互联（实验性）、受管 pip 升级与共享审批 (2026-12-22)

- **Link 设备配对**：设置新增「设备互联」页面，支持通过 Tailscale IPv4 对端的 5210 端口直接连接 CrabAgent。配对码一次性、五分钟有效，委派任务、审批委派任务、管理升级分别授权。桌面凭据独立于普通登录和手机设备 Token；出站凭据加密保存，入站凭据摘要保存。控制端离线时也应在目标端撤销授权。
- **任务委派与审批**：可向配对节点默认工作区委派文本任务，轮询有限的近期任务摘要和结果；重复提交使用持久化回执。共享审批在桌面和手机间只接受首个有效决策，决策前校验资源版本并绑定完整工具参数，远程审批仅限该设备自己委派的任务。授权确认不会绕过操作系统权限限制。
- **受管 pip 升级（实验性）**：`crabagent --serve --link-updates` 启用前台独立托管器，普通 `--serve` 行为不变。管理员凭终端授权码和短期票据确认较新的稳定版 wheel；新版预装独立目录，检查依赖与启动，备份 SQLite 并验证 `/health`。失败尝试恢复旧程序，不恢复数据库；请独立备份并保留本机恢复途径。Windows 端到端升级尚待验证。`crabagent --set-admin-password` 可在本地终端修改初始管理员密码。
- **对话内设备工具**：与出站配对关联的管理员直连 Web 主会话可使用六个 Link 工具：查询设备、查询状态或版本、确认后委派新任务、查询远端任务状态和成果摘要。子 Agent、自动续跑、远端交接与手机 Token 会话不会获得这些工具；不提供任意 URL、自助配对或审批/执行升级工具。Link 整体仍为实验性，跨设备及 iPhone 流程需分别实机验收。

## [0.21.5] — 消息游标分页、移动控制台聚合、语音定稿诊断与 iOS 桌面附件 (2026-12-21)

- **消息历史与流式顺序**：新增游标分页接口 `GET /api/sessions/{id}/message-page` 及 `messages(conversation_id, branch_id, sequence, id)` 复合索引。Web 对话默认仅加载最新一页，按需向前加载更早消息并增量追平尾部，避免与运行中实时消息重复。修正 SSE 流中 `text_done` 越过滞后 `text_delta` 导致已定稿气泡被追加重复片段的问题。
- **前端性能与列表检索**：对 `DesktopApp`、`MobileConsole`、`DesktopPet` 及 Recharts 图表组件（`ChartCanvas`、`AgentGrowthChart`）进行按需代码拆分，移除未使用的 `TodoWidget`。为 Agents、记忆、协作、用量与日历页面补齐统一搜索/筛选/重置（`ListSearch`）、过期请求防护与失败重试，用量页支持展开全部排行。
- **移动控制台与文件上传**：新增 `GET /api/mobile/dashboard` 聚合待审批请求、运行中 Agent 与待办任务，支持分区块容错与局部过期提示；`MobileTaskFlow` 改用可见性感知轮询（`useVisiblePoll`）与空闲退避，切离 `MobileTimeline` 时暂停后台任务轮询。加固 `/api/files/upload` 对空名/点号文件名与同秒重名上传的处理。
- **Mac 语音定稿诊断与打包修复**：修复 Electron 打包后 `app.asar` 根目录下 `voice_asr.py` 的 `app.asar.unpacked` 路径解析。端到端上报实际采用的定稿引擎（Qwen 1.7B / Qwen 0.6B / Apple）、冷启动或回退原因与耗时，展示于语音悬浮窗标题栏并输出不含转写正文的结构化 `[voice-asr]` 日志。
- **iOS 源码**：桌面会话新增相册、拍照、文稿扫描与文件附件上传（`/api/files/upload`）、缩略图懒加载缓存以及游标分页历史（兼容旧版服务端回退）；本机对话支持每页 100 条分页加载并新增 Markdown 块级/行内渲染缓存（`MarkdownRenderCache`）；合并 `DesktopLink` 并发刷新并缓存能力/供应商/ACP 模型元数据；将后台任务、提醒事项、通讯录与分享扩展的异步回调移出 `@MainActor`，避免 Swift 6 执行器断言崩溃。更新 Python 包不会更新手机 App。

## [0.21.4] — 本地语音定稿、模型管理与 ACP 桌面控制 (2026-12-19)

- **Mac 语音识别**：Apple 中文听写提供实时字幕和术语提示。Apple Silicon 可选 Qwen3-ASR 1.7B 或 0.6B（4 bit）本地定稿。录音通过内存管道传递；模型异常或超时回退到 Apple，空闲五分钟释放推理进程。
- **模型管理**：首次手动启用时可跳过下载。设置页显示文件占用、下载源、进度、速度与预计剩余时间，可切换、续传、重新安装或确认删除。模型文件优先使用 ModelScope，失败时切换 Hugging Face，并检查 SHA-256。新增 `scripts/asr_bench` 对比工具。
- **语音与 ACP**：支持选择已就绪的外部 Agent，校验模型与推理强度。桌面桥可用时，通过本机临时 MCP 服务连接 macOS 工具，复用应用授权和语音插话控制，不修改外部 Agent 的全局配置。
- **悬浮窗**：简化工具状态与截图提示，支持表格和长回复自动展开，新录音恢复紧凑显示。

## [0.21.3] — 记忆核对、离线检索与日程查询（2026-12-18）

- **记忆管理**：支持搜索、分页、暂停与恢复、从引用跳转、首轮召回试查、正文历史和确认替代。健康度页区分向量覆盖、相似候选、报告阈值与自动写入结果。阈值不是删除建议。
- **召回与写入**：统一主对话与子任务的相关性筛选，降低路径、日期和泛交接语句的误召回。临时状态随时间降权；加强原话证据和冲突校验。自动经验在 SQLite 事务内查重，保留不同条件，过滤反思草稿。自动压缩与批量整理保护暂停项和替代链。
- **桌面构建**：通过 CLI 和 Windows/macOS 构建脚本准备 BGE ONNX 离线编码器。桌面构建需对应依赖及模型缓存；普通 Python wheel 不内置权重。
- **聊天与模型**：修正流式回复、嵌套滚动和内容收缩时的跟随行为；扩展 DeepSeek Flash 视觉能力识别，为 `deepseek-v4.1-flash-fast` 配置 100 万上下文。
- **iOS 源码**：修正后台任务回调的线程隔离；新增按日期查询系统日历。隐私变化：开启“显示详情”时，助手可把标题、地点、日历名称与备注摘要发给模型。仅需要时间时请用“仅忙碌时段”。更新 Python 包不会更新手机 App。

---

## [0.21.2] — 桌宠气泡优化、对话桌面控制悬浮反馈与过期请求清理（2026-12-17）

### 新增
- **对话触发 macOS 控制的悬浮窗实时反馈**：普通聊天会话调用 `macos_*` 工具时，也会向 macOS 悬浮 HUD 推送只读实时进度帧（`computerFeedback.ts`、`voice-bridge.js`、`voice-hud.js`），与语音任务互不干扰。
- **iOS `FoundationModels` 真机诊断入口**：在 iOS **设置 → 存储与维护** 中新增苹果端侧模型检测（`FoundationModelsProbe.swift`、`DiagnosticsView.swift`），可一键实测 `SystemLanguageModel` 与 `PrivateCloudComputeLanguageModel` 可用性、结构化提取和工具调用。

### 改进与修复
- **桌宠气泡与工具文案优化**：后端 `/api/agents/monitor/summary` 将 ACP `kind:title`（如长命令行 `execute:...`）、内置工具与 MCP 工具名统一归一化为简短中文状态文案，不再把整条命令行或长路径塞进气泡；补齐 `petStateMachine.ts` 对 ACP 工具前缀的动作映射；气泡正文限制两行并开启强制折行（`pet.css`），防止长字符串溢出右边界或撑高桌宠窗口。
- **过期等待请求自动清理**：在 `get_attention_summary` 中增加读取时过期清理，并在实时确认/提问超时或取消时同步将持久化 `TaskRequest` 标记为 `expired`（`attention.py`、`request_service.py`、`confirm.py`、`input.py`），避免过期请求导致桌宠或通知铃铛一直提示待处理。
- **路由匹配修复**：抽离 `pageFromHash` 与 `isMobileHash`（`frontend/src/lib/routes.ts`），修复 `#/memory` 被误判为 `#/m` 移动控制台路由的问题。

## [0.21.1] — 独立语音任务与设置页改版（2026-12-17）

### 新增
- macOS 语音助手支持跨页面运行、托盘开关和可选的应用启动时开启。悬浮窗支持提问、语音选项、多选及可配置的播报和自动隐藏。
- 语音会话支持按应用延续、每次新建、最近任务或当前对话。新增个人助手工作空间、独立模型与 Agent 配置、会话来源记录和可折叠语音任务分组。配置不可用时提示，不静默切换供应商。

### 改进与修复
- 设置页改为分组侧栏和关键词搜索，增加未保存标记、固定保存入口、历史导航及窄屏分类菜单；语音设置分区展示并自动保存在本机。
- macOS 控制按会话及分支短时缓存视觉状态，后续操作前重新核对窗口画面，减少无效的观察过期提示。
- 更新 DeepSeek Flash 系列上下文与图片能力识别，兼容带供应商前缀的模型名；改进图片不受支持时的降级、图片大小估算及默认推理强度校验。
- 补充语音路由、交互、设置、会话列表、悬浮窗、桌面控制和模型能力回归测试。

## [0.21.0] — CrabClaw（蟹钳）Computer Use：macOS 语音控电脑、融合视觉/SoM 宏操作、局部 OCR 精确定位与前端消息重载防抖（2026-12-16）

### 新增

- **macOS 按住说话（Push-to-Talk）语音控电脑与执行中插话打断。**
  - 在 `macos-helper.swift` 新增独立进程本机语音识别（`VoiceClip`，基于 macOS 26 `SpeechAnalyzer` / `DictationTranscriber`），配套 Electron 语音桥接（`voice-bridge.js`）、沙箱化置顶无焦点悬浮窗（`voice-hud.js` / `voice-hud.html`）以及前端语音按钮与状态流（`VoiceButton.tsx`、`voiceRun.ts`、`voiceFeedback.ts`）。
  - 新增 `VoiceControl` 派发门闸（`core/agent/voice_control.py`）与 `POST /sessions/{id}/voice-control` 控制接口（`hold`/`cancel`/`speech`/`pause`/`resume`/`stop`），贯通 `loop.py`、`registry.py`、`computer.py`、`macos_computer.py` 及同步子 Agent（`agents.py`），支持语音口令随时暂停、停止或插话纠正并立即作废旧计划。
- **常驻 macOS Helper 守护进程、融合视觉观察（SoM）、`macos_act` 宏、屏幕标注与即时接管。**
  - `src/crabagent/electron/helper/macos-helper.swift` 升级为常驻 `--daemon`：新增 `macos_observe(with_screenshot=True, som=True)` 单次完成截屏 + AX 树 + Set-of-Mark 编号标注；新增 `macos_act`（1..6 步宏，默认 `coord_space="window"` 与 `observe_after=true`，动作后自动做双帧画面稳定等待并回传 `settledMs` / `settled=false`）；新增 `macos_annotate`（基于本机 Vision OCR 贴合文本边界的透明方框、高亮、圆圈与毛玻璃摘要卡片）。
  - 新增 `TakeoverMonitor` / `TakeoverState`（移动物理鼠标、点击或双击 Esc 立即暂停桌面与浏览器自动化），并在 `frontend/src/App.tsx` 与 `DesktopPet.tsx` 增加顶部实时控制横幅与用户接管恢复提示。
- **可选语义视觉定位（`click_target`）：AX + 同帧局部 Vision OCR 双路径坐标提交。**
  - 新增 `core/agent/tools/macos_target.py` 与 daemon 内 `NavStore` / `NavFrame` / `NavIndex` / `NavQuery`（默认关闭，通过 `CRAB_MACOS_TARGET_NAVIGATION=1`、`CRAB_MACOS_TARGET_PREVIEW=1`、`CRAB_MACOS_TARGET_PREFETCH=1` 开关控制）。
  - 定位页码（`page_number`）与精确文本（`text`）时优先 AX，AX 缺失（如默认启动的 Chrome）自动回退同帧局部区域 Vision OCR（1x 截图翻页优先 3x 放大、结构化分页校验、点击前 `framesMatch` + `patchMatches` 实时邻域复核、点击后双帧稳定截屏回传，并在 `main.js` 自动穿透悬浮 HUD）。
  - 放宽 `navCommit` 至任意用户白名单应用与常见可点击 AX 角色，同时通过 `isSafeNavQuery` 统一收敛中英文高风险动作拦截（删除、支付、提交、发送、确认、授权、重置、撤销、修改、新增、取消订单、退款等）。
  - 补齐自动化单测与回放套件（`tests/test_macos_target.py`、`tests/test_voice_target.py`、`tests/test_voice_interrupt.py`、`src/crabagent/electron/test/voice-bridge.test.js`、`src/crabagent/electron/test/visual-targeting/`）。

### 改进

- **协作浏览器 `computer_act` 连续动作与观察预算升级。**
  - `computer_act` 单次动作链上限提至 4 步（支持 `type_text → keypress` 与 `click → wait` 连续执行），新增 `observe_after=true` 动作后自动回图与 DOM 刷新，扩展按键枚举（`Backspace`/`Space`/`PageUp`/`PageDown`/`Home`/`End`），单任务观察预算从 20 提升至 60（`core/computer/session.py`）。
- **多模态上下文体积控制与坐标有效期刷新。**
  - `core/agent/loop.py` 限制发给模型的历史工具截图最多保留最近 3 张（`_MAX_RECENT_TOOL_IMAGES = 3`）；`macos_computer.py` 新增 `_refresh_coordinates`，在观察超期（90 秒内）时重抓一帧比对 SHA-256 与窗口几何，画面未变则安全放行。

### 修复

- **前端运行结束重载消息防重复与引用稳定。**
  - 在 `frontend/src/lib/messageTransforms.ts` 与 `frontend/src/hooks/useChatState.ts` 新增 `reconcileMessagesAfterReload()` 和 `isPendingLiveInteraction()`，确保超过 1000 条消息滑动窗口或已处理确认卡在重载后不会被错误追加到对话底部，同时复用未变消息对象引用以减少重渲染并保留已懒加载图片。
- **浏览器 AX 树抖动与表格单元格重复命中修复。**
  - 将 `NavIndex.fingerprint` 收敛到 `AXWebArea` 子树内以忽略 Chrome 窗口控件抖动，并去重包裹同名可点击链接（`<a>`）的非可点击父单元格（`<td>`）。

---

## [0.20.9] — 修复 ChatGPT 订阅缓存命中率（0% → 97%–99%）与跨工作区回复图片加载（2026-12-15）

### 修复

- **ChatGPT 订阅（Codex Responses API）Prompt 缓存命中率修复。**
  - 在 `core/provider_store.py`、`core/agent/loop.py` 与手动压缩接口 `serve/api/session.py` 中，将会话 `session_id`（无会话运行时回落至 `run_id`）通过 `uuid5` 确定性映射为标准连字符 RFC-4122 UUID，并稳定透传 `metadata.session_id`、`extra_headers.session_id` 与 `prompt_cache_key`，解决每次调用生成随机 UUID 及非 UUID 会话 ID 被 Codex 后端忽略导致缓存路由失效的问题。
  - 在 `core/__init__.py` 中为 LiteLLM 的 `ChatGPTResponsesAPIConfig.transform_responses_api_request` 增加缓存适配补丁：保留 `prompt_cache_key`，并将 CrabAgent 系统提示词从 Codex 后端永不缓存的顶层 `instructions` 移入 `input[0]`（`role="developer"`）同时精简 `instructions`，实测 `gpt-6.3-astra` 缓存命中率从 0% 提升至 97%–99%。
- **消除多轮对话前缀漂移。**
  - 在 `serve/services/message.py` 的 `message_to_dict()` 中新增 `_is_content_blocks()` 校验，仅对合法多模态块列表做反序列化，避免工具返回的普通 JSON 数组字符串（如 `[{"id": 1}]`、`["a", "b"]`、`[]`）在次轮从数据库重载时被误改写或清空。
  - 在 `serve/api/prompt.py` 中将 `image_edit` 提示固定进静态 `system_prompt`（不再随单轮是否带图增删），并在工具列表过滤后同步修正已落库的 `agent_switch` 消息内容，保证首轮与次轮历史前缀逐字节一致。
- **修复大模型回复中跨工作区相对路径图片无法显示。**
  - 为 `GET /api/files/image`（`serve/api/files.py`）新增可选 `workspace` 查询参数（保留 `_resolve_path()` 防越界校验），并在前端将当前会话工作区沿 `ChatPage` → `ChatPanel` → `MessageItem` → `RichMarkdown` → `markdownImageUrl` → `getImageUrl` 透传，使非启动目录下的相对路径 Markdown 图片（如 `![优化前](shots/p22/before.png)`）能够正常加载。

---

## [0.20.8] — 前后端体验与流式稳定性全面优化、移动端工作区白名单及 iOS 桌面会话升级（2026-12-14）

### 新增

- **手机连接（Mobile Link）工作区白名单与增强 Handoff 控制。**
  - 在 `/api/pairing/config` 新增 `allowed_workspaces` 允许访问工作区白名单配置，`/api/mobile/capabilities` 与 `/api/handoff` 统一走 `resolve_mobile_workspaces` 校验，并在前端 `MobileLinkPanel.tsx` 提供配置界面。
  - `/api/handoff`（JSON 与 multipart）新增 `provider` 与 `reasoning_effort` 参数透传，并通过 `core/acp/setup.py` 的 `evaluate_availability` 统一桌面端与移动端对 ACP Agent 可用状态的判断。
- **iOS（`ios/`，仅源码）：桌面会话内切换 Agent / 模型 / 思考强度与内联审批。**
  - 升级 `DesktopSessionView`、`DesktopView`、`DesktopHandoffSheet`、`DesktopTaskView`、`DesktopLink` 与 `DesktopEventStream`，支持在会话顶部直接切换桌面 Agent（含 ACP）、模型与思考强度，并在会话内实时弹出待审批权限与提问的内联处理横幅。

### 改进

- **前端对话渲染、输入交互与工作区面板全面打磨。**
  - 将大模型回复底部的「复制 / 重试 / 分支」操作栏收敛到每轮会话末尾（且仅最新一轮与错误消息提供「重试」），本地化按钮文案，并将回底按钮移出滚动文档流避免抖动。
  - 思考块长度统计改为中文按字、英文按词并带明确单位（`textMetrics.ts`），同时区分流式中的「思考中…」与已完成的「思考过程」状态。
  - 优化 `CodeBlock`（长代码块折叠与双 `<code>` 修复）、`RichMarkdown`（表格横向滚动与图片灯箱）、`ToolResultRender`（移动端竖排 Diff 与截断展开）、`ChatInput`（纯附件发送、分会话草稿与中文输入法防护）、`SessionList`（搜索/IME/触控菜单）、`ModelSelector` / `AcpModelPicker` 及 `MessageItem`（工具/思考状态指示与展开箭头）。
  - 全局 SSE 合并至 `WorkStatusProvider` 单连接，补齐 `useSSE` 断线重连追帧与 `session_updated` 实时刷新标题。
  - 工作区与设置页升级：Work 模式左侧对话栏支持拖拽调宽、`CodePanel` 多标签切换不再卸载重建、`FileTree` 改为原地刷新与 `ConfirmDialog`、`DocumentPanel` 去重顶栏并在忙碌时暂停外部变更轮询、统一 Hash 路由同步、从 `ProviderPanel` 彻底移除已退役的 `gemini-subscription` OAuth 界面，并完善 `SettingsPage`、`AgentsPage`、`MemoryPage`、`UsagePage`、`CalendarPage`、`PetsSettingsPanel` 与 `MobileConsole` 的交互细节。
- **ACP 权限展示与 GPT-6 模型列表同步。**
  - `core/acp/permission.py` 从 `rawInput` 提取 `CommandLine` 与文件路径，使审批卡片展示完整命令与目标文件。
  - 更新 `core/provider_store.py` 与 `core/agent/token_limits.py` 中的 ChatGPT Plus 兜底模型列表（新增 `gpt-6.3-astra`、`gpt-6.2-sol`、`gpt-6.2-astra`）及 872K 上下文上限。

### 修复

- **后端 SSE 投递、中断落库、定时任务收口与接口边界问题。**
  - 修复 `/events/global` 活跃连接 120 秒被误回收的问题，扩大关键 SSE 事件保护集且队列溢出时不再驱逐在线连接。
  - 为 `_start_prompt` 加 `_session_locks` 防并发启动竞争，将 `persistence.finalize()` 提前至 `AGENT_END` 之前；`asyncio.CancelledError` 中断时保留已生成的部分正文与思考内容；确认/提问超时后通过 `REQUEST_RESOLVED` 自动清理卡片并完整保留 `USER_INPUT_REQUEST` 元数据；允许兜底标题被异步升级并广播 `SESSION_UPDATED`；将 FTS 索引移出落库主路径。
  - 修复 `SchedulerService` 从未发出 `AGENT_END` / `AGENT_ERROR` 终止事件（含 600 秒超时取消）导致定时运行在重启前长期残留为「处理中」幽灵项的问题；优化 `recover_interrupted_state()`，手机 handoff 外层追踪任务重启恢复时若同会话关联子任务已交付成果，自动继承摘要为 `partial` 而非误标失败。
  - 修复 `PATCH /providers/{name}` 提前返回导致后续字段无法更新的 Bug、修复 `POST /sessions/{id}/compress` 的 `session_id` 与 SSE 流问题、加固 `/files/download` 空载荷与已吊销设备校验并将上传移入线程池，同时为 `GET /sessions` 增加 `limit`/`offset` 分页参数。

---

## [0.20.7] — 修复后端事件循环卡死与前端连接池阻塞、iOS 体验大改版（2026-12-10）

### 修复

- **彻底修复后台记忆压缩反复导致整个服务卡死 15–17 秒的问题。**
  - 将 `core/memory_batch_merge.py` 中 $O(N^2)$ 两两相似度计算抽为 `_find_candidate_pairs()` 并移至 `asyncio.to_thread()` 执行，同时按作用域预分组、复用 `SequenceMatcher.set_seq2()` 并加入长度比与 `quick_ratio()` 上界剪枝，650 条记忆耗时从主循环 ~15 秒降至工作线程 <0.7 秒。
  - 加固 `_recall_without_embeddings()` 与合并决策解析：修复思考模型返回 `content=None` 引发的 `AttributeError`、将默认 `max_tokens` 提升至 4000 避免截断 JSON，并兼容已提供候选对的反转顺序 `[b, a]`（同时保留拒绝未提供 ID 的安全校验）。
  - 在 `core/memory_compaction.py` 为后台 `schedule_compaction()` 增加 10 分钟失败冷却（`COMPACTION_FAILURE_COOLDOWN_SECONDS`），避免合并失败时每次写入记忆都立刻死循环重试。
- **消除后端其余同步阻塞点与子进程泄漏。**
  - `/api/files/tree` 改为 `asyncio.to_thread()` + `os.scandir()`，跳过大目录（`node_modules`、`build`、`dist` 等）的自动递归并限制单层数量；`/api/files/read` 与 `delete_entry` 的磁盘读写移入线程池。
  - `/api/files/git-status` 与 `/api/files/git-diff` 在超时或取消时强制 `kill()` 并回收 `git` 子进程，防止僵尸进程堆积。
  - 将 `web_scrape` 的 HTML 解析（Scrapling / lxml）与邮件 `test_connection` 的同步 socket 检测移入 `asyncio.to_thread()`。
  - 为 `GET /api/providers/{name}/models` 增加 120 秒 TTL 缓存与并发合并（singleflight），并在供应商增删改时自动失效，避免切回窗口时并发拉取占满连接池。
- **缓解 Electron / Chromium 下 HTTP/1.1 6 连接池在切换会话/工作区时被挤满的问题。**
  - 修复 `FileBrowser` 同时挂载桌面端与移动端两套 DOM 导致每次切换双倍发出 `git-status` 和 `molts` 请求的问题，右侧栏折叠时不再拉取 `/api/files/tree`，并为 `FileBrowser`、`GitChanges`、`MoltTimeline` 补齐 `AbortController` 取消机制。
  - 为 `WorkspaceSwitcher`、`useChatState`、`DesktopPet`、`ChatPage`（ACP 模型目录刷新）、`useModelSelector` 与 `BackgroundTasks` 补齐防重入锁或隐藏页暂停，防止慢响应时轮询请求堆积。

### 改进

- **iOS（`ios/`，仅源码）：对话界面、技能工作台、桌面/今日/笔记/记忆与全局搜索全面升级。**
  - 全面优化 `ChatView`、`MarkdownMessageView`、`SkillsPanelView`、`DesktopSessionView`、`TodayView`、`NotesPanelView`、`MemoryPanelView`、`SettingsView` 与全局搜索，并同步增强 `AgentCore`（`SkillRuntime`、`SkillStore`、`ChatViewModel`）与 `ProviderKit`（`AnthropicAdapter`、`ChatCompletionsAdapter`、`SSEParser`、`KeychainCredentials`）。

---

## [0.20.6] — ACP 原生图片转发、Google 账号验证引导与 iOS 修复（2026-12-09）

### 新增

- **ACP 对话模式原生图片转发（支持本地路径降级）。**
  - 与声明了 `agentCapabilities.promptCapabilities.image` 的外部 ACP Agent（如 Antigravity）对话时，用户粘贴/上传的截图（`req.images`）和消息中的本地图片路径会自动编码为标准 ACP `{"type": "image", "mimeType", "data"}` 块（单图上限 15 MB）随 `session/prompt` 直接发送，模型首轮即可直接看图，无需再调文件读取工具。
  - 若外部 Agent 未声明图片能力或图片超限，自动在文本末尾附带已保存的本地 `file_path` 供其读取；会话无法 `session/resume` 而重放历史摘要时，也会保留历史多模态消息的 `[图片: <file_path>]` 标注。
- **Antigravity ACP 账号验证引导（`verification_required`）。**
  - 检测官方 `agy usage` 返回的 Google 账号验证提示，严格校验验证链接仅允许官方 `accounts.google.com/v3/signin/continue` 地址（不落库、接口返回 `Cache-Control: no-store`），并在 Agent 状态与模型目录接口透出 `verification_required`。
  - 聊天页 `AcpModelPicker` 在需要验证时展示「验证 Google 账号」入口，点击直达 Agents 页的 Antigravity 配置完成验证并重新检查连接。

### 修复

- **iOS（`ios/`，仅源码）：技能脚本参数提取与提示词防臆造。**
  - 重写 `SkillPackageStore.argumentHint(_:)`，完整支持多行 `parser.add_argument(...)`（如 `data-analytics` 的 `--tenant`、`--list-tenants`）、短参数在前与注释跳过，遇关键字参数（`help=...`）即停止，避免误抓帮助文案里的伪标志。
  - 收紧 `run_skill_script` 工具描述与系统提示词，明确要求只传已声明的参数，不要自行猜测 `--check` 等未列出标志。
- **iOS（`ios/`，仅源码）：修复「简报」弹窗无法关闭。**
  - `BriefingCard` 改为调用 `@Environment(\.dismiss)` 关闭 sheet，`RootView` 在 `.sheet(..., onDismiss:)` 中统一清理 `BriefingStore`，解决点「关闭」只清掉上方日程卡片却关不掉弹窗的问题。

---

## [0.20.5] — 全栈性能优化与卡顿治理（2026-12-08）

### 性能优化

- **SSE 链路与网络响应提速。**
  - 修复工具确认卡 / 提问卡 / 记忆引用卡在空闲流上最长延迟 3 秒弹出的问题：`serve/api/event.py` 改为并发等待 `critical_queue` 与 `stream_queue`（无丢包），关键事件立即唤醒。
  - 停止向 `/api/events/global` 广播高频流式增量事件（`text_delta`、`thinking_delta`、`sub_agent_text_delta`、`compress_delta`、`bash_output`、`doc_op_delta`、`doc_op_preview`），避免全局队列打满与跨窗口抖动。
  - 前端 `connectGlobalSSE` 合并为单窗口共享单例，并将 `WorkStatusProvider` 移出桌宠窗口与登录页，释放 Electron 下紧张的 HTTP/1.1 连接池槽位。
  - `EventBus.subscribe(..., prepend=True)` 将 `_sse_forward` 提前到最前，实时流与状态事件不再排在数据库持久化监听器之后发送。
- **前端渲染、流式输出与打字流畅度。**
  - 恢复 `MessageItem` 的 `React.memo` 生效：`ChatPage` 回调补齐 `useCallback`，`ChatPanel` 工具配对从 $O(N^2)$ 改为 $O(N)$ 并用 `WeakMap` 稳定元组引用，`citationsByMessage` 按结构签名（`citationsSignature`）缓存并复用历史引用 `Map`，提升 `ExecutionTreeToggle`，历史已完成子 agent 卡片不再空转 300ms 定时器。
  - 消除空闲期每 3 秒（`/health`）与每 5 秒（`/agents/monitor`）轮询引起的整页重渲染：无变化跳过 `setState`，启动宽限期后若无 FTS 重建自动停止 `/health` 轮询，页面隐藏时暂停后台轮询。
  - `RichMarkdown` 在 `isStreaming === true` 时跳过同步 `rehype-highlight` 高亮（流式结束时一次性完整高亮），并提升插件数组与增加 `React.memo`。
  - 修复 `sseEventToMessages` 对未处理 SSE 事件无条件克隆数组的问题，并将 `compress_delta` 纳入 50ms 批处理。
  - `terminalOutput` 将 $O(N^2)$ 切片正则替换为线性粘性/偏移正则，纯文本走 $O(1)$ 直通路径。
  - 消除 `Textarea` 每次按键的强制同步重排（`autoGrow` 改为 `requestAnimationFrame` 合批，仅在内容缩短时重置高度）；合并 `ChatPanel` 自动滚动与 `ResizeObserver` 到同一帧 rAF；仅在设置自定义背景图时启用 `background-attachment: fixed`，并移除全局 `text-rendering: optimizeLegibility`，恢复 GPU 合成滚动。
- **Electron 主进程无阻塞写盘。**
  - 将 Python stdout/stderr 的逐行同步 `fs.appendFileSync` 改为内存缓冲 + 批量异步追加（退出时同步刷盘）；主窗口 `resize`/`move` 改为 250ms 防抖异步保存 `window-state.json`。
- **后端 SQLite、热路径缓存与事件循环卸载。**
  - 为 SQLite 添加连接级 PRAGMA（`synchronous=NORMAL`、`cache_size=-32000`、`temp_store=MEMORY`、`busy_timeout=30000`）并在 `init_db()` 幂等补齐 9 组核心复合索引。
  - `PersistenceListener._flush()` 改为整批一次 `commit()`（`save_message(..., commit=False)`）；移动端设备 JWT 的 `last_used_at` 写库节流至每 60 秒最多一次（仍每次校验吊销状态）。
  - 缓存加密密钥与 `Fernet` 实例，为 `i18n._load()` 加 5 秒 `stat` 节流，消除 `ToolRegistry.tool_defs()` 重复二次 `deepcopy`，为 `discover_skills()` 增加基于目录 mtime 的缓存并移入 `asyncio.to_thread`。
  - 将记忆召回 `SessionMemory._ranked()`（`jieba` 分词、语料 DF、候选打分，且 `_query_word_order` 提到循环外只算一次）、向量余弦打分（并改为批量 `UPDATE` 更新 `access_count`）及历史搜索分词全部移入 `asyncio.to_thread`；FTS5 已命满 `limit` 个会话时跳过全表 `LIKE '%q%'` 扫描。

### 改进

- **聊天统计条实时刷新：** 随用量与轮次完成事件防抖刷新，不再等到整轮结束才更新。
- **iOS（`ios/`，仅源码）：** 支持多日日程、带技能信任的内联审批并放宽运行限制。

---

## [0.20.4] — iOS 本机运行技能脚本，Antigravity 用量统计修正（2026-12-07）

### 新增

- **iOS：在本机运行技能自带的 Python 脚本，不需要 Mac 在线。** iPhone 里内嵌了 CPython 3.13，技能说明要求执行 `python3 scripts/xxx.py` 时，由新工具 `run_skill_script` 在设备上运行并返回输出（需用户确认）。模型只能从磁盘上发现的入口里选，不能自己拼路径或 shell 命令；参数按数组原样传给 `sys.argv`。脚本按超时中断并恢复解释器，同一个进程里串行执行。
  - 首次用 `data-analytics` 验证：模拟器里用未改动的脚本连上业务接口，列出 10 个数据模型、查出月度回款并用原版计算器算出环比，返回的行与 Mac 上运行同一脚本一致。
  - `pydantic-core` 在 PyPI 上没有 iOS 轮子，`ios/scripts/prepare_python.sh` 用 `maturin` 交叉编译，并把它和 21 个纯 Python 依赖一起打包。`mcp` 锁定在 `1.9.4`：更新的版本会严格校验工具 schema，而业务服务端返回的 `required` 是数组，会被直接拒收。
  - 构建由 `project.yml` 的「Process Python libraries」阶段完成（BeeWare 的 `utils.sh`）：把标准库复制进包、把原生扩展改写成 framework。该阶段在 Xcode 复制资源之前运行，所以依赖由脚本自己复制。没准备运行时的构建照常可用，只是不提供这个工具。
- **技能包同步。** Mac 新增 `GET /api/settings/skills/{name}/bundle`，把技能目录打成未压缩的 tar。iPhone 同步技能时会下载完整包，`SKILL.md`、`scripts/`、`references/` 和技能自己的配置都在。**注意：技能目录里的 `api_config.json` 和 `.env` 会随包传到已配对的手机**——这是有意为之，否则 Mac 关机后技能无法使用。该接口需要登录，只在用户自己的设备之间传输；日志、缓存和版本库文件不会导出。包里没有 `api_config.json` 时，手机上已有的那份会保留。

### 修复

- **Antigravity 对话的「已用上下文」显示的是累计调用量。** 一轮里每一步的 token 都被加在一起，二十步的对话能到几百万，而模型窗口其实远没有这么满。现在取 `usage_update` 报告的实际上下文占用（`used / size`），只在整轮没有用量更新时才回退到累计值。`AGENT_START` 事件带上本轮实际生效的模型名，运行记录也保存它。
- **Antigravity 的多步对话被算成一次调用。** 用量页的调用次数和单次平均现在按真实的内部步数统计（`token_usage.call_count`），而不是把二十步的一轮记成 1 次。普通对话循环的值仍为 1。
- **聊天统计条在一轮结束时会慢半拍。** token 用量现在在 `AGENT_END` 之前落库，前端收到事件时行已经在了。

### 变更

- **iOS：一轮回复里的思考、过程说明和工具调用按时间顺序显示。** 多步任务以前只留最后一段思考，中间的推理和工具调用会被覆盖。现在每一步都进时间线，可以展开查看。
- **iOS：桌面连接自动切换地址。** Tailscale 地址连不上或超时的时候，`DesktopLink` 的 GET 请求会改用另一个已保存的地址（比如局域网）。老版本桌面没有 `/bundle` 接口时会返回前端页面（200 加 HTML），现在会被识别成错误，而不是当成一个损坏的技能包。

---

## [0.20.3] — 记忆召回质量，iOS 设置页重组，Antigravity 额度徽章（2026-12-05）

### 修复

- **Antigravity 模型选择器显示错了额度。** 折叠态的徽章取的是**所有**额度池里最低的剩余百分比，所以选中 Claude 或 GPT 模型时仍显示 Gemini 的数字（「Claude Opus 5.5」旁边是 82%，而 Claude+GPT 池其实还有 100%）。徽章现在只看所选模型所属的池（`Gemini Models` 与 `Claude and GPT models`，按模型族匹配），tooltip 标明池名和窗口（本周 / 5 小时）及重置时间；下拉里每一行也显示该模型自己那个池的最低值，切换前就能看到压力。由 `AcpModelPicker.test.tsx` 覆盖。
- **没配 Tailscale 时配对码什么都不广播。** 同一 Wi-Fi 下的手机以前必须先配好 Tailscale 地址才能配对。现在配对码和兑换响应都会把 Mac 当前的局域网地址（`http://<lan-ip>:<port>`）作为回退服务器 URL 追加进去；iOS 端对每个候选并行 `/health` 探测，网络切换时自动故障转移。`tests/test_mobile_link.py` 固定了 LAN 探测结果，不再依赖运行机器的网络。
- 记忆召回不再混用不同模型的 embedding：由旧 `CRAB_MEMORY_EMBEDDING_MODEL` 生成的向量会被向量通道忽略、并由启动回填重新编码；维度不一致的向量直接跳过，不再产生虚假的相似度。
- 跨工作区的记忆需要更高的 cosine 余量才能从向量通道进入；没有主题的应答（「好的」「不用。」）整体跳过向量通道。仅关键词命中的记忆在高相似度向量命中之后填充剩余槽位，而不是把它们挤掉。
- 记忆页按所在 tab 创建 `agent_lesson` / `user_preference` 行，不再一律写成 `team`；引用条同时接受富对象 `{key, summary, memory_type}` 和旧的裸 key。

### 变更

- **embedding 模型切换为 `BAAI/bge-small-zh-v1.5`**（512 维，约 95 MB；之前是 `paraphrase-multilingual-MiniLM-L12-v2`，384 维）。中文召回明显更好；由于 bge 的 cosine 分数高出约 0.12，`memory_vector_threshold` 重新校准为 0.58。可通过 `CRAB_MEMORY_EMBEDDING_MODEL` 配置。模型优先离线加载，默认 Hugging Face 端点失败且未显式设置 `HF_ENDPOINT` 时自动回退 `hf-mirror.com`，并且**绝不阻塞聊天轮次**：热路径直接返回 `None`（走关键词召回），由单个后台任务下载模型，失败后按冷却时间重试而不是把整个进程锁死。
- 记忆压缩改为到达高水位后后台执行，多轮语义归并不再卡住保存那条记忆的轮次。
- 自动提取的偏好采用保守合并：相似度下限（0.72）和模型的明确判断**两者都要满足**，任何异常都按不合并处理。

### 新增

- **iOS：设置页重做**（`ios/`，仅源码——不在 pip 包里）。一屏搞定：顶部是实时连接状态（Mac 在线 / 连接中 / 已配对），模型与手机联动入口，次级偏好收进子页：分享（「分享后自动打开」）、助理名字 + Siri 快捷指令指南、按类别开关的建议提醒（日程 / 跟进 / 记忆收件箱）及调试状态。原来四个内联分区（`AssistantNameSection`、`ShareSettingsSection`、`SuggestionSettingsSection`、`ShortcutGuide`）并入 `SettingsView.swift`。
- **iOS：技能面板与 `skill` / `create_skill` 工具。** `SkillStore` 读写标准 `SKILL.md`（YAML frontmatter + Markdown，与桌面端 `core/agent/skill/loader.py` 兼容）。只读的 `skill` 工具列出可用技能并按需加载（无需审批）；`create_skill` 新建或更新技能，需要用户确认。
- **iOS：局域网配对。** 声明 `NSLocalNetworkUsageDescription` 和 `NSAllowsLocalNetworking`，App 可以访问同一 Wi-Fi 下的 Mac；`DesktopLink` 记录所有已知地址（Tailscale HTTPS + 局域网 HTTP），自动切到当前能响应 `/health` 的那个。

---

## [0.20.2] — iOS 端升级，Antigravity 流式输出清理（2026-12-05）

### 修复

- **Antigravity 工具卡片的标题显示成了原始 JSON。** 普通工具的 `title` 是一句描述，但 agy 对自己的编排类工具会把整个任务列表序列化后塞进 `title`——卡片标题读作 `tool [{"status":"done","title":"Reproduce web`，然后在半截处被截断。能解析为 JSON 的标题现在被压成子任务名（`Reproduce web crash / Fix it`，长列表折叠为 `+N`）；其他标题原样保留。对话与委派两条路径、以及落库的行都已覆盖，刷新后卡片显示一致。
- **Antigravity 的回复在工具卡片两侧结巴。** agy 有时先播报半句话，中间派发一个子任务，然后把整句再完整说一遍——聊天里就出现「Swift 全部」后面紧跟「Swift 全部 118 个测试通过…」。当新的文本气泡以**整个**上一个气泡开头（且上一段长到足以算半句话）时，重复的前缀会从气泡闭合的 `TEXT_DONE` 和落库消息中去掉。不是逐字前缀的有意重述不受影响。
- **外部 agent 的聊天统计条。** Antigravity 在轮次进行中只上报上下文窗口占用，用量要到轮次结束才落库，所以一整轮里统计条都是空的。现在轮次进行中显示实时占用（并标明是占用），结束后切换为真实用量。
- 外部 agent 的工具卡片标题改为「动词 + 步骤」（`run` / `read` / `edit`…），不再显示 agy 内部的 `execute:…`；agy 的机器参数（`BypassSandbox`、`WaitMsBeforeAsync`、`Cwd`…）不再以一个孤零零的 "true" 漏进标题。长结果折叠在「显示全部 N 行」后面。
- **网页搜索把代理用错了对象。** 分类代理被套在每一次搜索上，包括部署在 `localhost` / `127.0.0.1` 的 SearXNG——而代理根本连不上本机回环地址。回环地址的 SearXNG 现在直连，远程的照常走代理。SearXNG → DuckDuckGo 的回退逻辑抽成可复用的 `search_web_results()`（移动端搜索代理也在用），并缩短了连接超时。

### 新增

- **iOS 端升级**（`ios/`，仅源码——不在 pip 包里）：
  - **对话更完整**：块级 Markdown 渲染（标题、列表、表格、可复制的代码块、引用）；图片附件（缩放、剥离 EXIF/GPS）；本地上下文窗口预算 + 滚动摘要，长对话不再撞上上下文长度错误；来自桌面 `/api/events` 的类型化 SSE 流，实时显示任务进度。
  - **笔记、简报、搜索**：一等公民的笔记管理；早报把日程、待办和最近笔记关联成 ≤ 3 条可执行建议；Markdown 周报；混合网页搜索——先用已配对桌面的 SearXNG，不可用时回退到设备端搜索；Spotlight 索引笔记和已归档摘要（绝不索引原始聊天或记忆）。
  - **文档**：系统文稿扫描把多页合成 PDF 交给 OCR；设备端提取 `.docx` / `.xlsx` 文本；Quick Look 预览；注册 `CFBundleDocumentTypes`，Word / Excel 文件可以在「文件」里用本 App 打开。
  - **设置**：按天、按模型的用量统计（纯本地记账）；诊断页展示 SQLite / FTS 指标、容器占用、索引重建和一份脱敏报告（不含密钥、token、记忆和聊天正文）。随包附带隐私清单（`PrivacyInfo.xcprivacy`）。
  - **小组件**：桌面任务的 Live Activity，以及待办和助理的桌面 / 锁屏小组件。
  - **Provider**：Anthropic 适配器（`/v1/messages`）与模型发现；Provider 目录契约新增 `protocol`、`preset_models`、`supports_vision`、`supports_reasoning_effort`。
  - `scripts/build_ios_archive.sh` 依次跑目录契约检查、Swift 包测试、`xcodegen` 和用于 TestFlight 的 Release `xcarchive`。
- **移动端配套接口**（iOS App 的桌面侧）：`GET /api/mobile/capabilities`（工作区、agent 及其 ACP 就绪状态、功能开关）、`POST /api/mobile/web-search` 与 `/api/mobile/web-fetch`（拦截内网地址）、`POST /api/memory/sync`（双向增量记忆同步，带冲突检测）。转交（handoff）接受可选的工作区（只允许默认或已知的用户工作区——任意目录会被拒绝）和桌面 agent / 模型。设备被吊销后，设备级 token 在下一次请求即被拒绝。测试见 `tests/test_mobile_link.py`。

---

## [0.20.1] — Agent 团队：自有与外部，修复静默的权限拒绝（2026-12-05）

### 修复

- **Antigravity 的命令被拒绝，且不弹审批卡。** `AgentContext.confirm()` 的签名是 `(tool_name, args)`，origin 由它自己从 metadata 读取；而权限桥只要存在 origin 就多传一个位置参数，每次请求都抛 `TypeError`——异常被吞成了"拒绝"。用户看到 "permission check failed"、整轮终止，卡片从未渲染。现在桥按确认通道真实的参数个数调用，桥内部出错也会记录日志，而不是伪装成用户拒绝。
- **`--sandbox` 对已安装的用户从未生效。** 预置 agent 的启动参数读的是数据库里存的配置，所以升级新增的 `--sandbox` 对已有 `antigravity` 行（用旧 argv 种入）毫无作用。现在预置 agent 的参数由代码持有；指向其他程序的配置保留自身参数，测试仍可替换为替身。
- **显示的 token 数是上下文占用，不是消耗。** agy 的 `totalTokens` 是上下文窗口的占用（累积的对话历史 + 读过的每个文件），它被当成"本轮用量"显示并写进 `agent_runs.tokens_used`，让实际只花几千的一轮显示成 815,510。对话与委派两条路径现在都上报 `inputTokens + outputTokens`（缓存部分只计一次）。
- **外部 agent 在用量统计里缺失。** ACP 路径从不写 `token_usage`，所以聊天统计条空白、用量页面没有外部 agent 的记录。现在每个 ACP 轮次都会通过与 LLM 循环相同的管道生成用量记录，带 `agent_name` 和 `provider="antigravity-acp"` 标识。
- 选中外部 agent 后不再显示内部 agent 的模型：两套选择器按运行时分别保存状态，过期的供应商模型绝不会发给 ACP agent。Agent / 模型 / 思考强度三个下拉改为互斥，额度重置时间不再显示成字面的 `{time}`。
- 审批卡不再倾倒原始 payload。改为在代码块里显示命令（去掉桥重复的工具名），长命令可折叠，`tool_call_id` 等内部字段收进「详情」。

### 新增

- **Agent 团队分为自有与外部两类。** Agents 页面分组展示，外部 agent 的可用性为 `disabled` / `missing_binary` / `unchecked` / `ready` / `auth_required` / `check_failed` 之一。只有 `ready` 的 agent 才出现在聊天选择器、委派名单和团队提示里；未验证的 agent 不会被探测，也不会启动进程。
- **显式连接检查**（`POST /agents/{name}/acp/check`）。它在空目录里短暂启动 agent 自己的程序——不发 prompt、不调 `authenticate`、不触碰凭据——并把结果绑定到启动指纹（解析后的路径、argv、文件身份、env）。改动命令、env 或会话模式，替换程序文件，或禁用 agent，都会让检查失效。已有登录态会被复用，升级不会要求重新登录。
- **自定义外部 agent**（仅主机管理员）：绝对可执行路径加逐项参数，不经 shell。注册后的配置默认关闭且未验证，直到检查通过。
- **会话模式**（每个外部 agent 可设 `default` / `accept-edits` / `auto`），在 Agents 页面选择。它是配置项而非每次调用的覆盖，因为它决定 agent 无需询问即可执行多少操作。预置 agent 现在带 `--sandbox` 启动，命令在 agy 的终端沙箱内运行；离开沙箱的操作仍会回到审批卡。
- 批准按操作类型在会话内记住，与内置 `bash` 工具"问一次、之后信任 `approved_tools`"一致。拒绝从不记住。

### 变更

- `AgentProfile` 新增 `acp_check`（经 `ensure_column`）；`GET /api/agents` 返回 `availability`、`is_preset` 和 `launch` 块（解析后的 argv、指纹、检查状态——env 值绝不回传）。
- 全新安装时，内置的 `antigravity` 配置以**禁用**状态种入。已有行保留启用开关和登录态。
- 后台委派无条件拒绝外部 agent：没有人可能在场批准一条 shell 命令。

---

## [0.20.0] — Antigravity 对话模式（ACP）（2026-12-04）

### 新增

- **Antigravity（Gemini）成为可以在聊天顶部直接选择的 agent。** 以子进程方式启动未经修改的官方 `agy acp`（Agent Client Protocol server），走 stdio JSON-RPC，订阅账号因此可以按 Google 条款允许的方式使用（与 Zed / JetBrains / Xcode 同一形态）：CrabAgent 不读取 OAuth token，也不调用任何 Google 端点。新增 agent 配置种类 `runtime="acp"`，既可以像其他 agent 一样被委派（`delegate_task(agent_name="antigravity", options={"model": "gemini-4-carbon", "thinking_level": "low"})`），也**可以在聊天顶部选中**——此时整轮交给外部 agent：它自己流式输出、请求权限、改文件，并跨轮次恢复会话（`session/resume`，会话 id 存在对话上）。顶部的模型和思考强度选择器切换为该 agent 自己的目录（`agy models`），下拉里显示账号剩余额度——按池分周额度 / 5 小时额度，带重置时间——数据来自 `agy usage`。Agents 页面上 `runtime="acp"` 的 agent 带「外部 · ACP」徽章，可编辑默认模型和思考强度。
- **权限桥。** agent 的 `session/request_permission` 由和其他工具相同的确认卡回答：读取和搜索自动放行，改文件和跑命令询问用户，没有交互通道（后台执行）时直接拒绝。执行模式钉在 `default`，agent 不会跳过询问。
- agent 生成的图片（`~/.gemini/antigravity-cli/brain/…`）在对话里内联显示：agent 报告的路径被改写成 Markdown 图片，经带鉴权的文件接口提供，数据库里不会出现 base64。
- `GET /agents/acp/models`（目录 + 额度，供选择器使用）和 `GET /agents/acp/usage`。

### 修复

- **ACP 对话模式：刷新后的落库内容与流式一致。** 三个症状同一个根因——只有 `MESSAGE_CREATED` 会落库，而桥接曾依赖 `TEXT_DONE` / `TOOL_CALL` / `TOOL_RESULT` 事件，它们只负责实时渲染、不写任何东西。现在工具调用和结果按 `run_agent` 同样的行写入（一条 assistant 行声明调用，每次调用一条 `tool` 行），刷新后卡片仍在；文本改为每个气泡一个 `TEXT_DONE`，而不是整轮一个（后者让前端把完整回复画进每一个打开的气泡——即"回复翻倍、刷新后恢复"的 bug）；agent 用反引号包裹的图片路径连同反引号一起解开（第一版把 Markdown 留在了行内代码里，渲染成了字面文本）。`TaskService` 把分段的 assistant 行拼起来，任务摘要仍是整轮。
- `create_session` / `duplicate_session` 在绑定工作区时（为拿写锁 `BEGIN IMMEDIATE`）回滚了请求的 DB session，让缓存的 `User` 过期，紧接着发第一条消息会报 `DetachedInstanceError`。两处都改走独立 session。回归测试：`tests/test_session_binding_isolation.py`。

### 变更

- `AgentProfile` 新增 `runtime` 和 `runtime_config`（JSON：`command`、`args`、`default_model`、`thinking_level`、`env`）；`conversations.agent_state` 存外部会话 id。均通过 `ensure_column` 添加，无需数据迁移。
- 首次启动时种入 `antigravity` 配置；找不到 `agy` 可执行文件时为禁用状态（`brew install --cask antigravity-cli`）。

---

## [0.19.9] — iOS 与桌面联动、分享扩展、OCR（2026-12-04）

### 新增

- **桌面 ↔ iPhone 联动（F1）**。iPhone 可以和桌面 CrabAgent 配对并把工作交过去。配对用一次性二维码（`crabagent://pair?code=…&server=…`），在桌面新增的 **设置 →「手机联动」** 里生成；手机会探测二维码携带的每个地址（先 Tailscale HTTPS，再局域网 IP），用能连通的那个，用户不用选——同一 Wi-Fi 下没装 Tailscale 也能用，装了则任何网络都能连。桌面侧：`POST /api/pairing/code`、`POST /api/pairing/redeem`（无需鉴权，配对码即凭证，单次使用、10 分钟过期）、`GET/DELETE /api/pairing/devices`。设备 token 是带 `dev` 声明的 JWT；`get_current_user` 在 60 秒用户缓存**之前**校验它，吊销一台设备下一个请求就生效。新增 `paired_devices` 表。
- **手机端 `handoff_to_desktop` 工具**。助手自己判断什么时候需要电脑——「看看我 Mac 上的文件」「跑一下这个」「整理那个文件夹」——并调用工具，而不是回答「我看不到」。对话里出现一张**内联卡片**列出所有已配对的电脑，点一下就发走（不弹窗、不用再选一层）。一个手机对话对应一个桌面会话，多次转交是追加而不是堆会话；桌面 Agent 的回复会读回来显示在对话里。只有配对了桌面才注册这个工具，只有对话里真有文档才提供 `list_documents`，模型不会看到一个帮不上忙的工具。
- **分享扩展（P3.4）**。从任意 App 分享文本、PDF 或图片到 CrabAgent；扩展写入 App Group 收件箱，主 App 下次打开时导入成独立对话，附件就位。导入不调模型。
- **本机 OCR**。图片和没有文本层的 PDF 页用 Vision 在本机识别（中英），每份 PDF 最多 12 个扫描页；识别结果缓存在快照旁，重开对话不重复识别。
- **Tailscale 地址自动识别**。「手机联动」面板自己读出本机的 MagicDNS 名称和局域网 IP 并预填；`GET /api/tailscale/status` 和 `POST /api/tailscale/enable-serve` 端到端开启 `tailscale serve`——tailnet 还没启用 Serve 时自动在浏览器打开授权页，然后轮询到生效为止。不用终端，不用复制粘贴。
- **推送深链可指向原生 App**。「手机推送」的「点击通知打开」现在可选网页控制台（默认，老用户不受影响）或原生 App（`crabagent://task?id=…` / `?request=…`）。

### 修复

- 关联任务不再因为 Agent 在首个事件前就挂掉（比如没配模型）而永远转圈：会标成 `failed` 并带原因，手机上能看到为什么。
- 打包版后端探测 Tailscale 误报「未登录」：GUI 版 CLI 需要 `TERM` 才能无头运行，现在子进程补了 `TERM=dumb`。
- `tailscale serve` 之前指向 `https+insecure://127.0.0.1:5210`，而后端是明文 HTTP，所以 502；改为 `http://`。
- 配对二维码被裁切（SVG 没有 `viewBox`，CSS 缩放把三个定位角切掉了）；现在 SVG 是纯 `viewBox`，前端也会兼容旧后端生成的 SVG。
- 扫码器扫到第一帧后卡死：解析失败被记住当作「已见过」，且通过复制的 struct 写的绑定 SwiftUI 根本看不到。都已修复；扫码器现在会显示权限/拒绝/无相机状态，不再是一个沉默的黑框。
- 服务器地址含保留字符时配对 payload 的百分号编码错误。

### 变更

- 新增运行时依赖 `segno`（生成二维码）。

---

## [0.19.8] — iOS 个人助理（今天 / 提醒）、网页引用（2026-12-03）

### 新增

- **CrabAgent iOS——iPhone 上的个人助理 App（`ios/` 首次公开源码）。** 独立的 Swift/SwiftUI 应用：Agent 循环、工具注册、任务/运行/审批状态机和 SQLite 持久化都在手机上运行，模型走与桌面相同的 Provider 目录（API Key 或订阅，不依赖 Mac）。默认首屏是**今天**：当日日历（两档本机隐私模式——仅忙碌时段，或在本机显示标题/地点/参会人并标记隐私敏感）、一键**系统提醒**（EventKit，无需模型即可用）、**继续处理**（标记为跟进的对话，点勾即可完成）。**助手**是需要自然语言时的入口：起点按钮只填草稿、绝不自动发送；个人记忆（画像 / 进行中 / 经历 / 偏好，带待确认收件箱）、带版本与分享导出的成果、多会话列表、PDF/TXT/MD/CSV/JSON 导入，以及真正可用的停止按钮。模型只能调用 `list/read/search_document`（仅当前会话）和 `create_artifact` / `create_reminder`，后两者都要经过 L2 审批弹窗；它看不到日历、提醒、文件路径或其他 App。`contracts/stream/tool_calls.json` 由 Python 与 Swift 两端的工具调用拼接器共同消费，`contracts/provider/catalog.json` 由 `scripts/export_provider_catalog.py` 从 `PROVIDER_CATALOG` 导出（`--check` 接入 CI）。CI：`.github/workflows/ios.yml`（Swift 包测试、契约一致性、模拟器构建）。
- **对话中的网页引用。** `web_search` 结果不再被 SSE 工具预览截断，前端据此核对模型写下的每个 `[source](url)` 是否真的来自搜索结果；引用渲染为带来源标题与摘要的独特链接，URL 不在结果里的引用不会被装饰成引用。系统提示词加入引用规则。
- `scripts/export_provider_catalog.py`——把桌面 `PROVIDER_CATALOG` 导出为 iOS 契约文件，带显式的 iOS 准入/计费策略；桌面目录变更而未重导出时 `--check` 让 CI 失败。

### 变更

- iOS `MemoryStore` 改为原子写入受保护的 `memories.json`（此前仅存内存，重启即丢，而提炼游标照常推进，导致记忆永远不会被重新提炼）。写入失败时不推进游标。
- iOS 个人上下文只注入到当前请求，不再写入持久化对话历史；回放旧历史时剥离旧格式的注入块。
- iOS `create_reminder` 必须经过明确审批，弹窗显示标题与本机时间；模型路径永远不会触发系统权限申请（改为返回可解释的错误）。

### 已知问题

- `tests/test_background_group.py::test_validation_and_cancel` 不稳定（后台任务组测试里取消与启动的竞争；在未改动的检出上时过时不过）。本版本未处理。

---

## [0.19.7] — 会话菜单：重命名 / 置顶 / 归档 / 复制（2026-12-02）

### 新增
- **会话级重命名、置顶、归档、复制。** 侧边栏每个会话行收拢为一个「…」菜单（重命名、置顶/取消置顶、归档/取消归档、复制会话、历史检索开关、删除），hover 不再并排多个图标；双击标题可直接进入行内重命名（Enter 确认、Esc 取消），手动命名的标题不会再被自动标题覆盖。置顶会话始终排在列表最前并带图钉标记；归档会话默认从列表隐藏，在侧边栏底部的「已归档」折叠区按需展开，可恢复或删除；归档当前打开的会话时自动切到下一个会话。
- **复制会话**（`POST /sessions/{id}/duplicate`）：复制会话设置（模型、Agent、工作区、系统提示词）并克隆**当前活跃分支**的全部消息到新会话——`branch_id` 统一重置为 `main`、`parent_id` 链按新消息 id 重建、记忆注入锚点与快照跟随复制；原会话不受影响。`deep=false` 时只复制设置不带历史。
- **列表排序与过滤由服务端统一决定**：`pinned DESC, updated_at DESC`，`GET /sessions?include_archived=true` 可包含归档。CLI（`crabagent` 交互模式）无需改动即获得同样的排序和归档隐藏。

### 变更
- `conversations` 表新增 `pinned`、`archived`、`title_source`（`""` / `auto` / `manual`）三列，`init_db()` 自动迁移，老数据的 `title_source=""` 按 auto 处理。
- `PATCH /sessions/{id}` 新增 `pinned`、`archived` 字段；标题校验：空串或超过 200 字符返回 400，前后空白被裁剪。
- `update_conversation` 对 `title_source="manual"` 的会话拒绝自动写入 `title`（首句回退、标题中间件均受此约束）；`title_middleware` 额外按 `title_source` 守门。
- `branch.py` 的记忆锚点复制逻辑抽到 `serve/services/session_copy.py`，供分支分叉与跨会话复制共用。

---

## [0.19.6] — 下线 Gemini 订阅 Provider（2026-11-30）

### 移除

- **不再允许添加 Gemini 订阅 Provider。** Google Antigravity 服务条款明确将「使用第三方软件、工具或服务……通过 Antigravity OAuth 访问本服务」列为违约，并自 2026 年 11 月起对个人账号执行（HTTP 403「This service has been disabled in this account for violation of Terms of Service」）。封禁是账号级的——官方 Antigravity IDE 同样被拒——且每个账号只有一次申诉机会，第二次封禁为永久。在一个仅通过 CrabAgent 使用过的账号上全新安装官方 Antigravity IDE 复现了同一 403，从而确认了原因。因此该 provider 从目录中下线：不再出现在「添加提供商」列表中，`POST /api/providers` 对其返回 410。实现代码（`core/gemini_subscription/`、`/api/gemini/*` 路由、`loop.py` 分流与设置面板的 OAuth 区块）保留，使早期版本创建的行仍能正常显示并删除。Gemini 模型请改用 Google AI Studio API key 添加提供商——这也是 Google 在申诉表单中自己推荐的路径。

### 变更

- `POST /api/providers` 对不在目录中的 provider 类型返回 400，不再静默创建一个以该类型命名的 API key 提供商。

---

## [0.19.5] — Gemini 订阅 Provider（Antigravity 协议）与周额度（2026-11-29）

### 新增
- **Gemini 订阅 Provider（`provider_type="gemini-subscription"`）。** 用个人 Google AI Pro / Ultra 账号作为 LLM provider，无需 API key。Google 已于 2026-06-18 关闭个人 tier 的 Gemini CLI / Code Assist 通道（所有请求一律 `SUBSCRIPTION_REQUIRED`），因此本 provider 走 **Antigravity 协议**：`daily-cloudcode-pa.googleapis.com/v1internal`、Antigravity OAuth client（必须带 `aicode` scope——缺了 `generateContent` 会 403）、`localhost:51121` loopback 回调 + 粘贴授权码兜底、`ideType=ANTIGRAVITY`、`antigravity/hub` UA 与 agent envelope（`requestType` / `requestId` / `request.sessionId` / `request.labels`）。整套实现位于 `core/gemini_subscription/`（`oauth.py` / `client.py` / `converter.py`），完全绕过 litellm；`loop.py`、`compress.py`、`semantic_summary.py` 按 `resolved_provider_type` 分流。API：`/api/gemini/auth/{status,start,wait,exchange,logout}`、`/api/gemini/account`、`/api/gemini/models`。设置页 Provider 面板新增"Google 账号登录"区块、带 tier 徽章与额度条的账号卡片，模型选择器列出 15 个基础模型及其思考档位（档位在请求时拼进模型 id——Antigravity 按档位独立计费）。
- **通过 `retrieveUserQuotaSummary` 获取每周与 5 小时额度。** 这正是 Antigravity 官方 UI 读取的 RPC（通过 `Henrik-3/AntigravityQuota` 扩展发现——它对本机 language server 调同名 RPC；Cloud Code `v1internal` 端点同样暴露了它）。Google 返回两组——*Gemini Models* 与 *Claude and GPT models*——每组各有 `weekly` 和 `5h` 两个桶；设置面板按 (组, 窗口) 每行一条进度条，各带自己的重置倒计时，并展示 Google 官方的说明文字。`retrieveUserQuota`（模型 × 档位的细粒度桶）仍会拉取，用于可展开的明细列表，也是 summary RPC 不可用时的回退。
- **额度池合并。** 实测 41 个细粒度桶并非独立额度：32 个 Gemini 桶共用同一余量与同一重置时间，7 个第三方桶共用另一个。`group_quota_buckets` 因此按 (池, 重置时间) 折叠，不再按硬编码的模型家族拆分，回退视图从六行变成两行。
- 脚本：`scripts/verify_gemini_stream_e2e.py`（真实 API 验证正文 / 思考 / 工具调用 / 多轮）、`scripts/verify_gemini_subscription_e2e.py`（验证登录错误能到达 UI）。

### 修复
- **Gemini 回复为空（"完成、0 tokens、无报错"）。** 四个互相独立的协议 bug，均在真实 API 上复现并补了回归测试：
  1. `streamGenerateContent` 没带 `?alt=sse`，Google 返回普通 JSON 数组；解析器只找 `data:` 行，一帧都没解出来就静默结束。现在协商 SSE，同时兼容 JSON 数组响应体，非 JSON 响应体直接抛错而不是吞掉。
  2. Antigravity 每帧外面包了一层 `{"response": {...}, "traceId": ...}`；现在统一在一处剥壳（错误体是单元素数组 `[{"error": {...}}]`，同样剥——之前 404 处理函数自己就崩了 `AttributeError`，在 UI 上表现为"什么错误都没有"）。
  3. 带档位的模型不接受裸 id（`gemini-4-neon` → 404，`gemini-4-neon-medium` → 200）。`resolve_model_id` 在 `reasoning_effort` 缺失时自动补默认档位，404 时给出可读提示。
  4. Gemini 4 要求把 `functionCall` 附带的 `thoughtSignature` 在下一轮回传（否则 400，即任何工具调用的第二轮必失败）。converter 按 call id 记录真实 signature 并放回 *part 层*；查不到时（DB 回放历史、压缩改写了 id）回退到 Google 文档认可的 `skip_thought_signature_validator`。
  usage 改为取*最后一帧*（Antigravity 每帧都带累计 `usageMetadata`，首帧会少算）。

### 变更
- `GEMINI_MODEL_LEVELS` 注册表（15 个基础模型），`DEFAULT_GEMINI_SUBSCRIPTION_MODEL = gemini-3.8-flash`；`/v1/models` 条目始终带 `reasoning_efforts`（空列表 = 无档位），前端据此禁用强度按钮，不再猜测 low/medium/high。
- `build_litellm_params` 对订阅 provider 返回 `{}`（它自己解析代理）；预检阶段的登录失败先通过 `AGENT_ERROR` 事件发出再 raise，UI 能看到。

### 测试
- 新增 `tests/test_gemini_subscription.py`（84 个）：OAuth PKCE / loopback / token 文件、Antigravity envelope、请求构建（工具轮次、图片、schema 清洗、档位折叠）、SSE 与 JSON 数组解析、envelope 剥壳、404 list 错误体、`thoughtSignature` 回传与兜底、usage 取末帧、额度池折叠、`retrieveUserQuotaSummary` 解析 / 投影 / 回退。

---

## [0.19.4] — 协作浏览器与 macOS 控制：告别假"重新观察"（2026-11-26）

### 修复
- **协作浏览器不再在刚 observe 完就报 `STALE_PAGE`。** 三个互相独立的根因，修复前均在 airchina.com.cn 上复现，修复后 6/6 组 observe→act 全部成功（打包版实测）：
  1. *任何加载信号都递增 `page_version`。* 重 SPA 站点会持续几分钟拉取轮播图、埋点和懒加载片段，每次都触发 `did-start-loading` / `did-navigate-in-page`，模型还没来得及操作观察就失效了（实测：一组 observe/act 内 `page_version 5 → 7`）。现在只有真正的文档导航才失效（`did-navigate`，或主框架正在加载时的 `did-start-loading`）；hash / `replaceState` / 标题 / 子资源事件只更新状态。
  2. *hash 路由被当成导航。* SPA 的 `history.replaceState('#/step2')` 会改变 `webContents.getURL()`，DOM 明明没动，记录的 URL 却永远对不上。URL 比对现在忽略 hash（`comparableUrl`）；派发前的逐元素指纹校验仍能抓住重建了 DOM 的路由切换，真实导航依旧报 `STALE_PAGE`。
  3. *切到浏览器页后的第一个动作必失败。* view 从后台窗口（1200×800）挪到可见窗口（1114×782）时，`view.getBounds()` 立即更新，而渲染器的 `innerWidth/innerHeight` 要 ~100 ms 后才跟上；`requireCurrentPageVersion` 的严格相等校验和截图后的 viewport 校验都会撞进这个窗口。viewport 比对改为渲染器对渲染器、容差 4 px，`observe` 只在 bounds 与渲染器不一致时短暂等待。
- **macOS 控制：`macos_click` → `macos_type` 不再报 `STALE_OBSERVATION`。** `_input_preconditions` 在*每个*输入动作后都消费掉观察，所以最常见的"点一下输入框、再打字"必定在第二步断掉（专门的 `macos_click_and_type` 组合工具就是为了绕过这个问题而存在的）。打字、按键、滚动不依赖元素坐标，现在在 30 秒 TTL 内保持观察有效；坐标动作仍然消费它——打上 `coordinate_spent` 标记，第二次坐标点击必须重新观察，helper 依旧在每次调用时校验 allowlist / 前台窗口 / 安全输入。在打包版上对"控制台"端到端实测：`macos_click(1156, 206)` → `macos_type("凭证诊断代码")` → 截图显示文字已在搜索框里。
- **Stale / 协调类错误不再触发三振断路器。** `STALE_PAGE`、`STALE_OBSERVATION`、`WINDOW_NOT_FRONTMOST`、`WINDOW_NOT_FOUND`、`APP_NOT_ALLOWLISTED` 以及 helper 返回 `ok:false` 的协调性回复之前都被计入失败；连续三次就以 `BUDGET_EXCEEDED` 把浏览器或 macOS 会话永久锁死，"重新观察"循环永远恢复不了。现在它们与 `TASK_MISMATCH` / `STOPPED` 同级：可恢复、不计数。真正的动作失败仍然计数。
- **`observation_id` 传错时错误信息可操作。** 模型经常把 `page_version` 当 `observation_id` 传，因为 UUID 被埋在长元素列表下面。`computer_observe` 现在把 `observation_id` / `page_version` / `url` / `title` 放在最前面，当前 `page_version` 可作为 id 的别名，真正不匹配时会报出当前 id 与版本，而不是干巴巴一句"call computer_observe again"。Bridge 拒绝时 `computer_observe` 也会清掉已失效的观察 id。

### 变更
- **后台执行器锁跨平台。** `_claim_executor` 之前无条件使用 `fcntl.flock`，Windows 上不存在；现在 Windows 用 `msvcrt.locking` 锁首字节，其他平台用 `fcntl.flock`，errno 映射保留（`EACCES` / `EAGAIN` / `EDEADLK` → "owned by another process"）。
- `macos_click` / `macos_type` 的工具描述写明哪些动作会消费观察、哪些可以直接接续，避免模型插入不必要的重新观察。

### 测试
- 新增 `electron/test/computer-stale-regression.js`（无头、隔离 profile）：SPA 后台噪音不得递增 `page_version`，hash 变化后的动作必须成功，真实导航必须仍报 `STALE_PAGE`。
- `electron/test/computer-integration.js` 在现有 fixture 流程中加入同样的断言。
- `tests/test_computer_tools.py` +4（page_version 别名、stale 不计断路器、observe stale 清 id、标识符前置）；`tests/test_macos_computer_tools.py` +2（分开调用 click→type→key→scroll 无需重新观察、stale 不计断路器）。

---

## [0.19.3] — 子 Agent 权限上浮、Goal 不可自弃、ask_question 增强（2026-11-26）

### 新增
- **子 Agent 权限上浮（permission bubbling）。** 同步委派的子 Agent 现在继承父会话的确认与提问通道：它调用需授权的工具时，确认卡出现在父会话里并标注"来自 代码专家"，用户批准后子 Agent 继续。之前子 Agent 的 `confirm_callback` 是 `None`，`registry.execute` 对此的语义是"无通道即放行"——同一个 coder，主会话写文件会问一次，子 Agent 写文件静默通过。后台子 Agent 不变（其工具池本就剔除了需确认的工具）。实现上给 `AgentContext` 加了 `confirm()` / `ask()` 统一入口，用 `inspect.signature` 静态判断回调参数个数，serve 回调收 `origin`、CLI 老回调自动降级——不用 try/except TypeError 探测，否则回调内部真抛 TypeError 会被误判为签名不匹配而重复弹卡。
- **`ask_question` 支持推荐答案与标题。** 新增 `recommended`（必须是 `options` 之一，不在其中会被丢弃）和 `header`（卡片小标题）。前端把推荐项置顶、品牌色边框、加"推荐"徽标；`header` 以小标题显示，长访谈时帮助定位。工具描述里写明"一次只问一个、每题 3-4 选项、下一题取决于回答"，Agent 可据此做连续访谈，不必新造模式。子 Agent 现在也能提问（`ask_question` 从 `_DELEGATION_TOOLS` 移除）。

### 变更
- **Goal 不允许 Agent 自行暂停或过早放弃。** `update_goal` 对 Agent 只开放 `complete` / `unmet`：`paused` / `active` 被拒并提示"暂停是用户动作"。`auto_continue` 目标跑不满 2 轮就报 `unmet` 会被拦，提示先试绕过方案、确实需要用户介入就调 `ask_question`——目标保持 active 等待。之前 Agent 调 `paused` 即可逃掉续跑，stop hook 形同虚设。`_goal_status_updated` 标记改到成功后才设，否则软门槛拒绝时会误跳过 finalization checkpoint。
- **Goal 续跑提示改为审计式。** 原来是"继续从最新检查点干活"，现在要求 Agent 先把每条 success criterion 对应到具体证据（文件路径 / 测试输出 / 命令结果），再决定 `complete` 还是继续；明确"不要重复已有证据的步骤"。系统提示同步加了"努力 ≠ 完成"、"需要东西就 ask_question 别报 unmet"、"不要自己暂停"。

---

## [0.19.2] — 记忆全量按相关性召回 & 思考落库修复（2026-11-25）

### 修复
- **思考不再被当正文存入。** 模型在工具调用轮次只输出思考、不写正文时（glm-5.4 几乎每个中间轮次都这样），循环把空 content 误判为"仅含 reasoning 的回复"，将思考搬进 `content` 并跳过 `reasoning_content`。表现为：聊天里先显示思考块，刷新后同一段文字变成普通回复。该兜底现在只对不带工具调用的最终回复生效。

### 变更
- **不再有任何无条件注入的记忆。** `recall_policy=always` 退役：`session_memory.py` 的常驻槽位、`agents.py` 的固定"团队知识"块、`memory_save` 对 `convention` / `decision` 的 `always` 默认值全部删除。所有记忆一律按相关性召回；`scope`（global / workspace / agent）只决定可见性。必须在每轮都知道的内容写进工作区 `AGENTS.md`——用户可见、可编辑。
- **会话内召回去重。** `SessionMemory.prepare()` 把已注入的快照加入 `excluded`，同一会话不重复注入同一记忆；新会话重新召回。
- 记忆引用卡片改为单行（类型徽章 + 摘要，key 放 tooltip）；既然没有常驻项，常驻标记一并移除。

---

## [0.19.1] — 记忆召回加固（2026-11-24）

### 变更
- **重写自动召回匹配。** 中文查询改用 jieba 分词为完整词，不再用滑动窗口切 bigram，消除了"个文 / 建一 / 能用"这类几乎能命中任何内容的跨词碎片。单个有区分度的词（"大屏"）即可触发召回，而旧的"两个 bigram 重叠"规则会直接漏掉。
- **语料级泛词过滤。** 出现在语料一定比例以上的词（"可能"、"文件"）视为泛词，不能再单独触发召回。阈值随语料规模缩放（`df/N`，有上下限），每周发版的项目里"发布"仍是有效主题词而不会在任何规模下被误判为泛词。语料过小时回退到静态停用词表。
- **弱单词命中拦截。** 多词查询仅命中一个词时，该词必须足够稀有以命名主题（不能是"electron"、"python"这类工具名），且须位于查询前部（中文主语通常在前）。由此避免了"离屏渲染"的问题召回发版笔记。
- **应答式发言不再召回。** "不用。"、"好的"等应答不携带任何主题；跳过关键词匹配，只依赖语义通道。查询中唯一共享词（"怎么会分支的"的"分支"）不再拉入无关记忆。
- **工作区亲和。** 当前工作区的记忆优先于 global 排序；跨项目串扰（"大屏"拉入狼人杀语音流水线）通过修正存错 scope 的数据根治，而非依赖排序补偿。
- **IDF 加权覆盖度排序。** 覆盖度（命中权重占查询总权重之比，BM25 式 IDF）位于排序元组前列，命中主语的记忆优先于命中顺带词的记忆；裸 1/df 会让语料外词获得最大权重。
- **语义召回接入自动注入。** 关键词命中与向量命中用 Reciprocal Rank Fusion 融合，任一信号足够强即可召回。零字面重叠的改写（"文档预览里直接改文字" → `feature:quick_edit`）现在能召回；低于 `memory_vector_threshold`（0.45）的命中被忽略。
- **常驻（always）条目收紧。** 只有简短条目保持常驻，每轮最多 4 条；带一句话 `summary` 的长约定通过摘要常驻，全文仍可经 `memory_recall` 获取。当用户恰好问到某条常驻项时，注入全文而非摘要。
- `memory_save` 为长 `convention` / `decision` 条目新增可选 `summary` 参数。
- 启动时后台回填 embedding；`agent_memory_backfill_embeddings` 幂等，可重复运行。

### 新增
- 聊天中的记忆引用卡片改为显示类型标签（约定 / 决策 / 偏好 / 经验）、一句话摘要和常驻标记，不再只是裸 key。携带纯字符串 key 的历史数据和实时 SSE 事件在客户端统一归一化。
- **流式阶段实时显示记忆卡片。** 此前卡片只在运行结束后的重载中出现：流式期间用户消息还带临时的 `u-<ts>` id，按 DB id 匹配锚点必然失败，卡片被静默丢弃。现在存在乐观 id 的用户消息时，卡片挂到最后一条用户消息之后；锚点已滚出视图的回执仍会丢弃而不是错挂。
- 新增 `agent_memory_vector_candidates`（按可见性过滤的余弦检索）和 `agent_memory.summary` 列。

### 修复
- `scripts/sync_version.py` 在某个 Electron `package.json` 不可读时（例如遗留的合并冲突）不再中断，其余文件仍正常同步。
- 记忆引用回执只暴露已存储的摘要，绝不暴露注入正文。

### 测试
- 新增 `tests/test_memory_recall_quality.py`，覆盖常驻降级与升格、泛词过滤、单词召回、向量融合与阈值、回填幂等、摘要注入。
- 会话记忆回执测试同步更新为新的引用格式。
- `test_reflect.py` 偏好提取测试对齐 P1 证据门控格式（`Kind` / `Slug` / 逐字 `Evidence`），并新增"拒绝编造引用"与"拒绝 assistant_behaviour 候选"的覆盖。
- Responses 流适配器测试适配 litellm 签名变更（`output_index` 改为内部映射，外部 index map 参数已移除）。

---

## [0.18.9] — 同消息写工具串行执行（2026-11-23）

### 修复
- 同一条助手消息携带多个工具调用时，批次内含任一修改类工具（write/edit/office_*）即整批按顺序串行执行。此前并行执行会让同一文件的两个编辑各自按读取快照校验版本，后提交者误报 "changed during editing" 冲突且内容只存进 `~/.crabagent/collaboration-conflicts/` 副本；执行层现在不依赖模型的调用分发方式，纯读取批次仍保持并行。
- 写入方与读取方工具集合提升为 `registry.WRITER_TOOL_NAMES` / `READER_TOOL_NAMES` 模块级常量，主循环与工具执行层共用单一来源。
- 文件浏览器点击图片文件不再读取文本内容（避免二进制文件必然 400），改走 `/files/image` 预览。
- 重建前端静态产物并整理 `.gitignore`。

### 测试
- 新增回归测试：同批两个编辑串行（并发计数为 1 且保持调用顺序）、同批两个读取保持并行（并发计数为 2）。

---

## [0.18.7] — 并行工具调用、会话记忆与 macOS 控制（2026-11-19）

### 新增
- 会话记忆默认关闭，仅对明确允许的供应商与模型组合启用。相关记忆按用户轮次和分支保存快照，注入前检查版本。
- macOS 支持按无障碍元素引用激活控件。引用短时有效、只能使用一次，且绑定观察到的窗口和进程。

### 修复
- 按调用标识归并并行工具参数；在 ChatGPT Responses 适配器转换前保留完成事件里的完整参数。归属不明时不执行，正常工具批次仍并行执行。
- 命令未执行时，不再显示虚假的 shell 退出码。
- macOS 输入重新校验观察状态与目标；桥接载荷不能覆盖选定的命令。
- 统一聊天入口的提示词构建，让会话记忆锚点与消息持久化及分支操作保持一致。

---

## [0.18.6] — 非独占协作与普通会话隔离（2026-11-18）

- 编辑认领只提示、不阻塞；展示重叠编辑意图与文件变更，托管保存仍校验旧版本。
- 未参与协作的普通会话跳过协作工具及活动轮询，并保存显式解除绑定的状态。

---

## [0.18.5] — 跨会话协作、CLI 大调整与记忆整合任务（2026-11-17）

### 新增
- 跨会话协作：协作项目、会话绑定、文件认领与冲突预警、事件流和写入协调器，同一用户的所有会话共享。write/edit/office 修改类工具在写文件前会提示竞争认领；协作绑定期间的未托管 shell 操作会给出显式协调警告。新增协作 Agent 工具、`/api/collaboration` 接口和前端协作页面。
- 按用户隔离的后台记忆整合任务，带分阶段进度与状态查询（`memory_consolidation_tasks`）。
- 文档 API 与 Office 工具增加读取追踪和修改防护，补充 API 测试覆盖。
- 文件 API 加固并扩展回归测试。

### 变更
- CLI 统一调整：子命令支持常规参数形式（`crabagent skill list/show`、`models`、`init`），同时兼容旧的整串引号写法；`--query TEXT` 可绕过命令分发。失效的 `provider` 入口改为明确报错（退出码 2），不再因导入缺失模块崩溃。
- `--max-iterations` 优先级统一为"显式参数 > 配置默认值"，单次请求与 TUI 行为一致，并增加输入校验。
- 会话恢复与工作区逻辑统一：单次请求与 TUI 共用 `cli_user` 身份，会话可跨模式恢复；未显式指定 `--workspace` 时采用会话保存的工作区。
- 非交互安全：无 TTY 时拒绝启动 TUI 和供应商配置提示；API Key 输入不再回显。

### 修复
- 登录入口拒绝两个 CLI 用户名使用历史固定密码（`cli`）；已改密码的用户和其他用户不受影响，既有数据全部保留。
- 失败路径统一输出到 stderr 并返回非零退出码（`skill show`、`models`、provider 入口），便于脚本可靠判断错误。

---

## [0.18.4] — 记忆管理与语义整理（2026-11-16）

### 新增
- 记忆页面增加语义整理与归档恢复入口，支持查看历史归档和逐条恢复。
- 新增按作用域隔离的批量语义合并：相似候选经模型确认后归档原文并合并；SQLite 用户记忆达到 600 条时先整理、再归档至 300 条。模型不可用时停止自动整理，避免误删。

### 修复
- 修复自动记忆注入调用参数不匹配，增加异常日志及旧数据范围兼容。
- 改进工作区与 Agent 记忆可见性、同名 key 操作、语义索引失效和搜索过滤顺序。
- 新增记忆归档、恢复、合并和范围隔离回归测试。

---

## [0.18.3] — 浏览器与 macOS 有界游戏输入（2026-11-13）

### 新增
- 协作浏览器游戏按键工具：`computer_hold_game_keys` 与 `computer_game_plan`，可在可见浏览器中同时按住 1–4 个白名单按键，或执行有界按键/等待计划（最多 8 步、总时长 2 秒），每步执行焦点检查并按逆序尽力释放按键。
- macOS 原生游戏按键：`macos_hold_game_keys` 与 `macos_game_plan` 在同一 Swift helper 进程内执行同样的有界计划，支持计划级独立取消命令、父进程断连与焦点丢失中止，以及预先分配的逆序释放事件。
- 已在打包版中验证的安全闸门：敏感输入框持有焦点时拒绝注入（`UNSAFE_GAME_TARGET`）、输入前必须刷新过期观察、重复 action id 拒绝，helper 无响应时走有界的"先取消后终止"路径并如实报告未确认的释放。
- 集成测试覆盖：计划校验单测、按键事务模块 Node 测试、浏览器桥接集成（含取消与重复 ID 拒绝），以及原生桥接集成脚本（`src/crabagent/electron/test/macos-game-bridge.js`）。

### 变更
- `computer_act` 现可在自动目标重校验后，一次调用连续填写独立的 `type_text`/`select_option` 字段；其他动作仍会结束批量执行。
- 新增 `macos_click_and_type` 工具，一次完成已观察窗口内的点击与单行输入。

---

## [0.18.2] — 后台任务显示与 ChatGPT 代理（2026-11-13）

### 变更
- 当前分支没有后台任务、任务组、结果卡和错误时隐藏面板；出现任务时自动显示。

### 修复
- 为 ChatGPT 供应商传递配置的代理，避免受限网络下连接失败。

---

## [0.18.1] — 子 Agent 异步团队协作 (2026-11-12)

### 新增
- 后台任务组：持久化 DAG、动态依赖调度、组级取消、资源预算（活动组数、步骤/组/依赖输入大小）及失败传播。
- 显式授权的可选语义汇总：绑定供应商与模型、账户密码再认证、独立状态机与运行 ID 栅栏、失败/取消后可重试、终态汇总可本地删除。
- 事务性可选交付 outbox 与桌面/移动端结果卡；后台结果不进入模型消息。
- 跨进程启动转发：非执行器进程把已授权的启动命令（单任务、任务组、语义汇总）持久化，由持锁执行器领取执行；文件锁即栅栏，孤儿任务标记中断。

### 变更
- 后台等待改为数据库有界轮询；单任务、任务组与语义汇总均支持经持久化 `cancelling` 状态的跨进程取消。
- 语义汇总与普通对话使用完全相同的供应商路径（支持全部供应商类型含 ChatGPT；授权仅绑定供应商配置与模型）。

### 修复
- 修复取消竞态：取消请求绑定运行 ID 与清理任务，旧取消不会覆盖重试后的运行；清理完成前不提交终态。
- 修复组运行时切换活动分支导致调度失败的问题。

---
## [0.18.0] — 语言设置同步

### 新增
- 自定义主题设置，支持背景图片与跟随系统；技能面板支持搜索、Markdown 和原文查看。

### 修复
- 修复定时任务执行时的用量记录。
- 修复账号语言设置可能无法持久化的问题，登录及重建会话提示词时同步所选语言。
- 修复语言不匹配弹窗发送时可能丢失图片和文件附件的问题，并提示同步失败。

---

## [0.17.8] — 图片模型路由与聊天图片加载（2026-11-05）

### 变更
- 图片生成通过 `task_complexity` 选择模型：简单需求请求 GPT Image 2.6 Flare，复杂需求请求 Sunburst；图片修改请求 Sunburst。
- 聊天历史图片在消息进入可视区域时加载，使用限并发、可取消队列，并启用图片懒加载。

### 限制
- 模型名称表示请求的模型，不代表实际执行模型已验证：ChatGPT 订阅接口可能忽略模型选择，OpenAI API 通道尚未实测。桌面打包版需要重新打包。

---

## [0.17.7] — 移动端整体优化与模型列表修复（2026-11-04）

### 新增
- 完整应用移动端优化：窄屏导航可横向滚动，聊天输入区单行布局，工作模式支持手机单栏切换；智能体页改为列表/详情单栏，日历页手机端以议程列表展示，用量页改为可展开会话卡片，设置页使用分类选择器。
- 手机端会话列表抽屉新增新建会话按钮，点击后自动关闭抽屉。
- 定时任务新增 `scheduled_task_get` 工具，可获取任务完整提示词；列表输出改为截断提示词。
- Electron 托盘与应用菜单新增「重新载入界面」及「强制重新载入（忽略缓存）」，恢复 Ctrl/Cmd+R 快捷键，便于刷新过期前端缓存。

### 修复
- 修复桌面端工作区切换下拉菜单被聊天工具栏裁剪的问题：菜单改为渲染到 body 并随滚动和窗口变化更新位置。
- 修复 ChatGPT 模型列表：可见性判断同时匹配 `hidden`/`hide`，隐藏模型不再泄漏到可选列表；拉取失败后改为 60 秒重试，不再把静态回退锁定整个 TTL（如 `gpt-6.1-terra` 不再因启动时网络抖动消失十分钟）；静态回退列表补充 `gpt-6.1-terra`。
- Bash 流式输出与文件读取工具改用统一文本解码模块：支持增量解码多字节编码（UTF-16/32、GB18030 等），识别 BOM，二进制文件不再按文本读取。

### 改进
- 前端静态资源重新构建同步，移动端交互、布局与工作区菜单新增回归测试（前端 60 项测试通过）。

### 限制
- 移动端布局已通过组件测试与构建验证，软键盘、安全区与真机触屏体验仍待真机验证；打包版桌面应用需重新打包才会包含新前端与 Electron 菜单改动。

---

## [0.17.6] — 微信会话控制与模型推理选项（2026-10-29）

### 新增
- 微信支持模型、工作空间、会话切换及状态、帮助命令；工作空间访问需显式配置授权。
- 为 SQLite 微信长会话增加事务压缩，并为微信轮询增加本机进程互斥锁。
- 按模型能力提供推理强度选项，包括 ChatGPT 模型返回的能力信息。

### 变更
- 单微信绑定在通道和自动回复启用时，接受绑定机器人收到的所有非空发送者消息，并非仅限扫码账号；迁移或重新绑定会清空原有发送者名单。
- 运行期间收到的微信切换命令等待运行结束后执行；内存队列在重启后丢失。
- 改进会话恢复、跟进消息顺序和桌面会话打开行为。

### 限制
- 尚未使用真实微信账号进行端到端验证；进程锁仅协调同一主机、同一 SQLite 数据库上的兼容进程。

---

## [0.17.5] — 协作浏览器稳定性与工具改进（2026-10-28）

### 修复
- 协作浏览器页面隐藏时继续支持操作，通过后台视口提供截图，并在 Agent 运行结束时释放任务绑定。
- 修复 Agent 工具配置隔离，子 Agent 从完整工具池派生可用工具。
- Bash 流式输出使用增量解码，并按工具调用标识匹配输出。

### 改进
- 图片编辑支持按顺序使用多张参考图，改进工具摘要元数据兼容性。
- 更新前端静态资源并补充回归测试。后台渲染目前仍使用屏幕外透明窗口，真正的离屏方案正在验证。

---

## [0.17.4] — 会话实时插话与微信稳定性修复（2026-10-26）

### 新增
- **桌面会话运行中插话** — 运行时保持输入框可用，发送与停止按钮同时显示；补充指令进入当前上下文队列，在安全迭代边界读取，不破坏工具调用顺序。
- **工具调用可读摘要** — 新增 `_summary` 展示字段；聊天优先显示操作说明，调用本地或 MCP 工具前自动剥离该字段。

### 修复
- **微信 Token 用量统计** — 按迭代增量入库，执行退出时补写，通过游标避免重复写入；完成消息持久化，并延续多轮消息序号。
- **切回会话的运行状态** — SSE 首包返回真实运行快照，不再等待下一条输出；移除可能覆盖状态的过期监控请求。
- **微信历史上下文过大** — 移除历史内嵌 base64 图片数据并限制单条长度；识别服务商特定的提示词超长错误，自动压缩后重试。
- **桌面应用退出清理** — 等待后端停止，并清理子进程和 MCP 服务，避免遗留孤儿进程。

### 变更
- 重新构建前端资源，补充插话、SSE 运行快照、Token 持久化、工具摘要及进程退出回归测试。

---

## [0.17.3] — 移动控制台 /m（2026-10-22）

### 新增
- **移动控制台 `#/m`** — Omnara 形态的手机端界面，与桌面端并行运行（桌面 UI 零改动）：任务流（审批/提问卡）、SSE 实时会话时间线、随时插话输入条。已注册为 PWA（manifest + 生成的图标），「添加到主屏幕」即得全屏独立 App。路由：`#/m`（任务）、`#/m/chat`（时间线）、`#/m/approve/<request_key>`（深链）。
- **会话级控制** — 新建会话；底部弹层切换工作空间 / 模型（按启用的 provider 分组）/ Agent；进入会话自动同步当前模型与 Agent。
- **手机发送图片** — base64 dataURL 与桌面同参（≤5 张、单张 ≤5MB），可预览可删除，复用同一 prompt API。
- **移动端 assistant 消息 markdown 渲染** — react-markdown + GFM 表格 + 代码高亮，配套手机深色排版样式（mobile.css）。
- **推送在请求创建时即触发** — 聊天级 `ask_question` / 工具批准（无 task_id、不产生 task_updated 事件）现在也会推到手机，深链直达请求卡（Bark `url` / ntfy `Click`）。与任务级 `waiting_user` 推送按键去重（10 分钟窗口），不会双推。

### 修复
- **手机时间线事件被静默忽略** — SSE 线上事件类型为小写（`text_delta`、`tool_call` 等），而移动端处理器按 Python 枚举大写名（`TEXT_DELTA`）匹配，导致实时事件全部失效。已改为小写并对齐桌面语义：delta 增量追加、`text_done` 落库刷新并清理 live 缓冲防重复、过滤工具轮次的空 assistant 气泡。
- **跨端决策同步** — 手机控制台（或 task-requests API）决策后向会话 SSE 广播 `REQUEST_RESOLVED`，桌面聊天自动清除对应待处理卡片，不再永久挂起。
- **Gzip 不再影响 SSE 流式** — 静态资源仍压缩（体积降约 75%，解决 Tailscale DERP 中继下首屏极慢），但 `/api/events*` 通过 `_SSEAwareGZipMiddleware` 豁免压缩，流式响应绝不会被压缩中间件缓冲。

### 变更
- 设计文档：`docs/mobile-console-design.md` 与交互原型 `docs/mockups/m-console-v2.html`。

---

## [0.17.2] — 会话切换性能优化（2026-10-22）

### 修复
- **有 Agent 运行时切换会话或工作空间不再卡顿** — 此前 `selectSession` 会等待 `/agents/monitor` 请求返回才完成，每次切换都要陪跑最慢的忙碌 Agent 查询。现在运行状态先用前端已有的监控快照设置，再由后台请求校正；模型/Agent 选择立即返回。
- **切换时取消旧视图的在途请求** — 新增按视图的 `AbortController`：切换即取消旧会话的消息列表、懒加载图片和会话列表请求，不再与运行中的 Agent 抢占 HTTP 连接和 SQLite；迟到的响应也不会再画错会话。
- **旧会话的子 Agent 事件不再泄漏到新会话** — 每次切换时清空待处理的子 Agent 事件缓冲和流式合并器。

### 变更
- **流式 SSE 增量合并（约 50ms）** — 连续的 `text_delta` / `thinking_delta` / `bash_output` 事件先合并再更新 React 状态（活跃任务期间的渲染次数通常降低一个数量级）。结构事件（工具调用、结果、确认）仍然立即按序生效。
- **消息列表回调稳定化** — 聊天面板的内联回调此前每次渲染都会重建，导致历史消息的 `React.memo` 失效；现在已记忆化，运行中的任务只重渲染真正变化的那条消息。
- **懒加载图片改为 2 路并发队列** — 不再为每条消息各发一个请求（会占满浏览器连接池），把连接留给 SSE 和页面切换。
- 新增 `streamEventBatcher` 单元测试：合并、结构事件保序、切换时丢弃旧会话事件、多流互不混流。

---

## [0.17.1] — 桌宠注意力机制修复（2026-10-21）

### 修复
- **部分完成的任务不再显示失败动画** — 桌宠此前把持久化的 `partial_tasks` 注意力映射到错误状态，导致任何以"部分完成"收尾的任务都会让桌宠一直摆失败姿势（且按设计会跨重启保留）。部分成果现在映射为庆祝状态；只有真正失败的任务才显示失败动画。
- **"部分完成"提醒在查看成果后消除** — `partial_tasks` 注意力查询此前不看 `result_viewed_at`，已查看过的部分成果会永远霸占提醒位（气泡、角标），除非任务状态变更。查询现在增加 `result_viewed_at IS NULL` 过滤，与 `unread_results` 规则一致。
- **完成气泡不再在空闲时滞留** — 庆祝动画 6 秒结束后桌宠安静下来，但气泡文字特意保留；叠加持久化的新成果提醒，导致"完成啦 / 新成果…"气泡无限期挂在屏幕上。现在动画与气泡一起归位为空闲文案。新成果仍可从通知铃铛和任务面板角标进入，查看成果后所有提醒清零。

### 变更
- 重新构建并同步前端资源；新增部分完成注意力生命周期回归测试（`test_partial_tasks_stop_after_result_viewed`）。

---

## [0.17.0] — 远程访问：Tailscale + Bark/ntfy 手机推送（2026-10-20）

### 新增
- **推送通知通道（`core/push/`）** — 支持 Bark（iOS，走 APNs）与 ntfy（Android/自托管）两类服务端，各自对应无状态 HTTP 客户端。`PushConfig` 持久化在 `app_settings` 表（key=`push_config`，与 `wechat_config` 相同的 JSON blob 模式），API 响应中对密钥做掩码处理。`PushNotification` 门面永不抛异常：服务端失败降级为 `False` 并记录警告日志。
- **任务事件自动推送到手机** — `notify_task_event` 挂接任务领域事件广播器（`serve/app.py`）：任务进入 done/partial/failed/cancelled 时推送结果摘要，`waiting_user` 推送可穿透 iOS 专注模式的时效性通知。同一 (task_id, status) 在 10 分钟内重复广播会被去重。
- **`/api/push` 端点** — `GET status`（掩码配置）、`PUT config`（掩码回显保护：客户端回传掩码值时保留已存密钥）、`POST test`。均需 JWT 鉴权。
- **推送设置面板** — 设置页新增「手机推送」标签：启用开关、Bark/ntfy 服务商切换、按事件开关（任务完成 / 任务等待 / 定时任务结果 / 邮件摘要）、用于点击跳转的深链地址、一键发送测试通知。所有地址输入框均不预填默认值。
- **scheduler 通知双通道** — 系统通知、定时任务结果、每日早报、提醒现在并行发往微信与推送通道；两条通道相互独立（微信未登录不影响推送）。
- **Tailscale 远程访问指南** — `docs/remote-access-tailscale-bark.md` 记录了通过 Tailscale WireGuard 隧道让手机访问本机 Agent UI 的完整方案（后端已监听 `0.0.0.0:5210`），含验证清单与安全加固建议。

### 变更
- 同步前端构建产物；推送模块新增 18 个测试（配置往返/掩码、服务端错误路径、门面开关逻辑、事件去重）——全量测试 702 个通过。

---

## [0.16.6] — 桌宠认证修复与微信通道自愈（2026-10-08）

### 修复
- **选中的桌宠仍显示默认小螃蟹** — 桌宠窗口先取得认证令牌，再挂载 React 数据请求组件，避免启动期间的 401 清除共享登录状态并导致窗口反复刷新。
- **未登录时重复轮询与事件连接** — 工作状态轮询和全局 SSE 在没有令牌时不再启动；401 仅在已有登录会话失效时刷新页面，SSE 使用方兼容未建立连接的情况。
- **窗口刷新后认证丢失** — Electron 在每次页面加载后重新注入桌面认证令牌，并避免重复注册监听器。
- **微信连接连续失败后不再接收消息** — 连续五次轮询异常后，消息循环请求使用新的 HTTP 客户端重建；成功轮询重置错误计数，重建通过独立异步任务执行以避免停止等待死锁，并提供应用内恢复通知。

### 变更
- 新增桌宠认证启动顺序回归测试与微信自愈测试。
- 同步桌面版本元数据和内置前端资源。

---

## [0.16.4] — 协作浏览器在非浏览器页面也能截图

### 修复
- **`collab_browser_screenshot` 返回空图片** — 在协作浏览器页面之外的聊天里，共享 `WebContentsView` 处于未挂载状态；此时 `capturePage()` 返回空的 `NativeImage`，`toJPEG()` 产出零字节缓冲，工具照常把 `data:image/jpeg;base64,` 写入会话历史。下一轮对话时 LiteLLM 把这个无效图片转换成缺少 `file_data` 的 `file` 内容块，请求被拒绝（`messages[0].content[0].file 必须传入 file_id、file_url、file_data 至少之一`），会话从此无法继续。
- **浏览器页面不可见时也能截图** — 视图未挂载时，桥接层会临时把它挂载到一个隐藏 `BrowserWindow`（`backgroundThrottling: false`、`paintWhenInitiallyHidden: true`）完成截图，然后恢复原尺寸并卸载。登录状态与页面状态不受影响。
- **空截图在三层被拒绝** — Electron 层检查视图挂载状态、`NativeImage.isEmpty()`、尺寸与 JPEG 字节数；Python 两个截图工具（`collab_browser_screenshot`、`computer_observe`）拒绝空 data URL；消息历史序列化会丢弃无效图片块，已污染的旧会话也能继续使用。

### 变更
- Electron 集成测试改为断言非空 Base64 载荷，并覆盖视图卸载后的截图场景；测试沙箱为完整主进程脚本提供 `__dirname`。

---

## [0.16.0] — macOS Computer Use 与协作浏览器加固

### 新增
- **macOS 计算机使用（opt-in）** — 原生 Swift helper 让 AI 能够观察和操作本机 macOS 应用：AX 树观察（角色/标签/值/坐标，上限 300 节点）、ScreenCaptureKit 按窗口截图、CGEvent 输入（点击、含中日韩与 emoji 的 Unicode 文本输入、命名键与修饰键组合、滚动）。支持按 bundle ID 激活与自动启动应用；无窗口应用自动建窗（Cmd+N 惯例）。
- **四层输入安全** — 输入由显式 opt-in 开关（设置 → macOS 控制）、按应用允许列表、每次动作前的前台应用校验、Secure Input / 锁屏拒绝四层门禁把关。`Cmd+Q`、`Cmd+Tab` 等逃逸路径被拒绝。全部强制逻辑位于 helper 与 Electron 主进程，不依赖提示词。
- **动态应用允许流** — AI 目标应用不在允许列表时，用户收到确认卡片（"AI 请求获得对该应用窗口的键鼠控制权限"）；批准后应用自动入列并重试一次。拒绝则直接阻止、不重试。
- **Python 工具层** — `macos_activate/windows/observe/capture/click/type/key/scroll` 八个工具，复用浏览器工具的预算与审计管线（60 动作 / 20 观察 / 15 分钟 / 连续 3 次失败）。
- **设置 → macOS 控制** — 实时 TCC 权限状态（辅助功能、屏幕录制）带系统设置深链、输入 opt-in 开关、允许列表管理。
- **稳定 TCC 身份** — helper 运行于 `~/.crabagent/bin`（app bundle 之外），使用代码签名证书签名，辅助功能与屏幕录制授权跨重打包保留。`npm run build-helper` 一键编译并签名。
- **协作浏览器加固** — 所有流量经过每次启动随机密钥认证的本地代理，具备 DNS 重绑定防护（连接时校验并固定 IP）、系统代理串联（`PROXY`/`SOCKS5`）、重写的 IPv4/IPv6 私网判定。Chromium 错误页不再卡死观察循环；被遮挡按钮的点击会被命中测试拒绝。
- **协作浏览器暂停/恢复** — 浏览器工具栏新增 AI 操作暂停/恢复控件，通过 `collaboration-browser-state` 呈现。

### 修复
- **`net.BlockList` 误判** — 向 `net.BlockList` 添加 IPv4-mapped IPv6 段（`::ffff:0:0/96`）后所有纯 IPv4 地址都会命中，导致全部网站无法打开。私网判定改为显式实现（v4/v6 分开）。
- **系统代理被绕过** — 协作浏览器此前强制直连，Clash/企业代理用户无法打开被墙站点。现在按 URL 解析并遵循 `resolveProxy`（两段式 `PROXY host:port` 解析），无代理时回退到校验固定 IP 的直连。
- **Chromium 错误页卡死观察循环** — 导航失败（如离线起始页）后 `location.href`（`chrome-error://…`）与 `webContents.getURL()` 永远不一致，每次观察必失败，3 次熔断后整个功能锁死。错误页现在被识别为可观察状态，AI 可以自行导航离开。
- **设置页签与浏览器 UX** — 设置页签不再逐字换行（nowrap + 横向滚动，容器放宽至 `max-w-5xl`）；浏览器工具栏新增暂停指示；"去授权"深链会把系统设置调到前台。
- **`electron.log` 无限增长**（曾达 7.6 GB）— 启动时与每 2000 行检查一次，超过 50 MB 自动滚动。

---

## [0.15.2] — 稳定的实时流与消息加载

### 修复
- **空闲约 60 秒后实时更新停止到达（SSE"僵尸连接"）** — SSE 转发器会回收空闲超过 60 秒的连接队列，但存活时间戳只在事件真正转发时刷新。keepalive 由每条连接自己的消费循环产生、不经过转发器，因此"开着但空闲"的连接会被静默摘除订阅：客户端看起来在线、却再也收不到 `text_delta`/`tool_call` 等事件，界面直到运行结束、数据库重载一次性重绘才恢复。现在消费循环每次发出 keepalive 时都会刷新自己队列的时间戳，活跃连接不会被回收。全局事件流（`/events/global`，桌面宠物与通知在用）存在同样问题（120 秒阈值），已一并修复。
- **会话内容偶尔空白、需重新选择会话才显示** — 前端消息加载管线中，可变的当前会话引用被并发 effect（工作区自动加载、ref 同步）改写时会静默丢弃已取回的消息；工作区自动加载的慢响应会覆盖用户手动选择的会话；`agent_end`/monitor 的延迟重载可能在切换会话后把别的会话消息画到当前视图。现在所有消息加载由单调递增的加载令牌 + 当前会话校验统一仲裁，手动选择不可被覆盖，消息请求失败自动重试一次（如长任务期间 SQLite 忙导致的瞬时失败）。

### 变更
- 背景说明：此前移除空闲重连循环（每 ~40s 一次的"重新连接中"）揭开了僵尸连接 bug——频繁重连一直在无意中重新注册队列、恢复事件送达。现在两侧各归其位：重连只处理真正断开的连接，GC 只回收真正的死队列。

## [0.15.1] — 启动卡顿修复

### 修复
- 消除启动后卡死（Electron 启动路径、FTS 查询加固、调度器与 provider 存储健壮性）。

## [0.15.0] — 可信工作系统

### 新增
- 跨会话持久化工作跟踪：任务领域事件、聊天结果卡片、任务时间线与详情抽屉、通知铃等待标记。
- Agent 运行级恢复与重试；桌面宠物与工作区切换器接入持久化关注状态。

---

## [0.14.0] — 稳定的 ChatGPT 图像编辑

### Fixed
- **`image_edit` 工具不返回图像** — ChatGPT Codex 后端开始按 `User-Agent` 中的客户端版本拦截请求。代码里硬编码的 `codex_cli_rs/0.0.0` 过旧，导致所有请求返回 HTTP 400，且报错误导性地显示"model is not supported when using Codex with a ChatGPT account"，与实际发送的模型名无关。已升级客户端版本号，并替换已下线的 `gpt-5.4` 模型。
- **修复文件尾部损坏** — `chatgpt_auth.py` 与 `pets/generation.py` 文件尾部存在此前编辑事故留下的重复坏片段，两个文件现已恢复正常编译。

### Changed
- **Codex API 集成集中化** — `chatgpt_auth` 新增共享辅助函数（`CODEX_CLIENT_VERSION`、`build_codex_headers`、`get_codex_request_headers`、`get_codex_model`）。Codex 模型 slug 现在从 `GET /codex/models` 动态解析（10 分钟缓存，回退 `gpt-6-astra`），今后模型下线无需改代码。宠物动画的图编路径同步修复。
- **报错日志可诊断** — 图像编辑工具在非 200 响应时记录响应体，200 响应无图像数据时也会告警，不再静默失败。

---

## [0.13.9] — 原生多模态图片读取

### 新增
- **直接读取本地图片** — 当前模型支持视觉时，内置 `read` 工具会把本地 PNG、JPEG、WebP、GIF、BMP 和 TIFF 图片嵌入下一次模型请求，不再只返回二进制文件信息。
- **图片缩放与格式归一化** — 过大或模型不直接支持的图片格式会先转换为受大小限制的 JPEG，再加入模型上下文，在保留视觉内容的同时控制请求体积。
- **多模态工具结果支持** — 内置工具和 MCP 工具可返回结构化文本及图片块；工具协议消息保持纯文本，图片通过符合协议要求的后续消息交给模型直接查看。

### 变更
- **原生视觉优先于通用 MCP 分析** — 使用视觉模型时，当前请求会隐藏通用 MCP `analyze_image` 工具，引导模型通过 `read` 和自身视觉能力读取图片；OCR、UI 提取、技术图、数据图、界面对比及视频等专业工具仍然保留。
- **本地化工具指引** — 中英文 `read` 工具描述均明确说明：已有图片路径时，应由视觉模型直接读取，而不是调用通用图片分析工具。

### 修复
- **能力降级可恢复** — 如果 Provider 实际拒绝多模态内容，即使所选模型被识别为视觉模型，CrabAgent 也会为当前执行持久化纯文本模式，并在重试时重新开放通用 MCP 图片分析能力。
- **浏览器截图传递** — 浏览器截图统一使用带大小控制的多模态处理流程，不再因超过原先 200 KB 的嵌入上限而被丢弃。

---

## [0.13.8] — 纯文本模型兼容性修复

### 修复
- **纯文本模型拒绝多模态内容的致命错误** — 会话历史包含图片（截图、上传图片等）时，纯文本模型（如 kimi-k2 系列、moonshot-v1 非 vision 版）会报 `BadRequestError: messages.content.type 参数非法，取值范围 ['text']` 且无法恢复。
- **视觉模型识别增强** — 新增 `VISION_SUPPORTED_FRAGMENTS` 白名单（`vision`、`-vl`、`omni` 等片段），优先于黑名单判断，确保 `moonshot-v1-*-vision-preview`、`kimi-vl-*`、`qwen-omni-*` 等视觉模型不受影响；同时将 `kimi-`、`moonshot-v1-` 前缀加入不支持视觉的黑名单。
- **自动降级重试** — 检测到 provider 拒绝多模态内容块的 `BadRequestError` 时，自动切换为纯文本模式（图片块替换为 `[Attached image: 路径 (类型, 大小)]` 文本占位符）并立即重试，会话不再中断。降级标志存入 `context.metadata["_force_text_only"]`，跨迭代及预算耗尽时的 grace call 均生效。

---

## [0.13.7] — 执行追踪与洞察

### 新增
- **执行追踪树** — 每次 Agent 执行现在会记录结构化的 span 树（LLM 调用、工具调用、子 Agent 委派），包含每步的 token 用量、耗时和状态。Span 数据持久化到 `execution_spans` 数据库表，并在聊天面板中可视化为可折叠树。
- **追踪面板** — 点击统计栏上的 "Trace" 链接，侧边面板展开完整执行树，按 span 类型颜色编码，带 token 占比条、耗时高亮，可展开查看详情（provider、token 明细、摘要、错误）。
- **自动化洞察引擎** — 每次执行后自动分析 span：工具调用循环（同一工具调用 5 次以上）、Token 热点（单次 LLM 调用占 prompt 总量 60%+）、上下文膨胀（prompt tokens 每轮增长 30%+）、错误集中、慢工具调用（>30 秒）。
- **实时循环检测** — Agent 调用同一工具达 5 次时，通过 SSE 发出 `BUDGET_WARNING` 事件即时提醒用户。
- **Provider 归因** — LLM span 显示真实 provider 名称（如 `ZAI`、`openai`），而非 litellm 的内部路由前缀。
- **执行 API** — 在 `/api/execution/` 下新增五个 REST 端点，用于查询执行记录、span 树和洞察。

### 变更
- `AgentContext` 新增 `spans` 列表和 `_span_counter`，用于 Agent 执行期间的轻量内存级 span 收集。
- `init_db()` 新增 `execution_spans` 表和 `provider` 列迁移逻辑。

---

## [0.13.6] — 协作浏览器作为聊天工作模式

### 变更
- **浏览器成为聊天工作模式** — 协作浏览器不再是独立页面，不再自建会话管理、SSE 订阅和消息列表。它现在是聊天页的一种工作区类型，与文档编辑、代码编辑、会议记录并列。浏览器视图（地址栏、前进后退、刷新）在内容区展示，聊天面板统一处理会话上下文、消息、工具确认和输入。
- **共享会话上下文** — 在聊天页讨论需求后切到浏览器模式执行，保持同一个对话、消息历史和 Agent 上下文，不再有断裂的会话或跨会话消息泄露。

### 新增
- **页面版本安全** — 所有浏览器交互（点击、输入、滚动、选择）绑定 `collab_browser_observe` 返回的页面版本；陈旧页面的操作在 Electron Bridge 层被拒绝，强制重新观察后再执行。
- **敏感字段拦截** — 密码、隐藏、文件上传、OTP、CVV、支付字段在 Electron Bridge 层硬拦截，AI 无法输入。
- **高风险点击拦截** — 匹配支付、删除、发送、提交、转账的元素返回 `confirmation_required` 而非执行，通过 `collab_browser_wait_for_user` 路由到用户。
- **新浏览器工具** — `collab_browser_select`、`collab_browser_press_key`、`collab_browser_wait_for`（网络空闲 / 文本出现 / URL 匹配）。
- **浏览器任务持久化** — `BrowserTask` 和 `BrowserTaskEvent` 数据模型及 REST API，支持任务生命周期和脱敏审计时间线。
- **按浏览器任务筛选会话** — `GET /sessions?browser_only=true` 只返回拥有协作浏览器任务的会话。

### 移除
- **独立 BrowserCollaborationPage** — 旧的独立浏览器页面（含重复的会话/SSE/消息管理）已移除。所有浏览器协作现在通过统一聊天体验完成。
- **逐工具确认弹窗** — 所有协作浏览器工具移除 `requires_permission`。安全性在 Bridge 层强制执行，不再逐个动作打断用户。

### 修复
- **跨会话消息串流** — 消除了浏览器页独立 SSE 连接和会话状态可能收到其他会话事件的根因。
- **下拉菜单层级被原生网页遮挡** — 所有会话/工作空间/任务控件移入聊天侧边栏，消除了 DOM 菜单与原生 `WebContentsView` 的层级冲突。

---

## [0.13.5] — 桌面端提示词本地化

### 修复
- **桌面端本地化系统提示词** — PyInstaller 桌面构建现在会打包运行时动态加载的 `en.json` 和 `zh-CN.json` 翻译资源；从 pip 已安装包构建桌面端时也会正确改写扁平目录布局中的 i18n 路径，避免本地化提示词退回英文或输出 `team_prompt.*` 原始键。

---

## [0.13.4] — 用量洞察

### 新增
- **用量洞察仪表盘** — Token 用量页现在以周期消耗、调用次数、缓存表现和活跃会话为主，并提供聚焦的趋势切换、模型与 Agent 排行，以及支持搜索、排序和展开摘要的会话诊断。

### 修复
- **一致的用量筛选** — 时间范围现在同时应用于概览指标和会话列表；趋势图 Y 轴预留足够标签空间，不再在左侧被裁切。

---

## [0.13.3] — 文件工作区与可靠目标完成

### 新增
- **完整文件工作区** — 工作模式文件列表支持在根目录或选中文件夹内新建文件夹、取消新建、使用 Cmd/Ctrl 或 Shift 多选、拖放批量移动，以及将项目移回工作区根目录。
- **文件操作与预览控制** — 恢复浮动右键菜单，可复制路径、下载、重命名、新建文件夹和删除；文本预览新增一键复制全部内容，`.xlsx`、`.docx`、`.pptx`、`.html` 和 `.md` 保留在工作区打开入口。

### 修复
- **目标完成兜底** — Agent 结束时若未记录终态，服务端会识别含验证证据的完成声明并自动关闭目标；不能可靠判定时则记录明确的收尾检查点，不再静默遗留过期的进行中状态。
- **更安全的文件移动** — 批量移动会在执行前校验空或重复来源、目标文件夹、名称冲突及目录移入自身等问题。

---

## [0.13.2] — 目标模式与自主会话推进

### 新增
- **目标模式** — 可通过靶心按钮或 `/goal <目标>` 创建会话级持久目标。目标会保存目标描述、验收条件、约束、检查点、状态历史、完成证据与具体阻塞原因；普通聊天输出仍完整保留在原会话中。
- **目标控制与进展时间线** — 对话界面新增目标卡片，支持暂停、继续、编辑和查看进展；进展视图会显示检查点、生命周期事件、完成证据和阻塞原因。
- **目标感知 Agent 工具** — 活动目标会注入 Agent 上下文。Agent 可读取目标、记录实质检查点，并且只有提供验证证据时才能完成目标；无法完成时必须提供具体 blocker。
- **受控自动继续** — 每次回复结束后，目标可以在独立会话回合中继续执行。除非用户另行配置，自动目标默认最多执行 10 轮、消耗 80,000 Token。

### 变更
- **目标生命周期同步到对话** — 目标创建、检查点、状态变化和自动续跑调度均通过 SSE 实时同步，并显示为会话中的可见提示。

### 修复
- **停止 Agent 时保留目标** — 中止执行中的目标任务会暂停目标并取消等待的续跑，不再悄然丢失任务目标。

---

## [0.13.1] — 可靠的上下文压缩与 Mermaid 流式渲染

### 新增
- **安全上下文压缩** — 压缩摘要前会将工具调用与工具结果转为普通文本上下文，保留工具的目的和结论，避免将供应商协议内容带入摘要；同时限制超大工具结果的长度。
- **保留最近对话轮次** — 持久化压缩会保留最新上下文，并将生成的摘要排在这些消息之前，使可见对话历史保持连贯。

### 修复
- **流式输出中的 Mermaid 语法错误 SVG** — Mermaid 图表会等待流式输出结束后再渲染，先校验语法，并将失败处理为正常提示，不再直接展示 Mermaid 的 `Syntax error in text` SVG。
- **压缩并发与排序问题** — 同一会话处理提示词时拒绝手动压缩请求；消息读取统一按对话序号排序。

---

## [0.12.9] — 子 Agent 模型映射与设置缓存

### 新增
- **子 Agent 模型映射** — 新增成本控制机制（设置 → 通用）：当主 Agent 使用模型 M（来自 Provider P）委派子任务时，子 Agent 自动切换为映射的模型 M'（Provider P'），支持跨 Provider。数据以 `{"P|M": "P'|M'"}` JSON 存于 app_settings。解析优先级：映射命中 → 子 Agent 自身默认 → 父模型兜底。
- **子 Agent 模型映射编辑器** — 新增 `SubAgentModelMapEditor` 组件，每行两个 `ModelSelector` 下拉（父→子），支持增删。

### 修复
- **设置页切换标签的加载闪烁** — `SettingsPage` 为条件渲染，每次切换标签都会重新请求 `/settings`、`/providers` 及每个 Provider 的 `/providers/:name/models`。新增模块级 `useSettingsData()` 缓存：再次挂载时立即渲染，仅在显式的 Provider 变更或保存后才重新拉取。
- **流式过程中图表/KPI 卡在加载态** — 将 `isStreaming` 判断移到 `ChartBlock`/`KpiBlock` 的 `catch` 块中，图表在 JSON 一旦解析成功就立即渲染，无需等待整段 AI 回复结束。

### 变更
- **委派使用解析后的模型** — 子 Agent 的事件上报与经验反思现在使用子 Agent 实际解析出的模型/Provider，而非父 Agent 的。

---

## [0.12.8] — 对话富可视化

### 新增
- **对话富可视化** — AI 回复现在可渲染 Mermaid 流程图、时序图、状态图、ER 图和架构关系图。仅在消息包含图表时才加载 Mermaid，保持首次打开对话的速度。
- **数据图表与 KPI 指标卡** — 新增 Markdown 围栏协议，支持柱状图、折线图、面积图、饼图、散点图和 KPI 摘要卡。图表支持放大、复制为 PNG，以及下载高清 PNG，便于直接分享。
- **可视化校验测试** — 前端 schema 测试覆盖标准图表、历史消息、自动推断分类字段、非法数据拦截和 KPI 解析。

### 修复
- **历史图表兼容** — 旧消息中 `series: ["字段"]` 与 `xField` 格式会自动规范化，并能与当前对象格式图表一起正常渲染。

## [0.12.7] — 叠影修复与图片工具增强

### 修复
- **精灵桌宠动画叠影** — `_align_frames` 方法使用 `alpha_composite` 进行帧对齐，它会叠加而非替换像素，导致半透明残影累积形成重影。已修复：在合成前正确清除画布再写入对齐后的帧。
- **ChatGPT 订阅下参考图生成** — `_image_edit` 现在自动识别 ChatGPT 订阅提供商，路由到专用的 `_chatgpt_image_edit` 方法，通过 Codex responses API 多模态 `input_image` + `image_generation` 工具让模型真正看到参考图。

### 新增
- **增强图片生成工具** — 新增参考图编辑（`image_edit` 工具）、多比例支持（1:1、4:3、3:2、16:9、9:16）、以及 `ref-preset` 模式自动保持原图风格。支持在保留构图的前提下用新提示词重新生成图片。
- **企业微信消息处理** — 新增 `wechat_message` 工具支持读取、回复和发送企业微信消息，支持消息轮询、附件处理和可配置发送间隔。
- **工具确认改进** — 确认对话框现在显示工具名称、执行次数并支持批量批准。`tool_confirm` 消息持久化，重连后可恢复确认状态。

### 变更
- **桌宠生成进度条** — 步骤标签现在显示每个动画行的详细中文描述（如"待机动画"、"向右跑动画"等），而非通用步骤编号。
- **前端静态资源缓存** — 所有前端构建产物文件名现在包含唯一内容哈希，避免缓存失效问题。

---

## [0.12.6] — 桌宠改进

### 新增
- **AI 桌宠生成支持参考图** — 上传参考照片后，ChatGPT Codex 后端通过多模态 `input_image` 内容和 `image_generation` 工具接收参考图，生成的精灵图忠实还原参考角色的外貌、配色和风格。OpenAI API 提供商使用 `litellm.aimage_edit` 实现相同效果。
- **ChatGPT 额度面板重构** — 额度显示根据 API 返回的原始秒数动态格式化窗口大小（小时/天）和重置时间，自动适配未来的窗口变化（5 小时、7 天等），无需修改代码。

### 修复
- **桌宠生成按钮报错 `[object Object]`** — API 客户端将 `FormData` 对象做了 JSON 序列化，导致 multipart 上传失败。已修复：`ApiClient` 检测到 `FormData` 时跳过序列化且不设 Content-Type（浏览器自动加 multipart boundary）。非字符串的 `detail` 错误响应也正确转为字符串。
- **点击桌宠无法打开主窗口** — 按下时立即启动拖拽计时器，导致窗口微小位移（屏幕坐标与窗口坐标混算），污染了点击/拖拽检测。已修复：拖拽计时器仅在位移超过 4px 阈值后才启动。Sprite 桌宠点击后也会调用 `openMain()`（此前仅 SVG 桌宠有此行为）。
- **精灵桌宠左右晃动** — AI 生成的精灵图各帧角色位置不一致。已为静态动作行（待机、挥手、等待、工作、完成）增加交叉相关帧对齐，每帧相对第一帧做最优水平偏移修正，消除残余抖动。
- **精灵桌宠图像被裁剪** — Canvas 上的 `max-width/max-height: 100%` 在容器小于 192×208 帧时导致纵向压缩。已移除尺寸限制，并将 sprite 模式容器高度扩大到 208px。
- **Electron 桌宠窗口过小** — 窗口高度从 276px 增至 320px，完整容纳 192×208 精灵帧和状态气泡。

### 变更
- **桌宠风格选择器国际化** — 风格标签（像素、Q版、毛绒等）通过 i18n 系统支持中英文，不再硬编码英文字符串。

---

## [0.12.5] — 桌面宠物

### 新增
- **桌面宠物（Desktop Pet）** — Electron 桌面版新增一个悬浮、置顶的吉祥物窗口。它通过全局 SSE 流实时展示当前 Agent 状态（空闲、思考中、工作中、等待确认、任务完成、报错），支持拖拽移动，并可通过托盘/菜单快速显示或隐藏。
- **SVG 吉祥物形象** — Q 版宽壳小螃蟹，眼睛、蟹钳、腿部独立分层，带有呼吸、眨眼、工作、庆祝等状态动画。

### 修复
- **桌宠拖至屏幕边缘崩溃** — 拖拽桌宠跨越显示器边界或屏幕间隙时，不再因坐标转换失败导致主进程 `TypeError`；坐标已被限制在当前显示器工作区内。
- **任务结束后仍显示“正在思考”** — 桌宠现在会轮询 `/api/agents/monitor`，当没有运行中 Agent 时自动回到空闲状态，避免 `agent_end` SSE 事件丢失造成状态滞留。

### 变更
- **托盘与应用菜单** — macOS 和 Windows 菜单中新增“显示桌宠”/“隐藏桌宠”入口。

---

## [0.12.4] — 图片懒加载 & 多工作空间感知

### 新增
- **会话图片懒加载** — 消息列表 API 现在会剥离 base64 图片数据，通过新增的 `GET /sessions/{id}/messages/{msg_id}/images` 端点按需加载。图片密集的会话初始加载时间从数秒降至毫秒级。
- **多工作空间活跃会话感知** — `/agents/monitor` API 现在返回每个运行中会话的 `workspace` 和 `title`。工作空间切换器显示绿色徽章标识所有空间的活跃会话总数，下拉列表中每个工作空间显示各自的活跃数。会话列表中正在运行的会话显示绿色脉冲指示点。
- **图片占位符预留空间** — 图片懒加载期间显示与最终图片尺寸一致的骨架占位符，避免布局抖动和滚动跳跃。

### 修复
- **重复 `tool_call_id` 导致"没有对应的 toolcall 结果"API 报错**（会话 435）— 当模型（如 kimi-k2）跨轮次复用相同 `tool_call_id`，且第一轮被中断时，验证逻辑会错误地将孤立 tool_calls 与后续轮次的 tool 结果匹配。改用窗口匹配：只在 assistant 消息到下一个 user/assistant 消息之间的窗口内查找匹配的 tool 结果。
- **`UnboundLocalError: reasoning_tokens`**（影响 v0.11.7 ~ v0.12.3 打包版）— 该变量仅在 usage chunk 处理器内赋值，当流式响应（特别是 ChatGPT 订阅的 gpt-5.4）不含 usage 数据时，后续访问抛出 `UnboundLocalError`。已在 try 块顶部初始化 `reasoning_tokens = 0`。
- **Office `add` 命令静默插入到错误位置** — 当 AI 将具体子路径（如 `/Sheet1/row[19]`）作为 `element_path` 传给 `add` 时，OfficeCLI 会忽略索引并追加到末尾。现在自动提取父路径并设置 `--after` 在预期位置插入。工具描述已更新，明确说明 `add` 需要父容器路径。
- **文件浏览器搜索整个文件系统** — 使用绝对路径工作空间时，搜索 API 收到空的 `path` 参数并默认搜索 `/`。已从前端传递工作空间路径。搜索现在同时匹配文件名和文件路径。

### 变更
- **`message_to_response()` API** — 新增 `strip_images` 参数（默认 `True`），控制是否从响应中剥离 base64 图片数据。消息列表端点始终剥离；新增的图片端点使用 `strip_images=False`。
- **Office 工具描述** — 增强 `add` 命令文档，明确标注 `element_path` 是**父容器路径**，并提供 Excel/PPT/Word 示例。

---

## [0.12.3] — 记忆分层与工作区隔离

### 新增
- **记忆分层系统** — AgentMemory 新增 `scope`、`workspace_path`、`recall_policy` 三个字段。记忆分为四种作用域：
  - `global` — 跨工作区知识（始终注入系统提示词）
  - `workspace` — 项目专属知识（在该工作区工作时注入）
  - `agent` — 子 Agent 经验教训（仅通过语义搜索召回，不自动注入）
  - 自动分类：`team` 记忆默认 `global`，`agent_lesson` 默认 `agent`，`user_preference` 默认 `global`。
- **工作区级记忆注入** — `build_memory_prompt()` 现在分别获取全局（`scope=global, recall_policy=always`）和工作区级（`scope=workspace, recall_policy=always`）的 team 记忆，为每个项目提供上下文相关的知识。
- **记忆迁移脚本**（`scripts/migrate_memory_scope.py`）— 一次性迁移脚本，通过 conversation JOIN + 精选 key 列表，为已有记忆回填 `scope`、`workspace_path` 和 `recall_policy`。

### 变更
- **记忆 API**（`/api/memory`）— 列表端点支持 `scope`、`recall_policy`、`workspace_path` 过滤，直接查询新列（原先通过 conversation JOIN 实现）。响应包含三个新字段。
- **`memory_save` 工具** — 根据 `memory_type` 自动设置 `scope` 和 `recall_policy`：`team` → `global/always`，其余 → `agent/query_only`。
- **经验教训持久化**（`persist_lesson`、`persist_preferences`、`spawn_sub_agent` 经验提取）— 所有保存路径现在都会传递 `workspace_path` 并设置合适的 `scope`/`recall_policy`。
- **ReflectMiddleware** — 从 `context.metadata` 提取 `workspace_path` 并传递到经验/偏好持久化。
- **CLI** — 修复 `build_memory_prompt` 调用传递 `workspace_path`；移除 `__main__.py` 中的重复调用；`workspace_path` 现存入 `context.metadata`。
- **向量搜索**（`agent_memory_search_vector`、`agent_memory_search`）— 均支持可选的 `scope` 和 `workspace_path` 过滤，实现更精细的召回。
- **PyInstaller spec 文件** — 修复 i18n JSON 文件收集路径，使用 `_CRABAGENT_ROOT` 替代 `SRC`，确保打包正确。

### 修复
- **`init_db()` 迁移** — 为 `agent_memory` 表新增 `scope`、`workspace_path`、`recall_policy` 列的 ALTER TABLE 逻辑，旧版本升级时自动添加列。
- **CLI 重复调用 `build_memory_prompt`** — 第二次调用缺少 `workspace_path`，覆盖了第一次结果，导致工作区记忆丢失。

### 修复
- **ChatGPT 速率限制重置卡消费失败（400 错误）** — `_consume_reset_credit` 请求体缺少 `redeem_request_id` 字段，导致 OpenAI wham API 拒绝请求。已补上该字段。
- **CompressMiddleware 对 ChatGPT 订阅模型静默跳过** — 压缩中间件检测到 ChatGPT 订阅模型时会跳过处理，可能导致长会话耗尽上下文窗口。

### 变更
- **重置卡按钮增加确认弹窗** — 点击"⚡ 立即使用重置"后会弹出确认对话框，防止误触消耗。
- 更新 Kimi/Moonshot 模型列表和上下文窗口限制。

### 改进
- **SSE 重连可靠性** — 挂起的 `user_input` / `confirm` 请求在 SSE 重连时重新发送，消除最长 30s 的延迟。
- **记忆系统稳定性** — `numpy` 和 `memory_embed` 延迟导入，防止无 numpy 环境下 PyInstaller 打包版启动崩溃。
- **压缩质量** — 原样发送消息以利用 prompt cache，压缩指令单独追加；限制压缩 prompt 字符量防止触发失败。

---

## [0.11.7] — 图片生成持久化修复

### 修复
- **生成的图片在流式输出结束后消失** — 根因是一连串问题：
  - `_on_image_generated` 监听 `TOOL_RESULT` 事件，其 payload 被截断到 2k 字符，导致较大 JSON 解析失败。改为监听 `MESSAGE_CREATED`，携带完整的 20k 字符结果。
  - Tool 消息现在包含 `name` 字段，图片处理器可以识别 `image_generate` 调用。
  - 前端用 `/api/files/image` + token 认证 URL 加载持久化截图时不可靠。服务端现在直接在消息 API 响应中内联 base64 `image_data`，消除二次认证请求。
  - `agent_end` 时前端合并逻辑在 DB 已有截图消息时导致重复或丢失——现已正确去重。

### 新增
- **`ImageGenerateRender`** — `image_generate` 工具的专用渲染组件。从工具结果 JSON 中提取图片路径并内联渲染，即使截图消息丢失也能显示。

### 变更
- `message_to_response` 现在将截图图片以 base64 data URL 内联到 `image_data` 字段中，前端可直接渲染。
- `Message` 类型新增可选 `image_data` 字段。

---

## [0.11.6] — GPT-5.5 Codex 支持 + 修复

### 新增
- **GPT-5.5 Codex 支持** — `gpt-5.5` 和 `gpt-5.4-mini` 模型现已在 ChatGPT Plus Codex API 中可用
  - Plus 用户可用：`gpt-5.5`、`gpt-5.4`、`gpt-5.4-mini`
  - Pro 用户额外可用：`gpt-5.5-pro`、`gpt-5.4-pro`
- **动态 litellm 模型注册** — 所有 `chatgpt/*` 订阅模型在启动时自动注册，消除 "model not mapped" 错误

### 修复
- 更新过时的 ChatGPT 订阅模型列表 — 通过实测 Codex API 验证了 Plus 账号实际可用的模型
- `gpt-5.4-pro` 不再列为 Plus 可用（已正确标记为 Pro-only）
- 旧版模型（`gpt-5.3-codex` 等）已在 Codex API 中弃用 — 保留在列表中但注明可能不可用

---

## [0.11.5] — ChatGPT 订阅支持

### 新增
- **ChatGPT Plus/Pro 订阅集成** — 用你现有的 ChatGPT 会员调用 GPT-5.x Codex 模型，无需 API Key
  - OAuth Device Code 认证：用 ChatGPT 账号在浏览器登录，和 OpenAI Codex CLI 完全相同的官方认证流程
  - 零 API 费用 — 所有用量走 ChatGPT 订阅额度，不走 API 计费
  - 支持 10 个模型：`gpt-5.4`、`gpt-5.4-pro`、`gpt-5.3-codex`、`gpt-5.3-codex-spark`、`gpt-5.3-instant`、`gpt-5.3-chat-latest`、`gpt-5.2-codex`、`gpt-5.2`、`gpt-5.1-codex-max`、`gpt-5.1-codex-mini`
  - Token 自动刷新 — 登录一次，长期有效
  - 实时额度面板：5 小时和 7 天滚动窗口用量百分比、重置倒计时、credits 余额 — 全部来自 `x-codex-*` 响应头的实时数据
  - 新增 API 端点：`POST /api/chatgpt/auth/device-code`、`POST /api/chatgpt/auth/poll`、`GET /api/chatgpt/auth/status`、`POST /api/chatgpt/auth/logout`、`GET /api/chatgpt/account`、`GET /api/chatgpt/models`
  - Provider 目录新增 `chatgpt` 类型（`auth_type: oauth`）
- **用量进度条组件** — ChatGPT 速率限制可视化进度条，按阈值变色（绿色 < 50%，黄色 50-80%，红色 > 80%）

### 使用方法
1. 进入 **设置 → Providers → 添加**
2. 类型选择 **"ChatGPT 订阅 (Plus/Pro)"**
3. 点击 **添加** — 无需 API Key
4. 在 Provider 列表中展开 ChatGPT，点击 **"登录 ChatGPT"**
5. 页面显示一个授权码 — 在浏览器中打开验证链接
6. 用你的 ChatGPT 账号登录并输入授权码
7. CrabAgent 自动检测登录成功 — 完成！
8. 选择模型（如 `gpt-5.4`）即可开始使用
9. 随时点击 **"查看额度"** 查看实时用量和剩余配额

---

## [0.11.2] — Windows 全面兼容

### 新增
- **Windows 桌面应用** — `crabagent --build-desktop` 自动检测平台，Windows 上生成 NSIS 安装器（.exe），macOS 上生成 .dmg
  - 新增 `scripts/build-desktop.ps1` PowerShell 构建脚本
  - electron-builder 配置：NSIS 目标，支持桌面/开始菜单快捷方式、自定义安装路径、中英文安装界面
  - Electron `main.js` 全面跨平台：`netstat`+`taskkill` 端口清理、`where` 路径解析、`explorer` 打开目录、`windowsHide` 隐藏控制台、`taskkill /T /F` 进程树终止
- **OfficeCLI Windows 支持** — 探测路径新增 `%LOCALAPPDATA%`、`%PROGRAMFILES%`、`%PROGRAMFILES(X86)%`（含 `.exe` 后缀）；Windows 安装提示 `winget install HaiYing.OfficeCLI`

### 修复
- **bash 工具在 Windows 上** — 修复 6 个 Unix 专用问题：
  - shell profile 命令（`.zprofile`、`.bash_profile`）在 cmd.exe 中语法错误 → Windows 上跳过
  - 硬编码 `utf-8` 解码导致中文乱码（GBK/cp936）→ 动态检测 `locale.getpreferredencoding()`
  - `nohup ... & echo $!` 后台模式失败 → 改用 PowerShell `Start-Process`
  - `ps -p {pid}` 进程检查失败 → 改用 `tasklist`
  - `start_new_session=True`（仅 POSIX）→ Windows 上用 `creationflags=CREATE_NEW_PROCESS_GROUP|CREATE_NO_WINDOW`
  - 工具描述在 Windows 上改为"shell command"而非"bash command"
- **TUI 在 Windows 上崩溃** — `logging.FileHandler("/tmp/crabagent.log")` 硬编码 Unix 路径 → 改用 `tempfile.gettempdir()`
- **OfficeCLI 在 Windows 上提示"未安装"** — 探测路径全为 Unix；`documents.py` fallback 硬编码 `/usr/local/bin/officecli` → 改为正确的 503 错误
- **sandbox.py** — 危险路径列表仅有 Unix 路径；现已包含 `C:\Windows\System32`、`C:\Program Files`，Windows 特权命令（`runas`、`takeown`、`icacls`、`bcdedit`、`reg delete HKLM`），以及物理设备写入检测
- **files.py** — `http.server` 子进程在 Windows 上弹出控制台窗口 → 添加 `CREATE_NO_WINDOW` 标志
- **PyInstaller spec** — 排除列表中的 `msvcrt`、`win32api`、`win32com`、`msilib` 在 Windows 上是必需的 → 改为条件排除

---

## [0.11.1]

### 新增
- **文件树右键菜单** — 在文件浏览器中右键任意文件/文件夹即可管理
  - **重命名** — 内联编辑，Enter 确认，Esc 取消
  - **删除** — 确认弹窗，区分文件/文件夹
  - **新建文件/文件夹** — 目录节点上内联输入，自动展开父目录
  - **下载** — 浏览器下载（token 认证）
  - **复制路径** — 复制绝对路径到剪贴板
  - 后端新增：`DELETE /api/files/manage`、`POST /api/files/rename`、`POST /api/files/create`、`GET /api/files/download`
- **聊天文件上传** — 输入框支持上传任意文件类型（不再限于图片）
  - 点击 📎 按钮、拖拽或粘贴文件到输入框
  - 支持 Office 文档（.docx/.xlsx/.pptx）、PDF、文本文件等
  - 文件存储在 `~/.crabagent/uploads/{user_id}/`，不污染工作目录
  - 上传后文件路径自动注入 prompt，Agent 可直接读取处理
  - 待发送文件以卡片形式展示（图标 + 文件名 + 大小）
- **LLM 重试实时倒计时** — API 调用失败时用户能看到完整的重试过程
  - 新增 `LLM_RETRY` SSE 事件，包含阶段、重试次数、倒计时秒数
  - 前端重试卡片：旋转图标 + 错误信息 + "X秒后重试（第2/3次）" + 进度条
  - 每秒更新倒计时，用户全程感知

### 修复
- **grep 工具** — `{ts,tsx}` 花括号扩展静默匹配零个文件（fnmatch 不支持 `{a,b}` 语法）
- **grep 工具** — 传文件路径搜索报"路径不存在"错误
- **grep 工具** — 二进制文件（数据库、图片）返回乱码浪费 token
- **glob 工具** — `Path.glob()` 先遍历 node_modules 再过滤（扫了 2274 个文件，2241 个浪费）；改用 `os.walk` 预剪枝（33 个文件，提速 132 倍）
- **glob 工具** — `*.{ts,tsx}` 花括号模式返回空结果
- **edit 工具** — `old_string` 不存在时 `ValueError` 崩溃，而非友好错误提示（count 检查在 `index()` 之后）
- **read 工具** — 目录列表隐藏所有 dotfiles（.env、.gitignore 等），无法发现配置文件
- **read 工具** — 二进制文件返回乱码而非"Binary file"提示
- **glob/grep/read** — 三个工具的排除目录列表不一致；已统一（`.crabagent` → 只排除 `molts` 子目录）
- **微信文件下载** — `.docx`/`.xlsx`/`.pdf` 文件下载失败，因为 AES 解密验证只检查图片 magic bytes（JPEG/PNG）；现支持所有常见文件类型（ZIP/PDF/文本/结构化数据）
- **LLM 双重重试** — litellm 内置重试（`num_retries=3`）与手动循环重试叠加，实际重试高达 12 次；现已关闭 litellm 内置重试（`num_retries=0`）
- **LLM 重试计数泄漏** — `_llm_retry_count` 成功后不重置，导致后续迭代可用重试次数递减

### 变更
- **glob/grep/read 工具** — 三个工具均新增 `context` 参数，支持 workspace 感知的路径解析
- **`api.del()`** — 支持可选 body 参数用于带请求体的 DELETE 请求

---

## [0.11.0]

### 新增
- **Office 深度编辑 — Excel 表格增强** — 从预览中直接操作电子表格
  - **合并/取消合并单元格**：在预览中拖拽多选（绿色矩形+行背景全覆盖），点击工具栏"合并单元格"按钮
  - **插入/删除行列**：工具栏按钮直接操作
  - **公式支持**：工具栏输入框设置公式（如 `SUM(A1:A10)`），`office_read` 自动读取计算结果
  - **直接单元格编辑**：双击任意单元格 → 内联编辑 → 通过 `data-path` 精确保存
  - **批量 API**：`POST /api/documents/quick-edit/table-op` 支持所有表格操作
  - Agent 工具描述全面更新，向 LLM 暴露所有公式/合并/主题/表格属性
- **PPT 主题编辑器** — 从预览中修改演示文稿主题配色和字体
  - 后端 `POST /api/documents/quick-edit/theme` 支持 12 色配色 + 2 字体
  - 前端 12 色选色器（accent1~6、dk1/lt1/dk2/lt2、超链接色）
  - 标题字体和正文字体选择器，10 种字体可选

### 修复
- **Excel 批量操作静默失败** — `mgr.batch()` 将 JSON 作为位置参数传递，未使用 `--commands` 标志
- **模板字面量正则转义** — `\/` 和 `\d` 在模板字面量中被 Vite/esbuild 编译时消耗，导致所有基于正则的 `parseCellPath` 对非平凡表格数据失效
- **硬编码 sheet 名称** — 合并/公式操作硬编码 `"Sheet1"`，未使用 `data-path` 中的实际 sheet 名
- **单元格选择视觉反馈** — 现在同时使用行级背景（覆盖稀疏数据的完整矩形）和单元格级边框

---

### 变更
- **双模式概念 — 对话模式 & 工作模式** — CrabAgent 的两种工作模式正式成为产品核心叙事
  - **对话模式 💬** — 会话列表 + 全宽对话面板。默认模式，适合提问、头脑风暴、调研和 Agent 委派
  - **工作模式 🛠️** — AI 对话缩小为 350px 侧边栏，工作区占据右侧，实时显示文档预览、代码编辑器、原型构建器或会议记录
  - **自动切换**：AI 创建或打开文件时，界面自动从对话模式切换到工作模式；用户可一键切回
  - **工作区类型**：文档（Office 预览 + 内联编辑 + 时间线）、代码（Monaco 编辑器）、原型（源码/预览分屏）、会议（结构化记录 + 待办提取）

### 更新
- **README（中英双语）** — 全面重写，以对话模式 / 工作模式为主线，含 ASCII 布局图、工作区类型表和实战示例
- **平台标语** — 从"你的 AI 知识工作平台"升级为"AI 知识工作平台 — 需要答案时对话，需要成果时工作"

---

## [0.10.4]

### 新增
- **日历日视图 — 事件分层显示** — 时间段事件（有结束时间）和时间点提醒（任务截止/无结束时间）现在在视觉上明确区分
  - **块事件**（会议、有时段的任务）：保持原有彩色块状在时间轴上显示
  - **针事件**（提醒、截止）：在时间轴右侧以浮动红色标签显示，精确定位在触发时间点（`translateY(-50%)` 垂直居中）
  - **自适应布局**：存在提醒事件时，块事件自动从右侧收缩 150px，避免重叠
  - **块最小高度**：从 24px 提升到 36px，短事件可读性更好
  - 纯前端改动，仅在 `DayView` 组件中实现，后端零变动

---

## [0.10.3]

### 修复
- **微信图片接收** — 微信用户发送的图片现在能正确接收、解密并由 Agent 处理
  - **AES key 格式 bug**：iLink 在 `media.aes_key` 中返回的 key 是 base64(hex_string) 双重编码格式，`_normalize_key` 无法解析，fallback 到 MD5 生成错误 key 导致解密出垃圾数据。修复：在 `crypto.py` 中新增 base64-of-hex 解码路径，并在 `download_media()` 中优先使用 `aeskey` 字段（纯 hex 格式）
  - **非 vision 模型的图片处理**：当默认模型无法处理 `image_url` 内容块时，图片会保存到本地文件并附带文字提示，引导 Agent 自行发现并调用可用的图片分析工具（如 MCP vision 工具）。system prompt 已更新，指示 Agent 自动检测图片识别能力
  - **图片尺寸显示**：iLink 不返回图片的 width/height 字段时，`[图片 0x0]` 占位符改为 `[图片]`

### 新增
- **微信会话归档** — 自动滚动归档长微信会话，防止上下文无限增长
  - **日期触发**：会话创建日期不是今天时，在用户回复发送后异步归档
  - **数量兜底**：prior 消息超过 150 条时触发归档
  - **摘要注入**：旧会话由 LLM 压缩为摘要（≤5000 字），旧会话改名为 `(已归档 MM-DD HH:MM)`，新会话创建并注入摘要作为初始上下文
  - **用户无感知**：归档在回复发送完成后异步执行，用户无需等待
  - **优雅降级**：LLM 摘要失败时跳过归档，下次触发时重试

---

## [0.10.2]

### 新增
- **微信渠道（iLink Bot）** — 基于腾讯 iLink Bot API 的完整微信双向通信集成
  - 扫码登录、异步长轮询消息循环（35秒）、AES-128-ECB 媒体加密
  - 收到微信消息自动通过 Agent 处理并回复（支持多轮对话记忆）
  - 可配置微信渠道工作空间；会话标记 `source='wechat'` 实现隔离
  - REST API：`GET /api/wechat/status`、`POST /api/wechat/qrcode`、`PUT /api/wechat/config`、`POST /api/wechat/test`、`GET /api/wechat/conversations`
  - 前端 `WeChatPanel`：绑定状态、工作空间选择、通知开关、会话记录
- **微信通知联动** — 系统通知（定时任务结果、邮件摘要、邮件轮询告警）自动推送微信
  - 按类别开关：任务逾期、定时任务完成、邮件摘要
  - `context_token` 持久化：首次收到消息时自动保存推送目标和 token，服务重启后自动恢复
  - 邮件上下文注入：邮件通知推送到微信时，自动将邮件详情（发件人、主题、正文、草稿）注入微信会话上下文，用户在微信中说"回邮件"时 Agent 有完整上下文
- **设置页 Tab 布局** — 从单页竖滚改为三个 Tab：通用 / 搜索 / 微信渠道
  - 微信面板从 5 个卡片精简为 3 个：账号（绑定+工作空间+自动回复）、通知（开关+推送目标）、会话记录（可折叠）
  - 保存按钮仅在通用/搜索 Tab 显示（微信设置为即时保存）

### 变更
- `_create_notification()` 新增 `category` 参数，用于微信推送路由
- `WeChatNotification.send()` 内存 `_context_store` 为空时回退到持久化的 `notify_target_user` + `cached_context_token`
- `WeChatMessageLoop.start()` 启动时恢复持久化的 context_token 到内存缓存

### 修复
- 微信通知静默失败 "No target user_id and no cached users" — 推送目标现从首次消息自动持久化
- 邮件到微信的上下文断裂：用户在微信说"回邮件"但 Agent 无邮件上下文 — 现自动注入邮件详情到微信会话
- 通用和搜索 Section 重复使用 `Globe` 图标 — 替换为 `SlidersHorizontal` 和 `Search` 图标

## [0.10.1]

### 新增
- **文档 Quick Edit** — 在文档预览上双击文字直接编辑，支持换行分段
  - 后端 `POST /api/documents/quick-edit/text` 端点：纯文本替换（无换行）或按 `\n` 拆分为多个段落（有换行）
  - 前端 iframe 注入编辑脚本：双击→contenteditable→点外部保存/Escape取消
  - 预览 HTML 注入 `white-space: pre-wrap` CSS，让文档内的换行可见
  - 编辑前自动备份到 `~/.crabagent/docs-backup/`

### 修复
- `NameError: name 'json' is not defined` — 补全缺失的 import

## [0.10.0]

### 新增
- **语义记忆搜索** — 记忆召回从 SQL `LIKE` 关键词匹配升级为基于 `sentence-transformers` 的向量相似度搜索
  - 新增 `MemoryEmbedding` 表，为每条记忆存储 384 维 float32 向量（base64 编码）
  - `agent_memory_search_vector()` 使用 余弦相似度 × 0.7 + importance × 0.3 综合排序
  - 未安装 `sentence-transformers` 时自动降级到 LIKE 搜索
  - 新增环境变量 `CRAB_MEMORY_EMBEDDING`：`auto`（默认）/ `on` / `off`
  - 新增可选依赖：`pip install 'crabagent[memory]'`
- **跨 Agent 经验共享** — Agent 现在可以复用其他 Agent 的高质量经验
  - 当自身经验 < 5 条时，自动补充其他 Agent 的经验（importance ≥ 0.7 且相似度 ≥ 0.4）
  - 实现团队间的知识传递（如 coder 可以借鉴 researcher 的搜索策略）
- **记忆质量衰减** — 每周定时任务自动清理过时记忆
  - 每周一 03:00：`access_count=0` 且超过 30 天的记忆 importance 降低 0.1
  - importance < 0.2 且超过 60 天的记忆自动删除
- **数据清理** — 记忆条目从 645 条精简至 530 条（删除重复、低质量、过时项目文档）
- **Bash 流式输出** — bash 工具现在通过 SSE 实时流式输出，不再阻塞等待完成
  - 新增 `BASH_OUTPUT` / `BASH_EXIT` 事件类型，前端终端风格实时显示
  - 超时后自动转后台，返回日志文件路径供后续查看
- **Office 工具修复** — `office_read` 新增 `offset` 参数；`add_element` 支持 `index`/`after`/`before` 定位；`office_query` 输出超 5 万字符时自动截断
- **智能文档处理** — AI Agent 现在可以通过五个内置工具读取、创建、编辑、查询和渲染 Office 文档（`.docx`、`.xlsx`、`.pptx`）：`office_read`、`office_create`、`office_edit`、`office_query`、`office_render`
  - 后端：`OfficeManager` 封装 OfficeCLI 二进制文件执行文档操作
  - 前端：`DocumentPanel` 带拖拽调整手柄、最大化/还原按钮、拖拽遮罩层（防止 iframe 劫持鼠标事件）
  - 前端：`DocumentPreview` 支持文件类型图标、加载/错误状态、HTML 预览
  - SSE 事件实现文档操作实时可视化：`doc_op_start`、`doc_op_delta`、`doc_op_preview`、`doc_op_done`
- **Scrapling 集成增强网页抓取** — `web_scrape` 现在使用 [Scrapling](https://github.com/D4Vinci/Scrapling) 解析器实现高质量结构化 HTML 提取
  - 标题 → Markdown 标题，`<p>` → 段落（含内联链接），`<li>` → 列表，`<tr>` → 表格，`<a>` → `[文本](url)`
  - 新增 `selector` 参数，支持 CSS 选择器精确提取页面元素
  - 自动过滤噪音标签（script、style、nav、footer、侧边栏等）
  - Scrapling 不可用时自动降级到 lxml
- **会话 Agent 持久化** — 加载历史会话时自动恢复上次使用的 Agent 配置
  - 后端：`SessionResponse` 新增 `agent` 字段
  - 前端：自动加载、会话选择、新建会话时均恢复 Agent
- **上下文压缩质量修复** — 压缩摘要不再被截断
  - 提示词从"200-500 字"改为"全面详细，无长度限制，使用 Markdown 格式"
  - `max_tokens` 提高：1024 → 4096
  - 输入截断放宽：工具结果 500→2000 字符，消息 1000→3000 字符

### 变更
- **文档面板布局** — 默认宽度 480→520px，动态最大宽度计算，文档面板打开时聊天内容不再被挤压
- **Univer 死代码清理** — 移除 `UniverEditor.tsx`、`@univerjs/*` 依赖、孤立 i18n 键和"在线编辑"按钮（开源版 Univer 无法导入/编辑已有 Office 文件）
- **文件浏览器** — Git 和 Molts 区块默认折叠
- **DocumentPreview** — 优化加载/错误状态，按文件类型显示图标
- **记忆搜索** — `build_memory_prompt()`、`inject_agent_lessons()` 和 `memory_recall` 工具改用向量搜索，自动降级到 LIKE
- **Team 记忆类型修复** — 修复 `team` 类型记忆从未被注入的问题（原来错误查询 `team_knowledge`）

### 修复
- 文档面板拖拽：iframe 劫持鼠标事件导致拖拽粘死 — 使用透明遮罩层修复
- 最大化按钮：最大化后无法还原 — 修复父容器定位
- 文档面板最大化时聊天内容被挤压 — 动态 maxWidth 计算
- `office_read` 始终从第 1 段返回 — 新增 `offset` 参数
- Bash 工具硬编码 8 秒超时截断正常命令 — 改为流式输出 + 自动转后台

---

## [0.9.9.post1]

### 新增
- **Token 用量追踪** — 新增 `TokenUsage` 数据库模型、聚合查询 API（`/api/token-usage/*`）、前端 `UsagePage` 用量页面，支持每日/小时趋势图、按 Agent/模型分布、缓存命中率统计
- **上下文压缩流式展示** — 压缩摘要现通过 SSE 逐 token 流式传输（`compress_start` / `compress_delta` 事件），前端实时渲染内联卡片
- **MCP 服务器编辑** — MCP 面板支持编辑已有服务器（名称、传输方式、命令、参数、环境变量、请求头），点击铅笔图标进入编辑模式
- **GLM-5 模型支持** — 新增 glm-5、glm-5-turbo、glm-5.1 的 token 限制配置
- **前端压缩消息角色** — 新增 `compress` 消息角色，在对话中渲染为可折叠卡片，带流式动画指示器；压缩提示词移至 i18n 多语言文件

### 变更
- **MCP 后台启动** — MCP 服务器通过 `asyncio.create_task` 在 `lifespan` 中后台启动，不再阻塞应用启动；关闭时优雅取消
- **压缩时机调整** — 上下文压缩从 LLM 调用前移至 LLM 返回后，简化数据库持久化和 agent_switch 消息处理
- **Token 累积统计** — `AgentContext` 新增跨迭代的 prompt/completion/cached/reasoning tokens 累计统计；每次迭代的 token 用量持久化到数据库
- **Agent 切换消息过滤** — 从数据库加载消息时，`[Agent Switch]` / `[Agent 切换]` 消息自动过滤，不在前端显示
- **MCP 设置页签移除** — 从 MCP 面板移除 SearXNG 设置/测试页签（已移至设置页面）
- 版本号更新到 0.9.9.post1

---

---

## [0.9.6]

### 新增
- **i18n 多语言支持** — 英文 (English) + 中文，支持按会话切换语言
- 语言偏好跨会话持久保存
- 语言环境不匹配检测及重建提示

### 修复
- 语言切换现在正确更新 `User.locale` 和 `AppSetting`
- 语言切换失败时添加 console.error 日志

---

## [0.9.5]

### 新增
- **pip 可安装的桌面构建** — 从 pip 安装后执行 `crabagent --build-desktop`
- Electron 源文件包含在 wheel 中

### 变更
- README 更新，增加 `--build-desktop` 用法说明

---

## [0.9.4]

### Added
- Desktop build pipeline: `make desktop` 一条命令构建 PyInstaller 后端 + Electron .dmg
- Memory 页面：浏览/编辑/搜索项目记忆、Agent 经验、用户偏好的独立页面
- LLM 去重：提取时用 LLM 判断是否已有相似内容，避免重复积累
- ChatInput 独立组件：修复消息多时打字卡顿问题

### Changed
- 导航重构：删除 Dashboard，新增 Memory 页签；Agents 增强（统计 + 运行记录）
- 桌面程序打包：新增 `scripts/build-desktop.sh` 一键构建脚本
- 版本号：更新到 0.9.4

### Fixed
- grep 工具：从 glob 改为 os.walk + 剪枝，新增 ignore_dirs/max_depth/文件上限
- 记忆去重：lesson/preference key 从时间戳改为内容 MD5 哈希
- Agent lessons 爆炸：提取时 LLM 去重
- MemoryPage 布局：仅列表滚动，页签和搜索栏固定

---

## [0.9.1]

### 新增
- **子代理完整内容持久化** — 子代理的 tool 调用和结果现在保存到数据库（sub_agent 消息 JSON 的 `detail` 字段），刷新页面后仍可查看完整内容
- **Agents 页面重新设计** — 左右分栏布局：左侧紧凑 agent 列表，右侧详情/编辑面板，学习统计内嵌显示
- **页签状态保持** — 用 state + CSS `hidden` 替代 `react-router-dom` `<Routes>`，切换到 Dashboard/Agents 时 ChatPage 状态不会丢失

### 变更
- **用户消息气泡最大宽度** — 从 720px 缩减到 520px，CJK 文本换行更自然
- **侧边栏底部按钮布局** — 3 个工具按钮（MCP、Tasks、API Keys）改为横向一行排列
- **AgentBar 显示名** — 显示完整 display name 而非仅第一个词
- **移除 `react-router-dom`** 生产依赖（vendor-react 体积从 49KB 降至 0.03KB）

### 修复
- 刷新页面后子代理内容不可见 — `subAgentContents` Map 现在从数据库加载时自动填充
- 数据库加载的子代理消息缺少 `sub_agent_id` — 生成稳定的 `db-sub-${id}` 键
- `scrollbar-none` CSS class 未定义 — 添加了 WebKit 和 Firefox 定义
- 图片 fallback 提示语硬编码中文 — 改为英文
- `--accent-2-border` CSS 变量未定义的引用 — 直接使用 `--border`
- AgentsPage 加载前闪现"No agents" — 添加 loading spinner
- 各页面 header 高度不一致 — 统一为 `h-12`
- `shadow-lg` 原始 Tailwind class — 替换为 `shadow-[var(--shadow-lg)]` 设计 token
- 学习统计 grid 小屏溢出 — 改为 `grid-cols-2 sm:grid-cols-4`

### 移除
- 侧边栏 "Team" 按钮 — 与 Agents 页签重复，仅保留顶部导航入口
- `AgentTeamPanel.tsx` — 逻辑合并到 `AgentsPage.tsx`

---

## [0.9.0]

### 新增
- **Electron 桌面应用** — 原生 macOS 窗口，自动启动 Python 后端、自动登录、支持系统托盘
  - `electron/` 目录，含 `main.js` / `preload.js` / `electron-builder` 打包配置
  - 旧 PySide6 GUI 已移除，换成 Electron + Web UI 方案
  - macOS `.app` + `.dmg` 通过 `npm run build:mac` 构建
  - 螃蟹 emoji（🦀）应用图标，使用 macOS 原生 CoreText 渲染
- **多工作空间支持** — 按工作目录筛选会话
  - `GET /api/sessions?workspace=` 查询参数
  - `GET /api/sessions/workspaces` 端点 — 列出工作空间及会话数量
  - Web UI 新增 `WorkspaceSwitcher` 组件，使用目录选择器替代手动输入路径
  - `list_conversations()` 服务层支持 `workspace` 过滤
- **全局数据库迁移** — 首次启动时自动将 CWD 下的 `crabagent.db` 迁移到 `~/.crabagent/`
  - `init_db()` 中新增 `_migrate_db_to_home()`，检测旧 DB 并复制
  - `db_url` 默认值改为 `~/.crabagent/crabagent.db`

### 变更
- **认证重构** — `hash_password` / `verify_password` 提取到 `core/auth_utils.py` 以便共享
- **移动端适配** — NavBar 小屏仅显示图标、TaskBoard 改为底部抽屉、ChatPanel/InputBar 紧凑布局
- **SSE 重连修复** — `useSSE.ts` 正确处理 `"message_created"` 事件类型

### 修复
- Electron 窗口启动后自动关闭的问题（移除 `titleBarStyle: hiddenInset`，完善生命周期）
- `QFileSystemModel` 导入修正（从 `QtGui` 移到 `QtWidgets`）

### 移除
- PySide6 GUI 模块（`src/crabagent/gui/`）— 由 Electron 替代
- `gui` 可选依赖（`PySide6`、`qasync`、`markdown2`）

---

## [0.8.1]

### 新增
- **长期记忆中间件框架**（`core/agent/middlewares/`）
  - `Middleware` 协议，含 `on_conversation_start` / `before_llm_call` / `on_conversation_end` 三个钩子
  - `MiddlewareChain` 运行器，单个中间件异常自动隔离不影响其它
  - 内置三个中间件：`CompressMiddleware`、`ReflectMiddleware`、`TitleMiddleware`
- **主 Loop 自动反思** — 主 Agent 现在也会在每次对话结束后抽取经验教训和用户偏好（之前仅子 Agent 抽取）
  - 规则引擎 + LLM 反思双轨
  - 新增 `llm_extract_user_preferences()` — Lobehub 风格的行为偏好挖掘（每次会话最多 3 条）
  - 写入 `AgentMemory` 表，`memory_type ∈ {agent_lesson, user_preference}`
- **按 Query 召回记忆** — `build_memory_prompt(user_id, query=...)` 会按关键词搜索与当前消息相关的团队知识 / 历史经验 / 用户偏好，注入 system prompt
- **主 Agent 的经验注入** — 新增 `inject_agent_lessons()` 公共函数，主 Loop 和子 Agent 委派复用同一逻辑
- **会话标题自动生成** — 新会话第一轮交互完成后，通过一次廉价 LLM 调用生成 4-8 字标题；写入 `conversations.title`，标记 `auto_titled=1`（新增列）
- **DOM 感知浏览器工具** — `browser_navigate` / `browser_click` / `browser_type` / `browser_scroll` 现在会给所有可见可交互元素注入 `data-crab-idx` 属性，并返回编号列表（`[1] a "登录"`、`[2] input[email]` 等）
- **`browser_click_index` 工具** — 用 `[N]` 编号点击，无需再盲猜 CSS 选择器；远比传统 `browser_click(selector=...)` 可靠
- **截图嵌入 vision 模型** — 当前模型支持视觉时，浏览器工具结果会附带 base64 `image_url` 块，让 LLM 直接"看见"页面；非视觉模型仍走文字预览 + 路径提示
- **截图历史滚动** — `BrowserManager` 保留最近 N 张（默认 3）截图以控制上下文体积；超过 200KB 的图片自动跳过嵌入
- 新增配置项：`memory_auto_extract`、`memory_auto_recall`、`memory_max_inject`、`browser_strategy`、`browser_screenshot_to_llm`、`browser_screenshot_history`、`browser_screenshot_max_bytes`

### 变更
- 重构 `core/agent/agents.py` — `_classify_task` / `_rule_extract_lesson` / `_llm_reflect_lesson` 迁移到新模块 `core/agent/reflect.py`；子 Agent 委派和主 Loop 中间件共享同一反思逻辑
- `spawn_sub_agent` 中的经验注入改调公共 `inject_agent_lessons()` helper（行为不变）
- `loop.py` 工具结果支持 `str | list[dict]`（多模态）；list 内容持久化时 JSON 序列化，读取时自动还原
- Loop 的 `_build_messages` 路径在 context 挂载中间件时通过 `MiddlewareChain.run_before_llm` 触发压缩，未挂载时回退到直接调用 `compress_context`

### 修复
- 修复 `loop.py` 内联压缩调用未走中间件链的问题
- 修复 `prompt.py` 未传 `query` 给 `build_memory_prompt` 导致首条消息召回失效

---

## [0.8.0]

### 新增
- Web UI 全面重构，全新 CrabAgent 海洋青色设计系统，完整支持明暗双主题（自动检测系统偏好）
- 基于 token 的设计基础，移除所有硬编码十六进制色值
- 可复用 UI 组件库 `frontend/src/components/ui/`：Button、Input、Modal、ConfirmDialog、Toast (sonner)、Tooltip (Radix)、EmptyState、LoadingState、Skeleton、带复制和语法高亮的 CodeBlock
- 新增 `useThemeColors()` hook，recharts SVG 描边颜色自动跟随主题
- 移动端响应式：SessionList 在 `<md` 屏幕下变为滑入式抽屉，ChatPage 工具栏新增汉堡菜单按钮
- AgentsPage 从模态浮层升级为 `/agents` 独立内联页面；ChatPage 仍保留模态模式

### 变更
- Vite `manualChunks` 将 vendor 拆为 4 个 chunk（react / charts / markdown / ui），最大单 chunk 从 1.22 MB 降至 380 kB
- DashboardPage 移除 44 个内联样式和 `AGENT_THEME` 硬编码渐变，改用 `agentColor()` helper + `--agent-*` CSS 变量；Lucide 图标替换 ASCII 字符
- TodoWidget、McpStatusBar、FileBrowser、TaskBoard 全部重构为使用设计 token 和 Lucide 图标

---

## [0.7.4]

### 新增
- 会话内 Agent 切换 — `/agent`（TUI）或 `POST /api/sessions/{id}/agent`（API）切换当前 Agent 身份；工具白名单和模型跟随 Agent 画像，消息自动标记 Agent 信息
- Agent 自创工具 — 通过 `create_tool` / `update_tool` / `delete_tool` 让 Agent 自己编写并注册可复用工具；代码即时验证、存入 `.crabagent/tools/`、跨会话自动加载

### 修复
- TUI 队列与历史竞态：排队输入在渲染未完成时就被发出
- 加载带排队消息的会话时 DB 消息顺序错乱
- 双面板 TUI 中 CJK 字符渲染卡死
- Thinking 文本显示 bug（off-by-one、缓存遗漏、flush 丢失前缀）

---

## [0.7.2]

### 新增
- 双面板 TUI（基于 prompt_toolkit）：可滚动输出区（鼠标滚轮 + PageUp/Down/Home/End）、自适应输入框、实时状态栏。默认模式（`crabagent`），`--old` 回退旧版
- 鼠标文本选择：Shift + 拖动选中输出区文本，Ctrl+C 复制（macOS pbcopy / Linux xclip）
- 交互式浮窗菜单：`/model`、`/sessions`、`/provider` 改为方向键导航的滚动选择弹窗
- 流式 Thinking：`THINKING_DELTA` 事件实时流式渲染，灰色斜体样式
- 斜杠命令补全菜单悬浮显示在输入框上方

---

## [0.7.1]

### 新增
- Pipeline 可视化看板：实时 Pipeline 执行进度、Agent 卡片运行计数、成长趋势图表；历史 Pipeline 自动折叠
- `agent_runs` 表完整记录每次 Agent / Pipeline 执行的元数据（工具调用、耗时、Token、迭代数）；运行历史和 Agent 成长统计 API
- `RunRecorder` — `EventBus` 订阅器，实时为 Pipeline、主代理和子代理执行创建 `agent_runs` 记录

### 修复
- `TEXT_DELTA` / `THINKING_DELTA` 事件不再被 SSE 转发器节流丢弃
- `TEXT_DONE` 处理器使用后端完整文本确保消息完整显示
- `delegate_parallel` 嵌套对象参数不再显示 `[object Object]`

---

## [0.7.0]

### 新增
- 学习品质升级 — LLM 反思改为提取可执行的具体洞察（工具技巧、踩坑经验、领域提示），不再有"completed in X steps"之类的废话
- 失败学习 — Agent 也能从错误中成长
- Web 代理支持 — `CRAB_WEB_PROXY=http://127.0.0.1:7890` 解决防火墙环境下的搜索问题
- 学习看板 — Web UI Agent Team 面板直接查看每个 Agent 的任务统计和历史经验
- 子 Agent 持久化 — 已完成的子 Agent 在 Dashboard 中保留显示 30 分钟
