#!/usr/bin/env bash
#
# Runs BalatroIntegration test suites inside a real Balatro session.
#
# One-shot mode:
#   Every run builds a clean Mods folder, launches Balatro once, runs the
#   requested patterns in that boot, closes the game, and restores the pre-run
#   Mods entries + save config by default. There is no --keep-open/--attach:
#   the game is always closed at the end. Use --no-teardown to leave test state
#   for inspection, and scripts/launch-balatro.sh for visual UI sessions.
#
# Modes:
#   main (default)     Installs all local repo mods.
#   --pb               Adds the pinned test-only Paperback library and, unless
#                      patterns are given, runs the reduced PB scope.
#   --sf               Adds the pinned test-only Sticky Fingers GitHub mod and,
#                      unless patterns are given, runs the reduced SF scope.
#   --jd               Adds the pinned Joker Display mod and, unless patterns
#                      are given, runs the reduced JD scope.
#
# Usage:
#   scripts/run-integration-tests.sh [options] [pattern]
#
# Arguments:
#   pattern            Test-name substring (default: riosodu). Multiple
#                      positional patterns may be given.
#
# Options:
#   --mods SPEC[,SPEC] Content mods for the run (repeatable). Replaces the
#                      default set (all local repo mods); 'none' = infra only.
#                      Specs: local:<dir> | thunderstore:<ns>-<name>[@<ver>] |
#                             github:<owner>/<repo>[@<ref>][::<subdir>] |
#                             github-release:<owner>/<repo>@<tag>#<asset>
#   --patterns LIST    Comma-separated test-name substrings, run sequentially
#                      in one game boot.
#   --pattern P        Single test-name substring (repeatable).
#   --suite-file FILE  Read patterns from FILE (one per line; # comments).
#   --pb               Adds thunderstore:PaperbackedProjects-Paperback@<pin>
#                      (PAPERBACK_VERSION, default 0.9.1) and switches the
#                      default pattern to riosodu/pb.
#   --sf               Adds github:eramdam/sticky-fingers@<pin>
#                      (STICKY_FINGERS_VERSION, default 1.4.0) and switches the
#                      default pattern to riosodu/sf.
#   --jd               Adds thunderstore:nh6574-JokerDisplay@<pin>
#                      (JOKERDISPLAY_VERSION, default 2.0.9) and switches the
#                      default pattern to riosodu/jd.
#   --refresh-mods     Re-resolve / re-download instead of using the cache.
#   --offline          Resolve from the cache only (no network).
#   --dry-run          Print the setup plan and lock state (no writes/launch).
#   --no-teardown      Leave the Mods folder in test state after the run.
#   --teardown         Restore the pre-run state (default; explicit no-op).
#   --timeout SECS     Max total seconds to wait for all results (default: 900).
#   --force            Recover abandoned/broken state (missing backup, corrupt
#                      journal). Never kills a running game or breaks a live claim.
#   --close-on-finish  Deprecated no-op; the game always closes.
#   --keep-visible     Deprecated no-op; the game is visible during the run.
#   -h, --help         Show this help.
#
# Removed: --keep-open and --attach. Use --patterns for one-boot iteration, or
# scripts/launch-balatro.sh for a visual UI session.
#
# Exit codes:
#   0 all requested patterns passed and teardown succeeded
#   1 test/setup/teardown failure or timeout
#   2 invalid usage
#   3 another harness command holds the claim
#   4 Balatro is running (manual/leftover/unmanaged)
#   5 recovery required / corrupt journal / missing backup
#
# Notes:
#   - --no-sync skips setup/backup and therefore cannot teardown; it is an
#     advanced manual mode.
#   - Backups and journals live in <save_dir>/.integration-harness/.
#   - See scripts/test-mods.sh (plan|setup|teardown|clean|status|prune|lock).

set -euo pipefail

# --- Configuration & Helpers ---
C_BLUE='\033[0;34m'; C_GREEN='\033[0;32m'; C_YELLOW='\033[0;33m'; C_RED='\033[0;31m'; C_NC='\033[0m'
log_info()    { echo -e "${C_BLUE}INFO: $1${C_NC}"; }
log_success() { echo -e "${C_GREEN}SUCCESS: $1${C_NC}"; }
log_warn()    { echo -e "${C_YELLOW}WARN: $1${C_NC}"; }
log_error()   { echo -e "${C_RED}ERROR: $1${C_NC}" >&2; }

