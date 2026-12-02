#!/usr/bin/env bash
# scripts/tests/test-harness.sh
#
# Network-free tests for the one-shot harness: claim, transaction recovery,
# shared backup, legacy migration, run finalizer, multi-pattern and UI launcher.
#
# These tests use scratch Mods/save directories and a fake `steam` binary; they
# never touch the real Balatro folder or launch a game.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
cd "$REPO_ROOT"

export HARNESS_WORKTREE="$REPO_ROOT"
export MODS_TEST_GAME_RUNNING=0
export MODS_TEST_SKIP_POPUP=1
ORIG_PATH="$PATH"

TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/harness-test.XXXXXX")"
cleanup() {
    if [ -n "${HOLDER_PID:-}" ]; then
        kill "$HOLDER_PID" 2>/dev/null || true
        wait "$HOLDER_PID" 2>/dev/null || true
    fi
    rm -rf "$TMP_ROOT"
}
trap cleanup EXIT

total=0
failed=0

check() { # DESC ACTUAL EXPECTED
    total=$((total + 1))
    if [ "$2" != "$3" ]; then
        failed=$((failed + 1))
        echo "FAIL: $1: expected '$3', got '$2'"
    fi
}

check_true() { # DESC COMMAND...
    total=$((total + 1))
    local desc="$1"
    shift
    if ! "$@"; then
        failed=$((failed + 1))
        echo "FAIL: $desc"
    fi
}

expect_rc() { # DESC EXPECTED CMD...
    local desc="$1" expected="$2"
    shift 2
    set +e
    "$@" >/dev/null 2>&1
    local rc=$?
    set -e
    total=$((total + 1))
    if [ "$rc" != "$expected" ]; then
        failed=$((failed + 1))
        echo "FAIL: $desc: expected rc $expected, got $rc"
    fi
}

new_case() { # NAME -> sets CASE_DIR
    CASE_DIR="$TMP_ROOT/$1"
    mkdir -p "$CASE_DIR/Mods" "$CASE_DIR/config" "$CASE_DIR/bin"
    printf 'keep\n' > "$CASE_DIR/Mods/user_mod.txt"
    printf 'cfg\n' > "$CASE_DIR/config/old.txt"
    export MODS_STATE_DIR="$CASE_DIR/.integration-harness"
    export MODS_LEGACY_SNAPSHOT_DIR="$CASE_DIR/legacy"
    export MODS_TEST_DEST="$CASE_DIR/Mods"
}

test_setup_teardown() {
    new_case setup-teardown
    expect_rc "setup succeeds" 0 ./scripts/test-mods.sh setup --dest "$CASE_DIR/Mods" --mods none
    check_true "pending exists after setup" test -f "$MODS_STATE_DIR/pending"
    check "test state removed user mod" "$([ -f "$CASE_DIR/Mods/user_mod.txt" ] && echo yes || echo no)" "no"
    expect_rc "teardown succeeds" 0 ./scripts/test-mods.sh teardown --dest "$CASE_DIR/Mods"
    check "user mod restored" "$(cat "$CASE_DIR/Mods/user_mod.txt")" "keep"
    check "config restored" "$(cat "$CASE_DIR/config/old.txt")" "cfg"
    check "pending cleared" "$([ -f "$MODS_STATE_DIR/pending" ] && echo yes || echo no)" "no"
}

test_setup_rollback() {
    new_case setup-rollback
    set +e
    MODS_TEST_ABORT_AFTER=clean ./scripts/test-mods.sh setup --dest "$CASE_DIR/Mods" --mods none >/dev/null 2>&1
    rc=$?
    set -e
    check "aborted setup rc" "$rc" "1"
    check "rollback restored user mod" "$(cat "$CASE_DIR/Mods/user_mod.txt")" "keep"
    check "rollback cleared pending" "$([ -f "$MODS_STATE_DIR/pending" ] && echo yes || echo no)" "no"
    check "rollback cleared journal" "$([ -f "$MODS_STATE_DIR/txn" ] && echo yes || echo no)" "no"
}

test_claim_live() {
    new_case claim-live
    (
        source scripts/lib/mods.sh
        source scripts/lib/harness-txn.sh
        source scripts/lib/harness-lock.sh
        lock_claim_acquire "$CASE_DIR/Mods" "holder" || exit 9
        sleep 4
        lock_claim_release "$MODS_STATE_DIR" "done"
    ) &
    HOLDER_PID=$!
    sleep 0.5
    expect_rc "live claim refusal" 3 bash -c '
        source scripts/lib/mods.sh
        source scripts/lib/harness-txn.sh
        source scripts/lib/harness-lock.sh
        lock_claim_acquire "$1" "contender"
    ' _ "$CASE_DIR/Mods"
    kill "$HOLDER_PID" 2>/dev/null || true
    wait "$HOLDER_PID" 2>/dev/null || true
    HOLDER_PID=""
}

