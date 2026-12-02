#!/usr/bin/env bash
# scripts/lib/harness-state.sh
#
# Shared filesystem/state helpers for the one-shot integration harness.
#
# This file is sourced by scripts/lib/mods.sh and by the harness entry points.
# It deliberately has no dependency on the mods library.
#
# Responsibilities:
#   - resolved state directory (<save_dir>/.integration-harness)
#   - atomic, power-loss-safe writes (fsync file + rename + fsync dir)
#   - filesystem sync helpers (syncfs where available, plain sync fallback)
#   - PID liveness with process-start disambiguation
#   - game-process detection (with a test override)
#   - state schema version checks and the audit log

if ! declare -F log_info >/dev/null 2>&1; then
    log_info() { echo "INFO: $*"; }
fi
if ! declare -F log_warn >/dev/null 2>&1; then
    log_warn() { echo "WARN: $*" >&2; }
fi
if ! declare -F log_error >/dev/null 2>&1; then
    log_error() { echo "ERROR: $*" >&2; }
fi
if ! declare -F log_success >/dev/null 2>&1; then
    log_success() { echo "SUCCESS: $*"; }
fi

HARNESS_STATE_VERSION="${HARNESS_STATE_VERSION:-1}"
HARNESS_HISTORY_MAX_LINES="${HARNESS_HISTORY_MAX_LINES:-500}"

# --- paths -------------------------------------------------------------------

# harness_state_dir MODS_DIR
#   Echo the shared state directory for a Mods folder. The default is a sibling
#   of the resolved Mods directory, so every worktree resolves the same path.
#   MODS_STATE_DIR is an explicit override used by tests and scratch runs.
harness_state_dir() { # MODS_DIR
    local mods_dir="$1" save_dir
    if [ -n "${MODS_STATE_DIR:-}" ]; then
        printf '%s' "$MODS_STATE_DIR"
        return 0
    fi
    save_dir="$(dirname "$(readlink -f "$mods_dir")")"
    printf '%s/.integration-harness' "$save_dir"
}

harness_state_init() { # MODS_DIR
    local mods_dir="$1" state
    state="$(harness_state_dir "$mods_dir")"
    mkdir -p "$state/snapshots" "$state/tmp" || return 1
    chmod 700 "$state" "$state/snapshots" "$state/tmp" 2>/dev/null || true
    if [ ! -f "$state/version" ]; then
        printf '%s\n' "$HARNESS_STATE_VERSION" | harness_atomic_write "$state/version" || return 1
    fi
    harness_state_version_check "$state" || return 1
    return 0
}

harness_state_version_check() { # STATE_DIR
    local state="$1" version=""
    if [ -f "$state/version" ]; then
        version="$(head -n1 "$state/version" 2>/dev/null || true)"
    fi
    if [ -z "$version" ]; then
        return 0
    fi
    case "$version" in
        ''|*[!0-9]*)
            log_error "Invalid harness state version in $state/version: '$version'"
            return 1
            ;;
    esac
    if [ "$version" -gt "$HARNESS_STATE_VERSION" ]; then
        log_error "Harness state at $state uses schema v$version; this script supports v$HARNESS_STATE_VERSION."
        log_error "Update the worktree's harness before touching this state."
        return 1
    fi
    return 0
}

# harness_state_dir_guard MODS_DIR
#   MODS_STATE_DIR exists for tests and scratch folders. Refuse to use it for a
#   real Mods folder unless explicitly allowed, so nobody bypasses the shared
#   claim by pointing the state somewhere else.
harness_state_dir_guard() { # MODS_DIR
    [ -n "${MODS_STATE_DIR:-}" ] || return 0
    [ "${MODS_ALLOW_ISOLATED_STATE:-0}" = "1" ] && return 0
    local mods_dir="$1" default resolved
    default="$(dirname "$(readlink -f "$mods_dir")")/.integration-harness"
    resolved="$(readlink -f "$MODS_STATE_DIR" 2>/dev/null || printf '%s' "$MODS_STATE_DIR")"
    default="$(readlink -f "$default" 2>/dev/null || printf '%s' "$default")"
    if [ "$resolved" != "$default" ]; then
        log_error "MODS_STATE_DIR is a test/scratch override and does not match the shared state dir:"
        log_error "  override: $resolved"
        log_error "  expected: $default"
        log_error "Unset MODS_STATE_DIR, or set MODS_ALLOW_ISOLATED_STATE=1 for an intentional isolated run."
        return 1
    fi
    return 0
}

# --- atomic writes / durability ---------------------------------------------

# harness_fsync_file FILE
#   fsync a regular file. Directory/file descriptors that cannot be fsynced
#   (e.g. some pseudo filesystems) are treated as already durable.
harness_fsync_file() { # FILE
    local file="$1"
    [ -e "$file" ] || return 0
    python3 - "$file" <<'PY'
import errno, os, sys
path = sys.argv[1]
fd = os.open(path, os.O_RDONLY)
try:
    try:
        os.fsync(fd)
    except OSError as exc:
        if exc.errno in (errno.EINVAL, errno.ENOTSUP, errno.EBADF):
            sys.exit(0)
        raise
finally:
    os.close(fd)
PY
}

