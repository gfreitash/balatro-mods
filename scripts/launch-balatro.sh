#!/usr/bin/env bash
#
# launch-balatro.sh — set up Mods and launch Balatro for visual UI work.
#
# This replaces the old --keep-open / --attach workflow for UI inspection and
# screenshots. It runs setup, optionally runs one or more test patterns, then
# leaves the game running and exits. It does NOT teardown; close the game and
# run scripts/test-mods.sh teardown when done.
#
# While the game is open, test runs refuse with exit code 4. There is no attach:
# every test run relaunches. This launcher is intentionally separate from the
# one-shot test runner.
#
# Usage:
#   scripts/launch-balatro.sh [options]
#
# Options:
#   --mods SPEC[,SPEC] Content mods for the setup (repeatable; default: all
#                      local repo mods; 'none' = infra only).
#   --pb               Add the pinned Paperback test library.
#   --sf               Add the pinned Sticky Fingers test mod.
#   --patterns LIST    Comma-separated test patterns to run after boot.
#   --pattern P        Single test pattern (repeatable).
#   --suite-file FILE  Read patterns from FILE (one per line; # comments).
#   --timeout SECS     Max total seconds to wait for patterns (default: 900).
#   --no-setup         Launch the current Mods folder without a backup.
#                      Teardown cannot restore the baseline in this mode.
#   --refresh-mods     Re-resolve / re-download instead of using the cache.
#   --offline          Resolve from the cache only (no network).
#   --force            Recover abandoned/broken state; never kills the game.
#   -h, --help         Show this help.
#
# After the game is closed:
#   scripts/test-mods.sh teardown
#
# Exit codes: 0 ok; 1 failure; 2 usage; 3 claim held; 4 game running; 5 recovery.
set -euo pipefail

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
# shellcheck source=lib/harness-txn.sh
source "$SCRIPT_DIR/lib/harness-txn.sh"
# shellcheck source=lib/harness-lock.sh
source "$SCRIPT_DIR/lib/harness-lock.sh"

X11_HELPER="$SCRIPT_DIR/x11_window.py"

declare -a PATTERNS=()
declare -a MODS_SPECS=()
MODS_SET=0
NO_SETUP=0
PB_MODE=0
SF_MODE=0
MODS_REFRESH=0
MODS_OFFLINE=0
FORCE=0
TIMEOUT=900

while [ $# -gt 0 ]; do
    case "$1" in
        --mods)
            IFS=',' read -r -a _split <<< "${2:?--mods requires a value}"
            MODS_SPECS+=("${_split[@]}")
            MODS_SET=1
            shift 2 ;;
        --pb) PB_MODE=1; shift ;;
        --sf) SF_MODE=1; shift ;;
        --patterns)
            IFS=',' read -r -a _patterns <<< "${2:?--patterns requires a value}"
            for _p in "${_patterns[@]}"; do
                _p="$(printf '%s' "$_p" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
                [ -n "$_p" ] && PATTERNS+=("$_p")
            done
            shift 2 ;;
        --pattern)
            _p="$(printf '%s' "${2:?--pattern requires a value}" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
            [ -n "$_p" ] && PATTERNS+=("$_p")
            shift 2 ;;
        --suite-file)
            _suite="${2:?--suite-file requires a value}"
            [ -f "$_suite" ] || { log_error "Suite file not found: $_suite"; exit 2; }
            while IFS= read -r _line || [ -n "$_line" ]; do
                _line="$(printf '%s' "$_line" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
                [ -z "$_line" ] && continue
                [[ "$_line" == \#* ]] && continue
                PATTERNS+=("$_line")
            done < "$_suite"
            shift 2 ;;
        --timeout) TIMEOUT="${2:?--timeout requires a value}"; shift 2 ;;
        --no-setup) NO_SETUP=1; shift ;;
        --refresh-mods) MODS_REFRESH=1; shift ;;
        --offline) MODS_OFFLINE=1; shift ;;
        --force) FORCE=1; shift ;;
        --keep-visible)
            log_warn "--keep-visible is implicit in launch-balatro.sh; ignoring."
            shift ;;
        --keep-open|--attach)
            log_error "$1 was removed. Use scripts/launch-balatro.sh for UI work and scripts/run-integration-tests.sh --patterns for tests."
            exit 2 ;;
        -h|--help) usage; exit 0 ;;
        *) log_error "Unknown option: $1"; exit 2 ;;
    esac
done

if [ "$PB_MODE" = 1 ] && [ "$SF_MODE" = 1 ]; then
    log_error "--pb and --sf are separate modes."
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
if [ "$MODS_SET" = 1 ]; then
    _filtered=()
    for _s in "${MODS_SPECS[@]}"; do
        [ "$_s" = "none" ] || _filtered+=("$_s")
    done
    MODS_SPECS=("${_filtered[@]}")
fi
if [ "$NO_SETUP" = 1 ] && { [ "$MODS_SET" = 1 ] || [ "$PB_MODE" = 1 ] || [ "$SF_MODE" = 1 ] || [ "$MODS_REFRESH" = 1 ] || [ "$MODS_OFFLINE" = 1 ]; }; then
    log_error "--no-setup cannot be combined with mod setup flags."
    exit 2
