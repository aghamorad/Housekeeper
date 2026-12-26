#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
dest=$(mktemp -d)
trap 'rm -rf "$dest"' EXIT
sources=()
while IFS= read -r -d '' p; do sources+=("$p"); done < <(find Housekeeping/Sources -name '*.swift' ! -name main.swift -print0)
xcrun swiftc -target "$(uname -m)-apple-macosx13.0" -whole-module-optimization -Onone -parse-as-library "${sources[@]}" HousekeepingTests/ResultPresentationTests.swift -o "$dest/test"
"$dest/test"
