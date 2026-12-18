# Menu-bar-only Housekeeper still showed in Dock Recents / Command-Tab

## Summary

With **Show in Dock** turned off (`housekeeping.showInDock = 0`), Housekeeper
still appeared in the Dock's **Recent Applications** section (the icon strip
Morad showed on 2026-12-19), and a launch from System Settings still ran as a
regular foreground app in the Command-Tab switcher. The setting claimed it was
hidden from the Dock and Command-Tab, but that was not true in practice.

## Root Cause

1. `Info.plist` had no `LSUIElement`, so every launch began as a regular app.
   Only after `applicationDidFinishLaunching` called `DockVisibility.apply`
   did it become `.accessory`; a launch initiated by System Settings could
   finish as foreground, leaving the Dock/Command-Tab entry behind.
2. The Dock's `recent-apps` list is separate from the activation policy.
   Launching an app records its tile there even after the app switches to
   accessory, and nothing ever removed it.
3. The policy was applied only once during startup, before SwiftUI finishes
   building its WindowGroup scene, with no re-assertion afterwards.

## Detection & Prevention

- `Info.plist` now sets `LSUIElement = true`. Housekeeper is born accessory:
  no Dock bounce, no Command-Tab entry, no Dock/Recents pollution. If
  **Show in Dock** is on, `DockVisibility` switches it to `.regular` in
  `applicationDidFinishLaunching` (and again on the next runloop and after
  0.5s, to beat SwiftUI scene creation).
- With Show in Dock off, `DockRecentApps.removeHousekeeper()` filters the
  Dock's `recent-apps` preference through the pure
  `DockRecentsPolicy.filteredRecentApps` (by bundle id and resolved app path)
  and asks the Dock to reload only when an entry was actually removed.
- Toggling Show in Dock off in Settings also cleans Recents immediately.
- `HousekeepingTests/SafetyTests.swift` covers the filter (remove own tile,
  keep other apps). `script/check_harness.py` asserts `LSUIElement`, the
  cleanup wiring, and the test.
- Settings copy now names Dock, Dock Recents, and Command-Tab.

## Evidence

- `Housekeeping/Info.plist` (`LSUIElement`)
- `Housekeeping/Sources/AppDelegate.swift` (`DockVisibility`, `DockRecentApps`)
- `Housekeeping/Sources/Core/DockRecentsPolicy.swift`
- `Housekeeping/Sources/UI/SettingsView.swift`
- Live check: `lsappinfo` reported `type="UIElement"` after launch and after
  toggling Show in Dock off; Dock `recent-apps` no longer contained
  `com.housekeeping.app`.
