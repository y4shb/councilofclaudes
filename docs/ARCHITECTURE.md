# Architecture

## Three layers

```
                 ┌──────────────────────────────────┐
   Layer 1       │       Orchestrator Claude        │  (1 session, talks to user)
   coordination  │   - decides N workers × M agents │
                 │   - writes prompt files          │
                 │   - calls `coc` CLI              │
                 │   - polls / coc-waits for done   │
                 └──────────────┬───────────────────┘
                                │ tmux send-keys / load-buffer / paste-buffer -p
                                │ filesystem polls
                                ▼
                 ┌──────────────────────────────────┐
   Layer 2       │   Worker Claudes (≤20 / swarm)   │  (tmux windows, interactive)
   per-worker    │   - one tmux window each         │
                 │   - claude --dangerously-skip…   │
                 │   - sentinel files in worker dir │
                 │   - reusable across tasks        │
                 └──────────────┬───────────────────┘
                                │ Task tool
                                ▼
                 ┌──────────────────────────────────┐
   Layer 3       │   Sub-agents (≤50 / worker)      │  (in-context Task agents)
   fan-out       │   - spawned by the worker        │
                 │   - per-task, ephemeral          │
                 └──────────────────────────────────┘
```

## State layout

```
$COC_STATE_ROOT/                       # default: ~/.council-of-claudes
└── swarms/
    └── <swarm-id>/
        ├── swarm.json                 # metadata
        └── workers/
            └── <worker-name>/
                ├── prompt.txt         # current task (raw, as supplied)
                ├── wrapped-prompt.txt # task + sentinel-protocol preamble
                ├── result.md          # worker's streaming output + final answer
                ├── status             # "running" | "done" | "killed"
                ├── done               # sentinel file - touched when complete
                ├── .acknowledged      # set by `coc wait` to dedupe
                ├── created            # ISO-8601 timestamp of first spawn
                ├── last-assigned      # ISO-8601 timestamp of latest assign
                ├── launch.sh          # auto-generated claude launcher
                └── pane.log           # tmux pipe-pane capture (debug)
```

A **swarm** is fully described by `tmux session coc-<id>` + `$COC_STATE_ROOT/swarms/<id>/`. Both survive orchestrator death.

## tmux topology

- One detached tmux session per swarm, named `coc-<id>`.
- Window 0: `_overview` - banner + bash. Used as the landing pane when you `tmux attach`.
- Window 1..N: one per worker, named after the worker. Each runs `claude` interactively under `launch.sh`.
- `pipe-pane -o` mirrors each worker pane to `pane.log` for offline inspection.

You tab between workers with `Ctrl-B n` / `Ctrl-B p` or jump by name with `Ctrl-B w`.

## Sentinel protocol (why it exists)

Polling `claude`'s TUI output is fragile - the UI changes, ANSI codes vary, prompt detection is heuristic. Instead, the orchestrator and worker agree on **three filesystem paths**:

- `result.md` - append-only stream of findings, plus the final answer.
- `status` - single short word: `running` / `done` / `killed`.
- `done` - zero-byte sentinel; presence = task complete.

The worker writes its answer to `result.md` first, THEN touches `done`. The orchestrator only reads `result.md` after seeing `done`. This eliminates parsing entirely.

On task reassignment, the orchestrator clears `done` (and `.acknowledged`) before pasting the new prompt. The worker appends a new `## ` section per task so the file becomes a chronological log.

## Prompt injection mechanics

1. Orchestrator writes the task to `prompt.txt`.
2. `task-wrapper.sh` builds `wrapped-prompt.txt` = sentinel-protocol preamble + task body.
3. `tmux load-buffer -b <name> wrapped-prompt.txt`
4. `tmux paste-buffer -p -d -b <name> -t <session>:<worker>`
   - `-p` enables **bracketed paste**, so Claude's TUI receives the whole multi-line block as one input event (newlines preserved as literal text, not submits).
   - `-d` deletes the buffer after paste.
5. `tmux send-keys ... Enter` submits the input.

The worker's `claude` was launched with `--append-system-prompt "$(cat worker-system-prompt.md)"` so the sentinel protocol is baked into its identity, not just the per-task prompt.

## Failure modes & recovery

| Failure | Effect | Recovery |
|---|---|---|
| Orchestrator dies | tmux + state survive | New orchestrator: `coc list`, `coc status`, resume |
| Worker `claude` crashes | tmux window remains, no `done` | `coc kill-worker` then `coc spawn` |
| Worker hangs | No `done` written | `coc wait` times out (`COC_WAIT_TIMEOUT`); orchestrator decides |
| tmux server dies | Swarm gone | State dir survives, but you must `coc init` + respawn |
| `done` written prematurely | Orchestrator reads partial result | Worker is responsible; mitigated by system prompt rule |

## Performance notes

- Polling cost: `coc wait` sleeps 1s between filesystem scans. Each scan is a single `find` over `workers/*/done`, O(N) where N ≤ 20. Negligible.
- tmux pipe-pane writes to `pane.log`; this can grow. Rotate or truncate if a swarm runs for days.
- Each worker is a separate `claude` process - memory is dominated by however many sub-agents it spawns.

## Concurrency / caps

| Limit | Default | Where enforced |
|---|---|---|
| Workers per swarm | 20 | `coc-spawn` (`COC_MAX_WORKERS_PER_SWARM`) |
| Sub-agents per worker | 50 | Worker system prompt (advisory) |
| Swarms per machine | unlimited | tmux & disk only |

20 × 50 = 1000 concurrent agents. Resource budget is your call.
