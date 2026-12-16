#!/usr/bin/env zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${1:-release}"
ENTITLEMENTS_PATH="$ROOT_DIR/Resources/Devsport.entitlements"

swift build --build-system native --disable-sandbox --package-path "$ROOT_DIR" -c "$CONFIG"
BIN_DIR="$(swift build --build-system native --disable-sandbox --package-path "$ROOT_DIR" -c "$CONFIG" --show-bin-path)"

APP_DIR="$ROOT_DIR/build/Devsport.app"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$BIN_DIR/DevBarApp" "$APP_DIR/Contents/MacOS/DevBarApp"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
cp "$ROOT_DIR/Resources/MenuBarIconTemplate.png" "$APP_DIR/Contents/Resources/MenuBarIconTemplate.png"
cp "$ROOT_DIR/Resources/MenuBarIconTemplate@2x.png" "$APP_DIR/Contents/Resources/MenuBarIconTemplate@2x.png"

# Clear FinderInfo / provenance extended attributes that cause codesign detritus failures.
xattr -cr "$APP_DIR"

SIGNING_IDENTITY="${APPLE_DEVELOPER_IDENTITY:-}"

if [[ -z "$SIGNING_IDENTITY" && "${DEVSPORT_USE_DEVELOPER_ID:-0}" == "1" ]]; then
  MATCHES=("${(@f)$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p')}")
  if [[ ${#MATCHES[@]} -eq 1 && -n "${MATCHES[1]:-}" ]]; then
    SIGNING_IDENTITY="${MATCHES[1]}"
  elif [[ ${#MATCHES[@]} -gt 1 ]]; then
    echo "ERROR: Multiple Developer ID Application identities found; set APPLE_DEVELOPER_IDENTITY explicitly." >&2
    exit 1
  fi
fi

if [[ -n "$SIGNING_IDENTITY" ]]; then
  echo "Signing $APP_DIR with Developer ID ($SIGNING_IDENTITY) and Hardened Runtime..." >&2
  codesign --force --options runtime --timestamp \
    --entitlements "$ENTITLEMENTS_PATH" \
    --sign "$SIGNING_IDENTITY" \
    "$APP_DIR/Contents/MacOS/DevBarApp"
  codesign --force --options runtime --timestamp \
    --entitlements "$ENTITLEMENTS_PATH" \
    --sign "$SIGNING_IDENTITY" \
    "$APP_DIR"
  codesign --verify --deep --strict --verbose=2 "$APP_DIR" >&2
else
  if [[ "${DEVSPORT_REQUIRE_DEVELOPER_ID:-0}" == "1" ]]; then
    echo "ERROR: DEVSPORT_REQUIRE_DEVELOPER_ID=1 is set, but APPLE_DEVELOPER_IDENTITY is not configured." >&2
    exit 1
  fi
  echo "WARNING: No APPLE_DEVELOPER_IDENTITY configured; falling back to ad-hoc code signing." >&2
  echo "WARNING: This build is ad-hoc signed and unnotarized — downloaded copies will trigger macOS Gatekeeper." >&2
  codesign --force --entitlements "$ENTITLEMENTS_PATH" --sign - "$APP_DIR/Contents/MacOS/DevBarApp"
  codesign --force --entitlements "$ENTITLEMENTS_PATH" --sign - "$APP_DIR"
  codesign --verify --deep --strict "$APP_DIR" >&2
fi

echo "$APP_DIR"
