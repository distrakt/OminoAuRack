#!/usr/bin/env bash
set -euo pipefail

# Release build, Developer ID signing, notarization, DMG packaging, and stapling
# script for OminoAuRack.
#
# Gold-standard pipeline (default):
#   1. Clean Release archive (Universal arm64 + x86_64) -> build/archive/
#   2. Stage & sign OminoAuRack.app with Hardened Runtime + timestamp + entitlements
#   3. Notarize & staple OminoAuRack.app (so it verifies offline after drag-to-Applications)
#   4. Build & sign OminoAuRack-<version>.dmg (OminoAuRack.app + /Applications symlink)
#   5. Notarize & staple OminoAuRack-<version>.dmg
#   6. Verify Gatekeeper (spctl) & stapled tickets, write SHA-256, print gh release commands
#
# Configuration precedence:
#   CLI flags > environment variables > Local.release.env (gitignored) > defaults

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PROJECT_PATH="$REPO_ROOT/OminoAuRack.xcodeproj"
SCHEME="OminoAuRack"
APP_NAME="OminoAuRack"
ENTITLEMENTS="$REPO_ROOT/OminoAuRack/OminoAuRack.entitlements"
LOCAL_ENV_FILE="$REPO_ROOT/Local.release.env"

BUILD_DIR="$REPO_ROOT/build"
DERIVED_DATA_DIR="$BUILD_DIR/DerivedData"
ARCHIVE_DIR="$BUILD_DIR/archive"
STAGING_DIR="$BUILD_DIR/staging"
RELEASE_DIR="$BUILD_DIR/release"

usage() {
    cat <<EOF
Usage: ./scripts/sign.sh [options]

Options:
  --app <path>              Skip xcodebuild archive and package an existing .app bundle
  --skip-notarize           Build, sign, and create the .dmg without notarizing/stapling
  --identity <name>         Override SIGN_IDENTITY (e.g. "Developer ID Application: ..." or "-")
  --notary-profile <name>   Override NOTARY_PROFILE (xcrun notarytool keychain profile)
  -h, --help                Show this help message

Configuration:
  Copy Local.release.env.example to Local.release.env (gitignored) and set:
    SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
    NOTARY_PROFILE="OminoAuRack-notary"

Examples:
  ./scripts/sign.sh
  ./scripts/sign.sh --skip-notarize
  ./scripts/sign.sh --skip-notarize --identity "-"
  ./scripts/sign.sh --app /path/to/OminoAuRack.app
EOF
}

# Preserve explicit shell environment overrides before loading Local.release.env
ENV_SIGN_IDENTITY="${SIGN_IDENTITY-}"
ENV_NOTARY_PROFILE="${NOTARY_PROFILE-}"

if [[ -f "$LOCAL_ENV_FILE" ]]; then
    # shellcheck disable=SC1090
    source "$LOCAL_ENV_FILE"
fi

if [[ -n "$ENV_SIGN_IDENTITY" ]]; then
    SIGN_IDENTITY="$ENV_SIGN_IDENTITY"
fi
if [[ -n "$ENV_NOTARY_PROFILE" ]]; then
    NOTARY_PROFILE="$ENV_NOTARY_PROFILE"
fi

