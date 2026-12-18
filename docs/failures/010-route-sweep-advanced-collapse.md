# Route Sweep advanced list collapsed and hid datacenters

## Summary

In Route Sweep's Advanced mode the location list was nested inside its own
`ScrollView` inside a fixed-height column. On any window shorter than the
design height (the app's own minimum is 940×620, and Morad runs enlarged
text), the list was compressed to zero height — no countries, no cities, no
datacenters — while the "One per city / Every datacenter" switch stayed
grouped by city. It looked as though Advanced only allowed one server per
country. Resizing also squeezed the header buttons and clipped the results
column.

## Root Cause

1. `RoutesView.serversSection` put the rows in a nested `ScrollView` with
   `.frame(maxHeight: .infinity)` under a non-scrolling header/provider block;
   SwiftUI gave the remaining space to the provider and run bar, leaving the
   list 0pt tall. The outer column was not a scroll view at all.
2. The two-column layout demanded 404pt + a ≥620pt results stage, wider than
   the app's minimum content width, so the results text clipped and the
   header could not fit its labelled buttons.
3. Switching Simple → Advanced kept `granularity == .city`, so the Advanced
   list showed one row per city with the datacenters hidden behind a collapsed
   country disclosure.

## Detection & Prevention

- `Route Sweep` now opens Advanced on `.datacenter` granularity, preserving
  exactly the previously picked representative per city
  (`RouteSelectionPolicy.representativeDatacenterIDs`), and expands the
  countries containing the picks.
- The advanced list lives directly in the single settings `ScrollView` (no
  nested list scroll view), so it can never be squeezed to zero height.
- Below 860pt content width the screen switches to a Setup / Results single
  pane with the run bar always visible; secondary toolbar actions become
  44pt icon-only glass capsules with help/accessibility labels.
- `script/check_harness.py` asserts the compact layout, icon-only collapse,
  Advanced-mode granularity, and the single outer scroll view.
- `HousekeepingTests/SafetyTests.swift` covers the city↔datacenter selection
  policy (representative preserved on Advanced, all members on manual toggle).

## Evidence

- `Housekeeping/Sources/UI/RoutesView.swift` (`GeometryReader` compact switch,
  `advancedSettings(compact:)`, `serversSection`, `toolbar(compact:)`)
- `Housekeeping/Sources/Routes/RoutesModel.swift` (`enterAdvancedMode()`)
- `Housekeeping/Sources/Routes/RouteModels.swift` (`RouteSelectionPolicy`)
- Visual check: window resized to 960×760 before the fix showed no location
  rows; after the fix the Setup pane lists every country/city/datacenter.
