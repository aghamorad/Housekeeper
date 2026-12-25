#!/usr/bin/env bash
# Synthetic config only; no live profile, real Trash, user defaults or GUI.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
cd "$root"
xcrun swiftc -warnings-as-errors -parse-as-library -target "$(uname -m)-apple-macosx13.0" \
    Housekeeping/Sources/Core/{Models,MemoryBreakdown}.swift \
    Housekeeping/Sources/Housekeeper/HousekeeperDiagnostics.swift \
    Housekeeping/Sources/AIWorkstation/AIWorkstationAuditor.swift \
    HousekeepingTests/WiringConsentFixture.swift -o "$scratch/check"
"$scratch/check" "$scratch"
