#!/usr/bin/env bash
# Compiles the app's own Beauty code for macOS and checks its effects on the fixture portraits.
# Usage: ios/ContractChecks/beauty/run.sh [path to another BeautyAndEffects.swift]
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP="$HERE/../../PirikuraApp"
SOURCE="${1:-$APP/Purikura/BeautyAndEffects.swift}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
# Only the settings and the effects: the views below them need the rest of the app.
awk '/^\/\/\/ One place for the live face effects/ { found = 1; exit } { print } END { exit !found }' "$SOURCE" \
    | grep -vE '^import (PirikuraCore|SwiftUI)$' > "$WORK/Beauty.swift"
xcrun swiftc -O "$WORK/Beauty.swift" "$HERE/main.swift" -o "$WORK/check"
"$WORK/check" "$APP"/Fixtures/Fixture-Portrait-*.jpg
