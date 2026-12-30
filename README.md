<div align="center">

<img src="assets/castor-icon-squircle.png" width="112" alt="Castor" />

# Castor

### Background Gemini tasks, one Console. Any agent.

**Delegate coding, reviews, and research to `/Applications/Gemini.app` — from Castor Console, your terminal, or Claude Code, Codex, Cursor, and Antigravity.**<br>
Grant macOS Accessibility once to Castor. Every task runs quietly in the background without stealing focus or popping windows.

[![Release](https://img.shields.io/github/v/release/Cluas/castor?label=release&color=111111)](https://github.com/Cluas/castor/releases/latest) [![Stars](https://img.shields.io/github/stars/Cluas/castor?style=flat&color=111111)](https://github.com/Cluas/castor/stargazers) [![License](https://img.shields.io/badge/license-MIT-111111)](LICENSE)<br>
![macOS 15+](https://img.shields.io/badge/macOS_15%2B-000000?logo=apple&logoColor=white) ![Swift 6](https://img.shields.io/badge/Swift_6-F05138?logo=swift&logoColor=white) ![Homebrew Cask](https://img.shields.io/badge/Homebrew-cluas%2Ftap%2Fcastor-FBB040?logo=homebrew&logoColor=black)

**[Quick start](#quick-start)** &nbsp;·&nbsp; **[What it does](#what-it-does)** &nbsp;·&nbsp; **[Architecture](#how-it-fits-together)** &nbsp;·&nbsp; **[CLI](#everyday-cli)** &nbsp;·&nbsp; **[Protocols](docs/protocol-ctp.md)** &nbsp;·&nbsp; **English** · [简体中文](README.zh-CN.md)

<br>

<img src="assets/screenshots/console-tasks.png" width="900" alt="Castor Console: Task list, formatted Markdown result report, aligned tables, prompt drawer, and Follow-up composer" />

</div>

<br>

## Is Castor for you?

Using `/Applications/Gemini.app` (Task mode) from terminals or AI coding editors normally hits three walls: every terminal/IDE wants its own macOS Accessibility permission, multiline prompts break fragile UI pasting, and automation pops Gemini in front of your active window. Castor puts all of that behind one native app and background daemon:

- **Single Accessibility boundary**: Only `/Applications/Castor.app` touches macOS Accessibility. Your terminals, Antigravity, Claude Code, Codex CLI, and Cursor stay unprivileged.
- **Zero-popup background execution & reactive events**: Tasks dispatch into pre-connected Gemini folders quietly in the background without stealing focus — with instant completion & confirmation push events (`castor wait`, `/events` SSE) instead of blind polling.
- **Multi-Account Smart Routing & Auto-Failover**: Connect multiple Google accounts (e.g., work, personal, or Google Family Group accounts with separate Gemini.app quotas), sync real avatars locally, bind folders to accounts with longest-prefix rules, and automatically cool down and fail over on rate limits.
- **LAN Streamable HTTP MCP Gateway**: Turn one Mac running Gemini into a private LAN worker with Bearer token auth, folder allowlists, and one-click Claude Code / Cursor / Codex client config snippets.
- **Native macOS Console, 5 Themes & Auto-Updater**: Collapsible Magpie-style sidebar with expandable Settings tree, **Obsidian / Nordic / Warm Paper / Pine Mist / Twilight** palettes, Light/Dark modes, full **English / 简体中文** i18n, Markdown reports, live Model Picker, monochrome Menu Bar popover, and SHA-256 verified GitHub Releases auto-updates.
- **Any editor via 3-Era MCP**: Connect Antigravity CLI, Claude Code, Codex CLI, and Cursor in one click — speaking `2024-11-05` MCP, `2025-11-25` MCP Tasks, and `2026-07-28` Stateless Discovery (`io.modelcontextprotocol/tasks`).

It's for you if you want Gemini.app Task mode to act as a reliable background worker for yourself or your AI coding agents on macOS 15+.

## Quick start

**1 · Install.** Install via Homebrew Cask:

```sh
brew install --cask cluas/tap/castor
```

<sub>Requires macOS 15+ (Apple silicon) and `/Applications/Gemini.app`. Homebrew installs `/Applications/Castor.app`, links the `castor` CLI, automatically resets stale ad-hoc Accessibility entries on upgrades, and opens the setup window. Prefer building from source? Clone this repo and run `./scripts/install.sh` (or `./scripts/package-dmg.sh` to build a `.dmg`).</sub>

**2 · Grant Accessibility once.** Drag `Castor` from the setup window or the floating card beside **System Settings → Privacy & Security → Accessibility**, then click **Install & Activate** to start the background service and wire your AI editors.

**3 · Run your first task.** Press `⌘N` inside **Castor Console**, ask your MCP-connected editor to delegate a task, or run from your terminal:

```sh
castor doctor                                             # verify service, permission, Gemini & folders
castor run --dir ~/code/my-app --brief "Audit parser edge cases and run swift test"
castor run --dir ~/code/my-app --ephemeral --brief "Summarize repo architecture"
castor watch                                              # stream live progress events
castor followup --conv-id <conv_id> --dir ~/code/my-app --text "Add benchmarks too"
castor steer <task_id> "Keep backwards compatibility with v1 config"
```

## Supported agents & clients

<table>
<tr><td>

Castor Console (macOS App) &nbsp;·&nbsp; Menu Bar (`NSStatusItem`) &nbsp;·&nbsp; `castor` CLI &nbsp;·&nbsp; Antigravity CLI &nbsp;·&nbsp; Claude Code &nbsp;·&nbsp; Codex CLI &nbsp;·&nbsp; Cursor &nbsp;·&nbsp; Any MCP Client (`2024-11-05` / `2025-11-25` / `2026-07-28`)

</td></tr>
</table>

## How it fits together

Clients speak NDJSON over a user-private Unix socket (`0600`) to the single resident `castor` daemon inside `/Applications/Castor.app`, which writes structured file mailboxes (`CTP/1`), triggers Gemini silently over AX, and verifies atomic completion receipts via Darwin `FSEvents`.

<p align="center">
  <img src="assets/architecture.svg" width="920" alt="Castor System Architecture: unprivileged clients over CDP/1 AF_UNIX socket to single-TCC CastorDaemon, SQLiteStore, CastorAX, and Gemini.app file-mailboxes" />
</p>

<details>
<summary><b>Protocol specs &amp; Swift package targets</b> — under the hood (`CTP/1`, `CDP/1`, and all 7 Swift 6 targets)</summary>

<br>

- **[CTP/1 — Castor Task Protocol](docs/protocol-ctp.md)**: File-mailbox contract (`task.json`, `brief.md`, `inbox.jsonl`, `events.jsonl`, `result.md`, `done.json`) with `task_id` + `nonce` verification and graceful fallback.
- **[CDP/1 — Castor Daemon Protocol](docs/protocol-cdp.md)**: NDJSON RPC + server-push event stream over `AF_UNIX` (`daemon.sock`), with typed `CastorErrorCode` responses.

| Target | Responsibility |
| :--- | :--- |
| `CastorProtocol` | Shared `CTP/1`, `CDP/1`, `TaskPhase` FSM, `CastorError`, `CastorPaths`, and contracts (`CastorStoring`, `AXDriving`) |
| `CastorStore` | SQLite (`state.db`, `0600`, WAL, schema v2) persistence for tasks, events, sessions, and AX metrics |
| `CastorAX` | macOS Accessibility driver for Gemini.app (PID discovery, connected-folder resolution, zero-popup dispatch, live model enumeration) |
| `CastorDaemon` | `AF_UNIX` `CDP/1` server, `FSEvents` mailbox watcher, watchdog Auto-GC, and session lifecycle orchestration |
| `CastorMCP` | `UnixSocketClient`, 3-era `MCPServer`, CLI argument parser, LaunchAgent & agent config managers |
| `CastorUI` | SwiftUI + AppKit Console (Markdown renderer, Model Picker, Sessions, Integrations), monochrome Menu Bar icon, and 2-step drag-to-Accessibility setup |
| `CastorCLI` | `castor` executable wiring CLI commands and `.app` GUI launch |

</details>

## What it does

### Multi-account routing, 5 native themes & LAN MCP gateway

Gemini.app quotas are counted separately from Antigravity and per Google account — Castor turns all of your accounts into one smart pool with live Bezier routing topology, adaptive rate-limit failover, 5 calibrated UI themes, and optional LAN sharing.

<table>
<tr>
<td width="50%">
<img src="assets/screenshots/console-routing.png" alt="Smart Account Routing topology diagram linking project folders to multiple Google accounts with auto-route and auto-failover" />
</td>
<td width="50%">
<img src="assets/screenshots/console-settings.png" alt="Expandable Settings menu in Obsidian theme showing 5 theme palettes, Light/Dark appearance, and live bilingual switching" />
</td>
</tr>
</table>

### Tasks, Markdown reports & live Model Picker

Stop squinting at raw logs or copying file paths out of chat bubbles. Castor renders task results with native headings, aligned tables, blockquotes, and fenced code blocks with one-click copy, while hiding internal protocol wiring behind clean status labels and step-by-step activity.

<table>
<tr>
<td width="50%">
<img src="assets/screenshots/console-newtask.png" alt="New Task composer with connected folder quick-picks and live Model Picker" />
</td>
<td width="50%">
<img src="assets/screenshots/console-sessions.png" alt="Gemini Sessions view showing active, ready, and attention-flagged chats per folder" />
</td>
</tr>
</table>

| | |
| :--- | :--- |
| **Formatted Markdown + Raw toggle** | Headings, inline code, pipe tables, blockquotes, and copyable code blocks — plus a `Formatted \| Raw` switch when you need the original source |
| **Live Model Picker** | Queries your running Gemini.app model tiers (`models.list` with 5-minute cache) and falls back cleanly to preset tiers (`Pro`, `Thinking`, `Fast`) |
| **Live Guide, Follow-up & Events** | Steer a running task mid-flight (**Guide**), continue in the same Gemini chat within its 15-minute reservation window (**Follow-up**), and receive push confirmation prompts & `castor wait` completion barriers |
| **Multi-Account Smart Routing** | Sync local Gemini account names & avatars, bind folder prefixes to accounts, and fail over smoothly with configurable cooldown when an account hits quota |
| **LAN MCP Gateway** | Expose Streamable HTTP MCP over your local network with Bearer token auth, default/allowed workspace scopes, and copyable client snippets |
| **Session pool & Auto-GC** | Reuses mounted chats up to 15 turns, automatically prunes excess idle sessions beyond 2 per folder, or deletes immediately with **Auto-clean** (`--ephemeral`) |
| **5 Themes, i18n & Auto-Updater** | Switch **Obsidian, Nordic, Warm Paper, Pine Mist, and Twilight** across Light/Dark modes and **English / 简体中文**; checks GitHub Releases automatically with SHA-256 verification and atomic app replacement |
| **Collapse to Menu Bar** | Red close (`⌘W`), yellow minimize (`⌘M`), or the sidebar button fades Castor cleanly into a monochrome template Menu Bar icon with live active task count |

### 2-step guided Accessibility & one-click editor wiring

macOS Accessibility onboarding uses a live animated drag guide plus a Gemini-style non-activating floating panel docked beside **System Settings**, with one-click stale cache reset if you rebuild or upgrade from source.

<table>
<tr>
<td width="50%">
<img src="assets/screenshots/onboarding-accessibility.png" alt="2-step Accessibility setup with interactive drag-to-Settings stage" />
</td>
<td width="50%">
<img src="assets/screenshots/console-integrations.png" alt="Integrations & System panel managing background service, permissions, connected folders, and AI editors" />
</td>
</tr>
</table>

## Everyday CLI

```sh
castor console                                # open Castor Console
castor console --tab tasks --new-task         # jump straight to New Task
castor status --include-finished              # list active and finished tasks
castor pool status                            # inspect cached Gemini sessions
castor pool prune --keep 2 --dry-run          # preview excess idle sessions
castor mount resolve /path/to/repo            # check which Gemini root covers a folder
```

<details>
<summary><b>Background Auto-GC &amp; development environment variables</b></summary>

<br>

- `CASTOR_AUTO_GC=0` — disable background session pruning (enabled by default)
- `CASTOR_AUTO_GC_KEEP=2` — idle sessions kept per connected folder (`2` by default)
- `CASTOR_AUTO_GC_INTERVAL_SEC=300` — excess-session sweep interval in seconds (`300` by default)
- `CASTOR_MAX_SLOT_TURNS=15` — retire and recycle a conversation after N turns (`15` by default; `0` disables)
- `CASTOR_RESERVE_SEC=900` — follow-up reservation window in seconds (`900` / 15 min by default)
- `CASTOR_HOME=/tmp/castor-dev` — isolate `daemon.sock`, `state.db`, and `logs/` from your live installation
- `swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing` — run all Swift Testing suites with Command Line Tools

</details>

## Privacy & Permissions

Castor runs **100% locally** on your Mac with zero analytics, zero telemetry, and no external backend. Task files stay inside `<project>/.castor/tasks/` and `~/Library/Application Support/castor/` (`0700` directory, `0600` `daemon.sock` and `state.db`). Gemini.app can access only the workspace folders you explicitly authorize in **Gemini → Settings → Tasks → Connected Folders**.

## License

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
