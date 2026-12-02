#!/usr/bin/env bash
# scripts/lib/harness-lock.sh
#
# Transient claim for the one-shot integration harness.
#
# There is no persistent lease: a claim exists only while one harness command
# is executing. The Mods folder may be left in test state after a run, but that
# is represented by `pending`, not by ownership. Any worktree may reuse or
# restore that state when no claim is active.
#
# Claim publication is atomic: complete metadata is written to a temp file,
# fsynced, then hard-linked into place. A claim is therefore never observed
# half-written.

if ! declare -F log_info >/dev/null 2>&1; then
    log_info() { echo "INFO: $*"; }
fi
if ! declare -F log_warn >/dev/null 2>&1; then
    log_warn() { echo "WARN: $*" >&2; }
fi
if ! declare -F log_error >/dev/null 2>&1; then
    log_error() { echo "ERROR: $*" >&2; }
fi

HARNESS_EXIT_USAGE="${HARNESS_EXIT_USAGE:-2}"
HARNESS_EXIT_LOCKED="${HARNESS_EXIT_LOCKED:-3}"
HARNESS_EXIT_GAME="${HARNESS_EXIT_GAME:-4}"
HARNESS_EXIT_RECOVERY="${HARNESS_EXIT_RECOVERY:-5}"

lock_claim_path() { # STATE_DIR
    printf '%s/claim' "$1"
}

lock_heartbeat_path() { # STATE_DIR
    printf '%s/claim.heartbeat' "$1"
}

lock_claim_exists() { # STATE_DIR
    [ -e "$(lock_claim_path "$1")" ]
}

# lock_claim_read STATE_DIR
#   Populate CLAIM_* globals. Returns 1 when no claim exists.
lock_claim_read() { # STATE_DIR
    local state="$1" file line key value
    file="$(lock_claim_path "$state")"
    CLAIM_VERSION=""; CLAIM_PID=""; CLAIM_PID_START=""; CLAIM_HOST=""
    CLAIM_WORKTREE=""; CLAIM_COMMAND=""; CLAIM_RUN_ID=""; CLAIM_STARTED_AT=""
    CLAIM_HEARTBEAT=""
    [ -f "$file" ] || return 1
    while IFS= read -r line || [ -n "$line" ]; do
        [ -n "$line" ] || continue
        key="${line%%=*}"
        value="${line#*=}"
        case "$key" in
            version) CLAIM_VERSION="$value" ;;
            pid) CLAIM_PID="$value" ;;
            pid_start) CLAIM_PID_START="$value" ;;
            host) CLAIM_HOST="$value" ;;
            worktree) CLAIM_WORKTREE="$value" ;;
            command) CLAIM_COMMAND="$value" ;;
            run_id) CLAIM_RUN_ID="$value" ;;
            started_at) CLAIM_STARTED_AT="$value" ;;
            heartbeat) CLAIM_HEARTBEAT="$value" ;;
        esac
    done < "$file"
    return 0
}

lock_claim_live() { # STATE_DIR
    local state="$1"
    lock_claim_read "$state" || return 1
    [ -n "$CLAIM_PID" ] || return 1
    if [ -n "${CLAIM_HOST:-}" ] && [ "$CLAIM_HOST" != "$(harness_host)" ]; then
        # Cannot inspect a foreign host's PID table; fail closed.
        return 0
    fi
    harness_pid_alive "$CLAIM_PID" "${CLAIM_PID_START:-}"
}

lock_claim_describe() { # STATE_DIR
    local state="$1"
    if ! lock_claim_read "$state"; then
        echo "claim: none"
        return 0
    fi
    local live="dead" hb=""
    if lock_claim_live "$state"; then live="live"; fi
    if [ -f "$(lock_heartbeat_path "$state")" ]; then
        hb="$(head -n1 "$(lock_heartbeat_path "$state")" 2>/dev/null || true)"
    fi
    echo "claim: $live pid=${CLAIM_PID:-?} worktree=${CLAIM_WORKTREE:-?} command=${CLAIM_COMMAND:-?}"
    echo "  host=${CLAIM_HOST:-?} started=${CLAIM_STARTED_AT:-?}${hb:+ heartbeat=$hb}"
    echo "  run_id=${CLAIM_RUN_ID:-?}"
}

