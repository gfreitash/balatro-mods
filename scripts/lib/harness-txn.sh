#!/usr/bin/env bash
# scripts/lib/harness-txn.sh
#
# Minimal write-ahead journal for the one-shot harness. One transaction can be
# active at a time because every mutation runs under the transient claim.
#
# Journal shape (state/txn):
#   version=1
#   id=...
#   op=setup|restore
#   phase=prepared|backed_up|installing|installed|committed|applying|applied
#   backup=/abs/path
#   backup_reused=0|1
#   mods_dir=...
#   save_dir=...
#   owner_worktree=...
#   created_at=...
#   updated_at=...
#
# All writes are atomic + fsynced. Recovery is idempotent and is run
# automatically by the entry points after acquiring the claim.

if ! declare -F log_info >/dev/null 2>&1; then
    log_info() { echo "INFO: $*"; }
fi
if ! declare -F log_warn >/dev/null 2>&1; then
    log_warn() { echo "WARN: $*" >&2; }
fi
if ! declare -F log_error >/dev/null 2>&1; then
    log_error() { echo "ERROR: $*" >&2; }
fi

HARNESS_TXN_VERSION="${HARNESS_TXN_VERSION:-1}"

txn_path() { # STATE_DIR
    printf '%s/txn' "$1"
}

txn_exists() { # STATE_DIR
    [ -f "$(txn_path "$1")" ]
}

txn_read() { # STATE_DIR
    local state="$1" file line key value
    file="$(txn_path "$state")"
    TXN_VERSION=""; TXN_ID=""; TXN_OP=""; TXN_PHASE=""
    TXN_BACKUP=""; TXN_BACKUP_REUSED=""; TXN_MODS_DIR=""; TXN_SAVE_DIR=""
    TXN_OWNER_WORKTREE=""; TXN_CREATED_AT=""; TXN_UPDATED_AT=""
    [ -f "$file" ] || return 1
    while IFS= read -r line || [ -n "$line" ]; do
        [ -n "$line" ] || continue
        key="${line%%=*}"
        value="${line#*=}"
        case "$key" in
            version) TXN_VERSION="$value" ;;
            id) TXN_ID="$value" ;;
            op) TXN_OP="$value" ;;
            phase) TXN_PHASE="$value" ;;
            backup) TXN_BACKUP="$value" ;;
            backup_reused) TXN_BACKUP_REUSED="$value" ;;
            mods_dir) TXN_MODS_DIR="$value" ;;
            save_dir) TXN_SAVE_DIR="$value" ;;
            owner_worktree) TXN_OWNER_WORKTREE="$value" ;;
            created_at) TXN_CREATED_AT="$value" ;;
            updated_at) TXN_UPDATED_AT="$value" ;;
        esac
    done < "$file"
    return 0
}

txn_get() { # STATE_DIR KEY
    local state="$1" key="$2" file
    file="$(txn_path "$state")"
    [ -f "$file" ] || return 1
    awk -v k="$key" 'index($0, k "=") == 1 { print substr($0, length(k) + 2); exit }' "$file"
}

# txn_set STATE_DIR KEY VALUE
#   Rewrite one field atomically. The claim guarantees a single writer.
txn_set() { # STATE_DIR KEY VALUE
    local state="$1" key="$2" value="$3" file tmp
    file="$(txn_path "$state")"
    [ -f "$file" ] || return 1
    mkdir -p "$state/tmp" || return 1
    tmp="$(mktemp "$state/tmp/txn.XXXXXX")" || return 1
    if ! awk -v k="$key" -v v="$value" '
        BEGIN { found = 0 }
        index($0, k "=") == 1 { print k "=" v; found = 1; next }
        { print }
        END { if (!found) print k "=" v }
    ' "$file" > "$tmp"; then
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
    harness_fsync_dir "$state" || return 1
    return 0
}

