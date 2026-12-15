#!/usr/bin/env zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_PATH="$ROOT_DIR/build/Devsport.app"
PLIST_PATH="$ROOT_DIR/Resources/Info.plist"

if [[ "${1:-}" == "--rebuild" || ! -d "$APP_PATH" ]]; then
  echo "Building Devsport.app..."
  "$ROOT_DIR/scripts/bundle-app.sh" release
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST_PATH" 2>/dev/null || echo '0.1.0')"
STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/devsport-dmg.XXXXXX")"
NOTARY_KEY_TEMP=""
cleanup() {
  rm -rf "$STAGING_DIR"
  if [[ -n "$NOTARY_KEY_TEMP" && -f "$NOTARY_KEY_TEMP" ]]; then
    rm -f "$NOTARY_KEY_TEMP"
  fi
}
trap cleanup EXIT

DMG_VERSIONED="$ROOT_DIR/build/Devsport-v${VERSION}.dmg"
DMG_LATEST="$ROOT_DIR/build/Devsport.dmg"
CHECKSUMS_FILE="$ROOT_DIR/build/SHA256SUMS.txt"

cp -R "$APP_PATH" "$STAGING_DIR/Devsport.app"
ln -s /Applications "$STAGING_DIR/Applications"

rm -f "$DMG_VERSIONED" "$DMG_LATEST" "$CHECKSUMS_FILE"

echo "Creating $DMG_VERSIONED..."
hdiutil create \
  -volname "Devsport" \
  -srcfolder "$STAGING_DIR" \
  -ov \
  -format UDZO \
  "$DMG_VERSIONED" >/dev/null

SIGNING_IDENTITY="${APPLE_DEVELOPER_IDENTITY:-}"
if [[ -z "$SIGNING_IDENTITY" && "${DEVSPORT_USE_DEVELOPER_ID:-0}" == "1" ]]; then
  MATCHES=("${(@f)$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p')}")
  if [[ ${#MATCHES[@]} -eq 1 && -n "${MATCHES[1]:-}" ]]; then
    SIGNING_IDENTITY="${MATCHES[1]}"
  fi
fi

if [[ -n "$SIGNING_IDENTITY" ]]; then
  echo "Signing $DMG_VERSIONED with Developer ID ($SIGNING_IDENTITY)..."
  codesign --force --timestamp --sign "$SIGNING_IDENTITY" "$DMG_VERSIONED"
  codesign --verify --verbose=2 "$DMG_VERSIONED"
else
  if [[ "${DEVSPORT_REQUIRE_NOTARIZATION:-0}" == "1" || "${DEVSPORT_REQUIRE_DEVELOPER_ID:-0}" == "1" ]]; then
    echo "ERROR: Developer ID signing is required, but APPLE_DEVELOPER_IDENTITY is not set." >&2
    exit 1
  fi
  echo "WARNING: DMG is not signed with a Developer ID certificate." >&2
fi

NOTARIZED="false"
HAS_API_KEY="false"
if [[ -n "${APPLE_NOTARY_KEY_ID:-}" && -n "${APPLE_NOTARY_ISSUER_ID:-}" && ( -n "${APPLE_NOTARY_PRIVATE_KEY_PATH:-}" || -n "${APPLE_NOTARY_PRIVATE_KEY:-}" ) ]]; then
  HAS_API_KEY="true"
fi

if [[ -n "$SIGNING_IDENTITY" && ( -n "${APPLE_NOTARY_KEYCHAIN_PROFILE:-}" || "$HAS_API_KEY" == "true" ) ]]; then
  echo "Submitting $DMG_VERSIONED for Apple notarization..."
  if [[ -n "${APPLE_NOTARY_KEYCHAIN_PROFILE:-}" ]]; then
    xcrun notarytool submit "$DMG_VERSIONED" \
      --keychain-profile "$APPLE_NOTARY_KEYCHAIN_PROFILE" \
      --wait
  else
    KEY_PATH="${APPLE_NOTARY_PRIVATE_KEY_PATH:-}"
    if [[ -z "$KEY_PATH" ]]; then
      NOTARY_KEY_TEMP="$(mktemp "${TMPDIR:-/tmp}/devsport-notary.XXXXXX.p8")"
      chmod 600 "$NOTARY_KEY_TEMP"
      if [[ "${APPLE_NOTARY_PRIVATE_KEY}" == *"-----BEGIN"* ]]; then
        printf '%s\n' "${APPLE_NOTARY_PRIVATE_KEY}" > "$NOTARY_KEY_TEMP"
      else
        printf '%s' "${APPLE_NOTARY_PRIVATE_KEY}" | base64 --decode > "$NOTARY_KEY_TEMP"
      fi
      KEY_PATH="$NOTARY_KEY_TEMP"
    fi
    xcrun notarytool submit "$DMG_VERSIONED" \
      --key "$KEY_PATH" \
      --key-id "$APPLE_NOTARY_KEY_ID" \
      --issuer "$APPLE_NOTARY_ISSUER_ID" \
      --wait
  fi

  echo "Stapling and verifying notarization ticket..."
  xcrun stapler staple "$DMG_VERSIONED"
  xcrun stapler validate "$DMG_VERSIONED"
  spctl -a -t open --context context:primary-signature -v "$DMG_VERSIONED"
  NOTARIZED="true"
else
  if [[ "${DEVSPORT_REQUIRE_NOTARIZATION:-0}" == "1" ]]; then
    echo "ERROR: DEVSPORT_REQUIRE_NOTARIZATION=1 is set, but signing or notarization credentials are missing." >&2
    exit 1
  fi
  echo "WARNING: Apple notarization was skipped (notarization credentials or Developer ID identity not configured)." >&2
  echo "WARNING: Staged pre-notarization DMG will require right-click Open / xattr removal on macOS Gatekeeper." >&2
fi

cp "$DMG_VERSIONED" "$DMG_LATEST"

(
  cd "$ROOT_DIR/build"
  shasum -a 256 "Devsport-v${VERSION}.dmg" "Devsport.dmg" > "$CHECKSUMS_FILE"
)

SHA256="$(awk -v file="Devsport-v${VERSION}.dmg" '$2 == file {print $1}' "$CHECKSUMS_FILE")"
SIZE="$(du -h "$DMG_VERSIONED" | awk '{print $1}')"

echo "Packaged:  $DMG_VERSIONED ($SIZE)"
echo "Latest:    $DMG_LATEST"
echo "Checksums: $CHECKSUMS_FILE"
echo "SHA-256:   $SHA256"
echo "Notarized: $NOTARIZED"
