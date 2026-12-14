#!/usr/bin/env zsh
set -euo pipefail

if [[ $# -lt 1 ]]; then
  echo "Usage: $0 <raw-recording.mov|mp4> [version] [website-media-dir]" >&2
  echo "Example: $0 ~/Desktop/porthole-raw.mov 0.1.0" >&2
  exit 1
fi

INPUT="$1"
VERSION="${2:-0.1.0}"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

if [[ -n "${3:-}" ]]; then
  OUT_DIR="$3"
elif [[ -n "${PORTHOLE_WEBSITE_MEDIA_DIR:-}" ]]; then
  OUT_DIR="$PORTHOLE_WEBSITE_MEDIA_DIR"
elif [[ -d "$ROOT_DIR/../porthole-website/public" ]]; then
  OUT_DIR="$ROOT_DIR/../porthole-website/public/media"
else
  OUT_DIR="$ROOT_DIR/build/media"
fi

DOCS_MEDIA_DIR="${PORTHOLE_DOCS_MEDIA_DIR:-$ROOT_DIR/docs/media}"

if ! command -v ffmpeg >/dev/null 2>&1; then
  echo "ffmpeg is required. Install it with: brew install ffmpeg" >&2
  exit 1
fi

if [[ ! -f "$INPUT" ]]; then
  echo "Input file not found: $INPUT" >&2
  exit 1
fi

mkdir -p "$OUT_DIR" "$DOCS_MEDIA_DIR"

MP4_OUT="$OUT_DIR/demo-v${VERSION}.mp4"
WEBM_OUT="$OUT_DIR/demo-v${VERSION}.webm"
POSTER_JPG="$OUT_DIR/demo-poster-v${VERSION}.jpg"
GIF_OUT="$DOCS_MEDIA_DIR/demo-v${VERSION}.gif"

FILTER="scale=1920:1200:force_original_aspect_ratio=decrease,pad=1920:1200:(ow-iw)/2:(oh-ih)/2:color=#0F141B,fps=30"

echo "Encoding H.264 MP4 → $MP4_OUT"
ffmpeg -y -i "$INPUT" \
  -an \
  -vf "$FILTER" \
  -c:v libx264 \
  -preset slow \
  -crf 22 \
  -pix_fmt yuv420p \
  -movflags +faststart \
  "$MP4_OUT"

echo "Encoding VP9 WebM → $WEBM_OUT"
ffmpeg -y -i "$INPUT" \
  -an \
  -vf "$FILTER" \
  -c:v libvpx-vp9 \
  -b:v 0 \
  -crf 30 \
  -row-mt 1 \
  "$WEBM_OUT"

echo "Extracting poster frame → $POSTER_JPG"
ffmpeg -y -i "$MP4_OUT" -ss 00:00:01 -vframes 1 -q:v 2 "$POSTER_JPG"

echo "Encoding palette-optimized README GIF → $GIF_OUT"
ffmpeg -y -i "$INPUT" \
  -an \
  -vf "fps=12,scale=1200:-1:flags=lanczos,split[s0][s1];[s0]palettegen=stats_mode=diff[p];[s1][p]paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle" \
  -loop 0 \
  "$GIF_OUT"

GIF_BYTES="$(stat -f%z "$GIF_OUT" 2>/dev/null || wc -c < "$GIF_OUT" | tr -d ' ')"
if (( GIF_BYTES > 8388608 )); then
  echo "WARNING: $GIF_OUT is $(( GIF_BYTES / 1048576 )) MB (> 8 MB GitHub README target). Consider trimming clip duration or lowering fps/width." >&2
fi

echo ""
echo "Done! Output sizes:"
ls -lh "$MP4_OUT" "$WEBM_OUT" "$POSTER_JPG" "$GIF_OUT"
