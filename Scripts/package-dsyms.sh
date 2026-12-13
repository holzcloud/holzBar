#!/bin/bash
#
# SPDX-FileCopyrightText: 2026 holzcloud
# SPDX-License-Identifier: GPL-3.0-only
#
# Packages the debug symbols of a release build of holzBar.
#
# The shipped app is stripped, so a crash report names addresses only. The dSYMs of the app and of
# the helper framework NowPlayingRemote.framework turn them back into function names and source
# lines. A dSYM is useful only for the very build it was made with, so each one must have the same
# UUID and architecture as the binary in the built app; a missing or foreign dSYM fails.
#
# Usage: Scripts/package-dsyms.sh PRODUCTS ZIP
#
# PRODUCTS is a Release products folder with holzBar.app, holzBar.app.dSYM and
# NowPlayingRemote.framework.dSYM. ZIP is the archive to write; it must not exist yet.
#
# Called by the build jobs of .github/workflows/build.yml (to prove that it works; the archive is
# not kept) and .github/workflows/release.yml (which publishes the archive with the release).
# Exits with status 1 if any check fails.
#
set -euo pipefail

if [ "$#" -ne 2 ] || [ ! -d "$1" ] || [ -z "$2" ]; then
    echo "usage: $0 PRODUCTS ZIP" >&2
    exit 2
fi
PRODUCTS="${1%/}"
ZIP="$2"

fail() {
    if [ "${GITHUB_ACTIONS:-}" = true ]; then
        echo "::error::$1"
    else
        echo "error: $1" >&2
    fi
    exit 1
}

if [ -e "$ZIP" ]; then
    fail "$ZIP already exists"
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/holzbar-dsyms.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/holzBar-dSYMs"

# uuids FILE prints one "UUID architecture" line for every architecture of a binary or dSYM.
uuids() {
    dwarfdump --uuid "$1" | awk '{ print $2, $3 }' | sort
}

SUMMARY=()

# add BINARY DSYM checks the pair, both relative to PRODUCTS, and copies the dSYM.
add() {
    local binary="$PRODUCTS/$1" dsym="$PRODUCTS/$2" wanted found
    if [ ! -f "$binary" ]; then
        fail "$2 cannot be packaged: $1 is missing"
    fi
    if [ ! -d "$dsym" ]; then
        fail "$1 has no debug symbols: $2 is missing"
    fi
    wanted="$(uuids "$binary")" || fail "dwarfdump cannot read $1"
    found="$(uuids "$dsym")" || fail "dwarfdump cannot read $2"
    if [ -z "$wanted" ] || [ "$wanted" != "$found" ]; then
        fail "$2 does not match $1 (binary: ${wanted:-no UUID}; dSYM: ${found:-no UUID})"
    fi
    ditto "$dsym" "$WORK/holzBar-dSYMs/$2"
    SUMMARY+=("$2: $wanted")
}

add holzBar.app/Contents/MacOS/holzBar holzBar.app.dSYM
add holzBar.app/Contents/Frameworks/NowPlayingRemote.framework/Versions/A/NowPlayingRemote NowPlayingRemote.framework.dSYM

ditto -c -k --keepParent "$WORK/holzBar-dSYMs" "$ZIP"

echo "==> Debug symbols: $ZIP"
printf '    %s\n' "${SUMMARY[@]}"
