#!/usr/bin/env bash
# scripts/test-mods.sh — manage the Balatro Mods folder for integration test runs.
#
# The one-shot runner (scripts/run-integration-tests.sh) builds a clean Mods
# folder, runs the suite in one game boot, closes the game and restores the
# pre-run state by default. This script exposes the same machinery for manual
# use, UI sessions and recovery.
#
# Commands:
#   plan        Print what a setup would do (no writes; network reads only)
#   setup       Back up + clean + install the declared mod set; leave test state
#   teardown    Restore the pending backup exactly (Mods entries + config/)
#   clean       Wipe all managed entries (no restore; the backup is kept)
#   status      Show the claim, pending backup, journal, game and last run
#   prune       Keep only the newest snapshots (default 3, plus the pending one)
#   lock break  Clear stale claim / corrupt journal metadata (never Mods/backups)
#
# Options:
#   --mods SPEC[,SPEC...]  Content mods to install (repeatable).
#                          Default: all local repo mods; 'none' = infra only.
#                          Specs: local:<dir> | thunderstore:<ns>-<name>[@<ver>] |
#                                 github:<owner>/<repo>[@<ref>][::<subdir>] |
#                                 github-release:<owner>/<repo>@<tag>#<asset>
#   --dest DIR             Mods folder to operate on (default: lib/mod_folder)
#   --save-dir DIR         Balatro save dir (default: the parent of --dest)
#   --refresh              Re-resolve / re-download instead of using the cache
#   --offline              Resolve from the cache only (no network)
#   --force                Recover unreadable state / abandon a missing backup
#   --close-game           Gracefully close a running game before teardown/clean
#   --kill-game            Force-kill a running game before teardown/clean
#   -h, --help             Show this help
#
# With --dest the game-closed check is skipped and the basename guard relaxed,
# so scratch folders (e.g. /tmp/opencode/fake-mods) can be exercised safely.
# Set MODS_STATE_DIR to isolate scratch state in tests.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
export HARNESS_WORKTREE="${HARNESS_WORKTREE:-$REPO_ROOT}"

C_BLUE='\033[0;34m'; C_GREEN='\033[0;32m'; C_YELLOW='\033[0;33m'; C_RED='\033[0;31m'; C_NC='\033[0m'
log_info()    { echo -e "${C_BLUE}INFO: $1${C_NC}"; }
log_success() { echo -e "${C_GREEN}SUCCESS: $1${C_NC}"; }
log_warn()    { echo -e "${C_YELLOW}WARN: $1${C_NC}"; }
log_error()   { echo -e "${C_RED}ERROR: $1${C_NC}" >&2; }

# shellcheck source=lib/mods.sh
source "$SCRIPT_DIR/lib/mods.sh"
# shellcheck source=lib/harness-txn.sh
source "$SCRIPT_DIR/lib/harness-txn.sh"
# shellcheck source=lib/harness-lock.sh
source "$SCRIPT_DIR/lib/harness-lock.sh"

usage() {
    sed -n '2,/^set -euo/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' | sed '$d'
}

check_prerequisites() {
    local missing=0 tool
    for tool in rsync curl unzip jq python3 ps pgrep hostname; do
        if ! command -v "$tool" >/dev/null 2>&1; then
            log_error "Required tool '$tool' is not installed."
            missing=1
        fi
    done
    if [ "$missing" = 1 ]; then
        exit 1
    fi
}

balatro_wid() {
    command -v wmctrl >/dev/null 2>&1 || return 1
    wmctrl -lx 2>/dev/null | grep -i 'steam_app_2379780' | grep -v 'Lovely' | head -n1 | awk '{print $1}' || true
}

request_game_close() {
    local wid
    wid="$(balatro_wid || true)"
    if [ -z "$wid" ]; then
        log_error "Game window not found; close Balatro manually."
        return 1
    fi
    log_info "Requesting a graceful game close..."
    wmctrl -i -c "$wid" 2>/dev/null || true
    return 0
}

wait_for_game_exit() { # SECONDS
    local deadline=$(( $(date +%s) + ${1:-60} ))
    while harness_game_running; do
        [ "$(date +%s)" -ge "$deadline" ] && return 1
        sleep 1
    done
    return 0
}