test_claim_stale() {
    new_case claim-stale
    mkdir -p "$MODS_STATE_DIR"
    {
        echo "version=1"
        echo "pid=999999"
        echo "pid_start=definitely-not-running"
        echo "host=$(hostname -s 2>/dev/null || uname -n)"
        echo "worktree=$REPO_ROOT"
        echo "command=dead"
        echo "run_id=dead-run"
        echo "started_at=2026-01-01T00:00:00-03:00"
        echo "heartbeat=2026-01-01T00:00:00-03:00"
    } > "$MODS_STATE_DIR/claim"
    expect_rc "stale claim reclaimed" 0 bash -c '
        source scripts/lib/mods.sh
        source scripts/lib/harness-txn.sh
        source scripts/lib/harness-lock.sh
        lock_claim_acquire "$1" "after-stale"
        lock_claim_release "$2" "done"
    ' _ "$CASE_DIR/Mods" "$MODS_STATE_DIR"
}

test_txn_recovery() {
    new_case txn-recovery
    expect_rc "setup for recovery" 0 ./scripts/test-mods.sh setup --dest "$CASE_DIR/Mods" --mods none
    backup="$(cat "$MODS_STATE_DIR/pending")"
    # Simulate a crash during the destructive setup phase.
    bash -c '
        set -e
        source scripts/lib/mods.sh
        source scripts/lib/harness-txn.sh
        source scripts/lib/harness-lock.sh
        lock_claim_acquire "$1" "crash-setup"
        txn_begin "$2" setup "$3" "$1" "$4" 0
        txn_phase "$2" backed_up
        txn_phase "$2" installing
        mods_clean "$1"
        lock_claim_release "$2" "simulated crash"
    ' _ "$CASE_DIR/Mods" "$MODS_STATE_DIR" "$backup" "$CASE_DIR"
    check "journal exists after crash" "$([ -f "$MODS_STATE_DIR/txn" ] && echo yes || echo no)" "yes"
    expect_rc "teardown recovers crash" 0 ./scripts/test-mods.sh teardown --dest "$CASE_DIR/Mods"
    check "txn recovery restored user mod" "$(cat "$CASE_DIR/Mods/user_mod.txt")" "keep"
    check "txn recovery cleared journal" "$([ -f "$MODS_STATE_DIR/txn" ] && echo yes || echo no)" "no"
    check "txn recovery cleared pending" "$([ -f "$MODS_STATE_DIR/pending" ] && echo yes || echo no)" "no"
}

test_legacy_migration() {
    new_case legacy
    mkdir -p "$MODS_LEGACY_SNAPSHOT_DIR/20260101-000000/mods" "$MODS_LEGACY_SNAPSHOT_DIR/20260101-000000/config"
    printf 'old\n' > "$MODS_LEGACY_SNAPSHOT_DIR/20260101-000000/mods/old_mod.txt"
    printf 'oldcfg\n' > "$MODS_LEGACY_SNAPSHOT_DIR/20260101-000000/config/oldcfg.txt"
    {
        echo "created_at=2026-01-01T00:00:00-03:00"
        echo "mods_dir=$(readlink -f "$CASE_DIR/Mods")"
        echo "save_dir=$(readlink -f "$CASE_DIR")"
        echo "entries:"
        echo "old_mod.txt"
    } > "$MODS_LEGACY_SNAPSHOT_DIR/20260101-000000/manifest.txt"
    printf '%s\n' "$MODS_LEGACY_SNAPSHOT_DIR/20260101-000000" > "$MODS_LEGACY_SNAPSHOT_DIR/pending"
    expect_rc "setup migrates legacy pending" 0 ./scripts/test-mods.sh setup --dest "$CASE_DIR/Mods" --mods none
    check "legacy pending removed" "$([ -f "$MODS_LEGACY_SNAPSHOT_DIR/pending" ] && echo yes || echo no)" "no"
    check_true "shared pending exists" test -f "$MODS_STATE_DIR/pending"
    expect_rc "teardown restores legacy baseline" 0 ./scripts/test-mods.sh teardown --dest "$CASE_DIR/Mods"
    check "legacy mod restored" "$(cat "$CASE_DIR/Mods/old_mod.txt")" "old"
    check "legacy config restored" "$(cat "$CASE_DIR/config/oldcfg.txt")" "oldcfg"
}

