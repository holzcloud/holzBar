#!/bin/bash
#
# Includes code from Ice pull request 995, changed by holzcloud since 2026-10-01.
#
# SPDX-FileCopyrightText: 2026 RabenkoYevhenii and the contributors to Ice pull request 995
# SPDX-FileCopyrightText: 2026 holzcloud
# SPDX-License-Identifier: GPL-3.0-only
#
# Builds holzBar and installs it, signed.
#
# Replaces the "Copy to Applications" build phase the project used to have, which cannot work:
# Xcode signs a target *after* its script phases run, so that phase always copies
# an unsigned bundle. macOS then refuses to launch it — "Launchd job spawn
# failed" — and the freshly built app appears simply broken.
#
# Installs to ~/Applications by default, which needs no administrator rights.
# Set DEST=/Applications to install system-wide; that path needs a password.
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="${DEST:-$HOME/Applications}"

# The Release build is arm64 only, so holzBar needs a Mac with Apple silicon: an Intel Mac is
# refused before anything is built. A shell that runs under Rosetta on Apple silicon reads 1 too.
if [ "$(sysctl -n hw.optional.arm64 2> /dev/null)" != 1 ]; then
    echo "error: holzBar needs a Mac with Apple silicon; on an Intel Mac, 2.0.0 is the last version." >&2
    exit 1
fi

# The no-network and private-API checks of CI's no-network job, run on the sources this script
# builds: a build from source stops before it is built when it would reach the network or use an
# unlisted private interface. Python 3 comes with Xcode, which the build needs anyway.
echo "==> Checking the sources"
python3 -I "$ROOT/.github/scripts/privacy-check.py" network
python3 -I "$ROOT/.github/scripts/privacy-check.py" private

# Builds into a new private folder (mktemp -d creates it with mode 0700, in the per-user
# TMPDIR), removed when the script ends. A fixed path in /tmp let another account on the
# Mac create it first and swap the app between the build and the install. Set DERIVED to
# build into a folder of your own instead; it is kept.
if [ -z "${DERIVED:-}" ]; then
    DERIVED="$(mktemp -d "${TMPDIR:-/tmp}/holzbar-build.XXXXXX")"
    trap 'rm -rf "$DERIVED"' EXIT
fi

echo "==> Building"
# Signs the app ad hoc with the same overrides as CI (.github/workflows/build.yml), so it
# builds for anyone, without an Apple developer team. The project sets no team, and
# Automatic signing without one refuses to sign at all.
#
# The hardened runtime stays on, as in the project and the release. With an ad hoc
# signature, library validation refuses any embedded framework that carries a team of its
# own ("mapping process and mapped file (non-platform) have different Team IDs", reported on
# jordanbaird/Ice#1006 by @Theralley), and `codesign --verify` would not notice. holzBar
# embeds only its own helper framework, NowPlayingRemote.framework, built and signed by this
# same build and loaded by Apple's perl, not by holzBar; it links no package, and the system
# framework it opens at runtime is a platform binary, so everything it needs loads.
#
# CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO keeps Xcode from adding get-task-allow, which would
# let any process of yours attach a debugger to holzBar and use its permissions (as in CI).
# The one entitlement holzBar carries, for Calendar access, comes from holzBar.entitlements.
xcodebuild -project "$ROOT/holzBar.xcodeproj" -scheme holzBar -configuration Release \
    -destination 'platform=macOS' -derivedDataPath "$DERIVED" build \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= \
    CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
    | tail -3

APP="$DERIVED/Build/Products/Release/holzBar.app"
[ -d "$APP" ] || { echo "error: no product at $APP" >&2; exit 1; }

echo "==> Verifying the signature before installing"
# The whole point: never install something that will not launch. The check also fails on
# any entitlement but the Calendar one, or a missing hardened runtime.
"$ROOT/Scripts/check-signature.sh" "$APP"
# The same form as CI checks. That Apple's perl loads the helper is checked in CI and in the
# release, not here: the Now Playing bridge of the app is the only place holzBar starts perl.
"$ROOT/Scripts/check-shipped-form.sh" "$APP"
codesign -dv "$APP" 2>&1 | grep -E 'Identifier=|TeamIdentifier=|^CodeDirectory' | sed 's/^/    /'

echo "==> Installing to $DEST"
if pgrep -x holzBar >/dev/null 2>&1; then
    osascript -e 'quit app "holzBar"' >/dev/null 2>&1 || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        pgrep -x holzBar >/dev/null 2>&1 || break
        sleep 0.3
    done
    pgrep -x holzBar >/dev/null 2>&1 && pkill -x holzBar || true
fi

mkdir -p "$DEST"
rm -rf "${DEST:?}/holzBar.app"
# ditto, not cp: it preserves the code signature.
ditto "$APP" "$DEST/holzBar.app"

echo "==> Verifying the installed copy"
codesign --verify --deep --strict "$DEST/holzBar.app"

# An ad hoc signature changes with every build, and macOS keeps the permissions it
# granted to the previous one: System Settings shows them as on while holzBar is denied,
# and holzBar never gets past its permissions window (jordanbaird/Ice#1004). Clear them
# so that the new build is asked for them afresh.
#
# The details are captured first and grepped from a here-string: piped straight into
# `grep -q`, codesign usually got SIGPIPE once grep had matched, and under pipefail the
# reset was then skipped without a word.
SIGNATURE_DETAILS="$(codesign -dv "$DEST/holzBar.app" 2>&1)"
if grep -q 'Signature=adhoc' <<< "$SIGNATURE_DETAILS"; then
    BUNDLE_ID="$(defaults read "$DEST/holzBar.app/Contents/Info" CFBundleIdentifier)"
    echo "==> Ad hoc signature: resetting the permissions of the previous build"
    tccutil reset Accessibility "$BUNDLE_ID" >/dev/null 2>&1 || true
    tccutil reset ScreenCapture "$BUNDLE_ID" >/dev/null 2>&1 || true
fi

open -a "$DEST/holzBar.app"
echo "==> Running from $DEST/holzBar.app"
