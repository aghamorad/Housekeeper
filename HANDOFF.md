# Public release checkpoint — Housekeeper 0.38.37

See `CHANGELOG.md` for the release changes and `docs/failures/` for the regression record (27 notes). This release keeps every feature from 0.38.36 while delivering a full lean-runtime performance overhaul: eliminates the 54% background-window CPU trap (`isMovableByWindowBackground` + unpaused `.repeatForever` animations), moves `SystemVitals` process scanning and `lsappinfo` WebKit owner lookups completely off `@MainActor`, pre-resolves menu bar row metadata and caches `nil` icons so SwiftUI `body` performs zero syscalls, makes `FanController` strictly on-demand and thread-safe (`0.0%` idle CPU when closed), and adds the permanent `script/test_runtime_perf.py` live CPU/RAM/stack-sampling gate.

Local maintainers should keep detailed private worklogs outside the public source tree.
