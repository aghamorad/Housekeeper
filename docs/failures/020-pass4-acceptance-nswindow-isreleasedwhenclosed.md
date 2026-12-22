# Failure 020: `NSWindow.isReleasedWhenClosed` Double-Release `SIGSEGV` in `HousekeeperAcceptanceRunner`

## Summary
Independent Pass-3 acceptance observed `Housekeeper.app --acceptance-fixture ... --phase primary` write a passing 7/7 JSON report and then terminate with `SIGSEGV` (`-11`, `EXC_BAD_ACCESS` in `objc_release -> HousekeeperAcceptanceRunner.run(arguments:) -> RunnerDelegate`).

## Root Cause
AppKit sets `NSWindow.isReleasedWhenClosed = true` by default. `HousekeeperAcceptanceRunner.run(arguments:)` created `homeWin` and `routesWin` as Swift ARC locals and called `.close()` on both; AppKit released `homeWin` during `close()` while Swift ARC still retained a strong reference in the async coroutine frame. On return from `run(arguments:)`, Swift ARC called `objc_release` on the already-deallocated `NSWindow` (reproduced deterministically with `NSZombieEnabled=YES`: `*** -[NSKVONotifying_NSWindow release]: message sent to deallocated instance`, exit `133`).

## Detection & Prevention
- Set `homeWin.isReleasedWhenClosed = false` and `routesWin.isReleasedWhenClosed = false` and detach `orderOut(nil)` + `contentView = nil` before `.close()` in `Housekeeping/Sources/HousekeepingApp.swift`.
- Verified isolated Pass-4 universal candidate under `NSZombieEnabled=YES MallocScribble=1` (primary exit `0`, relaunch exit `0`) and 5 consecutive fresh primary + relaunch invocations (all exit `0`, zero crash reports).
