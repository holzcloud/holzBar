#!/usr/bin/env bash
#
# SPDX-FileCopyrightText: 2026 holzcloud
# SPDX-License-Identifier: GPL-3.0-only
#
# Fast local check for day-to-day work: runs in seconds to a few minutes instead of the full gate.
#
# It keeps a persistent, incremental build of the app module outside the repository
# (`~/.cache/holzbar-fast-check`), so only the files that changed (and what depends on them) are
# compiled again, in parallel. The first run builds everything once. It uses the same Swift flags
# as `Scripts/typecheck-app.sh` and reports the same compiler diagnostics (isolation included).
# The cheap repository checks run too. The full gate (`Scripts/typecheck-app.sh`,
# `Scripts/test-core-linux.sh`, SwiftLint) is for releases.
#
# Usage: Scripts/fast-check.sh [--tests]   (--tests also runs the unit tests of holzBar/Core)

set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
sdk="${SDK:-/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk}"
cache="${HOLZBAR_FAST_CACHE:-$HOME/.cache/holzbar-fast-check}"
pkg="$cache/pkg"
src="$pkg/Sources/holzBar"

mkdir -p "$src"

echo "==> repository checks"
python3 "$root/.github/scripts/strings-check.py" >/dev/null
python3 "$root/.github/scripts/spdx-check.py" >/dev/null

echo "==> syncing sources"
# A plain mirror of the sources keeps the original time stamps, so rsync sees what really changed.
# Only those files are turned into the build copy (previews dropped, as the full gate does:
# the Command Line Tools lack the macro plugin), so everything else keeps its time stamp and
# is not compiled again.
raw="$cache/raw"
mkdir -p "$raw"
for dir in holzBar Shared; do
    rsync -a --delete --itemize-changes --include='*/' --include='*.swift' --exclude='*' \
        "$root/$dir/" "$raw/$dir/" | while IFS= read -r line; do
        case "$line" in
        '>f'*)
            f="${line#* }"
            mkdir -p "$(dirname "$src/$dir/$f")"
            perl -0777 -pe 's/^#Preview.*?^\}(?:\n|\z)//gms' "$raw/$dir/$f" > "$src/$dir/$f"
            ;;
        '*deleting'*)
            rm -rf "$src/$dir/${line#*deleting }"
            ;;
        esac
    done
done

write_if_changed() { local t; t="$(mktemp)"; cat > "$t"; if cmp -s "$t" "$1"; then rm "$t"; else mv "$t" "$1"; fi; }

write_if_changed "$src/AssetStubs.swift" <<'STUBS'
import AppKit
import SwiftUI

extension ImageResource {
    static let appLogo = ImageResource(name: "AppLogo", bundle: .main)
    static let logoStroke = ImageResource(name: "LogoStroke", bundle: .main)
    static let warning = ImageResource(name: "Warning", bundle: .main)
}

extension ColorResource {
    static let defaultLayoutBar = ColorResource(name: "DefaultLayoutBarColor", bundle: .main)
}

extension Color {
    static let defaultLayoutBar = Color(.defaultLayoutBar)
}

extension NSImage {
    static let warning = NSImage(resource: .warning)
}
STUBS

write_if_changed "$pkg/Package.swift" <<'PKG'
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "holzBarFast",
    platforms: [.macOS("14.0")],
    targets: [
        .target(
            name: "holzBar",
            path: "Sources/holzBar",
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .defaultIsolation(MainActor.self),
                .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
                .enableUpcomingFeature("InferIsolatedConformances"),
                .unsafeFlags(["-parse-as-library"]),
            ]
        ),
    ]
)
PKG

echo "==> compiling the app module (incremental)"
start=$(date +%s)
if ! (cd "$pkg" && swift build --sdk "$sdk" --scratch-path "$cache/build" >"$cache/last.out" 2>&1); then
    grep -E "error:|warning:" "$cache/last.out" | head -40 || true
    echo "==> FAILED (full log: $cache/last.out)"
    exit 1
fi
echo "==> holzBar type-checks ($(( $(date +%s) - start ))s)"

# SwiftLint (strict, the repository's configuration) on the Swift files this branch changed
# compared with main, plus uncommitted ones. The full gate lints everything.
if [[ -n "${HOLZBAR_FAST_SKIP_LINT:-}" ]]; then
    :
elif command -v swiftlint >/dev/null; then
    echo "==> SwiftLint on the changed files"
    base="$(git -C "$root" merge-base HEAD main 2>/dev/null || echo HEAD)"
    lint_files=()
    while IFS= read -r f; do
        # SwiftLint's configuration lints holzBar/ and NowPlayingRemote/ only (tests are not linted).
        case "$f" in holzBar/* | NowPlayingRemote/*) [[ -f "$root/$f" ]] && lint_files+=("$root/$f") ;; esac
    done < <({ git -C "$root" diff --name-only "$base" -- '*.swift'; \
        git -C "$root" ls-files --others --exclude-standard -- '*.swift'; } | sort -u)
    if ((${#lint_files[@]})); then
        (cd "$root" && swiftlint lint --strict --quiet "${lint_files[@]}")
    fi
else
    echo "==> SwiftLint not installed, skipped"
fi

if [[ "${1:-}" == "--tests" ]]; then
    echo "==> unit tests of holzBar/Core"
    HOLZBAR_TEST_CACHE="$cache/core-tests" "$root/Scripts/test-core-linux.sh"
fi