# txn_begin STATE_DIR OP BACKUP MODS_DIR SAVE_DIR [BACKUP_REUSED]
txn_begin() { # STATE_DIR OP BACKUP MODS_DIR SAVE_DIR [REUSED]
    local state="$1" op="$2" backup="$3" mods_dir="$4" save_dir="$5" reused="${6:-0}"
    if txn_exists "$state"; then
        log_error "A harness transaction is already in progress: $(txn_path "$state")"
        return 1
    fi
    mkdir -p "$state/tmp" || return 1
    {
        printf 'version=%s\n' "$HARNESS_TXN_VERSION"
        printf 'id=%s\n' "$(harness_run_id)"
        printf 'op=%s\n' "$op"
        printf 'phase=prepared\n'
        printf 'backup=%s\n' "$backup"
        printf 'backup_reused=%s\n' "$reused"
        printf 'mods_dir=%s\n' "$mods_dir"
        printf 'save_dir=%s\n' "$save_dir"
        printf 'owner_worktree=%s\n' "$(harness_current_worktree)"
        printf 'created_at=%s\n' "$(harness_now)"
        printf 'updated_at=%s\n' "$(harness_now)"
    } | harness_atomic_write "$(txn_path "$state")" || return 1
    harness_sync "$state" || true
    return 0
}

txn_phase() { # STATE_DIR PHASE
    local state="$1" phase="$2"
    txn_set "$state" phase "$phase" || return 1
    txn_set "$state" updated_at "$(harness_now)" || return 1
    harness_sync "$state" || true
    return 0
}

txn_commit() { # STATE_DIR
    txn_phase "$1" committed
}

txn_clear() { # STATE_DIR
    local state="$1"
    rm -f "$(txn_path "$state")" || return 1
    harness_fsync_dir "$state" || true
    return 0
}

# txn_restore_from_backup STATE_DIR MODS_DIR SAVE_DIR BACKUP
#   Replay the idempotent restore and commit. Used by recovery.
txn_restore_from_backup() { # STATE_DIR
    local state="$1" mods_dir="$2" save_dir="$3" backup="$4"
    if ! declare -F mods_restore_apply >/dev/null 2>&1; then
        log_error "txn: mods_restore_apply is not available"
        return 1
    fi
    if [ -z "$backup" ] || [ ! -d "$backup/mods" ]; then
        log_error "txn: restore backup is missing or incomplete: ${backup:-<empty>}"
        return 1
    fi
    if ! mods_restore_apply "$mods_dir" "$save_dir" "$backup"; then
        log_error "txn: restore failed for $backup"
        return 1
    fi
    txn_phase "$state" committed || return 1
    if declare -F mods_pending_clear >/dev/null 2>&1; then
        mods_pending_clear "$mods_dir" || true
    fi
    rm -f "$state/manual-session" 2>/dev/null || true
    txn_clear "$state" || return 1
    return 0
}

