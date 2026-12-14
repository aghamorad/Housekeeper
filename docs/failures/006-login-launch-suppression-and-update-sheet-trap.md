# Failure 006: Full-Window Login Launch & Unclosable `Housekeeper Updates` Sheet

## Summary

On Mac boot/login, Housekeeper opened its full-screen-sized main window instead of staying quietly in background (menu-bar-only) mode. Then, when the automatic update check opened the **Housekeeper Updates** sheet, users became trapped inside the modal sheet with no Close button, no Escape dismissal, and no Update button.

## Root Cause

1. **Missed `loginwindow` launch detection & premature suppression expiry:**
   - macOS `SMAppService.mainApp` and System Settings Login Items launch `/Applications/Housekeeper.app` with no `--background` argument. `NSAppleEventManager.shared().currentAppleEvent` is already `nil` inside `applicationWillFinishLaunching` / `applicationDidFinishLaunching`, and `launchIsDefaultUserInfoKey` can be `true`, so `LaunchBehavior.shouldStartInMenuBarOnly` returned `false` even though LaunchServices recorded `parentASN="loginwindow"`.
   - `WindowOpener.beginSilentLaunchSuppression()` only watched `didBecomeKey`, `didBecomeMain`, and `didExpose` (which SwiftUI windows under `.accessory` mode can skip), and expired after 2.5s. Afterward, `ContentView`'s `.task { await appState.startSelfUpdateCheck() }` triggered `.alert("A New Housekeeper Update is Ready")` on the hidden `NSWindow`, pulling the main window back onto the screen.
2. **Trapped `Housekeeper Updates` sheet:**
   - `SelfUpdateView.swift` had no `Close` button in either the header or the bottom action bar and no `.onExitCommand` Escape handler.
   - Release `v0.38.13` lacked a `.zip` asset, causing `SelfUpdateChecker` to fall back to raw git commit comparison (`behindBy: 1`, `release: nil`) even when `SourceTreeLocator` had no source tree (`C3PO/Housekeeper` was also missing from candidates), hiding `Update & Install` and leaving only `Open on GitHub` and `Check Again`.

## Detection & Prevention

- **Runtime guards (`Core/Models.swift`, `AppDelegate.swift`, `MenuBar/StatusItemController.swift`, `UI/ContentView.swift`):**
  - Added `LaunchBehaviorPolicy` detecting `parentASN="loginwindow"` / `"launchd"` via `/usr/bin/lsappinfo info -only ParentASN pid:<pid>` alongside `--background`, `keyAELaunchedAsLogInItem`, and `launchIsDefault == false`.
  - Extended `WindowOpener` suppression to `NSWindow.didUpdateNotification` and `didChangeOcclusionStateNotification` synchronously on `@MainActor` for 8.0s with `alphaValue = 0`, and deferred `ContentView` startup alerts/sheets until `WindowOpener.shared.hasVisibleMainWindow` is true.
- **Escapable `SelfUpdateView` & asset-safe `SelfUpdateCheck` (`SelfUpdateView.swift`, `SelfUpdateCheck.swift`, `SelfUpdateEngine.swift`):**
  - Added top-right `xmark` close button, bottom `Close` button with `.keyboardShortcut(.escape, modifiers: [])`, and `.onExitCommand { appState.showSelfUpdate = false }`.
  - Added `SelfUpdateChecker.resolveTagWithoutAssetState` so a matching release tag without a zip asset resolves to `.upToDate` instead of a dead-end commit prompt, and added `C3PO/Housekeeper` to `SourceTreeLocator.candidates`.
- **Automated regression tests & drift checks:**
  - `HousekeepingTests/SafetyTests.swift` tests `LaunchBehaviorPolicy` (`loginwindow` vs `Finder`, `--background`, preference override) and `SelfUpdateChecker.resolveTagWithoutAssetState`.
  - `script/check_harness.py` verifies `LaunchBehaviorPolicy` `loginwindow` detection, `WindowOpener` `didUpdateNotification` suppression, `SelfUpdateView` `Close` + `.onExitCommand`, and release asset checks.

## Evidence

- `Housekeeping/Sources/Core/Models.swift` (`LaunchBehaviorPolicy`)
- `Housekeeping/Sources/AppDelegate.swift` (`LaunchBehavior`, `DockVisibility`)
- `Housekeeping/Sources/MenuBar/StatusItemController.swift` (`WindowOpener`)
- `Housekeeping/Sources/UI/ContentView.swift` (`maybePresentDeferredPrompts`, `FullScreenProbeView`)
- `Housekeeping/Sources/UI/SelfUpdateView.swift`
- `Housekeeping/Sources/SelfUpdate/SelfUpdateCheck.swift`
- `HousekeepingTests/SafetyTests.swift` & `script/check_harness.py`
