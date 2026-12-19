#!/usr/bin/env bash
#
# SPDX-FileCopyrightText: 2026 holzcloud
# SPDX-License-Identifier: GPL-3.0-only
#
# The full gate before a release, run on this Mac instead of on GitHub: every check the build
# workflow runs, in parallel, with persistent caches so that a run after small changes takes a
# few minutes. The first run builds everything once.
#
# Needs Xcode (the version `.github/actions/select-xcode` pins, or newer) and SwiftLint.
# Day-to-day work uses `Scripts/fast-check.sh`.

set -uo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cache="${HOLZBAR_GATE_CACHE:-$HOME/.cache/holzbar-release-gate}"
logs="$cache/logs"
mkdir -p "$logs"
cd "$root"

names=()
pids=()
run() { # name, command...
    local name="$1"; shift
    names+=("$name")
    ( local s=$SECONDS; if "$@" >"$logs/$name.log" 2>&1; then echo "ok $((SECONDS - s))"; else echo "FAIL $((SECONDS - s))"; fi ) \
        >"$logs/$name.result" &
    pids+=($!)
}

# The checks of the repository, the privacy and the strings (the cheap jobs of the build workflow).
cheap() {
    set -e
    python3 .github/scripts/repository-check.py files
    python3 .github/scripts/spdx-check.py
    python3 .github/scripts/spdx-check.py --self-test
    python3 .github/scripts/privacy-check.py network
    python3 .github/scripts/privacy-check.py logs
    python3 .github/scripts/privacy-check.py processes
    python3 .github/scripts/privacy-check.py private
    python3 .github/scripts/strings-check.py
    python3 .github/scripts/translations.py self-test
    python3 .github/scripts/whatsnew-check.py
    python3 .github/scripts/whatsnew-check.py --self-test
    python3 .github/scripts/workflow-check.py
    if command -v actionlint >/dev/null; then actionlint -config-file .github/actionlint.yaml; fi
    # The former name must not appear anywhere.
    if git grep -n -i -E 'holz[ -]?[i]ce'; then echo "The former name appears above."; exit 1; fi
    # Every commit of the branch is signed off.
    base="$(git merge-base HEAD main)"
    python3 .github/scripts/repository-check.py signoff "$base" HEAD
}

# The Release build exactly as the build workflow makes it (ad hoc signed), then the checks of
# the built app.
app_build() {
    set -e
    CI=true xcodebuild -project holzBar.xcodeproj -scheme holzBar -configuration Release \
        -destination 'platform=macOS' -derivedDataPath "$cache/dd" build \
        CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= \
        CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO
    app="$cache/dd/Build/Products/Release/holzBar.app"
    Scripts/check-signature.sh "$app"
    Scripts/test-check-signature.sh
    Scripts/check-shipped-form.sh --load-helper "$app"
    rm -f "$cache/holzBar-dSYMs.zip"
    Scripts/package-dsyms.sh "$cache/dd/Build/Products/Release" "$cache/holzBar-dSYMs.zip"
}

lint_all() { swiftlint lint --strict --quiet; }

run cheap-checks cheap
run app-build app_build
run swiftlint lint_all
run typecheck-and-tests env HOLZBAR_FAST_SKIP_LINT=1 Scripts/fast-check.sh --tests

fail=0
for i in "${!pids[@]}"; do
    wait "${pids[$i]}"
    result="$(cat "$logs/${names[$i]}.result")"
    printf '%-24s %s s\n' "${names[$i]}" "${result#* }" | sed "s/^/${result%% *}  /"
    [[ "${result%% *}" == ok ]] || { fail=1; echo "--- ${names[$i]}: last lines of $logs/${names[$i]}.log"; tail -25 "$logs/${names[$i]}.log"; }
done

if ((fail)); then echo "==> GATE FAILED"; exit 1; fi
echo "==> gate passed"
