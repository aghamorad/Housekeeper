#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
BUILD_DIR="$ROOT_DIR/.build/safety-tests"

# Permanent guards, checked before anything else. The earlier copy of the first
# check lived in the "Xcode missing" branch and therefore never ran on a Mac
# that has Xcode.
if grep -Rq --include="*.swift" -e 'codesign.*--force' -e 'codesign.*--sign' -e 'spctl.*master-disable' \
     "$ROOT_DIR/Housekeeping/Sources"; then
  echo "FAIL: a source file can still re-sign applications or disable Gatekeeper." >&2
  exit 1
fi
if grep -Rq --include="*.swift" -e 'xattr.*"-c"' "$ROOT_DIR/Housekeeping/Sources"; then
  echo "FAIL: a source file can still strip every extended attribute." >&2
  exit 1
fi
if grep -q '<string>\\(executable)</string>' "$ROOT_DIR/Housekeeping/Sources/Core/PrivilegedHelper.swift"; then
  echo "FAIL: the launch daemon points inside the app bundle." >&2
  exit 1
fi
if [[ -d "${XCODE_APP:-/Applications/Xcode.app}" ]]; then
  XCODE_APP="${XCODE_APP:-/Applications/Xcode.app}"
elif [[ -d "/Applications/Xcode-beta.app" ]]; then
  XCODE_APP="/Applications/Xcode-beta.app"
else
  # Housekeeper must never rewrite another app's code signature. Doing so broke
# Google Chrome in 0.32.0: Chrome checks its own seal and refuses to start when
# it has been replaced. It must also never disable Gatekeeper for the whole Mac.
if grep -Rq --include="*.swift" -e 'codesign.*--force' -e 'codesign.*--sign' -e 'spctl.*master-disable' \
     "$ROOT_DIR/Housekeeping/Sources"; then
  echo "FAIL: a source file can still re-sign applications or disable Gatekeeper." >&2
  exit 1
fi

echo "Housekeeping safety tests require Xcode.app or Xcode-beta.app in /Applications." >&2
  exit 1
fi
SWIFTC="$XCODE_APP/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"
SDK="$XCODE_APP/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"

if [[ ! -x "$SWIFTC" || ! -d "$SDK" ]]; then
  echo "Housekeeping safety tests could not find a usable macOS SDK and Swift compiler in $XCODE_APP." >&2
  exit 1
fi

mkdir -p "$BUILD_DIR/ModuleCache"

"$SWIFTC" \
  -sdk "$SDK" \
  -target arm64-apple-macosx13.0 \
  -module-cache-path "$BUILD_DIR/ModuleCache" \
  "$ROOT_DIR/Housekeeping/Sources/Core/Models.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Core/TextZoom.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Core/DockRecentsPolicy.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Core/MemoryBreakdown.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Core/RowSelection.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Housekeeper/HousekeeperPlaybooks.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Housekeeper/HousekeeperDiagnostics.swift" \
  "$ROOT_DIR/Housekeeping/Sources/MenuBar/ProcessKnowledge.swift" \
  "$ROOT_DIR/Housekeeping/Sources/AIWorkstation/AIWorkstationAuditor.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Housekeeper/HousekeeperConversation.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Housekeeper/HousekeeperModel.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Housekeeper/HousekeeperFolderEvidence.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Housekeeper/HousekeeperWeights.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Core/GlobMatcher.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Core/ApplicationRules.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Core/RuleEngine.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Scanner/ScanModels.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Scanner/BoundedScanner.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Scanner/OfficeAddInAudit.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Classifier/Classifier.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Cleanup/SafetyPolicy.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Cleanup/ProtectionList.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Cleanup/LearnedPathMemory.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Cleanup/CleanupModels.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Cleanup/SafeCleanupEngine.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Cleaner/CleanerModels.swift" \
  "$ROOT_DIR/Housekeeping/Sources/UI/Motion.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Cleaner/CleanerModel.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Cleaner/CleanerScanner.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Cleaner/Uninstaller.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Cleaner/OrphanScanner.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Cleaner/ModelStorageGuard.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Cleanup/ProtectedDataPolicy.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Cleaner/TrashService.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Reconcile/ReconcileModels.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Reconcile/ContentIdentity.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Reconcile/ReconcileEngine.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Disk/SpaceAnalyzer.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Routes/RouteModels.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Core/HardwareProfile.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Hardware/DriveHealthEngine.swift" \
  "$ROOT_DIR/Housekeeping/Sources/AppRepair/AppRepairModels.swift" \
  "$ROOT_DIR/Housekeeping/Sources/AppRepair/AppRepairEngine.swift" \
  "$ROOT_DIR/Housekeeping/Sources/AppRepair/BlockedAppWatcher.swift" \
  "$ROOT_DIR/Housekeeping/Sources/SelfUpdate/SelfUpdateModels.swift" \
  "$ROOT_DIR/Housekeeping/Sources/SelfUpdate/SelfUpdateCheck.swift" \
  "$ROOT_DIR/Housekeeping/Sources/MediaDock/MediaDockModels.swift" \
  "$ROOT_DIR/Housekeeping/Sources/MediaDock/MediaDockDiagnostics.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Bookkeeping/BookkeepingModels.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Bookkeeping/BookkeepingParser.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Bookkeeping/BookkeepingEngine.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Bookkeeping/BookkeepingAIOrganizer.swift" \
  "$ROOT_DIR/Housekeeping/Sources/Update/UpdateModels.swift" \
  "$ROOT_DIR/HousekeepingTests/SafetyTests.swift" \
  -o "$BUILD_DIR/HousekeepingSafetyTests"

"$BUILD_DIR/HousekeepingSafetyTests"

# Offline updater feed and disposable old/new bundle transaction regressions.
bash "$ROOT_DIR/script/test_update_feed.sh"
python3 "$ROOT_DIR/script/test_update_swap.py"
bash "$ROOT_DIR/script/test_shoebox.sh"
