#!/bin/bash

# Runs the integration suite against the package as PUBLISHED, which is the one
# thing the suite in ../Tests cannot check: it builds this working tree, so it
# stays green through a tag that never landed, a product a consumer cannot name,
# or a build plugin that only ever ran for us.
#
#   ./scripts/run.sh
#   SDK_LOCAL_PATH=.. ./scripts/run.sh    # verify this suite before a tag exists
#
# Two conditions make a run meaningless rather than failing, and each one skips
# with a reason instead:
#
#   1. Nothing published satisfies the declared range. SwiftPM resolves a
#      version from a git TAG, so before the first release there is no artifact.
#   2. A tier's staging key is missing or EMPTY. The unauthenticated tests still
#      run, and each tier without a key skips from inside the suite, so the skip
#      and its reason land in the test output rather than only here.
#
# Swift runs natively when the toolchain is present and inside the official
# image otherwise, so a dev box with no Swift and a CI container both use this
# one entry point.

set -euo pipefail

cd "$(dirname "$0")/.."

PACKAGE_URL="https://github.com/vpndetection-io/sdk-swift.git"
# Mirrors the range in Package.swift. Both are read by hand rather than parsed:
# a manifest is Swift, and the gate has to run before anything is built.
RANGE_LOW="6.3.0"
RANGE_HIGH="7.0.0"

IMAGE="${SWIFT_IMAGE:-swift:6.3}"
LOCAL_PATH="${SDK_LOCAL_PATH:-}"

function main() {
    local versions=""
    if [ -n "$LOCAL_PATH" ] ; then
        echo "==> LOCAL: building against $LOCAL_PATH, NOT the published package."
        echo "==> This verifies the suite, and proves nothing about a release."
    else
        versions="$(published_versions)"
        if [ -z "$versions" ] ; then
            skip "no ${RANGE_LOW} <= tag < ${RANGE_HIGH} exists at ${PACKAGE_URL}," \
                "so there is no published artifact to test"
            return 0
        fi
        echo "==> ${PACKAGE_URL} publishes ${versions//$'\n'/, } within [${RANGE_LOW}, ${RANGE_HIGH})"
        assert_range_admits_latest "$versions"
    fi

    report_tiers

    # Both removed so every run resolves the range afresh. A kept Package.resolved
    # would pin whatever the first run happened to pick, and the daily run would
    # stop noticing new releases.
    rm -f Package.resolved
    rm -rf .build

    swift_run package resolve
    if [ -z "$LOCAL_PATH" ] ; then
        assert_resolved_from_git "$versions"
    fi
    swift_run test
}

# `git ls-remote` reads the same tags SwiftPM resolves from, so the range is
# evaluated against exactly what a consumer would get. A repo with no matching
# tag, one with no tags at all and one GitHub doesn't hold mean the same thing
# here. A query that failed means none of them, so it fails the run.
function published_versions() {
    local refs tag
    if ! refs="$(GIT_TERMINAL_PROMPT=0 LC_ALL=C git ls-remote "$PACKAGE_URL" 2>&1)" ; then
        # GitHub answers for a repository it doesn't hold by asking who you are,
        # or, when told, with "not found".
        if grep -qE "could not read Username for 'https://github\.com'|repository '.*' not found" <<< "$refs" ; then
            return 0
        fi
        echo "FAILED: could not read the tags of ${PACKAGE_URL}: ${refs}" >&2
        exit 1
    fi
    # git reads a page with no newline that answers 200, a block page's say, as a
    # repository with no refs, where a real one lists at least its HEAD.
    if ! grep -qE '^[0-9a-f]{40}' <<< "$refs" ; then
        echo "FAILED: ${PACKAGE_URL} listed no ref at all, so what it publishes is unknown" >&2
        exit 1
    fi
    # Not a pipeline: a `while` whose last iteration skips a tag exits non-zero,
    # which `set -e` would read as the lookup itself having failed.
    while read -r tag ; do
        if [ -n "$tag" ] && in_range "$tag" ; then
            echo "$tag"
        fi
    done < <(printf '%s\n' "$refs" | sed -n 's#.*refs/tags/v\{0,1\}\([0-9]\+\.[0-9]\+\.[0-9]\+\)$#\1#p')
    return 0
}

function in_range() {
    local tag="$1"
    local lowest highest
    lowest="$(printf '%s\n%s\n' "$tag" "$RANGE_LOW" | sort -V | head -1)"
    highest="$(printf '%s\n%s\n' "$tag" "$RANGE_HIGH" | sort -V | head -1)"
    [ "$lowest" = "$RANGE_LOW" ] && [ "$highest" = "$tag" ] && [ "$tag" != "$RANGE_HIGH" ]
}

# The range has to admit the NEWEST tag, not merely some tag. A stale range still
# matches the last release inside it, so the skip above never fires and the
# suite exercises a client from a major behind, reporting whatever the API has
# changed since as a broken API - eleven of twelve suites sat like that on
# 2026-09-13. An EMPTY match is the skip; this is the failure.
function assert_range_admits_latest() {
    local versions="$1" latest
    latest="$(git ls-remote --tags --refs "$PACKAGE_URL" 2>/dev/null \
        | sed -n 's#.*refs/tags/v\{0,1\}\([0-9]\+\.[0-9]\+\.[0-9]\+\)$#\1#p' | sort -V | tail -1)"
    if ! printf '%s\n' "$versions" | grep -qx "$latest" ; then
        echo "FAILED: [${RANGE_LOW}, ${RANGE_HIGH}) does not admit the newest published ${latest}," \
            "so the suite would test $(printf '%s\n' "$versions" | sort -V | tail -1) instead." \
            "Bump RANGE_LOW/RANGE_HIGH here and the range in Package.swift." >&2
        exit 1
    fi
}

