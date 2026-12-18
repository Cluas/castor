<p align="center">
  <img src="assets/castor-icon-squircle.png" width="128" height="128" alt="Castor icon" />
</p>

<h1 align="center">Castor</h1>

<p align="center">
  Native Swift 6 background daemon, CLI, and 3-era MCP server for dispatching structured coding, research, and debugging tasks to <code>/Applications/Gemini.app</code> (Task mode) on macOS 15+.
</p>

## Why Castor?

1. **Single-TCC Guided Setup (`Castor.app`)**: Instead of granting macOS Accessibility (TCC) permission to every terminal, IDE, or agent host (Cursor, Claude Code, Codex, Antigravity), only the single resident `Castor.app` LaunchAgent (`dev.castor.daemon`) touches `AXUIElement`. Opening `Castor.app` (or running `castor onboard`) opens **System Settings → Accessibility** alongside a live **drag-to-grant** guide—just drag the Castor icon onto the Accessibility list.
2. **Zero-Popup Background Automation**: `CastorAX` drives Gemini.app without stealing focus or popping windows over your active work, and restores focus if folder mounting is needed.
3. **Structured File-Mailbox Handshake (`CTP/1`)**: Instead of pasting fragile multi-line prompts into SwiftUI text views, Castor writes `task.json` + `brief.md` into `<project>/.castor/tasks/<task_id>/` and sends a single-line ASCII wire header (`CTP/1 task=... nonce=...`). Completion is verified via Darwin `FSEvents` + atomic `done.json` with strict `task_id` + `nonce` anti-crosstalk matching.
4. **Automatic Conversation Pool & GC**: Castor reuses mounted Gemini.app slots with a 15-minute `followup` reservation window, retires conversations after 15 turns, automatically prunes expired excess slots beyond 2 per mount in the background, and supports `--ephemeral` (`ephemeral: true` in MCP) for fire-and-forget tasks.
5. **3-Era MCP Server**: `castor mcp` speaks JSON-RPC 2.0 over stdio supporting:
   - `2024-11-05` standard MCP (`initialize`, `ping`, `tools/list`, `tools/call`, `notifications/progress`)
   - `2025-11-25` MCP Tasks (`tasks.requests.tools.call`, `tasks/get`, `tasks/result`, `tasks/list`, `tasks/cancel`, `notifications/tasks/status`)
   - `2026-07-28` Stateless Discovery & `io.modelcontextprotocol/tasks` (`server/discover`, `tasks/update`, `_meta["io.modelcontextprotocol/serverInfo"]`, `resultType`)

## Quick Install (macOS 15+)

Requirements: macOS 15+, `/Applications/Gemini.app`, Swift 6.0+ (Xcode Command Line Tools when building from source).

### Option A: Homebrew Cask (Recommended for Release Users)

```bash
brew install --cask <OWNER>/tap/castor
```

Homebrew installs `/Applications/Castor.app`, links the `castor` CLI, and opens the guided setup window automatically (`postflight`). See [packaging/homebrew/castor.rb](packaging/homebrew/castor.rb) and [release.yml](.github/workflows/release.yml) for tap automation.

### Option B: Build & Install from Source

```bash
git clone https://github.com/OWNER/castor.git
cd castor
./scripts/install.sh
```

`install.sh` builds `/Applications/Castor.app` (signed with an icon and bundled skills), links `~/.local/bin/castor`, and opens the setup window:

1. **Accessibility**: Drag the `Castor.app` icon from the setup window into **System Settings → Privacy & Security → Accessibility**.
2. **Workspace**: Confirm `/Applications/Gemini.app` has your project root connected (e.g. `~/code` under **Gemini.app → Settings → Tasks → Connected Folders**).
3. **Agents**: Click **Install & Activate** to start `dev.castor.daemon` and configure MCP + Skills for Antigravity, Claude Code, Codex CLI, and Cursor.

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
| `CastorUI` | SwiftUI + AppKit `NSDraggingSource` setup window for drag-to-Accessibility & workspace/agent configuration |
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