kill_game() {
    local pids
    pids="$(pgrep -f 'Balatro\.exe' 2>/dev/null || true)"
    [ -n "$pids" ] || return 0
    log_warn "Sending SIGTERM to Balatro (pid(s): $pids)..."
    # shellcheck disable=SC2086
    kill -TERM $pids 2>/dev/null || true
    if wait_for_game_exit 15; then
        return 0
    fi
    pids="$(pgrep -f 'Balatro\.exe' 2>/dev/null || true)"
    [ -n "$pids" ] || return 0
    log_warn "SIGTERM did not stop Balatro; sending SIGKILL..."
    # shellcheck disable=SC2086
    kill -KILL $pids 2>/dev/null || true
    wait_for_game_exit 10
}

require_game_closed() {
    if [ "${SCRATCH:-0}" = 1 ]; then
        return 0
    fi
    if ! harness_game_running; then
        return 0
    fi
    if [ "$CLOSE_GAME" = 1 ]; then
        request_game_close || return "$HARNESS_EXIT_GAME"
        if wait_for_game_exit 60; then
            return 0
        fi
        log_error "Game did not exit after 60s; the restore has not started."
        return "$HARNESS_EXIT_GAME"
    fi
    if [ "$KILL_GAME" = 1 ]; then
        if kill_game && ! harness_game_running; then
            return 0
        fi
        if harness_game_running; then
            log_error "Game is still running after SIGKILL."
            return "$HARNESS_EXIT_GAME"
        fi
        return 0
    fi
    lock_require_game_closed
}

COMMAND=""
DEST=""
SAVE_DIR=""
declare -a SPECS=()
MODS_SET=0
MODS_REFRESH=0
MODS_OFFLINE=0
FORCE=0
CLOSE_GAME=0
KILL_GAME=0

while [ $# -gt 0 ]; do
    case "$1" in
        plan|setup|teardown|clean|status|prune)
            [ -z "$COMMAND" ] || { log_error "Only one command is allowed."; exit 2; }
            COMMAND="$1"; shift ;;
        lock)
            [ -z "$COMMAND" ] || { log_error "Only one command is allowed."; exit 2; }
            COMMAND="lock"
            shift
            if [ $# -gt 0 ]; then
                case "$1" in
                    break)  COMMAND="lock-break"; shift ;;
                    status) COMMAND="status"; shift ;;
                    *)      log_error "Unknown lock command: $1 (expected status or break)"; exit 2 ;;
                esac
            fi
            ;;
        --mods)
            IFS=',' read -r -a _split <<< "${2:?--mods requires a value}"
            SPECS+=("${_split[@]}")
            MODS_SET=1
            shift 2 ;;
        --dest)     DEST="${2:?--dest requires a value}"; shift 2 ;;
        --save-dir) SAVE_DIR="${2:?--save-dir requires a value}"; shift 2 ;;
        --refresh)  MODS_REFRESH=1; shift ;;
        --offline)  MODS_OFFLINE=1; shift ;;
        --force)    FORCE=1; shift ;;
        --close-game) CLOSE_GAME=1; shift ;;
        --kill-game)  KILL_GAME=1; shift ;;
        -h|--help)  usage; exit 0 ;;
        *)          log_error "Unknown argument: $1"; usage >&2; exit 2 ;;
    esac
done

if [ -z "$COMMAND" ]; then
    usage >&2
    exit 2
fi
if [ "$CLOSE_GAME" = 1 ] && [ "$KILL_GAME" = 1 ]; then
    log_error "--close-game and --kill-game are mutually exclusive."
    exit 2
fi

check_prerequisites

SCRATCH=0
if [ -n "$DEST" ]; then
    SCRATCH=1
    MODS_ALLOW_NONSTD_DEST=1
else
    DEST="$(mods_determine_destination)"
    if [ -z "$DEST" ]; then
        log_error "Could not determine the Balatro Mods folder (lib/mod_folder symlink missing?)."
        log_error "Use --dest to target a folder explicitly."
        exit 1
    fi
fi
if [ -z "$SAVE_DIR" ]; then
    SAVE_DIR="$(mods_save_dir "$DEST")"
fi
STATE_DIR="$(mods_state_dir "$DEST")"
if [ "$SCRATCH" = 0 ]; then
    harness_state_dir_guard "$DEST" || exit 1
fi
export MODS_ALLOW_NONSTD_DEST="${MODS_ALLOW_NONSTD_DEST:-0}"
export MODS_REFRESH MODS_OFFLINE

if [ "$MODS_SET" = 0 ]; then
    mapfile -t SPECS < <(mods_default_specs)
elif [ "${#SPECS[@]}" = 1 ] && [ "${SPECS[0]}" = "none" ]; then
    SPECS=()