make_fake_steam() { # DIR MODE
    local dir="$1" mode="$2"
    mkdir -p "$dir"
    if [ "$mode" = "simple" ]; then
        cat > "$dir/steam" <<'FAKE'
#!/bin/sh
marker="$MODS_TEST_DEST/integration_runner/run_tests.txt"
token=$(sed -n 's/^token=//p' "$marker" | head -n1)
mkdir -p "$MODS_TEST_DEST/BalatroIntegration/results"
{
  echo "Total: 1"
  echo "Passed: 1"
  echo "Failed: 0"
  echo "test=riosodu/fake_test	pass"
  echo "run_token=$token"
} > "$MODS_TEST_DEST/BalatroIntegration/results/latest.txt"
exit 0
FAKE
    elif [ "$mode" = "nomatch" ]; then
        cat > "$dir/steam" <<'FAKE'
#!/bin/sh
marker="$MODS_TEST_DEST/integration_runner/run_tests.txt"
token=$(sed -n 's/^token=//p' "$marker" | head -n1)
mkdir -p "$MODS_TEST_DEST/BalatroIntegration/results"
printf 'Total: 0\nPassed: 0\nFailed: 0\nno_matches=1\nrun_token=%s\n' "$token" > "$MODS_TEST_DEST/BalatroIntegration/results/latest.txt"
exit 0
FAKE
    elif [ "$mode" = "multi" ]; then
        cat > "$dir/steam" <<'FAKE'
#!/bin/sh
(
  count=0
  while [ "$count" -lt 2 ]; do
    marker="$MODS_TEST_DEST/integration_runner/run_tests.txt"
    if [ ! -f "$marker" ]; then sleep 0.2; continue; fi
    pattern=$(sed -n 's/^pattern=//p' "$marker" | head -n1)
    token=$(sed -n 's/^token=//p' "$marker" | head -n1)
    rm -f "$marker"
    mkdir -p "$MODS_TEST_DEST/BalatroIntegration/results"
    {
      echo "Total: 1"
      echo "Passed: 1"
      echo "Failed: 0"
      echo "test=$pattern	pass"
      echo "run_token=$token"
    } > "$MODS_TEST_DEST/BalatroIntegration/results/latest.txt"
    count=$((count + 1))
  done
) &
exit 0
FAKE
    elif [ "$mode" = "ui" ]; then
        cat > "$dir/steam" <<'FAKE'
#!/bin/sh
touch "$MODS_TEST_GAME_RUNNING_FILE"
marker="$MODS_TEST_DEST/integration_runner/run_tests.txt"
token=$(sed -n 's/^token=//p' "$marker" | head -n1)
mkdir -p "$MODS_TEST_DEST/BalatroIntegration/results"
printf 'Total: 1\nPassed: 1\nFailed: 0\ntest=riosodu/ui\tpass\nrun_token=%s\n' "$token" > "$MODS_TEST_DEST/BalatroIntegration/results/latest.txt"
exit 0
FAKE
    fi
    chmod +x "$dir/steam"
}

test_run_default_teardown() {
    new_case run-default
    make_fake_steam "$CASE_DIR/bin" simple
    export PATH="$CASE_DIR/bin:$PATH"
    export MODS_TEST_LAUNCH_FOREGROUND=1
    expect_rc "default-teardown run succeeds" 0 \
        ./scripts/run-integration-tests.sh --mods none --patterns riosodu
    export PATH="$ORIG_PATH"
    unset MODS_TEST_LAUNCH_FOREGROUND
    check "default teardown restored user mod" "$(cat "$CASE_DIR/Mods/user_mod.txt")" "keep"
    check "default teardown cleared pending" "$([ -f "$MODS_STATE_DIR/pending" ] && echo yes || echo no)" "no"
}

test_run_no_teardown() {
    new_case run-no-teardown
    make_fake_steam "$CASE_DIR/bin" simple
    export PATH="$CASE_DIR/bin:$PATH"
    export MODS_TEST_LAUNCH_FOREGROUND=1
    expect_rc "no-teardown run succeeds" 0 \
        ./scripts/run-integration-tests.sh --mods none --patterns riosodu --no-teardown
    export PATH="$ORIG_PATH"
    unset MODS_TEST_LAUNCH_FOREGROUND
    check "no-teardown leaves test state" "$([ -f "$CASE_DIR/Mods/user_mod.txt" ] && echo yes || echo no)" "no"
    check_true "no-teardown keeps pending" test -f "$MODS_STATE_DIR/pending"
}

