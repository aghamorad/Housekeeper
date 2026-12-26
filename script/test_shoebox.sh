#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
BUILD_DIR="$ROOT_DIR/.build/shoebox-tests"
if [[ -d "${XCODE_APP:-/Applications/Xcode.app}" ]]; then
  XCODE_APP="${XCODE_APP:-/Applications/Xcode.app}"
elif [[ -d "/Applications/Xcode-beta.app" ]]; then
  XCODE_APP="/Applications/Xcode-beta.app"
else
  echo "Shoebox tests require Xcode.app or Xcode-beta.app in /Applications." >&2
  exit 1
fi
SWIFTC="$XCODE_APP/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"
SDK="$XCODE_APP/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"

mkdir -p "$BUILD_DIR/ModuleCache"

"$SWIFTC" \
  -warnings-as-errors \
  -sdk "$SDK" \
  -target arm64-apple-macosx13.0 \
  -module-cache-path "$BUILD_DIR/ModuleCache" \
  "$ROOT_DIR/Housekeeping/Sources/Shoebox/ShoeboxModels.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Shoebox/ShoeboxSymlinkGuard.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Shoebox/ShoeboxEngine.swift" \
  "$ROOT_DIR/HousekeepingTests/ShoeboxTests.swift" \
  -o "$BUILD_DIR/ShoeboxTests"

"$BUILD_DIR/ShoeboxTests"