fi

CLAIMED=0
test_mods_cleanup() {
    local rc=$?
    if [ "$CLAIMED" = 1 ] && [ "${MODS_SETUP_IN_PROGRESS:-0}" = 1 ] && ! harness_game_running; then
        mods_setup_rollback || true
    fi
    if [ "$CLAIMED" = 1 ]; then
        lock_claim_release "$STATE_DIR" "released (exit $rc)" || true
    fi
}

print_pending_summary() {
    local pending="$1"
    [ -n "$pending" ] || { echo "pending: none"; return 0; }
    echo "pending: $pending"
    if [ -d "$pending" ]; then
        echo "  owner:   $(mods_backup_manifest_get "$pending" owner_worktree || echo '?')"
        echo "  specs:   $(mods_backup_manifest_get "$pending" specs || echo '?')"
        echo "  entries: $(awk '/^entries:/{f=1;next} f&&NF{c++} END{print c+0}' "$pending/manifest.txt" 2>/dev/null || echo '?')"
    else
        echo "  state:   MISSING"
    fi
}

print_txn_summary() {
    if declare -F txn_read >/dev/null 2>&1 && txn_read "$STATE_DIR"; then
        echo "txn:      op=${TXN_OP:-?} phase=${TXN_PHASE:-?} backup=${TXN_BACKUP:-none}"
    else
        echo "txn:      none"
    fi
}

print_status() {
    echo "mods dir:   $DEST"
    echo "save dir:   $SAVE_DIR"
    echo "state dir:  $STATE_DIR"
    if harness_game_running; then
        echo "game:       running (pid $(harness_game_pid || echo '?'))"
    else
        echo "game:       not running"
    fi
    lock_claim_describe "$STATE_DIR" || true
    print_pending_summary "$(mods_pending_get "$DEST")"
    print_txn_summary
    if [ -f "$STATE_DIR/manual-session" ]; then
        echo "manual:"
        sed 's/^/  /' "$STATE_DIR/manual-session"
    fi
    if [ -f "$DEST/integration_runner/session.txt" ]; then
        echo "session:"
        grep -Ev '^evhash\.' "$DEST/integration_runner/session.txt" | sed 's/^/  /'
    fi
    if [ -f "$STATE_DIR/last-run" ]; then
        echo "last run:"
        sed 's/^/  /' "$STATE_DIR/last-run"
    fi
    if [ -f "$MODS_LEGACY_SNAPSHOT_DIR/pending" ]; then
        echo "legacy:    pending backup in $MODS_LEGACY_SNAPSHOT_DIR (next mutating command migrates it)"
    fi
    echo
    if [ "$(mods_pending_get "$DEST")" != "" ]; then
        if [ "$(mods_pending_get "$DEST")" != "" ] && mods_pending_valid "$DEST" "$(mods_pending_get "$DEST")"; then
            echo "recovery:  scripts/test-mods.sh teardown"
        else
            echo "recovery:  pending backup is invalid; inspect it before using --force"
        fi
    elif declare -F txn_exists >/dev/null 2>&1 && txn_exists "$STATE_DIR"; then
        echo "recovery:  run setup/teardown to complete journal recovery"
    elif [ -f "$STATE_DIR/manual-session" ]; then
        echo "recovery:  stale manual-session marker; close the game and run teardown"
    elif harness_game_running; then
        echo "recovery:  close the game, then run teardown if test state remains"
    else
        echo "state:     clean"
    fi
}

recover_txn() {
    if [ "$FORCE" = 1 ]; then
        txn_recover "$STATE_DIR" "$DEST" "$SAVE_DIR" --force
    else
        txn_recover "$STATE_DIR" "$DEST" "$SAVE_DIR"
    fi
}

