# CTP/1 — Castor Task Protocol (L1 File Mailbox Protocol)

`CTP/1` defines the structured file-mailbox handshake between `castord` (host daemon) and the Task-mode model running inside `/Applications/Gemini.app`.

## 1. Mailbox Layout

For each task `task_id`, `castord` creates `<project_dir>/.castor/tasks/<task_id>/`:

| File | Owner | Mutability | Purpose |
| :--- | :--- | :--- | :--- |
| `task.json` | Host (`castord`) | Write-once | `CTPTaskManifest`: `protocol: "ctp/1"`, `task_id`, `nonce`, `project_dir`, `mount_dir`, `created_at`, `timeout_sec`, `model`, `is_followup`. |
| `brief.md` | Host (`castord`) | Write-once | Full human- & model-readable task specification. |
| `inbox.jsonl` | Host (`castord`) | Append-only | Follow-up / steer / answer / cancel instructions (`CTPInboxEntry`). |
| `events.jsonl` | Model (optional) | Append-only | Intermediate progress/milestone/blocker notifications (`CTPEventEntry`). |
| `result.md` | Model | Write/Append | Final human-readable deliverable report (Markdown). |
| `done.json` | Model (sentinel) | Atomic write | Final structured completion receipt (`CTPDoneReceipt`) containing `task_id` and `nonce`. |

## 2. Wire Prompt Format

Instead of injecting multi-line natural-language prose into SwiftUI `AXTextArea`, `castord` sends a single ASCII header line:

- New task: `CTP/1 task=.castor/tasks/<task_id>/task.json nonce=<nonce>` (or `<rel_project>/.castor/tasks/<task_id>/task.json` when mounted at a parent folder)
- Follow-up: `CTP/1 followup=.castor/tasks/<task_id>/task.json nonce=<nonce>`
- Mid-task steer: `CTP/1 steer=.castor/tasks/<task_id>/inbox.jsonl nonce=<nonce>`
- Missing receipt nudge: `CTP/1 nudge=.castor/tasks/<task_id>/done.json task_id=<task_id> nonce=<nonce>`

## 3. Completion & Anti-Crosstalk Verification

1. `castord` watches `<project_dir>/.castor/tasks/<task_id>/` using Darwin `FSEvents` / `DispatchSource` (with a 150ms debounce to tolerate non-atomic truncation/write).
2. A `done.json` receipt is accepted ONLY if:
   - `protocol == "ctp/1"`
   - `task_id == expectedTaskId`
   - `nonce == expectedNonce`
3. If `status == "blocked"` or `status == "needs_input"`, `castord` immediately transitions the task to `blocked` and surfaces `CTPBlocker` (`kind`, `message`, `suggested_command`) to the host agent via `CDP/1` & MCP without waiting for the task timeout.
4. **Graceful Fallback**: If the Gemini.app conversation becomes idle without `done.json`, `castord` sends one `CTP/1 nudge=...` prompt. If still missing, it falls back to `result.md` and marks `protocol_fallback: true`.