# txn_recover STATE_DIR MODS_DIR SAVE_DIR [--force]
#   Complete or roll back an interrupted transaction. Returns:
#     0 recovered / nothing to do
#     1 malformed state
#     5 recovery required and not safe without --force
txn_recover() { # STATE_DIR MODS_DIR SAVE_DIR [--force]
    local state="$1" mods_dir="$2" save_dir="$3" force=0
    shift 3 || true
    while [ $# -gt 0 ]; do
        case "$1" in
            --force) force=1; shift ;;
            *) shift ;;
        esac
    done

    if ! txn_exists "$state"; then
        return 0
    fi
    if ! txn_read "$state"; then
        if [ "$force" = 1 ]; then
            log_warn "Removing an unreadable harness transaction (--force)."
            txn_clear "$state" || return 1
            return 0
        fi
        log_error "Harness transaction is unreadable: $(txn_path "$state")"
        return 5
    fi
    case "${TXN_VERSION:-}" in
        ''|*[!0-9]*)
            if [ "$force" = 1 ]; then
                log_warn "Removing a transaction with an invalid version (--force)."
                txn_clear "$state" || return 1
                return 0
            fi
            log_error "Harness transaction has an invalid version: '${TXN_VERSION:-}'"
            return 5
            ;;
    esac
    if [ "$TXN_VERSION" -gt "$HARNESS_TXN_VERSION" ]; then
        if [ "$force" = 1 ]; then
            log_warn "Removing a newer-schema transaction (--force)."
            txn_clear "$state" || return 1
            return 0
        fi
        log_error "Harness transaction schema v$TXN_VERSION is newer than this script (v$HARNESS_TXN_VERSION)."
        return 5
    fi

    local backup="${TXN_BACKUP:-}"
    local pending
    pending="$(mods_pending_get "$mods_dir" 2>/dev/null || true)"

    log_info "Recovering interrupted harness transaction: op=${TXN_OP:-?} phase=${TXN_PHASE:-?}"
    harness_history_append "$state" "recover op=${TXN_OP:-?} phase=${TXN_PHASE:-?} backup=${backup:-none}" || true

    case "${TXN_OP:-}:${TXN_PHASE:-}" in
        setup:prepared)
            txn_clear "$state" || return 1
            log_success "Recovered: setup had not started writing the Mods folder."
            return 0
            ;;
        setup:backed_up)
            if [ "${TXN_BACKUP_REUSED:-0}" = "1" ]; then
                txn_clear "$state" || return 1
                log_success "Recovered: existing backup preserved; Mods folder was untouched."
                return 0
            fi
            if [ -n "$backup" ] && [ "$pending" = "$backup" ]; then
                mods_pending_clear "$mods_dir" || true
            fi
            if [ -n "$backup" ] && [ -d "$backup" ]; then
                rm -rf "$backup" || true
                harness_fsync_dir "$(dirname "$backup")" || true
            fi
            txn_clear "$state" || return 1
            log_success "Recovered: discarded the unused setup backup; Mods folder was untouched."
            return 0
            ;;
        setup:installing|setup:installed|setup:error)
            if [ -z "$backup" ] || [ ! -d "$backup/mods" ]; then
                if [ "$force" = 1 ]; then
                    log_warn "Setup backup is missing; abandoning the transaction (--force). Mods may be partial."
                    txn_clear "$state" || return 1
                    return 0
                fi
                log_error "Setup backup is missing; cannot roll back safely: ${backup:-<empty>}"
                log_error "Use --force only if the Mods folder is disposable."
                return 5
            fi
            if ! txn_restore_from_backup "$state" "$mods_dir" "$save_dir" "$backup"; then
                return 5
            fi
            log_success "Recovered: rolled back the interrupted setup to the pre-run state."
            return 0
            ;;
        setup:committed)
            txn_clear "$state" || return 1
            log_success "Recovered: setup had committed; journal cleared."
            return 0
            ;;
        restore:prepared|restore:applying|restore:applied|restore:error)
            if [ -z "$backup" ] || [ ! -d "$backup/mods" ]; then
                if [ "$force" = 1 ]; then
                    log_warn "Restore backup is missing; abandoning the transaction (--force). Mods may be partial."
                    txn_clear "$state" || return 1
                    return 0
                fi
                log_error "Restore backup is missing; cannot finish teardown: ${backup:-<empty>}"
                log_error "Use --force only if the Mods folder is disposable."
                return 5
            fi
            if ! txn_restore_from_backup "$state" "$mods_dir" "$save_dir" "$backup"; then
                return 5
            fi
            log_success "Recovered: finished the interrupted restore."
            return 0
            ;;
        restore:committed)
            if declare -F mods_pending_clear >/dev/null 2>&1; then
                mods_pending_clear "$mods_dir" || true
            fi
            rm -f "$state/manual-session" 2>/dev/null || true
            txn_clear "$state" || return 1
            log_success "Recovered: restore had committed; journal cleared."
            return 0
            ;;
        *)
            if [ "$force" = 1 ]; then
                log_warn "Unknown transaction state '${TXN_OP:-?}:${TXN_PHASE:-?}'; clearing it (--force)."
                txn_clear "$state" || return 1
                return 0
            fi
            log_error "Unknown transaction state: op='${TXN_OP:-}' phase='${TXN_PHASE:-}'"
            return 5
            ;;
    esac
}
