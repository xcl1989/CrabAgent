# 🦀 CrabAgent

**本地优先的 AI 工作助手：从对话到成果，贯通文件、浏览器与桌面。**

[English](README.md) | 中文 · [Python 3.12+](https://www.python.org/downloads/) · [许可协议](LICENSE)

CrabAgent 将 AI 对话、任务执行和工作区放在一起。你可以让 Agent 调研问题、编辑代码和 Office 文档、操作浏览器，并在需要时借助 macOS 控制操作本机应用。对话模式适合提问和讨论；处理文件时可切换到工作模式，查看代码、文档或原型。

## 核心能力

- **对话与工作区**：多会话、多工作区，支持 Markdown、代码编辑、文档预览和原型；回复可展示 Mermaid、图表和 KPI 卡片。会话可重命名、置顶、归档，也可连同当前分支历史一起复制。
- **AI 团队与项目记忆**：按需委派研究、分析、编程和写作任务；支持并行、流水线和交接，并跨会话保存项目知识与偏好。
- **目标和任务**：维护目标、验收条件与进展，支持任务看板、日历、定时任务和会议行动项。
- **文件与文档**：读写工作区文件，创建、编辑和预览 Word、Excel、PowerPoint；支持快照和回滚。
- **CrabClaw（蟹钳 · 浏览器与 macOS 控制）**：CrabAgent 的 Computer Use 能力——协作浏览器共享登录状态并支持多步 `computer_act` 宏；macOS 控制在授权后提供融合 Set-of-Mark 视觉观察、带画面稳定等待的 `macos_act` 宏、Vision OCR 锚定屏幕标注（`macos_annotate`）、带悬浮 HUD 与执行中插话打断的按住说话语音控电脑，以及物理动鼠标/双击 Esc 即时接管。验证码、多因素验证等仍由用户处理。
- **渠道与扩展**：支持 MCP、自定义工具、邮件、微信、Tailscale 远程访问，以及 Bark / ntfy 任务推送；相关能力需要各自配置。
- **外部 agent（ACP）**：在聊天顶部直接选 Antigravity（Gemini），或像团队成员一样委派给它。Google 官方的 `agy acp` 以子进程原样运行——CrabAgent 不接触 OAuth token——流式输出进对话、通过常规确认卡请求权限、跨轮次恢复会话，模型选择器里还能看到账号剩余额度。它生成的图片在对话中内联显示。
- **项目协作**：认领只是编辑意向；同一文件展示在改和已保存的变更，保存时校验版本，避免覆盖。
- **iOS 端（`ios/`）**：独立的 iPhone 个人助理 App，以**今天**为首屏——日历、一键系统提醒、待办——Agent 在设备上执行，写入类工具需审批，个人记忆由你确认后才使用；支持富 Markdown 对话、笔记、早报、混合网页搜索、Spotlight 和可复用的 `SKILL.md` 技能（按需加载，创建需审批）。日历数据不出设备。可与桌面配对（扫码，局域网或 Tailscale 哪个通用哪个），需要电脑时把活转交给 Mac。分享扩展可从其他 App 导入文本、PDF、Office 文件和图片，设备端 OCR 与文稿扫描。

## 两种工作模式

| | 对话模式 | 工作模式 |
|---|---|---|
| 适用场景 | 提问、讨论、搜索和规划 | 创建或修改文件，边执行边查看成果 |
| 界面 | 会话列表与对话面板 | AI 侧边栏与文档、代码或原型工作区 |
| 常见操作 | 切换模型、调用工具、委派 Agent | 预览 Office 文档、编辑 Markdown、查看代码和会议记录 |

可以在界面中切换模式；Agent 打开或创建文件时也可进入工作区。对话历史仍保留，工作完成后可继续提问。

**例如**，你可以让 Agent 读取一份表格、汇总数据并创建报告；也可以让它检查项目代码、解释修改原因，再运行测试。涉及真实业务数据时，应核对数据来源和结果。

## 快速开始

需要 Python 3.12 或更高版本。

```bash
pip install crabagent
crabagent init

crabagent                  # 交互式 TUI
crabagent --serve          # Web UI：http://localhost:5210
crabagent "帮我整理这个目录"  # 单次 CLI 查询
```

启动后按提示配置模型提供商；也可在设置中配置 ChatGPT 订阅登录、MCP 和其他集成。Gemini 模型请使用 Google AI Studio API key 添加提供商。可选浏览器自动化依赖：

```bash
pip install 'crabagent[browser]'
playwright install chromium
```

Web 服务默认监听 `0.0.0.0:5210`，可能可从其他网络设备访问。远程使用前请检查认证、网络和防火墙配置，避免不必要的暴露。

## 桌面应用

桌面版支持 macOS 和 Windows。安装 CrabAgent 后可构建桌面应用：

```bash
crabagent --build-desktop
```

从源码构建也可使用 `make desktop`（macOS）或 `scripts/build-desktop.ps1`（Windows）。桌面版包含可通过托盘或菜单显示、隐藏的状态宠物。

## iOS App（源码）

`ios/` 是一个独立的 iPhone 个人助理 App（Swift 包 + xcodegen 工程）。运行时不依赖 Mac：Agent 循环、工具、审批和存储都在手机上，模型走与桌面相同的 Provider 目录（API Key）。

- **今天**是首页：当日日历（关闭 / 仅忙碌时段 / 本机显示详情——详情标记为隐私敏感，绝不发给模型）、一键保存到 iOS 提醒事项的**系统提醒**，以及待办的「继续处理」。
- **助手 → 桌面**：需要电脑时，助手调用 `handoff_to_desktop`，内联卡片列出已配对的 Mac，点一下就把活转交过去。一个手机会话对应一个桌面会话，回复回到对话里，锁屏 Live Activity 跟进桌面任务进度。在桌面**设置 → 手机联动**扫码配对——手机会同时探测 Tailscale 和局域网地址，保留能通的那个。
- **分享扩展**：从任何 App 分享文本、PDF、Word / Excel 文件或图片，各自进入独立会话并带好附件。图片和扫描页在设备端 OCR，Office 文件用内置提取器读取。系统文稿扫描可把纸质页面合成 PDF。
- **对话**渲染 Markdown（标题、列表、表格、可复制代码块），支持图片附件（缩放、剥离位置信息），并在本地维护上下文预算 + 滚动摘要，长对话不会因上下文长度失败。
- **笔记、简报、搜索**：笔记管理；早报把今天的日程、待办和最近笔记整理成几条可执行建议；周报；混合网页搜索——优先用已配对桌面的 SearXNG，不可用时回退到设备端搜索；Spotlight 索引笔记和已归档摘要（绝不索引原始聊天或记忆）。
- **助手**是需要自然语言时的入口。起点按钮只填草稿。模型只能读取你在当前会话导入的文档，创建成果或提醒前会弹出对话框展示将要写入的内容，经你确认后才执行。
- **技能在本机运行。** 从 Mac 同步的技能是完整包（`SKILL.md`、`scripts/`、`references/`）。技能说明要求执行 `python3 scripts/xxx.py` 时，`run_skill_script` 在 iPhone 上运行它，不需要 Mac 在线（运行前需确认）。依赖桌面命令或未打包的原生库的技能仍需转交给电脑。
- 关于你的**记忆**存在设备上，先进入待确认收件箱，只有你确认后才会发给模型。配对桌面后，已确认的记忆双向同步（`POST /api/memory/sync`，冲突交给你决定）。

在 `ios/Packages/CrabAgentCore` 里运行 `swift test`，用 `xcodebuild -project ios/App/CrabAgent.xcodeproj -scheme CrabAgent -destination 'platform=iOS Simulator,name=<模拟器名>' build` 构建。脚本运行时不在版本库里：先运行 `ios/scripts/prepare_python.sh` 下载 CPython、依赖并交叉编译 `pydantic-core`（需要 Rust 和 `uv`），再执行 `xcodegen generate`。没准备运行时也能构建，只是不提供 `run_skill_script`。`scripts/build_ios_archive.sh` 依次跑 Provider 目录契约检查、包测试、`xcodegen` 和用于 TestFlight 的 Release 归档。

## AI 团队、目标与记忆

内置 Agent 包括研究员、数据分析师、代码专家、内容撰写员和计划创建者。你可以在对话中指定角色，也可以让 Agent 按任务需要委派、并行处理或以流水线衔接结果；不需要团队时，直接让当前 Agent 完成即可。同步委派的子 Agent 遇到需授权的操作时，确认卡会出现在当前对话并标注来源，批准后它继续工作；它也可以向你提问。

目标模式用于持续跟踪一项工作：通过界面的目标按钮或 `/goal <目标>` 创建目标，记录验收条件、约束和检查点。可暂停、继续或查看进度；启用自动继续时，运行受目标状态和预算约束。Agent 只能以逐条验证的证据宣告完成，或以明确的阻塞项宣告未达成——暂停和放弃由你决定，续跑时会先核对每条验收条件的证据再做新的工作。提问支持推荐答案：Agent 建议的选项会排在最前并高亮，一键采纳。

项目记忆保存工作区上下文，团队知识、用户偏好和经验可用于后续会话。每轮用户消息会自动注入相关记忆：中文查询按完整词分词，泛词用语料频率过滤，关键词命中与语义（向量）命中融合，改写与精确标识符都能召回。所有记忆一律按相关性召回，没有无条件注入，同一会话内同一记忆不重复；必须在每轮都知道的内容写进工作区 `AGENTS.md`。任务看板、日历和定时任务用于管理持续工作；会议记录可提取行动项。

## CrabClaw（蟹钳）：浏览器与桌面控制

**协作浏览器**在嵌入式浏览器中与用户共享登录状态，Agent 可以导航、通过 `computer_act` 连续执行最多 4 步动作（支持 `observe_after` 自动回图）、填写非敏感表单和读取页面。需要登录、验证码或多因素验证时由用户完成；敏感输入和高风险操作受相应限制。

**macOS 控制**需要主动启用并授权应用。首次使用时按系统提示授予辅助功能和屏幕录制权限；常驻 Helper 守护进程提供融合 Set-of-Mark 截图与 AX 树观察（`macos_observe`）、窗口坐标系 `macos_act` 宏与自动画面稳定等待、Vision OCR 贴合的透明屏幕标注（`macos_annotate`），以及支持悬浮 HUD 与执行中随时暂停/停止/插话纠正的按住说话语音控电脑（可选通过 `CRAB_MACOS_TARGET_NAVIGATION=1` 开启 AX + 局部 OCR 语义精确定位）。移动物理鼠标、点击或双击 Esc 均可立即接管并暂停自动化。权限和支持能力以实际系统与应用为准。

## 项目协作与安全边界

同一用户的多个对话可以共享协作记录。显式选择有效工作区的对话可自动加入项目；解绑后不会自动重绑。认领只表示打算改哪个文件或目录、准备改什么；范围重叠会提示，仍可并行编辑。Agent 读取和编辑面板会展示相关意向及已保存摘要，文本差异可按需查看。受管保存会校验版本；遇到过期版本需重读后重新应用改动。未加入项目的对话不会向模型发送项目协作工具。

这是**协作式保护，不是系统级文件锁**：Bash 命令不再自动占用整个工作目录，但 Shell、后台进程和外部编辑器的写入也不受强制互斥；版本检查只能发现部分外部变更。记录按用户隔离，不是跨账号多人协作。

## 远程访问与集成

- **远程访问**：可通过 Tailscale 等受控网络访问 Web UI；先确认服务监听地址、认证和防火墙设置，不要直接将服务暴露到公网。
- **通知与渠道**：在设置中配置 Bark 或 ntfy，可接收任务状态推送；微信和邮件集成需要单独配置和授权。
- **扩展工具**：在设置中连接 MCP 服务；也可以通过 `.crabagent/tools/` 添加自定义工具。工具权限和外部服务权限仍需按用途配置。

## 常用配置与命令

环境变量使用 `CRAB_` 前缀，可通过环境变量或 `.env` 配置。下表列出常用选项，模型与集成也可在界面设置中管理。

| 配置 | 默认值 | 用途 |
|---|---|---|
| `CRAB_SERVE_HOST` / `CRAB_SERVE_PORT` | `0.0.0.0` / `5210` | Web 服务监听地址和端口 |
| `CRAB_DB_URL` | `~/.crabagent/crabagent.db` 对应的 SQLite URL | 数据库连接 |
| `CRAB_MAX_ITERATIONS` / `CRAB_MAX_TOKENS` | `200` / `16384` | Agent 迭代次数和响应 Token 上限 |
| `CRAB_WEB_PROXY` | 空 | 网页搜索与抓取的代理 |

TUI 中可使用 `/help` 查看命令；常用命令包括 `/model`、`/sessions`、`/new`、`/agents`、`/memory`、`/skills`、`/molt` 和 `/todo`。

## 开发

```bash
make install                  # 构建前端并安装可编辑版本
ruff check src/ tests/
pytest tests/

cd frontend && npm run build  # 前端构建
```

主要目录：`src/crabagent/core/`（Agent 与核心能力）、`src/crabagent/serve/`（API）、`frontend/`（Web 界面）、`src/crabagent/electron/`（桌面应用）。

## 许可

非商业使用遵循 AGPL-3.0；商业使用需要另行获得授权。完整条款见 [LICENSE](LICENSE)。
