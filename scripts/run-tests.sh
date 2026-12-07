#!/usr/bin/env zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CLT_FRAMEWORKS="/Library/Developer/CommandLineTools/Library/Developer/Frameworks"
CLT_USR_LIB="/Library/Developer/CommandLineTools/Library/Developer/usr/lib"

if [[ -d "$CLT_FRAMEWORKS/Testing.framework" && "$(xcode-select -p 2>/dev/null || true)" == *"CommandLineTools"* ]]; then
    swift test \
        --build-system native \
        --disable-sandbox \
        --enable-swift-testing \
        --disable-xctest \
        -Xswiftc -F -Xswiftc "$CLT_FRAMEWORKS" \
        --package-path "$ROOT_DIR" \
        "$@"
else
    swift test --package-path "$ROOT_DIR" "$@"
fi
