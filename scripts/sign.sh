#!/usr/bin/env bash
set -euo pipefail

# Finishing script to re-sign OminoAuRack.app with Hardened Runtime and
# com.apple.security.cs.disable-library-validation so third-party .component
# Audio Units can be loaded.
#
# Usage:
#   ./scripts/sign.sh /path/to/OminoAuRack.app [signing-identity]
#
# Defaults to ad-hoc signing ("-") if no identity is provided.
# Pass your "Apple Development: ..." or "Developer ID Application: ..." identity
# (or set SIGN_IDENTITY in the environment) for team-signed builds.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ENTITLEMENTS="$REPO_ROOT/OminoAuRack/OminoAuRack.entitlements"

APP_PATH="${1:-$REPO_ROOT/build/Build/Products/Release/OminoAuRack.app}"
IDENTITY="${2:-${SIGN_IDENTITY:--}}"

if [[ ! -d "$APP_PATH" ]]; then
    echo "Error: App bundle not found at: $APP_PATH" >&2
    echo "Build first in Xcode or with:" >&2
    echo "  xcodebuild -project OminoAuRack.xcodeproj -scheme OminoAuRack -configuration Release -derivedDataPath build build" >&2
    exit 1
fi

echo "Signing $APP_PATH with identity '$IDENTITY' and entitlements $ENTITLEMENTS..."
codesign --force --deep --options runtime \
    --entitlements "$ENTITLEMENTS" \
    --sign "$IDENTITY" \
    "$APP_PATH"

echo "Verifying signature and entitlements..."
codesign --verify --deep --strict --verbose=2 "$APP_PATH"
codesign -d --entitlements - "$APP_PATH"
echo "Done."
