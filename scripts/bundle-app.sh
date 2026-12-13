#!/usr/bin/env zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${1:-release}"

swift build --build-system native --disable-sandbox --package-path "$ROOT_DIR" -c "$CONFIG"
BIN_DIR="$(swift build --build-system native --disable-sandbox --package-path "$ROOT_DIR" -c "$CONFIG" --show-bin-path)"

APP_DIR="$ROOT_DIR/build/DevBar.app"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$BIN_DIR/DevBarApp" "$APP_DIR/Contents/MacOS/DevBarApp"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
codesign --force --sign - "$APP_DIR" >/dev/null 2>&1 || true

echo "$APP_DIR"
