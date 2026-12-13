#!/bin/bash
#
# SPDX-FileCopyrightText: 2026 holzcloud
# SPDX-License-Identifier: GPL-3.0-only
#
# Checks the shipped form of a built holzBar.app: that it is as small as a release is meant to
# be, and that the debug symbols are the only thing taken out of it.
#
# The app binary and the binary of the helper framework NowPlayingRemote.framework are built for
# Apple silicon only; the app binary is stripped (no local symbol in it); the helper framework
# carries no headers or module maps; and every compiled string table is UTF-8. The Xcode project
# does all of this before it signs, so nothing changes the bundle afterwards: this script only
# reads it. A missing binary or an app without any string table fails too, so that the script
# never passes on nothing.
#
# With --load-helper, Apple's perl also loads the helper and looks up its entry point, as the
# Now Playing module's "Read all apps" does (the entry point is not called). Without the option
# the script starts no perl: holzBar's only start of /usr/bin/perl is the Now Playing bridge of
# the app, so a script that runs on a user's Mac starts none.
#
# Usage: Scripts/check-shipped-form.sh [--load-helper] path/to/holzBar.app
#
# Called by the build jobs of .github/workflows/build.yml and .github/workflows/release.yml
# (both with --load-helper) and by Scripts/install.sh (without it) before installing.
# Exits with status 1 if any check fails.
#
set -euo pipefail

usage() {
    echo "usage: $0 [--load-helper] path/to/holzBar.app" >&2
    exit 2
}

LOAD_HELPER=0
if [ "$#" -gt 0 ] && [ "$1" = --load-helper ]; then
    LOAD_HELPER=1
    shift
fi
if [ "$#" -ne 1 ] || [ "${1#-}" != "$1" ] || [ ! -d "$1" ]; then
    usage
fi
APP="${1%/}"
NAME="$(basename "$APP")"
FRAMEWORK="$APP/Contents/Frameworks/NowPlayingRemote.framework"
BINARY="$APP/Contents/MacOS/holzBar"
HELPER="$FRAMEWORK/Versions/A/NowPlayingRemote"
FAILED=0

report() {
    if [ "${GITHUB_ACTIONS:-}" = true ]; then
        echo "::error::$1"
    else
        echo "error: $1" >&2
    fi
    FAILED=1
}

# Both binaries exist and are built for Apple silicon only.
for FILE in "$BINARY" "$HELPER"; do
    if [ ! -f "$FILE" ]; then
        report "$NAME/${FILE#"$APP"/} is missing"
        continue
    fi
    ARCHITECTURES="$(lipo -archs "$FILE" 2> /dev/null || true)"
    if [ "$ARCHITECTURES" != arm64 ]; then
        report "$NAME/${FILE#"$APP"/} is not built for arm64 only (${ARCHITECTURES:-no architecture found})"
    fi
done

# The app binary is stripped. The helper keeps local symbols (Xcode strips a framework of its
# debugging symbols only), so it is not counted. Captured first and searched from a here-string:
# piped into grep -q, nm may get SIGPIPE and fail the pipeline under pipefail.
if [ -f "$BINARY" ]; then
    if ! SYMBOLS="$(nm -m "$BINARY" 2> /dev/null)"; then
        report "$NAME/${BINARY#"$APP"/} has a symbol table that nm cannot read"
    elif grep -q ' non-external ' <<< "$SYMBOLS"; then
        report "$NAME/${BINARY#"$APP"/} is not stripped: it holds local symbols"
    fi
fi

# The helper is embedded without the files only a compiler needs.
if [ -d "$FRAMEWORK" ]; then
    while IFS= read -r -d '' ENTRY; do
        report "$NAME/${ENTRY#"$APP"/} is in the helper framework, which carries no headers or module maps"
    done < <(find "$FRAMEWORK" \( -name Headers -o -name Modules -o -name PrivateHeaders \) -print0)
fi

# Every compiled string table is UTF-8: no UTF-16 byte order mark, no invalid byte sequence.
# Python decodes them (it comes with Xcode, like the other tools here): the iconv of macOS
# rejects some valid UTF-8 files.
TABLES=()
while IFS= read -r -d '' TABLE; do
    TABLES+=("$TABLE")
done < <(find "$APP" -name '*.strings' -print0)
if [ "${#TABLES[@]}" -eq 0 ]; then
    report "$NAME holds no .strings file"
# Prints one "reason<tab>path" line for every table that is not UTF-8.
elif ! BROKEN="$(python3 -I -c '
import sys

for path in sys.argv[1:]:
    with open(path, "rb") as table:
        data = table.read()
    if data[:2] in (bytes((0xFF, 0xFE)), bytes((0xFE, 0xFF))):
        print("is UTF-16, not UTF-8", path, sep="\t")
        continue
    try:
        data.decode("utf-8")
    except UnicodeDecodeError:
        print("is not valid UTF-8", path, sep="\t")
' "${TABLES[@]}")"; then
    report "python3 could not read the string tables of $NAME"
elif [ -n "$BROKEN" ]; then
    while IFS=$'\t' read -r REASON TABLE; do
        report "$NAME/${TABLE#"$APP"/} $REASON"
    done <<< "$BROKEN"
fi

# Apple's perl still loads the helper and finds its entry point, which is not called.
if [ "$LOAD_HELPER" -eq 1 ] && [ -f "$HELPER" ]; then
    STATUS=0
    # The $ signs belong to perl, not to the shell.
    # shellcheck disable=SC2016
    /usr/bin/perl -f -e 'DynaLoader::boot_DynaLoader("DynaLoader");
        my $library = DynaLoader::dl_load_file($ARGV[0], 0) or exit 3;
        DynaLoader::dl_find_symbol($library, "holzbar_now_playing_stream") or exit 4;' \
        -- "$HELPER" || STATUS=$?
    case "$STATUS" in
        0) ;;
        3) report "/usr/bin/perl cannot load $NAME/${HELPER#"$APP"/}" ;;
        4) report "$NAME/${HELPER#"$APP"/} does not export holzbar_now_playing_stream" ;;
        *) report "/usr/bin/perl ended with status $STATUS while loading $NAME/${HELPER#"$APP"/}" ;;
    esac
fi

if [ "$FAILED" -eq 0 ]; then
    if [ "$LOAD_HELPER" -eq 1 ]; then
        echo "==> $NAME: arm64 only, stripped, ${#TABLES[@]} UTF-8 string tables, no helper headers; perl loads the helper"
    else
        echo "==> $NAME: arm64 only, stripped, ${#TABLES[@]} UTF-8 string tables, no helper headers"
    fi
fi

exit "$FAILED"
