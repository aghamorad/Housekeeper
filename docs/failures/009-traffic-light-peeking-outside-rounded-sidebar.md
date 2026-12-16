# Traffic-Light Close Button Peeking Outside Rounded Liquid Glass Sidebar

## Summary

In Housekeeper's Liquid Glass mode, the red close button (`AXCloseButton`) visibly poked outside the top-left curved corner of the `28pt` rounded sidebar sheet (`ContentView.swift`).

## Root Cause

- `ScreenChrome` renders two separated `28pt` continuous-corner Liquid Glass sheets inside `.padding(6)` with `.ignoresSafeArea(.container, edges: .top)`.
- Without an `NSToolbar`, AppKit's `.windowStyle(.hiddenTitleBar)` falls back to a compact `32pt` titlebar and anchors the standard traffic lights at `(x=10, y=7)` relative to the window — which places `AXCloseButton` at `(x=4, y=1)` relative to the `6pt`-inset `28pt`-radius sidebar sheet, protruding past the rounded corner arc.
- Calling `setFrameOrigin` directly on `standardWindowButton(...)` is fragile because `NSTitlebarView.layout()` snaps the buttons back to `(9, 9)` on resize and focus transitions.

## Detection & Prevention

1. Attach an empty `NSToolbar` with `window.toolbarStyle = .unified` in `AppDelegate.configureMainWindow` when Liquid Glass mode is active (and `nil` in Classic 9 or Full Screen). This opts the window into macOS's native unified titlebar geometry (`(19, 19)` from window top-left, `(13, 13)` inside the `6pt`-inset sidebar sheet).
2. Hide `Decoration` and `ToolbarView` layers inside `AppDelegate.clearTitlebarChrome(in:)` so zero toolbar backdrop or hairline draws across the transparent window, and use `CommandGroup(replacing: .toolbar)` in `HousekeepingApp.swift` so macOS does not inject Show/Customize Toolbar menu items while keeping `View -> Enter Full Screen` intact.
3. Enforced in `script/check_harness.py` and documented in `macos-app-craft/references/hovering-liquid-glass-blueprint.md`.

## Evidence

- `Housekeeping/Sources/AppDelegate.swift` (`configureMainWindow`, `clearTitlebarChrome`)
- `Housekeeping/Sources/HousekeepingApp.swift` (`CommandGroup(replacing: .toolbar)`)
- `Housekeeping/Sources/UI/ContentView.swift` (`WindowFullScreenConfigurator`, `JobBar.modernSidebar` `.padding(.top, 42)`)
- Live AX check on `Housekeeper.app`: `AXCloseButton` moved from `(10, 7)` to `(20, 19)` relative to window (`(14, 13)` inside sidebar), `AXFullScreenButton` `enabled = true`, visually verified via `screencapture`.
