# The Network and system sidebar dropdown came back collapsed

## Summary

After updating to Housekeeper 0.38.21, the **Network and system** disclosure in
the sidebar was collapsed even though Morad had it open
(`housekeeper.networkExpanded = true`). Clicking it still worked, so the
disclosure itself was healthy; the saved state had simply been abandoned.

## Root Cause

0.38.21 changed the two sidebar `@AppStorage` keys from
`housekeeper.networkExpanded` / `housekeeper.sidebarMoreTools` to new `.v2`
names to make the groups default collapsed. A renamed `@AppStorage` key starts
at its default (`false`); it does not read the old key, so every saved
open/closed choice was discarded. The collapsed state was therefore not the
reader's choice, and the sidebar looked broken after the update.

## Detection & Prevention

- `JobBar` again reads `@AppStorage("housekeeper.networkExpanded")` and
  `@AppStorage("housekeeper.sidebarMoreTools")`. First-time launches still start
  collapsed (the default is `false`); existing saved values are honored.
- `script/check_harness.py` asserts both original keys are present in
  `Housekeeping/Sources/UI/ContentView.swift` and that neither `.v2` sidebar key
  remains.
- The dashboard's `housekeeper.showAllToolsOnDeck.v2` key is unchanged: its
  collapsed default was intentional and never had a saved value to preserve.

## Evidence

- `Housekeeping/Sources/UI/ContentView.swift` (`JobBar` `@AppStorage` lines)
- `script/check_harness.py` (Sidebar disclosures check)
- Live: after installing 0.38.22 with `housekeeper.networkExpanded = true`,
  the Network and system group is open and the old preference toggles it.
