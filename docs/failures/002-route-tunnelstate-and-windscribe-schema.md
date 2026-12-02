# 002 — TunnelState "Disconnecting" Substring Collision & Windscribe 2.25.8 Schema Rename

## Summary
1. Windscribe `2.25.8` renamed `Login state:` / `Connect state:` to `Login:` / `Connection:` / `IP:`, breaking status detection.
2. `TunnelState.parse("Disconnecting")` returned `.connecting` because `"disconnecting"` contains the substring `"connecting"` and matched `.connecting` first.

## Root Cause
Exact key matching against one vendor CLI version and substring ordering in `TunnelState.parse`.

## Detection & Prevention
- `RouteModels.swift` checks `s.contains("disconnecting")` before `s.contains("connecting")`.
- Permanent regression assertions in `HousekeepingTests/SafetyTests.swift` verify `.disconnecting`, `.disconnected`, `.connecting`, and ExpressVPN `14.3.1+` `"Connected to <region>"`.

## Evidence
- Fixed in `Housekeeping/Sources/Routes/RouteModels.swift` and locked in `HousekeepingTests/SafetyTests.swift` + `script/test_safety.sh`.
