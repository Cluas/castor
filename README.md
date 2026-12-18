# Castor

**Castor** is a native Swift 6 background daemon, CLI, and 3-era MCP server for dispatching structured coding, research, and debugging tasks to `/Applications/Gemini.app` (Task mode) on macOS 15+.

## Why Castor?

1. **Single-TCC LaunchAgent Architecture**: Instead of granting macOS Accessibility (TCC) permission to every terminal, IDE, or agent host (Cursor, Claude Code, Codex, Antigravity), only the single resident `castor daemon` LaunchAgent (`dev.castor.daemon`) touches `AXUIElement`. All thin clients (`castor` CLI and `castor mcp`) talk to the daemon over a `0600` Unix domain socket (`~/Library/Application Support/castor/daemon.sock`).
2. **Zero-Popup Background Automation**: `CastorAX` drives Gemini.app without stealing focus or popping windows over your active work, and restores focus if needed.
3. **Structured File-Mailbox Handshake (`CTP/1`)**: Instead of pasting fragile multi-line prompts into SwiftUI text views, Castor writes `task.json` + `brief.md` into `<project>/.castor/tasks/<task_id>/` and sends a single-line ASCII wire header (`CTP/1 task=... nonce=...`). Completion is verified via Darwin `FSEvents` + atomic `done.json` with strict `task_id` + `nonce` anti-crosstalk matching.
4. **3-Era MCP Server**: `castor mcp` speaks JSON-RPC 2.0 over stdio supporting:
   - `2024-11-05` standard MCP (`initialize`, `ping`, `tools/list`, `tools/call`, `notifications/progress`)
   - `2025-11-25` MCP Tasks (`tasks.requests.tools.call`, `tasks/get`, `tasks/result`, `tasks/list`, `tasks/cancel`, `notifications/tasks/status`)
   - `2026-07-28` Stateless Discovery & `io.modelcontextprotocol/tasks` (`server/discover`, `tasks/update`, `_meta["io.modelcontextprotocol/serverInfo"]`, `resultType`)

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

### Protocol Specifications

- **[CTP/1 — Castor Task Protocol](docs/protocol-ctp.md)**: L1 file-mailbox contract (`task.json`, `brief.md`, `inbox.jsonl`, `events.jsonl`, `result.md`, `done.json`) with nonce verification and graceful fallback.
- **[CDP/1 — Castor Daemon Protocol](docs/protocol-cdp.md)**: L2 NDJSON RPC + server-push event stream over `AF_UNIX`, with 18 typed `CastorErrorCode`s.

### Targets

| Target | Responsibility |
| :--- | :--- |
| `CastorProtocol` | Shared `CTP/1`, `CDP/1`, `TaskPhase` FSM, `CastorError`, `CastorPaths`, and contracts (`CastorStoring`, `AXDriving`) |
| `CastorStore` | SQLite (`state.db`, `0600`) persistence for tasks, events, slot pool, and metrics |
| `CastorAX` | macOS Accessibility driver for Gemini.app (sidebar snapshot, mount resolution, slot reuse, zero-popup dispatch) |
| `CastorDaemon` | `AF_UNIX` `CDP/1` server, `FSEvents` mailbox watcher, task lifecycle & slot pool orchestration |
| `CastorMCP` | `UnixSocketClient`, 3-era `MCPServer`, CLI argument parser, LaunchAgent & agent setup managers |
| `CastorCLI` | `castor` executable wiring all subcommands |

## Build & Quickstart

Requirements: macOS 15+, Swift 6.0+ (Xcode Command Line Tools), `/Applications/Gemini.app`.

```bash
# Build release binary
swift build -c release

# Run all Swift Testing unit tests
swift test

# Install the resident LaunchAgent (grant Accessibility to this binary once in System Settings)
.build/release/castor install-daemon

# Check system health (TCC trust, Gemini.app, daemon socket & DB permissions)
.build/release/castor doctor

# Configure MCP + skills for your host agents (use --dry-run first to preview)
.build/release/castor setup-agent --agent all --dry-run
.build/release/castor setup-agent --agent all
```

### Everyday CLI Usage

```bash
# Dispatch a task and wait for completion
castor run --dir /path/to/repo --brief "Add unit tests for parser edge cases and run swift test"

# Dispatch in background and watch live events
castor run --dir /path/to/repo --brief "Audit SQLite indexes" --background
castor watch

# Follow up in an existing conversation
castor followup --conv-id <conv_id> --dir /path/to/repo --text "Also add a benchmark"

# Steer or cancel an active task
castor steer <task_id> "Keep backwards compatibility with v1 config"
castor cancel <task_id>

# Inspect tasks, pool slots, and folder mounts
castor status
castor pool status
castor mount resolve /path/to/repo
```

### Isolated Testing with `CASTOR_HOME`

Set `CASTOR_HOME` to isolate `daemon.sock`, `state.db`, and `logs/` from your live installation:

```bash
CASTOR_HOME=/tmp/castor-dev castor daemon
CASTOR_HOME=/tmp/castor-dev castor doctor
```
