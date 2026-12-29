## 0.38.42 (build 118) — prospective full desktop update, not released

- Source integration: embedded Bookbind 1.5.5 version/source ownership and generic local processing, conservative Media Studio subprocess/output/recovery handling, isolated acceptance path guard.
- Fresh exact universal FFmpeg/ffprobe, llama.cpp and security-refreshed frozen Bookbind (actual Python3.15.3, Expat2.11.0, OpenSSL3.5.10 component version/API-image checks both slices; unused LZMA/XZ and Zstandard native/archive dependencies excluded and absence verified) dependency checks completed separately; see the [runtime dependency lock](docs/runtime-dependency-lock.json) and [provenance](docs/full-desktop-runtime-provenance.md). No old vendor runtime is eligible for this candidate.
- Retired legacy package/CI restoration routes are held pending the reviewed fresh-runtime recipe. The complete native application, public release, helper/runtime interoperability and redistribution clearance remain unverified. This entry is a source candidate, not a downloadable release announcement.

## 0.38.40 — Stale `/private/tmp` & Per-User Compiler Cache Sweeping + Hermes & NuGet Caches

- **Stale User-Owned Temp & Compiler Cache Scanning (`CleanerScanner.swift`, `ProtectedDataPolicy.swift`):** Clean Up now detects stale (≥ 6h old), user-owned (`uid == getuid()`) leftovers in `/private/tmp` (≥ 1 MB) and macOS's per-user Darwin temp/cache folders (`T/` and `C/`, ≥ 10 MB — e.g. `clang` module caches, Blender/Metal shader caches, and stale `siriactionsd`/agent build dirs). Strictly 1 level deep, zero idle overhead, skips active recent items, sockets, symlinks, system UI caches (`com.apple.dock.iconcache`, `com.apple.iconservicesagent`, `com.apple.FontRegistry`, `com.apple.Safari.SafeBrowsing`), and APFS clone buckets (`X/` such as `com.google.Chrome.code_sign_clone`). `ProtectedDataPolicy` explicitly refuses moving `/private/tmp`, `/private/var/folders`, or `T/`/`C/`/`X/`/`0/` root buckets themselves.
- **Hermes & NuGet Download Caches (`CleanerScanner.swift`, `ModelStorageGuard.swift`):** Added `~/.hermes/cache/pnpm` and `~/.hermes/cache/uv` to AI Junk (keeping Hermes profiles, sessions, and plugin metadata strictly untouched) plus `~/.nuget/packages` and `~/.local/share/NuGet/http-cache` to Developer Leftovers, with accurate `.reDownload` rebuild-cost labels and regression tests in `SafetyTests.swift`.

## 0.38.39 — Learned Paths Memory, On-Demand AI Folder Identification & Modern AI/Dev Rule Pack (Zero Idle Overhead)

- **Expanded Built-In AI & Dev Rules (`Rules/hermes.json`, `cursor.json`, `rust.json`, `opencode.json`, `dsh.json`, `voicestudio.json`):** Recognizes `.hermes`, `.cursor`, `.cargo` / `.rustup`, `.config/opencode`, `.dsh`, and `VoiceStudio` out of the box with plain-English descriptions instead of generic `"no record of this path"` notices.
- **Persistent O(1) Learned Path Memory (`LearnedPathMemory.swift`, `AppState.swift`):** Stores user-approved folder explanations locally in `~/Library/Application Support/Housekeeper/LearnedPaths.json` with zero disk I/O during list scrolling, zero timers, and strict informational-only separation (never weakens `CleanupSafetyPolicy`).
- **On-Demand, Zero-RAM-Spike "Identify & Remember" + "Look Up Online" (`LearnedPathMemory.swift`, `ContentView.swift`):** Adds opt-in **Identify & Remember** and **Look Up Online** buttons in Findings' `DetailPane`. Identification runs strictly off `@MainActor` only when clicked, collects only bounded non-secret clues (strictly filtering `.env`, keys, tokens, cookies, databases, and private history), uses **Apple Intelligence (`FoundationModels`)**, an **already-loaded** `oMLX` model, or an **already-running** `Ollama` model (never cold-loading extra models into RAM), and falls back instantly to a 0-RAM local clue analyzer so you can review and save any folder's explanation for every future scan.

## 0.38.38 — Active-Use Speed Pass, Instant Findings Clicks & Plain-English oMLX / `.cache` Guides

- **Finder-Matching APFS Free Space + Purgeable Transparency (`OverviewView.swift`, `SystemVitals.swift`, `MenuBarPanel.swift`, `HousekeeperView.swift`, `HousekeeperTopic.swift`, `HousekeepingCLI.swift`, `Models.swift`):** Switched Dashboard, Menu Bar Disk tile/detail, External Drives, Housekeeper chat context, and CLI/MCP vitals from raw `volumeAvailableCapacityKey`/`.systemFreeSize` (binary GiB) to `volumeAvailableCapacityForImportantUsageKey` formatted in decimal GB (`VitalsFormat.diskGigabytes` / `Int64.diskReadable`), matching macOS Finder & System Settings while showing how much is macOS APFS purgeable space whenever purgeable ≥ 1 GB (RAM stays strictly binary GiB matching Activity Monitor).
- **Eliminated Findings Click Beachball Freeze (`SafetyPolicy.swift`, `AppState.swift`, `ContentView.swift`):** Clicking any row across thousands of scan findings previously re-ran `CleanupSafetyPolicy.assess(_:)` (thousands of synchronous `realpath`/`stat`/working-copy syscalls) and `O(N log N)` sorting on `@MainActor`. Moved `Classifier().classify` and `CleanupSafetyPolicy.assessAll(_:)` into the background scan task, made `cleanupAssessment(for:)`, `recommendedCleanupItems`, and `inspectedItem` O(1) dictionary/array lookups, cached `ResultsScreen`'s filtered/sorted groups across `inspectedItemID` selection changes, and removed `@EnvironmentObject appState` from every `FindingRow`.
- **Crisp Unclipped Sort Pills (`ContentView.swift`):** Gave the 5 Findings sort pills (`Recommended`, `Largest`, `Smallest`, `Last Used`, `A–Z`) their own full-width row with `.fixedSize(horizontal: true, vertical: false)` so labels never crush into `... | L... | S... | Las...`.
- **Recognized oMLX & Plain-English `.cache` / Hugging Face Guides (`Rules/omlx.json`, `BoundedScanner.swift`, `ModelStorageGuard.swift`, `Models.swift`):** Added the `oMLX` (`app.omlx`) rule (`.omlx/models` as `downloadedModels`, `.omlx/cache` as rebuildable prompt/KV cache, `.omlx/logs` as logs), added `.cache`, `.omlx`, and `.ollama` to `structuralDotDirectories` so parent containers stop double-counting their already-enumerated children (e.g. `~/.cache` on top of `~/.cache/huggingface`), protected `~/.omlx` in `ModelStorageGuard` while keeping `.omlx/cache` cleanable, and added plain-English `readerGuide` explanations for `.omlx/models`, `.omlx/cache`, `~/.cache`, and `~/.cache/huggingface`.
- **Buttery Menu Bar Scrolling & Isolated Redraws (`MenuBarPanel.swift`):** Switched all 4 menu bar process lists (`TOP MEMORY`/`TOP CPU` and Processor/Memory/Battery detail rooms) from eager `VStack` to `LazyVStack`, scoped `DriveHealthEngine` into a dedicated `MenuBarDiskDriveHealthSection` child view (removing a root `@ObservedObject` invalidation source), and replaced redundant inner scrolled `.liquidGlassChrome` backdrop-blur passes with crisp frosted surfaces + specular rims (keeping true Liquid Glass on pinned hero/footer/detail shells).
- **5–10× Faster AI Workstation Scan (`AIWorkstationAuditor.swift`):** Parallelized all 8 independent audit phases (`wiring`, `MCP services`, `LaunchAgents`, `permissions`, `leftovers`, `skills parity`, `external volumes/symlinks`, `endpoints/AWDL`) via `DispatchGroup`, replaced sequential `/usr/bin/nc` subprocesses with parallel native non-blocking POSIX TCP `connect()` + `poll()` probes (`250 ms` timeout), and upgraded `directorySize` to bulk kernel metadata (`enumerator(at:includingPropertiesForKeys:)`).
- **Zero-Hitch Dashboard Launch & Idle Cache Trim (`OverviewView.swift`, `ContentView.swift`, `AppState.swift`):** Moved Dashboard `MostUsedAppsStore` Spotlight + `/Applications` bundle enumeration off `@MainActor` via `refreshInBackgroundIfNeeded()` (60s TTL cache, preserving synchronous `refresh()` for tests), staggered non-urgent startup tasks (`startSelfUpdateCheck` +1.8s, `runWeeklyTerminalHealthCheckIfNeeded` +2.5s), and added `AppState.trimIdleCaches()` on main-window close.
- **Hard Timeouts & Zero `Thread.sleep` Across CLI Helpers (`HousekeeperDiagnostics.swift`, `DNSEngine.swift`, `BatteryHealthEngine.swift`, `SystemVitals.swift`, `AppDelegate.swift`):** Added bounded `DispatchSemaphore` + async pipe-drain timeouts to `HousekeeperDiagnostics.runCommand` (default 5s), consolidated `DNSEngine`'s 8 unbounded `waitUntilExit()` calls into `runBounded(...)`, routed `BatteryHealthEngine` and `SystemVitals` (`pmset`/`lsof`) through bounded runners, and removed the remaining `Thread.sleep` polling loops.

## 0.38.37 — Lean Runtime Performance Overhaul (0.0% Idle CPU, Off-Main-Thread Vitals & Live Perf Gate)

