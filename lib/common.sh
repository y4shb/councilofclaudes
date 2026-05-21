# council-of-claudes — shared shell helpers
# Sourced by every bin/coc-* script.

# Restrict newly-created files/dirs to the current user. Prompts and results
# may contain proprietary spec text or secrets; do not leak to other users.
umask 077

COC_STATE_ROOT="${COC_STATE_ROOT:-$HOME/.council-of-claudes}"
COC_MODEL="${COC_MODEL:-claude-opus-4-7[1m]}"
COC_MAX_WORKERS_PER_SWARM="${COC_MAX_WORKERS_PER_SWARM:-20}"
COC_BOOT_DELAY="${COC_BOOT_DELAY:-3}"
COC_BOOT_MAX_WAIT="${COC_BOOT_MAX_WAIT:-30}"
COC_WAIT_TIMEOUT="${COC_WAIT_TIMEOUT:-1800}"

# Repo root (one level up from bin/)
COC_REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# Safe printf-based echo (avoids -n/-e interpretation in some shells).
say() { printf '%s\n' "$1"; }

swarm_dir()    { printf '%s\n' "$COC_STATE_ROOT/swarms/$1"; }
worker_dir()   { printf '%s\n' "$COC_STATE_ROOT/swarms/$1/workers/$2"; }
tmux_session() { printf '%s\n' "coc-$1"; }

ensure_swarm_exists() {
  local id="$1"
  if ! tmux has-session -t "$(tmux_session "$id")" 2>/dev/null; then
    printf 'error: swarm %q has no tmux session (try '\''coc init %s'\'')\n' "$id" "$id" >&2
    return 1
  fi
  if [[ ! -d "$(swarm_dir "$id")" ]]; then
    printf 'error: swarm %q has no state dir\n' "$id" >&2
    return 1
  fi
}

# Count workers, excluding ones explicitly marked as killed.
count_workers() {
  local id="$1"
  local dir
  dir="$(swarm_dir "$id")/workers"
  [[ -d "$dir" ]] || { printf '%d\n' 0; return; }
  local n=0
  local w
  for w in "$dir"/*/; do
    [[ -d "$w" ]] || continue
    if [[ -f "$w/status" && "$(cat "$w/status")" == "killed" ]]; then
      continue
    fi
    n=$((n + 1))
  done
  printf '%d\n' "$n"
}

# True if the tmux window for a worker is alive.
tmux_window_alive() {
  local session="$1" name="$2"
  tmux list-windows -t "$session" -F '#W' 2>/dev/null | grep -Fxq "$name"
}

# slugify a name: lowercase, alnum + dash only, trim leading/trailing dashes.
# Defensively also blocks ".." propagation (everything non-alnum collapses).
slug() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-' | sed -e 's/^-*//' -e 's/-*$//'
}

# require an external tool
require_cmd() {
  local cmd="$1"
  command -v "$cmd" >/dev/null 2>&1 || {
    printf 'error: required command %q not found on PATH\n' "$cmd" >&2
    return 1
  }
}

require_core_tools() {
  require_cmd tmux
  require_cmd jq
  require_cmd flock
}

# Acquire an exclusive flock on $1, then run the rest of the args.
# Lock file is created if missing. Holds the lock for the duration of the call.
with_lock() {
  local lockfile="$1"
  shift
  mkdir -p -- "$(dirname "$lockfile")"
  # Open FD 9 for the lock; flock will block until exclusive.
  (
    exec 9>"$lockfile"
    flock 9
    "$@"
  )
}

# Atomic "test-and-create" using mkdir (which is atomic on POSIX FS).
# Returns 0 if the dir was created by this call, 1 if it already existed.
atomic_mkdir() {
  mkdir -- "$1" 2>/dev/null
}
