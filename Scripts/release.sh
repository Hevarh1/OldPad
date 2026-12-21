#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/OldPad.app"
DMG_PATH="$BUILD_DIR/OldPad.dmg"

IDENTITY="${CODESIGN_IDENTITY:-Developer ID Application: Hemin Ibrahim (EE59RGG9JM)}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"

echo "1/4 Building & signing OldPad.app..."
CODESIGN_IDENTITY="$IDENTITY" "$ROOT_DIR/Scripts/build_app.sh"

echo "2/4 Verifying code signature..."
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

echo "3/4 Creating & signing OldPad.dmg..."
rm -f "$DMG_PATH"
hdiutil create -volname "OldPad" -srcfolder "$APP_BUNDLE" -ov -format UDZO "$DMG_PATH"
codesign --force --timestamp --sign "$IDENTITY" "$DMG_PATH"

if [ -n "$NOTARY_PROFILE" ]; then
    echo "4/4 Notarizing & stapling OldPad.dmg with profile '$NOTARY_PROFILE'..."
    xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG_PATH"
    echo "Verified notarized DMG ready: $DMG_PATH"
else
    echo "4/4 Skipped notarization (set NOTARY_PROFILE=<profile> to notarize & staple)."
    echo "Signed DMG ready: $DMG_PATH"
fi
