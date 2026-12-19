#!/usr/bin/env bash
# Generate the Xcode project and build + test Nib.
# Usage: scripts/build.sh [build|test|run]
set -euo pipefail
cd "$(dirname "$0")/.."

command -v xcodegen >/dev/null || { echo "xcodegen missing: brew install xcodegen"; exit 1; }
xcodegen generate --quiet

action="${1:-test}"
case "$action" in
  build)
    xcodebuild -scheme Nib -destination 'platform=macOS' -derivedDataPath build build | xcbeautify 2>/dev/null || \
    xcodebuild -scheme Nib -destination 'platform=macOS' -derivedDataPath build build
    ;;
  test)
    xcodebuild -scheme Nib -destination 'platform=macOS' -derivedDataPath build build test
    ;;
  run)
    xcodebuild -scheme Nib -destination 'platform=macOS' -derivedDataPath build build
    pkill -x Nib || true
    open build/Build/Products/Debug/Nib.app
    ;;
  *) echo "unknown action $action"; exit 1 ;;
esac
