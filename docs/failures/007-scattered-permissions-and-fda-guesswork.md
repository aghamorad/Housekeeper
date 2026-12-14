# Failure 007: Scattered Permission Prompts & Full Disk Access Guesswork

## Summary

New or updated Housekeeper setups only asked for cleaning style (`Direct Clean` vs `Quarantine`) at first launch and left permissions scattered across Settings, VPN Tunnels, and mid-scan macOS popups. Users could not tell whether Full Disk Access was already granted, and macOS interrupted scans folder by folder (`Desktop`, `Documents`, `Downloads`, `Trash`) with blank usage descriptions.

## Root Cause

1. `Housekeeping/Info.plist` lacked macOS `NS*FolderUsageDescription` and `NSAppleEventsUsageDescription` keys.
2. There was no zero-prompt `PermissionProbe` checking real TCC access without triggering folder popups.
3. First-time onboarding (`CleanupModeOnboardingSheet`) only asked about Trash vs Quarantine and never offered a single, one-time guided permissions check (`Full Disk Access`, `One-Time Mac Password Helper`, `Login Item Approval`), while `SettingsView` had no live Full Disk Access status indicator.

## Detection & Prevention

- **Clear `Info.plist` explanations:** Added `NSDesktopFolderUsageDescription`, `NSDocumentsFolderUsageDescription`, `NSDownloadsFolderUsageDescription`, `NSRemovableVolumesUsageDescription`, and `NSAppleEventsUsageDescription`.
- **Zero-prompt live probe & non-repeating setup gating (`Core/Models.swift`):** Added `PermissionProbe.hasFullDiskAccess(...)` (POSIX `open(..., O_RDONLY)` on non-prompting TCC paths, never touching `Desktop`/`Documents`/`Downloads`) and `PermissionsSetupDecision.shouldShowSetup(...)` (shows once when something is missing, auto-skips if everything is already granted, never repeats once completed or skipped).
- **75-Year-Old-Rule Setup & Settings (`UI/ContentView.swift`, `UI/SettingsView.swift`):** Upgraded onboarding to `HousekeeperSetupSheet` with live auto-updating status badges, 1-click System Settings + `Show in Applications` buttons, and `Allow Once` helper setup; added live Full Disk Access status + `Guided Setup…` button to `SettingsView`.
- **Automated regression tests & drift checks:** `SafetyTests.swift` verifies `PermissionProbe` and `PermissionsSetupDecision`; `script/check_harness.py` checks `Info.plist` usage descriptions, `PermissionProbe`, and `HousekeeperSetupSheet`.

## Evidence

- `Housekeeping/Info.plist`
- `Housekeeping/Sources/Core/Models.swift` (`PermissionProbe`, `PermissionsSetupDecision`)
- `Housekeeping/Sources/UI/ContentView.swift` (`HousekeeperSetupSheet`)
- `Housekeeping/Sources/UI/SettingsView.swift`
- `HousekeepingTests/SafetyTests.swift` & `script/check_harness.py`
