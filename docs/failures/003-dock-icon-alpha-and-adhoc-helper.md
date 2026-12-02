# 003 — Dock Icon Transparent-Alpha White Squircle Box & Ad-Hoc Merge Into One

## Summary
1. Transparent corners (`hasAlpha: yes`) in `AppIcon.icns` or setting `NSApp.applicationIconImage` at runtime caused macOS 26/27 to trap the Dock icon inside a white squircle box.
2. Ad-hoc builds output `# designated => cdhash ...`, causing `PrivilegedHelper.designatedRequirement` to return `nil` and silently fail **Merge Into One**.

## Root Cause
macOS 26/27 composites icons with alpha margins onto a system plate; ad-hoc `codesign -d -r-` prefixes `# ` before `designated =>`.

## Detection & Prevention
- `AppIcon.icns` is full-bleed opaque RGB (`hasAlpha: no`) and `NSApp.applicationIconImage` is never assigned at runtime.
- `PrivilegedHelper.designatedRequirement` strips optional leading `#` and validates via `SecRequirementCreateWithString`.
- Automated checks in `script/check_harness.py` verify no runtime `applicationIconImage` override exists.

## Evidence
- Fixed in `v0.38.1` (`bfcb8bb`), `v0.38.2`, and `v0.38.6` (`ebee2cd`).
