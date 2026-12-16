#!/usr/bin/env bash
# Builds the Pirikura app with Xcode. Run this on a Mac with Xcode installed — iOS apps build
# with xcodebuild, not Cargo, so there's no cross-platform build pipeline to share with other
# repos here; this is the actual, minimal equivalent for this project.
#
# Usage: ios/scripts/build-mac.sh [destination]
#   destination defaults to the first installed iPhone Simulator; pass your own
#   `platform=iOS Simulator,name=...` (or `generic/platform=iOS` for a device/archive build).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IOS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
PROJECT="$IOS_DIR/Pirikura.xcodeproj"
SCHEME="Pirikura"

DESTINATION="${1:-}"
if [[ -z "$DESTINATION" ]]; then
    SIM_NAME="$(xcrun simctl list devices available iPhone 2>/dev/null \
        | grep -m1 -oE '^\s*iPhone [^(]+' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
    if [[ -z "$SIM_NAME" ]]; then
        echo "no installed iPhone Simulator found; pass a destination explicitly" >&2
        exit 1
    fi
    DESTINATION="platform=iOS Simulator,name=$SIM_NAME"
fi

echo "Building $SCHEME ($PROJECT) for: $DESTINATION"
xcodebuild \
    -project "$PROJECT" \
    -scheme "$SCHEME" \
    -destination "$DESTINATION" \
    build
