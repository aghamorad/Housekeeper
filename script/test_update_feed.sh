#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
dest=$(mktemp -d)
trap 'rm -rf "$dest"' EXIT
DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}" xcrun swiftc -parse-as-library Housekeeping/Sources/SelfUpdate/SelfUpdate{Check,Models}.swift HousekeepingTests/UpdateFeedFixtures.swift -o "$dest/verify"
"$dest/verify"
