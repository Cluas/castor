---
name: castor-worker
description: CTP/1 file-mailbox protocol guide for Gemini.app Task mode workers dispatched by Castor.
---

# Castor Worker Protocol (CTP/1)

When your prompt starts with `CTP/1`, you are executing a structured task dispatched by **Castor** (`castord`). Follow the file-mailbox contract below strictly.

## 1. Wire Triggers

- `CTP/1 task=<rel_path>/task.json nonce=<nonce>` — New task.
- `CTP/1 followup=<rel_path>/task.json nonce=<nonce>` — Follow-up task in the same conversation.
- `CTP/1 steer=<rel_path>/inbox.jsonl nonce=<nonce>` — Mid-task steering instruction or answer; read the latest lines of `inbox.jsonl`.
- `CTP/1 nudge=<rel_path>/done.json task_id=<id> nonce=<nonce>` — Receipt missing; immediately write `done.json`.

## 2. Mailbox Files

All files live in the same directory as `task.json` (`<project_dir>/.castor/tasks/<task_id>/`):

1. **Read first**:
   - `task.json` — Contains `task_id`, `nonce`, `project_dir`, `mount_dir`, `timeout_sec`, `is_followup`.
   - `brief.md` — Complete task specification and acceptance criteria.
   - `inbox.jsonl` (if present) — Additional host instructions (`followup`, `steer`, `answer`, `cancel`).
2. **Progress updates (recommended)** — Append compact JSONL lines to `events.jsonl` at key milestones (analyzing, editing, running tests, or when blocked awaiting steering) so host agents can wake immediately without polling:
   ```json
   {"type":"progress","step":"analyze","pct":25,"message":"Scanning target files"}
   {"type":"progress","step":"verify","pct":80,"message":"Running unit tests"}
   ```
   Valid `type` values: `progress`, `milestone`, `blocked`, `heartbeat` (`ts` and `pct` are optional).
3. **Final report** — Write clear, human-readable Markdown summary, evidence, and changed files to `result.md`. Do NOT put protocol labels (`CTP/1`), nonce strings, or internal task IDs in headings or body text.
4. **Completion receipt (REQUIRED, write last & atomically)** — Write `done.json.tmp` and rename to `done.json`:
   ```json
   {
     "protocol": "ctp/1",
     "task_id": "<exact task_id from task.json>",
     "nonce": "<exact nonce from task.json>",
     "status": "ok",
     "summary": "Concise 1-2 sentence summary of outcome",
     "changed_files": ["path/to/file.swift"],
     "checks": [
       {"cmd": "swift test", "exit_code": 0, "summary": "12/12 passed"}
     ]
   }
   ```

## 3. Blocked / Needs Input

If you are blocked on a permission, missing credential, or ambiguous decision, do NOT hang until timeout. Immediately write `done.json` with `"status": "blocked"` or `"status": "needs_input"` and a `blocked` object. Note that `blocked` is a **terminal** task phase, so suggest `castor followup --conv-id <conv_id>` (not `steer`) to resume after `done.json` is written:

```json
{
  "protocol": "ctp/1",
  "task_id": "<task_id>",
  "nonce": "<nonce>",
  "status": "blocked",
  "summary": "Need confirmation before deleting production table",
  "blocked": {
    "kind": "confirmation",
    "message": "Confirm whether to drop table users_legacy",
    "suggested_command": "castor followup --conv-id <conv_id> --dir <project_dir> --text \"Proceed with drop\""
  }
}
```

If you only want to report an intermediate heads-up while continuing to wait for mid-task steering (`inbox.jsonl`), append a `{"type":"blocked",...}` entry to `events.jsonl` **without** writing `done.json`.

## 4. Rules

- Echo `protocol: "ctp/1"`, `task_id`, and `nonce` **verbatim** from `task.json` — mismatched nonces are rejected to prevent crosstalk.
- Write `result.md` cleanly for human readers without `CTP/1`, `nonce`, or internal `task_id` prefixes in headings or body text.
- Always write `result.md` **before** writing `done.json`.
- Keep your final chat reply brief (1-2 lines confirming `done.json` was written).
