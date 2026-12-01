#!/bin/zsh
# Release build + distribution dmg. Usage:
#   scripts/package.sh [version]                    → dist/Parcel-<version>.dmg (unsigned / ad-hoc)
#   NOTARY_PROFILE=parcel-notary scripts/package.sh → Developer ID sign + notarize + staple
#   scripts/package.sh --app <path/to/Parcel.app>   → dmg around an app already notarized by
#                                                     Xcode (Organizer → Direct Distribution)
#
# Without a version, the project's MARKETING_VERSION is used.
# No credentials live here or in the output: the signing certificate is in the keychain and the
# notarytool profile is stored with `xcrun notarytool store-credentials`.
set -e
cd "$(dirname "$0")/.."

# --- dmg from an app Xcode already signed, notarized and stapled ---
if [[ "$1" == "--app" ]]; then
    SRC_APP="${2:A}"
    [[ -d "$SRC_APP" ]] || { echo "usage: scripts/package.sh --app <path/to/Parcel.app>" >&2; exit 1; }
    VERSION="$(defaults read "$SRC_APP/Contents/Info" CFBundleShortVersionString)"
    DMG="dist/Parcel-$VERSION.dmg"
    STAGING="build/dmg-staging"
    echo "== Parcel $VERSION (from $SRC_APP:t)"
    # Refuse anything that would make Gatekeeper warn: wrong signer or missing notarization ticket.
    codesign --verify --strict "$SRC_APP"
    codesign -dvv "$SRC_APP" 2>&1 | grep -q "^Authority=Developer ID Application" \
        || { echo "not signed with Developer ID; export with Direct Distribution" >&2; exit 1; }
    xcrun stapler validate "$SRC_APP"
    spctl -a -vv -t exec "$SRC_APP" 2>&1 | grep -E "accepted|rejected"
    rm -rf "$STAGING"; mkdir -p "$STAGING" dist
    ditto "$SRC_APP" "$STAGING/Parcel.app"
    ln -s /Applications "$STAGING/Applications"
    rm -f "$DMG"
    hdiutil create -volname "Parcel" -srcfolder "$STAGING" -ov -format UDZO -quiet "$DMG"
    echo "== Done: $DMG"
    exit 0
fi

PROJECT="Parcel.xcodeproj"
SCHEME="Parcel"
CONFIG="Release"
APP_NAME="Parcel"
DEVELOPER_ID_IDENTITY="Developer ID Application"

# --- Read build settings (version + signing identity) ---
settings="$(xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration "$CONFIG" -showBuildSettings 2>/dev/null)"
setting() { print -r -- "$settings" | awk -F' = ' -v key="$1" '$1 ~ ("^ *" key "$") { print $2; exit }'; }

VERSION="${1:-$(setting MARKETING_VERSION)}"
[[ -n "$VERSION" ]] || { echo "version not found (MARKETING_VERSION is empty); run scripts/package.sh <version>" >&2; exit 1; }
SIGN_IDENTITY="$(setting CODE_SIGN_IDENTITY)"
BUILD_DIR="$(setting SYMROOT)/$CONFIG"          # $(SRCROOT)/build → build/Release
APP="$BUILD_DIR/$APP_NAME.app"
STAGING="build/dmg-staging"
DMG="dist/$APP_NAME-$VERSION.dmg"

echo "== Parcel $VERSION ($CONFIG)"

if [[ -n "$NOTARY_PROFILE" ]]; then
    # Debug builds keep the development identity so the local Accessibility grant survives;
    # only the packaged copy is re-signed with Developer ID below.
    if ! security find-identity -v -p codesigning 2>/dev/null | grep -q "$DEVELOPER_ID_IDENTITY"; then
        echo "ERROR: no '$DEVELOPER_ID_IDENTITY' certificate in the keychain." >&2
        exit 1
    fi
fi

# --- Release build ---
echo "== Building"
LOG="build/package-build.log"
mkdir -p build
if ! xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration "$CONFIG" build > "$LOG" 2>&1; then
    grep -E "error:|\*\* BUILD" "$LOG" >&2 || tail -n 30 "$LOG" >&2
    echo "build failed; full log: $LOG" >&2
    exit 1
fi
grep -E "\*\* BUILD" "$LOG"
[[ -d "$APP" ]] || { echo "app not found: $APP" >&2; exit 1; }

# --- Staging: Parcel.app + Applications symlink (drag-and-drop in the dmg) ---
rm -rf "$STAGING"
mkdir -p "$STAGING" dist
ditto "$APP" "$STAGING/$APP_NAME.app"
ln -s /Applications "$STAGING/Applications"
STAGED_APP="$STAGING/$APP_NAME.app"

# --- Signing (re-signed only when notarizing) ---
if [[ -n "$NOTARY_PROFILE" ]]; then
    echo "== Signing with Developer ID (hardened runtime + timestamp)"
    # Hardened runtime is required for notarization; Parcel has no entitlements, so it is compatible.
    # The bundle holds a single executable and no nested code, so --deep is not needed.
    codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_IDENTITY" "$STAGED_APP"
    codesign --verify --strict --verbose=1 "$STAGED_APP"
fi

# Certificate name, Apple ID and team id are not printed; only signature type and verdict.
echo "== codesign -dv"
codesign -dv "$STAGED_APP" 2>&1 | grep -E "^(Identifier|Signature|Runtime|Timestamp)" || true
codesign -dvv "$STAGED_APP" 2>&1 | grep -q "^Authority=Developer ID Application" \
    && echo "Signer=Developer ID Application" || echo "Signer=development/ad-hoc (not a distribution signature)"
echo "== spctl -a -vv ('rejected' is expected for unsigned/unnotarized builds)"
spctl -a -vv -t exec "$STAGED_APP" 2>&1 | grep -E "accepted|rejected" || true

# --- DMG ---
echo "== Creating DMG: $DMG"
rm -f "$DMG"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGING" -ov -format UDZO -quiet "$DMG"

# --- Notarize + staple ---
if [[ -n "$NOTARY_PROFILE" ]]; then
    codesign --force --sign "$DEVELOPER_ID_IDENTITY" "$DMG"
    echo "== Submitting for notarization (keychain profile, waiting)"
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    echo "== Staple"
    xcrun stapler staple "$DMG"
    xcrun stapler validate "$DMG"
    echo "== spctl (dmg)"
    spctl -a -vv -t open --context context:primary-signature "$DMG" 2>&1 | grep -E "accepted|rejected" || true
    echo "== Done: $DMG (notarized; opens directly)"
else
    cat <<EOF
== Done: $DMG
NOTE: This dmg is NOT notarized (NOTARY_PROFILE is not set). Gatekeeper will warn;
      after dragging Parcel.app to /Applications, right-click → Open once.
      To notarize: NOTARY_PROFILE=parcel-notary scripts/package.sh
EOF
fi
