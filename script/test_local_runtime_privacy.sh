#!/usr/bin/env bash
# No actual model, model service, preferences, Keychain or user log file.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
xcrun swiftc -warnings-as-errors -parse-as-library -target "$(uname -m)-apple-macosx13.0" \
    "$root/Housekeeping/Sources/Housekeeper/LlamaServer.swift" \
    "$root/HousekeepingTests/LocalRuntimePrivacyFixture.swift" -o "$scratch/check"
"$scratch/check" "$scratch"