SIGN_IDENTITY="${SIGN_IDENTITY:-}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
INPUT_APP=""
SKIP_NOTARIZE=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --app)
            if [[ $# -lt 2 ]]; then
                echo "Error: --app requires a path argument." >&2
                exit 1
            fi
            INPUT_APP="$2"
            shift 2
            ;;
        --skip-notarize)
            SKIP_NOTARIZE=1
            shift
            ;;
        --identity)
            if [[ $# -lt 2 ]]; then
                echo "Error: --identity requires an argument." >&2
                exit 1
            fi
            SIGN_IDENTITY="$2"
            shift 2
            ;;
        --notary-profile)
            if [[ $# -lt 2 ]]; then
                echo "Error: --notary-profile requires an argument." >&2
                exit 1
            fi
            NOTARY_PROFILE="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Error: Unknown option: $1" >&2
            echo "Run ./scripts/sign.sh --help for usage." >&2
            exit 1
            ;;
    esac
done

# Validate configuration before starting any build work
if [[ "$SKIP_NOTARIZE" -eq 0 ]]; then
    if [[ -z "$SIGN_IDENTITY" || "$SIGN_IDENTITY" == "-" ]]; then
        echo "Error: SIGN_IDENTITY must be set to a 'Developer ID Application' certificate for notarized builds." >&2
        echo "Copy Local.release.env.example to Local.release.env, pass --identity, or use --skip-notarize for a local dry run." >&2
        exit 1
    fi
    if [[ "$SIGN_IDENTITY" == "Apple Development"* ]]; then
        echo "Error: '$SIGN_IDENTITY' is an Apple Development certificate and cannot be notarized." >&2
        echo "Use a 'Developer ID Application: ...' certificate, or pass --skip-notarize for a local test build." >&2
        exit 1
    fi
    if [[ -z "$NOTARY_PROFILE" ]]; then
        echo "Error: NOTARY_PROFILE is not set." >&2
        echo "Create a keychain profile once with:" >&2
        echo "  xcrun notarytool store-credentials \"OminoAuRack-notary\" --apple-id \"...\" --team-id \"...\" --password \"...\"" >&2
        echo "Then set NOTARY_PROFILE in Local.release.env or pass --notary-profile." >&2
        exit 1
    fi
else
    SIGN_IDENTITY="${SIGN_IDENTITY:--}"
fi

if [[ -n "$INPUT_APP" ]]; then
    if [[ ! -d "$INPUT_APP" || ! -f "$INPUT_APP/Contents/Info.plist" ]]; then
        echo "Error: Valid app bundle not found at: $INPUT_APP" >&2
        exit 1
    fi
fi

# Helper: run codesign with --timestamp for real certificates, without for ad-hoc ("-")
codesign_with_timestamp() {
    if [[ "$SIGN_IDENTITY" == "-" ]]; then
        codesign "$@"
    else
        codesign --timestamp "$@"
    fi
}

# Helper: submit an artifact to Apple notarization and print detailed logs on failure
notarize_artifact() {
    local artifact_path="$1"
    local label="$2"
    local json_out="$STAGING_DIR/notary-result.json"

    echo "==> Submitting $label to Apple notarization service..."
    rm -f "$json_out"

    set +e
    xcrun notarytool submit "$artifact_path" \
        --keychain-profile "$NOTARY_PROFILE" \
        --wait \
        --output-format json > "$json_out"
    local submit_rc=$?
    set -e

    local submission_id=""
    local status=""
    if [[ -s "$json_out" ]]; then
        submission_id="$(plutil -extract id raw "$json_out" 2>/dev/null || true)"
        status="$(plutil -extract status raw "$json_out" 2>/dev/null || true)"
    fi

    echo "    Submission ID: ${submission_id:-unknown}"
    echo "    Status:        ${status:-unknown}"

    if [[ "$submit_rc" -ne 0 || "$status" != "Accepted" ]]; then
        echo "Error: Notarization failed for $label (exit=$submit_rc, status=${status:-unknown})." >&2
        if [[ -n "$submission_id" ]]; then
            echo "==> Fetching notarization log for $submission_id..." >&2
            xcrun notarytool log "$submission_id" --keychain-profile "$NOTARY_PROFILE" >&2 || true
        elif [[ -s "$json_out" ]]; then
            cat "$json_out" >&2
        fi
        exit 1
    fi
}

# Step 1: Build Release archive (unless --app was provided)
if [[ -n "$INPUT_APP" ]]; then
    SOURCE_APP="$INPUT_APP"
    VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$SOURCE_APP/Contents/Info.plist")"
    BUILD_NUMBER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$SOURCE_APP/Contents/Info.plist")"
    echo "==> Using pre-built app: $SOURCE_APP (version $VERSION, build $BUILD_NUMBER)"
else
    GIT_BUILD_NUMBER="$(git -C "$REPO_ROOT" rev-list --count HEAD 2>/dev/null || echo 1)"
    TEMP_ARCHIVE_PATH="$ARCHIVE_DIR/${APP_NAME}.xcarchive"
    mkdir -p "$ARCHIVE_DIR"
    rm -rf "$TEMP_ARCHIVE_PATH"

    echo "==> Archiving $APP_NAME (Release, Universal, build $GIT_BUILD_NUMBER)..."
    xcodebuild \
        -project "$PROJECT_PATH" \
        -scheme "$SCHEME" \
        -configuration Release \
        -destination "generic/platform=macOS" \
        -derivedDataPath "$DERIVED_DATA_DIR" \
        -archivePath "$TEMP_ARCHIVE_PATH" \
        CODE_SIGNING_ALLOWED=NO \
        CURRENT_PROJECT_VERSION="$GIT_BUILD_NUMBER" \
        clean archive

    ARCHIVED_APP="$TEMP_ARCHIVE_PATH/Products/Applications/${APP_NAME}.app"
    if [[ ! -d "$ARCHIVED_APP" ]]; then
        echo "Error: Expected archived app not found at: $ARCHIVED_APP" >&2
        exit 1
    fi

    VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ARCHIVED_APP/Contents/Info.plist")"
    BUILD_NUMBER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$ARCHIVED_APP/Contents/Info.plist")"

    ARCHIVE_PATH="$ARCHIVE_DIR/${APP_NAME}-${VERSION}.xcarchive"
    rm -rf "$ARCHIVE_PATH"
    mv "$TEMP_ARCHIVE_PATH" "$ARCHIVE_PATH"
    SOURCE_APP="$ARCHIVE_PATH/Products/Applications/${APP_NAME}.app"
    echo "==> Archived $APP_NAME $VERSION (build $BUILD_NUMBER) at $ARCHIVE_PATH"
fi

echo "==> Binary architectures:"
lipo -info "$SOURCE_APP/Contents/MacOS/$APP_NAME"

# Step 2: Stage & sign OminoAuRack.app
STAGED_APP="$STAGING_DIR/${APP_NAME}.app"
NOTARIZE_ZIP="$STAGING_DIR/${APP_NAME}-${VERSION}-notarize.zip"
DMG_ROOT="$STAGING_DIR/dmg-root"
DMG_FILENAME="${APP_NAME}-${VERSION}.dmg"
DMG_PATH="$RELEASE_DIR/$DMG_FILENAME"
SHA_FILENAME="${DMG_FILENAME}.sha256"
SHA_PATH="$RELEASE_DIR/$SHA_FILENAME"

echo "==> Staging $APP_NAME.app in $STAGING_DIR..."
rm -rf "$STAGING_DIR"
mkdir -p "$STAGING_DIR" "$DMG_ROOT" "$RELEASE_DIR"
ditto "$SOURCE_APP" "$STAGED_APP"
xattr -cr "$STAGED_APP"

echo "==> Signing $STAGED_APP with identity '$SIGN_IDENTITY'..."
codesign_with_timestamp \
    --force \
    --options runtime \
    --entitlements "$ENTITLEMENTS" \
    --sign "$SIGN_IDENTITY" \
    "$STAGED_APP"

echo "==> Verifying app signature and entitlements..."
codesign --verify --deep --strict --verbose=2 "$STAGED_APP"
codesign -d --entitlements - --xml "$STAGED_APP"

# Step 3: Notarize & staple OminoAuRack.app (gold-standard offline ticket)
if [[ "$SKIP_NOTARIZE" -eq 0 ]]; then
    echo "==> Archiving $APP_NAME.app for notarization..."
    ditto -c -k --keepParent "$STAGED_APP" "$NOTARIZE_ZIP"
    notarize_artifact "$NOTARIZE_ZIP" "${APP_NAME}.app"

    echo "==> Stapling notarization ticket to $APP_NAME.app..."
    xcrun stapler staple "$STAGED_APP"
    xcrun stapler validate "$STAGED_APP"
else
    echo "==> Skipping app notarization & stapling (--skip-notarize)."
fi

# Step 4: Assemble DMG contents, create UDZO disk image, and sign the DMG
echo "==> Staging DMG root in $DMG_ROOT..."
ditto "$STAGED_APP" "$DMG_ROOT/${APP_NAME}.app"
ln -s /Applications "$DMG_ROOT/Applications"

# To bundle additional files inside the DMG (e.g. README.md or LICENSE), copy
# them into "$DMG_ROOT" here before running hdiutil:
#   cp "$REPO_ROOT/README.md" "$DMG_ROOT/"
#   cp "$REPO_ROOT/LICENSE" "$DMG_ROOT/"

echo "==> Creating compressed DMG at $DMG_PATH..."
rm -f "$DMG_PATH" "$SHA_PATH"
hdiutil create \
    -volname "$APP_NAME" \
    -srcfolder "$DMG_ROOT" \
    -ov \
    -format UDZO \
    "$DMG_PATH"

echo "==> Signing $DMG_PATH..."
codesign_with_timestamp \
    --force \
    --sign "$SIGN_IDENTITY" \
    "$DMG_PATH"
codesign --verify --verbose=2 "$DMG_PATH"

# Step 5: Notarize & staple the DMG
if [[ "$SKIP_NOTARIZE" -eq 0 ]]; then
    notarize_artifact "$DMG_PATH" "$DMG_FILENAME"

    echo "==> Stapling notarization ticket to $DMG_FILENAME..."
    xcrun stapler staple "$DMG_PATH"
    xcrun stapler validate "$DMG_PATH"
else
    echo "==> Skipping DMG notarization & stapling (--skip-notarize)."
fi

# Step 6: Final Gatekeeper verification & SHA-256 checksum
if [[ "$SKIP_NOTARIZE" -eq 0 ]]; then
    echo "==> Verifying Gatekeeper acceptance (spctl)..."
    spctl -a -vvv -t exec "$STAGED_APP"
    spctl -a -vvv -t open --context context:primary-signature "$DMG_PATH"
fi

echo "==> Computing SHA-256 checksum..."
(cd "$RELEASE_DIR" && shasum -a 256 "$DMG_FILENAME" > "$SHA_FILENAME")
cat "$SHA_PATH"

PRERELEASE_FLAG=""
if [[ "$VERSION" == 0.* ]]; then
    PRERELEASE_FLAG=" \\"$'\n'"    --prerelease"
fi

REMOTE_URL="$(git -C "$REPO_ROOT" remote get-url origin 2>/dev/null || true)"
RELEASES_URL=""
if [[ -n "$REMOTE_URL" ]]; then
    RELEASES_URL="$(printf '%s' "$REMOTE_URL" | sed -E 's#^git@github\.com:#https://github.com/#; s#\.git$##')/releases"
else
    RELEASES_URL="https://github.com/distrakt/OminoAuRack/releases"
fi

echo ""
echo "=================================================================="
echo "Version: ${VERSION} (build ${BUILD_NUMBER})"
echo "  (Set Version in Xcode -> Target '${APP_NAME}' -> General -> Identity;"
echo "   Build number is set automatically from the git commit count.)"
echo ""
if [[ "$SKIP_NOTARIZE" -eq 0 ]]; then
    echo "Gold-standard signed, notarized, and stapled DMG ready:"
    echo "  $DMG_PATH"
    echo "  $SHA_PATH"
    echo ""
    echo "To tag and publish this release on GitHub:"
    echo ""
    echo "  git tag \"v${VERSION}\""
    echo "  git push origin \"v${VERSION}\""
    echo "  gh release create \"v${VERSION}\" \\"
    echo "    \"build/release/${DMG_FILENAME}\" \\"
    echo "    \"build/release/${SHA_FILENAME}\" \\"
    echo "    --title \"${APP_NAME} ${VERSION}\" \\"
    echo "    --generate-notes${PRERELEASE_FLAG}"
    echo "  open \"${RELEASES_URL}\""
else
    echo "Local (unnotarized) DMG ready:"
    echo "  $DMG_PATH"
    echo "  $SHA_PATH"
fi
echo "=================================================================="
