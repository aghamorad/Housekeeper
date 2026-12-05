# Failure 005 — Confusing RAM Totals, Double-Counted File Cache & Hidden Metal GPU Memory

- **Date:** 2026-12-06
- **Reported symptom:** On a 48 GB M5 Pro running `Qwen4-35B-A3B-oQ4e-mtp` in `oMLX.app`, Housekeeper showed ~40 GB RAM used while neither the menu bar Memory room nor Background Activity's searchable process list added up to 40 GB (and searching "oMLX" missed the `22 GB` `python3.11` server process).
- **Root causes:**
  1. `SystemVitals.readMemory()` used `(active_count + wire_count + compressor_page_count) * page`, which included active `external_page_count` (macOS disk File Cache — `~13 GB` from SSD-offloaded Qwen4 weights) even though macOS Activity Monitor excludes Cached Files from "Memory Used".
  2. `MenuBarPanel.swift` and `HousekeeperTopic.swift` divided `memoryUsed` by decimal `1_000_000_000` right beside `VitalsFormat.gigabytes(memoryTotal)` (binary `1_073_741_824`), artificially inflating the headline by `+7.4%`.
  3. `BackgroundActivity.swift` used `ps ... rss=` (`12 GB` for `omlx-server`) instead of `proc_pid_rusage(..., RUSAGE_INFO_V4)` `ri_phys_footprint` (`22 GB`), hiding ~10 GB of Apple Silicon Metal GPU buffers.
  4. `SystemVitals.readProcesses()` labeled `omlx-server` as `python3.11` from `proc_name`, and neither the Menu Bar Memory room nor Background Activity displayed the 4-part Activity Monitor breakdown (`Apps`, `Wired & GPU`, `Compressed`, `Cached Files`) or the reconciliation line (`Shown apps` vs. `macOS, kernel & root GPU`).
- **Fix & Permanent Guardrails:**
  - Added `Housekeeping/Sources/Core/MemoryBreakdown.swift` implementing Apple Activity Monitor's exact formula (`usedBytes = (internal - purgeable) + wired + compressed`; `cachedFilesBytes = external + purgeable` shown separately).
  - Unified binary GiB formatting (`VitalsFormat.gigabytesNumber`), added `oMLX Server` process resolution & `ProcessKnowledge` profile, upgraded `BackgroundActivity` to `ri_phys_footprint` + child-path search + Mac Memory Breakdown banner, and added reconciliation lines in both views.
  - Added unit tests in `HousekeepingTests/BackgroundAndMCPTests.swift` and drift checks in `script/check_harness.py`.