usage() {
    awk 'NR==1{next} /^#/{sub(/^# ?/,""); print; next} {exit}' "${BASH_SOURCE[0]}"
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
export HARNESS_WORKTREE="${HARNESS_WORKTREE:-$REPO_ROOT}"

# shellcheck source=lib/mods.sh
source "$SCRIPT_DIR/lib/mods.sh"
# shellcheck source=lib/test-evidence.sh
source "$SCRIPT_DIR/lib/test-evidence.sh"
# shellcheck source=lib/harness-txn.sh
source "$SCRIPT_DIR/lib/harness-txn.sh"
# shellcheck source=lib/harness-lock.sh
source "$SCRIPT_DIR/lib/harness-lock.sh"

INTEGRATION_SRC="$REPO_ROOT/lib/BalatroIntegration"
HARNESS_SRC="$REPO_ROOT/tools/integration-runner"
X11_HELPER="$SCRIPT_DIR/x11_window.py"

declare -a PATTERNS=()
PATTERN_SET=0
TIMEOUT=900
DO_SYNC=1
NO_SYNC=0
TEARDOWN=1
FORCE=0
PB_MODE=0
SF_MODE=0
JD_MODE=0
DRY_RUN=0
MODS_SET=0
MODS_REFRESH=0
MODS_OFFLINE=0
declare -a MODS_SPECS=()

# Globals used by the exit finalizer.
MODS_DIR=""
SAVE_DIR=""
STATE_DIR=""
CLAIMED=0
SETUP_ON=0
CLOSE_ATTEMPTED=0
GAME_PREEXISTING=0
CLEANUP_DONE=0
RUN_DIR=""
HARNESS_RUN_ID=""

# --- Argument parsing ---
while [ $# -gt 0 ]; do
    case "$1" in
        --patterns)
            IFS=',' read -r -a _patterns <<< "${2:?--patterns requires a value}"
            for _p in "${_patterns[@]}"; do
                _p="$(printf '%s' "$_p" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
                [ -n "$_p" ] && PATTERNS+=("$_p")
            done
            PATTERN_SET=1
            shift 2 ;;
        --pattern)
            _p="$(printf '%s' "${2:?--pattern requires a value}" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
            [ -n "$_p" ] && PATTERNS+=("$_p")
            PATTERN_SET=1
            shift 2 ;;
        --suite-file)
            _suite="${2:?--suite-file requires a value}"
            if [ ! -f "$_suite" ]; then
                log_error "Suite file not found: $_suite"
                exit 2
            fi
            while IFS= read -r _line || [ -n "$_line" ]; do
                _line="$(printf '%s' "$_line" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
                [ -z "$_line" ] && continue
                [[ "$_line" == \#* ]] && continue
                PATTERNS+=("$_line")
            done < "$_suite"
            PATTERN_SET=1
            shift 2 ;;
        --timeout)      TIMEOUT="${2:?--timeout requires a value}"; shift 2 ;;
        --no-teardown)  TEARDOWN=0; shift ;;
        --teardown)     TEARDOWN=1; shift ;;
        --no-sync)      DO_SYNC=0; NO_SYNC=1; shift ;;
        --pb)           PB_MODE=1; shift ;;
        --sf)           SF_MODE=1; shift ;;
        --jd)           JD_MODE=1; shift ;;
        --mods)
            IFS=',' read -r -a _mods_split <<< "${2:?--mods requires a value}"
            MODS_SPECS+=("${_mods_split[@]}")
            MODS_SET=1
            shift 2 ;;
        --refresh-mods) MODS_REFRESH=1; shift ;;
        --offline)      MODS_OFFLINE=1; shift ;;
        --dry-run)      DRY_RUN=1; shift ;;
        --force)        FORCE=1; shift ;;
        --keep-open)
            log_error "--keep-open was removed. Every run is one-shot."
            log_error "Use --patterns for one-boot iteration, or scripts/launch-balatro.sh for UI work."
            exit 2 ;;
        --attach)
            log_error "--attach was removed. Every run relaunches Balatro."
            log_error "Use --patterns to batch tests in one boot."
            exit 2 ;;
        --close-on-finish)
            log_warn "--close-on-finish is now the default and is ignored."
            shift ;;
        --keep-visible)
            log_warn "--keep-visible is ignored; the game is visible during the run and closes afterwards."
            shift ;;
        -h|--help)      usage; exit 0 ;;
        -*)             log_error "Unknown option: $1"; exit 2 ;;
        *)              PATTERNS+=("$1"); PATTERN_SET=1; shift ;;
    esac
done

if [ $((PB_MODE + SF_MODE + JD_MODE)) -gt 1 ]; then
    log_error "--pb, --sf and --jd are separate test modes; run them in separate sessions."
    exit 2
fi
case "$TIMEOUT" in
    ''|*[!0-9]*) log_error "--timeout must be a positive integer."; exit 2 ;;
esac
if [ "$TIMEOUT" -le 0 ]; then
    log_error "--timeout must be greater than zero."
    exit 2
fi

if [ "$PB_MODE" = 1 ]; then
    MODS_SPECS+=("thunderstore:PaperbackedProjects-Paperback@${PAPERBACK_VERSION:-0.9.1}")