- **Eliminated 54% Background Window CPU Burn (`AppDelegate.swift`, `SettingsView.swift`, `Motion.swift`, `ModernChrome.swift`, `CloudflareVPNView.swift`):** Removed `isMovableByWindowBackground = true` on the full SwiftUI main and Settings windows (preserving native unified-titlebar dragging without triggering AppKit's `_resetDragMargins` whole-tree RenderBox walk on every frame), fixed `OnScreenProbe` to observe `NSApplication` activation notifications on `NSApp`, and gated `.repeatForever` animations (`BreathingHaloModifier`, `ProgressBar`, `HeroMeter`, `CloudflareVPNView`) on `MotionBudget.shared.isTicking && onScreen && !reduceMotion` with `Transaction(disablesAnimations: true)` cancellation.
- **Zero Main-Thread Stalls on Menu Bar Open (`SystemVitals.swift`, `ProcessKnowledge.swift`):** Moved all `SystemVitals.sample()` and `scanBackgroundAIBloat()` work off `@MainActor` onto `Task.detached` with `isSamplingInFlight` / `isBackgroundBloatInFlight` guards, collapsed triple PID loops into a single pass, deduplicated `ProcessKnowledge.resolve` across CPU and Memory lists with a 30s TTL cache, made `webKitOwner` strictly non-blocking on `Thread.isMainThread`, replaced `Thread.sleep` with `DispatchSemaphore`, and calmed the live panel sampling cadence to 2.0s (with a 0.6s initial delta follow-up).
- **Zero SwiftUI `body` Syscall Storm (`MenuBarPanel.swift`):** Attached pre-resolved `resolvedDisplayName`, `resolvedCategory`, `resolvedIconName`, and `resolvedParentApp` directly to `ProcessLoad` in the background, removed `ProcessKnowledge.resolve` from `consumerRow`, `detailHand`, and `ProcessIconView` bodies, and cached `nil` icon misses in `ProcessIconProvider` (`CachedIconEntry`).
- **On-Demand, Overlap-Proof `FanController` (`FanController.swift`, `FanControlView.swift`, `SystemVitals.swift`):** Removed unconditional `startMonitoring()` from `FanController.init()`, added owner-scoped `beginMonitoring(owner:)` / `endMonitoring(owner:)` so hardware polling stops immediately (`0.0%` idle CPU) when both the menu bar panel and Fan Control view are closed, added `refreshInFlight` overlap protection, locked `ThermalReader` with `NSLock`, and cached IOHID sensor classifications once.
- **Permanent Live Runtime Performance Gate (`script/test_runtime_perf.py`, `check_harness.py`, `docs/failures/027-lean-runtime-main-thread-and-background-cpu.md`):** Launches the built `Housekeeper.app` and verifies background open-window CPU, closed-window idle CPU, physical memory footprint, and 2s idle stack sampling (`0` leaked `FanController`/`ThermalReader` wakeups) alongside static lean-runtime anti-pattern guards.

## 0.38.36 — Readable AI Workers, Real WebKit Owners, Interactive Clean Up RAM, GPU Bloat & MCP/LaunchAgent Diagnostics

- **Readable Heavy Python, VoiceStudio & Local AI Workers (`ProcessKnowledge.swift`, `SystemVitals.swift`, `MenuBarPanel.swift`):** Detects VoiceStudio speech sidecars and local server (`VoiceStudio · MOSS-MLX`, `VoiceStudio · OmniVoice`, `VoiceStudio · Fish Speech`, `VoiceStudio · Whisper`, `VoiceStudio Backend`) alongside oMLX, Muse Glimmer, Ollama, and MLX workers, with real app icons and a generic script/module fallback (`Python · <script.py>`) for any heavy Python/Node worker (`≥ 64 MB`) instead of bare `python3.11` or `uvicorn`.
- **True `com.apple.WebKit.*` Owner Attribution (`ProcessKnowledge.swift`, `ProcessIconProvider`):** Replaces the blanket WebKit-to-Safari hardcoding with briefly cached `lsappinfo` owner lookups (zero idle CPU drain) so embedded WebKit helpers display and group under their actual app (for example, `Gemini · Web View`, `Google Drive · Web Graphics`, `Safari · Web Pages`) with the owning app's icon.
- **Live Local AI Worker States (`ProcessKnowledge.swift`, `SystemVitals.swift`, `MenuBarPanel.swift`, `ModelsView.swift`):** Shows plain-English `Active`, `Idle · model in RAM`, and `Waiting · unloaded` badges across `TOP MEMORY`, Local AI Models popover, and the Local Models screen.
- **Real Interactive "Clean Up RAM" Checklist (No Placebo `purge`):** Removes the old `malloc` + `/usr/sbin/purge` placebo completely and adds a confirmation-gated **Clean Up RAM** checklist inside the menu bar panel that protects active renders/inference, explains the exact consequence of unloading each idle item in plain English, shows a live running total (`Selected: frees ~X.X GB`), unloads via supported APIs (oMLX admin API, VoiceStudio `/system/flush-memory?unload_model=true`), and reports honest **Before → After** live memory readings.
- **Calmer Menu Bar Surface & Sleep-Blocker Pill (`MenuBarPanel.swift`, `MenuBarPreferences.swift`):** Tightened default popover opacity (`0.90`, floor `0.78`) and calmed the `Keeping Mac awake` pill placement and stroke so background desktop text no longer bleeds through `TOP MEMORY`.
- **Silent Apple Silicon GPU / MLX Memory Bloat Detector + Active Background Alerting (`AIMemoryBloatTracker`, `GPUBloatNotificationGate`, `SystemVitals.swift`):** Tracks rolling real `phys_footprint` (never `ps` RSS) and swap trend while open—and runs an ultra-lightweight once-per-minute targeted C check in the background (`0.0%` idle CPU)—to light up the menu bar ` !` warning badge and send one calm, rate-limited (30-min cooldown per PID) macOS notification whenever a local AI/MLX worker bloats steeply (`+2 GB / 3 min`) or exceeds `12 GB` vs smaller weights, with a plain-English `mx.clear_cache()` diagnostic and copyable details without ever auto-killing active work.
- **MCP Waste & Duplicate Flags + Fast-Looping LaunchAgent Diagnostics (`AIWorkstationAuditor.swift`, `AIWorkstationView.swift`):** Groups running MCP servers by real parent AI app using `phys_footprint`, flags idle helpers whose target app is closed and duplicate spawns under one parent with registering config paths, and inspects non-Apple user LaunchAgents (on open only, `0.0%` idle CPU) for non-zero exits, last stderr line, `<60s` fast retry loops (`ThrottleInterval`), and Harmless vs Active Overhead verdicts.

## 0.38.35 — Shoebox Checker, AI Workstation Skills Tab & Adversarial Safety Hardening

- **New Shoebox Checker (`Sources/Shoebox/*`, `UI/ShoeboxCheckerView.swift`):** Plain-English project archive and build-clutter inspector with dry-run preview by default, configurable **Keep Newest N** releases (`1–5`), **7 retention categories** (Older Releases, Temporary Builds, Rebuildable Caches requiring validated sibling `dist/SHA256SUMS.txt`, Dated Snapshots, plus optional off-by-default review categories for Old Film Scores & Renders, read-only `git lfs prune --dry-run --verify-remote` cache inspection, and Closed Book Proof History requiring a verified second independent backup), **Signpost Hygiene** for sprawling `HANDOFF.md` files, **Symlink-First Guard** (blocks removal when live links depend on a target and bundles obsolete archive links safely so zero dangling links remain), pre-move revalidation, same-volume Trash-only moves with collision handling, and Markdown recovery journals. Backed by **61 adversarial unit and integration tests** (`HousekeepingTests/ShoeboxTests.swift`).
- **AI Workstation → Skills Tab (`AIWorkstationAuditor.swift`, `AIWorkstationView.swift`):** Added a generic, privacy-clean **Skills** tab reading local status JSON (`~/.config/c3po-skills-sync/status.json`), displaying live sync state, current commit SHA, connected harness symlink health, manual web-upload tracking, and 1-click **Check Now**, **Sync & Backup**, **Save Backup**, and **Open Backup** controls — with clean `FlowWrapLayout` wrapping at `940pt` narrow window widths.
- **Adversarial Safety, Route Sweep, Updater & Local Runtime Hardening:** Guarded Trash/uninstall review-to-action identity with file-descriptor-relative traversal and refusal on changed data; hardened Route Sweep catalog isolation, cancellation accounting, and provider-scoped teardown; hardened offline updater feed/swap validation and rollback safety; hardened local runtime transport privacy, wiring consent checks, CSV literal escaping, and packaged acceptance isolation.

## 0.38.34 — Burgundy Liquid Glass Settings, Rate-Limit-Free Updater & Persistent Update Banner

- **Redesigned Settings Window (`SettingsView.swift`):** Replaced the flat grey stock macOS `Form(.grouped)` window with a cohesive two-sheet burgundy Liquid Glass design matching the main app — compact glass navigation rail with 5 color-coded tabs (**General**, **Menu Bar**, **Permissions & Safety**, **Updates & AI**, **About**), transparent edge-to-edge titlebar (`SettingsWindowChrome`), glass segmented pills, `ThemePanel` cards, `ThemeButton` controls, and full `TextZoom` scaling. Every existing binding, permission probe, helper action, model control, update exception, and About link is preserved.
- **Rate-Limit-Free GitHub Update Detection (`SelfUpdateCheck.swift`):** Shared VPN exit IPs routinely exhaust GitHub's 60 req/hr unauthenticated REST API quota (`HTTP 403`), which previously silenced update checks completely. Added a zero-API-quota fallback that follows `github.com/<owner>/<repo>/releases/latest` directly to `/releases/tag/vX.Y.Z` and verifies `SHA256SUMS.txt` is live before reporting `.available(...)` (still strictly fail-closed on `SHA256SUMS.txt` and official `github.com` HTTPS URLs).
- **Persistent In-App Update Available Banner (`ContentView.swift`):** Replaced the jarring one-shot system alert modal with a sleek burgundy Liquid Glass `UpdateAvailableBanner` pinned calmly at the top of the window whenever a verified newer release is ready, with **Update & Install** and **Later**.

## 0.38.33 — AI Workstation, Safe MCP Wiring Fixes, Color-Coded Sidebar & 4 New Agent Playbooks

- **New AI Workstation Screen (`AIWorkstationAuditor.swift`, `AIWorkstationView.swift`):** One calm, privacy-clean, read-only-by-default workspace covering five tabs:
  - **Wiring (Preview → Apply Safe Fixes):** Audits Claude, Codex, GapCode, Gemini, Cursor, Hermes (main/profiles/templates), and DSH MCP configs for legacy `macos-mcp`, retired `open-skydive`, stale `.local/bin/housekeeping`, `open-computer-use` Node wrapper drift, missing `--legacy-mcp` on `cua-driver`, and retired local MLX endpoints. Safe fixes show a full Before/After diff, back up the original to `~/.Trash/Housekeeper Wiring Backups/`, validate JSON/YAML/TOML syntax, and auto-restore on parse failure.
  - **Services & LaunchAgents:** Groups running MCP helper processes by owning parent app with combined memory footprint, lists failing non-Apple user LaunchAgents with plain-English exit-code explanations (ignoring clean `SIGTERM` restarts on running agents), and offers a guarded **Restart Hermes** button (only when `active_agents == 0`).
  - **Permissions Split:** Checks live **Full Disk Access** (Housekeeper), **Accessibility**, and **Screen Recording** status for detected automation apps (`CuaDriver`, `Open Computer Use`, `Opensky`), with 1-click links to the right Privacy & Security panes.
  - **Leftovers (Trash-Only):** Finds retired `uv` archive venvs, old emergency SQLite backups, superseded `.bak` configs, `.deleted/` profiles, and large `npx` caches (`≥ 20 MB`) with checkboxes and `trashItem` cleanup.
  - **Health:** Reports `~/Skills` symlink parity across installed harnesses, mounted `/Volumes` drives and dangling symlinks, `awdl0` / Universal Control status, local AI loopback endpoints (plus optional user-added `host:port`), and a pure pre-load RAM fit check.
- **Color-Coded, Properly Capitalized Sidebar (`ContentView.swift`, `check_harness.py`):** Replaced the cramped `"Network and system"` group with separate collapsible **Network**, **AI & Agents**, **System**, and **More Tools** disclosures, each with a color-coded hairline divider, matching indicator dot, Title Case header, and trailing chevron.
- **Smarter Built-In Agent & Public Playbooks (`TroubleshootingPlaybooks.json`, `HousekeeperDiagnostics.swift`, `HousekeeperConversation.swift`, `HousekeeperTools.swift`):** Added 4 privacy-clean public playbooks (now **17 total**), the `agent-wiring` read-only diagnostic probe (available in chat, CLI `housekeeper diagnose agent-wiring`, and MCP `run_diagnostic`), `housekeeper ai-workstation [--json]`, expanded `EnvironmentAudit.deadReferences`, and direct `open_tool` navigation to **AI Workstation**.
- **Privacy & QA Hardening:** Reused env-driven `forbiddenMarkers` in `SafetyTests.swift`, removed hardcoded home-path regexes, verified **0** private markers across production code, and updated `script/package_release.sh` to bundle `Sources/AIWorkstation/*.swift`.

## 0.38.32 — Featherweight Mascot Memory (0 B Idle / <700 KB Active) & Clean Xcode Build

- **Featherweight Clutter Dash Memory (`ClutterDashMascotView.swift`):** Downsampled active `74×74` pt banner frames uniformly to exact `@2x` Retina pixels (`148×148` px, `~684 KB` total across all 8 poses vs `~4.7 MB` raw) inside an `autoreleasepool`, and immediately purge decoded bitmaps back to **`0 bytes`** when scanning/cleaning stops or the banner disappears (`purgeDecodedImages()`).
- **Xcode Project Group Fix (`Housekeeping.xcodeproj/project.pbxproj`, `script/check_harness.py`):** Parented the six `Sources/Bookkeeping/*` file references inside the `Housekeeping` `PBXGroup` so `xcodebuild -scheme Housekeeping` builds cleanly out of the box, and added a permanent `check_harness.py` guard preventing unparented Swift source references from regressing.
- **Hosted Banner Verification (`HousekeepingTests/ClutterDashIntegrationTests.swift`):** Verified `<750 KB` active pixel budget, `0 B` idle/post-purge cache state, hosted inactive `0`-decode behavior, and Safe Clean Up banner accessibility labels.

## 0.38.31 — Pose-by-Pose Clutter Dash Active Banner in Safe Clean Up

- **Safe Clean Up Active Banner (`ClutterDashMascotView.swift`, `HousekeeperScanningBanner.swift`, `CleanerView.swift`):** Added the 8-pose, 840 ms pose-by-pose **Clutter Dash** mascot (`384×384` cells in a `4×2` RGBA atlas with exact `120/80/80/120/80/80/120/160 ms` durations) exclusively to the `74×74` pt active Safe Clean Up scanning and cleaning banner. The `44×44` Safe Clean Up header mascot (`housekeeper_clutter.png`), Uninstaller/App Updates banners, menu bar icon, Dock icon, floating chat, and all other mascot surfaces remain unchanged.
- **Zero-Idle-Drain & Accessibility Hygiene:** Decodes and caches the bundled `MascotMotion/clutter_dash.png` atlas once on demand only while active and visible; steps strictly on discrete pose boundaries via `TimelineSchedule` (never polling at 60/120 Hz); stops immediately on idle, completion, cancellation, hidden/minimized/offscreen window (`tracksOnScreen`), app deactivation, `MotionBudget` pause, or macOS Reduce Motion; and falls back cleanly to the static original clutter mascot with zero layout or scale jumps if resources are missing or invalid.
- **Verification & Regression Guards:** Added `HousekeepingTests/ClutterDashIntegrationTests.swift` (production view layout stability, on-demand decode & cache reuse, corrupt/missing fallback, `NSWindow` minimize/visibility lifecycle, Light/Dark evidence) and extended `script/check_harness.py` to 39 invariants.

## 0.38.30 — Route Sweep Parity & Trust Hardening, Simple Home Most-Used Apps, and Privacy-Clean Universal Runtime

- **Integrated Route Sweep Full Parity with RouteSweep `0.4.4`:** Ported all macOS catalog, parser, CLI-trust, cancellation, and UI-honesty upgrades — `Security.framework` Developer ID CLI verification with `Contents/Resources/bin` rediscovery, `"Not connected"` fix, error-prose and port validation (`1...65535` + exit code `0`), honest `.skipped` handling for unsupported Surfshark protocols, balanced `RouteAccounting`, baseline stop isolation, `.degradedFallback` cache metadata, honest CLI blocked/incompatible/stale banners, `FlowRow` region filters, `940pt` header collapse fix, and plain-language direct-check winner copy.
- **Simple Homepage — Most-Used Apps:** Added a local-only, privacy-preserving **Most-Used Apps** section on the Simple homepage with bundle-ID deduplication, uninstalled-app pruning, and 1-click **Clear / Reset** (zero background polling or cloud telemetry).
- **Privacy-Clean Release & Stability Guards:** Rebuilt the bundled universal `llama-server` (`0.5.0-dev`, commit `bdeb855`, `arm64` + `x86_64`) with source/debug path prefix mapping so zero personal local paths ship in the app bundle, generalized local model LAN/external-drive discovery copy, hardened acceptance `NSWindow` teardown (`isReleasedWhenClosed = false`), added 18 automated Route Sweep regression tests (`HK-01`–`HK-18`), and expanded `check_harness.py` to 38 static invariants.

## 0.38.29 — Crisp Menu Bar Popover, App Icons, Smart Origin Detection, Pirate Flag Badges & Bookkeeping Studio

- **Menu bar popover overlap & legibility fix:** Separated the scrollable middle section from the outer `GlassEffectContainer` so macOS 26/27 `.glassEffect()` cards never bleed over the pinned header or bottom Quick Actions / footer dock. Added strict `.clipped()` rounding on both scroll views, pinned header/footer with `.zIndex(2)`, raised default **Glass Opacity** to `80%` (minimum `50%`), and increased `TOP MEMORY` / `TOP CPU` row heights so the 3rd row is never sliced in half.
- **App & Package Updates — real icons & 6 exact categories:** Added cached macOS app icons (`NSWorkspace.shared.icon(forFile:)`) for every `.app` bundle, distinct Homebrew badges for CLI formulae/casks, and live-count filter pills cleanly separating **Updates**, **Homebrew**, **Apps**, **App Store**, **Unknown Origin**, **Likely Pirated**, **Native Mac**, **Ignored**, and **All Installed**. Replaced misleading green checkmarks on unknown/refused/altered/system rows with honest status glyphs and inline reasons.
- **Smarter evidence-based origin detection:** Added `OriginDetector` to parse Electron `Contents/Resources/app-update.yml` (GitHub repos and vendor update URLs without falsely flagging ad-hoc Electron builds as altered), read explicit domains from `NSHumanReadableCopyright` (ignoring emails and `example.com`), recognize first-party bundle prefixes, and map verified GitHub repositories and vendor websites.
- **Pirate flag badges (**🏴‍☠️**):** Marked **Likely Pirated** filter pills, headers, row indicators, and badges with **🏴‍☠️** for instant recognition.
- **More reliable updates:** Matched `--greedy` on `brew upgrade --cask --greedy`, enabled `mas` `canSelfUpdate` actions when `mas` is installed, added an **Open Download** fallback when a feed has no `.dmg`/`.zip`, reported app names instead of numeric App Store IDs, and hardened `SUDO_ASKPASS` `osascript` quoting.
- **Also includes Bookkeeping Studio (from `6ef5154`):** Safari + Chrome bookmark merger and organizer with 2-level zero-emoji shelves, UTF-8-BOM CSV / Netscape HTML export, and optional AI sorting.

## 0.38.28 — Smarter Chat Tools, Customizable Menu Bar, Floating Chat & Cleaner Liquid Glass

- **Talk to Housekeeper with real built-in tools (macOS 26+ Apple Intelligence):** When using Apple's on-device Foundation Model, Housekeeper chat can now run 5 safe actions — check loaded local AI models (`list_local_models`), load or unload an exact named model (`load_model` / `unload_model`), check live RAM & unified memory (`memory_summary`), and open any Housekeeper screen (`open_tool`). It never guesses ambiguous model names, never runs unrestricted shell commands, and always re-checks real state before claiming something worked.
- **13 built-in troubleshooting guides (up from 9):** Added plain-English, privacy-clean playbooks for SSD & external drive health, MediaDock/`yt-dlp`/browser permissions, menu-bar-only mode & floating chat, and loading/unloading local AI models across runtimes.
- **Custom Menu Bar boxes, presets & Glass Opacity slider (`Settings → Menu Bar`):** Toggle individual boxes (*CPU, Memory & Disk*, *Network & Graphics*, *Top Consumers*, *Local AI Models*, *Housekeeper Chat*, *Quick Actions*), apply 1-click presets (**Minimal**, **AI Workstation**, **Full**), and dial **Glass Opacity** between `25%` and `96%`.
- **Distinct Small / Medium / Large sizes that never eat the screen:** Small (`340 pt`), Medium default (`432 pt`), and Large (`580 pt`), clamped safely inside the active display (≤ 46% width, ≤ 80% height) with a scrollable middle area so nothing clips or grows off-screen.
- **Zero jammed text in the Menu Bar:** Moved the `Free` button into the `MEMORY` card header so the main RAM number never truncates to `2...`, centered **Network & Graphics**, kept **TOP MEMORY** tabs (`RAM | CPU` in Small, `Memory | CPU` in Medium) and the footer bar (`Login` / `Open at login` + `S | M | L` + `Updates · Quit`) on single crisp lines.
- **New Pop Out Floating Chat window:** Click **Pop Out** in the menu bar Chat box (or **Open Floating Chat** in Settings) for a draggable, resizable maroon Liquid Glass window that stays open until you click **×**, with **Pin / Pinned** (keep on top) and **Dock** (return to main window).
- **Real AI model names in the RAM list:** Detects loaded model names from `--model` / `-m` / `.gguf` / `.pte` / `.safetensors` flags and runtime markers (`omlx`, `mlx_lm`, `vllm`, `muse_glimmer`, `comfyui`, `whisper`, `kokoro`) instead of showing `Python 3 Runtime`.
- **Removed the Platinum / Mac OS 9 theme:** Housekeeper now focuses cleanly on its single **Modern (Liquid Glass)** look with **System / Light / Dark** appearance choices.
- **Redesigned Simple Dashboard (`OverviewView`):** Replaced the flat monochrome rows with a balanced 2-column grid of colorful glowing circular badges (emerald, sapphire, amber, violet, rose, cyan) and lightweight hover animations (`.symbolEffect(.bounce.up)`, spring lift, subtle glow halo — zero idle RAM/CPU cost).

## 0.38.27 — Media Studio Drops `pipx` Requirement (`gamdl` via Homebrew, `spotdl` via `uv` or Private App Venv)

- **Zero `pipx` required (`MediaDock/MediaDockModels.swift`, `MediaDock/CommandRuntime.swift`, `MediaDock/AppModel.swift`, `Core/HardwareProfile.swift`):** Removed `pipx` from required Setup dependencies. **`Gamdl`** now installs directly from Homebrew (`brew install gamdl`), and **`SpotDL`** installs automatically via `uv tool install spotdl` (when `uv` is present) or into MediaDock’s own private virtual environment (`~/Library/Application Support/MediaDock9/venv/spotdl`) using `python3 -m venv` + `pip install --upgrade spotdl`. Existing `uv` and legacy `pipx` installs continue to be detected as `MANAGED` and updated cleanly by **Update All**.
- **Propagated to standalone MediaDock 9 (`v0.4.1`, build `10`)** with matching regression tests in `HousekeepingTests/SafetyTests.swift`, `SelfCheck.swift`, and `check_harness.py`.

## 0.38.26 — Media Studio End-to-End Setup, Chrome Profile Picker & Actionable Error Recovery

- **Reliable setup & instant tool detection (`MediaDock/CommandRuntime.swift`, `MediaDock/AppModel.swift`, `Core/HardwareProfile.swift`):** Fixed `pipx list --short` parsing so `spotdl` and `gamdl` are recognized as `pipx`-managed and updated by **Update All**; sped up `DependencyScanner.scan()` with concurrent probes and a single `brew list --formula -1` query; added a live `RuntimeEnvironment.locate` fallback so installed tools are never falsely reported missing while a scan catches up; auto-refreshed tool and browser checks on `NSApplication.didBecomeActiveNotification` and after every batch; added 1-click in-app **Install Missing Tools** / **Install All Missing** batching (installing `pipx` and `pipx` apps in one reviewed run) and made the Terminal fallback command idempotent.
- **Chrome / Chromium profile picker & live macOS permission probe (`MediaDock/MediaDockDiagnostics.swift`, `MediaDock/MainViews.swift`):** Probes Chrome/Brave/Edge/Chromium/Vivaldi/Safari/Firefox readability directly from the launched app’s own process environment without ever reading, copying, logging, or exporting cookie contents. Lists actual Chromium profiles (`aghamorad (Default)`, `Morad Moazami (Profile 4)`, etc.), passes `--cookies-from-browser chrome:<profile>` visibly, never silently switches profiles, and cleanly separates macOS Full Disk Access (`EPERM`) blocks from missing browsers or missing profiles.
- **Actionable Recovery Banner (`MediaDock/RootView.swift`):** Classifies failures into distinct categories (**Missing Tool**, **macOS Permission**, **Browser Profile**, **Browser Keychain**, **Cookies Expired**, **YouTube Sign-In**, **Network Error**, **Apple Music Cookies**, **Service Declined**) right above the Activity Console with 1-click next actions (**Install Missing Tools**, **Open Full Disk Access**, **Show App in Finder**, **Recheck Access**, **Choose Browser / Profile**, **Use Browser Sign-In**, **Try Again**, **Update Tools**).
- **Propagated to standalone MediaDock 9 (`v0.4.0`)** per the one-way thoroughfare rule, with permanent regression tests in `HousekeepingTests/SafetyTests.swift`, `MediaDock9/Sources/MediaDock9/SelfCheck.swift`, `docs/failures/016-mediadock-setup-detection-chrome-profiles-and-recovery.md`, and `script/check_harness.py`.

## 0.38.25 — Gatekeeper Approve & Open Fix, Surfshark Dausos, Color-Coded Route Sweep & 10-Minute Lazy Mode

- **Gatekeeper "Approve & Open" fix:** `BlockedAppWatcher` now observes both `didActivateApplicationNotification` and `didLaunchApplicationNotification` for `CoreServicesUIAgent`, retries `syspolicyd` log reads (`250ms` + `1.1s`), refreshes when opening the menu bar panel, decodes `file://` `%20` URLs and quoted paths, and limits fallback scanning to apps touched in the last 3 minutes (never surfacing unrelated old apps). `AppRepairEngine` verifies `com.apple.quarantine` removal on both the `.app` root and direct `Contents/MacOS/` executables, adds a `1.8s` auto-popup dismiss grace period, and exposes a 1-click **Privacy & Security** fallback button in both the menu bar banner and **Open a Downloaded App**.
- **Surfshark Dausos protocol:** Added Surfshark's post-quantum `Dausos` protocol (`dausos`, probing TCP port `443` + live ping/jitter without touching your active VPN).
- **10-Minute Lazy Mode (`Lazy 10m`):** One-click automatic worldwide sweep inside Route Sweep that picks smart routes within a 10-minute wall-clock cap and strictly excludes Israel (`IL`).
- **Cleaner, color-coded Route Sweep UI:** Balanced 3-up client bar, inline color-coded protocol chips, color-coded preset icons, and 1-click Quick Start cards replacing the empty results stage.
- **Full robot-ready CLI & MCP access (`housekeeper`):** Added `--json`-capable CLI commands for every core Housekeeper subsystem (`vitals`, `drives`, `battery`, `routes [status|lazy-plan]`, `gatekeeper [list|clear]`, `diagnose`, `dns`, `apps`) and expanded `housekeeper mcp` from 3 to 11 tools (`list_models`, `load_model`, `unload_model`, `system_vitals`, `drive_health`, `battery_health`, `explain_path`, `list_blocked_apps`, `clear_download_flag`, `route_status`, `run_diagnostic`) so AI agents can query and operate Housekeeper cleanly.
- **Regression guards:** `docs/failures/015-blocked-app-watcher-and-open-anyway.md`, Gatekeeper log-parser tests, and Lazy Mode Israel-exclusion / 600s-budget tests in `HousekeepingTests/SafetyTests.swift`.

## 0.38.24 — Safer Storage Actions and a Reliable Xcode Build

- **Home Trash:** If Housekeeper cannot verify or read the Trash, it stops and reports the problem. It no longer reports estimated file sizes as space actually freed.
- **Local Time Machine snapshots:** The new confirmation explains that thinning can remove local restore points. Housekeeper checks again before asking macOS to thin snapshots and reports the outcome separately from measured free-space changes.
- **Xcode:** Restored five missing source files to the target, removed five duplicate entries, and added a check that all Swift sources are compiled exactly once.

## 0.38.23 — Sidebar Disclosures Match: Right Chevron, Whole Row Clicks

- **Network and system now behaves like More Tools.** It no longer uses SwiftUI's native `DisclosureGroup` (chevron on the left, only the triangle reliably clickable). Both sidebar groups share `sidebarDisclosure`: the chevron sits on the right and rotates on open, and the whole row — words, padding, chevron — is a 44pt/32pt button with an Expanded/Collapsed accessibility value.
- **Saved state is unchanged:** both groups keep reading `housekeeper.networkExpanded` and `housekeeper.sidebarMoreTools` from 0.38.22.
- **Regression guard:** `script/check_harness.py` asserts both groups use `sidebarDisclosure`, no `DisclosureGroup("Network and system"` remains, and the whole-row `contentShape(Rectangle())` is present; `docs/failures/014-sidebar-disclosure-chevron-and-hit-area.md`.

## 0.38.22 — Sidebar Disclosures Remember Your Saved State

- **Network and system / More Tools stay as you left them.** The 0.38.21 update moved these two sidebar disclosures to new `.v2` preference keys, which discarded the saved `housekeeper.networkExpanded = true` setting and left the Network and system group collapsed. They now read the original keys again; your saved open/closed choice survives the update, and a first-time launch still starts collapsed.
- **Regression guard:** `script/check_harness.py` asserts the sidebar disclosures use the original keys and never the `.v2` reset keys, plus `docs/failures/013-sidebar-disclosure-preference-reset.md`.

## 0.38.21 — Calmer Layout (Hideable Sidebar, Collapsed Groups) & Working Text Zoom

- **⌘= / ⌘+ / ⌘- / ⌘0 now really resize the interface.** Text zoom uses a `\.textZoomScale` environment value injected at the root; every explicit point-size font (`.zoomSystemFont` / `.zoomCustomFont`) and the theme fonts follow it. A local key monitor handles the keys even in menu-bar-only mode (where there is no key menu bar to dispatch shortcuts). Range: 86%–155%, clamped.
- **Hideable sidebar:** a new sidebar button in the top bar (and View → Show/Hide Sidebar, `⌥⌘S`) collapses the whole navigation column, giving the workspace the full window width. Remembered between launches (`housekeeper.sidebarHidden`).
- **Less clutter by default:** the sidebar's "Network and system" and "More Tools" groups are always disclosures and default collapsed (new `v2` preference keys); opening a workspace no longer auto-expands twenty rows. The dashboard's "All Utilities" grid starts collapsed (new `v2` key) and the duplicate big "Housekeeper" header inside the overview was replaced by one quiet line. The window's own top bar already shows the title.
- **Regression guards:** `docs/failures/012-text-zoom-fixed-fonts.md`, TextZoom unit assertions (457 safety assertions), new `script/check_harness.py` checks (30/30).

## 0.38.20 — Truly Menu-Bar-Only (No Dock, Recents, or Command-Tab Leak)

- **Housekeeper now launches as a background (`LSUIElement`) app** and only becomes a regular Dock app when **Show in Dock** is on. A menu-bar-only launch never bounces in the Dock, never appears in Command-Tab, and no longer lingers as a foreground app when launched from System Settings.
- **Dock Recents cleanup:** when Show in Dock is off, Housekeeper removes its own tile from the Dock's Recent Applications list (`DockRecentApps` + pure `DockRecentsPolicy`, matched by bundle id or resolved path) and asks the Dock to reload only if something changed. Toggling the setting off cleans it immediately.
- **Late scene re-assertion:** the saved activation policy is re-applied after SwiftUI finishes building its window, so the setting sticks.
- **Regression guards:** `DockRecentsPolicy` unit assertions (`451` safety assertions), `docs/failures/011-housekeeper-dock-recents-leak.md`, and `script/check_harness.py` checks (`27/27`).

## 0.38.19 — Route Sweep Responsive Layout & Real Datacenter Picking

- **Advanced mode now opens on individual datacenters** and keeps the exact picked server per city (no silent expansion to the whole city, no lost picks), expanding the countries that hold your choices.
- **Eliminated the collapsed list bug:** the advanced server list is no longer a nested scroll view inside a fixed-height column — the whole settings column scrolls, so short windows and enlarged text never hide every country behind a 0pt viewport.
- **Responsive Route Sweep:** below 860pt content width, Setup and Results become a single pane with the run bar always visible; secondary toolbar actions collapse into 44pt icon-only glass capsules with help labels instead of squeezing their words. The header title/subtitle wrap cleanly instead of clipping.
- **Clearer, larger controls:** renamed selection actions ("Select all shown", "First per country", "Only picked", "Clear picks"), added a live granularity explanation, hover feedback and 36pt hit rows in the location list.
- **Regression guards:** `RouteSelectionPolicy` unit tests (`449` safety assertions), `docs/failures/010-route-sweep-advanced-collapse.md`, and new `script/check_harness.py` checks (`24/24`).

## 0.38.18 — Liquid Glass Traffic-Light Inset Fix

- **Unified Toolbar Traffic-Light Inset (`AppDelegate.swift`, `HousekeepingApp.swift`, `ContentView.swift`):** Attached an invisible `.unified` `NSToolbar` in Liquid Glass mode (`HousekeeperFloatingHeader`), hiding AppKit's `Decoration` / `ToolbarView` chrome while moving the close/minimize/zoom traffic lights cleanly inside the `28pt` continuous-corner sidebar sheet (`AXCloseButton` at `(20, 19)` relative to the window) and preserving `View → Enter Full Screen`.
- **Harness & Blueprint Memory:** Recorded `docs/failures/009-traffic-light-peeking-outside-rounded-sidebar.md`, enforced the unified toolbar check in `script/check_harness.py`, and packaged/tagged `v0.38.18` cleanly on `main`.

## 0.38.17 — Privacy-Clean Troubleshooting Playbooks & Live Read-Only Chat Probes

- **Bundled Mac Troubleshooting Playbooks (`Resources/TroubleshootingPlaybooks.json`, `Housekeeper/HousekeeperPlaybooks.swift`, `Housekeeper/HousekeeperConversation.swift`):** Added 9 privacy-clean, generic macOS troubleshooting recipes (Universal Control & Thunderbolt vs. AWDL, CoreAudio crackle, Sleep Blockers & Thermal/Fans, RAM & Apple Silicon AI Unified Memory, TCC/Full Disk Access, Gatekeeper/Quarantine & App Leftovers, Wi-Fi Bands/AWDL/VPN/DNS, Media Playability & Homebrew PATH, and Local AI Weights & Caches). Matched playbooks are retrieved selectively per question within `contextLimit = 8_000` (never injected into general chat) and also power instant structured answers even when no local model is downloaded.
- **Live Read-Only Chat Probes & Confirmed Fix Actions (`Housekeeper/HousekeeperDiagnostics.swift`, `Housekeeper/Housekeeper.swift`, `Housekeeper/HousekeeperView.swift`, `MenuBar/SystemVitals.swift`):** Asking about Universal Control, sleep/fans, RAM/GPU pressure, audio crackle, or Full Disk Access triggers a read-only local check (`pgrep`, `defaults`, `pmset -g assertions` via shared parser, `MemoryBreakdown.readLive()`, `/Library/Audio/Plug-Ins/HAL`) and attaches explicit, user-confirmed action buttons (such as **Restart Universal Control** with confirmation alert, **Open Displays Settings**, **Open Battery Settings**, **Open Sound Settings**, **Open Background Activity**, and **Open Full Disk Access**). Added quick items under the chat **Run a check** menu.

## 0.38.16 — Drive SMART Health, Menu Bar Gatekeeper Helper & Sleeker Liquid Glass Typography

- **SSD & External Drive SMART Health (`Hardware/DriveHealthEngine.swift`, `UI/DriveHealthView.swift`, `MenuBar/MenuBarPanel.swift`):** Reads native macOS `diskutil info -plist` SMART telemetry (`TEMPERATURE`, `PERCENTAGE_USED`, `AVAILABLE_SPARE`, `POWER_ON_HOURS_0`, `POWER_CYCLES_0`, `UNSAFE_SHUTDOWNS_0`, `MEDIA_ERRORS_0`, `DATA_UNITS_READ_0`, `DATA_UNITS_WRITTEN_0`) plus `ioreg` USB link-reset and block-driver I/O error counters and optional `smartctl -a -j` (`smartmontools`) enrichment off the main thread. Surfaces live internal and external SSD health (including USB NVMe drives) in a new **Drive Health** workspace and inside the Menu Bar **The disk** room, with an optional 1-click `Install Engine` button if `smartmontools` is absent.
- **Menu Bar Blocked-App Badge & 1-Click Approve & Open (`AppRepair/BlockedAppWatcher.swift`, `MenuBar/StatusItemController.swift`, `MenuBar/MenuBarPanel.swift`, `UI/AppRepairView.swift`, `UI/SettingsView.swift`):** Zero-idle-CPU watcher (`NSWorkspace.didActivateApplicationNotification` for `CoreServicesUIAgent`) detects when macOS blocks a newly downloaded app you try to open, adds a `1` badge to the menu bar icon, and pops up a calm **Approve & Open** banner that clears only `com.apple.quarantine` (never re-signing apps or disabling Gatekeeper) and launches it. Includes a Settings & Open a Downloaded App toggle plus an in-window list of unapproved quarantined apps.
- **10x Sleeker Typography & Event-Driven Animated Controls (`UI/RetroStyles.swift`, `UI/ModernChrome.swift`, `UI/OverviewView.swift`, `UI/ContentView.swift`, `MenuBar/MenuBarPanel.swift`):** Upgraded `UIStyle.liquidGlass` to `Avenir Next`, added specular glass sheen sweeps + hover lift + `.symbolEffect(.bounce.up)` on `HousekeepingButtonStyle` and `OverviewHeroTile`, refined `OverviewSimpleTaskRow` cards, and updated `MenuBarPanel` action buttons to sleek glass capsules while keeping `0.0%` idle CPU.

## 0.38.15 — One-Time Guided Permissions Setup & Live Full Disk Access Status

- **No more guessing or repeated permission surprises:** Added `PermissionProbe` and `PermissionsSetupDecision` (`Core/Models.swift`) plus `HousekeeperSetupSheet` (`UI/ContentView.swift`) so first-time setup checks **Full Disk Access**, **One-Time Mac Password Helper**, **Login Item Approval** (when needed), and **Cleaning Style** in one calm screen with live auto-refreshing `Granted` / `Needs 1 Switch` badges — auto-skipping if already configured, and never repeating once finished or skipped.
- **Clear macOS permission prompts & Settings visibility:** Added `NSDesktopFolderUsageDescription`, `NSDocumentsFolderUsageDescription`, `NSDownloadsFolderUsageDescription`, `NSRemovableVolumesUsageDescription`, and `NSAppleEventsUsageDescription` to `Info.plist`, and surfaced live Full Disk Access status plus a `Guided Setup…` button in `Settings → Permissions`.
- **Quit & Reopen safety:** Narrowed `LaunchBehaviorPolicy` `ParentASN` matching strictly to `loginwindow` so macOS System Settings' **Quit & Reopen** after toggling Full Disk Access reopens Housekeeper visibly.

## 0.38.14 — Background Login Startup Fix & Escapable Housekeeper Updates Sheet

- **Quiet background startup on boot/login:** Added LaunchServices `ParentASN` (`loginwindow` / `launchd`) detection in `LaunchBehaviorPolicy` alongside `--background`, `keyAELaunchedAsLogInItem`, and `launchIsDefault == false`; extended `WindowOpener` suppression across `NSWindow.didUpdateNotification` / `didChangeOcclusionStateNotification` with `alphaValue = 0`; and deferred startup alerts/sheets in `ContentView` until a main window is actually visible so Housekeeper stays in the menu bar at computer boot instead of opening its full window.
- **Unstuck `Housekeeper Updates` sheet:** Added a top-right close button, bottom `Close` button, and `Esc` (`.onExitCommand`) dismissal to `SelfUpdateView`; fixed `SelfUpdateChecker` when a release tag matches the installed version without a `.zip` asset; added `~/C3PO/Housekeeper` to `SourceTreeLocator`; and gated startup update alerts so they never open a dead-end sheet.

## 0.33.0 — Fix Permissions is gone, and the icon fills its square

Two things Morad asked for by name, both visible the moment the window opens.

- **Fix Permissions (the Permissions Doctor) is deleted, not hidden.** It rewrote ownership
  across root-owned dotfiles, config folders and launch agents — the widest-blast-radius
  job in the app, and the one that damaged this Mac the first time it ran. A safety screen
  that can wreck the thing it is inspecting does not belong behind a single click.
  `PermissionsDoctorView.swift` and `PermissionsDoctorEngine.swift` are removed; so is every
  way in: the dashboard row, the sidebar entry, the quick-jump destination, the job list,
  the window title and subtitle, the menu identifier, and the `HousekeepingOpenPermissionsDoctor`
  notification the window used to listen for.

- **The icon no longer sits inside a box.** The supplied artwork was a liquid-glass tile
  drawn on a transparent canvas. From macOS 26 onward, an app icon with transparent margins
  is composited by the system onto its own light plate at roughly 80% scale — that plate is
  the box Morad kept seeing, and no amount of editing the artwork's own border removed it.
  The art is now full-bleed: the glass tile is scaled so its edges run past the canvas, and
  `AppIcon.icns`/`AppIcon.png` are regenerated from that. The system's squircle is the only
  shape left, so the tile fills the icon exactly as drawn.

Nothing else changed. The old icons are in the Trash beside this build.

## 0.32.2 — Spoof Location: say what the phone actually needs, and mount the image for it

The screen failed with `Failed to start service. Possible reasons are:` followed by five
guesses from the helper. The real cause on this Mac was one of them and nothing said which:
the iPhone's **Developer Mode was off**, and its **developer disk image was not mounted**.
Apple refuses to enable Developer Mode over a cable while a passcode is set, so the switch
has to be flipped on the phone.

- `PhoneTool` now asks the phone directly before starting a session (`amfi developer-mode-status`) and, when Developer Mode is off, answers with the three taps that fix it instead of the helper's wall of text.
- `mounter auto-mount` runs before the session, so the developer disk image is mounted for the reader rather than being left as homework; a "Developer Mode is disabled" answer from the mount maps to the same plain message.
- ANSI colour escapes are stripped from anything the helper says, so a status line can no longer begin with `[32m`.
- The screen's one-time-setup note names Developer Mode.

Cause checked on this Mac on 2026-11-24 with `pymobiledevice3` 11.63.1 after upgrading it
from 10.9.0 (which also did not know iOS 27.2.1's build 27B52).

## 0.32.1 — Emergency fix: Housekeeper no longer re-signs apps

This release removes a destructive behaviour introduced by the Repair screen. That screen was supposed to do one harmless thing — clear the download flag so a downloaded app opens without a second trip to System Settings. Instead it also replaced each app's developer signature with a local ad-hoc one, cleared every extended attribute, and offered a button that disabled Gatekeeper for the whole Mac.

Re-signing an app destroys the developer's seal. For Google Chrome that is fatal: Chrome verifies its own signature and refuses to start when it has been replaced, which is what happened on 24 November 2026. On the machine this was found on, 65 app bundles in `/Applications` had their signatures replaced in one batch.

- **Removed all code signing from the app (`AppRepairEngine.swift`)**. `codesign --force --deep --sign -` is gone. There is no code path left in Housekeeper that signs, re-signs, or modifies an app's signature.
- **Removed `xattr -r -c` and provenance stripping.** The repair now removes exactly one attribute, `com.apple.quarantine`, recursively, and nothing else. `com.apple.provenance` is normal metadata on downloaded apps and is no longer treated as a fault.
- **Removed `spctl --master-disable`.** The "Allow Anywhere" button and its code are deleted. Housekeeper will never turn Gatekeeper off.
- **The screen tells the truth now (`AppRepairView.swift`)**: "Open a Downloaded App" clears a download flag. It checks the app's existing signature with `codesign --verify` and reports it, but never changes it. If a signature does not verify, it says plainly that only a reinstall from the developer can fix it, and points at macOS's own **Open Anyway**.
- **The scan lists only apps that actually carry a quarantine flag** — not every downloaded app. Listing provenance made a healthy Mac look like it had dozens of problems and invited the batch repair that caused this.
- **Fix Permissions (Doctor)** now clears only the quarantine flag too, instead of also deleting provenance.
- **The supplied icon is used unchanged (`Housekeeping/Resources/AppIcon.icns`).** `generate_app_icon.sh` now copies the definitive 1024px liquid-glass icns byte for byte instead of resampling a PNG into a second squircle; the checksum in the bundle matches the supplied `AppIcon.icns`.
- **Clean Up and Quarantine action bars were decluttered.** A destructive button style now exists: delete is a filled red control, while restore keeps the accent fill. Quarantine has exactly two acts — **Put Selected Back** and **Delete Selected…** — with “Delete everything waiting…” moved to a quiet red text link. Clean Up lost the sidebar-duplicate **Quarantine** button, the duplicate **Deselect shown**, and the repeated tips.
- Version 0.32.1 (67).

### Recovery for apps whose signature was replaced

Housekeeper did not delete anything and did not touch app data, preferences or profiles. The change is to each bundle's signature. Most apps still launch, and their next self-update restores a proper developer signature. Google Chrome (and Chrome Beta) must be reinstalled from Google's own installer. A per-app checklist is at `~/Desktop/Housekeeper — signature recovery.md`.

## 0.32.0 — No More Permission Prompts, VPN Services That Actually Go Away, Safe Route Sweeps, and a Real Intel Mac Path

- **One-time privileged helper, and a stable signing identity (`Core/PrivilegedHelper.swift`, `Core/HardwareProfile.swift`, `main.swift`, `script/setup_signing_identity.sh`, `script/package_release.sh`)**:
  - Added `--privileged-helper` mode to the app's own signed binary, started by a launch daemon as root and listening on a Unix socket. It accepts a fixed vocabulary (stop a VPN service, remove a VPN profile, signal a process, reset the network, boot out a launch label, hand a home folder back to its owner) — never a shell string — and only answers the user who installed it.
  - Stopping a root VPN engine, deleting a VPN profile, and re-arming the network no longer open a macOS password dialog on every press. One-Time Setup in the VPN screen installs the helper once; every later press just works.
  - The app is now signed with a stable local code-signing certificate (`Housekeeper Local Signing`) when one exists. An ad-hoc signature changes on every build, so macOS discarded the reader's Full Disk Access grant after every update — the app then asked for permissions it had already been given. A stable signature makes the grant survive updates.
- **VPN services can be removed, including the last one (`VPNTunnelEngine.swift`, `VPNTunnelsView.swift`)**:
  - `networksetup -removenetworkservice` refuses to remove a VPN service because a VPN is always the only service on its own port — the "it is the only one left" failure. The helper matches the name to a real VPN entry in the system network configuration, keeps a dated backup beside it, removes it, and makes configd re-read the file.
  - Added **Fix My Internet Now**: stops every VPN service, ends every VPN engine (SIGTERM then SIGKILL for root daemons), flushes DNS and routes, and re-arms the physical interface if the default route did not come back. It reports what it actually did.
  - **Stop Engine** now reports when macOS restarted the daemon instead of claiming success.
- **Route Sweep can no longer leave the internet behind (`RouteEngine.swift`, `RoutesView.swift`, `AppDelegate.swift`)**:
  - A disconnect that returns without closing the tunnel is now treated as a failure: the engine verifies the tunnel state, and if it is still up asks the helper to put the whole network back. A run will not start on top of a tunnel it could not close.
  - Pressing Stop, finishing a run, or quitting the app mid-run all guarantee a cleanup. A banner says the tunnel had to be forced down and offers **Fix My Internet Now**.
- **Intel Macs get a local AI that works (`HardwareProfile.swift`, `LlamaServer.swift`, `LocalModels.swift`)**:
  - MLX is Apple-silicon only and is now shown as unavailable on Intel instead of being offered; the app explains why and points at Housekeeper's own GGUF model, which is universal.
  - On Intel, llama-server runs with `--n-gpu-layers 0` and every core, and model-loading waits up to four minutes instead of ninety seconds.
- **A real Iranian DNS list, and DNS that changes without a password (`Network/DNSModels.swift`, `Network/DNSEngine.swift`, `Core/PrivilegedHelper.swift`)**:
  - Added every anti-sanction resolver that answered from this connection on 23 November 2026: **Shecan**, **Begzar**, **Shelter**, **Beshkan**, **Electro Public (194.5.193.5/.6)**, plus carrier-provided **403.online**, **Radar**, **HostIran** and **Vanilla** with an explicit note that they only answer inside the ISPs that route them.
  - Added verified global resolvers — Cloudflare Family, Mullvad, NextDNS, Control D, DNS0.eu and Yandex — each described by what it actually does.
  - Applying a DNS preset now goes through the one-time helper, so switching DNS works and stops asking for the administrator password; the helper verifies the setting by reading it back.
- **One press, one job (`UninstallerModernView.swift`, `CleanerView.swift`)**:
  - The per-app Uninstall button now moves the app and its matched related files straight to Quarantine — reversible, so no review sheet.
  - Emptying the Trash no longer asks the reader to type "ok"; one confirmation, then it is done.
- **Native multi-select everywhere it matters (`Core/ProcessTerminator.swift`, `BackgroundActivityView.swift`, `VPNTunnelsView.swift`, `UninstallerModernView.swift`, `CleanerView.swift`, `SettingsView.swift`)**:
  - Plain click selects one row, **Command-click** adds or removes one, **Shift-click** takes the whole run between the last click and this one — in Running Now, VPN engines, the uninstaller's app list, and Clean Up.
  - Running Now and VPN Engines gained a selection bar with **Stop Selected**, which ends every chosen process (root daemons included, once the helper is installed) and says which ones macOS restarted.
  - Settings gained a Permissions section showing the helper's state, with Set Up Once / Remove Helper and a direct route to Full Disk Access.
- Version 0.32.0 (66).

## 0.31.0 — App Updater Fixes, Native Full Screen, Cartoon Cleaning Mascot, Navigation Moveset & Route Sweep Overhaul

- **Fixed App Updater Bundle Replacement & Homebrew Sudo/Link Failures (`AppUpdateEngine.swift`, `UpdateView.swift`)**:
  - Eliminated the `"<App>.app" couldn't be copied to "Applications" because an item with the same name already exists` error when replacing `.dmg`/`.zip` apps like MarkEdit and calibre: `replaceBundle` now uses an isolated per-run workspace, stages incoming bundles onto local APFS via `ditto` before touching `/Applications`, strips `com.apple.quarantine`, clears collisions cleanly, and performs safe Trash backup/rollback with administrator fallback if needed.
  - Replaced root `brew` execution (which Homebrew rejects) with `SUDO_ASKPASS` invoking a native macOS password dialog so privileged casks like `macfuse` upgrade cleanly.
  - Added safe `brew link` conflict recovery (`brew unlink && brew link`, plus prefix-scoped `--overwrite` when dry-run targets live strictly inside Homebrew's prefix) and clearer multi-line error summaries for formulas like `ca-certificates`.
- **Complete Native macOS Full Screen (`HousekeepingApp.swift`, `AppDelegate.swift`, `ContentView.swift`, `ReconcileView.swift`)**:
  - Restored macOS's native View → Enter Full Screen (`⌃⌘F`) command, attached `.fullScreenPrimary` + unbounded `maxSize` window configuration, and removed fixed width caps so the green button enters genuine macOS Full Screen instead of merely maximizing.
- **Cartoon Animated Cleaning Mascot (`HousekeeperScanningBanner.swift`, `SweepView.swift`, `ContentView.swift`, `CleanerView.swift`, `OverviewView.swift`)**:
  - Built `AnimatedCleaningMascotStage`: the Housekeeper octopus waves her articulated tentacles, blinks, and sweeps across animated macOS folders with a feather duster, broom, yellow spray bottle, magnifying glass, or wrench depending on whether she is scanning folders, sweeping into Quarantine, emptying Trash, or updating apps — while staying at `0.0%` CPU when idle, hidden, or Reduce Motion is on.
- **Cohesive Navigation & Non-Intimidating Moveset (`AppState.swift`, `ContentView.swift`, `SpaceAnalyzer.swift`, `SpaceLensView.swift`, `CleanerView.swift`)**:
  - Added workspace Back (`⌘[`) / Forward (`⌘]`) / Home (`⌘0`) navigation history, a top breadcrumb toolbar, and a `Quick Jump…` (`⌘/`) command palette across all 20+ tools.
  - Upgraded Space Lens Folder Explorer with clickable breadcrumbs, `Choose Folder…` (`NSOpenPanel`), `Go to Path`, and real recursive `Include Subfolders` search.
  - Streamlined Clean Up browsing controls into an un-squished two-row toolbar and made routine reversible Quarantine moves 1-click without forcing typed confirmation.
- **Route Sweep Speed Presets & Non-Destructive Location Selection (`RouteModels.swift`, `RoutesModel.swift`, `RoutesView.swift`)**:
  - Expanded `RouteDepth` to 5 clear presets (**Super Quick**, **Quick**, **Standard**, **Thorough**, **Deep**), defaulting Simple mode to 3 fast starter countries (~45 sec – 2 min) and capping **Super Quick** to 1 server per picked country.
  - Preserved selections when switching between Simple and Advanced or between `One per city` and `Every datacenter`, added region filter tabs (`Middle East`, `Europe`, `Americas`, `Asia-Pacific`), `1 / Country`, and a Country → City → Datacenter tree in Advanced mode.
- **Definitive App Icon Hardcoded (`AppIcon.png`, `AppIcon.icns`, `AppDelegate.swift`, `review-ux.yml`)**:
  - Hardcoded the approved Liquid Glass octopus icon across `AppIcon.png`, `AppIcon.icns`, `AppDelegate`, Settings About, and release/CI scripts, with legacy icon scripts removed.
- Version 0.31.0 (65).

## 0.29.1 — Route Sweeper: Restore Windscribe & Add Surfshark & ExpressVPN Tri-Provider Support

- **Fixed Windscribe Detection**: Corrected field key parsing in `WindscribeProvider` (`login`, `connection`, `ip`, `internet`) so the client accurately reflects "Logged in" / "Ready" status and active public IP instead of falsely showing "signed out".
- **Bundled & Seeded Location Lists**: Fixed missing `locations.json` in packaged releases and added robust multi-tier fallback resolution across application bundle resources, user application support caching, and project assets.
- **Surfshark Provider Integration**: Added first-class `Surfshark` provider to Route Sweeper (`ProviderKind.surfshark`) reading all 178+ datacenter clusters from bundled `surfshark_clusters.json`, with native WireGuard and OpenVPN protocols and `scutil` tunnel management.
- **Client Selector in Simple Mode**: Added a prominent 1-tap "Which VPN client?" segmented selector directly in Simple Mode alongside Advanced Mode so users can switch seamlessly between Windscribe, Surfshark, and ExpressVPN.
- **Unified List Refresh**: Made "Update List" available across providers with automated simple-mode country chip refresh.
- **Permissions Doctor Audit & Stability**: Capped recursive file enumeration over large repositories in `PermissionsDoctorEngine` (skipping `.git`, `node_modules`, `venv`, `.build`) to prevent UI freezes, and corrected dead bundle ID comparison in running VPN app detection using `NSWorkspace.shared.runningApplications`.
- Version 0.29.1 (60).

## 0.29.0 — Unified Studios, Permissions Doctor, Route Export & Senior Ergonomics

- **Coalesced & Unified Experience**: Eliminated nested window containers and inner sub-sidebars. RouteSweep, Bookbind, and MediaDock now integrate seamlessly as native primary workspace screens without restrictive boundaries.
- **MediaDock Modern Layout**: Introduced a clean, single-window layout for Liquid Glass mode with an integrated segmented header (`Download | Setup | Cookies | Troubleshooting`), eliminating the redundant 178 pt second sidebar and back button while preserving retro skin mode.
- **RouteSweep Multi-Format Export**: Added instant 1-click export to Markdown (`.md`), CSV (`.csv`), and Plain Text (`.txt`), plus clipboard copying for verified network routing and VPN latency diagnostics.
- **Permissions Doctor**: Built an in-depth diagnostic engine and doctor interface that checks user folder ownership (e.g. root-owned `~/.gemini`, `~/.config`), lingering network proxies, stale VPN tunnel interfaces (`utun*`), Gatekeeper quarantine flags, zombie TCC grants, and broken LaunchAgents with 1-click automatic repair.
- **"What does Housekeeper Recommend?" Advisory**: Added plain-language guidance cards explaining permissions, background tasks, and login items with zero intimidating technical jargon.
- **75-Year-Old Rule Ergonomics**: Replaced typed confirmation requirements (e.g. "clean", "uninstall", "QUARANTINE") across all destructive and quarantine views with a simple, forgiving "ok" (or 1-click auto-fill button).
- **Flexible Batch Selection**: Added "Select Safe", "Select Shown", and "Untick All" toolbar buttons across results and cleanup screens.
- Version 0.29.0 (59).

## 0.28.3 — Mini-animated menu bar octopus, scanning mascot banner & smart select

- Mini-animated menu bar octopus: 24-frame vector rendered sequence with lively 14-28° arm swings and curling tentacles; maintains 0.0% zero-idle-drain when idle.
- In-app animated scanning banner featuring the Housekeeper octopus mascot across Clean Up, App Uninstaller, and Updater with live path discovery and safety guarantees.
- Mole & Purge-style 1-click Smart Select: "Smart Select Safe Junk" in Clean Up and "Smart Select Leftovers" in App Uninstaller.
- Updated high-resolution AppIcon.icns and AppIcon.png rendered directly from Codex's unmasked mascot composition.
- Version 0.28.3 (55).

## 0.28.2 — Codex's canonical octopus menu-bar icon

- Integrates the canonical maid-octopus menu-bar mask from Codex's PR #1: exact silhouette,
  embedded in the app, tintable template with white details as cut-outs, 18 pt, light/dark.
- Breathing animation, Reduce Motion, accessibility label and the drawn fallback are kept.
- Version 0.28.2 (54).

## 0.28.1 — Living controls and a streaming, general-purpose Housekeeper

- Themed buttons, rail buttons, sidebar rows, action cards and utility tiles now spring on
  press, lift and glow under the pointer, and give a trackpad tick. State-driven only, so
  idle cost is unchanged; Reduce Motion removes the movement.
- The assistant streams its answer token by token for both Apple's model and downloaded
  models, shows "Thinking…" only until the first word, keeps the partial answer when
  stopped, and offers Copy plus Simpler / What next? / Example continuations.
- A warmer, more concrete system prompt answers general questions as well as app ones, and
  is told the exact set of Housekeeping screens so it cannot invent features.
- App status context is only sent to the model for questions about this Mac or
  Housekeeping; general questions are answered from general knowledge instead of being
  buried in scan notes. Mac questions get a fresh volume reading at question time instead
  of an old snapshot.
- Folder evidence no longer hijacks general questions: "What is 17 times 23?" used to be
  answered with folders named 23. It now needs an explicit path, a named folder with a
  folder noun, a distinctive name, or a focused "this folder" reference.
- "What can you do?" keeps the exact tool list even with a model loaded.
- Build scripts resolve the real (non-symlinked) checkout path, fixing intermittent module
  cache collisions when Housekeeping is opened through a symlink.

## 0.28.0 — Truthful controls, honest numbers, the canonical mascot icon

- Clean Up bulk selection ("Select shown"/"Deselect shown") is scoped to the visible
  shelf and search, shows how many selections sit outside the view, and checkboxes are
  disabled while a scan runs instead of silently ignoring clicks. Stopping a scan now
  reports that unvisited categories were not checked.
- Scans and moves show measured completed/total progress; the move sheet states that
  items go to Quarantine (space held, not freed) rather than implying deletion.
- Uninstaller matched related data now starts excluded and must be opted into per exact
  path; the confirmation says so and no longer claims it is included by default.
  Search or filter changes that clear hidden selections say how many were cleared.
- Quarantine reports how many items and how much disk it holds, scopes batch select to
  the search, separates "Delete ALL waiting items" from selected actions, and reads
  manifests/history on a background thread once per activation.
- Local Models distinguishes runtime-resident weights from files on disk and reports
  exact locations and load/unload outcomes; a configured default is never shown as RAM.
- The Housekeeper answers first-party questions (model locations that exist, memory,
  cores, macOS thermal pressure as a category not a temperature) without the optional
  model; open-ended questions reach the model and canned answers are no longer written
  into its chat history.
- The menu bar shows sustained high-CPU and thermal-pressure warnings with an accessible
  label and a working Refresh Health Status; panel and health readings use separate CPU
  baselines so one cannot distort the other.
- The app icon is rendered at build time from the canonical octopus mascot (1024 px,
  full iconset, Icon Composer layers); packaged releases use it instead of the old icon.
- Remaining copy that told the reader to uncheck related files (when they are now
  excluded) is corrected throughout Clean Up, the uninstaller and its explanations.

## 0.27.1 — Fully universal, including every bundled engine

- BookbindServer, embedded Python/native extensions, ffmpeg and ffprobe now support
  both Intel and Apple Silicon. The launcher uses the bundled engine on Intel too.
- One universal download includes the complete toolset. Packaging rejects thin
  native files, external build-machine libraries and a stale frozen Bookbind engine.
- Bookbind 1.5.2 source is versioned with Housekeeping; runtime build inputs are
  pinned. Includes all uninstaller, animated progress and batch Quarantine fixes below.

## 0.27.0 — A dedicated uninstall experience

- Both uninstall screens show the same animated removal workspace, with app icons,
  file transfers, item counts, macOS permission status and a persistent result report.
- Progress follows actual operations; success appears after a recovery record is
  saved. Failed items retain their reason and a Show in Finder action. Interrupted
  removals retain their known successes instead of claiming nothing was moved.
- Review shows a live app/related-item count and size. Include All and Keep All
  Related Files avoid toggling each file individually; paths and categories remain
  visible. Open apps offer a normal quit request before removal is reviewed.
- Results distinguish apps, related files and storage held in Quarantine, with
  restore/review access. Moving files does not claim to free disk space.
- Transfer animation stops offscreen, in the background, during authorization,
  after completion and with Reduce Motion. No idle animation timer is added.

## 0.26.9 — Apps and leftovers together; bulk Quarantine controls

- Both uninstall screens use one explicit app-removal engine. The dedicated
  uninstaller no longer sends apps through the junk-sweep policy or hides failures.
- Matched related files join uninstall by default, with individual checkboxes
  and exact paths in the review. Ambiguous data matched to multiple installed
  apps stays out. Leave Alone applies in both screens and in the engine.
- An app moves before its related files. If the app is running, protected,
  missing, or its move fails, its related files remain in place.
- Permission errors on third-party app bundles offer the macOS administrator
  prompt. The same recovery supports restoring and permanently deleting those
  quarantined apps, without changing their ownership or permissions.
- Quarantine has search, batch selection, Select All Shown, bulk restore,
  Delete Selected and Empty Quarantine. Permanent deletion is confirmed once
  with an item count and total size; partial failures remain visible.
- Bulk restore and deletion run off the interface thread. The uninstaller
  shows scan progress and actual outcomes, with a link to Quarantine.

## 0.26.8 — Bookbind binds again, and the menu bar answers

- **Bookbind engine**: the worker no longer holds the job-table lock for the
  whole encode. `/api/jobs` answers while ffmpeg runs, so the dialog shows real
  progress instead of "Waiting for the engine". The bundled frozen server was
  rebuilt from the current `app.py`.
- **No stale engine**: the app checks `/api/health` and the engine's version
  before adopting a server on ports 8765–8774, clears out an orphan whose parent
  died, and watches the engine while the page is open.
- **Menu bar**: the panel appears before the process sample and layout pass, and
  "Open App" reorders a closed SwiftUI window directly.
- **Quit**: child processes get 1.2 seconds, then SIGKILL, instead of a quit that
  appears to hang.
- **Packaging**: the release script prefers the checkout's Bookbind engine over
  an older copy in `/Applications`.

## 0.24.1 — Official Maid Octopus Mascot & Icon Update

A visual and brand milestone featuring the official Benign Monster Works octopus mascot dressed in housekeeper attire:

- **Official Mascot App Icon & Assets**: Generated natively via Antigravity image generation. Features the signature crimson Benign Monster octopus with circular white eyes dressed in a maid's uniform (lace cap, white ruffled apron, black collar) holding housekeeping essentials: feather duster, spray bottle, vacuum hose & nozzle, squeegee, yellow sponge, and chrome wrench.
- **Full-Bleed macOS Icon**: Created edge-to-edge `AppIcon.icns` using `script/make_icon.sh` for pixel-crisp display in the macOS Dock, App Switcher, and Finder.
- **Brand Identity Alignment**: Replaced all obsolete badge text; the app UI and icons cleanly represent **Housekeeper by Benign Monster Works**.
- **Universal Multi-Architecture Build**: Shipped fat universal binary supporting both Apple Silicon (`arm64`) and Intel (`x86_64`) Macs on macOS 13.0+.

## 0.24.0 — Benign Monster Works edition, 5-room Dad-Simple navigation, runaway zombie watchdog, and 3-tab updater

A major milestone release introducing the Benign Monster Works brand identity, a complete "72-year-old dad" navigation overhaul, and powerful diagnostic superpowers:

- **Benign Monster Works Brand Identity**: Welcoming mascot artwork, polished typography, and clear provenance ("Made by Morad · Benign Monster Works").
- **5-Room Dad-Simple Navigation**: Replaced the 15-item sidebar clutter with 5 clear, unmistakable primary rooms: **Dashboard**, **Clean Up**, **Update Apps**, **Uninstall Apps**, and **Cooling & Fans**. All advanced utilities (Space Lens, Local MLX Models, Terminal Health, Bookbind, MediaDock, Two Folders, Routes, Quarantine) are neatly organized inside a collapsible "Advanced Tools" drawer.
- **Zombie & Runaway Process Watchdog**: Real-time detection of infinite loops (such as multi-day runaway Python scripts) and indefinite sleep inhibitors (`caffeinate`). Immediately displays a prominent, friendly alert card on the Dashboard and Menu Bar with a 1-click **[Stop Task Now]** button.
- **Modern Developer & AI Cache Hunter**: Deep detection and safe purging for `uv` package caches, Hugging Face AI models and tokenizers (`~/.cache/huggingface`), MLX vision model caches, Codex runtimes, Apple Music cached album covers (`AMPArtworkAgent`), and updater caches.
- **3-Tab Intuitive Updater**: Segmented into **Mac Apps**, **Homebrew Tools**, and **Unknown Origins**. Includes quick **[Select All]** and **[Deselect All]** actions, an **Ignore List** for skipped packages, and a right-click **"Reveal in Finder"** context menu on every installed application.
- **Universal Binary (`arm64` + `x86_64`)**: Native high-performance executable compiled for both Apple Silicon (M1/M2/M3/M4) and Intel Macs on macOS 13.0+.

## 0.23.0 — Menu bar one-click process killer, Free RAM purge, Apple Silicon MLX model loader, and clean updater

A targeted UX and capability leap inspired by CleanMyMac and Mole:

- **Menu Bar Widget Redesign & One-Click Process Killer**: Spacious, modern layout with real-time hardware gauges. Replaced niche subtool buttons with core quick actions: `[Open App]`, `[Free RAM]`, `[Clean]`, `[Cooling]`, and `[Updates]`. Added a segmented `[Top CPU | Top RAM]` consumers inspector where every single process row includes a direct, one-click `✕` termination button right on the row, freeing CPU and memory immediately without forcing nested sub-page navigation.
- **Instant Memory Purge ("Free RAM")**: Built-in virtual memory compaction and cache purge that releases inactive memory buffers, flushes URL and image caches, and drops memory pressure cleanly with real-time feedback.
- **Apple Silicon MLX & Local Registry Model Loader**: Full native discovery for local AI models across `~/.mlx-lm` and `~/Models` (`llm/`, `speech/`, `voice/`, `image/`). Seamlessly detects and surfaces Morad's MLX models (`Qwen 3.5 4B Claude Heretic 4-bit`, `Qwen 3.5 9B 4-bit`, `Whisper Large v3 MLX`, `Fish Speech S2 Pro 8-bit MLX`, `SenseVoice ONNX`, and more). Displays resolved symlink paths, true disk footprints, quantization tags, and enables one-click default switching via `~/.mlx-lm/models/current`.
- **Clean Updater Workflow & Direct Website Links**: Added direct "Open App Store" actions for Mac App Store apps (`macappstore://showUpdatesPage`). Added official "Visit Website" links for web-distributed tools. Downloaded update packages are saved visibly in `~/Downloads/Housekeeping Updates` instead of hidden app caches, and backup copies of replaced applications are cleanly moved to `~/.Trash`.

## 0.22.0 — Fans & thermals, modern updater with sudo, Space Lens, and dedicated uninstaller

A comprehensive overhaul giving the kitchen-sink experience breathing room, intuitive navigation, and direct hardware control:

- **Fans & Thermals Control**: Native Apple SMC and IOHID thermal interface for Apple Silicon (M1/M2/M3/M4/M5) and Intel Macs. Live readouts of CPU, GPU, Battery, and system average temperatures alongside real-time fan RPM gauges. Five cooling profiles: *System Auto* (macOS thermal algorithm), *Quiet* (minimum baseline RPM), *Balanced* (50% sustained cooling), *Full Blast* (100% maximum RPM), and *Custom* with a live slider. Automatic safety guards restore Apple thermal control on exit. Integrated across Overview, sidebar, keyboard shortcuts, and menu bar vitals.
- **Rebuilt App & Package Updater**: Overhauled with spacious CleanMyMac-style cards. Hero banner with one-click *Update All*, live progress bars, and individual *Update* buttons per row. Includes automatic macOS administrator authorization (sudo via native authentication prompt) when Homebrew formulae or casks require installer privileges, eliminating terminal hangs. Built-in Full Disk Access check and one-click guidance.
- **Space Lens & Storage Explorer**: Instant volume breakdown (Used vs Available) with visual segmented bar. Fast category intelligence (Applications, Developer & Caches, Media, Downloads, Documents, Trash) without multi-minute crawling freezes. Dedicated *Large & Old Files* explorer (>200 MB) and fluid *Folder Explorer* with instant drill-down, breadcrumb navigation, and Finder integration.
- **Dedicated App Uninstaller**: Clean removal of applications and their scattered leftovers across `~/Library/Application Support`, `~/Library/Caches`, `~/Library/Preferences`, `~/Library/Saved Application State`, and `~/Library/Containers`. Granular component inspection and safe Quarantine archiving.

## 0.21.1 — the Bookbind catalogue search reaches the catalogue

**Search online catalogue**, on the Bookbind screen, failed on this Mac with
`CERTIFICATE_VERIFY_FAILED: unable to get local issuer certificate`. Not a network
fault: a python.org Python on macOS has no root certificates until its
`Install Certificates.command` is run, and every https request fails verification
until then. The trust store is now named — `certifi`'s bundle when installed, macOS's
`/etc/ssl/cert.pem` otherwise — for the catalogue lookup and for cover downloads.
This is Bookbind 1.5.1 carried inside the app.

## 0.21.0 — bars instead of spinners, and a way forward

Two long operations answered "is it working" and never "how much longer". **Update Apps**
now shows a bar over the whole run — *3 of 5 updated*, with the name being worked on under
it — counted in rows, because a row is the only unit with a real length across Homebrew,
GitHub releases and the store. The reading pass behind it has a bar in two honest states:
travelling (*Counting what is installed*) while the bundles are being counted and there is
no denominator, then filling (*Reading 34 of 210*) once the inventory lands. Housekeeping's
own update shows *Step 3 of 6* over its six named steps.

The disk browser gained **Forward** (⌘]), beside Back, so the path bar can be walked in
both directions; opening anything new clears it. Measuring the disk now fills a bar over
the root's top-level folders — *5 of 134* — with the file count, bytes read and current
folder beneath it, instead of a spinner and two live counters.

Motion is back at twenty frames a second wherever the mark can be seen, which is smoother
than the twelve the menu bar ran before 0.20.1. The window costs about 2.5% of one core
while frontmost; idle in the menu bar it is still 0.0%.

## 0.20.1 — she stops breathing for an empty room

A copy of Housekeeping sitting in the menu bar with no window open was holding about 28%
of one core, all day — the top consumer on the machine by its own panel's reading — while
doing nothing at all. Two animations were responsible. The menu bar octopus was played
back on a twelve-frames-a-second timer installed at launch and never stopped, and the
window's marks were `TimelineView`s redrawing at twelve and twenty frames a second even
with `working: false`, from a window SwiftUI had closed but not torn down.

Motion is now spent from a budget: it runs while the app is active, while the mark's own
window is on screen, and for a moment at launch, and stops dead otherwise — a still frame,
no timer, no layout. A sleeping display stops it too. Two more costs fell out of the same
measurements: the panel's octopus is now still, because every animated frame in a popover
re-solves the panel's whole Auto Layout at about 1.4% of a core per frame; and the panel's
height reporting is debounced, because resizing the popover made it lay itself out again
and report a new height, round and round.

Measured after the change on the same Mac: 28% → 0.0% in the menu bar with the app in the
background; ~2.6% with the window open and frontmost; ~1.5% with the panel open.

## 0.20.0 — Local Models, and the octopus opens the window again

**Local Models** is a new screen, in Maintenance and in the Jobs menu (⇧⌘I):
everything installed for local inference in one list — Ollama, LM Studio, the
housekeeper's own weights, a running MLX server, and the Hugging Face cache — with
what each one weighs on disk, what each one is holding in memory now, and a Load or
Unload on every row that can take one. Nothing is downloaded from it and nothing is
deleted by it: the only thing this screen changes is memory.

Loading is measured before it is offered. A model that needs more memory than is
free is shown with the arithmetic — "this one needs about 6.4 GB and 3.9 GB is
free" — instead of a button, because on a 16 GB Mac a model that does not fit does
not fail politely. One model loads at a time, and **Unload Everything** is there for
when the machine needs the room back. LM Studio is read as a folder and never woken
by a command; Ollama is read through its own service; the Hugging Face cache is
listed as downloads, because a file that nothing can run is not a model you can load.

The five buttons at the foot of the menu bar panel — Open, Scan, Ask, MediaDock,
Bookbind — work again. They were bringing a window that SwiftUI had already finished
with to the front: it stays in the window list with its style mask intact, so it
still answers "can I become the main window", and ordering it forward put nothing on
screen. The live window was always there, one entry further down. A minimized window
is now restored rather than left in the Dock, and an app that is refused activation
still puts its window in front. The panel itself is also reachable without a mouse:
**Jobs ▸ Menu Bar Panel** (⇧⌘M).

## 0.19.0 — Bookbind takes a drop, and shows you the run

The Bookbind screen can now be handed a folder by dragging it in from the Finder,
and pressing Make the audiobook opens a panel that follows that one run to the end.

A folder dropped on the screen becomes the book's folder — the one the `.m4b` is
written into and the one the originals are moved aside inside — and loose audio
files are added to the chapter list already there. A veil comes up while files are
held over the page, and a drop that holds nothing playable says so rather than
doing nothing. The drop is caught by the app rather than by the page, because a web
page is never told where a dropped file lives and Bookbind needs the real path; the
same catcher is carried by Bookbind.app.

The run panel shows planning, then a real percentage with the audio done out of the
audio total, then checking, then moving the originals aside, and then Saved — the
exact path the book was written to, with Show in Finder. It can be stopped, sent to
the background and brought back with Progress on the job, and closed without
stopping anything. The bundled engine is Bookbind 1.5.0.

# Housekeeping changelog

## 0.18.6 — Optional Dock icon

Settings → Startup includes Show in Dock. Turning it off switches to accessory
mode immediately, leaving the menu-bar octopus and its window-opening and Quit
actions available. The preference survives relaunch; turning it back on restores
the Dock and Command-Tab entry. Existing windows stay available during the change.

## 0.18.5 — Platinum layout repair

Platinum uses the shared storage overview and a wrapping tool grid so every tool
stays reachable without horizontal scrolling. Repairs the compressed title strip,
uses compact system typography and responsive beveled buttons, and keeps shared
cards square and unlit. Backgrounds receive the resolved theme explicitly so
modern lighting does not leak into Platinum windows. Settings uses the native
SettingsLink, repairing the inactive toolbar action on current macOS.

## 0.18.4 — Burgundy surface refinement

Adds soft directional lighting to the burgundy workspace and sidebar, fine
highlighted edges and shaded panels, and a satin finish on primary controls.
The overview uses quieter typography, inset tool symbols, a graduated storage
meter, and subtle card hover feedback that respects Reduce Motion.

## 0.18.3 — Update-list caption

Adds “(probably pirated?)” beside the Unclear origin group heading.

## 0.18.2 — Visible model deletion in Settings

Settings shows downloaded models and their disk usage directly, with Delete model
and Delete all downloaded models actions. Confirmation lists the exact files and
size before removal. Empty storage is shown explicitly. Apple's system-managed
model is excluded.

## 0.18.1 — Specific folder explanations

Folder questions resolve against the complete held inventory and known app
locations, with the discussed path shown in chat. Exact paths and matching
selected folder names receive a read-only check of directory metadata and up to
16 immediate child names. File contents are not read. Missing and ambiguous
paths remain explicit; a short name cannot silently identify an unrelated folder.

Relevant folder facts and recorded app assessments precede general scan status,
so narrow provider contexts retain the subject. Explain this folder opens with
the path and known purpose where available. uv package-cache explanations cover
Python packages and versioned cache buckets; persistent uv Python installations
and tool data are identified separately, with official documentation references.
Chat remains optional, and no models are downloaded by folder lookup.

## 0.18.0 — Optional chatbot and model choices

Chat starts Off on fresh installations and upgrades without an explicit saved
choice. Choosing a model never downloads it. A separate Download button shows
the file size, and Not now leaves all Housekeeping tools available. Model choice
and download management are available in both the chat panel and Settings.

Choices include Gemma 3 1B (806 MB), Qwen 2.5 1.5B (986 MB), Qwen 3 1.7B
(1.11 GB), Gemma 2 2B (1.71 GB), and the optional Qwen 3 4B (2.50 GB).
Each download has its own resumable partial and pinned SHA-256. Users can pause,
switch, and remove individual downloads or all app-managed model files after
confirmation. Older weights are counted in the storage display.

Apple Intelligence uses the on-device system Foundation Model on eligible Macs
running macOS 26 or later, with availability checks and no separate Housekeeping
model download or cloud fallback. Other Macs retain the downloadable options.
Conversation framing supports general questions and Gemma's documented role
format. All chat providers share the app's recorded-assessment protections.

## 0.17.1 — Housekeeper conversation repair

Housekeeper uses Qwen3 4B Instruct in place of the previous 0.6B model. Downloads
are checked against the published SHA-256 before installation. Previous weights
are retained for rollback and are never silently used for new conversations.

Removal questions about a selected path quote the app's recorded assessment and
risk directly. Generated explanations cannot replace that recorded verdict.

Each question receives current app status and a bounded sample of recorded
findings. Context is carried as context, with complete recent conversation pairs
and the actual latest question. Repeated long answers are retried once and then
reported as an error. Responses can be stopped, conversations reset, and tools
opened directly from the panel. The model loads on the first question and releases
its memory 45 seconds after the panel closes. The burgundy appearance is retained.

## 0.17.0 — Modern desktop redesign

The modern appearance now uses a compact grouped sidebar with a visible current
selection, a retained burgundy palette with a warm light variant, larger shared typography, flat controls,
square selection boxes, and quiet panel borders. The animated circular launcher
is replaced by an overview showing live volume capacity and available storage,
with direct cleanup, disk, update, and utility actions. Active cleanup readings
can be reopened from the overview without starting over.

Cleanup actions sit below a separate selection summary. Rows and navigation
respond on hover, and tools remain accessible while work is running. The window
uses normal desktop resizing. Settings opens through the native SettingsLink on
macOS 14+, and includes System, Light, and Dark appearance choices. The classic
appearance remains available.

## 0.16.1 — Navigable tools and inspectable cleanup

Tools share the main window with persistent navigation. Disk, folder comparison,
route testing, and phone controllers retain state when switching tools. Contextual
help opens above the active tool. Update and environment readings survive navigation.

Clean Up gains search, largest/smallest/name/date sorting, per-category results as
scanning progresses, current-path measurement feedback, cancellation, visible-item
selection, and a count of selections outside the current view. Every candidate has
an inspector and Finder reveal. App-related files expand without truncation and
must be explicitly included in uninstall; confirmations list every exact path.
Matching no longer accepts an arbitrary embedded bundle-ID substring. Duplicate
and nested candidates are counted once. Protected apps and related data are filtered.

Disk browsing gains filtering and five sort orders. Main findings default to largest
first with smallest and name ordering available. Text distinguishes incomplete scans,
installed-app support data, unverified installers, and storage retained in Quarantine.

Assistant opening explanations now quote recorded facts directly. Answers from an
older subject are discarded after changing subjects.

Xcode now includes all six cleaner sources, all 23 rule files, and the assistant
runtime. The run script also stages Bookbind resources and verifies the app signature.

## 0.16.0 — Clean Up screen

A Clean Up screen, built the way a cleaner is expected to work: everything on one page, each
shelf named, and nothing moved without a tick and a typed word.

- **Clean Up is a screen now, not a suggestion.** A new door on the ring and a job in the bar
  open one page with six shelves: everyday junk (caches, logs, saved state, crash reports),
  developer caches (npm, pip, cargo, Gradle, Xcode, Homebrew and the rest), project build
  folders (`node_modules`, `build`, `dist` and friends), installers (`dmg`, `pkg`, `iso`, and
  archives over 200 MB), large files over 500 MB or over 200 MB and more than a year old, and
  apps you no longer need together with the files they left behind. Each shelf says how much
  it holds and how many items, and every row can be read before it is ticked.
- **Nothing here deletes anything.** Every move goes through the same engine the rest of the
  app uses: the manifest is written first, the files go to Quarantine, and they can be put
  back. Emptying the Trash is the one exception, and it is in the screen as its own shelf with
  its own warning, because macOS really does delete that.
- **Three confirmations, each in a word.** Cleaning asks for "clean", uninstalling for
  "uninstall", emptying the Trash for "delete". A run that only part-succeeds says which files
  stayed where they were instead of reporting success.
- **Right-click anything on the shelf.** Every row answers a right-click with Show in Finder,
  Ask the Housekeeper About This, Copy Path, and Leave This Alone. Leaving something alone puts
  it on the Left Alone list and takes it off the screen immediately — a file that stayed
  visible after being protected would make the reader doubt the list, not the file. The next
  scan honours it without being told.
- **The housekeeper explains and still does not decide.** Its prompt now refuses to offer a
  verdict of its own: it may only repeat the one Housekeeping gives it, and when there is no
  verdict in the briefing it says what the item is and leaves the decision alone. The opener
  on the Clean Up screen no longer invites a recommendation.
- **Copy that reads like a person wrote it.** "Folders that belong to no known app" is now
  "folders that belong to no app", the deep-sweep switch says what it does before it says what
  it costs, and every scan note is a sentence rather than a status line. The Trash note now
  says the real reason it can be unreadable — Full Disk Access — instead of guessing at a
  locked file.

# Housekeeping 0.15.0

MediaDock 9 and Bookbind are screens in this app now, not two other apps it kept in a drawer.

- **The kitchen sink.** Both used to sit behind an Extras door that started them as separate
  programs. That was the wrong shape: they were inside the bundle, but they were not inside the
  app — each one opened its own window, kept its own Dock presence while it ran, and had to be
  quit on its own. The door is gone, and so is the embedding. MediaDock's sources compile into
  this binary and its screen opens on top of the window like every other screen here; Bookbind
  keeps its Python engine, which starts with the app and stops with it, but its page is shown in
  the app's own web view rather than a browser window of its own.
- **The ring has twelve doors, and two of them are new.** MediaDock 9 and Bookbind sit beside
  scan, browse, routes, spoof and the disk-reading screen, with the same faces and the same one
  line of description as everything else. The menu bar panel has a door for each, and both are in
  the Jobs menu — MediaDock on ⇧⌘D, Bookbind on ⇧⌘O.
- **Closing the screen does not lose the work.** Bookbind's page is kept by the app rather than by
  the sheet, so a folder half chosen, or a merge still running, is still there when the screen is
  opened again. MediaDock keeps its log and its settings the same way.
- **Bookbind travels as its program files.** The release no longer carries a second `.app`, and no
  longer ships the 121 MB frozen server: `app.py`, `bookbind_cli.py` and `static/` go into
  `Contents/Resources/Bookbind`, and the engine runs them with the Python already on the Mac. If
  Python or the tag reader is missing, the screen says which one and how to get it, rather than
  failing silently.
- **MediaDock's own updater is gone.** It compared its version against a bundle that is no longer
  MediaDock's, so it could only ever be wrong. Housekeeping's self-update covers both.
- **Both screens wear the house's appearance.** MediaDock arrived with its own cream-and-steel
  palette and Bookbind's page with a light blue one; inside this app both now use the maroon glass
  the rest of the window is made of — the same ink, the same red, the same rounded panels and
  system type. MediaDock reads the active theme and switches back to its retro face when the app is
  set to classic9; Bookbind's page gets a stylesheet that overrides only the colours it already
  reads, so its layout and behaviour are unchanged and the skin comes back after every reload.
- **The menu bar panel answers back.** Every room and every hand is a button now. Clicking
  PROCESSOR, MEMORY, DISK, NETWORK, GRAPHICS or BATTERY opens a page in the panel itself: the live
  reading, what the number actually counts, and what sits behind it — the busiest hands for the
  processor, the biggest holders for memory, because "11.6 of 16 GB" is a figure and not an
  explanation. Clicking a hand opens it by name, with its share of one core, the memory it is
  holding, and quit or force-quit behind a confirmation that says what each one does. Every page
  ends with a door to the housekeeper, opened already holding that reading, so the question can be
  asked in the panel's own numbers. The panel resizes to whichever page is showing, and closes
  back to the overview.
- **Every screen has a way back.** MediaDock 9 and Bookbind open over the window like every other
  screen, but neither carried a way out of its own: MediaDock had none at all, and Bookbind's only
  exit was a Done at the bottom of a 780-point page. Both now start with a Back at the top left,
  the same place the panel's room and process pages put theirs, and it says where it goes.
- **The findings list can be organised by size.** The filter bar now carries a small Kind / Size
  control beside the search field. Kind is how this list has always read — one heading per kind of
  residue, each group biggest first. Size drops the headings and puts every finding in one list,
  biggest first, so the total in the header can be walked down from the largest thing; its heading
  keeps the count and the total where the grouped headings put theirs. It changes the order only —
  never what was found, what it is, or what is ticked.
- **The update list is grouped, not one wall.** Seven channels used to be flattened into a single
  alphabetical list under one heading. They are now five families — Homebrew, Applications, App
  Store, macOS, Unclear origin — with a chip strip above them carrying the count in each, and one
  heading per family that says how many are in it and what Housekeeping does about them. The
  heading's tick box selects the whole family, and its own Update button runs only that family.
  Each row grew the icon it deserves: Homebrew's burnt-orange mug, the App Store bag, and, for a
  real application, its actual icon read off the bundle.
- **The Housekeeper answers the question in front of it.** Asked three questions in a row about one
  list, it used to answer the third with a paraphrase of the first. It is now told to answer only
  what was asked and to never reuse a sentence it has already said, and the runtime runs a little
  warmer with a repetition penalty. The briefing also now states, for a family with nothing in it,
  what Housekeeping would do about it — previously the App Store had no line of its own and the
  model, given a gap, filled it with an invented reason.

# Housekeeping 0.14.0

The window opens on a picture of everything it can do, and two other programs now travel inside it.

- **The welcome screen is a ring of doors.** Four jobs sit around the octopus in a circle — scan,
  browse, routes, spoof — with Extras beneath and the disk-reading screen on its own. Each door is a
  disc with a colour and a face, and each says in a line what it is for. The cue is Jeopardy's board:
  a shape is remembered before a label is read, and a reader who does not yet know what the app does
  can find out by looking rather than by opening every menu.
- **Extras.** MediaDock 9 and Bookbind — the two other apps built here — ship inside the bundle, so
  the Extras screen can start them without being told where they live. A build made from a checkout
  that has not built them says so instead of offering a dead button. Bookbind's program files are
  staged into its embedded copy the way its own release workflow stages them; without that the
  copied bundle cannot find its own code and opens to an error.
- **One sheet at a time.** Fourteen independent presentation flags became one optional screen.
  AppKit attaches a single sheet to a window, so the flags were never fourteen windows — they were
  one window and an invisible queue: ask for Extras while Update Apps was open and Extras waited
  behind it, then appeared when Update Apps closed as though the click had just happened. The flags
  survive as computed properties, so every existing call site reads unchanged, and the screen asked
  for last is the one that shows.
- **The command menu is called Jobs.** SwiftUI names the app menu after the app, so a command menu
  called Housekeeping put the name in the menu bar twice.
- **The update list can be chosen in groups.** Every channel heading now carries its own tick box and
  a link that updates only that group — Homebrew applications, Homebrew packages, GitHub releases —
  and Select all and Select none sit beside the ticked count at the bottom, acting on whatever the
  list is showing. Leaving Homebrew alone while replacing three bundles no longer means walking the
  list row by row. A group Housekeeping cannot finish itself shows a dash in that box rather than a
  tick, so the control never offers something the Update button would then ignore.

- **The octopus now opens a live panel.** Clicking the menu bar icon no longer drops a list of
  commands; it opens a small window on the machine as it is this second — a verdict and a score, the
  processor with the last half-minute drawn behind it, memory, disk, network, graphics and battery,
  and the three busiest programs by name. The numbers are readings, not stored ones: each is the
  difference between two samples a second apart, which is the only way a counter that climbs forever
  can say anything at all. The octopus in the panel works harder as the processor does. Nothing is
  measured while the panel is shut. The old menu is still there on a right-click.
- **Open at login.** A switch in the panel turns it on and off, and it reports what is true rather
  than what was asked: if macOS is waiting for approval it says so and offers the button, and if it
  was turned off somewhere else, the switch shows that the next time the panel opens.

# Housekeeping 0.13.0

Housekeeping gets a face, a way to update itself, and a command line other apps can call. The engine
underneath is the one that has been reading disks since the first release; what changed is how much of
it a reader can see, and how little of it now has to be reached through the window.

- **She is drawn, not pasted.** The housekeeper — the octopus — is the app's mark, and she is built
  from paths rather than shipped as a picture. That is what lets her stay sharp at eighteen points in
  the menu bar and at a hundred and four on the sweep screen from one set of coordinates, and it is
  what lets her move: she breathes, her hands swing while she is working, and her eyes follow the room.
  When she is not working she settles to a slow breath rather than stopping, because a mark that has
  gone still reads as a window that has stopped. The one place she is not drawn is the app icon, which
  has to survive being shrunk by the Dock and rendered on a plinth by a system that is not asked first.
- **The navigation is a rail, not a row of tabs.** The sections sit down the left as coloured discs set
  into sockets, each with its own colour and depth, each arriving as the window opens. A flat row of
  words asks a reader to read; a rail of shapes is scanned once and then known, and the shape is
  remembered before the word is. The section a reader is in is the one lit up, so the rail also answers
  where they are without a title repeating it.
- **The update check reads commits, not release pages.** Housekeeping updates itself from the folder it
  was built from: it asks GitHub how far behind the local copy is, fast-forwards the tree, builds a new
  copy beside the old one, verifies it, and only then hands over — so a failed build never replaces a
  working app. Releases are published by hand and lag behind `main`, which is why the check compares
  commits: a reader running the newest code would otherwise be told there was nothing new. It refuses
  to update over changes that are not committed rather than reconciling two histories, it never
  downloads a build, and it says which of those two it hit.
- **A command line.** `housekeeping` reads the same disk the window reads and prints in one line what
  the window shows in a panel — `scan`, `explain`, `where`, `quarantine list` and `quarantine restore`,
  plus `version` and `help`. It exists so other tools can ask what is taking space without a window
  having to open, and it is deliberately the same engine: nothing the command line can do is something
  the window cannot, and nothing it does moves a file without being told to.
- **The copy was rewritten for someone who does not already know the words.** "Also measure folders
  that belong to no known app" replaced a line about unclaimed paths; the door to the question box is
  called "Talk to the Housekeeper" instead of "Ask about this". The app knows what sixteen apps and
  tools keep their files, and it now says it in those words. Where a thing cannot be explained in
  plain words — what is inside a folder nobody claims — it says what it does not know instead of
  sounding as if it does.

# Housekeeping 0.12.0

Housekeeping can now test the routes a VPN client offers and say which of them actually carry traffic.
It is the first part of the app that is about the network rather than the disk, and the first that
changes the state of the machine while it is open.

- **One server, one setting, one at a time.** A VPN client holds a single tunnel, so a route can only be
  tried alone: connect, measure, disconnect, next. That is the whole design, and it is also the reason
  the screen warns before it starts rather than after — for the length of a run the connection drops and
  comes back over and over. That is the test working, not a fault.
- **What it measures.** Time to connect, round-trip time, jitter, packet loss, and — on the deeper
  passes — a real page fetched through the tunnel. A route that connects but returns nothing is failed,
  not merely slow, which is the failure a ping alone cannot see. Before any of it, it measures the same
  things with the VPN off, so every result has something to be compared against, and each route is
  sorted into Excellent, Good, Usable, Poor or Failed.
- **Servers, protocols and ports are all tried.** A client's own window lists its servers but says
  nothing about which of their settings this line will carry, and the answer is rarely the same for all
  of them. Windscribe and ExpressVPN are read directly from their command-line tools, each with the
  protocols and ports that provider actually offers — ExpressVPN has no port axis, so it is not asked
  for one.
- **Two ways in, one engine underneath.** Simple asks which countries to cover, offers three depths —
  Quick for a first look, Thorough for every datacenter over both TCP and UDP, Careful for the real page
  load that catches a route which connects but carries nothing — and explains the result in plain words.
  Advanced exposes every control, including the timeouts and the probes. Both drive the same run, so
  there is one behaviour with two doors.
- **It leaves the machine disconnected.** Always, including when stopped early. It never connects to a
  server that was not on the list it was given, and it never leaves the tunnel up on the last one it
  tried as a convenience. A run in progress also holds the sheet open, because a test that vanished
  behind a stray Escape would take its result — and its Stop button — with it.
- **A client it cannot drive is said so, not worked around.** If the command-line tool is missing or not
  signed in, the screen says that and offers nothing else. Anything the provider needs fixed first — a
  daemon that is not running, for instance — is shown as an advisory to act on, never repaired on your
  behalf.
- **A log, if you want one.** At the end of a run it asks whether to keep a record, and if you say yes it
  appends a section to `~/Documents/Housekeeping/route-log.md`: the date and time, the provider, and
  which country, city, protocol and port carried traffic and which did not. One file rather than one per
  run, so a month of results can be read in a single place. The question is asked, never assumed.

# Housekeeping 0.11.0

Housekeeping can now hold two folders that are supposed to be the same thing up against each other — a
library and its backup — say what is on one side and not the other, and put the missing piece where it
belongs. It is the first part of the app that copies anything.

- **Two folders.** A new screen compares a pair — a library against its backup, a working drive against
  the archive — and reports the difference in both directions: what B has that A has not, what A has
  that B has not, what the two sides call the same name but hold different bytes, and what moved or was
  renamed rather than lost. Matching is by **content**, never by path. This matters more than it sounds:
  compare by path and every past reorganisation reads as a library deleted and rewritten, which is the
  one answer that would make this screen useless and dangerous at the same time.
- **Reading a file only when it has to.** Size and a modified date are enough to call two files the same
  almost every time, so that is what is read first, and the file itself is opened and hashed only when
  those two disagree. The one place a hash is unavoidable — working out that a file is missing from A
  because it is sitting under a different name in B — is capped, so a pair with hundreds of thousands of
  files reports what it could establish rather than running all night.
- **An unmounted drive is not an empty drive.** If a side is not there, Housekeeping says so and reports
  no findings at all. It never announces that the whole library is missing because a drive is in a
  drawer, which is the failure that would tempt somebody into 'restoring' a perfectly good archive over
  a good one.
- **A side can be closed.** A pair can name one side as frozen — the archived drive that is not being
  added to any more — and the direction switch is then unavailable rather than merely discouraged. The
  comparison still runs, because knowing what a closed archive is missing is worth knowing; what stops
  is the writing. When the plan is empty for that reason the screen says so in a sentence, so an empty
  plan never reads as 'nothing is missing'.
- **Some things are absent on purpose.** A path can be marked as existing on one side by design, and
  then its absence is not counted as a gap — but it is still compared if it *is* present on both sides.
  Photos that only ever lived on the working drive are the case this was built for.
- **Copy is the one new thing it does.** Until now Housekeeping only ever moved a file into Quarantine.
  Reconciling has to be able to write the missing copy into place, so that capability was added, and it
  is deliberately the narrowest version of it: a copy goes only into a pair's own writable side, a
  destination that resolves outside that side is refused rather than executed, and nothing is ever
  deleted to make room. Anything that has to come *off* a disk still goes through the same Quarantine,
  listed on the same screen and put back by the same Restore.
- **Every run leaves a record.** What was copied, what was moved aside, where each one went and what
  came of it, written as one line per change to a file you can open. An undo needs to know where a file
  went, so the record names the destination rather than only the source — and the screen can take you
  straight to it.
- **Nothing is ever ticked for you.** The plan arrives with no row selected; copies are one button, and
  everything a run would move aside is a separate, deliberate one. Every row states what it will do
  before it can be pressed.
- **What exists in only one place is named, not measured.** The record already holds libraries that have
  no second copy anywhere — the music library, the Iranian TV archive — and the screen says so in as
  many words rather than offering to compare them against nothing.
- **The Xcode project names every source file again.** The project file had stopped listing the app's
  setup-check, housekeeper and menu-bar sources, so building it in Xcode or through `build_and_run.sh`
  had been failing on files that were sitting right there. It lists them now, and the app builds and
  runs from Xcode as it did before.

# Housekeeping 0.10.0

Housekeeping can now look at the tools that are already installed and say what is wrong with them —
and, when you agree one at a time, put it right. It is the first part of the app that runs anything.

- **The setup check.** A new screen reads the machine the way a person debugging a broken command
  would: which program actually runs when you type a name, whether the link that reaches it leads
  anywhere, whether what a package installed is linked and complete, whether a package manager has
  been superseded, and whether something was put in place by hand rather than by the tool that
  claims to own it. Each thing it finds is one row, said in a sentence.
- **It runs, and that is new.** Until now Housekeeping measured and moved files and ran nothing.
  This screen runs Homebrew's own commands and rewrites a line of shell configuration. The safety
  model changes to match: nothing is ticked for you, nothing runs until you tick a row and press the
  button, and every row states in advance what it will change and what would undo it before it is
  offered.
- **One finding, one action, one row.** A fix that is really a sequence is a script, and a script is
  not a thing anyone can consent to. So a finding that would need two steps is reported as it is,
  with the commands shown, and no button. Anything that does have a button changes exactly one
  thing.
- **Moves go through the same Quarantine.** A repair that takes something off the disk — a dead
  symlink, a stray copy of a program shadowing the real one — moves it into the folder an ordinary
  cleanup uses, recorded in the same manifest, listed on the same Manage Quarantine screen, put back
  by the same Restore. There is one recovery screen, not two that can drift.
- **A failure is that row's own news.** Repairing proceeds in the order given rather than stopping
  at the first refusal, and each failure is reported against the row it belongs to, so one thing
  needing an administrator does not hide the twelve that worked.
- **Nothing that needs a password is run.** A few of the things the check can find — a Python
  installed by hand, a superseded package manager — can only be removed as an administrator.
  Housekeeping shows the command and does not run it, because it does not ask for your password.
  A finding it cannot fix says so in as many words rather than offering a button that would fail.
- **The whole Mac in one press.** "Look Everywhere" runs every reading the app has — the disk, the
  setup, the update list — one after another, with the octopus visibly working while it goes, and
  hands back a single account of what each one found. It is automated exactly as far as reading:
  nothing is ticked, moved, installed or fixed, and each count on the screen it leaves behind is a
  door to the screen that already asks before it changes anything. Stopping it stops the reading in
  flight and nothing else, because nothing had been changed for the stop to undo.
- **Every door is on the bar, in the order a reader wants them.** The row across the top no longer
  carries some of the jobs and leaves the rest in the app menu: the setup check — which had a menu
  item and no button anywhere in the window — and Settings are on it beside the others, and the row
  is grouped rather than one flat run. What reads the Mac and changes nothing comes first; then the
  two drawers holding what Housekeeping has already moved aside or been told to leave alone; and,
  apart from both, the two things that are about the app itself: its settings, and the housekeeper.
  The app menu still carries every one of them as a shortcut, so nothing here is the only way to
  reach a job — only the way that is visible.
- **The housekeeper is reachable from everywhere.** Every screen and every sheet now carries a way
  to open it: the bar across the top of the main screen, the Quarantine screen and each item in it,
  every update row, the disk browser on the folder you are standing in, the setup check, each
  cleanup candidate, the Settings window, and the last confirmation before a move. What it is handed
  is that screen's own subject, drawn from the same sentences the screen already prints, so the
  reader and the model are looking at the identical account.
- **A dead link is no longer mistaken for an empty space.** Restore and Undo asked whether anything
  was at the original path by following the link, which answers *no* for a link whose target is
  gone — exactly the items this app promises to hand back. They now check for the item itself, so a
  broken symlink waiting at a path is seen and refused rather than quietly written over.

# Housekeeping 0.9.0

There is now someone in the house. An octopus sits in the menu bar, and when you want to know what
something is, you ask it instead of reading a table.

- **The Housekeeper (⌘K).** A small local model that explains what Housekeeping found. It talks in
  plain English about one finding at a time — what the thing is, why it is on your disk, and what
  Housekeeping's own verdict was. It arrives as a download on first use, around 380 MB, and runs
  entirely on your Mac; nothing about your files leaves the machine.
- **It explains. It does not decide.** The verdict you act on — *Ready to go*, *Worth a look*,
  *Leave it alone* — is drawn by Housekeeping, above the octopus's answer, in the same words as
  everywhere else in the app. The model is handed that verdict as a fact and is never asked whether
  something should go, never sees what is ticked, and cannot clean anything. That division is why a
  model this small is enough: the judgement was already made and written down by hand, and the
  model's only job is to say it in sentences.
- **An octopus in the menu bar.** The mark from the app icon, animated — breathing, tentacles
  drifting — and still, one colour, cut into a template image so it matches whatever the menu bar is
  doing. The menu opens the app, opens the Housekeeper on its own, or starts a scan.
- **Ask about this one.** The button sits directly under the verdict on any finding, which is where
  the question "but why?" actually arrives.
- **The app wears the octopus's colour.** The icon is the octopus itself — the tile, not a picture
  sitting inside one — and the app now wears the same red: the lit red of its face for anything that
  wants attention, the shaded red it rolls off into for the hairlines, and the deep maroon underneath
  both for the window and every panel in it. The three verdicts moved off the system's own orange and
  red so that a warning can never be mistaken for the brand. *Mac OS 9 / Platinum* is unchanged, being
  an authentic alternate appearance rather than a theme to be tinted.

The housekeeper needs macOS 13 or later, as the app does. Its runtime is a single static binary
inside the bundle, and on first use it downloads its model once and keeps it in Application Support.

The distributed build is ad-hoc signed for local use on macOS 13 or later. It is not notarized, so
macOS may warn you the first time you open it.

# Housekeeping 0.8.0

Every row now says what the thing is. A window that lists `dav1d`, `cjson` and `Google Chrome` and
stops there is a name and a version number, which is no help to anyone deciding whether to update
it. Alongside that, the four jobs are visible the moment the window opens instead of buried in a
menu, and the Update Apps screen was cut back to what it is for.

- **Every line explains what it is.** An application now carries one sentence under its name saying
  what it is and who made it — `A video app from Acme Ltd., installed with Homebrew.` For a Homebrew
  package, whose name is the only thing on screen that means anything, the sentence is Homebrew's
  own description of it: written by someone who knows what the program does, rather than assembled
  from the parts. A package Homebrew has no description for is simply left as its name.
- **The explanation comes off the disk, or it does not come at all.** Nothing is inferred from a
  name. A `.app` is described from what it says about itself — the category it files under, the
  maker in its own copyright line, whether it carries an App Store receipt, a Homebrew cask, a
  GitHub source or an update feed. Where a bundle states none of that, Housekeeping reads the maker
  out of the signing certificate instead, which is the one thing still standing for software
  distributed outside the App Store. A bundle that names nobody stays silent rather than being given
  a maker it never claimed.
- **The four jobs are on screen.** Quarantine, Left Alone, Browse the Disk and Update Apps used to
  be reachable only through the menu, which made the app look like it did one thing. They are now a
  permanent row across the top of every screen, with the keyboard shortcuts unchanged.
- **Update Apps says less and does more.** The header reports what came of the check rather than
  restating the whole inventory; when a filter or a search leaves the list empty, the empty state
  says which one it was and offers a **Show all** button that clears it, instead of leaving a blank
  panel to be puzzled over.

The distributed build is ad-hoc signed for local use on macOS 13 or later. It is not notarized, so
macOS may warn you the first time you open it.

# Housekeeping 0.7.0

A second job beside cleanup: what is installed, where each thing came from, and whether any of it is
out of date. Plus two fixes — the whole-home scan now runs to the end, and findings stop saying "no
rule".

- Adds **Update Apps** (⌘⇧U), a list of everything on the Mac that could be updated, grouped by
  where its updates actually come from rather than by name. Software does not arrive by one route:
  a Homebrew cask is a command and an answer, an App Store app belongs to the store and can only be
  asked, and an app that came as a file has to be fetched and swapped. One "Update All" over all of
  them would be wrong for at least three of the four, so the groups are the screen.
- **Nothing is guessed from an app's name.** Each row's group comes from evidence on disk — a
  Homebrew receipt, a Homebrew list, an App Store receipt, the bundle's own update feed, and the
  signature's developer team. A copy whose signature no longer matches its origin is reported as
  altered and is never touched. Every row can unfold the observations it was decided from, because
  a reader who disagrees with a verdict should be able to see exactly which fact they disagree with.
- **Update All only covers what it can finish.** Rows in the App Store, macOS, and unidentified
  groups carry no tick box at all rather than one the button would then skip, and each says why. An
  app with no `mas` installed offers to open the store's Updates page instead. A Homebrew package
  held by `brew pin` is reported as pinned and left alone, since the pin is the point.
- **Apps that update themselves are read, not replaced blindly.** For a bundle carrying its own
  feed, Housekeeping reads the version from the feed and, when it does install, fetches the same
  enclosure the app's own updater would, under the same checks.
- **Ignore from now on**, per row, for anything you never want offered again — and the way back,
  naming every entry, in Settings. Ignoring installs nothing and deletes nothing.
- Fixes the whole-home scan stopping at a wall-clock budget partway through the disk. It now runs
  until it has finished, so a folder reached by going down is reached again on the way back up
  instead of the walk being abandoned where the timer ran out.
- Fixes the wording on findings Housekeeping has no entry for. Rows said `No Rule`, which tells a
  reader nothing; they now say `Unrecognised`, and the sentences around them say that Housekeeping
  has nothing on file for that folder rather than talking about rules. Saved scans keep the old
  value, so nothing already on disk is rewritten.

The distributed build is ad-hoc signed for local use on macOS 13 or later. It is not notarized, so
macOS may warn you the first time you open it.

# Housekeeping 0.6.0

The name catches up with the app, and the app starts telling an old copy that a newer one exists.

- Renames the application to `Housekeeping.app`. It has called itself Housekeeping on screen since
  0.4.1, while the bundle, the download and the folder it kept its own state in still carried the
  former name.
- Brings the old quarantine forward instead of starting an empty one. Anything quarantined by an
  earlier build sits in a folder named after the former app, in one of two places — hidden inside
  Application Support, or beside the home folder. First launch walks both, transaction by
  transaction, into `~/Housekeeping Quarantine`. Each transaction's manifest is re-pointed at its
  new location before the move counts as done, and the move is undone if that rewrite fails, because
  a manifest still naming the old path leaves its items unrestorable.
- Moves the support folder in one go rather than teaching every path in the application two names: a
  folder renamed is one move, a folder read from two places is two chances to disagree. If a folder
  already exists under the new name the old one is left exactly where it is — doing nothing costs
  someone one folder moved by hand, and guessing costs them a file they cannot find.
- Adds the update notice. Once the window is drawn, and never before, Housekeeping asks GitHub for
  the newest release tag with a nine-second limit. A copy that is behind shows a line in the footer
  reading `Version 0.7.0 is out`, and Settings → About carries the same answer as one row: the
  newer release as a link, `None — this is the newest`, or `Could not check`. The third is
  deliberately not the second. Offline, throttled or rate-limited is not news that you are current,
  and a row that said so would tell someone on an old copy to sit still. Nothing is downloaded and
  nothing is installed; the link opens the releases page.

The distributed build is ad-hoc signed for local use on macOS 13 or later. It is not notarized.

# Housekeeping 0.5.0

Two things this release is about. One is that Housekeeping was blind to a whole shelf of leftovers, and
the other is that it was wrong about a class of folder it did report.

- Scans sandbox containers for the first time. A sandbox container is the private storage area
  macOS gives an application — its documents, its settings, and anything it downloaded — and
  deleting the application does not delete the container. That is where a removed application most
  often leaves the most behind, and Housekeeping had never looked inside it. A Mac carries well over a
  thousand of them, though, and almost every one is a few kilobytes of widget or extension state
  belonging to an application that is still installed. Those are measured and then left off the
  list, and the note above the results says how many there were, what they came to together, and
  that they were left out rather than missed.
- Fixes a mislabelling that mattered. The sweep that looks for folders no rule describes was
  calling Apple's own folders, and folders belonging to applications that are installed, residue
  from something you had removed — Telegram Desktop's data folder among them, because its name
  does not look like a bundle identifier. Vendor and system namespaces are now declared in one
  place and used by both audits, and a folder whose name marks it as belonging to macOS or to a
  large vendor is described as that, instead of as something you deleted.
- Adds the applications that never install as an application bundle, so had nothing for Housekeeping to
  find them by: MLX, Whisper.cpp, MacWhisper, GPT4All, Jan, Draw Things, and ComfyUI. Between them
  these hold the multi-gigabyte model files that prompted this whole application. Claude also picks
  up the second data folder it keeps on this Mac.
- Finds the residue Microsoft Office leaves behind when an add-in is taken off the disk without
  Office being told — the state that left Word, Excel, and PowerPoint complaining on every launch
  after Acrobat was uninstalled. Two things are looked for: a `~$` companion file sitting in a
  startup folder while its application is closed, and an add-in path an application still holds in
  its own settings while the file it names is gone.
- Says what each application will do on its next launch, because the two halves of that problem
  are not the same. An entry switched on makes the application go looking for a file that is not
  there and report it missing; an entry switched off is dormant and needs nothing done to it; and
  when the switch cannot be found in the settings file, Housekeeping says so rather than guessing,
  because a switched-off entry and an entry with no visible switch look identical from outside.
- Says plainly when removing the settings file is not the whole fix. It does clear the entry, and
  it takes every other setting for that application with it. Clearing one entry is a step inside
  the application's own add-in list, which Housekeeping cannot take for you.
- Reports its own blind spots. If a startup folder or a settings file cannot be read, the results
  say which one and what is therefore missing. An empty list and a folder nobody could open look
  the same on screen, and only one of them means the Mac is clean.
- Never matches an add-in to its companion file by name. Word's naming is not consistent enough to
  build a rule on, and one built on it would report files that are perfectly fine.

The distributed build is ad-hoc signed for local use on macOS 13 or later. It is not notarized.

# Housekeeping 0.4.1

Found by opening the shipped 0.4.0 build and reading it, rather than by running the tests — every
item below is a thing the tests could not have caught, because each one is about how the app
reads rather than what it computes.

- Fixes two panels that drew a large blank box around a short list. A `ScrollView` claims all the
  height it is offered, so a one-item quarantine review and a one-line hidden-detail note each left
  an empty block under their content. Both now grow to their content and stop at a cap.
- Fixes the count in the quarantine review, which read “1 path(s)”.
- Writes the app's name as **Housekeeping** everywhere in its own prose, matching the title bar and the
  Info.plist display name. Earlier builds called themselves Housekeeping in about two dozen sentences
  while the window above them said Housekeeping. The `~/Housekeeping Quarantine` folder and the
  `Library/Application Support/Housekeeping` directory deliberately keep their existing names — renaming
  either would orphan everything already quarantined and the records that sit beside it.
- Fixes the printed version number, which was written out by hand in the results footer, in
  Settings, and in `Info.plist` as three separate strings. The two the app draws now read
  `CFBundleShortVersionString`, so they cannot disagree with the bundle again.

The distributed build is ad-hoc signed for local use on macOS 13 or later. It is not notarized.

# Housekeeping 0.4.0

This release is about being able to tell Housekeeping what to leave alone, and about it refusing the things it should refuse without being told.

- Adds the left-alone list. Press **Leave It Alone** on any finding and that path stops being offered, on this scan and every later one, until it is taken off again. The list is a plain JSON file at `~/Library/Application Support/Housekeeping/Protection.json`, readable in any text editor. Protecting a folder protects everything inside it. The list can only ever make Housekeeping more careful: nothing on it can make an unproven path eligible.
- Adds a working-copy guard, taken from [Mole](https://github.com/tw93/mole)'s purge step. Before any folder is offered, Housekeeping looks three levels inside it for a Git repository — including the `.git` file a worktree uses — a deployment key named or extended like one, or a credential file. A match refuses the folder whatever its name suggests, and the refusal names the file and where inside the folder it was found. The answer is memoised per path and re-read when a scan begins.
- Adds help text to every control that needed it, and gives the primary **Scan My Mac** button an explanation for the first time. Because `ThemeButton` routes help to the accessibility hint as well, these were VoiceOver gaps too.
- Ships a universal binary for Apple silicon and Intel, with separate downloads for each architecture alongside it.
- Documents four rule files that had been shipping undocumented (`chrome.json`, `codex.json`, `gapcode.json`, `gemini.json`), and corrects the architecture listing, which named a source file that never existed.
- Fixes `script/package_release.sh`, which had gone stale: it did not list `ProtectionList.swift` and so could no longer build the app at all, and it was arm64-only.

The distributed build is ad-hoc signed for local use on macOS 13 or later. It is not notarized.

# Housekeeping 0.3.0

This release adds a phantom application audit for residue left behind after an application is removed.

- Checks user Application Support, Preferences, HTTP storage, Saved Application State, Group Containers, Caches, Logs, and LaunchAgents.
- Compares candidate namespaces with installed application bundles and bundle identifiers.
- Excludes Apple-owned, Housekeeping, and known shared/system namespaces.
- Labels likely remnants with their exact path, measured size, reason, and review warning.
- Keeps persistent data, preferences, web storage, and launch agents review-only.
- Keeps low-risk orphan caches and logs compatible with the existing reversible quarantine workflow.
- Repairs the Xcode project’s invalid configuration-list references.

The distributed build is ad-hoc signed for local Apple-silicon use on macOS 13 or later. It is not notarized.
