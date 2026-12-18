<p align="center">
  <img src="assets/castor-icon-squircle.png" width="128" height="128" alt="Castor icon" />
</p>

<h1 align="center">Castor</h1>

<p align="center">
  Native macOS Console, Menu Bar App, Background Runner &amp; 3-era MCP Server for dispatching coding, research, and debugging tasks to <code>/Applications/Gemini.app</code> (Task mode) on macOS 15+.
</p>

## Why Castor?

1. **Castor Console & Menu Bar (`Castor.app`)**: Native SwiftUI + AppKit management console (`⌘N` New Task) featuring **formatted Markdown task reports** (headings, aligned tables, fenced code blocks with copy, blockquotes), clean readable activity streams, a live **Model Picker** (discovers your Gemini.app models with preset fallback), **Sessions** management, and an **Integrations & System** panel — plus a Dockless Menu Bar active-task counter when the main window is closed.
2. **2-Step Guided Accessibility Setup**: Only the single resident `Castor.app` background daemon touches macOS Accessibility; your terminals, IDEs, and host agents stay unprivileged. Opening `Castor.app` (or running `castor onboard`) opens **System Settings → Privacy & Security → Accessibility** alongside a Gemini-style **floating non-activating drag card** — just drag Castor onto the Accessibility list to unlock Step 2 (**Finish Setup & Connect Editors**).
3. **Zero-Popup Background Automation**: `CastorAX` drives Gemini.app quietly without stealing focus or popping windows over your active work, and restores focus if folder mounting is needed.
4. **Reliable File-Mailbox Handshake (`CTP/1`)**: Under the hood, Castor writes `task.json` + `brief.md` into `<project>/.castor/tasks/<task_id>/`, watches `FSEvents`, and verifies atomic `done.json` receipts with strict `task_id` + `nonce` anti-crosstalk matching while keeping technical details out of the everyday UI.
5. **Automatic Conversation Pool & GC**: Castor reuses mounted Gemini.app sessions with a 15-minute `followup` reservation window, retires conversations after 15 turns, prunes expired excess sessions automatically, and supports `--ephemeral` for one-shot tasks.
6. **3-Era MCP Server**: `castor mcp` speaks JSON-RPC 2.0 over stdio supporting `2024-11-05` standard MCP, `2025-11-25` MCP Tasks, and `2026-07-28` Stateless Discovery (`server/discover` & `io.modelcontextprotocol/tasks`).

## Castor Console

Launch the desktop Console directly from `/Applications/Castor.app`, the Menu Bar icon, or CLI:

```bash
castor console
castor console --tab tasks --new-task
castor console --tab pool
castor console --tab integrations
```

- **Tasks**: Filter (`All`, `Active`, `Done`, `Issues`), search, inspect formatted Markdown responses (with `Formatted | Raw` toggle), review clean step-by-step activity, send live **Guide** or **Follow-up** messages, or launch **New Task** (`⌘N`) with Workspace Folder & **Model Picker**.
- **Sessions**: Monitor active/ready Gemini chats per connected folder, prepare sessions ahead of time, or clean up excess idle history.
- **Integrations**: Restart/stop the background service, re-open the Accessibility drag guide, inspect connected Gemini folders, and configure **Antigravity CLI**, **Claude Code**, **Codex CLI**, and **Cursor**.

## Quick Install (macOS 15+)

Requirements: macOS 15+, `/Applications/Gemini.app`, Swift 6.0+ (Xcode Command Line Tools when building from source).

### Option A: Homebrew Cask (Recommended for Release Users)

```bash
brew install --cask cluas/tap/castor
```

Homebrew installs `/Applications/Castor.app`, links the `castor` CLI, and opens the guided setup window automatically (`postflight`). See [packaging/homebrew/castor.rb](packaging/homebrew/castor.rb) and [release.yml](.github/workflows/release.yml) for tap automation.

### Option B: Build & Install from Source

```bash
git clone https://github.com/Cluas/castor.git
cd castor
./scripts/install.sh
```

`install.sh` builds `/Applications/Castor.app` (signed with an icon and bundled skills), links `~/.local/bin/castor`, and opens the setup window:

1. **Step 1 — Accessibility**: Drag `Castor` from the setup window or floating System Settings card into **System Settings → Privacy & Security → Accessibility** to unlock Step 2.
2. **Step 2 — Finish Setup & Connect Editors**: Confirm `/Applications/Gemini.app` status & connected folders (e.g. `~/code` in **Gemini → Settings → Tasks → Connected Folders**), then click **Install & Activate** to start `dev.castor.daemon` and configure MCP + Skills for Antigravity, Claude Code, Codex CLI, and Cursor. Once trusted, opening `Castor.app` launches **Castor Console** directly.

