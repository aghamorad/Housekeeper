# Failure 018: Empty-Catalog Selection Wipe on Relaunch, CLI Trust Boundaries, and PID Reap Proof

## Summary
During Pass 2 relaunch persistence testing (`HK-15`) and packaged-app acceptance verification:
1. Switching `RoutesModel.uiMode` from `.simple` to `.advanced` before `refreshAll()` populated `locations` invoked `pruneSelectionKeys()` against an empty `locations` array, wiping the user's restored `selectedKeys` and overwriting persisted defaults with `[]`.
2. `HK-05` previously asserted result counts without verifying terminal `.completed` fired once on a delayed last result, and `HK-09` checked `CancellationError` without proving the spawned `/bin/sleep` child PID was actually dead and reaped.
3. Vendor CLI resolution lacked persisted bundle-identity revalidation, relocation recovery, fail-closed untrusted path rejection, and explicit `incompatible` states for malformed/empty CLI outputs.

## Root Cause
- `pruneSelectionKeys()` did not guard against `locations.isEmpty`, confusing "catalog not loaded yet" with "saved server IDs removed from catalog".
- `RouteProcess.run` did not expose the spawned `childPID` or an `onSpawn` callback, preventing deterministic OS-level orphan verification.

## Detection & Prevention
- Guarded `pruneSelectionKeys()` with `guard !locations.isEmpty else { return }` in `RoutesModel.swift` and preserved selections on `.failed` catalog loads while displaying explicit error banners.
- Added trust-bounded `VPNClientLocator.validateOfficialCLIPath` / `resolveValidatedCLI`, explicit `CLIResolutionState` & `CatalogLoadState`, and `RouteProcess.childPID` / `isProcessAlive(_:)`.
- Upgraded `HK-05` (delayed last result + terminal `.completed` once), `HK-09` (real `/bin/sleep` child PID capture + `ESRCH` + `/bin/ps -p` zero-orphan proof), added `HK-13`..`HK-15` using byte-identical `HousekeepingTests/Fixtures/parity_fixture_v1.json`, added isolated packaged-app `--acceptance-fixture` verification (`primary` + real process `relaunch`), and verified Simple homepage `MostUsedAppsStore` deduplication, relaunch persistence, uninstall pruning, and Clear/Reset.
