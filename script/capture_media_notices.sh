#!/bin/bash
# Capture both slices; a single native "-L" can report GPLv2+ while Intel reports GPLv3+.
# Run on a universal build host able to execute both slices (Apple silicon with Rosetta).
# This records binary evidence, not the complete corresponding sources for redistribution.
set -euo pipefail
bin="${1:?expected Bookbind bin directory}"
out="${2:?expected notice directory}"
mkdir -p "$out"
for tool in ffmpeg ffprobe; do
  for arch in arm64 x86_64; do
    /usr/bin/arch -"$arch" "$bin/$tool" -L > "$out/$tool-$arch.txt" 2>&1 || {
      echo "Could not capture $tool $arch notice; universal package not verified." >&2; exit 1;
    }
  done
done
# Legacy path should no longer imply both slices share the native license.
printf '%s\n' 'Read ffmpeg-arm64.txt and ffmpeg-x86_64.txt for the two bundled builds.' > "$out/FFmpeg.txt"
