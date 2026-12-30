<div align="center">

<img src="assets/castor-icon-squircle.png" width="112" alt="Castor" />

# Castor

### 后台驱动 Gemini，一个控制台，任意 Agent 通用。

**在 Castor 控制台、终端，或 Claude Code、Codex、Cursor、Antigravity 中，直接把编程、评审与调研任务交给 `/Applications/Gemini.app` 后台执行。**<br>
只需向 Castor 授予一次辅助功能权限，所有任务静默运行，绝不抢占你的前台窗口。

[![Release](https://img.shields.io/github/v/release/Cluas/castor?label=release&color=111111)](https://github.com/Cluas/castor/releases/latest) [![Stars](https://img.shields.io/github/stars/Cluas/castor?style=flat&color=111111)](https://github.com/Cluas/castor/stargazers) [![License](https://img.shields.io/badge/license-MIT-111111)](LICENSE)<br>
![macOS 15+](https://img.shields.io/badge/macOS_15%2B-000000?logo=apple&logoColor=white) ![Swift 6](https://img.shields.io/badge/Swift_6-F05138?logo=swift&logoColor=white) ![Homebrew Cask](https://img.shields.io/badge/Homebrew-cluas%2Ftap%2Fcastor-FBB040?logo=homebrew&logoColor=black)

**[快速开始](#快速开始)** &nbsp;·&nbsp; **[核心能力](#核心能力)** &nbsp;·&nbsp; **[系统架构](#系统架构)** &nbsp;·&nbsp; **[命令行用法](#日常命令行用法)** &nbsp;·&nbsp; **[协议规范](docs/protocol-ctp.md)** &nbsp;·&nbsp; [English](README.md) · **简体中文**

<br>

<img src="assets/screenshots/zh-CN/console-tasks.png" width="900" alt="Castor 桌面控制台：任务列表、Markdown 排版报告、对齐表格、Prompt 抽屉与多轮追问输入框" />

</div>

<br>

## Castor 适合你吗？

从终端或 AI 编程编辑器调用 `/Applications/Gemini.app`（Task 模式）通常有三个痛点：每个终端/IDE 都要单独要一次 macOS 辅助功能权限、多行提示词粘贴进输入框极易丢失格式、自动执行时会反复把 Gemini 窗口弹到最前面打断工作。Castor 用一个原生应用 + 常驻守护进程彻底解决这些问题：

- **单点辅助功能边界**：全系统只有 `/Applications/Castor.app` 持有 macOS 辅助功能（TCC）权限；你的终端、Antigravity、Claude Code、Codex CLI 与 Cursor 全部保持非特权状态。
- **零弹窗后台执行与事件驱动通知**：任务静默派发到已授权的 Gemini 工作区后台运行，绝不抢占前台窗口焦点；支持 `castor wait`、`SSE /events` 进度推送与工具确认实时接力，无需轮询。
- **多账号智能路由与限流故障转移**：适配独立计费的多账号与 Google 家庭组 Gemini 额度池，自动同步真实账号名与头像，按工作目录前缀自动路由；触发限流自动进入冷却保护并无缝切换到可用账号。
- **局域网 MCP 网关**：一键将本机 Gemini 变为同一局域网内共享的 Streamable HTTP MCP 算力节点，支持 Bearer Token 鉴权、共享目录白名单及 Claude Code / Cursor / Codex 配置一键复制。
- **5 套原生主题、双语界面与单色状态栏**：支持 **黑曜石 / 北欧深蓝 / 暖纸咖啡 / 森系松墨 / 暮光紫曜** 主题与浅/深色模式切换，内置 **English / 简体中文**、Markdown 排版报告、模型选择器、可折叠侧边栏与可展开设置树、单色状态栏快速切换，以及 SHA-256 校验自动升级。
- **一键接入主流 AI 编辑器**：内置适配 `2024-11-05`、`2025-11-25` MCP Tasks 与 `2026-07-28` 无状态发现的 3 代 MCP 服务，一键写入 Antigravity CLI、Claude Code、Codex CLI 与 Cursor 配置。

如果你希望在 macOS 15+ 上把 Gemini.app Task 模式打造成稳定、不打扰前台工作的后台研发/调研执行器，Castor 就是为你准备的。

## 快速开始

**1 · 安装。** 通过 Homebrew Cask 一键安装：

```sh
brew install --cask cluas/tap/castor
```

<sub>需要 macOS 15+（Apple silicon）与 `/Applications/Gemini.app`。Homebrew 会安装 `/Applications/Castor.app`、软链 `castor` CLI、在升级重装时自动清理旧辅助功能签名缓存，并自动弹出引导窗口。如需源码编译，可克隆仓库运行 `./scripts/install.sh`（或 `./scripts/package-dmg.sh` 打包 `.dmg`）。</sub>

**2 · 一次性授予辅助功能权限。** 从引导窗口或停靠在 **系统设置 → 隐私与安全性 → 辅助功能** 旁的悬浮拖拽卡片中，直接把 `Castor` 拖入列表即可解锁第二步，点击 **Install & Activate** 启动后台服务并接通 AI 编辑器。

**3 · 下发你的第一个任务。** 在 **Castor Console** 中按 `⌘N`，让已配置 MCP 的 AI 编辑器帮你派发，或直接在终端运行：

```sh
castor doctor                                             # 自检后台服务、权限、Gemini 与授权目录
castor run --dir ~/code/my-app --brief "Audit parser edge cases and run swift test"
castor run --dir ~/code/my-app --ephemeral --brief "Summarize repo architecture"
castor watch                                              # 实时订阅所有任务进度流
castor followup --conv-id <conv_id> --dir ~/code/my-app --text "顺便补一份基准测试"
castor steer <task_id> "保持对 v1 配置文件的向后兼容"
```

## 支持的客户端与 Agent

<table>
<tr><td>

Castor 桌面控制台（macOS App） &nbsp;·&nbsp; 菜单栏状态图标（`NSStatusItem`） &nbsp;·&nbsp; `castor` CLI &nbsp;·&nbsp; Antigravity CLI &nbsp;·&nbsp; Claude Code &nbsp;·&nbsp; Codex CLI &nbsp;·&nbsp; Cursor &nbsp;·&nbsp; 任意兼容 MCP 客户端（`2024-11-05` / `2025-11-25` / `2026-07-28`）

</td></tr>
</table>

## 系统架构

所有客户端通过用户独占的本地 Unix Socket（`0600`）与 `/Applications/Castor.app` 内的守护进程通信；守护进程将任务说明落盘至项目文件信箱（`CTP/1`），零弹窗触发 Gemini 执行，并通过 Darwin `FSEvents` 与原子回执校验结果。

<p align="center">
  <img src="assets/architecture.zh-CN.svg" width="920" alt="Castor 系统架构图：非特权客户端经 CDP/1 本地 Socket 连接单点 TCC 守护进程、SQLite 存储与 CastorAX 引擎，通过文件信箱与 Gemini.app 协同" />
</p>

<details>
<summary><b>协议规范与 Swift 模块结构</b> — 面向开发者的底层细节（<code>CTP/1</code>、<code>CDP/1</code> 与 7 个 Swift 6 模块）</summary>

<br>

- **[CTP/1 — Castor 任务信箱协议](docs/protocol-ctp.md)**：L1 文件信箱契约（`task.json`、`brief.md`、`inbox.jsonl`、`events.jsonl`、`result.md`、`done.json`），带 `task_id` + `nonce` 防串话校验与超时兜底。
- **[CDP/1 — Castor 守护进程协议](docs/protocol-cdp.md)**：基于 `AF_UNIX`（`daemon.sock`）的 NDJSON RPC 与实时事件推送流，支持 18 种强类型错误码。

| 模块 Target | 职责 |
| :--- | :--- |
| `CastorProtocol` | 共享 `CTP/1`、`CDP/1`、`TaskPhase` 状态机、`CastorError`、`CastorPaths` 与核心接口契约（`CastorStoring`、`AXDriving`） |
| `CastorStore` | SQLite（`state.db`，`0600`，WAL，v2 表结构）持久化任务、时间线事件、会话池与 AX 指标 |
| `CastorAX` | Gemini.app macOS 辅助功能驱动（跨会话 PID 发现、授权目录匹配、零弹窗派发、后台模型列表枚举） |
| `CastorDaemon` | `AF_UNIX` `CDP/1` 服务端、`FSEvents` 信箱监听、看门狗自动回收与会话生命周期编排 |
| `CastorMCP` | `UnixSocketClient`、3 代 `MCPServer`、CLI 参数解析、开机自启与主流编辑器一键配置 |
| `CastorUI` | SwiftUI + AppKit 控制台（Markdown 渲染、模型选择器、会话管理、系统集成）、单色状态栏模板图标与两步拖拽引导 |
| `CastorCLI` | `castor` 主可执行程序，统一调度 CLI 命令与 `.app` 桌面 UI |

</details>

## 核心能力

### 多账号智能路由、原生主题与局域网共享

Gemini.app 的额度与 Antigravity 分开计算，家庭组多账号亦各自独立。Castor 将多个账号聚合成统一后台算力池，配合可视化路由拓扑、自适应冷却转移、5 套原生配色与局域网 MCP 网关，一站打通日常开发工作流。

<table>
<tr>
<td width="50%">
<img src="assets/screenshots/zh-CN/console-routing.png" alt="多账号智能路由拓扑图：按目录前缀匹配 Gemini 账号，支持自动路由、限流故障转移与冷却时间设置" />
</td>
<td width="50%">
<img src="assets/screenshots/zh-CN/console-settings.png" alt="可展开收起的设置侧边栏与外观设置：5 套主题配色、浅深色外观与即时中英文切换" />
</td>
</tr>
</table>

### 任务管理、Markdown 排版与模型选择

不再盯着原始日志或手动翻找目录文件。Castor 原生渲染标题、对齐表格、引用块和可一键复制的代码块，并自动过滤掉内部协议噪声，将复杂的后台调度翻译为直观的状态与活动记录。

<table>
<tr>
<td width="50%">
<img src="assets/screenshots/zh-CN/console-newtask.png" alt="新建任务弹窗：支持常用授权目录快选与动态模型下拉选择器" />
</td>
<td width="50%">
<img src="assets/screenshots/zh-CN/console-sessions.png" alt="Gemini 会话管理页：按目录分组展示会话状态、轮次与一键清理" />
</td>
</tr>
</table>

| | |
| :--- | :--- |
| **Markdown 排版 + 原文切换** | 支持标题、行内代码、表格、引用与带 Copy 按钮的代码块，并可随时切换 `Formatted \| Raw` 查看原文 |
| **动态模型选择与兜底** | 优先静默读取 Gemini.app 当前可用模型档位（5 分钟缓存），未启动或不可访问时自动兜底常见预设（`Pro` / `Thinking` / `Fast`） |
| **纠偏、追问与实时事件** | 任务进行中可发送 **Guide** 指令实时纠偏；完成后 15 分钟内可直接 **Follow-up** 追问；支持工具确认接力与 `castor wait` 进度推送 |
| **多账号智能路由** | 本地同步 Gemini 账号昵称与头像，按目录前缀自动选号，触发限流自动进入冷却并转移到可用账号 |
| **局域网 MCP 网关** | 对同一局域网开放带令牌鉴权的 HTTP MCP 服务，可精细勾选允许共享的工作目录与默认项目 |
| **会话复用与自动清理** | 单会话最多复用 15 轮后自动轮换，后台自动回收超过每目录保留数（默认 2）的过期闲置会话，也支持开启「用完自动删除」 |
| **5 套主题、双语与自动更新** | 支持 5 套精选配色与浅/深外观切换，中英文自动跟随或手动瞬切；内置 GitHub Releases 自动检测、SHA-256 校验与原子替换升级 |
| **一键收起至单色状态栏** | 点击窗口关闭（`⌘W`）、最小化（`⌘M`）或侧边栏按钮即可平滑收进单色状态栏模板图标，隐藏 Dock 图标并实时显示活跃任务数 |

### 两步拖拽授权与编辑器集成

针对 macOS 辅助功能权限打造了直观动画引导与悬浮停靠在「系统设置」旁边的拖拽卡片；当从源码重编导致 ad-hoc 签名变更时，支持一键清理失效授权缓存，并在控制台中集中管理后台服务与各大 AI 编辑器接入。

<table>
<tr>
<td width="50%">
<img src="assets/screenshots/zh-CN/onboarding-accessibility.png" alt="两步拖拽授权界面：直观展示从 Castor 拖拽到系统设置的辅助功能权限" />
</td>
<td width="50%">
<img src="assets/screenshots/zh-CN/console-integrations.png" alt="系统集成管理页：一键启停后台服务、查看授权文件夹与配置 AI 编辑器" />
</td>
</tr>
</table>

## 日常命令行用法

```sh
castor console                                # 打开 Castor 桌面控制台
castor console --tab tasks --new-task         # 直接打开新建任务弹窗
castor status --include-finished              # 查看进行中与已完成的任务
castor pool status                            # 查看所有可复用会话状态
castor pool prune --keep 2 --dry-run          # 预览待清理的冗余闲置会话
castor mount resolve /path/to/repo            # 检查目录命中的 Gemini 授权根目录
```

<details>
<summary><b>后台自动回收环境变量与本地测试命令</b></summary>

<br>

- `CASTOR_AUTO_GC=0` — 禁用后台冗余会话自动清理（默认开启）
- `CASTOR_AUTO_GC_KEEP=2` — 每个授权目录保留的闲置会话数上限（默认 `2`）
- `CASTOR_AUTO_GC_INTERVAL_SEC=300` — 周期扫描清理间隔秒数（默认 `300`）
- `CASTOR_MAX_SLOT_TURNS=15` — 单会话累计复用 N 轮后自动退休回收（默认 `15`，`0` 为不限）
- `CASTOR_RESERVE_SEC=900` — 任务完成后保留给 `followup` 续聊的独占窗口秒数（默认 `900` 即 15 分钟）
- `CASTOR_HOME=/tmp/castor-dev` — 隔离 `daemon.sock`、`state.db` 与 `logs/` 到临时目录以便开发调试
- `swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing` — 在仅有 Xcode Command Line Tools 的环境下运行全部单元测试

</details>

## 隐私与权限说明

Castor **100% 运行在你的本机 Mac 上**，无任何遥测上报或外部服务器依赖。任务信箱与状态数据仅保存在 `<project>/.castor/tasks/` 与 `~/Library/Application Support/castor/`（目录权限 `0700`，Socket 与数据库权限 `0600`）。Gemini.app 仅能访问你在 **Gemini → 设置 → Tasks → Connected Folders** 中显式授权的目录。

## 开源协议

[MIT](LICENSE)

<br>

<div align="center">

<a href="https://star-history.com/#Cluas/castor&Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=Cluas/castor&type=Date&theme=dark">
    <img src="https://api.star-history.com/svg?repos=Cluas/castor&type=Date" width="600" alt="Star history">
  </picture>
</a>

</div>
