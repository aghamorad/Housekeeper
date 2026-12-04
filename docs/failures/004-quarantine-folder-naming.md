# 004 — Quarantine Folder Naming Regression (`Housekeeping Quarantine` vs `Housekeeper Quarantine`)

## Root Cause
When the application was renamed from **Housekeeping** to **Housekeeper** on `2026-11-11`, user-facing strings across eight Swift files and `docs/PRODUCT.md`—including `SafeCleanupEngine.quarantineFolderName`—remained `"Housekeeping Quarantine"`. Because internal bundle IDs (`com.housekeeping.app`) and Application Support paths (`~/Library/Application Support/Housekeeping`) intentionally keep `"Housekeeping"` to preserve TCC permissions and existing state, neither automated unit tests (`SafetyTests.swift`) nor `script/check_harness.py` caught the user-visible Quarantine folder name drift.

## Detection & Prevention
1. **Locked Canonical Constant & Migration**: `CleanupEngine.quarantineFolderName` is set to `"Housekeeper Quarantine"`, while `legacyHousekeepingQuarantineURL(homeDirectory:)` is wired into `legacyQuarantineURLs(homeDirectory:)` so any legacy `~/Housekeeping Quarantine` folder is safely migrated at launch via `adoptLegacyQuarantineIfNeeded()`.
2. **Unit Regression Tests (`SafetyTests.swift`)**: Asserts `visibleEngine.quarantineURL` ends in `"Housekeeper Quarantine"` and tests end-to-end migration and restore from a `~/Housekeeping Quarantine` fixture.
3. **Static Drift Gate (`script/check_harness.py`)**: Fails CI/builds if `SafeCleanupEngine.quarantineFolderName` is altered or if `"Housekeeping Quarantine"` reappears anywhere in `Housekeeping/Sources/` outside `SafeCleanupEngine.swift` (legacy migration source) and `CleanerScanner.swift` (scanner exclusion list).