# lock_claim_acquire MODS_DIR COMMAND
#   Acquire the transient claim. Refuses a live claim; automatically reclaims a
#   dead claim. Sets HARNESS_CLAIM_HELD=1 / MODS_LOCK_HELD=1 and HARNESS_RUN_ID.
lock_claim_acquire() { # MODS_DIR COMMAND
    local mods_dir="$1" command="$2" state claim tmp pid_start worktree run_id
    state="$(harness_state_dir "$mods_dir")"
    harness_state_init "$mods_dir" || return 1
    harness_state_version_check "$state" || return 1
    claim="$(lock_claim_path "$state")"

    if [ "${HARNESS_CLAIM_HELD:-0}" = "1" ]; then
        log_warn "This process already holds the harness claim."
        return 0
    fi

    mkdir -p "$state/tmp" || return 1
    pid_start="$(harness_pid_start "$$" || true)"
    worktree="$(harness_current_worktree)"
    run_id="${HARNESS_RUN_ID:-$(harness_run_id)}"
    HARNESS_RUN_ID="$run_id"

    local attempt=0
    while [ "$attempt" -lt 3 ]; do
        attempt=$((attempt + 1))
        tmp="$(mktemp "$state/tmp/claim.$$.XXXXXX")" || return 1
        {
            printf 'version=1\n'
            printf 'pid=%s\n' "$$"
            printf 'pid_start=%s\n' "$pid_start"
            printf 'host=%s\n' "$(harness_host)"
            printf 'worktree=%s\n' "$worktree"
            printf 'command=%s\n' "$command"
            printf 'run_id=%s\n' "$run_id"
            printf 'started_at=%s\n' "$(harness_now)"
            printf 'heartbeat=%s\n' "$(harness_now)"
        } > "$tmp" || { rm -f "$tmp"; return 1; }
        if ! harness_fsync_file "$tmp"; then
            rm -f "$tmp"
            return 1
        fi

        if ln "$tmp" "$claim" 2>/dev/null; then
            rm -f "$tmp"
            harness_fsync_dir "$state" || true
            HARNESS_CLAIM_HELD=1
            MODS_LOCK_HELD=1
            harness_history_append "$state" "claim acquired pid=$$ command=$command run_id=$run_id" || true
            return 0
        fi
        rm -f "$tmp"

        # Someone holds the claim, or a stale claim survives.
        if ! lock_claim_read "$state"; then
            # Disappeared between ln and read; retry.
            continue
        fi
        if lock_claim_live "$state"; then
            log_error "Another harness command is running."
            lock_claim_describe "$state" >&2
            log_error "Wait for it to finish, or inspect with scripts/test-mods.sh status."
            return "$HARNESS_EXIT_LOCKED"
        fi

        # Dead/malformed claim: move it aside atomically and retry.
        local stale="$state/tmp/claim.stale.$$.$attempt"
        if mv "$claim" "$stale" 2>/dev/null; then
            rm -rf "$stale" || true
            harness_fsync_dir "$state" || true
            harness_history_append "$state" "claim reclaimed stale pid=${CLAIM_PID:-?} command=${CLAIM_COMMAND:-?}" || true
            log_warn "Reclaimed a stale harness claim (pid ${CLAIM_PID:-?}, command ${CLAIM_COMMAND:-?})."
            continue
        fi
        # Lost the race to another reclaimer; retry and see the new claim.
    done

    log_error "Could not acquire the harness claim at $claim."
    return "$HARNESS_EXIT_LOCKED"
}

lock_claim_owns() { # STATE_DIR
    local state="$1"
    lock_claim_read "$state" || return 1
    [ "$CLAIM_PID" = "$$" ] || return 1
    [ "${CLAIM_RUN_ID:-}" = "${HARNESS_RUN_ID:-}" ] || return 1
    return 0
}

lock_claim_touch() { # STATE_DIR
    local state="$1" hb
    if ! lock_claim_owns "$state"; then
        return 1
    fi
    hb="$(lock_heartbeat_path "$state")"
    printf '%s\n' "$(harness_now)" | harness_atomic_write "$hb" || return 1
    return 0
}

lock_claim_release() { # STATE_DIR [REASON]
    local state="$1" reason="${2:-released}"
    if [ "${HARNESS_CLAIM_HELD:-0}" != "1" ]; then
        return 0
    fi
    if ! lock_claim_owns "$state"; then
        log_warn "The harness claim no longer belongs to this process; leaving it in place."
        HARNESS_CLAIM_HELD=0
        MODS_LOCK_HELD=0
        return 0
    fi
    rm -rf "$(lock_claim_path "$state")" || true
    rm -f "$(lock_heartbeat_path "$state")" || true
    harness_fsync_dir "$state" || true
    harness_history_append "$state" "claim $reason pid=$$ run_id=${HARNESS_RUN_ID:-?}" || true
    HARNESS_CLAIM_HELD=0
    MODS_LOCK_HELD=0
    return 0
}

# lock_break STATE_DIR [--force]
#   Clear claim metadata without touching Mods, config, pending or backups.
lock_break() { # STATE_DIR [--force]
    local state="$1" force=0 claim
    shift || true
    while [ $# -gt 0 ]; do
        case "$1" in
            --force) force=1; shift ;;
            *) shift ;;
        esac
    done
    claim="$(lock_claim_path "$state")"
    if [ ! -e "$claim" ]; then
        log_info "No harness claim to break."
        return 0
    fi
    if lock_claim_live "$state" && [ "$force" != 1 ]; then
        log_error "Refusing to break a live harness claim without --force."
        lock_claim_describe "$state" >&2
        return "$HARNESS_EXIT_LOCKED"
    fi
    if lock_claim_live "$state"; then
        log_warn "Breaking a LIVE harness claim (--force). The owning process may still write."
        lock_claim_describe "$state" >&2
    fi
    rm -rf "$claim" || return 1
    rm -f "$(lock_heartbeat_path "$state")" || true
    harness_fsync_dir "$state" || true
    harness_history_append "$state" "claim broken force=$force pid=${CLAIM_PID:-?} command=${CLAIM_COMMAND:-?}" || true
    log_success "Harness claim cleared (Mods folder, pending backup and journal were not touched)."
    return 0
}

# lock_require_game_closed [--close-game|--kill-game]
#   Returns HARNESS_EXIT_GAME when the game is running. The optional flags are
#   honored by the caller's own close helper; this function only diagnoses.
lock_require_game_closed() { # [MODE]
    if ! harness_game_running; then
        return 0
    fi
    local pid
    pid="$(harness_game_pid || true)"
    log_error "Balatro is running${pid:+ (pid $pid)}; the harness cannot safely touch the Mods folder."
    log_error "Close the game, or run: scripts/test-mods.sh teardown --close-game"
    log_error "For an unresponsive game: scripts/test-mods.sh teardown --kill-game"
    return "$HARNESS_EXIT_GAME"
}
