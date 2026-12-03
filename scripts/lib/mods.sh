#!/usr/bin/env bash
# scripts/lib/mods.sh
#
# Shared mod setup/teardown library for the integration test harness.
#
# Sourced by scripts/run-integration-tests.sh, scripts/test-mods.sh,
# scripts/launch-balatro.sh, sync-mods.sh and setup-libs.sh. Provides:
#   - mod spec parsing (local / thunderstore / github / github-release)
#   - cache-first fetching under lib/mods-cache/ (gitignored)
#   - a clean Mods-folder setup: back up what will be wiped (Mods entries +
#     the save dir's config/), wipe everything managed, install exactly the
#     declared mods + harness infra
#   - teardown: restore the backup exactly (Mods entries + config/)
#
# Design notes:
#   - "Clean start" is a setup invariant: every launch begins by wiping all
#     managed entries (everything except lovely/) and installing the declared
#     set, so crashed or failed runs cannot poison the next one.
#   - The backup is reuse-or-create: while a restore is pending, later setups
#     reuse it instead of overwriting it with test-built state.
#   - Backups, pending state and the write-ahead journal live in the shared
#     <save_dir>/.integration-harness/ directory (outside Mods/).
#   - Nothing outside the Mods folder, the save dir's config/ and the harness
#     state directory is touched.
#   - No side effects on source.

# --- logging fallbacks (callers usually define colored versions) -------------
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

# --- constants ---------------------------------------------------------------
MODS_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODS_REPO_ROOT="$(cd "$MODS_LIB_DIR/../.." && pwd)"
MODS_CACHE_DIR="${MODS_CACHE_DIR:-$MODS_REPO_ROOT/lib/mods-cache}"
MODS_SNAPSHOTS_KEEP="${MODS_SNAPSHOTS_KEEP:-3}"
MODS_LEGACY_SNAPSHOT_DIR="${MODS_LEGACY_SNAPSHOT_DIR:-$MODS_REPO_ROOT/lib/mod_folder_snapshots}"

# shellcheck source=harness-state.sh
source "$MODS_LIB_DIR/harness-state.sh"

# Set by the entry points after acquiring the transient claim. Low-level tests
# may set MODS_ALLOW_UNLOCKED=1 instead.
MODS_LOCK_HELD="${MODS_LOCK_HELD:-0}"

# Behavior switches (set by callers before calling into the library).
MODS_OFFLINE="${MODS_OFFLINE:-0}"
MODS_REFRESH="${MODS_REFRESH:-0}"
MODS_DRY_RUN="${MODS_DRY_RUN:-0}"

# --- small helpers -----------------------------------------------------------

mods_sanitize() { # VALUE -> filesystem-safe token
    printf '%s' "$1" | sed 's/[^A-Za-z0-9._-]/_/g'
}

mods_determine_destination() { # echoes the Balatro Mods directory (or nothing)
    local link_path="$MODS_REPO_ROOT/lib/mod_folder"
    local default_mods_path="$HOME/.steam/steam/steamapps/compatdata/2379780/pfx/drive_c/users/steamuser/AppData/Roaming/Balatro/Mods"

    if [ -L "$link_path" ]; then
        readlink -f "$link_path"
    elif [ -d "$default_mods_path" ]; then
        echo "$default_mods_path"
    else
        echo ""
    fi
}

mods_save_dir() { # MODS_DIR -> echoes the Balatro save dir (parent of Mods)
    local resolved
    resolved="$(readlink -f "$1")"
    dirname "$resolved"
}

mods_state_dir() { # MODS_DIR
    harness_state_dir "$1"
}

mods_snapshot_dir() { # MODS_DIR
    printf '%s/snapshots' "$(mods_state_dir "$1")"
}

mods_pending_file() { # MODS_DIR
    printf '%s/pending' "$(mods_state_dir "$1")"
}

mods_tmp_dir() { # MODS_DIR
    printf '%s/tmp' "$(mods_state_dir "$1")"
}

# mods_require_lock
#   Destructive library operations must run under the transient claim. Tests
#   can set MODS_ALLOW_UNLOCKED=1 for scratch exercise.
mods_require_lock() {
    if [ "${MODS_LOCK_HELD:-0}" = "1" ] || [ "${MODS_ALLOW_UNLOCKED:-0}" = "1" ]; then
        return 0
    fi
    log_error "Refusing to modify the Mods folder without the harness claim."
    return 1
}

mods_default_specs() { # echoes the default content-mod specs, one per line
    find "$MODS_REPO_ROOT" -maxdepth 2 -name "smods.json" ! -path '*/_common/*' ! -path '*/lib/*' -exec dirname {} \; \
        | sed "s|^$MODS_REPO_ROOT/||" \
        | sort \
        | sed 's|^|local:|'
}

mods_metadata_file() { # DIR -> path to smods.json/touch-mode.json, or nothing
    local dir="$1" file
    for file in smods.json touch-mode.json; do
        if [ -f "$dir/$file" ]; then
            printf '%s' "$dir/$file"
            return 0
        fi
    done
    return 1
}

mods_manifest_name() { # DIR -> destination folder name (manifest .name or basename)
    local dir="$1" name=""
    if [ -f "$dir/manifest.json" ]; then
        name="$(jq -r '.name // empty' "$dir/manifest.json" 2>/dev/null || true)"
    elif [ -f "$dir/touch-mode.json" ]; then
        name="$(jq -r '.name // .display_name // empty' "$dir/touch-mode.json" 2>/dev/null || true)"
        name="$(mods_sanitize "$name")"
    fi
    if [ -z "$name" ]; then
        name="$(basename "$dir")"
    fi
    printf '%s' "$name"
}

