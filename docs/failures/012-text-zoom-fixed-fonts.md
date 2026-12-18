# ⌘+ / ⌘- did nothing: fixed point fonts ignored text zoom

## Summary

Housekeeper advertised app-wide text zoom (⌘+ / ⌘- / Settings → Text Size),
but pressing the shortcuts changed a stored step without resizing the
interface. Morad reported "you can't make it bigger and smaller with command
+ and -".

## Root Cause

1. `HousekeepingSurface` mapped `housekeeping.textZoomStep` to
   `.dynamicTypeSize(...)`, but the interface is drawn mostly with explicit
   fixed point sizes (`.font(.system(size: 11))`, `.font(.custom("Avenir Next",
   size: 15))`). `Font.system(size:)` does not scale with Dynamic Type, so
   nothing changed for ~800 font calls. `UIStyle` fonts were fixed sizes too.
2. The menu shortcuts required SwiftUI's command dispatch; a menu-bar-only
   (`LSUIElement`) app can have no key menu bar, so a shortcut could be missed
   altogether.

## Detection & Prevention

- New `Core/TextZoom.swift` owns the step→scale mapping, clamping, a
  `\.textZoomScale` environment value, and `zoomSystemFont` / `zoomCustomFont`
  view modifiers. `HousekeepingSurface` injects the scale; `UIStyle.resolve`
  takes the scale for theme fonts; all explicit point-size font calls were
  converted to the zoom modifiers (a handful of titles use
  `TextZoom.systemFont` / `customFont` in conditionals).
- `AppDelegate` installs a local `NSEvent` key monitor for ⌘= / ⌘+ / keypad +,
  ⌘- / keypad -, ⌥⌘0 (reset text size — leaving ⌘0 for Dashboard), and ⌥⌘S — independent of the menu bar, so it works in
  menu-bar-only mode. The View menu still lists the shortcuts.
- `script/check_harness.py` fails if any `.font(.system(size:` call bypasses
  `TextZoom`, or if the scale/keyboard wiring disappears.
- `HousekeepingTests/SafetyTests.swift` checks step 0 = 1.0, larger/smaller
  scales, clamping, and reset.

## Evidence

- `Housekeeping/Sources/Core/TextZoom.swift`
- `Housekeeping/Sources/UI/ContentView.swift` (`HousekeepingSurface`, `UIStyle.resolve` calls)
- `Housekeeping/Sources/UI/RetroStyles.swift` (`UIStyle.resolve(textScale:)`)
- `Housekeeping/Sources/AppDelegate.swift` (`installKeyboardShortcuts`)
- Verified live: ⌘= raises `housekeeping.textZoomStep` and visibly enlarges the
  window's text; ⌘- lowers it; ⌘0 resets.