# harness_fsync_dir DIR
harness_fsync_dir() { # DIR
    local dir="$1"
    [ -d "$dir" ] || return 0
    harness_fsync_file "$dir"
}

# harness_sync PATH
#   Flush the filesystem containing PATH. `sync -f` (syncfs) is used when
#   available; plain `sync` is the portable fallback.
harness_sync() { # PATH
    local path="$1"
    [ -n "$path" ] || return 0
    if sync -f "$path" 2>/dev/null; then
        return 0
    fi
    sync
}

# harness_atomic_write FILE
#   Read content from stdin and publish it atomically: temp file in the same
#   directory, fsync the file, rename over the target, fsync the directory.
harness_atomic_write() { # FILE
    local file="$1" dir tmp
    dir="$(dirname "$file")"
    mkdir -p "$dir" || return 1
    tmp="$(mktemp "$dir/.tmp.XXXXXX")" || return 1
    if ! cat > "$tmp"; then
        rm -f "$tmp"
        return 1
    fi
    if ! harness_fsync_file "$tmp"; then
        rm -f "$tmp"
        return 1
    fi
    if ! mv -f "$tmp" "$file"; then
        rm -f "$tmp"
        return 1
    fi
    if ! harness_fsync_dir "$dir"; then
        return 1
    fi
    return 0
}

# --- identity / liveness -----------------------------------------------------

harness_host() {
    hostname -s 2>/dev/null || uname -n
}

harness_current_worktree() {
    if [ -n "${HARNESS_WORKTREE:-}" ]; then
        readlink -f "$HARNESS_WORKTREE"
        return 0
    fi
    local root
    root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
    readlink -f "$root"
}

harness_run_id() {
    printf 'run-%s-%s-%s' "$(date +%s)" "$$" "${RANDOM:-0}"
}

harness_now() {
    date -Iseconds
}

# harness_pid_start PID
#   Echo the process start time (stable across PID reuse), or nothing.
harness_pid_start() { # PID
    local pid="$1"
    [ -n "$pid" ] || return 1
    LC_ALL=C ps -o lstart= -p "$pid" 2>/dev/null | sed 's/^[[:space:]]*//;s/[[:space:]]*$//'
}

# harness_pid_alive PID [START]
#   True when PID exists and, when START is given, its start time matches.
harness_pid_alive() { # PID [START]
    local pid="$1" start="${2:-}" current
    [ -n "$pid" ] || return 1
    kill -0 "$pid" 2>/dev/null || return 1
    if [ -n "$start" ]; then
        current="$(harness_pid_start "$pid" || true)"
        [ -n "$current" ] || return 1
        [ "$current" = "$start" ] || return 1
    fi
    return 0
}

# --- game process ------------------------------------------------------------

# MODS_TEST_GAME_RUNNING=0|1 is a test/scratch override.
harness_game_running() {
    if [ -n "${MODS_TEST_GAME_RUNNING_FILE:-}" ]; then
        [ -f "$MODS_TEST_GAME_RUNNING_FILE" ]
        return
    fi
    case "${MODS_TEST_GAME_RUNNING:-}" in
        0) return 1 ;;
        1) return 0 ;;
    esac
    pgrep -f 'Balatro\.exe' >/dev/null 2>&1
}

harness_game_pid() {
    if [ -n "${MODS_TEST_GAME_RUNNING_FILE:-}" ]; then
        [ -f "$MODS_TEST_GAME_RUNNING_FILE" ] || return 1
        printf '%s' "${MODS_TEST_GAME_PID:-4242}"
        return 0
    fi
    case "${MODS_TEST_GAME_RUNNING:-}" in
        0) return 1 ;;
        1) printf '%s' "${MODS_TEST_GAME_PID:-4242}"; return 0 ;;
    esac
    pgrep -f 'Balatro\.exe' 2>/dev/null | head -n1
}

# --- history -----------------------------------------------------------------

harness_history_append() { # STATE_DIR MESSAGE
    local state="$1" message="$2" file
    [ -n "$state" ] || return 0
    mkdir -p "$state" || return 1
    file="$state/history.log"
    printf '%s\t%s\t%s\t%s\n' "$(harness_now)" "$(harness_host)" "$(harness_current_worktree 2>/dev/null || true)" "$message" >> "$file" || return 1
    harness_history_rotate "$state"
}

harness_history_rotate() { # STATE_DIR
    local state="$1" file lines
    file="$state/history.log"
    [ -f "$file" ] || return 0
    lines="$(wc -l < "$file" 2>/dev/null || echo 0)"
    if [ "${lines:-0}" -gt "$HARNESS_HISTORY_MAX_LINES" ]; then
        tail -n "$HARNESS_HISTORY_MAX_LINES" "$file" > "$file.tmp" && mv -f "$file.tmp" "$file"
    fi
    return 0
}
