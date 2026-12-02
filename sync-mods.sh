#!/usr/bin/env bash
#
# sync-mods.sh — copy the local repo mods into the Balatro Mods folder.
#
# This is the manual/hot-reload path. It takes the transient harness claim, so
# it cannot overwrite a test run or a pending test/UI session. It does not
# create a backup or a persistent session.
#
# Usage:
#   ./sync-mods.sh [--force]
#
# --force  Overwrite a pending test state (dangerous; no restore is performed).
set -euo pipefail

# --- Configuration & Helpers ---
C_BLUE='\033[0;34m'; C_GREEN='\033[0;32m'; C_YELLOW='\033[0;33m'; C_RED='\033[0;31m'; C_NC='\033[0m'
log_info() { echo -e "${C_BLUE}INFO: $1${C_NC}"; }
log_success() { echo -e "${C_GREEN}SUCCESS: $1${C_NC}"; }
log_warn() { echo -e "${C_YELLOW}WARN: $1${C_NC}"; }
log_error() { echo -e "${C_RED}ERROR: $1${C_NC}" >&2; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$SCRIPT_DIR"
export HARNESS_WORKTREE="${HARNESS_WORKTREE:-$REPO_ROOT}"

# shellcheck source=scripts/lib/mods.sh
source "$SCRIPT_DIR/scripts/lib/mods.sh"
# shellcheck source=scripts/lib/harness-txn.sh
source "$SCRIPT_DIR/scripts/lib/harness-txn.sh"
# shellcheck source=scripts/lib/harness-lock.sh
source "$SCRIPT_DIR/scripts/lib/harness-lock.sh"

FORCE=0
SYNC_STATE_DIR=""
sync_cleanup() {
    if [ -n "${SYNC_STATE_DIR:-}" ]; then
        lock_claim_release "$SYNC_STATE_DIR" "sync-mods finished" || true
    fi
}
trap 'sync_cleanup' EXIT
trap 'exit 130' INT TERM
while [ $# -gt 0 ]; do
    case "$1" in
        --force) FORCE=1; shift ;;
        -h|--help)
            sed -n '2,/^set -euo/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' | sed '$d'
            exit 0 ;;
        *) log_error "Unknown argument: $1"; exit 2 ;;
    esac
done

check_prerequisites() {
    local missing=0 tool
    for tool in rsync jq python3 ps pgrep hostname; do
        if ! command -v "$tool" >/dev/null 2>&1; then
            log_error "Required tool '$tool' is not installed."
            missing=1
        fi
    done
    if [ "$missing" = 1 ]; then
        exit 1
    fi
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

sync_all_mods() {
    local dest_path="$1"
    log_info "Syncing mods to: $dest_path"

    local mod_dirs
    mod_dirs=$(find "$REPO_ROOT" -maxdepth 2 -name "smods.json" ! -path "$REPO_ROOT/_common/*" ! -path "$REPO_ROOT/lib/*" -exec dirname {} \;)

    if [ -z "$mod_dirs" ]; then
        log_warn "No mod directories with a smods.json found to sync."
        return
    fi

    for dir in $mod_dirs; do
        local mod_name dest_name
        mod_name=$(basename "$dir")
        dest_name="$(mods_manifest_name "$dir")"
        echo -e "  · Syncing ${C_YELLOW}${mod_name}${C_NC} → ${dest_name}"
        rsync -a --delete --exclude='*.tmp' "$dir/" "$dest_path/$dest_name/"
        mods_bundle_common "$REPO_ROOT" "$dest_path/$dest_name"
    done
    harness_sync "$dest_path" || true
}

main() {
    check_prerequisites

    local destination state_dir claim_rc pending legacy_pending
    destination="$(determine_destination)"
    if [ -z "$destination" ]; then
        log_error "Could not determine destination Mods folder."
        log_error "Please ensure the symlink at './lib/mod_folder' exists or the default path is available."
        exit 1
    fi
    state_dir="$(mods_state_dir "$destination")"
    SYNC_STATE_DIR="$state_dir"
    harness_state_dir_guard "$destination" || exit 1

    set +e
    lock_claim_acquire "$destination" "sync-mods"
    claim_rc=$?
    set -e
    if [ "$claim_rc" != 0 ]; then
        exit "$claim_rc"
    fi

    mods_migrate_legacy_state "$destination" || exit 1
    if declare -F txn_exists >/dev/null 2>&1 && txn_exists "$state_dir"; then
        if harness_game_running; then
            log_error "An interrupted harness transaction exists, but Balatro is running."
            log_error "Close the game first; recovery/restore cannot run underneath it."
            exit "$HARNESS_EXIT_GAME"
        fi
        if ! txn_recover "$state_dir" "$destination" "$(mods_save_dir "$destination")"; then
            log_error "An interrupted harness transaction needs recovery before syncing."
            exit "$HARNESS_EXIT_RECOVERY"
        fi
    fi

    pending="$(mods_pending_get "$destination")"
    legacy_pending="$MODS_LEGACY_SNAPSHOT_DIR/pending"
    if { [ -n "$pending" ] || [ -f "$legacy_pending" ]; } && [ "$FORCE" != 1 ]; then
        log_error "The Mods folder is in test state (a backup is pending)."
        log_error "Run 'scripts/test-mods.sh teardown' first, or use --force to overwrite it."
        exit "$HARNESS_EXIT_LOCKED"
    fi
    if [ "$FORCE" = 1 ] && [ -n "$pending" ]; then
        log_warn "--force: syncing over a pending test state; the backup snapshot is kept but the restore pointer is cleared."
    fi

    sync_all_mods "$destination"
    if [ "$FORCE" = 1 ] && [ -n "$pending" ]; then
        mods_pending_clear "$destination" || true
        rm -f "$state_dir/manual-session" 2>/dev/null || true
    fi
    if [ "$FORCE" = 1 ] && [ -f "$legacy_pending" ]; then
        rm -f "$legacy_pending" 2>/dev/null || true
    fi
    log_success "Sync complete."
}

main "$@"