# The suite is worthless if SwiftPM built a local checkout instead, and that
# failure is silent: every test passes, against the wrong code. A path
# dependency is never pinned, so an entry naming the remote at a published
# version is the proof that the resolver went to the network, and the pin's
# commit has to be the one the remote tags as that version: Package.resolved
# records a mirror in SwiftPM's configuration under the original URL, with
# whatever commit the mirror tagged.
function assert_resolved_from_git() {
    local versions="$1" pin resolved revision tagged
    # Whitespace-stripped and matched as one string rather than parsed: the
    # official Swift image carries no python, jq or any other JSON reader, and
    # SwiftPM writes the pins with its keys in a fixed order.
    pin="$(tr -d ' \n' < Package.resolved \
        | grep -o "\"location\":\"${PACKAGE_URL}\",\"state\":{[^}]*}" || true)"
    resolved="$(sed -n 's/.*"version":"\([^"]*\)".*/\1/p' <<< "$pin")"
    revision="$(sed -n 's/.*"revision":"\([^"]*\)".*/\1/p' <<< "$pin")"
    if [ -z "$resolved" ] ; then
        echo "FAILED: Package.resolved pins no version of ${PACKAGE_URL}," \
            "so the tests would run against something other than the release" >&2
        exit 1
    fi
    if ! printf '%s\n' "$versions" | grep -qx "$resolved" ; then
        echo "FAILED: resolved ${resolved}, which is not one of ${versions//$'\n'/, }" >&2
        exit 1
    fi
    # Every line naming the tag, with or without its `v`: an annotated tag's own
    # line names the tag object and its peeled `^{}` line the commit.
    tagged="$(git ls-remote --tags "$PACKAGE_URL" 2>/dev/null \
        | grep -E "refs/tags/v?${resolved//./\\.}(\^\{\})?$" | cut -f1 || true)"
    if [ -z "$revision" ] || ! grep -qx "$revision" <<< "$tagged" ; then
        echo "FAILED: resolved ${resolved} at ${revision:-no commit}, which is not the commit" \
            "${PACKAGE_URL} tags as ${resolved}" >&2
        exit 1
    fi
    echo "==> resolved sdk-swift ${resolved} from ${PACKAGE_URL} at ${revision}, the commit it tags"
}

# Names only, never values: these logs are public.
function report_tiers() {
    local present=() absent=()
    for secret in VPNDETECTION_STAGING_KEY_FREE VPNDETECTION_STAGING_KEY_STARTER \
        VPNDETECTION_STAGING_KEY_SCALE VPNDETECTION_STAGING_KEY_MAX ; do
        # Empty counts as absent: CI interpolates a secret that does not exist to
        # an empty string, so the variable is SET and a plain unset check never
        # fires, while an empty key is sent as no key at all.
        if [ -n "${!secret:-}" ] ; then
            present+=("$secret")
        else
            absent+=("$secret")
        fi
    done
    echo "==> tiers with a key: ${present[*]:-none}"
    if [ "${#absent[@]}" -gt 0 ] ; then
        notice "no staging key for ${absent[*]}: those tiers skip from inside the suite"
    fi
}

function swift_run() {
    echo "==> swift $*"
    if command -v swift >/dev/null 2>&1 ; then
        if [ -n "$LOCAL_PATH" ] ; then
            VPNDETECTION_SDK_LOCAL_PATH="$(local_checkout)" swift "$@"
        else
            swift "$@"
        fi
        return 0
    fi
    # The scratch path stays inside the container and goes with it, so a run
    # leaves no build behind in the checkout or on disk.
    local args=(
        --rm -v "$PWD:/pkg" -w /pkg
        -e VPNDETECTION_STAGING_KEY_FREE -e VPNDETECTION_STAGING_KEY_STARTER
        -e VPNDETECTION_STAGING_KEY_SCALE -e VPNDETECTION_STAGING_KEY_MAX
    )
    if [ -n "$LOCAL_PATH" ] ; then
        args+=(-v "$(cd "$LOCAL_PATH" && pwd):/sdk-swift" -e VPNDETECTION_SDK_LOCAL_PATH=/sdk-swift)
    fi
    docker run "${args[@]}" "$IMAGE" swift "$@" --scratch-path /build
}

# SwiftPM takes a local package's identity from its DIRECTORY NAME, and the
# manifest names the product against `sdk-swift`, so a checkout in a directory
# called anything else does not resolve at all. Under docker the mount point
# settles it; natively, a symlink does.
function local_checkout() {
    local target
    target="$(cd "$LOCAL_PATH" && pwd)"
    if [ "$(basename "$target")" = "sdk-swift" ] ; then
        echo "$target"
        return 0
    fi
    local link="${TMPDIR:-/tmp}/vpndetection-sdk-swift-$$/sdk-swift"
    mkdir -p "$(dirname "$link")"
    ln -sfn "$target" "$link"
    echo "$link"
}

function skip() {
    echo "==> SKIPPED: $*"
    notice "Integration suite skipped: $*"
}

# Surfaced on the workflow run itself, so a skip is visible without opening the
# log and reading to the end of it.
function notice() {
    if [ "${GITHUB_ACTIONS:-}" = "true" ] ; then
        echo "::notice title=Integration::$*"
    fi
}

main "$@"