# --- spec parsing ------------------------------------------------------------
# Grammar:
#   local:<dir>
#   thunderstore:<ns>-<name>[@<version>]
#   github:<owner>/<repo>[@<ref>][::<subdir>]
#   github-release:<owner>/<repo>@<tag>#<asset>
#
# mods_spec_parse SPEC
#   Fills MODS_SPEC_SCHEME + scheme fields; returns 1 and sets MODS_SPEC_ERROR
#   on invalid input. Fields are cleared first.
mods_spec_parse() {
    local raw="$1"
    MODS_SPEC_RAW="$raw"
    MODS_SPEC_ERROR=""
    MODS_SPEC_SCHEME=""
    MODS_SPEC_LOCAL_DIR=""
    MODS_SPEC_TS_NS=""; MODS_SPEC_TS_NAME=""; MODS_SPEC_TS_VERSION=""
    MODS_SPEC_GH_OWNER=""; MODS_SPEC_GH_REPO=""; MODS_SPEC_GH_REF=""; MODS_SPEC_GH_SUBDIR=""
    MODS_SPEC_GHR_OWNER=""; MODS_SPEC_GHR_REPO=""; MODS_SPEC_GHR_TAG=""; MODS_SPEC_GHR_ASSET=""

    if [[ "$raw" != *:* || "$raw" == :* ]]; then
        MODS_SPEC_ERROR="missing '<scheme>:' prefix"
        return 1
    fi
    MODS_SPEC_SCHEME="${raw%%:*}"
    local rest="${raw#*:}"
    [ -n "$rest" ] || { MODS_SPEC_ERROR="empty spec after '<scheme>:'"; return 1; }

    case "$MODS_SPEC_SCHEME" in
        local)
            MODS_SPEC_LOCAL_DIR="$rest"
            ;;
        thunderstore)
            local namepart="$rest" version=""
            if [[ "$rest" == *@* ]]; then
                namepart="${rest%@*}"
                version="${rest##*@}"
                [ -n "$version" ] || { MODS_SPEC_ERROR="empty version after '@'"; return 1; }
            fi
            if [[ "$namepart" != *-* ]]; then
                MODS_SPEC_ERROR="expected '<namespace>-<name>'"
                return 1
            fi
            MODS_SPEC_TS_NS="${namepart%%-*}"
            MODS_SPEC_TS_NAME="${namepart#*-}"
            if ! [[ "$MODS_SPEC_TS_NS" =~ ^[A-Za-z0-9_]+$ && "$MODS_SPEC_TS_NAME" =~ ^[A-Za-z0-9_]+$ ]]; then
                MODS_SPEC_ERROR="namespace/name may only contain letters, digits and '_'"
                return 1
            fi
            MODS_SPEC_TS_VERSION="$version"
            ;;
        github)
            local repo_part="$rest"
            if [[ "$repo_part" == *"::"* ]]; then
                MODS_SPEC_GH_SUBDIR="${repo_part##*::}"
                repo_part="${repo_part%%::*}"
                MODS_SPEC_GH_SUBDIR="${MODS_SPEC_GH_SUBDIR%/}"
                [ -n "$MODS_SPEC_GH_SUBDIR" ] || { MODS_SPEC_ERROR="empty subdir after '::'"; return 1; }
                if [[ "$MODS_SPEC_GH_SUBDIR" == /* || "$MODS_SPEC_GH_SUBDIR" == *..* ]]; then
                    MODS_SPEC_ERROR="subdir must be relative and must not contain '..'"
                    return 1
                fi
            fi
            if [[ "$repo_part" == *@* ]]; then
                MODS_SPEC_GH_REF="${repo_part##*@}"
                repo_part="${repo_part%@*}"
                [ -n "$MODS_SPEC_GH_REF" ] || { MODS_SPEC_ERROR="empty ref after '@'"; return 1; }
            fi
            if [[ "$repo_part" != */* ]]; then
                MODS_SPEC_ERROR="expected '<owner>/<repo>'"
                return 1
            fi
            MODS_SPEC_GH_OWNER="${repo_part%%/*}"
            MODS_SPEC_GH_REPO="${repo_part#*/}"
            if [[ -z "$MODS_SPEC_GH_OWNER" || -z "$MODS_SPEC_GH_REPO" || "$MODS_SPEC_GH_REPO" == */* ]]; then
                MODS_SPEC_ERROR="expected exactly '<owner>/<repo>'"
                return 1
            fi
            ;;
        github-release)
            if [[ "$rest" != *"#"* ]]; then
                MODS_SPEC_ERROR="expected '<owner>/<repo>@<tag>#<asset>' (missing '#<asset>')"
                return 1
            fi
            MODS_SPEC_GHR_ASSET="${rest##*#}"
            local repo_tag="${rest%%#*}"
            [ -n "$MODS_SPEC_GHR_ASSET" ] || { MODS_SPEC_ERROR="empty asset after '#'"; return 1; }
            if [[ "$repo_tag" != *@* ]]; then
                MODS_SPEC_ERROR="expected '<owner>/<repo>@<tag>' (missing '@<tag>')"
                return 1
            fi
            MODS_SPEC_GHR_TAG="${repo_tag##*@}"
            repo_tag="${repo_tag%@*}"
            [ -n "$MODS_SPEC_GHR_TAG" ] || { MODS_SPEC_ERROR="empty tag after '@'"; return 1; }
            if [[ "$repo_tag" != */* ]]; then
                MODS_SPEC_ERROR="expected '<owner>/<repo>'"
                return 1
            fi
            MODS_SPEC_GHR_OWNER="${repo_tag%%/*}"
            MODS_SPEC_GHR_REPO="${repo_tag#*/}"
            if [[ -z "$MODS_SPEC_GHR_OWNER" || -z "$MODS_SPEC_GHR_REPO" || "$MODS_SPEC_GHR_REPO" == */* ]]; then
                MODS_SPEC_ERROR="expected exactly '<owner>/<repo>'"
                return 1
            fi
            ;;
        *)
            MODS_SPEC_ERROR="unknown scheme '$MODS_SPEC_SCHEME' (expected local, thunderstore, github or github-release)"
            return 1
            ;;
    esac
    return 0
}

# --- fetching (cache-first) --------------------------------------------------

mods_ts_pkg_dir() {
    printf '%s/thunderstore/%s-%s' "$MODS_CACHE_DIR" "$MODS_SPEC_TS_NS" "$MODS_SPEC_TS_NAME"
}

# Resolves the version to install (pinned or latest); sets MODS_TS_VERSION.
mods_ts_resolve_version() {
    MODS_TS_VERSION=""
    if [ -n "$MODS_SPEC_TS_VERSION" ]; then
        MODS_TS_VERSION="$MODS_SPEC_TS_VERSION"
        return 0
    fi
    local pkg_dir latest_file version=""
    pkg_dir="$(mods_ts_pkg_dir)"
    latest_file="$pkg_dir/latest.json"

    if [ "$MODS_OFFLINE" != 1 ]; then
        version="$(curl -fsSL --retry 2 "https://thunderstore.io/api/experimental/package/$MODS_SPEC_TS_NS/$MODS_SPEC_TS_NAME/" 2>/dev/null \
            | jq -r '.latest.version_number // empty' 2>/dev/null || true)"
    fi
    if [ -n "$version" ]; then
        if [ "$MODS_DRY_RUN" != 1 ]; then
            mkdir -p "$pkg_dir"
            printf '{"version":"%s","resolved_at":"%s"}\n' "$version" "$(date -Iseconds)" > "$latest_file"
        fi
        MODS_TS_VERSION="$version"
        return 0
    fi
    if [ -f "$latest_file" ]; then
        [ "$MODS_OFFLINE" = 1 ] || log_warn "Could not reach Thunderstore; using cached latest version for $MODS_SPEC_TS_NS-$MODS_SPEC_TS_NAME"
        MODS_TS_VERSION="$(jq -r '.version' "$latest_file")"
        return 0
    fi
    MODS_SPEC_ERROR="could not resolve the latest version for $MODS_SPEC_TS_NS-$MODS_SPEC_TS_NAME"
    return 1
}

# Ensures the resolved version is extracted in the cache; sets MODS_TS_FETCH_DIR.
mods_ts_fetch() {
    local version target
    mods_ts_resolve_version || return 1
    version="$MODS_TS_VERSION"
    target="$(mods_ts_pkg_dir)/$version"

    if [ "$MODS_REFRESH" != 1 ] && [ -f "$target/manifest.json" ]; then
        MODS_TS_FETCH_DIR="$target"
        return 0
    fi
    if [ "$MODS_OFFLINE" = 1 ]; then
        MODS_SPEC_ERROR="offline: $MODS_SPEC_TS_NS-$MODS_SPEC_TS_NAME@$version is not cached"
        return 1
    fi

    log_info "Fetching thunderstore:$MODS_SPEC_TS_NS-$MODS_SPEC_TS_NAME@$version..."
    local url="https://thunderstore.io/package/download/$MODS_SPEC_TS_NS/$MODS_SPEC_TS_NAME/$version/"
    local tmp
    tmp="$(mktemp -d "${TMPDIR:-/tmp}/mods-fetch.XXXXXX")"
    if ! curl -fsSL --retry 3 -o "$tmp/pkg.zip" "$url"; then
        rm -rf "$tmp"
        MODS_SPEC_ERROR="download failed: $url"
        return 1
    fi
    mkdir -p "$tmp/extract"
    if ! unzip -oq "$tmp/pkg.zip" -d "$tmp/extract"; then
        rm -rf "$tmp"
        MODS_SPEC_ERROR="unzip failed for $url"
        return 1
    fi
    if [ ! -f "$tmp/extract/manifest.json" ]; then
        rm -rf "$tmp"
        MODS_SPEC_ERROR="package has no manifest.json: $url"
        return 1
    fi
    local got
    got="$(jq -r '.version_number // .version // empty' "$tmp/extract/manifest.json" 2>/dev/null || true)"
    if [ -n "$got" ] && [ "$got" != "$version" ]; then
        rm -rf "$tmp"
        MODS_SPEC_ERROR="version mismatch for $MODS_SPEC_TS_NS-$MODS_SPEC_TS_NAME: expected $version, got $got"
        return 1
    fi
    rm -rf "$target"
    mkdir -p "$target"
    cp -a "$tmp/extract/." "$target/"
    rm -rf "$tmp"
    MODS_TS_FETCH_DIR="$target"
    return 0
}

mods_gh_repo_dir() {
    printf '%s/github/%s-%s' "$MODS_CACHE_DIR" "$MODS_SPEC_GH_OWNER" "$MODS_SPEC_GH_REPO"
}

mods_gh_api() { # PATH
    local url="https://api.github.com$1"
    if [ -n "${GITHUB_TOKEN:-}" ]; then
        curl -fsSL -H "Accept: application/vnd.github+json" -H "Authorization: Bearer $GITHUB_TOKEN" "$url"
    else
        curl -fsSL -H "Accept: application/vnd.github+json" "$url"
    fi
}

# Resolves the ref (or default branch) to a commit SHA; sets MODS_GH_SHA.
mods_gh_resolve_sha() {
    local repo_dir ref ref_file
    MODS_GH_SHA=""
    repo_dir="$(mods_gh_repo_dir)"
    ref="${MODS_SPEC_GH_REF:-HEAD}"
    ref_file="$repo_dir/refs/$(mods_sanitize "$ref")"

    if [ "$MODS_OFFLINE" = 1 ]; then
        if [ -f "$ref_file" ]; then
            MODS_GH_SHA="$(cat "$ref_file")"
            return 0
        fi
        MODS_SPEC_ERROR="offline: no cached resolution for $MODS_SPEC_GH_OWNER/$MODS_SPEC_GH_REPO@$ref"
        return 1
    fi
    if [ "$MODS_REFRESH" != 1 ] && [ -f "$ref_file" ]; then
        MODS_GH_SHA="$(cat "$ref_file")"
        return 0
    fi

    local sha
    sha="$(mods_gh_api "/repos/$MODS_SPEC_GH_OWNER/$MODS_SPEC_GH_REPO/commits/$ref" 2>/dev/null \
        | jq -r '.sha // empty' 2>/dev/null || true)"
    if [ -z "$sha" ]; then
        if [ -f "$ref_file" ]; then
            log_warn "Could not resolve $MODS_SPEC_GH_OWNER/$MODS_SPEC_GH_REPO@$ref on GitHub; using cached $(cat "$ref_file")"
            MODS_GH_SHA="$(cat "$ref_file")"
            return 0
        fi
        MODS_SPEC_ERROR="could not resolve $MODS_SPEC_GH_OWNER/$MODS_SPEC_GH_REPO@$ref (check the repo/ref and GITHUB_TOKEN)"
        return 1
    fi
    if [ "$MODS_DRY_RUN" != 1 ]; then
        mkdir -p "$repo_dir/refs"
        printf '%s\n' "$sha" > "$ref_file"
    fi
    MODS_GH_SHA="$sha"
    return 0
}

# Ensures the repo snapshot for the resolved SHA is extracted; sets MODS_GH_SNAPSHOT.
mods_gh_fetch() {
    local sha repo_dir snapshot
    MODS_GH_SNAPSHOT=""
    mods_gh_resolve_sha || return 1
    sha="$MODS_GH_SHA"
    repo_dir="$(mods_gh_repo_dir)"
    snapshot="$repo_dir/$sha"

    if [ "$MODS_REFRESH" != 1 ] && [ -d "$snapshot" ] && [ -n "$(ls -A "$snapshot" 2>/dev/null)" ]; then
        MODS_GH_SNAPSHOT="$snapshot"
        return 0
    fi
    if [ "$MODS_OFFLINE" = 1 ]; then
        MODS_SPEC_ERROR="offline: github:$MODS_SPEC_GH_OWNER/$MODS_SPEC_GH_REPO@$sha is not cached"
        return 1
    fi

    log_info "Fetching github:$MODS_SPEC_GH_OWNER/$MODS_SPEC_GH_REPO@$sha..."
    local url="https://codeload.github.com/$MODS_SPEC_GH_OWNER/$MODS_SPEC_GH_REPO/zip/$sha"
    local tmp
    tmp="$(mktemp -d "${TMPDIR:-/tmp}/mods-fetch.XXXXXX")"
    if ! curl -fsSL --retry 3 -o "$tmp/repo.zip" "$url"; then
        rm -rf "$tmp"
        MODS_SPEC_ERROR="download failed: $url"
        return 1
    fi
    mkdir -p "$tmp/extract"
    if ! unzip -oq "$tmp/repo.zip" -d "$tmp/extract"; then
        rm -rf "$tmp"
        MODS_SPEC_ERROR="unzip failed for $url"
        return 1
    fi
    local top
    top="$(find "$tmp/extract" -mindepth 1 -maxdepth 1 -type d -print -quit)"
    if [ -z "$top" ]; then
        rm -rf "$tmp"
        MODS_SPEC_ERROR="unexpected archive layout: $url"
        return 1
    fi
    rm -rf "$snapshot"
    mkdir -p "$snapshot"
    cp -a "$top/." "$snapshot/"
    rm -rf "$tmp"
    MODS_GH_SNAPSHOT="$snapshot"
    return 0
}

mods_ghr_dir() {
    printf '%s/github-release/%s-%s/%s/%s' "$MODS_CACHE_DIR" "$MODS_SPEC_GHR_OWNER" "$MODS_SPEC_GHR_REPO" \
        "$(mods_sanitize "$MODS_SPEC_GHR_TAG")" "$(mods_sanitize "$MODS_SPEC_GHR_ASSET")"
}

# Ensures the release asset is extracted; sets MODS_GHR_FETCH_DIR.
mods_ghr_fetch() {
    local dir
    MODS_GHR_FETCH_DIR=""
    dir="$(mods_ghr_dir)"
    if [ "$MODS_REFRESH" != 1 ] && [ -f "$dir/manifest.json" ]; then
        MODS_GHR_FETCH_DIR="$dir"
        return 0
    fi
    if [ "$MODS_OFFLINE" = 1 ]; then
        MODS_SPEC_ERROR="offline: github-release:$MODS_SPEC_GHR_OWNER/$MODS_SPEC_GHR_REPO@$MODS_SPEC_GHR_TAG#$MODS_SPEC_GHR_ASSET is not cached"
        return 1
    fi

    log_info "Fetching github-release:$MODS_SPEC_GHR_OWNER/$MODS_SPEC_GHR_REPO@$MODS_SPEC_GHR_TAG#$MODS_SPEC_GHR_ASSET..."
    local url="https://github.com/$MODS_SPEC_GHR_OWNER/$MODS_SPEC_GHR_REPO/releases/download/$MODS_SPEC_GHR_TAG/$MODS_SPEC_GHR_ASSET"
    local tmp
    tmp="$(mktemp -d "${TMPDIR:-/tmp}/mods-fetch.XXXXXX")"
    if ! curl -fsSL --retry 3 -o "$tmp/asset.zip" "$url"; then
        rm -rf "$tmp"
        MODS_SPEC_ERROR="download failed: $url (available assets: https://github.com/$MODS_SPEC_GHR_OWNER/$MODS_SPEC_GHR_REPO/releases/tag/$MODS_SPEC_GHR_TAG)"
        return 1
    fi
    mkdir -p "$tmp/extract"
    if ! unzip -oq "$tmp/asset.zip" -d "$tmp/extract"; then
        rm -rf "$tmp"
        MODS_SPEC_ERROR="unzip failed for $url"
        return 1
    fi
    rm -rf "$dir"
    mkdir -p "$dir"
    cp -a "$tmp/extract/." "$dir/"
    rm -rf "$tmp"
    MODS_GHR_FETCH_DIR="$dir"
    return 0
}

# --- resolution --------------------------------------------------------------
# mods_resolve_spec SPEC
#   Fetches/resolves the spec. Sets:
#     MODS_RESOLVED_SRC       directory to install from
#     MODS_RESOLVED_ROOT      repo root for _common bundling ("" = none)
#     MODS_RESOLVED_DEST      destination folder name
#     MODS_RESOLVED_CACHE_HIT 1 when no network fetch was needed
#   With MODS_DRY_RUN=1 nothing is downloaded or written; cache state is
#   reported via MODS_RESOLVED_CACHE_HIT.
#   Returns 1 with MODS_SPEC_ERROR set on failure.
mods_resolve_spec() {
    local spec="$1"
    MODS_SPEC_ERROR=""
    MODS_RESOLVED_SRC=""
    MODS_RESOLVED_ROOT=""
    MODS_RESOLVED_DEST=""
    MODS_RESOLVED_CACHE_HIT=0

    mods_spec_parse "$spec" || return 1
    local dry="$MODS_DRY_RUN"

    case "$MODS_SPEC_SCHEME" in
        local)
            MODS_RESOLVED_SRC="$(mods_local_dir)"
            if [ ! -d "$MODS_RESOLVED_SRC" ]; then
                MODS_SPEC_ERROR="local dir not found: $MODS_RESOLVED_SRC"
                return 1
            fi
            if ! mods_metadata_file "$MODS_RESOLVED_SRC" >/dev/null; then
                MODS_SPEC_ERROR="local dir has no smods.json or touch-mode.json: $MODS_RESOLVED_SRC"
                return 1
            fi
            MODS_RESOLVED_ROOT="$(dirname "$MODS_RESOLVED_SRC")"
            MODS_RESOLVED_DEST="$(mods_manifest_name "$MODS_RESOLVED_SRC")"
            MODS_RESOLVED_CACHE_HIT=1
            ;;
        thunderstore)
            local cache_dir
            mods_ts_resolve_version || return 1
            local version="$MODS_TS_VERSION"
            cache_dir="$(mods_ts_pkg_dir)/$version"
            if [ "$dry" = 1 ]; then
                MODS_RESOLVED_SRC="$cache_dir"
                if [ -f "$cache_dir/manifest.json" ]; then
                    MODS_RESOLVED_CACHE_HIT=1
                    MODS_RESOLVED_DEST="$(mods_manifest_name "$cache_dir")"
                else
                    MODS_RESOLVED_DEST="(from manifest after fetch)"
                fi
                return 0
            fi
            mods_ts_fetch || return 1
            MODS_RESOLVED_SRC="$MODS_TS_FETCH_DIR"
            MODS_RESOLVED_ROOT=""
            MODS_RESOLVED_DEST="$(mods_manifest_name "$MODS_RESOLVED_SRC")"
            MODS_RESOLVED_CACHE_HIT=1
            ;;
        github)
            local sha repo_dir snapshot src
            mods_gh_resolve_sha || return 1
            sha="$MODS_GH_SHA"
            repo_dir="$(mods_gh_repo_dir)"
            snapshot="$repo_dir/$sha"
            if [ "$dry" = 1 ]; then
                src="$snapshot"
                [ -n "$MODS_SPEC_GH_SUBDIR" ] && src="$snapshot/$MODS_SPEC_GH_SUBDIR"
                MODS_RESOLVED_SRC="$src"
                if mods_metadata_file "$src" >/dev/null; then
                    MODS_RESOLVED_CACHE_HIT=1
                    MODS_RESOLVED_DEST="$(mods_manifest_name "$src")"
                else
                    MODS_RESOLVED_DEST="(from manifest after fetch)"
                fi
                return 0
            fi
            mods_gh_fetch || return 1
            snapshot="$MODS_GH_SNAPSHOT"
            src="$snapshot"
            if [ -n "$MODS_SPEC_GH_SUBDIR" ]; then
                if [ ! -d "$snapshot/$MODS_SPEC_GH_SUBDIR" ]; then
                    MODS_SPEC_ERROR="subdir '$MODS_SPEC_GH_SUBDIR' not found in $MODS_SPEC_GH_OWNER/$MODS_SPEC_GH_REPO@$sha"
                    return 1
                fi
                src="$snapshot/$MODS_SPEC_GH_SUBDIR"
            fi
            if ! mods_metadata_file "$src" >/dev/null; then
                MODS_SPEC_ERROR="no smods.json or touch-mode.json in github source '$spec'"
                return 1
            fi
            MODS_RESOLVED_SRC="$src"
            MODS_RESOLVED_ROOT="$snapshot"
            MODS_RESOLVED_DEST="$(mods_manifest_name "$src")"
            MODS_RESOLVED_CACHE_HIT=1
            ;;
        github-release)
            local dir
            dir="$(mods_ghr_dir)"
            if [ "$dry" = 1 ]; then
                MODS_RESOLVED_SRC="$dir"
                if [ -f "$dir/manifest.json" ]; then
                    MODS_RESOLVED_CACHE_HIT=1
                    MODS_RESOLVED_DEST="$(mods_manifest_name "$dir")"
                else
                    MODS_RESOLVED_DEST="(from manifest after fetch)"
                fi
                return 0
            fi
            mods_ghr_fetch || return 1
            MODS_RESOLVED_SRC="$MODS_GHR_FETCH_DIR"
            if ! mods_metadata_file "$MODS_RESOLVED_SRC" >/dev/null; then
                MODS_SPEC_ERROR="no smods.json or touch-mode.json in github-release asset '$spec'"
                return 1
            fi
            MODS_RESOLVED_ROOT=""
            MODS_RESOLVED_DEST="$(mods_manifest_name "$MODS_RESOLVED_SRC")"
            MODS_RESOLVED_CACHE_HIT=1
            ;;
    esac
    return 0
}

mods_local_dir() { # echoes the absolute local source dir
    if [[ "$MODS_SPEC_LOCAL_DIR" == /* ]]; then
        printf '%s' "$MODS_SPEC_LOCAL_DIR"
    else
        printf '%s/%s' "$MODS_REPO_ROOT" "$MODS_SPEC_LOCAL_DIR"
    fi
}

# Public helper: fetch a spec into the cache without installing it.
# Sets MODS_RESOLVED_* (see mods_resolve_spec). Used by setup-libs.sh.
mods_fetch_spec() {
    MODS_DRY_RUN=0
    mods_resolve_spec "$1" || return 1
    return 0
}

# --- install -----------------------------------------------------------------

mods_bundle_common() { # REPO_ROOT DEST_DIR
    local root="$1" dest="$2"
    if [ -z "$root" ] || [ ! -d "$root/_common" ]; then
        return 0
    fi
    rsync -a --delete "$root/_common/" "$dest/common/"
    if [ -d "$root/_common/lovely" ]; then
        mkdir -p "$dest/lovely"
        local f
        for f in "$root/_common/lovely/"*.toml; do
            [ -f "$f" ] || continue
            cp "$f" "$dest/lovely/common_$(basename "$f")"
        done
    fi
    return 0
}

mods_install_resolved() { # MODS_DIR  (uses MODS_RESOLVED_*)
    local mods_dir="$1"
    local dest="$mods_dir/$MODS_RESOLVED_DEST"
    rsync -a --delete --exclude='*.tmp' "$MODS_RESOLVED_SRC/" "$dest/" || return 1
    mods_bundle_common "$MODS_RESOLVED_ROOT" "$dest" || return 1
    return 0
}

mods_install_infra() { # MODS_DIR
    local mods_dir="$1"
    if [ ! -d "$MODS_REPO_ROOT/lib/smods" ]; then
        log_error "Steamodded not found at lib/smods. Run ./setup-libs.sh first."
        return 1
    fi
    rsync -a --delete "$MODS_REPO_ROOT/lib/smods/" "$mods_dir/smods/" || return 1
    if [ ! -d "$MODS_REPO_ROOT/lib/BalatroIntegration" ]; then
        log_error "BalatroIntegration not found at lib/BalatroIntegration. Run ./setup-libs.sh first."
        return 1
    fi
    rsync -a --delete --exclude='.git' --exclude='results' "$MODS_REPO_ROOT/lib/BalatroIntegration/" "$mods_dir/BalatroIntegration/" || return 1
    rsync -a --delete "$MODS_REPO_ROOT/tools/integration-runner/" "$mods_dir/integration_runner/" || return 1
    return 0
}

# --- backup / restore --------------------------------------------------------

mods_guard_destination() { # MODS_DIR
    local mods_dir="$1"
    if [ -z "$mods_dir" ] || [ ! -d "$mods_dir" ]; then
        log_error "Mods folder not found: '$mods_dir'"
        return 1
    fi
    local resolved
    resolved="$(readlink -f "$mods_dir")"
    if [ "$resolved" = "/" ] || [ "$resolved" = "$HOME" ] || [ "$resolved" = "$MODS_REPO_ROOT" ]; then
        log_error "Refusing to manage suspicious path: $resolved"
        return 1
    fi
    if [ "$(basename "$resolved")" != "Mods" ] && [ "${MODS_ALLOW_NONSTD_DEST:-0}" != 1 ]; then
        log_error "Refusing to manage '$resolved' (basename is not 'Mods'); set MODS_ALLOW_NONSTD_DEST=1 to override"
        return 1
    fi
    return 0
}

mods_guard_save_dir() { # SAVE_DIR
    local save_dir="$1" resolved
    if [ -z "$save_dir" ]; then
        log_error "Refusing to manage an empty save dir"
        return 1
    fi
    resolved="$(readlink -f "$save_dir" 2>/dev/null || printf '%s' "$save_dir")"
    if [ "$resolved" = "/" ] || [ "$resolved" = "$HOME" ] || [ "$resolved" = "$MODS_REPO_ROOT" ]; then
        log_error "Refusing to manage config/ under suspicious path: $resolved"
        return 1
    fi
    return 0
}

mods_backup_manifest_get() { # BACKUP_DIR KEY
    local backup="$1" key="$2"
    [ -f "$backup/manifest.txt" ] || return 1
    awk -v k="$key" 'index($0, k "=") == 1 { print substr($0, length(k) + 2); exit }' "$backup/manifest.txt"
}

mods_backup_target_matches() { # BACKUP_DIR MODS_DIR
    local backup="$1" mods_dir="$2" want got
    want="$(mods_backup_manifest_get "$backup" mods_dir || true)"
    got="$(readlink -f "$mods_dir")"
    if [ -z "$want" ]; then
        log_warn "Backup $backup has no recorded mods_dir; assuming it matches $got."
        return 0
    fi
    want="$(readlink -f "$want" 2>/dev/null || printf '%s' "$want")"
    if [ "$want" != "$got" ]; then
        log_error "Backup $backup belongs to '$want', not '$got'."
        return 1
    fi
    return 0
}

mods_backup_save_matches() { # BACKUP_DIR SAVE_DIR
    local backup="$1" save_dir="$2" want got
    want="$(mods_backup_manifest_get "$backup" save_dir || true)"
    got="$(readlink -f "$save_dir")"
    if [ -z "$want" ]; then
        return 0
    fi
    want="$(readlink -f "$want" 2>/dev/null || printf '%s' "$want")"
    if [ "$want" != "$got" ]; then
        log_error "Backup $backup belongs to save dir '$want', not '$got'."
        return 1
    fi
    return 0
}

# mods_backup_create_atomic MODS_DIR SAVE_DIR SPECS...
#   Copy the current Mods entries + save config into a staged directory, write
#   the manifest, sync the tree, and atomically rename it into snapshots/.
#   Echoes the backup path. The caller records it in `pending` and the journal.
mods_backup_create_atomic() { # MODS_DIR SAVE_DIR SPECS...
    local mods_dir="$1" save_dir="$2"
    shift 2
    local state staging target joined="" spec entry base
    mods_require_lock || return 1
    mods_guard_destination "$mods_dir" || return 1
    mods_guard_save_dir "$save_dir" || return 1
    state="$(mods_state_dir "$mods_dir")"
    harness_state_init "$mods_dir" || return 1

    staging="$(mktemp -d "$state/tmp/backup.XXXXXX")" || return 1
    if ! mkdir -p "$staging/mods"; then
        rm -rf "$staging"
        return 1
    fi
    while IFS= read -r -d '' entry; do
        base="$(basename "$entry")"
        [ "$base" = "lovely" ] && continue
        rm -rf "$staging/mods/$base"
        if ! cp -a "$entry" "$staging/mods/$base"; then
            log_error "Could not back up $entry"
            rm -rf "$staging"
            return 1
        fi
    done < <(find "$mods_dir" -mindepth 1 -maxdepth 1 -print0)

    if [ -d "$save_dir/config" ]; then
        if ! cp -a "$save_dir/config" "$staging/config"; then
            log_error "Could not back up $save_dir/config"
            rm -rf "$staging"
            return 1
        fi
    fi

    for spec in "$@"; do
        joined="${joined:+$joined,}$spec"
    done
    {
        echo "version=1"
        echo "created_at=$(harness_now)"
        echo "mods_dir=$(readlink -f "$mods_dir")"
        echo "save_dir=$(readlink -f "$save_dir")"
        echo "owner_worktree=$(harness_current_worktree)"
        echo "owner_host=$(harness_host)"
        echo "specs=$joined"
        echo "entries:"
        (cd "$staging/mods" && find . -mindepth 1 -maxdepth 1 | sed 's|^\./||' | sort)
    } > "$staging/manifest.txt" || {
        log_error "Could not write the backup manifest"
        rm -rf "$staging"
        return 1
    }

    # The backup must be durable before any destructive write can start.
    if ! harness_sync "$staging"; then
        log_error "Could not sync the staged backup"
        rm -rf "$staging"
        return 1
    fi

    target="$state/snapshots/$(date +%Y%m%d-%H%M%S)-$$"
    if [ -e "$target" ]; then
        target="${target}-${RANDOM}"
    fi
    if ! mv "$staging" "$target"; then
        log_error "Could not publish the backup to $target"
        rm -rf "$staging"
        return 1
    fi
    harness_fsync_dir "$(dirname "$target")" || true
    harness_sync "$state" || true
    printf '%s' "$target"
    return 0
}

mods_clean() { # MODS_DIR
    local mods_dir="$1"
    mods_require_lock || return 1
    mods_guard_destination "$mods_dir" || return 1
    find "$mods_dir" -mindepth 1 -maxdepth 1 ! -name lovely -exec rm -rf {} + || return 1
    return 0
}

# mods_restore_apply MODS_DIR SAVE_DIR BACKUP_DIR
#   Idempotent restore body, without starting/committing a journal. Used by
#   recovery and by mods_restore.
mods_restore_apply() { # MODS_DIR SAVE_DIR BACKUP_DIR
    local mods_dir="$1" save_dir="$2" backup="$3"
    mods_require_lock || return 1
    if [ -z "$backup" ] || [ ! -d "$backup" ] || [ ! -d "$backup/mods" ]; then
        log_error "Backup not found or incomplete: ${backup:-<empty>}"
        return 1
    fi
    mods_guard_destination "$mods_dir" || return 1
    mods_guard_save_dir "$save_dir" || return 1
    mods_backup_target_matches "$backup" "$mods_dir" || return 1
    mods_backup_save_matches "$backup" "$save_dir" || return 1
    mods_clean "$mods_dir" || return 1
    if ! cp -a "$backup/mods/." "$mods_dir/"; then
        log_error "Failed to restore Mods entries from $backup"
        return 1
    fi
    if [ -d "$backup/config" ]; then
        rm -rf "$save_dir/config"
        if ! cp -a "$backup/config" "$save_dir/config"; then
            log_error "Failed to restore config from $backup"
            return 1
        fi
    else
        rm -rf "$save_dir/config"
    fi
    harness_sync "$mods_dir" || true
    harness_sync "$save_dir" || true
    return 0
}

# mods_restore MODS_DIR SAVE_DIR BACKUP_DIR
#   Transactional teardown. Keeps pending + journal on failure.
mods_restore() { # MODS_DIR SAVE_DIR BACKUP_DIR
    local mods_dir="$1" save_dir="$2" backup="$3" state
    mods_require_lock || return 1
    state="$(mods_state_dir "$mods_dir")"
    harness_state_init "$mods_dir" || return 1
    if ! declare -F txn_begin >/dev/null 2>&1 || ! declare -F txn_restore_from_backup >/dev/null 2>&1; then
        log_error "Harness transaction library is not loaded"
        return 1
    fi
    if ! txn_begin "$state" restore "$backup" "$mods_dir" "$save_dir" 0; then
        return 1
    fi
    if ! txn_phase "$state" applying; then
        return 1
    fi
    if ! txn_restore_from_backup "$state" "$mods_dir" "$save_dir" "$backup"; then
        log_error "Restore failed; backup and journal kept for recovery."
        return 1
    fi
    harness_history_append "$state" "restore committed backup=$backup" || true
    return 0
}

# --- pending backup / session stamp -----------------------------------------

mods_pending_get() { # MODS_DIR
    local file
    file="$(mods_pending_file "$1")"
    if [ -f "$file" ]; then
        head -n1 "$file"
    fi
}

mods_pending_set() { # MODS_DIR BACKUP_DIR
    local mods_dir="$1" backup="$2" state
    state="$(mods_state_dir "$mods_dir")"
    harness_state_init "$mods_dir" || return 1
    printf '%s\n' "$backup" | harness_atomic_write "$state/pending" || return 1
    harness_sync "$state" || true
    return 0
}

mods_pending_clear() { # MODS_DIR
    local mods_dir="$1" state
    state="$(mods_state_dir "$mods_dir")"
    rm -f "$state/pending" || return 1
    harness_fsync_dir "$state" || true
    return 0
}

mods_pending_valid() { # MODS_DIR BACKUP_DIR
    local mods_dir="$1" backup="$2"
    [ -n "$backup" ] || return 1
    [ -d "$backup" ] || return 1
    [ -d "$backup/mods" ] || return 1
    [ -f "$backup/manifest.txt" ] || return 1
    mods_backup_target_matches "$backup" "$mods_dir" || return 1
    mods_backup_save_matches "$backup" "$(mods_save_dir "$mods_dir")" || return 1
}

mods_prune_snapshots() { # MODS_DIR
    local mods_dir="$1" state snapshots pending txn_backup dir count=0
    state="$(mods_state_dir "$mods_dir")"
    snapshots="$state/snapshots"
    [ -d "$snapshots" ] || return 0
    pending="$(mods_pending_get "$mods_dir")"
    txn_backup=""
    if declare -F txn_read >/dev/null 2>&1 && txn_read "$state"; then
        txn_backup="${TXN_BACKUP:-}"
    fi
    while IFS= read -r -d '' dir; do
        [ -n "$dir" ] || continue
        # Newest snapshot names sort last; reverse the order.
        [ -n "$pending" ] && [ "$dir" = "$pending" ] && continue
        [ -n "$txn_backup" ] && [ "$dir" = "$txn_backup" ] && continue
        count=$((count + 1))
        if [ "$count" -gt "$MODS_SNAPSHOTS_KEEP" ]; then
            rm -rf "$dir" || true
        fi
    done < <(find "$snapshots" -mindepth 1 -maxdepth 1 -type d -print0 2>/dev/null | sort -zr)
    harness_fsync_dir "$snapshots" || true
    # Crash leftovers in tmp/ are safe to discard after a day; the claim
    # prevents pruning an active staging directory.
    if [ -d "$state/tmp" ]; then
        find "$state/tmp" -mindepth 1 -maxdepth 1 -mmin +1440 -exec rm -rf {} + 2>/dev/null || true
    fi
    harness_history_rotate "$state" || true
    return 0
}

# mods_migrate_legacy_state MODS_DIR
#   One-time import of lib/mod_folder_snapshots/pending into the shared state.
#   Old snapshot directories are left in place.
mods_migrate_legacy_state() { # MODS_DIR
    local mods_dir="$1" state legacy_root legacy_pending backup target base
    state="$(mods_state_dir "$mods_dir")"
    harness_state_init "$mods_dir" || return 1
    [ -f "$state/pending" ] && return 0
    legacy_root="$MODS_LEGACY_SNAPSHOT_DIR"
    legacy_pending="$legacy_root/pending"
    [ -f "$legacy_pending" ] || return 0
    backup="$(head -n1 "$legacy_pending" 2>/dev/null || true)"
    [ -n "$backup" ] || return 0
    if [[ "$backup" != /* ]]; then
        backup="$legacy_root/$backup"
    fi
    if [ ! -d "$backup/mods" ]; then
        log_warn "Legacy pending backup is missing or incomplete: $backup"
        return 0
    fi
    base="legacy-$(basename "$backup")-$$"
    target="$state/snapshots/$base"
    if [ -e "$target" ]; then
        target="${target}-${RANDOM}"
    fi
    if ! cp -a "$backup" "$target"; then
        log_error "Could not migrate legacy backup $backup"
        rm -rf "$target"
        return 1
    fi
    harness_sync "$target" || true
    mods_pending_set "$mods_dir" "$target" || return 1
    rm -f "$legacy_pending" || true
    harness_fsync_dir "$legacy_root" || true
    log_warn "Migrated legacy pending backup to $target"
    return 0
}

mods_session_stamp_write() { # MODS_DIR SAVE_DIR BACKUP PB_FLAG SF_FLAG JD_FLAG SPECS...
    local mods_dir="$1" save_dir="$2" backup="$3" pb="$4" sf="$5" jd="$6"
    shift 6
    local joined="" s
    for s in "$@"; do
        joined="${joined:+$joined,}$s"
    done
    mkdir -p "$mods_dir/integration_runner"
    {
        echo "launched_at=$(harness_now)"
        echo "mods_dir=$mods_dir"
        echo "save_dir=$save_dir"
        echo "backup=$backup"
        echo "pb=$pb"
        echo "sf=$sf"
        echo "jd=$jd"
        echo "mods=$joined"
        echo "worktree=$(harness_current_worktree)"
        echo "run_id=${HARNESS_RUN_ID:-}"
        echo "host=$(harness_host)"
    } > "$mods_dir/integration_runner/session.txt"
}


# --- setup / teardown --------------------------------------------------------

mods_setup_rollback() {
    [ "${MODS_ROLLED_BACK:-0}" = 1 ] && return 0
    MODS_ROLLED_BACK=1
    local mods_dir="${MODS_MODS_DIR:-${1:-}}" save_dir="${MODS_SAVE_DIR:-}" state backup
    state="$(mods_state_dir "$mods_dir" 2>/dev/null || true)"
    backup="${MODS_BACKUP_DIR:-}"
    if [ -z "$backup" ] && [ -n "$state" ] && declare -F txn_read >/dev/null 2>&1 && txn_read "$state"; then
        backup="${TXN_BACKUP:-}"
    fi
    log_warn "Setup failed — rolling back to the pre-run state..."
    if [ -n "$backup" ] && mods_restore_apply "$mods_dir" "$save_dir" "$backup"; then
        mods_pending_clear "$mods_dir" || true
        if [ -n "$state" ] && declare -F txn_clear >/dev/null 2>&1; then
            txn_clear "$state" || true
        fi
        log_success "Pre-run state restored from $backup"
        MODS_SETUP_IN_PROGRESS=0
        return 0
    fi
    MODS_SETUP_IN_PROGRESS=0
    log_error "Rollback restore failed; the backup and journal were kept for recovery."
    return 1
}

# mods_setup MODS_DIR SAVE_DIR SPECS...
#   Resolves + fetches all specs (Mods folder untouched), creates or reuses the
#   pending backup, then wipes and installs infra + specs. All destructive work
#   is journaled. On success sets MODS_BACKUP_DIR / MODS_PENDING_REUSED.
mods_setup() {
    local mods_dir="$1" save_dir="$2"
    shift 2
    local -a specs=("$@")
    local state pending backup reused=0
    mods_require_lock || return 1
    mods_guard_destination "$mods_dir" || return 1
    state="$(mods_state_dir "$mods_dir")"
    harness_state_init "$mods_dir" || return 1
    mods_migrate_legacy_state "$mods_dir" || return 1

    if ! declare -F txn_begin >/dev/null 2>&1; then
        log_error "Harness transaction library is not loaded"
        return 1
    fi
    if txn_exists "$state"; then
        log_error "An interrupted harness transaction exists; recovery must run before setup."
        return 1
    fi

    MODS_MODS_DIR="$mods_dir"
    MODS_SAVE_DIR="$save_dir"
    MODS_ROLLED_BACK=0
    MODS_SETUP_IN_PROGRESS=0

    # Phase 1: resolve + fetch (Mods folder untouched).
    MODS_PHASE=fetch
    local -a srcs=() roots=() dests=()
    local spec
    for spec in "${specs[@]}"; do
        if ! mods_resolve_spec "$spec"; then
            log_error "Spec '$spec': $MODS_SPEC_ERROR"
            return 1
        fi
        local dest="$MODS_RESOLVED_DEST" existing
        for existing in "${dests[@]}"; do
            if [ "$existing" = "$dest" ]; then
                log_error "Spec '$spec': destination '$dest' collides with another spec"
                return 1
            fi
        done
        case "$dest" in
            smods|BalatroIntegration|integration_runner|lovely)
                log_error "Spec '$spec': destination '$dest' is reserved for harness infrastructure"
                return 1
                ;;
        esac
        srcs+=("$MODS_RESOLVED_SRC")
        roots+=("$MODS_RESOLVED_ROOT")
        dests+=("$dest")
        log_info "Resolved $spec -> Mods/$dest"
    done

    # Phase 2: backup (reuse-or-create; never overwrite an active pending backup).
    MODS_PHASE=backup
    pending="$(mods_pending_get "$mods_dir")"
    if [ -n "$pending" ] && mods_pending_valid "$mods_dir" "$pending"; then
        backup="$pending"
        reused=1
        log_info "Reusing pending backup from a previous setup: $pending"
    else
        if [ -n "$pending" ]; then
            log_warn "Ignoring invalid pending backup: $pending"
        fi
        backup="$(mods_backup_create_atomic "$mods_dir" "$save_dir" "${specs[@]}")" || {
            log_error "Backup failed; aborting before touching the Mods folder."
            return 1
        }
        mods_pending_set "$mods_dir" "$backup" || return 1
        log_info "Backed up the current Mods folder and configs to $backup"
    fi
    MODS_BACKUP_DIR="$backup"
    MODS_PENDING_REUSED="$reused"

    if ! txn_begin "$state" setup "$backup" "$mods_dir" "$save_dir" "$reused"; then
        log_error "Could not start the setup journal."
        return 1
    fi
    if ! txn_phase "$state" backed_up; then
        return 1
    fi
    MODS_SETUP_IN_PROGRESS=1
    if ! txn_phase "$state" installing; then
        mods_setup_rollback
        return 1
    fi

    # Phase 3: destructive (clean + install). The `installing` marker is
    # durable before this point, so a crash always has a backup to roll back to.
    MODS_PHASE=destructive
    if ! mods_clean "$mods_dir"; then
        mods_setup_rollback
        return 1
    fi
    if [ "${MODS_TEST_ABORT_AFTER:-}" = "clean" ]; then
        log_warn "(test hook) aborting after clean"
        mods_setup_rollback
        return 1
    fi
    if ! mods_install_infra "$mods_dir"; then
        mods_setup_rollback
        return 1
    fi
    local i
    for i in "${!specs[@]}"; do
        MODS_RESOLVED_SRC="${srcs[$i]}"
        MODS_RESOLVED_ROOT="${roots[$i]}"
        MODS_RESOLVED_DEST="${dests[$i]}"
        if ! mods_install_resolved "$mods_dir"; then
            log_error "Failed to install '${specs[$i]}'"
            mods_setup_rollback
            return 1
        fi
        log_info "Installed ${specs[$i]} -> Mods/${dests[$i]}"
    done

    mods_session_stamp_write "$mods_dir" "$save_dir" "$backup" "${MODS_PB_FLAG:-0}" "${MODS_SF_FLAG:-0}" "${MODS_JD_FLAG:-0}" "${specs[@]}" || {
        log_error "Could not write the session stamp"
        mods_setup_rollback
        return 1
    }
    harness_sync "$mods_dir" || true
    harness_sync "$save_dir" || true
    if ! txn_phase "$state" installed; then
        mods_setup_rollback
        return 1
    fi
    if ! txn_phase "$state" committed; then
        mods_setup_rollback
        return 1
    fi
    txn_clear "$state" || return 1
    MODS_SETUP_IN_PROGRESS=0
    MODS_PHASE=done
    return 0
}

# mods_plan MODS_DIR SAVE_DIR SPECS...
#   Prints what mods_setup would do; writes nothing (network reads only).
mods_plan() {
    local mods_dir="$1" save_dir="$2"
    shift 2
    local -a specs=("$@")
    local rc=0 state

    state="$(mods_state_dir "$mods_dir")"
    echo "target:   $mods_dir"
    echo "save:     $save_dir"
    echo "state:    $state"
    echo "infra:    smods (lib/smods) -> Mods/smods"
    echo "          BalatroIntegration (lib/BalatroIntegration) -> Mods/BalatroIntegration"
    echo "          integration_runner -> Mods/integration_runner"

    local spec label
    for spec in "${specs[@]}"; do
        MODS_DRY_RUN=1
        if ! mods_resolve_spec "$spec"; then
            echo "mods:     $spec -> ERROR: $MODS_SPEC_ERROR"
            rc=1
            continue
        fi
        if [ "$MODS_SPEC_SCHEME" = "local" ]; then
            label="rsync from tree"
        elif [ "${MODS_RESOLVED_CACHE_HIT:-0}" = 1 ]; then
            label="cache HIT"
        else
            label="cache MISS; would fetch"
        fi
        echo "mods:     $spec -> Mods/$MODS_RESOLVED_DEST ($label)"
    done
    MODS_DRY_RUN=0

    local wipe="" entry
    while IFS= read -r -d '' entry; do
        [ "$(basename "$entry")" = "lovely" ] && continue
        wipe="${wipe:+$wipe, }$(basename "$entry")"
    done < <(find "$mods_dir" -mindepth 1 -maxdepth 1 -print0 2>/dev/null)
    echo "wipe:     ${wipe:-<nothing>}"
    echo "preserve: lovely/"

    local pending
    pending="$(mods_pending_get "$mods_dir")"
    if [ -n "$pending" ] && mods_pending_valid "$mods_dir" "$pending"; then
        echo "backup:   reuse pending $pending"
    elif [ -n "$pending" ]; then
        echo "backup:   pending is invalid and would be replaced: $pending"
    else
        echo "backup:   would create $state/snapshots/<timestamp>/ (Mods entries + save config/)"
    fi
    echo "teardown: run-integration-tests restores by default; test-mods teardown is explicit"
    return "$rc"
}
