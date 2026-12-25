#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
BUILD_NUMBER="${BETTERTOT_BUILD_NUMBER:-1}"
SIGN_IDENTITY="${BETTERTOT_SIGN_IDENTITY:--}"
PROVISIONING_PROFILE="${BETTERTOT_PROVISIONING_PROFILE:-}"
OUTPUT="$ROOT/dist/BetterTot.app"

usage() {
    cat <<'EOF'
Usage: scripts/bundle.sh [options]

Build a universal BetterTot.app bundle.

Options:
  --version VERSION         Marketing version (default: VERSION file)
  --build-number NUMBER     Numeric bundle build number (default: 1)
  --sign-identity IDENTITY  codesign identity; '-' performs ad-hoc signing
                            Set BETTERTOT_PROVISIONING_PROFILE to a Developer ID
                            profile to allow iCloud Keychain
  --output PATH             Destination .app path
  --help                    Show this help
EOF
}

die() {
    printf 'bundle.sh: %s\n' "$1" >&2
    exit 1
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --version)
            [[ $# -ge 2 ]] || die "--version requires a value"
            VERSION="$2"
            shift 2
            ;;
        --build-number)
            [[ $# -ge 2 ]] || die "--build-number requires a value"
            BUILD_NUMBER="$2"
            shift 2
            ;;
        --sign-identity)
            [[ $# -ge 2 ]] || die "--sign-identity requires a value"
            SIGN_IDENTITY="$2"
            shift 2
            ;;
        --output)
            [[ $# -ge 2 ]] || die "--output requires a value"
            OUTPUT="$2"
            shift 2
            ;;
        --help|-h)
            usage
            exit 0
            ;;
        *) die "unknown option: $1" ;;
    esac
done

[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || \
    die "version must be a semantic version such as 1.2.3"
[[ "$BUILD_NUMBER" =~ ^[1-9][0-9]*$ ]] || \
    die "build number must be a positive integer"
[[ "$OUTPUT" == *.app ]] || die "output must end in .app"

mkdir -p "$(dirname "$OUTPUT")"
STAGING="$(mktemp -d "${TMPDIR:-/tmp}/bettertot-bundle.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT
APP="$STAGING/BetterTot.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cd "$ROOT"
BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
swift build -c release --arch arm64 --arch x86_64
# SwiftPM records the oldest supported macOS as the SDK. macOS then treats the app as
# an old one and draws its controls in the older style, so record the real SDK.
vtool -set-build-version macos 13.0 "$(xcrun --sdk macosx --show-sdk-version)" -replace \
    -output "$APP/Contents/MacOS/BetterTot" "$BIN_DIR/BetterTot"
chmod 755 "$APP/Contents/MacOS/BetterTot"
cp "$ROOT/LICENSE" "$ROOT/NOTICE" "$APP/Contents/Resources/"
cp "$ROOT/Assets/MenuBarIcon.png" "$APP/Contents/Resources/"
"$ROOT/scripts/generate-app-icon.sh" \
    --output "$APP/Contents/Resources/BetterTot.icns"

"$ROOT/scripts/generate-info-plist.sh" \
    --version "$VERSION" \
    --build-number "$BUILD_NUMBER" \
    --output "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

if [[ "$SIGN_IDENTITY" == "-" ]]; then
    codesign --force --sign - "$APP"
    SIGNING_DESCRIPTION="ad-hoc signed; local use only"
else
    ENTITLEMENTS=()
    if [[ -n "$PROVISIONING_PROFILE" ]]; then
        cp "$PROVISIONING_PROFILE" "$APP/Contents/embedded.provisionprofile"
        security cms -D -i "$PROVISIONING_PROFILE" -o "$STAGING/profile.plist"
        plutil -extract Entitlements xml1 -o "$STAGING/entitlements.plist" \
            "$STAGING/profile.plist"
        # The profile allows every group of the team. The app needs only its own.
        APP_ID="$(/usr/libexec/PlistBuddy -c 'Print :com.apple.application-identifier' \
            "$STAGING/entitlements.plist")"
        [[ "$APP_ID" == *".org.bettertot.BetterTot" ]] || \
            die "the provisioning profile is for another app: $APP_ID"
        /usr/libexec/PlistBuddy -c "Set :keychain-access-groups:0 $APP_ID" \
            "$STAGING/entitlements.plist"
        ENTITLEMENTS=(--entitlements "$STAGING/entitlements.plist")
    fi
    codesign \
        --force \
        --options runtime \
        --timestamp \
        ${ENTITLEMENTS[@]+"${ENTITLEMENTS[@]}"} \
        --sign "$SIGN_IDENTITY" \
        "$APP"
    SIGNING_DESCRIPTION="signed with $SIGN_IDENTITY"
fi
codesign --verify --deep --strict --verbose=2 "$APP"

if [[ -e "$OUTPUT" ]]; then
    [[ "$OUTPUT" != "/" && "$OUTPUT" != "$ROOT" ]] || die "refusing unsafe output path"
    rm -rf "$OUTPUT"
fi
mv "$APP" "$OUTPUT"
printf 'Built %s (%s)\n' "$OUTPUT" "$SIGNING_DESCRIPTION"