test_run_nomatch() {
    new_case run-nomatch
    make_fake_steam "$CASE_DIR/bin" nomatch
    export PATH="$CASE_DIR/bin:$PATH"
    export MODS_TEST_LAUNCH_FOREGROUND=1
    expect_rc "no-match run fails" 1 \
        ./scripts/run-integration-tests.sh --mods none --patterns no/such/test
    export PATH="$ORIG_PATH"
    unset MODS_TEST_LAUNCH_FOREGROUND
    check "no-match still restores baseline" "$(cat "$CASE_DIR/Mods/user_mod.txt")" "keep"
}

test_run_multi_pattern() {
    new_case run-multi
    make_fake_steam "$CASE_DIR/bin" multi
    export PATH="$CASE_DIR/bin:$PATH"
    export MODS_TEST_LAUNCH_FOREGROUND=1
    export MODS_TEST_GAME_GRACE=5
    expect_rc "multi-pattern run succeeds" 0 \
        ./scripts/run-integration-tests.sh --mods none --patterns "riosodu/a,riosodu/b"
    export PATH="$ORIG_PATH"
    unset MODS_TEST_LAUNCH_FOREGROUND MODS_TEST_GAME_GRACE
    check "multi-pattern restored baseline" "$(cat "$CASE_DIR/Mods/user_mod.txt")" "keep"
    check "multi-pattern cleared pending" "$([ -f "$MODS_STATE_DIR/pending" ] && echo yes || echo no)" "no"
}

test_ui_launcher() {
    new_case ui-launcher
    make_fake_steam "$CASE_DIR/bin" ui
    export PATH="$CASE_DIR/bin:$PATH"
    export MODS_TEST_LAUNCH_FOREGROUND=1
    export MODS_TEST_GAME_RUNNING_FILE="$CASE_DIR/game-running"
    expect_rc "UI launcher succeeds" 0 \
        ./scripts/launch-balatro.sh --mods none --patterns riosodu/ui
    export PATH="$ORIG_PATH"
    unset MODS_TEST_LAUNCH_FOREGROUND
    unset MODS_TEST_GAME_RUNNING_FILE
    check_true "manual-session marker exists" test -f "$MODS_STATE_DIR/manual-session"
    check_true "UI pending exists" test -f "$MODS_STATE_DIR/pending"
    rm -f "$CASE_DIR/game-running"
    expect_rc "teardown after UI" 0 ./scripts/test-mods.sh teardown --dest "$CASE_DIR/Mods"
    check "UI teardown restored user mod" "$(cat "$CASE_DIR/Mods/user_mod.txt")" "keep"
}

test_lock_break() {
    new_case lock-break
    (
        source scripts/lib/mods.sh
        source scripts/lib/harness-txn.sh
        source scripts/lib/harness-lock.sh
        lock_claim_acquire "$CASE_DIR/Mods" "holder" || exit 9
        sleep 4
        lock_claim_release "$MODS_STATE_DIR" "done"
    ) &
    HOLDER_PID=$!
    sleep 0.5
    expect_rc "lock break refuses a live claim" 3 \
        ./scripts/test-mods.sh lock break --dest "$CASE_DIR/Mods"
    expect_rc "lock break --force clears a live claim" 0 \
        ./scripts/test-mods.sh lock break --force --dest "$CASE_DIR/Mods"
    check "lock break cleared claim" "$([ -e "$MODS_STATE_DIR/claim" ] && echo yes || echo no)" "no"
    kill "$HOLDER_PID" 2>/dev/null || true
    wait "$HOLDER_PID" 2>/dev/null || true
    HOLDER_PID=""
}

test_sync_guard() {
    new_case sync-guard
    expect_rc "setup for sync guard" 0 ./scripts/test-mods.sh setup --dest "$CASE_DIR/Mods" --mods none
    expect_rc "sync refuses pending state" 3 env MODS_TEST_DEST="$CASE_DIR/Mods" ./sync-mods.sh
    check "sync guard released claim" "$([ -e "$MODS_STATE_DIR/claim" ] && echo yes || echo no)" "no"
}

test_setup_teardown
test_setup_rollback
test_claim_live
test_claim_stale
test_txn_recovery
test_legacy_migration
test_run_default_teardown
test_run_no_teardown
test_run_nomatch
test_run_multi_pattern
test_ui_launcher
test_lock_break
test_sync_guard

echo
if [ "$failed" -gt 0 ]; then
    echo "$failed/$total harness checks FAILED"
    exit 1
fi
echo "All $total harness checks passed."
