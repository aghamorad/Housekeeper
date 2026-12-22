#!/usr/bin/env bash
# Compiles and runs Housekeeper's deterministic Route Sweep regression & parity suite.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
BUILD_DIR="$ROOT_DIR/.build/routes-tests"
mkdir -p "$BUILD_DIR/ModuleCache"

if [[ -d "${XCODE_APP:-/Applications/Xcode.app}" ]]; then
  XCODE_APP="${XCODE_APP:-/Applications/Xcode.app}"
elif [[ -d "/Applications/Xcode-beta.app" ]]; then
  XCODE_APP="/Applications/Xcode-beta.app"
else
  echo "Housekeeping route tests require Xcode.app or Xcode-beta.app in /Applications." >&2
  exit 1
fi

SWIFTC="$XCODE_APP/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"
SDK="$XCODE_APP/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"

"$SWIFTC" \
  -parse-as-library \
  -sdk "$SDK" \
  -target "$(uname -m)-apple-macosx13.0" \
  -module-cache-path "$BUILD_DIR/ModuleCache" \
  "$ROOT_DIR/Housekeeping/Sources/Routes/RouteModels.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Routes/RouteProcess.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Routes/RouteProbes.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Routes/RouteLog.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Routes/RouteExporter.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Routes/ExpressVPNMCP.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Routes/RouteProviders.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Routes/RouteEngine.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Routes/RoutesModel.swift" \
  "$ROOT_DIR/HousekeepingTests/RoutesTests.swift" \
  -o "$BUILD_DIR/HousekeepingRoutesTests"

"$BUILD_DIR/HousekeepingRoutesTests"
