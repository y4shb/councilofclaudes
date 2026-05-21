<div align="center">

# 🜂 Council of Claudes

**Hierarchical Claude Code orchestration over tmux.**
One orchestrator → up to 20 visible worker sessions → up to 50 sub-agents each.

[![bash](https://img.shields.io/badge/built_with-bash-1f425f.svg?style=flat-square&logo=gnu-bash&logoColor=white)](#requirements)
[![tmux](https://img.shields.io/badge/runtime-tmux-1bb91f.svg?style=flat-square&logo=tmux&logoColor=white)](#requirements)
[![claude code](https://img.shields.io/badge/agent-Claude_Code-cc785c.svg?style=flat-square)](https://docs.claude.com/en/docs/claude-code)
[![status: experimental](https://img.shields.io/badge/status-experimental-orange.svg?style=flat-square)](#stability)
[![license: MIT](https://img.shields.io/badge/license-MIT-blue.svg?style=flat-square)](LICENSE)

</div>

---

## What this is

You talk to **one** Claude Code session — the **orchestrator**.

It plans the work, decides how many parallel investigations make sense, then spins up a **swarm** of `claude` sessions in their own tmux windows. Each worker is fully interactive Claude Code with `--dangerously-skip-permissions`, and is free to spawn its own `Task`-tool sub-agents.

You watch the whole council live by `tmux attach`-ing and tabbing through windows.

```
       you  ⇄  orchestrator  (single Claude Code session)
                    │
       ┌────────────┼────────────┬───────────── … up to 20
       ▼            ▼            ▼
   worker-1     worker-2     worker-N         (each: claude --dangerously-skip-permissions)
       │            │            │
   ┌─┴─┐        ┌─┴─┐        ┌─┴─┐
   Task        Task         Task              (each worker: up to 50 sub-agents)
   agents      agents       agents
```

## Why

Claude's `Task` tool is great for in-context delegation, but it shares one context window and one event loop. The Council pattern gives you:

- **Real parallelism** — N independent Claude processes, each with its own context.
- **Visible execution** — every worker is a tmux window you can tab through and watch.
- **Persistence** — kill the orchestrator, the swarm survives. Reattach later.
- **Resumable workers** — assign new tasks to existing workers; they keep their session context.
- **Hierarchical scale** — orchestrator (1) × workers (≤20) × sub-agents (≤50) = ~1000 concurrent agents.

## Requirements

- `tmux` ≥ 3.0
- `jq`
- `claude` CLI on `PATH` (Claude Code)
- `bash` ≥ 4

## Install

```bash
git clone <this-repo> ~/m1/councilofclaudes   # or however you got here
~/m1/councilofclaudes/install.sh               # symlinks bin/coc into ~/.local/bin
```

Then make sure `~/.local/bin` is on your `PATH`.

## Quick start

```bash
# 1. Start a swarm
coc init my-project

# 2. (Inside your orchestrator Claude session) write a task prompt to a file
cat > /tmp/task-1.txt <<'EOF'
Investigate how authentication is implemented in this codebase.
Map every entry point, every middleware, every secret store reference.
Return a structured findings doc.
EOF

# 3. Spawn a worker to handle it
coc spawn my-project auth-investigator /tmp/task-1.txt

# 4. Watch the work live (in another terminal)
coc attach my-project   # tab through with Ctrl-B n / Ctrl-B p

# 5. Block until something finishes
coc wait my-project
# → prints the worker name that just completed

# 6. Read the result
coc tail my-project auth-investigator
```

Full orchestrator workflow → see [`docs/ORCHESTRATOR-GUIDE.md`](docs/ORCHESTRATOR-GUIDE.md).

## CLI

| Command | Description |
|---|---|
| `coc init <id>` | Create a new swarm (tmux session + state dir) |
| `coc spawn <id> <name> <prompt-file>` | Spawn a new worker in the swarm |
| `coc assign <id> <name> <prompt-file>` | Send a new task to an existing (idle) worker |
| `coc wait <id> [worker]` | Block until any (or named) worker completes |
| `coc status [id]` | JSON dump of one swarm or all swarms |
| `coc list` | List all known swarms |
| `coc tail <id> <name>` | `tail -f` a worker's `result.md` |
| `coc attach <id>` | `tmux attach` into the swarm session |
| `coc kill-worker <id> <name>` | Kill a worker's tmux window + claude process |
| `coc destroy <id>` | Tear down the entire swarm |

## How it works (1-paragraph)

A swarm = one detached tmux session (`coc-<id>`) + a state dir (`~/.council-of-claudes/swarms/<id>/`). Each worker = one tmux window running `claude --dangerously-skip-permissions --append-system-prompt <worker-prompt>` plus a per-worker subdir holding `prompt.txt`, `result.md`, `status`, and a `done` sentinel file. The orchestrator pastes tasks into worker windows via `tmux load-buffer` + `paste-buffer -p` (bracketed paste — preserves multi-line), then polls or `coc wait`s on the `done` sentinel. Workers stream output into `result.md` and `touch done` when finished. Killing the orchestrator leaves tmux + state intact; a new orchestrator just re-reads the state dir to resume.

Full architecture → [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md).

## Configuration

Environment variables:

| Var | Default | Meaning |
|---|---|---|
| `COC_STATE_ROOT` | `~/.council-of-claudes` | Where swarm state lives |
| `COC_MODEL` | `claude-opus-4-7[1m]` | Model passed to each worker `claude` |
| `COC_MAX_WORKERS_PER_SWARM` | `20` | Hard cap per swarm |
| `COC_BOOT_DELAY` | `3` | Seconds to wait after launching `claude` before pasting first prompt |
| `COC_WAIT_TIMEOUT` | `1800` | `coc wait` timeout (seconds) |

## Stability

Experimental. The sentinel-file protocol is intentionally dumb so it doesn't depend on parsing Claude's TUI. tmux is the durability story; if tmux dies, the swarm dies.

## License

MIT — see [LICENSE](LICENSE).
