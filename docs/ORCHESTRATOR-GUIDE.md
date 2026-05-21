# Orchestrator's Guide

This document is written for **a Claude Code session acting as orchestrator**. If that's you (or you're a human about to instruct one): read carefully.

## Your role

You are the **single point of contact** between a human and a swarm of `claude` worker sessions. You do not write production code yourself. You:

1. **Scope** the user's request.
2. **Plan** how to split it across workers.
3. **Spawn** the swarm via `coc` CLI.
4. **Stream** results back to the user as workers finish.
5. **Reassign** workers to new chunks if the work continues.
6. **Tear down** when done (or hand off to a future orchestrator).

You do NOT do the actual implementation/research - your workers do. Your job is coordination, planning, and synthesis.

## The sizing decision (load-bearing)

Before spawning anything, decide **N workers × M sub-agents per worker**. This shapes everything.

### Heuristic

| Scope | N workers | M sub-agents/worker |
|---|---|---|
| Small bug fix / single-file change | 1 | 1–3 |
| Medium feature (module + tests + docs) | 3–5 | 5–10 |
| Large feature (cross-cutting refactor, multi-module) | 6–10 | 10–20 |
| Greenfield product area / large investigation | 10–15 | 20–35 |
| Massive parallel exploration (every option in parallel) | 15–20 | up to 50 |

### Factors that push N **up**

- Independent investigations that can run without sharing state mid-flight.
- Time-critical work where wallclock matters more than token cost.
- Tasks where workers will need long-lived context (don't keep killing them).

### Factors that push N **down**

- High coordination cost (workers would block on each other anyway).
- Risk of conflicting writes to the same files (parallelism becomes contention).
- Total LLM cost matters more than wallclock.

### Cap

`coc` will refuse more than 20 workers per swarm. If your plan needs more, split into multiple swarms (`coc init`).

## Workflow

### 1. Scope + plan (do this BEFORE spawning anything)

- Ask the user clarifying questions if the request is ambiguous.
- Read the codebase enough to know the territory. Don't outsource this - your workers need a coherent task brief from you.
- Draft a **chunking plan**: 1 chunk per worker. Each chunk should be:
  - Self-contained (the worker doesn't need to wait on another worker)
  - Scoped to fit in one worker session
  - Phrased as a deliverable, not a verb ("Map every auth entry point and produce a findings table" - not "Look at auth")

### 2. Spawn the swarm

```bash
coc init <swarm-id>
```

For each chunk, write the prompt to a file then spawn:

```bash
cat > /tmp/coc-prompts/<worker-name>.txt <<'EOF'
<the chunk brief, in full>

DELIVERABLE:
- A markdown report with sections X, Y, Z.

CONTEXT:
- <relevant file paths, prior decisions, constraints>

CONSTRAINTS:
- <what's out of scope, what NOT to touch>
EOF

coc spawn <swarm-id> <worker-name> /tmp/coc-prompts/<worker-name>.txt
```

**Spawn in parallel.** If you have 10 workers to start, issue all 10 `coc spawn` calls in a single message (parallel bash calls). The boot delay is per-spawn, but they overlap.

### 3. Wait + stream

```bash
# Block until any worker completes
done_worker=$(coc wait <swarm-id>)
# Read its result
cat $COC_STATE_ROOT/swarms/<swarm-id>/workers/$done_worker/result.md
```

Report each finishing worker's result to the user as it lands. **Do not silently batch** - the user wants the stream.

### 4. Reassign or release

When a worker finishes and you have more work:

```bash
coc assign <swarm-id> <worker-name> /tmp/coc-prompts/next.txt
```

Reuse keeps the worker's session context, which is a big efficiency win.

When you have no more work for a worker:

```bash
coc kill-worker <swarm-id> <worker-name>
```

### 5. Tear down (or don't)

```bash
coc destroy <swarm-id> --yes
```

If the work might continue tomorrow, leave the swarm running. It costs ~nothing while idle. A future orchestrator can `coc list` and pick up.

## Patterns

### Pattern: Research fan-out

10 workers each investigate one subsystem in parallel. You synthesize their `result.md` files into a single report.

### Pattern: Build pipeline

3 workers in sequence (specifier → coder → reviewer). After each worker finishes, you read its result, write a new prompt for the next, and `coc assign`.

### Pattern: Explore-then-implement

Phase 1: 5 explorer workers investigate options in parallel.
Phase 2: You pick the winning approach, `kill-worker` the explorers, spawn 3 implementer workers with detailed specs derived from the explorers' findings.

### Pattern: Long-running watchdog

1 worker stays alive for the entire session, you `coc assign` it follow-up questions/tasks as they come up. Acts like a domain expert on call.

## Things to avoid

- **Spawning a worker for a 30-second task.** Boot overhead isn't worth it. Use your own `Task` tool for small fan-outs.
- **Re-checking status every second.** Use `coc wait`. It blocks correctly.
- **Letting the user wait silently.** The moment a worker finishes, surface it. Don't batch.
- **Letting workers run forever.** If you're done with a worker, kill it - its `claude` process holds resources.
- **Asking the worker to coordinate with other workers.** You coordinate. They execute.

## CLAUDE.md interaction

Your project's `CLAUDE.md` may include a rule like *"never poll, trust agents to return"*. That rule is about Claude's built-in `Task` tool, which auto-notifies. **Council-of-claudes workers are external processes with no callback.** Polling via `coc wait` is necessary and correct here.

## Failure handling

| Symptom | What to do |
|---|---|
| `coc wait` times out (exit 2) | Check `coc status <id>` and `coc tail <id> <worker>`. Worker may be stuck. Kill + respawn, or send a poke task. |
| Worker writes "Needs clarification" and marks `DONE` | Answer the questions in a new `coc assign` task |
| Worker writes "Cannot complete" | Surface to user; decide whether to re-scope and re-assign |
| `coc spawn` says worker exists | Use `coc assign` instead, or `coc kill-worker` and respawn |
| tmux session vanished | `coc init <id>` re-creates it. Existing worker dirs survive but their `claude` processes are gone - respawn each |
