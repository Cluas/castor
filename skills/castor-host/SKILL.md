---
name: castor-host
description: Dispatch independent coding, refactoring, research, or debugging tasks to Gemini.app Task mode via Castor MCP tools or CLI.
---

# Castor Host Skill

Use **Castor** to delegate independent, scoped tasks to `/Applications/Gemini.app` (Task mode) running locally on macOS, while keeping your main session focused on orchestration and review.

> **Important**: Never install `castor-host` inside `~/.gemini/config/skills/` (that directory is read by Gemini.app workers, which should only have `castor-worker`).

## MCP Tools

Castor exposes 6 MCP tools over stdio (`castor mcp`, supporting MCP `2024-11-05`, `2025-11-25` Tasks, and `2026-07-28` stateless `io.modelcontextprotocol/tasks`):

| Tool | Purpose | Key Arguments |
| :--- | :--- | :--- |
| `dispatch` | Start a new task in a project directory | `dir` (req), `brief` (req), `model`, `conv_title`, `background`, `timeout`/`timeout_min`, `wait_seconds`, `allow_folder_menu`, `ephemeral` |
| `followup` | Continue an existing Gemini.app conversation | `conv_id` (req), `dir` (req), `text` (req), `model`, `background`, `timeout` |
| `steer` | Send mid-task guidance or answer a blocker | `task_id` (req), `text` (req) |
| `cancel` | Stop and cancel an active task | `task_id` (req) |
| `status` | Inspect one task (`task_id`) or list active tasks | `task_id`, `include_finished`, `limit` |
| `pool_status` | Inspect idle/busy Gemini.app conversation slots | *(none)* |

## Best Practices

1. **Write self-contained briefs**: Include exact goal, target file paths, constraints, and verification commands in `brief`. Castor writes it to `<dir>/.castor/tasks/<task_id>/brief.md` so Gemini.app reads it cleanly without multi-line UI injection.
2. **Use `background: true` or MCP Tasks for long runs**: For tasks taking more than ~1 minute, dispatch with `background: true` (or MCP `params.task`) and poll with `status` / `tasks/get` so your turn stays responsive.
3. **Follow up vs. one-shot (`ephemeral`)**:
   - Reuse `conv_id` returned by `dispatch` via `followup` when iterating on the same feature or bug. Castor keeps up to `2` reusable slots per mounted folder (with a 15-minute default reservation window and 15-turn cap) and automatically garbage-collects expired excess/retired conversations in the background.
   - For fire-and-forget tasks that will not need `followup`, pass `ephemeral: true` (or CLI `--ephemeral`) so Castor retires and deletes the conversation immediately after completion (except when `blocked` awaits a followup answer).
4. **Steer active tasks vs. follow up blocked tasks**:
   - While a task is still **active** (`running`, `needs_attention`, or reporting an intermediate `events.jsonl` blocker), use `steer` (or `tasks/update` in MCP `2026-07-28`) to append mid-task guidance to `inbox.jsonl`.
   - Once a task has **terminated** in `blocked` (after writing `done.json` with `status: "blocked"` or `"needs_input"`), `steer` is rejected; use `followup` (`castor followup --conv-id <conv_id> --dir <dir> --text "..."`) to answer and continue in the same conversation.
5. **Troubleshooting**: If `ERR_DAEMON_UNAVAILABLE` occurs, run `castor doctor` or start the LaunchAgent with `castor install-daemon`. If `ERR_UNMOUNTED_DIR` occurs, connect the project folder (or a parent folder) inside Gemini.app first, or run `castor mount resolve <dir>`.
