#!/usr/bin/env zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${1:-release}"

swift build --build-system native --disable-sandbox --package-path "$ROOT_DIR" -c "$CONFIG"
BIN_DIR="$(swift build --build-system native --disable-sandbox --package-path "$ROOT_DIR" -c "$CONFIG" --show-bin-path)"

APP_DIR="$ROOT_DIR/build/Porthole.app"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$BIN_DIR/DevBarApp" "$APP_DIR/Contents/MacOS/DevBarApp"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
cp "$ROOT_DIR/Resources/MenuBarIconTemplate.png" "$APP_DIR/Contents/Resources/MenuBarIconTemplate.png"
cp "$ROOT_DIR/Resources/MenuBarIconTemplate@2x.png" "$APP_DIR/Contents/Resources/MenuBarIconTemplate@2x.png"
codesign --force --sign - "$APP_DIR" >/dev/null 2>&1 || true

echo "$APP_DIR"
