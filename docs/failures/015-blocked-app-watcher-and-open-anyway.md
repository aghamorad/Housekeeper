# Blocked App Watcher & "Approve & Open" Failure

## Summary

Opening a newly downloaded app blocked by macOS Gatekeeper did not reliably pop up Housekeeper's **Approve & Open** banner immediately (requiring clicking the menu bar icon first), and clicking **Approve & Open** could still fail to launch the app or leave the user hunting for System Settings → Privacy & Security → Open Anyway.

## Root Cause

1. **Detection missed non-activating Gatekeeper alerts:** `BlockedAppWatcher` observed only `NSWorkspace.didActivateApplicationNotification` for `com.apple.coreservices.uiagent`, missing `didLaunchApplicationNotification` and slow `syspolicyd` log flushes (only a single 250ms read).
2. **Path extraction & fallback bug:** `extractAppPath(fromGatekeeperLog:)` did not decode `file://` URLs with percent-encoding (`%20`), and when no log line matched, `detectMostLikelyBlockedApp` fell back to `scanUnapprovedQuarantinedApps(limitToRecentSeconds: nil)`, which could surface an unrelated months-old unapproved app (e.g., `/Applications/Muse.app`).
3. **Auto-popup dismissed immediately:** `StatusItemController`'s global `outsideClickMonitor` closed the panel immediately without a short grace period, so clicking Gatekeeper's dialog could dismiss the auto-opened card before the user saw it.
4. **Incomplete quarantine check & dead fallback:** `AppRepairEngine` checked only the top-level `.app` for `com.apple.quarantine` (missing `Contents/MacOS/` helper binaries) and used `-r -d` instead of `-dr`, and `BlockedAppWatcher.openPrivacySettings()` was never wired to any UI button in `MenuBarPanel` or `AppRepairView`.

## Detection & Prevention

- `BlockedAppWatcher` now observes both `didActivateApplicationNotification` and `didLaunchApplicationNotification` for `com.apple.coreservices.uiagent`, retries log detection (`250ms` + `1.1s`), refreshes on menu bar panel open (`refreshPendingIfNeeded()`), and restricts fallback scanning to apps touched within the last 180 seconds (including `~/Desktop`).
- `extractAppPath(fromGatekeeperLog:fileExists:)` decodes `file://` URLs with `%20` and quoted paths with spaces, locked by regression tests in `HousekeepingTests/SafetyTests.swift`.
- `AppRepairEngine.hasQuarantineRecursive(_:)` verifies both the bundle root and direct `Contents/MacOS/` executables.
- `StatusItemController` keeps a `1.8s` grace period on auto-popups and uses `orderFrontRegardless()` when inactive.
- `MenuBarPanel` and `AppRepairView` expose 1-click **Privacy & Security** (plus **Finder** / **Open App**) fallback buttons whenever macOS still requires System Settings approval.

## Evidence

- `Housekeeping/Sources/AppRepair/BlockedAppWatcher.swift`
- `Housekeeping/Sources/AppRepair/AppRepairEngine.swift`
- `Housekeeping/Sources/MenuBar/StatusItemController.swift`
- `Housekeeping/Sources/MenuBar/MenuBarPanel.swift`
- `Housekeeping/Sources/UI/AppRepairView.swift`
- `HousekeepingTests/SafetyTests.swift` (`extractAppPath` `file://` and quoted-path assertions)
