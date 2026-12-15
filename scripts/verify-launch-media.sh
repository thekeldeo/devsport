#!/usr/bin/env zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${DEVSPORT_VERSION:-0.1.0}"
DOCS_MEDIA_DIR="${DEVSPORT_DOCS_MEDIA_DIR:-$ROOT_DIR/docs/media}"
WEBSITE_PUBLIC_DIR="${DEVSPORT_WEBSITE_PUBLIC_DIR:-$ROOT_DIR/../devsport-website/public}"
SYNC_WEBSITE=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --sync-website)
      SYNC_WEBSITE=1
      shift
      ;;
    --version)
      VERSION="$2"
      shift 2
      ;;
    --docs-dir)
      DOCS_MEDIA_DIR="$2"
      shift 2
      ;;
    --website-dir)
      WEBSITE_PUBLIC_DIR="$2"
      shift 2
      ;;
    -h|--help)
      echo "Usage: $0 [--sync-website] [--version 0.1.0] [--docs-dir path] [--website-dir path]"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

REQUIRED_SCREENSHOTS=(
  "shot-menubar-worktrees.png"
  "shot-databases-tab.png"
  "shot-console-live-logs.png"
  "shot-notes-ai-export.png"
  "shot-saved-projects-docker.png"
)

MISSING=()
WARNINGS=()

check_non_empty_file() {
  local filepath="$1"
  [[ -s "$filepath" ]]
}

check_gif() {
  local filepath="$1"
  if ! check_non_empty_file "$filepath"; then
    MISSING+=("$filepath (missing or empty)")
    return
  fi
  local desc
  desc="$(file -b "$filepath" 2>/dev/null || true)"
  if [[ "$desc" != *"GIF image data"* ]]; then
    MISSING+=("$filepath (invalid GIF: $desc)")
    return
  fi
  local bytes
  bytes="$(stat -f%z "$filepath" 2>/dev/null || wc -c < "$filepath" | tr -d ' ')"
  if (( bytes > 8388608 )); then
    WARNINGS+=("$filepath exceeds 8 MB GitHub README target ($(( bytes / 1048576 )) MB)")
  fi
  echo "OK   $filepath ($desc, ${bytes} bytes)"
}

check_png() {
  local filepath="$1"
  if ! check_non_empty_file "$filepath"; then
    MISSING+=("$filepath (missing or empty)")
    return
  fi
  local desc
  desc="$(file -b "$filepath" 2>/dev/null || true)"
  if [[ "$desc" != *"PNG image data"* ]]; then
    MISSING+=("$filepath (invalid PNG: $desc)")
    return
  fi
  local width=""
  local height=""
  if command -v sips >/dev/null 2>&1; then
    width="$(sips -g pixelWidth "$filepath" 2>/dev/null | awk '/pixelWidth:/{print $2}')"
    height="$(sips -g pixelHeight "$filepath" 2>/dev/null | awk '/pixelHeight:/{print $2}')"
    if [[ -n "$width" && "$width" -lt 1000 ]]; then
      WARNINGS+=("$filepath width=${width}px is below 1000px Retina readability target")
    fi
  fi
  echo "OK   $filepath (${width:-?}x${height:-?})"
}

echo "Verifying launch media in $DOCS_MEDIA_DIR (version ${VERSION})..."
check_gif "$DOCS_MEDIA_DIR/demo-v${VERSION}.gif"
for shot in "${REQUIRED_SCREENSHOTS[@]}"; do
  check_png "$DOCS_MEDIA_DIR/$shot"
done

if [[ "$SYNC_WEBSITE" == "1" ]]; then
  echo ""
  echo "Syncing & verifying website media in $WEBSITE_PUBLIC_DIR..."
  if [[ ! -d "$WEBSITE_PUBLIC_DIR" ]]; then
    MISSING+=("$WEBSITE_PUBLIC_DIR (website public directory not found)")
  else
    mkdir -p "$WEBSITE_PUBLIC_DIR/images"
    for shot in "${REQUIRED_SCREENSHOTS[@]}"; do
      if check_non_empty_file "$DOCS_MEDIA_DIR/$shot"; then
        cp "$DOCS_MEDIA_DIR/$shot" "$WEBSITE_PUBLIC_DIR/images/$shot"
        echo "SYNC $WEBSITE_PUBLIC_DIR/images/$shot"
      fi
    done

    for media_asset in \
      "$WEBSITE_PUBLIC_DIR/media/demo-v${VERSION}.mp4" \
      "$WEBSITE_PUBLIC_DIR/media/demo-v${VERSION}.webm" \
      "$WEBSITE_PUBLIC_DIR/media/demo-poster-v${VERSION}.jpg"; do
      if ! check_non_empty_file "$media_asset"; then
        MISSING+=("$media_asset (missing or empty — run ./scripts/encode-demo.sh)")
      else
        echo "OK   $media_asset"
      fi
    done
  fi
fi

if [[ ${#WARNINGS[@]} -gt 0 ]]; then
  echo ""
  echo "Warnings:"
  for w in "${WARNINGS[@]}"; do
    echo "  ! $w" >&2
  done
fi

if [[ ${#MISSING[@]} -gt 0 ]]; then
  echo ""
  echo "Missing or invalid launch media assets (${#MISSING[@]}):" >&2
  for m in "${MISSING[@]}"; do
    echo "  ✗ $m" >&2
  done
  exit 1
fi

echo ""
echo "All required launch media assets verified."
