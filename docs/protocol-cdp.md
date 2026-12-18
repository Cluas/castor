# CDP/1 — Castor Daemon Protocol (L2 Unix Socket Control & Event Protocol)

`CDP/1` is the internal NDJSON RPC + server-push event protocol between thin clients (`castor` CLI, `castor mcp`) and the single resident `castord` LaunchAgent over `~/Library/Application Support/castor/daemon.sock` (`0600`).

## 1. Frame Format (NDJSON over `AF_UNIX` `SOCK_STREAM`)

- **Request**: `{"cdp":"cdp/1","id":"<uuid>","method":"<method>","params":{...}}`
- **Response**: `{"cdp":"cdp/1","id":"<uuid>","result":{...}}` or `{"cdp":"cdp/1","id":"<uuid>","error":{"code":"ERR_...","message":"...","retryable":false,"remediation":"..."}}`
- **Server-Push Event** (when subscribed via `task.subscribe`): `{"cdp":"cdp/1","event":"<event>","task_id":"<id>","payload":{...}}`

## 2. Methods

| Method | Params | Result |
| :--- | :--- | :--- |
| `daemon.health` | `{}` | `DaemonHealthResult` |
| `mount.resolve` | `MountResolveParams` | `MountResolveResult` |
| `pool.status` | `{}` | `PoolStatusResult` |
| `pool.prepare` | `PoolPrepareParams` | `PoolPrepareResult` |
| `pool.prune` | `PoolPruneParams` | `PoolPruneResult` |
| `task.submit` | `TaskSubmitParams` | `TaskSubmitResult` |
| `task.followup` | `TaskFollowupParams` | `TaskSubmitResult` |
| `task.steer` | `TaskSteerParams` | `TaskSubmitResult` |
| `task.cancel` | `TaskCancelParams` | `TaskSubmitResult` |
| `task.get` | `TaskGetParams` | `TaskDetailResult` |
| `task.list` | `TaskListParams` | `TaskListResult` |
| `task.subscribe` | `TaskSubscribeParams` | `{"subscribed":true}` (streams `CDPEvent` frames until EOF) |

## 3. Typed Error Codes (`CastorErrorCode`)

`ERR_TCC_DENIED`, `ERR_SCREEN_LOCKED`, `ERR_DISPLAY_ASLEEP`, `ERR_GEMINI_NOT_INSTALLED`, `ERR_GEMINI_NOT_RUNNING`, `ERR_WINDOW_UNAVAILABLE`, `ERR_UNMOUNTED_DIR`, `ERR_POOL_EXHAUSTED`, `ERR_MAYBE_SENT`, `ERR_CONV_UNHEALTHY`, `ERR_CONV_LOST`, `ERR_MODEL_UNAVAILABLE`, `ERR_INVALID_ARGS`, `ERR_NOT_FOUND`, `ERR_TIMEOUT`, `ERR_CANCELLED`, `ERR_DAEMON_UNAVAILABLE`, `ERR_INTERNAL`.
