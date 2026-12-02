# 001 — App Re-Signing, Gatekeeper Disable & Helper Bundle Vulnerability

## Summary
Housekeeper `0.32.0` re-signed 65 bundles in `/Applications` (`codesign --force --deep --sign -`), breaking Chrome's signature seal, and pointed the root LaunchDaemon directly at the user-writable `/Applications/Housekeeper.app` binary.

## Root Cause
App Repair attempted destructive signature rewriting and the helper daemon lacked root-only installation and peer signature checks.

## Detection & Prevention
- Removed all `codesign` write paths, `xattr -c`, and `spctl --master-disable`. App Repair only removes `com.apple.quarantine`.
- Helper installs `root:wheel` at `/Library/PrivilegedHelperTools/com.housekeeping.helper` and verifies peer signature via `SecCodeCheckValidity`.
- Automated guards in `script/test_safety.sh` and `script/check_harness.py` fail immediately if any banned command or bundle-path daemon re-enters `Housekeeping/Sources/`.

## Evidence
- Fixed in commits `4955d4c` (`v0.32.1`) and `864ba70` (`v0.32.3`); guarded by `script/test_safety.sh` and `script/check_harness.py`.