fi
if [ "$SF_MODE" = 1 ]; then
    MODS_SPECS+=("github:eramdam/sticky-fingers@${STICKY_FINGERS_VERSION:-1.4.0}")
fi
if [ "$JD_MODE" = 1 ]; then
    MODS_SPECS+=("thunderstore:nh6574-JokerDisplay@${JOKERDISPLAY_VERSION:-2.0.9}")
fi

if [ "$MODS_SET" = 1 ]; then
    _filtered=()
    for _s in "${MODS_SPECS[@]}"; do
        [ "$_s" = "none" ] || _filtered+=("$_s")
    done
    MODS_SPECS=("${_filtered[@]}")
fi

if [ "$PATTERN_SET" = 0 ]; then
    if [ "$PB_MODE" = 1 ]; then
        PATTERNS=("riosodu/pb")
    elif [ "$SF_MODE" = 1 ]; then
        PATTERNS=("riosodu/sf")
    elif [ "$JD_MODE" = 1 ]; then
        PATTERNS=("riosodu/jd")
    else
        PATTERNS=("riosodu")
    fi
fi

if [ "${#PATTERNS[@]}" -eq 0 ]; then
    log_error "No test patterns requested."
    exit 2
fi

MODS_TOUCHING=0
if [ "$PB_MODE" = 1 ] || [ "$SF_MODE" = 1 ] || [ "$JD_MODE" = 1 ] || [ "$MODS_SET" = 1 ] || [ "$MODS_REFRESH" = 1 ] || [ "$MODS_OFFLINE" = 1 ]; then
    MODS_TOUCHING=1
fi
if [ "$NO_SYNC" = 1 ] && [ "$MODS_TOUCHING" = 1 ]; then
    log_error "--no-sync cannot be combined with --mods, --pb, --sf, --jd, --refresh-mods or --offline."
    exit 2
fi
if [ "$NO_SYNC" = 1 ] && [ "$TEARDOWN" = 1 ]; then
    log_warn "--no-sync has no backup to restore; teardown is disabled for this run."
    TEARDOWN=0
fi

# --- Prerequisite checks ---
check_prerequisites() {
    local mode="${1:-full}"
    local missing=0
    local tools=(rsync curl unzip jq git python3 ps pgrep hostname)
    if [ "$mode" = "full" ]; then
        tools+=(wmctrl xprop steam sync sha256sum)
    fi
    for tool in "${tools[@]}"; do
        command -v "$tool" >/dev/null 2>&1 || { log_error "Required tool '$tool' is not installed."; missing=1; }
    done
    [ "$missing" = 0 ] || exit 1

    if [ ! -d "$INTEGRATION_SRC/.git" ]; then
        log_error "BalatroIntegration not found at $INTEGRATION_SRC. Run ./setup-libs.sh first."
        exit 1
    fi
    if [ ! -f "$HARNESS_SRC/main.lua" ]; then
        log_error "Harness mod not found at $HARNESS_SRC."
        exit 1
    fi
}

game_running() {
    harness_game_running
}

# Finds the Balatro Mods directory (same logic as sync-mods.sh)
determine_destination() {
    if [ -n "${MODS_TEST_DEST:-}" ]; then
        readlink -f "$MODS_TEST_DEST"
        return 0
    fi
    local link_path="$REPO_ROOT/lib/mod_folder"
    local default_mods_path="$HOME/.steam/steam/steamapps/compatdata/2379780/pfx/drive_c/users/steamuser/AppData/Roaming/Balatro/Mods"

    if [ -L "$link_path" ]; then
        readlink -f "$link_path"
    elif [ -d "$default_mods_path" ]; then
        echo "$default_mods_path"
    else
        echo ""
    fi
}

# --- Window handling ---
game_wids() {
    wmctrl -lx 2>/dev/null | grep -i 'steam_app_2379780' | awk '{print $1}' || true
}

balatro_wid() {
    wmctrl -lx 2>/dev/null | grep -i 'steam_app_2379780' | grep -v 'Lovely' | head -n1 | awk '{print $1}' || true
}

active_desktop() {
    wmctrl -d 2>/dev/null | awk '$2=="*"{print $1; exit}' || true
}

window_state() {
    xprop -id "$1" WM_STATE 2>/dev/null | grep -o 'window state: [A-Za-z]*' || true
}

window_desktop() {
    wmctrl -l 2>/dev/null | awk -v w="$1" '$1==w{print $2; exit}' || true
}

