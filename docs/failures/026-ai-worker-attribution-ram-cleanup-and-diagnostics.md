# Failure 026 — Opaque AI Workers, Misattributed WebKit Rows, Placebo RAM Purge, GPU Bloat & Silent Background Waste

## Symptoms
1. Heavy local speech and Python workers (including multi-GB MLX sidecars and local FastAPI servers on port 3900) appeared as opaque `python3.11` or `uvicorn` rows with generic gray icons.
2. Every `com.apple.WebKit.*` XPC process was hardcoded as `"Safari Web Pages"` with Safari's icon even when Safari was closed and another desktop app owned the web view.
3. Users could not tell whether a large local AI process in `TOP MEMORY` or Local Models was actively computing (`Active`), sitting idle holding gigabytes of unified RAM (`Idle · model in RAM`), or running unloaded (`Waiting · unloaded`).
4. Clicking Free RAM ran a placebo `malloc` + `/usr/sbin/purge` pass that did not unload idle AI models and risked pushing active apps into swap.
5. Translucent menu bar popover cards and an attention-grabbing sleep-blocker pill allowed background desktop text to bleed through `TOP MEMORY`.
6. Standard `ps` RSS hid Apple Silicon IOAccelerator/MLX GPU memory leaks, while eager stdio MCP servers and fast-looping (`<60s`) offline LaunchAgents wasted RAM and wakeups silently.

## Root Cause
- `SystemVitals.swift` only inspected the first 4 command-line arguments and a small fixed list of runtimes; `ProcessKnowledge.swift` and `ProcessIconProvider` hardcoded `WebKit` → Safari without consulting `lsappinfo`.
- `SystemVitals.freeRAM()` attempted OS cache eviction (`/usr/sbin/purge`) instead of coordinating real model unloads and idle worker releases with explicit user confirmation.
- `AIWorkstationAuditor` counted MCP processes via RSS without checking whether target GUI apps were open or whether one parent spawned duplicate helpers, and checked `launchctl list` without inspecting `~/Library/LaunchAgents/*.plist` `ThrottleInterval` or `StandardErrorPath` tails.

## Permanent Fix & Regression Guards
- Added `ProcessKnowledge.classifyWorker(...)`, cached `lsappinfo` WebKit owner resolution (`parseLSAppInfoWebKitOwner`), `AIWorkerStateClassifier`, `AIMemoryBloatTracker` (real `phys_footprint` + swap trend), and `RAMCleanupPlanner`.
- Replaced the `/usr/sbin/purge` placebo with an interactive, confirmation-gated **Clean Up RAM** checklist that protects active renders/inference, uses real APIs (oMLX `/admin/api/models/.../unload`, VoiceStudio `/system/flush-memory?unload_model=true`), and reports honest Before → After memory figures.
- Upgraded `AIWorkstationAuditor` + `AIWorkstationView` to surface `phys_footprint` MCP groups, target-app-closed & duplicate-spawn flags with config provenance, and LaunchAgent fast-loop (`<60s`) + stderr diagnostics on panel open only (`0.0%` idle CPU).
- Locked in `HousekeepingTests/SafetyTests.swift` and `script/check_harness.py` (including an explicit ban on `/usr/sbin/purge` in `SystemVitals.swift`).