### Build DMG / CLI Only

```bash
# Build signed app bundle + compressed DMG (dist/Castor-0.1.0-arm64.dmg)
./scripts/package-dmg.sh

# Or build release binary only
swift build -c release

# Run all Swift Testing unit tests (with Command Line Tools plugin path if Xcode is absent)
swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
```

## Architecture

```
Host Agents (Antigravity / Codex / Claude / Cursor / Terminal)
        │  stdio JSON-RPC 2.0 (MCP) or CLI
        ▼
  castor mcp / castor <cmd>       (CastorCLI + CastorMCP)
        │  NDJSON over AF_UNIX (CDP/1, 0600 daemon.sock)
        ▼
  castor daemon (LaunchAgent)     (CastorDaemon + CastorStore SQLite + CastorAX)
        │  Single-line CTP/1 wire prompt + FSEvents mailbox watcher
        ▼
  /Applications/Gemini.app        (reads brief.md, writes result.md + done.json)
```

### Protocol Specifications & Targets

- **[CTP/1 — Castor Task Protocol](docs/protocol-ctp.md)**: L1 file-mailbox contract (`task.json`, `brief.md`, `inbox.jsonl`, `events.jsonl`, `result.md`, `done.json`) with nonce verification and graceful fallback.
- **[CDP/1 — Castor Daemon Protocol](docs/protocol-cdp.md)**: L2 NDJSON RPC + server-push event stream over `AF_UNIX`, with 18 typed `CastorErrorCode`s.

| Target | Responsibility |
| :--- | :--- |
| `CastorProtocol` | Shared `CTP/1`, `CDP/1`, `TaskPhase` FSM, `CastorError`, `CastorPaths`, and contracts (`CastorStoring`, `AXDriving`) |
| `CastorStore` | SQLite (`state.db`, `0600`, schema v2) persistence for tasks, events, slot pool, and metrics |
| `CastorAX` | macOS Accessibility driver for Gemini.app (cross-session PID discovery, mount resolution, zero-popup dispatch) |
| `CastorDaemon` | `AF_UNIX` `CDP/1` server, `FSEvents` mailbox watcher, watchdog Auto-GC, and slot lifecycle orchestration |
| `CastorMCP` | `UnixSocketClient`, 3-era `MCPServer`, CLI argument parser, LaunchAgent & agent setup managers |
| `CastorUI` | SwiftUI + AppKit Console (`Tasks`, `Markdown`, `Model Picker`, `Sessions`, `Integrations`), Menu Bar `NSStatusItem`, and 2-step drag-to-Accessibility setup |
| `CastorCLI` | `castor` executable wiring CLI commands and `.app` GUI launch |

## Everyday CLI Usage

```bash
# Check daemon health, TCC trust, Gemini.app, socket & DB permissions
castor doctor

# Dispatch a reusable task (15-min followup reservation; auto-GC'd after expiry beyond 2 slots/mount)
castor run --dir /path/to/repo --brief "Add unit tests for parser edge cases and run swift test"

# Dispatch a one-shot task and auto-delete the conversation upon completion
castor run --dir /path/to/repo --ephemeral --brief "Summarize repo architecture in 5 bullets"

# Dispatch in background and watch live events
castor run --dir /path/to/repo --brief "Audit SQLite indexes" --background
castor watch

# Follow up, steer mid-task, or cancel
castor followup --conv-id <conv_id> --dir /path/to/repo --text "Also add a benchmark"
castor steer <task_id> "Keep backwards compatibility with v1 config"
castor cancel <task_id>

# Inspect tasks, pool slots, and folder mounts
castor status --include-finished
castor pool status
castor pool prune --keep 2 --dry-run
castor mount resolve /path/to/repo
```

### Daemon Auto-GC Environment Overrides

When running `castor daemon`, background GC and slot limits can be tuned via environment variables:

- `CASTOR_AUTO_GC=0` — disable background slot pruning (enabled by default)
- `CASTOR_AUTO_GC_KEEP=2` — idle slots kept per mounted folder (`2` by default)
- `CASTOR_AUTO_GC_INTERVAL_SEC=300` — full excess-slot sweep interval in seconds (`300` by default)
- `CASTOR_MAX_SLOT_TURNS=15` — retire & recycle a conversation after N turns (`15` by default; `0` disables)
- `CASTOR_RESERVE_SEC=900` — followup reservation window after task completion in seconds (`900` / 15 min by default)
- `CASTOR_HOME=/tmp/castor-dev` — isolate `daemon.sock`, `state.db`, and `logs/` from your live installation

## License

[MIT](LICENSE)