minimize_steam_popup() {
    [ "${MODS_TEST_SKIP_POPUP:-0}" = "1" ] && return 0
    local deadline=$(( $(date +%s) + 45 ))
    while [ "$(date +%s)" -lt "$deadline" ]; do
        [ -n "$(balatro_wid)" ] && return 0
        while IFS= read -r line; do
            [ -z "$line" ] && continue
            local wid cls title
            wid=$(awk '{print $1}' <<<"$line")
            cls=$(awk '{print $3}' <<<"$line")
            title=$(awk '{$1="";$2="";$3="";$4="";sub(/^ +/,"");print}' <<<"$line")
            if [[ "$cls" == *steamwebhelper* && "$title" == *Launching* ]]; then
                python3 "$X11_HELPER" iconify "$wid" >/dev/null 2>&1 || true
            fi
        done < <(wmctrl -lx 2>/dev/null || true)
        sleep 0.25
    done
}

# Make sure the game window is mapped, deiconified and on the active workspace.
# EWMH activation is required: raw XMapWindow/XMapRaised do not clear the WM's
# minimized state, leaving the game throttled.
ensure_game_visible() {
    local gw active gw_desktop state
    gw="$(balatro_wid)"
    [ -z "$gw" ] && return 0

    active="$(active_desktop)"
    gw_desktop="$(window_desktop "$gw")"
    state="$(window_state "$gw")"

    if [ "$state" = "window state: Normal" ]; then
        if [ -z "$active" ] || [ "$gw_desktop" = "$active" ]; then
            return 0
        fi
    fi

    log_info "Un-parking game windows for the run..."
    local prev_active
    prev_active=$(xprop -root _NET_ACTIVE_WINDOW 2>/dev/null | grep -o '0x[0-9a-f]*' | head -n1 || true)

    while read -r wid; do
        [ -n "$wid" ] && [ -n "$active" ] && wmctrl -i -r "$wid" -t "$active" 2>/dev/null || true
    done < <(game_wids)

    wmctrl -i -a "$gw" 2>/dev/null || true
    sleep 1

    if [ -n "${prev_active:-}" ] && [ "$prev_active" != "$gw" ] && [ "$prev_active" != "0x0" ]; then
        wmctrl -i -a "$prev_active" 2>/dev/null || true
    fi
}

# Ask the game window to close gracefully (WM_DELETE_WINDOW).
request_game_close() {
    local gw
    gw="$(balatro_wid)"
    if [ -z "$gw" ]; then
        log_warn "Game window not found; cannot request close."
        return 1
    fi
    log_info "Closing the game..."
    wmctrl -i -c "$gw" 2>/dev/null || true
    return 0
}

wait_for_game_exit() { # SECONDS
    local deadline=$(( $(date +%s) + ${1:-60} ))
    while game_running; do
        [ "$(date +%s)" -ge "$deadline" ] && return 1
        sleep 1
    done
    return 0
}

# --- Test evidence helpers ---------------------------------------------------

local_mods_for_evidence() {
    mods_default_specs | sed 's/^local://'
}

record_launch_fingerprints() {
    local mods_dir="$1" stamp mod fp
    stamp="$mods_dir/integration_runner/session.txt"
    [ -f "$stamp" ] || return 1
    {
        for mod in $(local_mods_for_evidence); do
            if ! fp="$(evidence_mod_fingerprint "$mod")"; then
                return 1
            fi
            printf 'evhash.%s=%s\n' "$mod" "$fp"
        done
        if ! fp="$(evidence_harness_fingerprint)"; then
            return 1
        fi
        printf 'evhash.harness=%s\n' "$fp"
    } >> "$stamp" || return 1
    harness_sync "$mods_dir" || true
    return 0
}

session_fingerprints_match() {
    local mods_dir="$1" stamp mod want got
    stamp="$mods_dir/integration_runner/session.txt"
    [ -f "$stamp" ] || return 1
    for mod in $(local_mods_for_evidence); do
        want="$(awk -F= -v k="evhash.$mod" '$1 == k { print $2; exit }' "$stamp")"
        [ -n "$want" ] || return 1
        if ! got="$(evidence_mod_fingerprint "$mod")"; then
            return 1
        fi
        [ "$want" = "$got" ] || return 1
    done
    want="$(awk -F= '$1 == "evhash.harness" { print $2; exit }' "$stamp")"
    [ -n "$want" ] || return 1
    if ! got="$(evidence_harness_fingerprint)"; then
        return 1
    fi
    [ "$want" = "$got" ] || return 1
    return 0
}

# --- Run marker / results ----------------------------------------------------

write_run_marker() { # MODS_DIR PATTERN TOKEN
    local mods_dir="$1" pattern="$2" token="$3" marker tmp
    marker="$mods_dir/integration_runner/run_tests.txt"
    mkdir -p "$mods_dir/integration_runner"
    tmp="$marker.tmp.$$"
    printf 'pattern=%s\nquit=0\ntoken=%s\n' "$pattern" "$token" > "$tmp"
    mv -f "$tmp" "$marker"
}

