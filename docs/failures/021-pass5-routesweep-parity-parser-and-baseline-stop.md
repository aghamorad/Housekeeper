# Failure 021 — Pass 5 Route Sweep Shared-Behavior Parity, Parser Honesty, and Baseline Stop Isolation

## Context
After standalone RouteSweep Pass 4 uncovered 9 concrete parser, CLI-discovery, engine-lifecycle, and UI-honesty defects, an audit of Housekeeper's integrated Route Sweep confirmed that all 8 macOS-applicable defects existed in Housekeeper (`RouteModels.swift`, `RouteProviders.swift`, `RouteEngine.swift`, `RoutesView.swift`).

## Reproduced Defects Ported to Housekeeper
1. `TunnelState.parse("Not connected")` returned `.connected` because `"connected"` matched before `"not connected"`.
2. `ExpressVPNProvider.parseRegions` and `WindscribeProvider.parseLocationsFromCLIText` accepted CLI error, warning, and timestamp prose as synthetic server entries.
3. `WindscribeProvider.protocolOptions` and `loadLocationsFromCLI` parsed stdout without checking `exitCode == 0` and used greedy `parseIntList` (turning `"Error 404"` into port `404`).
4. `SurfsharkProvider.probeDirectRoute` fell back to TCP `443/1443` on unknown/unsupported protocols instead of recording `.skipped`.
5. `VPNClientLocator.findCLIInBundleOnly` searched a hardcoded subdir list missing `Contents/Resources/bin`, contradicting `VendorSigningPolicy.defaultAllowedSubdirs`.
6. `RouteEngine.completedCount` tracked `accounting.tested` instead of `accounting.processed`, and `stop()` during `measureBaseline()` re-fired sweep `onFinish?(false)` and overwrote `stopReason`.
7. Windscribe and ExpressVPN cache fallbacks reported `.loaded` instead of `.degradedFallback(...)`, and `RoutesView` masked CLI trust/schema failures (`untrustedPathRejected`, `incompatible`, `stale`) as `"signed out"` while hiding `catalogMetadata.summaryLine` when `totalServers == 0`.
8. `RoutesView` advanced region filter chips used a horizontal `ScrollView` that clipped trailing chips, and `winnerCard`/`useLine` exposed raw `"DAUSOS"` jargon.

## Fixes & Permanent Guards
- Fixed all 8 defects narrowly in `RouteModels.swift`, `RouteProviders.swift`, `RouteEngine.swift`, and `RoutesView.swift` while preserving Pass-4 `NSWindow` teardown (`isReleasedWhenClosed = false`), mascots, normal Simple Home (`Most-Used Apps`), `.zoomSystemFont`, and `compactPane`.
- Added deterministic tests `HK-16`, `HK-17`, and `HK-18` in `HousekeepingTests/RoutesTests.swift`, packaged check `A6_parser_honesty_and_unsupported_proto` in `HousekeepingApp.swift`, and static drift guards in `script/check_harness.py`.
