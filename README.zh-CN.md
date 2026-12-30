# 🦀 CrabAgent

**本地优先的 AI 工作助手：从对话到成果，贯通文件、会议、浏览器与桌面。**

[English](README.md) | 中文 · [更新日志](CHANGELOG.zh-CN.md) · [Python 3.12+](https://www.python.org/downloads/) · [许可协议](LICENSE)

CrabAgent 将 AI 对话、任务执行、个人应用和实时工作区融为一体。你可以让 Agent 调研问题、编辑代码和 Office 文档、做实时会议纪要、操作浏览器，或经授权控制本机 macOS 应用。**对话模式**适合提问与规划，**工作模式**适合边执行边查看文档、代码、会议记录与原型。

## 核心能力

- **对话与实时工作区**：暖中性双主题界面（保留「经典暖棕」一键预设）、`⌘K` / `Ctrl+K` 全局命令面板、按分支展示的长会话时间轴、轮次活动折叠摘要、悬浮待审批/待回答坞、本轮 Token 明细与不可变 Molt 差异视图、支持拖拽排程的交互式日历，以及剩余优先的统一 Provider 额度与余额卡片。回复支持块级流式可缩放 Mermaid 流程图、9 类图表、迷你折线 KPI 卡片、可搜索排序数据表格（含 CSV/TSV 导出）、时间轴、折叠 Diff、KaTeX 数学公式、音频/旁白与工作区媒体预览。
- **AI 团队、目标与记忆**：内置研究员、数据分析师、代码专家、内容撰写员与计划创建者，支持同步、并行、流水线及后台委派（后台支持受限 `read` 或带 SSRF 防护的公网调研），配合目标模式（逐条证据验收）与纯相关性混合召回的项目记忆。
- **智能工作台与个人应用**：在多页面个人应用中组合实时指标、趋势、目标与本地记录，支持记录级受控行动（跟进任务、日程、报告草稿、手机推送），并可通过工作室或对话预览保存与回溯配置历史。
- **实时会议助手**：macOS 麦克风 + 系统音频双路采集（带外放回声消除）、Apple 听写 / 本地 Qwen3-ASR 实时转写、五套结构化纪要模板、会中 Copilot 问答、音频留存与 Markdown 导出。
- **文件、Office 与音频**：支持目录展开记忆、Git 角标、收藏与拖拽引用的工作区文件树，Word/Excel/PowerPoint 创建/编辑/预览与快照回滚，内置 Edge TTS 旁白字幕（`narration_generate`）与 OpenAI Sound 音效配乐（`audio_generate`）。
- **CrabClaw（蟹钳 · 浏览器、桌面控制与语音）**：共享登录态协作浏览器（`computer_act`）、授权制 macOS 桌面控制（`macos_observe`、`macos_act`、OCR 屏幕标注 `macos_annotate`），以及按住说话语音控电脑与物理动鼠标/双击 Esc 即时接管。
- **外部 Agent（ACP）**：在聊天顶部直接选择 Antigravity（Gemini）或像团队成员一样委派，原样运行官方 `agy acp` 子进程（CrabAgent 不接触 OAuth Token），支持流式输出、常规确认卡、额度显示与图片内联渲染。
- **iOS 伴侣端（`ios/`）**：独立 iPhone 个人助理，涵盖「今天」首屏、设备端 Agent 与 `SKILL.md` Python 技能运行、分享扩展（OCR/文档扫描）、多桌面切换（Tailscale/局域网）、统一 Live Activity 及 Mac 额度/用量统计。

## 两种工作模式

| | 对话模式 | 工作模式 |
|---|---|---|
| 适用场景 | 提问、讨论、搜索和规划 | 创建或修改文件，边执行边查看成果 |
| 界面 | 会话列表、对话流与时间轴 | AI 侧边栏 + 文档、代码、会议、浏览器或原型画布 |
| 常见操作 | 切换模型、委派 Agent、跟踪目标 | 预览 Office/媒体文件、编辑 Markdown/代码、记录会议 |

## 快速开始

需要 Python 3.12 或更高版本。

```bash
pip install crabagent
crabagent init

crabagent                     # 交互式 TUI
crabagent --serve             # Web UI：http://localhost:5210
crabagent "帮我整理这个目录"    # 单次 CLI 查询
```

按提示配置模型提供商，或在**设置**中管理 API Key、ChatGPT 订阅登录、MCP 与各类集成。Gemini 模型请使用 Google AI Studio API Key（或通过 ACP 使用 Antigravity）。可选浏览器自动化依赖：

```bash
pip install 'crabagent[browser]'
playwright install chromium
```

已有安装升级请运行 `python -m pip install -U crabagent` 并重启服务（已有数据库自动迁移；独立桌面安装包需另行重新构建或安装）。各版本详细变更与升级注意请查阅 [CHANGELOG.zh-CN.md](CHANGELOG.zh-CN.md)。

## 主要功能说明

### 智能工作台与个人应用

- **开箱即用**：进入工作台优先打开置顶看板或最近个人应用，仅在修改页面、表结构或动作时进入工作室。
- **从指标到受控行动**：在同一应用中串联实时指标、目标与本地记录；针对单条记录触发**跟进任务、日程、报告草稿或手机推送**时，统一走「预览 → 确认/拒绝」并落库回执，支持撤权与历史追溯。
- **对话式修改**：可在对话中提议结构、页面或动作变更，经预览确认后保存，并可随时恢复历史配置（不回滚业务记录）。

### 实时会议助手

在工作模式打开「会议」面板，支持 macOS 麦克风与系统音频双路采集（内置外放回声去重，协同 Apple 听写 / 本地 Qwen3-ASR）、实时转写、会中 Copilot 问答、按通用/周会/评审/1v1/复盘模板生成结构化纪要、导入/导出 Markdown 以及将行动项沉淀到项目记忆。

### AI 团队、目标与记忆

- **委派与后台任务**：支持同步、并行、流水线与后台异步委派。后台子 Agent 默认禁用工具，仅允许显式申请受限工作区 `read` **或** 公网调研工具（`web_search` / 带 SSRF 防护的 `web_scrape`，与 `read` 互斥防外泄），并在统一运行看板中追踪进度。
- **目标模式**：点击目标按钮或输入 `/goal <目标>` 设定验收条件、约束与检查点；自动续跑会先逐条核对证据再推进新工作，仅在提供充分证据或明确阻塞项时结项。
- **项目记忆**：所有记忆一律按相关性召回（完整词分词 + 语料泛词过滤 + 向量 RRF 融合），会话内不重复注入；每轮必知规范应写入工作区 `AGENTS.md`。在「记忆」页可做召回试查、暂停条目与查看向量健康度。
- **项目协作**：同用户多会话通过编辑意向与版本校验协作，避免覆盖（协作式保护，非系统级文件锁）。

### CrabClaw（蟹钳）：浏览器、桌面控制与语音

- **协作浏览器**：与用户共享嵌入式浏览器登录态，支持多步 `computer_act` 宏；登录、验证码、MFA 仍由用户完成。
- **macOS 桌面控制**：按应用授权并需授予辅助功能与屏幕录制权限，提供融合 Set-of-Mark 的 `macos_observe`、画面稳定等待的 `macos_act`、OCR 贴合屏幕标注 `macos_annotate` 及悬浮 HUD 进度；移动物理鼠标、点击或双击 Esc 立即接管。
- **语音助手（macOS）**：按住**右 Option** 说话、松开提交，支持 Apple 实时字幕与可选本地 Qwen3-ASR 定稿（Apple Silicon macOS 26+，0.6B/1.7B，失败自动回退 Apple），支持按应用路由会话（`新任务` / `接着刚才的` / `接着当前对话`）及就绪的 ACP Agent。

### 账号安全、设备互联与远程访问

- **账号与邀请注册**：默认关闭公开注册。通过 `crabagent --set-admin-password` 或 **设置 → 账号安全** 修改初始管理员密码，再生成 24 小时单次邀请码给可信成员（普通成员仅见密码与主题设置；邀请制非多租户宿主机沙箱）。
- **远程访问与通知**：Web 服务默认监听 `0.0.0.0:5210`，请通过 Tailscale 等受控私网访问，勿直接暴露公网。设置页支持配置 Bark / ntfy 任务推送、微信、邮件、MCP 与 `.crabagent/tools/` 自定义工具。
- **设备互联与受管升级（实验性）**：在 **设置 → 设备互联** 通过五分钟一次性邀请配对可信 Tailscale IPv4 节点，状态、任务委派、审批与升级分别授权；pip 部署的 Web 服务可通过 `crabagent --serve --link-updates` 启用终端授权码 + SQLite 快照的受管 wheel 升级（请自行保留独立备份）。

## 桌面端与 iOS App

- **桌面端（macOS / Windows）**：pip 安装后运行 `crabagent --build-desktop`，或从源码执行 `make desktop`（macOS）/ `scripts/build-desktop.ps1`（Windows），内置可选状态宠物。
- **iOS 端（`ios/`）**：独立 Swift / xcodegen iPhone 应用，支持设备端 Agent 与 `SKILL.md` Python 运行时（`ios/scripts/prepare_python.sh`）、「今天」首屏、分享扩展（OCR/文稿扫描）、双向记忆同步、多桌面切换（Tailscale / 局域网）、统一 Live Activity 以及 Mac 额度/余额统计。在 `ios/Packages/CrabAgentCore` 运行 `swift test` 或使用 `scripts/build_ios_archive.sh` 归档。

## 常用配置与命令

环境变量使用 `CRAB_` 前缀（支持系统环境或 `.env`）：

| 配置 | 默认值 | 用途 |
|---|---|---|
| `CRAB_SERVE_HOST` / `CRAB_SERVE_PORT` | `0.0.0.0` / `5210` | Web 服务监听地址和端口 |
| `CRAB_DB_URL` | `~/.crabagent/crabagent.db` 对应的 SQLite URL | 数据库连接 |
| `CRAB_MAX_ITERATIONS` / `CRAB_MAX_TOKENS` | `200` / `16384` | Agent 迭代次数和响应 Token 上限 |
| `CRAB_WEB_PROXY` | 空 | 网页搜索与抓取代理 |

TUI 中输入 `/help` 查看交互命令（`/model`、`/sessions`、`/new`、`/agents`、`/memory`、`/skills`、`/molt`、`/todo`、`/goal`）。

## 开发

```bash
make install                  # 构建前端并安装可编辑版本
ruff check src/ tests/
pytest tests/
cd frontend && npm run build  # 仅构建前端
```

主要目录：`src/crabagent/core/`（Agent 与核心服务）、`src/crabagent/serve/`（FastAPI 后端）、`frontend/`（React Web 界面）、`src/crabagent/electron/`（桌面应用壳）、`ios/`（iOS 伴侣端）。

## 许可

非商业使用遵循 AGPL-3.0；商业使用需要另行获得授权。完整条款见 [LICENSE](LICENSE)。
