# Network and system looked and clicked differently from More Tools

## Summary

The sidebar's **Network and system** group used SwiftUI's native
`DisclosureGroup`, while **More Tools** used a hand-built header. The native
control drew its chevron on the leading (left) edge and only its small triangle
reliably responded to clicks, so clicking the words "Network and system" did
nothing. More Tools had its chevron on the trailing (right) edge and the whole
row opened it. Two identical-looking groups in one sidebar behaved in two
different ways.

## Root Cause

`JobBar` mixed two disclosure implementations: `DisclosureGroup("Network and
system", ...)` for one group, and a custom `Button` + right-hand chevron for the
other. On macOS, `DisclosureGroup` places its chevron on the leading edge and
keeps the hit target on that triangle; a plain button style elsewhere in this
codebase already showed its header stops taking clicks entirely. The mismatch
surfaced after 0.38.21 changed the sidebar to calmer, collapsed groups and
0.38.22 restored the saved open state, because the opened Network and system
group then showed its leading chevron next to the trailing-chevron More Tools
header.

## Detection & Prevention

- Extracted `sidebarDisclosure(_:isExpanded:onToggle:content:)` in `JobBar`:
  a `VStack` with a full-width `Button`, trailing `chevron.right` rotated 90°
  when open, `contentShape(Rectangle())` over the whole row, the same
  `guidedHome ? 44 : 32` height and a collapsed/expanded accessibility value.
  Both **Network and system** and **More Tools** call it.
- `script/check_harness.py` asserts both calls exist, no
  `DisclosureGroup("Network and system"` remains, `sidebarDisclosure` is
  defined, and the whole-row `contentShape(Rectangle())` is present.

## Evidence

- `Housekeeping/Sources/UI/ContentView.swift` (`JobBar` `sidebarDisclosure`,
  both group calls, right-hand chevron rotation)
- `script/check_harness.py` (Sidebar disclosures check)
- Live: 0.38.23 shows both chevrons on the right; clicking the row label opens
  and closes Network and system, and the saved state survives relaunch.