# wait_for_results RESULTS TOKEN START_TS TOTAL_TIMEOUT
#   0 result found; 1 timeout/game exit.
wait_for_results() { # RESULTS TOKEN START_TS TIMEOUT
    local results="$1" token="$2" start_ts="$3" timeout="$4"
    local last_touch=0 last_visible=0 now game_grace="${MODS_TEST_GAME_GRACE:-0}"
    while :; do
        if [ -f "$results" ] && grep -qF "run_token=$token" "$results"; then
            return 0
        fi
        now=$(date +%s)
        if ! game_running; then
            if [ "$game_grace" -gt 0 ] && [ $(( now - start_ts )) -lt "$game_grace" ]; then
                sleep 0.2
                continue
            fi
            log_error "Game exited before writing results for this pattern."
            log_error "Check the Lovely log / Mods/lovely for details."
            return 1
        fi
        if [ $(( now - start_ts )) -ge "$timeout" ]; then
            log_error "Timed out after ${timeout}s waiting for results (token $token)."
            return 1
        fi
        if [ $(( now - last_touch )) -ge 30 ]; then
            lock_claim_touch "$STATE_DIR" || true
            last_touch=$now
        fi
        if [ $(( now - last_visible )) -ge 10 ]; then
            ensure_game_visible || true
            last_visible=$now
        fi
        sleep 0.5
    done
}

archive_result() { # RUN_DIR INDEX PATTERN SRC
    local run_dir="$1" index="$2" pattern="$3" src="$4" name dest
    mkdir -p "$run_dir"
    name="$(printf '%02d' "$index")-$(mods_sanitize "$pattern")"
    dest="$run_dir/$name.txt"
    cp "$src" "$dest" || return 1
    printf '%s' "$dest"
}

# aggregate_results RUN_DIR OUT_FILE
#   Deduplicate test names across patterns; a failure in any pattern wins.
aggregate_results() { # RUN_DIR OUT
    local run_dir="$1" out="$2" files=() f
    while IFS= read -r -d '' f; do
        files+=("$f")
    done < <(find "$run_dir" -maxdepth 1 -type f -name '[0-9][0-9]-*.txt' -print0 2>/dev/null | sort -z)
    if [ "${#files[@]}" -eq 0 ]; then
        printf 'Total: 0\nPassed: 0\nFailed: 0\n' > "$out"
        return 0
    fi
    awk -F'\t' '
        /^test=/ {
            name = $1; sub(/^test=/, "", name)
            status = $2
            seen[name] = 1
            if (status == "fail") failed[name] = 1
            next
        }
        END {
            p = 0; f = 0
            for (n in seen) {
                if (n in failed) f++; else p++
            }
            print "Total: " (p + f)
            print "Passed: " p
            print "Failed: " f
            for (n in seen) {
                print "test=" n "\t" ((n in failed) ? "fail" : "pass")
            }
        }
    ' "${files[@]}" > "$out"
}

write_last_run() { # RESULT PASSED FAILED TEARDOWN_OK
    local total passed failed teardown_ok
    total="${1:-0}"; passed="${2:-0}"; failed="${3:-0}"; teardown_ok="${4:-0}"
    {
        printf 'run_id=%s\n' "${HARNESS_RUN_ID:-}"
        printf 'worktree=%s\n' "$(harness_current_worktree)"
        printf 'finished_at=%s\n' "$(harness_now)"
        printf 'patterns=%s\n' "$(printf '%s,' "${PATTERNS[@]}" | sed 's/,$//')"
        printf 'total=%s\n' "$total"
        printf 'passed=%s\n' "$passed"
        printf 'failed=%s\n' "$failed"
        printf 'teardown=%s\n' "$teardown_ok"
    } | harness_atomic_write "$STATE_DIR/last-run" || true
}

recover_txn_state() {
    if [ "$FORCE" = 1 ]; then
        txn_recover "$STATE_DIR" "$MODS_DIR" "$SAVE_DIR" --force
    else
        txn_recover "$STATE_DIR" "$MODS_DIR" "$SAVE_DIR"
    fi
}

# --- Main flow ---------------------------------------------------------------

print_dry_run() {
    echo "mods dir:   $MODS_DIR"
    echo "save dir:   $SAVE_DIR"
    echo "state dir:  $STATE_DIR"
    echo "game:       $(game_running && echo "running (pid $(harness_game_pid || echo '?'))" || echo "not running")"
    lock_claim_describe "$STATE_DIR" | sed 's/^/  /' || true
    local pending
    pending="$(mods_pending_get "$MODS_DIR")"
    if [ -n "$pending" ]; then
        echo "pending:    $pending"
        echo "  valid:    $(mods_pending_valid "$MODS_DIR" "$pending" && echo yes || echo no)"
    else
        echo "pending:    none"
    fi
    if declare -F txn_exists >/dev/null 2>&1 && txn_exists "$STATE_DIR"; then
        txn_read "$STATE_DIR" || true
        echo "txn:        op=${TXN_OP:-?} phase=${TXN_PHASE:-?} backup=${TXN_BACKUP:-none}"
    else
        echo "txn:        none"
    fi
    echo "patterns:   ${PATTERNS[*]}"
    echo "teardown:   $([ "$TEARDOWN" = 1 ] && echo "yes (default)" || echo "no")"
    echo
    mods_plan "$MODS_DIR" "$SAVE_DIR" "${MODS_SPECS[@]}" || true
}

