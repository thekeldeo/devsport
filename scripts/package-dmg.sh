#!/usr/bin/env zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_PATH="$ROOT_DIR/build/Porthole.app"
PLIST_PATH="$ROOT_DIR/Resources/Info.plist"

if [[ "${1:-}" == "--rebuild" || ! -d "$APP_PATH" ]]; then
  echo "Building Porthole.app..."
  "$ROOT_DIR/scripts/bundle-app.sh" release
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST_PATH" 2>/dev/null || echo '0.1.0')"
STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/porthole-dmg.XXXXXX")"
trap 'rm -rf "$STAGING_DIR"' EXIT

DMG_VERSIONED="$ROOT_DIR/build/Porthole-v${VERSION}.dmg"
DMG_LATEST="$ROOT_DIR/build/Porthole.dmg"

cp -R "$APP_PATH" "$STAGING_DIR/Porthole.app"
ln -s /Applications "$STAGING_DIR/Applications"

rm -f "$DMG_VERSIONED" "$DMG_LATEST"

echo "Creating $DMG_VERSIONED..."
hdiutil create \
  -volname "Porthole" \
  -srcfolder "$STAGING_DIR" \
  -ov \
  -format UDZO \
  "$DMG_VERSIONED" >/dev/null

cp "$DMG_VERSIONED" "$DMG_LATEST"

SHA256="$(shasum -a 256 "$DMG_VERSIONED" | awk '{print $1}')"
SIZE="$(du -h "$DMG_VERSIONED" | awk '{print $1}')"

echo "Packaged: $DMG_VERSIONED ($SIZE)"
echo "Latest:   $DMG_LATEST"
echo "SHA-256:  $SHA256"
