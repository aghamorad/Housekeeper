# Failure 017 — Route Sweep Catalog Honesty, Premature Cancellation & 940pt Header Collapse

**Date:** 2026-12-22
**Severity:** High (wrong server counts, broken ExpressVPN slugs, premature disconnect/connect aborts, 220pt vertical-letter header collapse at 940×620)

## Summary

Auditing Housekeeper's Route Sweep module alongside standalone RouteSweep against installed macOS clients (`Surfshark 4.31.1`, `Windscribe 2.25.8`, `ExpressVPN 14.3.1`) revealed:

1. **Server loading, parsing & counting parity defects:**
   - ExpressVPN country-only slugs produced empty `city`/`connectID` and collided on `RouteTarget.id`; 9 country slugs failed ISO matching.
   - Windscribe ignored live `windscribe-cli locations` (201 active POPs) in favor of older bundled JSON and did not normalize `"US East"` / `"Canada East"` to `"United States"` / `"Canada"`.
   - Surfshark sorted static IP nodes (`de-fra-st001.prod.surfshark.com`) ahead of standard clusters (`de-fra.prod.surfshark.com`), faked UDP protocols (`wireguard`, `openvpnudp`) via TCP/ICMP, and reported `"Page"` fetch / `"carried traffic"` for direct probes.
   - `routeBreakdownWording` printed `N routes (X loc × Y proto)` even when Windscribe ports multiplied the route count.

2. **Premature cancellation & engine lifecycle bugs:**
   - `waitForSettled(.connected)` aborted after 0.5s if the VPN client had not left `.disconnected` yet; `waitForSettled(.disconnected)` aborted the entire run after 6 `.unknown` polls (~1.5s).
   - `stop()` cleared `isRunning` immediately while leaving teardown untracked, allowing a resumed run to race against the previous disconnect.
   - `nil` direct probes dropped targets from `results` while incrementing `completedCount`; terminal auth/daemon errors looped through remaining targets; Quick Start rows could start live tunnels without explicit consent when no VPN was already connected.

3. **940×620 Header collapse & Simple mode clutter:**
   - `isCompact = proxy.size.width < 860` left full text toolbar buttons active at `940px` next to `.layoutPriority(1)` `titleBlock`, squeezing `Refresh`, `Update List`, and `Clear` into 220pt-tall vertical single-letter stacks (`R/e/f/r/e/s/h`) and pushing the server list off-screen.
   - Simple mode had a redundant intro box, 5 tall radio cards, and always-visible 2-line log explanation pushing core steps below the fold.

## Root Cause

- Missing first-class `connectIdentifier`, `serverType`, `ProtocolAvailability`, `VerificationMode`, `RouteAccounting`, and `RouteStopReason` models.
- Missing startup grace window (`startupGrace`) and run-generation tracking (`activeRunID` + `isStopping` + `waitForIdle()`) in `RouteEngine`.
- Coupling the single/two-pane breakpoint (`< 860pt`) to the toolbar icon-collapse breakpoint instead of collapsing toolbar text independently below `1140pt` with `.fixedSize()` protection.

## Detection & Prevention

- **Catalog & engine parity:** `RouteModels.swift`, `RouteProviders.swift`, `RouteEngine.swift`, `RouteProcess.swift`, `RoutesModel.swift`, `RouteLog.swift`, and `RouteExporter.swift` now enforce the exact same catalog normalization, `RoutePlanBuilder`, honest direct-vs-tunnel verification, balanced `RouteAccounting`, startup grace, terminal error classification, and explicit live-tunnel consent (`requestStartSweep()` / `requestStartLazySweep()`).
- **UI regression guard:** `RoutesView.swift` collapses toolbar buttons independently (`toolbarCompact = proxy.size.width < 1140`) with `.fixedSize()`, keeps `isCompact = proxy.size.width < 860`, uses `.zoomSystemFont` everywhere (0 raw `.font(.system(size:)`), and renders honest protocol availability badges and `Static IP` tags.
- **Deterministic regression suite:** `bash script/test_routes.sh` (`HousekeepingTests/RoutesTests.swift`, 12 cases `HK-01`–`HK-12`) plus `script/check_harness.py` static drift checks.

## Evidence

- Verified `bash script/typecheck.sh` (`-warnings-as-errors`), `python3 script/check_harness.py`, `bash script/test_safety.sh` (534 assertions), `bash script/test_routes.sh` (12/12 PASS), `python3 script/test_background_mcp.py` (92 assertions), `python3 script/audit_ui_controls.py` (0 no-ops), `scan_ui_slop.py` (0 BAN / 0 WARN), and native BEFORE/AFTER screenshots at `940×620` and `1200×780` (Light + Dark).