run_cleanup() { # [EXIT_CODE]
    local rc="${1:-0}" orig_rc="${1:-0}" close_failed=0 pending
    [ "$CLEANUP_DONE" = 1 ] && return "$rc"
    CLEANUP_DONE=1

    # A caller that never acquired the claim must not touch shared state.
    if [ "$CLAIMED" != 1 ]; then
        return "$rc"
    fi

    # If Balatro was already running before this command started, it is not
    # ours: never close it and never restore state underneath it.
    if [ "$GAME_PREEXISTING" = 1 ]; then
        if [ "$CLAIMED" = 1 ]; then
            lock_claim_release "$STATE_DIR" "released (exit $orig_rc)" || true
        fi
        return "$rc"
    fi

    # A crash/interrupt during setup leaves a journal; roll back here.
    if [ "${MODS_SETUP_IN_PROGRESS:-0}" = 1 ]; then
        mods_setup_rollback || rc=1
        SETUP_ON=0
    fi

    # The game must be closed before any restore. Never kill it implicitly.
    if game_running; then
        if [ "$CLOSE_ATTEMPTED" = 1 ]; then
            log_error "Game is still running; restore skipped. The backup and journal were kept."
            close_failed=1
            rc=1
        else
            CLOSE_ATTEMPTED=1
            if request_game_close && wait_for_game_exit 60; then
                :
            else
                log_error "Game did not exit; restore skipped. The backup and journal were kept."
                close_failed=1
                rc=1
            fi
        fi
    fi

    if [ "$close_failed" = 0 ] && declare -F txn_exists >/dev/null 2>&1 && txn_exists "$STATE_DIR"; then
        if ! recover_txn_state; then
            log_error "Could not finish/recover the harness journal; state kept."
            rc=1
        fi
    fi

    if [ "$close_failed" = 0 ] && [ "$TEARDOWN" = 1 ] && [ "$DO_SYNC" = 1 ] && [ "$SETUP_ON" = 1 ]; then
        pending="$(mods_pending_get "$MODS_DIR")"
        if [ -n "$pending" ] && mods_pending_valid "$MODS_DIR" "$pending"; then
            log_info "Restoring the pre-run state (default --teardown)..."
            if mods_restore "$MODS_DIR" "$SAVE_DIR" "$pending"; then
                rm -f "$STATE_DIR/manual-session" 2>/dev/null || true
                mods_prune_snapshots "$MODS_DIR" || true
                log_success "Pre-run state restored from $pending"
            else
                log_error "Restore failed; the backup and journal were kept at $pending"
                rc=1
            fi
        elif [ -n "$pending" ]; then
            log_error "Pending backup is invalid; restore skipped: $pending"
            rc=1
        else
            log_info "No pending backup remains (already restored or never created)."
        fi
    elif [ "$TEARDOWN" = 0 ] && [ "$DO_SYNC" = 1 ] && [ "$SETUP_ON" = 1 ]; then
        pending="$(mods_pending_get "$MODS_DIR")"
        [ -n "$pending" ] && log_warn "Test state kept. Restore later with: scripts/test-mods.sh teardown"
    fi

    if [ "$CLAIMED" = 1 ]; then
        lock_claim_release "$STATE_DIR" "released (exit $orig_rc)" || true
    fi
    return "$rc"
}

run_exit_trap() {
    local rc=$?
    trap - EXIT INT TERM
    local cleanup_rc=0
    run_cleanup "$rc" || cleanup_rc=$?
    if [ "$cleanup_rc" != 0 ] && [ "$rc" = 0 ]; then
        rc="$cleanup_rc"
    fi
    exit "$rc"
}