case "$COMMAND" in
    plan)
        mods_plan "$DEST" "$SAVE_DIR" "${SPECS[@]}" || exit 1
        echo
        print_status
        ;;
    status)
        print_status
        ;;
    lock)
        # `lock` without `break` behaves as status.
        print_status
        ;;
    lock-break)
        if [ "$SCRATCH" = 0 ] && harness_game_running && [ "$FORCE" != 1 ]; then
            log_error "Balatro is running; refusing to clear harness metadata without --force."
            exit "$HARNESS_EXIT_GAME"
        fi
        if [ "$SCRATCH" = 0 ] && harness_game_running; then
            log_warn "Balatro is still running; only harness metadata will be cleared (--force)."
        fi
        if [ "$FORCE" = 1 ]; then
            lock_break "$STATE_DIR" --force || exit $?
        else
            lock_break "$STATE_DIR" || exit $?
        fi
        if declare -F txn_exists >/dev/null 2>&1 && txn_exists "$STATE_DIR"; then
            if ! txn_read "$STATE_DIR" || [ -z "${TXN_OP:-}" ] || [ -z "${TXN_PHASE:-}" ]; then
                if [ "$FORCE" = 1 ]; then
                    log_warn "Removing an unreadable/incomplete journal (--force)."
                    txn_clear "$STATE_DIR" || true
                else
                    log_error "A journal exists but is unreadable/incomplete; rerun with --force to discard it."
                    exit "$HARNESS_EXIT_RECOVERY"
                fi
            else
                log_warn "A valid journal remains (${TXN_OP}/${TXN_PHASE}); run setup/teardown to recover it."
            fi
        fi
        ;;
    *)
        # All remaining commands mutate the shared state and need the claim.
        set +e
        lock_claim_acquire "$DEST" "test-mods $COMMAND"
        rc=$?
        set -e
        if [ "$rc" != 0 ]; then
            exit "$rc"
        fi
        CLAIMED=1
        trap 'test_mods_cleanup' EXIT
        trap 'exit 130' INT TERM

        mods_migrate_legacy_state "$DEST" || exit 1

        case "$COMMAND" in
            setup)
                require_game_closed || exit $?
                if ! recover_txn; then
                    exit "$HARNESS_EXIT_RECOVERY"
                fi
                if ! mods_setup "$DEST" "$SAVE_DIR" "${SPECS[@]}"; then
                    log_error "Setup failed."
                    exit 1
                fi
                rm -f "$STATE_DIR/manual-session" 2>/dev/null || true
                mods_prune_snapshots "$DEST" || true
                log_success "Mods folder ready (backup $MODS_BACKUP_DIR)."
                if [ "${MODS_PENDING_REUSED:-0}" = 1 ]; then
                    log_info "Reused the pending backup."
                fi
                log_info "Mods is in test state. Run 'scripts/test-mods.sh teardown' to restore."
                ;;
            teardown)
                require_game_closed || exit $?
                if ! recover_txn; then
                    exit "$HARNESS_EXIT_RECOVERY"
                fi
                pending="$(mods_pending_get "$DEST")"
                if [ -z "$pending" ]; then
                    rm -f "$STATE_DIR/manual-session" 2>/dev/null || true
                    log_info "No pending backup remains (already restored or never created)."
                    exit 0
                fi
                if ! mods_pending_valid "$DEST" "$pending"; then
                    if [ "$FORCE" = 1 ]; then
                        log_warn "Pending backup is invalid; clearing the pointer (--force)."
                        mods_pending_clear "$DEST" || true
                        rm -f "$STATE_DIR/manual-session" 2>/dev/null || true
                        exit 0
                    fi
                    log_error "Pending backup is invalid: $pending"
                    log_error "Inspect it, or use --force only if the Mods folder is disposable."
                    exit "$HARNESS_EXIT_RECOVERY"
                fi
                if ! mods_restore "$DEST" "$SAVE_DIR" "$pending"; then
                    log_error "Restore failed; the backup and journal were kept at $pending"
                    exit 1
                fi
                rm -f "$STATE_DIR/manual-session" 2>/dev/null || true
                mods_prune_snapshots "$DEST" || true
                log_success "Pre-session state restored from $pending"
                ;;
            clean)
                require_game_closed || exit $?
                if declare -F txn_exists >/dev/null 2>&1 && txn_exists "$STATE_DIR"; then
                    log_error "An interrupted harness transaction exists; recover it with teardown/setup before clean."
                    exit "$HARNESS_EXIT_RECOVERY"
                fi
                mods_clean "$DEST" || exit 1
                rm -f "$STATE_DIR/manual-session" 2>/dev/null || true
                log_success "Managed entries removed (lovely/ preserved)."
                if [ -n "$(mods_pending_get "$DEST")" ]; then
                    log_warn "A pending backup still exists; 'teardown' can restore it."
                fi
                ;;
            prune)
                mods_prune_snapshots "$DEST" || exit 1
                log_success "Snapshots pruned (keeping newest $MODS_SNAPSHOTS_KEEP plus pending/journal)."
                ;;
            *)
                log_error "Unhandled command: $COMMAND"
                exit 2
                ;;
        esac
        ;;
esac
