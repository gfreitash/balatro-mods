#!/usr/bin/env bash
# Focused ownership-conflict suite for QoL Bundle.
# Installs the higher-priority test fixture alongside QoL Bundle. The fixture
# is intentionally excluded from the normal suite and from release packages.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

exec ./scripts/run-integration-tests.sh --teardown \
    --mods "local:qol-bundle,local:qol-bundle/tests/fixtures/takeover-fixture" \
    riosodu/qol_fixture