fi

check_prerequisites() {
    local missing=0 tool
    for tool in rsync curl unzip jq git python3 wmctrl xprop steam sync sha256sum ps pgrep hostname; do
        command -v "$tool" >/dev/null 2>&1 || { log_error "Required tool '$tool' is not installed."; missing=1; }
    done
    [ "$missing" = 0 ] || exit 1
    [ -d "$REPO_ROOT/lib/BalatroIntegration/.git" ] || { log_error "BalatroIntegration not found; run ./setup-libs.sh first."; exit 1; }
    [ -f "$REPO_ROOT/tools/integration-runner/main.lua" ] || { log_error "Harness mod missing."; exit 1; }
}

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

# --- window helpers ----------------------------------------------------------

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

ensure_game_visible() {
    local gw active gw_desktop state prev_active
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

write_run_marker() {
    local mods_dir="$1" pattern="$2" token="$3" marker tmp
    marker="$mods_dir/integration_runner/run_tests.txt"
    mkdir -p "$mods_dir/integration_runner"
    tmp="$marker.tmp.$$"
    printf 'pattern=%s\nquit=0\ntoken=%s\n' "$pattern" "$token" > "$tmp"
    mv -f "$tmp" "$marker"
}

wait_for_results() { # RESULTS TOKEN START_TS TIMEOUT
    local results="$1" token="$2" start_ts="$3" timeout="$4"
    local last_touch=0 last_visible=0 now game_grace="${MODS_TEST_GAME_GRACE:-0}"
    while :; do
        if [ -f "$results" ] && grep -qF "run_token=$token" "$results"; then
            return 0
        fi
        now=$(date +%s)
        if ! harness_game_running; then
            if [ "$game_grace" -gt 0 ] && [ $(( now - start_ts )) -lt "$game_grace" ]; then
                sleep 0.2
                continue
            fi
            log_error "Game exited before writing results for this pattern."
            return 1
        fi
        now=$(date +%s)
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

write_manual_session() {
    {
        printf 'version=1\n'
        printf 'worktree=%s\n' "$(harness_current_worktree)"
        printf 'host=%s\n' "$(harness_host)"
        printf 'run_id=%s\n' "$HARNESS_RUN_ID"
        printf 'mods_dir=%s\n' "$MODS_DIR"
        printf 'save_dir=%s\n' "$SAVE_DIR"
        printf 'specs=%s\n' "$(printf '%s,' "${MODS_SPECS[@]}" | sed 's/,$//')"
        printf 'patterns=%s\n' "$(printf '%s,' "${PATTERNS[@]}" | sed 's/,$//')"
        printf 'setup=%s\n' "$([ "$NO_SETUP" = 1 ] && echo 0 || echo 1)"
        printf 'game_pid=%s\n' "$(harness_game_pid || true)"
        printf 'launched_at=%s\n' "$(harness_now)"
    } | harness_atomic_write "$STATE_DIR/manual-session" || true
}

MODS_DIR=""
SAVE_DIR=""
STATE_DIR=""
CLAIMED=0
RUN_DIR=""
HARNESS_RUN_ID=""

launcher_cleanup() {
    local rc=$?
    if [ "$CLAIMED" = 1 ] && [ "${MODS_SETUP_IN_PROGRESS:-0}" = 1 ] && ! harness_game_running; then
        mods_setup_rollback || true
    fi
    if [ "$CLAIMED" = 1 ]; then
        lock_claim_release "$STATE_DIR" "launch-balatro released (exit $rc)" || true
    fi
}
trap 'launcher_cleanup' EXIT
trap 'exit 130' INT TERM

main() {
    check_prerequisites
    MODS_DIR="$(determine_destination)"
    if [ -z "$MODS_DIR" ]; then
        log_error "Could not determine the Balatro Mods folder."
        exit 1
    fi
    SAVE_DIR="$(mods_save_dir "$MODS_DIR")"
    STATE_DIR="$(mods_state_dir "$MODS_DIR")"
    harness_state_dir_guard "$MODS_DIR" || exit 1

    set +e
    lock_claim_acquire "$MODS_DIR" "launch-balatro"
    claim_rc=$?
    set -e
    if [ "$claim_rc" != 0 ]; then
        exit "$claim_rc"
    fi
    CLAIMED=1
    HARNESS_RUN_ID="${HARNESS_RUN_ID:-$(harness_run_id)}"
    RUN_DIR="$REPO_ROOT/.temp/integration-results/$HARNESS_RUN_ID"

    if harness_game_running; then
        log_error "Balatro is already running (pid $(harness_game_pid || echo '?'))."
        log_error "Close it, or use scripts/test-mods.sh status to inspect the session."
        exit "$HARNESS_EXIT_GAME"
    fi
    if [ -f "$STATE_DIR/manual-session" ]; then
        log_info "Clearing a stale manual-session marker."
        rm -f "$STATE_DIR/manual-session" 2>/dev/null || true
    fi
    mods_migrate_legacy_state "$MODS_DIR" || exit 1
    if [ "$FORCE" = 1 ]; then
        txn_recover "$STATE_DIR" "$MODS_DIR" "$SAVE_DIR" --force || exit "$HARNESS_EXIT_RECOVERY"
    else
        txn_recover "$STATE_DIR" "$MODS_DIR" "$SAVE_DIR" || exit "$HARNESS_EXIT_RECOVERY"
    fi

    if [ "$NO_SETUP" = 0 ]; then
        if [ "$MODS_SET" = 0 ]; then
            mapfile -t _defaults < <(mods_default_specs)
            MODS_SPECS+=("${_defaults[@]}")
        fi
        MODS_PB_FLAG=0; [ "$PB_MODE" = 1 ] && MODS_PB_FLAG=1
        MODS_SF_FLAG=0; [ "$SF_MODE" = 1 ] && MODS_SF_FLAG=1
        log_info "Building a clean Mods folder for the UI session..."
        if ! mods_setup "$MODS_DIR" "$SAVE_DIR" "${MODS_SPECS[@]}"; then
            log_error "Mod setup failed."
            exit 1
        fi
        if [ "$PB_MODE" = 1 ] && [ ! -d "$MODS_DIR/Paperback" ]; then
            log_error "PB mode requested but Mods/Paperback is missing after setup."
            exit 1
        fi
        if [ "$SF_MODE" = 1 ] && [ ! -d "$MODS_DIR/Sticky_Fingers" ]; then
            log_error "SF mode requested but Mods/Sticky_Fingers is missing after setup."
            exit 1
        fi
        mods_prune_snapshots "$MODS_DIR" || true
        log_success "Mods ready (backup $MODS_BACKUP_DIR)."
    else
        log_warn "--no-setup: launching the current Mods folder; teardown cannot restore the baseline."
        if [ -z "$(mods_pending_get "$MODS_DIR")" ]; then
            log_warn "No pending backup exists for this folder."
        fi
    fi

    if [ "${#PATTERNS[@]}" -gt 0 ]; then
        local results="$MODS_DIR/BalatroIntegration/results/latest.txt"
        rm -rf "$MODS_DIR/BalatroIntegration/results"
        local idx=0 pattern token wait_rc run_start no_match=0 failed_total=0
        run_start=$(date +%s)
        for pattern in "${PATTERNS[@]}"; do
            idx=$((idx + 1))
            token="ui-$(date +%s)-$$-$idx-${RANDOM}"
            write_run_marker "$MODS_DIR" "$pattern" "$token"
            log_info "UI test marker written (pattern='${pattern}')."
            if [ "$idx" = 1 ]; then
                log_info "Launching Balatro..."
                if [ "${MODS_TEST_LAUNCH_FOREGROUND:-0}" = "1" ]; then
                    steam steam://rungameid/2379780 >/dev/null 2>&1 || true
                else
                    nohup steam steam://rungameid/2379780 >/dev/null 2>&1 &
                fi
                minimize_steam_popup || true
                ensure_game_visible || true
                if ! harness_game_running; then
                    log_error "Balatro did not start. The backup is kept; run scripts/test-mods.sh teardown."
                    exit 1
                fi
                write_manual_session
            fi
            log_info "Waiting for results (timeout ${TIMEOUT}s)..."
            set +e
            wait_for_results "$results" "$token" "$run_start" "$TIMEOUT"
            wait_rc=$?
            set -e
            if [ "$wait_rc" != 0 ]; then
                log_error "The game remains open; close it and run scripts/test-mods.sh teardown."
                exit "$wait_rc"
            fi
            if grep -q '^no_matches=1' "$results" 2>/dev/null; then
                no_match=1
                log_error "Pattern '${pattern}' matched no tests."
            fi
            local _failed
            _failed=$(awk -F': ' '/^Failed:/{print $2; exit}' "$results" 2>/dev/null || true)
            case "${_failed:-0}" in
                ''|*[!0-9]*) _failed=0 ;;
            esac
            failed_total=$((failed_total + _failed))
            archive_result "$RUN_DIR" "$idx" "$pattern" "$results" >/dev/null || true
            log_info "Results for '${pattern}':"
            grep -v '^run_token=' "$results" | sed 's/^/  /'
            echo
        done
        if [ "$no_match" = 1 ] || [ "$failed_total" -gt 0 ]; then
            log_error "UI tests failed or a pattern matched no tests; the game remains open."
            exit 1
        fi
    else
        log_info "Launching Balatro (no test patterns)..."
        if [ "${MODS_TEST_LAUNCH_FOREGROUND:-0}" = "1" ]; then
            steam steam://rungameid/2379780 >/dev/null 2>&1 || true
        else
            nohup steam steam://rungameid/2379780 >/dev/null 2>&1 &
        fi
        minimize_steam_popup || true
        ensure_game_visible || true
        if ! harness_game_running; then
            log_error "Balatro did not start. The backup is kept; run scripts/test-mods.sh teardown."
            exit 1
        fi
        write_manual_session
    fi


    log_success "Balatro is running for UI inspection."
    log_info "Close the game, then restore the pre-session state with:"
    log_info "  scripts/test-mods.sh teardown"
}

main "$@"
