#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/OldPad.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES_DIR="$CONTENTS/Resources"

echo "Building OldPad (release)..."
cd "$ROOT_DIR"
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/OldPad"

echo "Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/OldPad"
chmod +x "$MACOS_DIR/OldPad"
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS/Info.plist"

if [ -f "$ROOT_DIR/Resources/AppIcon.icns" ]; then
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
fi

if [ -d "$ROOT_DIR/Resources/Previews" ]; then
    mkdir -p "$RESOURCES_DIR/Previews"
    cp -R "$ROOT_DIR/Resources/Previews/"* "$RESOURCES_DIR/Previews/" 2>/dev/null || true
fi

SIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
if [ "$SIGN_IDENTITY" = "-" ]; then
    echo "Ad-hoc signing $APP_BUNDLE..."
    codesign --force --deep --sign - "$APP_BUNDLE"
else
    echo "Signing $APP_BUNDLE with $SIGN_IDENTITY..."
    codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
fi

echo "Done! Built: $APP_BUNDLE"