main() {
    if [ "$DRY_RUN" = 1 ]; then
        check_prerequisites dry
    else
        check_prerequisites
    fi

    MODS_DIR="$(determine_destination)"
    if [ -z "$MODS_DIR" ]; then
        log_error "Could not determine the Balatro Mods folder (lib/mod_folder symlink missing?)."
        exit 1
    fi
    SAVE_DIR="$(mods_save_dir "$MODS_DIR")"
    STATE_DIR="$(mods_state_dir "$MODS_DIR")"
    harness_state_dir_guard "$MODS_DIR" || exit 1
    log_info "Mods folder: $MODS_DIR"

    if [ "$DRY_RUN" = 1 ]; then
        if [ "$MODS_SET" = 0 ] && [ "$DO_SYNC" = 1 ]; then
            mapfile -t _defaults < <(mods_default_specs)
            MODS_SPECS+=("${_defaults[@]}")
        fi
        print_dry_run
        exit 0
    fi

    trap 'run_exit_trap' EXIT
    trap 'exit 130' INT TERM

    set +e
    lock_claim_acquire "$MODS_DIR" "run-integration-tests"
    local claim_rc=$?
    set -e
    if [ "$claim_rc" != 0 ]; then
        exit "$claim_rc"
    fi
    CLAIMED=1
    HARNESS_RUN_ID="${HARNESS_RUN_ID:-$(harness_run_id)}"
    RUN_DIR="$REPO_ROOT/.temp/integration-results/$HARNESS_RUN_ID"
    mkdir -p "$RUN_DIR" || true

    if game_running; then
        GAME_PREEXISTING=1
        log_error "Balatro is already running (pid $(harness_game_pid || echo '?'))."
        log_error "Use scripts/test-mods.sh status to see who left it open."
        log_error "If it is a manual/UI session, close it and run scripts/test-mods.sh teardown."
        exit "$HARNESS_EXIT_GAME"
    fi
    if [ -f "$STATE_DIR/manual-session" ]; then
        log_info "Clearing a stale manual-session marker (the game is not running)."
        rm -f "$STATE_DIR/manual-session" 2>/dev/null || true
    fi

    if [ "$DO_SYNC" = 1 ]; then
        mods_migrate_legacy_state "$MODS_DIR" || exit 1
    fi
    if ! recover_txn_state; then
        exit "$HARNESS_EXIT_RECOVERY"
    fi

    if [ "$DO_SYNC" = 1 ]; then
        if [ "$MODS_SET" = 0 ]; then
            mapfile -t _defaults < <(mods_default_specs)
            MODS_SPECS+=("${_defaults[@]}")
        fi
        MODS_PB_FLAG=0
        [ "$PB_MODE" = 1 ] && MODS_PB_FLAG=1
        MODS_SF_FLAG=0
        [ "$SF_MODE" = 1 ] && MODS_SF_FLAG=1
        MODS_JD_FLAG=0
        [ "$JD_MODE" = 1 ] && MODS_JD_FLAG=1
        log_info "Building a clean Mods folder (${#MODS_SPECS[@]} mod spec(s) + infra)..."
        if ! mods_setup "$MODS_DIR" "$SAVE_DIR" "${MODS_SPECS[@]}"; then
            log_error "Mod setup failed."
            exit 1
        fi
        SETUP_ON=1
        if [ "$PB_MODE" = 1 ]; then
            [ -d "$MODS_DIR/Paperback" ] || { log_error "PB mode requested but Mods/Paperback is missing after setup."; exit 1; }
        else
            [ ! -e "$MODS_DIR/Paperback" ] || { log_error "Main run must stay PB-free but Mods/Paperback exists after setup."; exit 1; }
        fi
        if [ "$SF_MODE" = 1 ]; then
            [ -d "$MODS_DIR/Sticky_Fingers" ] || { log_error "SF mode requested but Mods/Sticky_Fingers is missing after setup."; exit 1; }
        else
            [ ! -e "$MODS_DIR/Sticky_Fingers" ] || { log_error "Main/SF-free run must not include Mods/Sticky_Fingers."; exit 1; }
        fi
        if [ "$JD_MODE" = 1 ]; then
            [ -d "$MODS_DIR/JokerDisplay" ] || { log_error "JD mode requested but Mods/JokerDisplay is missing after setup."; exit 1; }
        else
            [ ! -e "$MODS_DIR/JokerDisplay" ] || { log_error "Main/JD-free run must not include Mods/JokerDisplay."; exit 1; }
        fi
        if ! record_launch_fingerprints "$MODS_DIR"; then
            log_warn "Could not record launch fingerprints; this session will not produce test evidence."
        fi
    else
        log_warn "--no-sync: using the Mods folder as-is (no backup, no teardown)."
    fi

    local results="$MODS_DIR/BalatroIntegration/results/latest.txt"
    rm -rf "$MODS_DIR/BalatroIntegration/results"

    local run_start
    run_start=$(date +%s)
    local idx=0 pattern token wait_rc no_match=0
    for pattern in "${PATTERNS[@]}"; do
        idx=$((idx + 1))
        token="run-$(date +%s)-$$-$idx-${RANDOM}"
        write_run_marker "$MODS_DIR" "$pattern" "$token"
        log_info "Test marker written (pattern='${pattern}', token=${token})."

        if [ "$idx" = 1 ]; then
            log_info "Launching Balatro..."
            CLOSE_ATTEMPTED=0
            if [ "${MODS_TEST_LAUNCH_FOREGROUND:-0}" = "1" ]; then
                steam steam://rungameid/2379780 >/dev/null 2>&1 || true
            else
                nohup steam steam://rungameid/2379780 >/dev/null 2>&1 &
            fi
            minimize_steam_popup || true
            ensure_game_visible || true
        fi

        log_info "Waiting for results (timeout ${TIMEOUT}s): $results"
        set +e
        wait_for_results "$results" "$token" "$run_start" "$TIMEOUT"
        wait_rc=$?
        set -e
        if [ "$wait_rc" != 0 ]; then
            exit "$wait_rc"
        fi
        if grep -q '^no_matches=1' "$results" 2>/dev/null; then
            no_match=1
            log_error "Pattern '${pattern}' matched no tests."
        fi
        local archived
        archived="$(archive_result "$RUN_DIR" "$idx" "$pattern" "$results")" || true
        if [ -n "$archived" ]; then
            log_info "Archived: ${archived#"$REPO_ROOT"/}"
        fi
        echo
        log_info "Results for '${pattern}':"
        grep -v '^run_token=' "$results" | sed 's/^/  /'
        echo
    done

    local aggregate="$RUN_DIR/summary.txt"
    aggregate_results "$RUN_DIR" "$aggregate"
    local total passed failed
    total=$(awk -F': ' '/^Total:/{print $2; exit}' "$aggregate")
    passed=$(awk -F': ' '/^Passed:/{print $2; exit}' "$aggregate")
    failed=$(awk -F': ' '/^Failed:/{print $2; exit}' "$aggregate")
    total="${total:-0}"; passed="${passed:-0}"; failed="${failed:-1}"

    # --- Test evidence (before teardown wipes the session stamp) -------------
    if [ "$DO_SYNC" = 1 ] && [ "$no_match" = 0 ] && [ "$failed" = "0" ] && [ -n "$passed" ] && [ "$passed" -gt 0 ]; then
        if [ ! -f "$MODS_DIR/integration_runner/session.txt" ] || ! grep -q '^evhash\.' "$MODS_DIR/integration_runner/session.txt" 2>/dev/null; then
            log_info "Test evidence not recorded (no launch fingerprints for this session)."
        elif ! session_fingerprints_match "$MODS_DIR"; then
            log_warn "Test evidence not recorded: the working tree changed during the run."
        else
            local ev_mode="main" stamp_pb stamp_sf stamp_jd
            stamp_pb="$(awk -F= '$1 == "pb" { print $2; exit }' "$MODS_DIR/integration_runner/session.txt" 2>/dev/null || true)"
            stamp_sf="$(awk -F= '$1 == "sf" { print $2; exit }' "$MODS_DIR/integration_runner/session.txt" 2>/dev/null || true)"
            stamp_jd="$(awk -F= '$1 == "jd" { print $2; exit }' "$MODS_DIR/integration_runner/session.txt" 2>/dev/null || true)"
            if [ "$stamp_pb" = "1" ]; then
                ev_mode="pb"
            elif [ "$stamp_sf" = "1" ]; then
                ev_mode="sf"
            elif [ "$stamp_jd" = "1" ]; then
                ev_mode="jd"
            fi
            local pattern_label
            pattern_label="$(printf '%s,' "${PATTERNS[@]}" | sed 's/,$//')"
            local ev_mod ev_out recorded=0
            while IFS= read -r ev_mod; do
                [ -n "$ev_mod" ] || continue
                if ! evidence_results_cover_mod "$ev_mode" "$aggregate" "$ev_mod"; then
                    continue
                fi
                if ev_out="$(evidence_write_report "$ev_mode" "$pattern_label" "$aggregate" "$REPO_ROOT/test-reports" "$ev_mod")"; then
                    log_success "Test evidence written: ${ev_out#"$REPO_ROOT"/} (commit it before releasing)."
                    recorded=1
                else
                    log_warn "Could not record test evidence for $ev_mod (see messages above)."
                fi
            done < <(local_mods_for_evidence)
            if [ "$recorded" = 0 ]; then
                log_info "Test evidence not recorded (run does not cover a full required suite)."
            fi
        fi
    fi

    write_last_run "$total" "$passed" "$failed" "$([ "$TEARDOWN" = 1 ] && echo 1 || echo 0)"

    # The game is always closed; teardown itself runs in the exit finalizer.
    CLOSE_ATTEMPTED=1
    if game_running; then
        if ! request_game_close || ! wait_for_game_exit 60; then
            log_error "Game did not quit; the pre-run state was NOT restored (backup kept)."
            exit 1
        fi
    fi

    if [ "$no_match" = 1 ] || [ "${failed:-1}" != "0" ]; then
        log_error "Tests failed or a pattern matched no tests (${passed} passed, ${failed} failed)."
        exit 1
    fi
    log_success "All requested tests passed (${passed} passed, 0 failed)."
    exit 0
}

main "$@"
