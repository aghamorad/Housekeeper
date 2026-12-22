## 2026-12-22 — Menu Bar Popover Overlap Fix + App Updates Icons, Smart Origin Detection & Pirate Flag Badges

- **Menu bar popover (`MenuBarPanel.swift`, `MenuBarPreferences.swift`, `UI/SettingsView.swift`):**
  - Removed the outer `LiquidGlassGroup` (`GlassEffectContainer`) wrapping the scrollable section so macOS 26/27 `.glassEffect()` cards no longer bleed onto the pinned header or bottom Quick Actions / footer dock.
  - Added strict `.clipped()` + `.clipShape(RoundedRectangle(cornerRadius: 24))` on both the outer `ScrollView` and the `TOP MEMORY` / `TOP CPU` list, pinned header/footer with `.zIndex(2)`, and wired `DoorButton` and the footer capsule to `menuBarPrefs.cardOpacity`.
  - Raised default Glass Opacity `0.42 → 0.80` and slider minimum `0.25 → 0.50`; raised `consumerListHeight` (`compact: 116`, `standard: 174`, `large: 232`) so the 3rd row in `TOP MEMORY` is never sliced in half.
- **App & Package Updates (`UpdateModels.swift`, `AppProvenance.swift`, `InstalledAppInventory.swift`, `AppUpdateEngine.swift`, `UpdateBridge.swift`, `UpdateView.swift`):**
  - Added cached real macOS app icons (`UpdateIconCache` using `NSWorkspace.shared.icon(forFile:)`) for every `.app` bundle, with distinct Homebrew icons for CLI formulae/casks.
  - Added `UpdateCategory` + stored `provenance` on `UpdateRow` separating **Homebrew**, **Apps**, **App Store Apps**, **Unknown Origins**, **Likely Pirated**, and **Native Mac Apps** with live-count filter pills (`minimum: 164`, zero truncation), single sort menu chevron (`.menuIndicator(.hidden)` + `.fixedSize()`), `LazyVStack`, honest status icons (no green checkmarks on altered/unknown/refused rows), and **🏴‍☠️** badges for **Likely Pirated**.
  - Added `OriginDetector` (`ElectronUpdateSource` YAML parser for `Contents/Resources/app-update.yml`, explicit copyright domain extraction skipping `example.com`/emails, first-party Morad bundle prefix check, and `knownVendorWebsites` e.g. `com.shecan.client → shecan.ir`), plus expanded verified `knownGitHubRepos` (`Housekeeper`, `MediaDock 9`, `RouteSweep`, `MoBox`, `Qalam`, `Virastar`, `ZLT X28`, `RaveBSD`, `Hermes`, `Hiddify`, `MacDub`, `PS5Upload`, `Furious`). Electron `app-update.yml` never falsely flags ad-hoc builds as altered.
  - Fixed update actions: `canSelfUpdate` enables `mas upgrade` when `mas` is installed; fallback **Open Download** when a GitHub/Sparkle release has no `.dmg`/`.zip`; `--greedy` on `brew upgrade --cask`; `upgradeViaStore` reports app name instead of numeric ID; lowercase `tell application "System Events"` + single-quote strip in `askpass.sh`.
- **Regression guards & verification (`SafetyTests.swift`, `script/test_safety.sh`, `script/check_harness.py`):**
  - `script/typecheck.sh`: PASS (`-warnings-as-errors`)
  - `python3 script/check_harness.py`: `35 passed, 0 failed`
  - `bash script/test_safety.sh`: `534 assertions` passed (11 `UpdateCategory`/`canSelfUpdate` + 8 `OriginDetector` assertions)
  - `python3 script/test_background_mcp.py`: `92 assertions` passed
  - `python3 script/audit_ui_controls.py`: `0` literal empty actions across `160` Swift files
  - `scan_ui_slop.py`: `0 BAN, 0 WARN` across `MenuBar`, `Update`, and `SettingsView.swift`
  - Built & installed universal `dist/v0.38.28-polish/Housekeeper.app` (`52` universal Mach-O files, `x86_64` + `arm64`, SHA-256 `058b8994b22be20f1286561596b593d3b625bdcaf644071cdc31410f9b870700`), `codesign --verify --deep --strict` PASS, old app moved to `~/.Trash`, relaunched in `--background`.

## 2026-12-21 — Added Bookkeeping Studio (Safari + Chrome Bookmark Merger & Organizer)

- **Added `Housekeeping/Sources/Bookkeeping/`:**
  - `BookkeepingModels.swift`: Sources, items, 2-level shelves, brain kinds (`Rules Only`, `Apple Foundation`, `Ollama`, `oMLX`, `Custom API`), modes (`Step by Step`, `Organize All at Once`), undo snapshots, export results.
  - `BookkeepingParser.swift`: Auto-discovers Safari `~/Library/Safari/Bookmarks.plist` (with Full Disk Access check) and Chrome profiles via `Local State` (`AccountBookmarks` + legacy `Bookmarks`), plus Netscape `.html`, Safari Export `.zip`, and UTF-8/BOM `.csv` imports.
  - `BookkeepingEngine.swift`: Normalizes URLs (scheme-agnostic, strips `www.`, trailing slashes, and tracking params), harmonizes/cleans titles (preserving Persian), strips emojis, enforces **2-level bookkeeping shelves** with zero single-item subfolders, and exports Netscape `.html`, UTF-8-BOM `.csv`, and `Merge Report.md`. Never overwrites cloud-synced browser files directly.
  - `BookkeepingAIOrganizer.swift`: Guards Apple `FoundationModels` with `#if canImport(FoundationModels)` + `@available(macOS 26.0, *)` for macOS 13+ compilation, supports local Ollama/oMLX and optional custom OpenAI-compatible endpoints, and sends only `domain`, `title`, and `originalFolders`.
  - `BookkeepingModel.swift`: State coordinator, step-by-step shelf review, inline rename/move, undo stack, and export.
- **Added `Housekeeping/Sources/UI/BookkeepingView.swift`** and wired `.bookkeeping` into `AppState.swift`, `ContentView.swift` (`More Tools` right under `Bookbind Studio`), `script/typecheck.sh`, and `Housekeeping.xcodeproj/project.pbxproj` (`F10000C1..C6` / `F20000C1..C6`).
- **Updated `AGENTS.md`** with Bookkeeping non-negotiable invariants and recommended skills (`harness-engineering`, `anti-slop-design`, `grandparent-ergonomics`, `macos-app-craft`, `final-quality-gate`).
- **Desktop merge completed:** `/Users/morad/Desktop/Bookmarks/Organized/` (`2,366` raw -> `786` unique, `1,580` duplicates removed, 2-level zero-emoji shelves, originals untouched).
- **Added QA hardening, optimization, and regression/stress coverage:**
  - `BookkeepingParser.swift`: Added `BookkeepingParserError` with plain-English errors for corrupt plist, malformed Chrome JSON, invalid/password-protected ZIP, missing `Bookmarks.html` in ZIP, missing CSV URL column, and unreadable files; added `isoLatin1` fallback for non-UTF-8 text files.
  - `BookkeepingAIOrganizer.swift`: Added `Task.isCancelled` exit guard inside `organizeBatch`.
  - `BookkeepingModel.swift`: Cached `shelves`, `parentFolders`, and `filteredItems` so SwiftUI redraws avoid repeated sorting/filtering; added atomic auto-draft persistence (`~/Library/Application Support/Housekeeper/bookkeeping-draft.json`) + `discardDraft()`.
  - `script/package_release.sh` & `script/test_safety.sh`: Registered `Housekeeping/Sources/Bookkeeping/*.swift`.
  - `HousekeepingTests/SafetyTests.swift`: Added `bookkeepingTests(testRoot:)` (21 new assertions covering URL normalization, deduplication, Persian title preservation, emoji stripping, 1-item subfolder folding, corrupt plist/JSON/CSV/ZIP/truncated HTML hardening, HTML + byte-level UTF-8-BOM CSV round-trip parity, AI suggestion validation, and a 5,000-bookmark stress test).
- **Updated `harness-engineering` skill** (`/Users/morad/Skills/harness-engineering/SKILL.md`) with the Five-Pillar Software QA Pass (Stress testing, Debugging, Optimization, Hardening, Regression testing) and ran `sync_skills.py --local-only` (`LIBRARY LINT: PASS`, 14/14 harness stores).
- **Verified:**
  - `bash script/typecheck.sh`: PASS (`-warnings-as-errors`)
  - `python3 script/check_harness.py`: `33 passed, 0 failed` (160 Swift sources registered once)
  - `bash script/test_safety.sh`: `515 assertions` passed
  - `python3 script/audit_ui_controls.py`: `0` literal empty actions across `160` Swift files
  - `python3 /Users/Morad/Skills/anti-slop-design/scripts/scan_ui_slop.py Housekeeping/Sources/UI/BookkeepingView.swift`: `0 BAN, 0 WARN, 0 INFO`
  - `bash script/package_release.sh dist/v0.38.28-bookkeeping`: PASS (`52` universal Mach-O files, `x86_64` + `arm64`, no external absolute dependencies; SHA-256 `2fd700b943704a709679b5448ff9b24fbfae2f9e9bcfb366f05421fc2c4c6890`)
- **Installed & verified on both Macs (2026-12-21):**
  - **M5 Pro:** `0.38.28 (104)` with Bookkeeping, `codesign --verify --deep --strict` PASS, SHA-256 `0814d94cb6e1ea50d41da25e19687629813e232b0348c6be8f7bd649a5ed50c5`, old bundle moved to `~/.Trash`, relaunched in background.
  - **M1 (`sonmac`, `192.168.0.122`):** upgraded from `0.38.17 (93)` to `0.38.28 (104)` via SSH `tar` stream, `codesign --verify --deep --strict` PASS, identical SHA-256 `0814d94cb6e1ea50d41da25e19687629813e232b0348c6be8f7bd649a5ed50c5`, old bundle moved to M1 `~/.Trash`, relaunched in background.
- **Next step:** Visually open **More Tools → Bookkeeping** on either Mac to test the new screen.

## 2026-12-20 — Housekeeper 0.38.27 (103) & Standalone MediaDock 9 v0.4.1 (10): Zero `pipx` Requirement (`gamdl` via Homebrew, `spotdl` via `uv` or Private App Venv)

- **Removed `pipx` as a required dependency (`MediaDock/MediaDockModels.swift`, `MediaDock/CommandRuntime.swift`, `MediaDock/AppModel.swift`, `MediaDock/MainViews.swift`, `Core/HardwareProfile.swift`):**
  - Dropped `.pipx` from `DependencyID` (Setup is now 6 clean rows: `Homebrew`, `FFmpeg`, `Deno`, `yt-dlp`, `Gamdl`, `SpotDL`).
  - `Gamdl` now installs directly via Homebrew (`brew install gamdl`).
  - `SpotDL` installs via `uv tool install spotdl` (when `uv` is installed) or into MediaDock's own private virtual environment (`~/Library/Application Support/MediaDock9/venv/spotdl`, managed as `App Venv`, updated with `pip install --upgrade spotdl`) — zero `pipx` required.
  - Existing `uv` and legacy `pipx` installs of `spotdl` / `gamdl` remain detected as `MANAGED` (`BrowserCookieProbe.parseUVManagedTools` + `parsePipxManagedPackages`) and update cleanly in **Update All**.
- **Propagated to standalone `MediaDock9` (`v0.4.1`, build `10`, `2df6869`)** with matching regression tests in `SafetyTests.swift`, `SelfCheck.swift`, and `check_harness.py`.

## 2026-12-20 — Housekeeper 0.38.26 (102) & Standalone MediaDock 9 v0.4.0 (9): Media Studio End-to-End Setup, Chrome Profile Picker & Actionable Error Recovery

- **Root causes fixed (`MediaDock/MediaDockDiagnostics.swift`, `MediaDock/CommandRuntime.swift`, `MediaDock/AppModel.swift`, `MediaDock/MainViews.swift`, `MediaDock/RootView.swift`, `MediaDock/SelfCheck.swift`, `Core/HardwareProfile.swift`):**
  1. **Stale tool detection & false `"yt-dlp is not installed"`:** Added live `RuntimeEnvironment.locate` fallback inside `AppModel.makeDownloadCommand` / `resolvedExecutablePath`, sped up `DependencyScanner.scan()` with concurrent `withTaskGroup` probes + a single `brew list --formula -1` call, and wired `NSApplication.didBecomeActiveNotification` + `onBatchFinished` so tools and browser access re-scan automatically after setup or returning from Terminal / System Settings.
  2. **`pipx list --short` regex bug:** Replaced `(?m)^package\s+\(package)\b` (which never matched `pipx list --short` output like `spotdl 4.6.0` / `gamdl 5.0`) with `BrowserCookieProbe.parsePipxManagedPackages(_:)`, so `SpotDL` and `Gamdl` now show as `PIPX` / `MANAGED` and update cleanly in **Update All**.
  3. **Incomplete one-click setup:** Added in-app `requestInstallMissing(for:)` batching (installing `pipx` + `pipx`-managed packages in one reviewed batch using `<brewDir>/pipx`) and made `HardwareProfile.mediaDockQuickSetupCommand` idempotent (installs Homebrew if missing, installs `yt-dlp deno pipx ffmpeg`, and skips already-installed `spotdl`/`gamdl`).
  4. **Chrome profile picker & macOS App Data Protection (`EPERM`) detection:** Added read-only `BrowserCookieProbe` probing from the launched app's actual process environment (never reading, copying, logging, or exporting cookies). Reads ONLY `Local State` `profile.info_cache[dir].name`, passes `--cookies-from-browser chrome:<profile>` visibly, never silently switches profiles, and separates macOS `com.apple.macl` / Full Disk Access blocks (`EPERM` — which previously caused `yt-dlp`'s `os.walk` to report the misleading `"could not find chrome cookies database"`) from missing browsers or missing profiles.
  5. **Actionable Recovery Banner (`RecoveryBanner` in `RootView.swift`):** Added `MediaDockErrorClassifier` + per-run `CommandRunner.lastRunLines` separating Missing Tool, macOS Permission, Browser Profile, Keychain/Lock, Cookies Expired, YouTube Sign-In, Network Error, Apple Music Cookies, and Service Declined with 1-click next actions directly above the Activity Console.
- **Propagated downstream to standalone `MediaDock9` (`v0.4.0`, build `9`):** Synced all fixes, added `MacHardwareProfile`, `AGENTS.md`, `scripts/check_harness.py`, `docs/failures/001-...md`, `"Made by Morad"` + `"More Apps by Morad"`, and installed `/Applications/MediaDock 9.app`.
- **Verified:**
  - Housekeeper: `check_harness.py` `32/32`, `typecheck.sh` PASS (`-warnings-as-errors`), `test_safety.sh` `490` assertions, `test_background_mcp.py` `92` assertions, `audit_ui_controls.py` `0` inert across `151` files, `scan_ui_slop.py` `0 BAN / 0 WARN`; universal `dist/v0.38.26/Housekeeper.app` built & installed to `/Applications/Housekeeper.app`.
  - MediaDock 9 standalone: `scripts/check_harness.py` `8/8`, `zsh scripts/build_app.sh` PASS, `--self-test` PASS, `scan_ui_slop.py` `0 BAN / 0 WARN`; installed to `/Applications/MediaDock 9.app`.
  - Live in-app tests (launched GUI apps): Setup detected all 7 tools as `MANAGED` (`SpotDL` & `Gamdl` as `PIPX`); public CC video (`https://download.blender.org/peach/trailer/trailer_iphone.m4v`) downloaded cleanly inside Housekeeper `0.38.26` to `/Users/morad/Downloads/YouTube/trailer_iphone.m4v` (`3.89 MB`, `33.02s`, verified by `ffprobe`: `h264 480x270` + `aac 44100 Hz stereo`); Cannes link (`https://www.youtube.com/watch?v=Lbg4mm7__lA`) caught pre-flight `MACOS PERMISSION` when Chrome cookies were ON without FDA (ad-hoc build) and caught `YOUTUBE SIGN-IN` when unsigned; verified with `--cookies-from-browser chrome:Default` (when Chrome is readable) that both `jNQXAC9IVRw` (`av1 320x240` + `opus 48000 Hz stereo`, `19.01s`) and `Lbg4mm7__lA` (`137+251`) pass YouTube's Deno JS challenge, while unsigned or `chrome:Profile 4` is still rejected by YouTube's bot gate.
- **Failure memory:** `docs/failures/016-mediadock-setup-detection-chrome-profiles-and-recovery.md`.

## 2026-12-20 — Housekeeper 0.38.25 (101): Gatekeeper Approve & Open Fix, Dausos, Color-Coded Route Sweep & 10-Minute Lazy Mode

- **Gatekeeper watcher & approval fix (`AppRepair/BlockedAppWatcher.swift`, `AppRepair/AppRepairEngine.swift`, `MenuBar/StatusItemController.swift`, `MenuBar/MenuBarPanel.swift`, `UI/AppRepairView.swift`):**
  - Observes both `didActivateApplicationNotification` and `didLaunchApplicationNotification` for `com.apple.coreservices.uiagent`, retries log detection (`250ms` + `1.1s`), refreshes on panel open (`refreshPendingIfNeeded()`), and limits fallback scanning to apps touched in the last 180s (including `~/Desktop`) so it never picks unrelated old apps.
  - `extractAppPath(fromGatekeeperLog:fileExists:)` now decodes `file://` URLs with `%20` and quoted paths with spaces (regression-tested in `HousekeepingTests/SafetyTests.swift`).
  - `AppRepairEngine` uses `xattr -dr com.apple.quarantine` and verifies both the `.app` root and direct `Contents/MacOS/` executables (`hasQuarantineRecursive`). Never touches code signatures or disables Gatekeeper.
  - `StatusItemController` keeps a `1.8s` grace period on auto-popups and uses `orderFrontRegardless()` when inactive.
  - Wired dead `BlockedAppWatcher.openPrivacySettings()` to a 1-click **Privacy & Security** button (plus **Finder** / **Open App**) in both `MenuBarPanel` and `AppRepairView`.
  - Failure memory: `docs/failures/015-blocked-app-watcher-and-open-anyway.md`.
- **Route Sweep UX & semantic color coding (`UI/RoutesView.swift`):**
  - Color-coded provider cards (`Safe · Direct` emerald for Surfshark vs `Live Tunnel` amber for Windscribe/ExpressVPN).
  - Simplified Simple-mode country presets from 4 buttons to 3 color-coded pills (`Nearby`, `Europe & US`, `Clear`).
  - Simplified Advanced selection controls from a tall wrapped 4-button grid to one clean color-coded pill row (`All`, `1 / Country`, `Picked`, `Clear`).
  - Color-coded sticky run button (emerald for Safe Direct Check, amber for Live Tunnel, crimson for Stop Sweep) with matching mode tag.
- **Verified:** `script/check_harness.py` `30/30`, `script/typecheck.sh` PASS (`-warnings-as-errors`), `script/test_background_mcp.py` `92` assertions, `script/audit_ui_controls.py` `0` inert, `scan_ui_slop.py` `0 BAN / 0 WARN`.

## 2026-12-19 — Housekeeper 0.38.23 (99): One Sidebar Disclosure — Right Chevron, Whole Row Clickable

- **Fix:** replaced the native `DisclosureGroup` behind **Network and system** with the same `sidebarDisclosure` already used by **More Tools**: trailing chevron (rotates 90° when open), full-row `contentShape(Rectangle())` Button, `guidedHome` 44/32pt height, hover-free but consistent look, and `accessibilityValue("Expanded"/"Collapsed")`. The label, the blank space and the chevron all toggle it. Saved preference keys unchanged (`housekeeper.networkExpanded`, `housekeeper.sidebarMoreTools`).
- **Regression guard:** `script/check_harness.py` asserts both groups call `sidebarDisclosure`, no `DisclosureGroup("Network and system"` remains, and the helper has the whole-row content shape; `docs/failures/014-sidebar-disclosure-chevron-and-hit-area.md`.
- **Verified:** harness/typecheck/safety pass; installed 0.38.23; screenshot shows both chevrons on the right; clicking the label area toggles Network and system, then quits/relaunches remembering the saved state.

## 2026-12-19 — Housekeeper 0.38.22 (98): Sidebar Disclosures Remember Saved State

- **Fix:** 0.38.21's `housekeeper.networkExpanded.v2` / `housekeeper.sidebarMoreTools.v2` keys reset the saved `housekeeper.networkExpanded = true` / `housekeeper.sidebarMoreTools = true` values, so Morad's Network and system dropdown came back collapsed. `ContentView.JobBar` reads the original `housekeeper.networkExpanded` and `housekeeper.sidebarMoreTools` keys again; defaults remain collapsed for first-time launches.
- **Regression guard:** `docs/failures/013-sidebar-disclosure-preference-reset.md`; `script/check_harness.py` asserts the original keys are present and no `.v2` sidebar keys remain.
- **Verified:** typecheck, safety tests, harness checks, installed 0.38.22 shows Network and system expanded from the saved preference and toggles closed/open.

## 2026-12-19 — Housekeeper 0.38.21 (97): Calmer Layout & Working Text Zoom

- **Text zoom actually works now (`Core/TextZoom.swift`):** `housekeeping.textZoomStep` → 86%–155% scale, injected via `\.textZoomScale`. Every explicit `.font(.system(size:))` / `.font(.custom("Avenir Next", ...))` across 35 files (~800 call sites) became `zoomSystemFont` / `zoomCustomFont`, and `UIStyle.resolve(theme, textScale:)` scales theme fonts. `AppDelegate.installKeyboardShortcuts()` installs a local `NSEvent` monitor for ⌘= / ⌘+ / keypad +, ⌘- / keypad -, ⌥⌘0 reset (⌘0 stays Dashboard) and ⌥⌘S sidebar toggle — independent of the menu bar, so it works in menu-bar-only mode.
- **Hideable sidebar:** `ScreenChrome` gained `housekeeper.sidebarHidden`; a new top-bar `sidebar.left` button and View → Show/Hide Sidebar (⌥⌘S) collapse the 236pt navigation column so the workspace fills the window.
- **Less clutter by default:** `Network and system` and `More Tools` are always disclosures and default collapsed (v2 preference keys), and opening a workspace no longer auto-expands them. Dashboard `All Utilities` defaults collapsed (v2 key); the duplicate big `Housekeeper` title in the overview header was replaced by one quiet line.
- **Verified:** typecheck PASS (`-warnings-as-errors`), `457` safety assertions, `30/30` harness checks, 0 anti-slop BAN/WARN, universal `dist/v0.38.21/Housekeeper.app` built/installed (0.38.21), screenshot at 0.38.21 shows collapsed sidebar groups, collapsed All Utilities, no duplicate title, and smaller text at the saved step `-2`; menu-bar-only launch still reports `type=UIElement` and Dock Recents has only shecan/Windscribe. A macOS removable-volume permission prompt appeared during the storage-card scan and was left for Morad to answer; the app was relaunched in `--background` menu-bar mode afterwards.
- **Regression guards:** `docs/failures/012-text-zoom-fixed-fonts.md`, `TextZoom` unit assertions, harness checks.

## 2026-12-19 — Housekeeper 0.38.20 (96): Truly Menu-Bar-Only (No Dock, Dock Recents, or Command-Tab)

- **`Info.plist` now sets `LSUIElement = true`:** Housekeeper is born as a background app. On launch, `DockVisibility.applySavedPreference()` switches to `.regular` only when **Show in Dock** is on; otherwise it stays `.accessory` with no Dock bounce, no Command-Tab entry, and no foreground launch from System Settings. The policy is re-asserted on the next runloop and after 0.5s so SwiftUI scene creation cannot leave it regular.
- **Dock Recents cleanup (`UI/SettingsView.swift`, `AppDelegate.swift`, new `Core/DockRecentsPolicy.swift`):** when Show in Dock is off (on launch or toggle), `DockRecentApps.removeHousekeeper()` filters `com.apple.dock` `recent-apps` via the pure `DockRecentsPolicy.filteredRecentApps` (matching bundle id and resolved app path) and terminates the Dock only when an entry was removed, so the Dock reloads cleanly. Toggling off cleans immediately.
- **Settings copy** now says hidden from the Dock, Dock Recents, and Command-Tab.
- **Verified live:** after install (0.38.20) with `housekeeping.showInDock = 0`, `lsappinfo` reports `type="UIElement"`; Dock `recent-apps` contains only shecan + Windscribe; Dock screenshot shows no Housekeeper in Recents; toggling Show in Dock on switches to `Foreground`, off switches back to `UIElement`; Apple menu Recent Items shows only System Settings.
- **Regression guards:** `DockRecentsPolicy` unit assertions (`451` safety assertions), `docs/failures/011-housekeeper-dock-recents-leak.md`, `script/check_harness.py` `27/27`; typecheck PASS; built/installed `/Applications/Housekeeper.app` 0.38.20.

## 2026-12-18 — Housekeeper 0.38.19 (95): Route Sweep Responsive Layout & Real Datacenter Picking

**What changed:**
- **Advanced opens on individual datacenters** (`RoutesModel.enterAdvancedMode` + pure `RouteSelectionPolicy` in `RouteModels.swift`): keeps exactly one representative per previously picked city (no silent expansion, no lost picks) and auto-expands the countries holding those picks. Manual City/Every datacenter toggles translate the selection (city→all members, datacenter→cities).
- **Fixed collapsed advanced list** (`UI/RoutesView.swift`): the server list is no longer a nested `ScrollView` inside a fixed-height column; the entire advanced settings column scrolls, so short windows/enlarged text never crush the list to 0pt. Provider selection moved into the renamed **Client & Options** tab; the plain guide lives there too.
- **Responsive Route Sweep:** `GeometryReader` switches below 860pt content width to a Setup/Results single pane with the run bar always visible; the header drops its duplicate title and collapses Refresh / Update List / Clear to 44pt icon-only glass capsules (`ThemeButton.iconOnly`) with help/accessibility labels; selection actions wrap in an adaptive grid with clearer labels ("Select all shown", "First per country", "Only picked", "Clear picks"); compact run bar hides the long log sentence and uses a Log folder icon.
- **Larger, clearer list rows:** 36pt minimum height, real node tooltips, hover highlight, 12.5pt city labels, bigger checkbox glyphs.
- **Regression guards:** `HousekeepingTests/SafetyTests.swift` RouteSelectionPolicy assertions (`449` safety assertions), `docs/failures/010-route-sweep-advanced-collapse.md`, `script/check_harness.py` new Route Sweep checks (`24/24`), design rule recorded in `docs/DESIGN.md`.
- **Verified:** `script/typecheck.sh` PASS (`-warnings-as-errors`), `script/check_harness.py` `24 passed, 0 failed`, `script/test_safety.sh` `449` assertions, `scan_ui_slop.py` `0 BAN / 0 WARN`, universal `dist/v0.38.19/Housekeeper.app` built, signed, installed to `/Applications/Housekeeper.app` (0.38.19), live screenshots inspected at 1100×645 (two-column with 9 visible countries) and 940×620 (compact Setup pane with visible datacenter rows, label-safe icon buttons, log-folder icon); selecting Australia ticked all 5 servers and counted 5 routes.

## 2026-12-17 — Housekeeper 0.38.18 (94): Official Packaged Release for Unified Traffic-Light Inset Fix

**What changed:**
- Bumped `Housekeeping/Info.plist` to `0.38.18` (`94`), updated `CHANGELOG.md`, and packaged + tagged `v0.38.18` cleanly on `main` (following `c191e94` so the GitHub Release tag, `HousekeepingSourceCommit`, and installed `/Applications/Housekeeper.app` match 1:1).

## 2026-12-17 — Housekeeper 0.38.17 (93) Follow-up: Unified Traffic-Light Inset Inside Liquid Glass Sidebar

**Root cause & fix:**
- Without an `NSToolbar`, `.windowStyle(.hiddenTitleBar)` left AppKit in compact `32pt` titlebar geometry with the close/minimize/zoom buttons anchored at `(10, 7)` from the window edge — putting `AXCloseButton` at `(4, 1)` inside the `6pt`-inset `28pt` continuous-corner sidebar sheet so it poked outside the rounded corner.
- Attached an invisible empty `NSToolbar` (`window.toolbarStyle = .unified`) in Liquid Glass mode (`AppDelegate.configureMainWindow`, delegated from `ContentView.WindowFullScreenConfigurator`, omitted in Classic 9 and Full Screen), hid `Decoration` & `ToolbarView` layers in `clearTitlebarChrome`, replaced `.toolbar` View menu items via `CommandGroup(replacing: .toolbar)` in `HousekeepingApp.swift` (keeping `Enter Full Screen`), and adjusted `JobBar.modernSidebar` top padding to `42pt`.
- Recorded failure memory in `docs/failures/009-traffic-light-peeking-outside-rounded-sidebar.md`, enforced in `script/check_harness.py` (`19/19`), updated `macos-app-craft/references/hovering-liquid-glass-blueprint.md`, built `dist/v0.38.17/Housekeeper.app`, and installed to `/Applications/Housekeeper.app`.
- **Verified live:** `AXCloseButton` moved to `(20, 19)` relative to window (`(14, 13)` inside sidebar), `AXFullScreenButton` `enabled = true`, `0.0%` idle CPU, and `screencapture` visual inspection confirmed crisp concentric inset with zero grey titlebar chrome.

## 2026-12-17 — Housekeeper 0.38.17 (93): Privacy-Clean Troubleshooting Playbooks & Live Read-Only Chat Probes

**What changed:**
1. **Privacy-Clean Troubleshooting Playbooks (`Resources/TroubleshootingPlaybooks.json`, `Housekeeper/HousekeeperPlaybooks.swift`, `Housekeeper/HousekeeperConversation.swift`):**
   - Added 9 generic macOS troubleshooting playbooks (Universal Control & Thunderbolt vs. AWDL, CoreAudio crackle, Sleep Blockers & Thermal/Fans, RAM & AI Unified Memory, TCC/Full Disk Access, Gatekeeper/Quarantine & App Leftovers, Wi-Fi Bands/AWDL/VPN/DNS, Media Playability & Homebrew PATH, and Local AI Weights & Caches).
   - Wired selective retrieval into `HousekeeperConversation.reference(for:)` so matched recipes inject cleanly within `contextLimit = 8_000` (while keeping general chat free of Mac context) and power instant offline replies even with no local model downloaded.
2. **Live Read-Only Chat Probes & Confirmed Fix Buttons (`Housekeeper/HousekeeperDiagnostics.swift`, `Housekeeper/Housekeeper.swift`, `Housekeeper/HousekeeperView.swift`, `MenuBar/SystemVitals.swift`):**
   - Added deterministic read-only diagnostic probes (`Universal Control`, `Sleep & Thermal`, `Memory & AI`, `Audio & CoreAudio`, `Full Disk Access`), reusing `MemoryBreakdown.readLive()` and sharing `parseSleepAssertions` with `SystemVitals`.
   - Added explicit user-confirmed action buttons beneath diagnostic turns (with confirmation alerts for state-changing actions like **Restart Universal Control**) and added 4 quick checks under the **Run a check** menu.
3. **Regression Guards & Packaging (`SafetyTests.swift`, `script/check_harness.py`, `script/test_safety.sh`, `script/package_release.sh`, `docs/failures/008-housekeeper-playbooks-and-probes.md`):**
   - Enforced zero personal strings/IPs/emails in `TroubleshootingPlaybooks.json` and added parser + retrieval unit tests.

## 2026-12-17 — Housekeeper 0.38.16 (92): SSD Drive SMART Health, Menu Bar Gatekeeper Approval & Sleeker Typography/Motion

**What changed:**
1. **SSD & External Drive SMART Health (`Hardware/DriveHealthEngine.swift`, `UI/DriveHealthView.swift`, `MenuBar/MenuBarPanel.swift`):**
   - Added `DriveHealthEngine` reading native macOS `diskutil list -plist` + `diskutil info -plist` (`SMARTDeviceSpecificKeysMayVaryNotGuaranteed`: Kelvin→Celsius temperature, `PERCENTAGE_USED`, `AVAILABLE_SPARE`, `POWER_ON_HOURS_0`, `POWER_CYCLES_0`, `UNSAFE_SHUTDOWNS_0`, `MEDIA_ERRORS_0`, `DATA_UNITS_READ_0`/`WRITTEN_0`), `ioreg` USB link-reset (`link-error-count`) and `IOBlockStorageDriver` I/O error counters, and optional `smartctl -a -j` (`smartmontools` installed via Homebrew at `/opt/homebrew/bin/smartctl`) enrichment off `@MainActor` with strict timeouts.
   - Built `DriveHealthView` (live SSD life bar, temperature pill, media/USB link errors, plain-English summary, 1-click Eject, `Ask Housekeeper`, and 1-click `Install Engine` when `smartmontools` is absent) and wired it into `AppState`, `ContentView` sidebar/Quick Jump, `OverviewView` Simple/Full lists, `HousekeeperTopic.driveHealth`, and the Menu Bar **The disk** room.
2. **Menu Bar Blocked-App Badge & 1-Click Approve & Open (`AppRepair/BlockedAppWatcher.swift`, `MenuBar/StatusItemController.swift`, `MenuBar/MenuBarPanel.swift`, `UI/AppRepairView.swift`, `UI/SettingsView.swift`):**
   - Added `BlockedAppWatcher` observing `NSWorkspace.didActivateApplicationNotification` (`0.0%` idle CPU) for `CoreServicesUIAgent` when macOS blocks a newly downloaded app, resolving the app from compact `syspolicyd`/`CoreServicesUIAgent` logs + unapproved `com.apple.quarantine` flags (missing bit `0x0040`).
   - Added a menu bar `1` badge in `StatusItemController`, automatic popover launch (toggleable in Settings & Open a Downloaded App), and a 1-click **Approve & Open** banner in `MenuBarPanel` (clearing only `com.apple.quarantine` via `AppRepairEngine` — zero `codesign --force` or `spctl --master-disable` — and launching the app) plus an unapproved quarantined-apps list inside `AppRepairView`.
3. **10x Sleeker Typography, Specular Glass & Animated Controls (`UI/RetroStyles.swift`, `UI/ModernChrome.swift`, `UI/OverviewView.swift`, `UI/ContentView.swift`, `MenuBar/MenuBarPanel.swift`, `docs/DESIGN.md`):**
   - Upgraded `UIStyle.liquidGlass` typography to `Avenir Next`, added specular diagonal sheen sweeps + hover lift + `.symbolEffect(.bounce.up)` on `HousekeepingButtonStyle` and `OverviewHeroTile`, refined `OverviewSimpleTaskRow`, and upgraded `MenuBarPanel` action buttons to sleek glass capsules at `0.0%` idle CPU.
4. **Verified:** `check_harness.py` (`17/17`), `typecheck.sh` (`-warnings-as-errors`), `test_safety.sh` (`424` assertions), `test_background_mcp.py` (`92` assertions), `audit_ui_controls.py` (`0` inert / `146` files), `scan_ui_slop.py` (`0 BAN / 0 WARN`), plus live `smartctl` / `diskutil` validation on internal `APPLE SSD AP1024Z` and external `SanDisk Portable SSD` (`SANDISK-MO`).

## 2026-12-14 — Housekeeper 0.38.15 (91): One-Time Guided Permissions Setup, Live Full Disk Access Status & Plain `Info.plist` Usage Descriptions

**What changed:**
1. **Zero-Guesswork Live Full Disk Access Probe & Non-Repeating Setup Gating (`Core/Models.swift`, `UI/ContentView.swift`, `UI/SettingsView.swift`):**
   - Added `PermissionProbe.hasFullDiskAccess()` testing real kernel TCC access via `Darwin.open(..., O_RDONLY)` on non-prompting paths (`/Library/Application Support/com.apple.TCC/TCC.db`, `~/Library/Safari/Bookmarks.plist`, `~/Library/Messages/chat.db`) without ever triggering `Desktop`/`Documents`/`Downloads` popups.
   - Added `PermissionsSetupDecision.shouldShowSetup(...)` and replaced `CleanupModeOnboardingSheet` with `HousekeeperSetupSheet` checking **Full Disk Access** (with 1-click **Open Full Disk Access**, **Show in Applications**, and live `1.0s` + `didBecomeActive` status refresh), **One-Time Mac Password Helper** (**Allow Once** / **Merge Into One**), **Login Item Approval** (when held), and **Cleaning Style** (`Direct Clean` vs `Quarantine`) in one screen — auto-skipping when everything is ready, and never repeating once completed or skipped (`housekeeping.hasCompletedPermissionsSetup`).
   - Added live Full Disk Access status + **Guided Setup…** button inside `Settings → Permissions` (and `.housekeepingOpenPermissionsSetup` notification).
2. **`Info.plist` Usage Descriptions & `Quit & Reopen` Safety (`Housekeeping/Info.plist`, `Core/Models.swift`):**
   - Added `NSDesktopFolderUsageDescription`, `NSDocumentsFolderUsageDescription`, `NSDownloadsFolderUsageDescription`, `NSRemovableVolumesUsageDescription`, and `NSAppleEventsUsageDescription`.
   - Narrowed `LaunchBehaviorPolicy` `ParentASN` matching strictly to `"loginwindow"` so System Settings' **Quit & Reopen** after granting Full Disk Access reopens Housekeeper visibly instead of hiding it.

## 2026-12-14 — Housekeeper 0.38.14 (90): Background-Mode Boot/Login Startup Fix & Escapable `Housekeeper Updates` Sheet

**Root causes fixed:**
1. **Opened in full window at Mac boot instead of background mode (`Core/Models.swift`, `AppDelegate.swift`, `MenuBar/StatusItemController.swift`, `UI/ContentView.swift`):**
   - `SMAppService.mainApp` / macOS Login Items launch `/Applications/Housekeeper.app` with no `--background` flag, `NSAppleEventManager.currentAppleEvent` is `nil` in `willFinishLaunching`/`didFinishLaunching`, and `launchIsDefaultUserInfoKey` can be `true` — even though LaunchServices records `parentASN="loginwindow"`. Added `LaunchBehaviorPolicy` + `/usr/bin/lsappinfo info -only ParentASN pid:<pid>` check to detect `loginwindow`/`launchd` launches reliably.
   - `WindowOpener.beginSilentLaunchSuppression()` previously missed `.accessory` SwiftUI windows (only observing `didBecomeKey`/`didBecomeMain`/`didExpose`) and timed out after 2.5s, allowing `ContentView`'s `.task { await appState.startSelfUpdateCheck() }` alert to force the hidden window onto the screen. Extended suppression synchronously on `@MainActor` to `didUpdateNotification` and `didChangeOcclusionStateNotification` (`alphaValue = 0`, 8.0s boot settle) and deferred `ContentView` startup alerts/sheets until `WindowOpener.shared.hasVisibleMainWindow` is true.
2. **Trapped `Housekeeper Updates` sheet (`UI/SelfUpdateView.swift`, `SelfUpdate/SelfUpdateCheck.swift`, `SelfUpdate/SelfUpdateEngine.swift`, `UI/ContentView.swift`):**
   - `SelfUpdateView` had no `Close` button and no Escape handler, and `v0.38.13` lacked a `.zip` asset so `SelfUpdateChecker` fell back to a raw commit comparison (`release: nil`, `selfUpdateSource: nil` because `C3PO/Housekeeper` wasn't in `SourceTreeLocator`), hiding `Update & Install` while leaving no way out of the modal sheet.
   - Added top-right `xmark` button, bottom `Close` button (`.keyboardShortcut(.escape)`), and `.onExitCommand`; added `SelfUpdateChecker.resolveTagWithoutAssetState` so a matching release tag without a zip resolves cleanly to `.upToDate`; added `C3PO/Housekeeper` to `SourceTreeLocator`; and gated startup update alerts to actionable updates (`release != nil || selfUpdateSource != nil`).

## 2026-12-06 — Housekeeper 0.38.12 (88): Grouped Menu Bar App Rows, Real Memory Pressure & Swap, Live `oMLX.app` Load/Unload, External Drive Eject & Sleep/Thermal Clarity

**What changed:**
1. **Grouped Duplicate App Rows in Menu Bar (`MenuBar/SystemVitals.swift`, `MenuBar/MenuBarPanel.swift`):**
   - Grouped sibling helper/renderer processes by resolved app name in `TOP MEMORY` and `TOP CPU` so multi-process apps (like `Gemini` or `Google Chrome`) appear as one clean summed row with a quiet `· N processes` subtitle instead of flooding the list; quitting a grouped row stops all its member PIDs cleanly.
2. **Real macOS Memory Pressure & Swap Used (`Core/MemoryBreakdown.swift`, `MenuBar/MenuBarPanel.swift`, `UI/BackgroundActivityView.swift`, `Housekeeper/HousekeeperTopic.swift`):**
   - Added `MemoryPressureLevel` (`Normal` / `Tight` / `Critical` via `kern.memorystatus_vm_pressure_level`) and `swapUsedBytes` (`vm.swapusage`) into `MemoryBreakdown`, surfaced cleanly as a color-coded pressure pill in the Memory detail room and Background Activity banner (and swap row only when non-zero).
3. **Live `oMLX.app` (`:8000`) Status & 1-Click Load/Unload (`Models/LocalModels.swift`):**
   - Read local `auth.api_key` from `~/.omlx/settings.json`, probed `GET /admin/api/models` with Bearer auth for live loaded state + actual RAM bytes, wired 1-click `Load` / `Unload` (`POST /admin/api/models/<id>/load` & `/unload`), and updated MLX necessity text from retired port `18434` to `oMLX.app (:8000)`.
4. **Mounted External Drives + Safe Eject in Disk Room (`MenuBar/SystemVitals.swift`, `MenuBar/MenuBarPanel.swift`):**
   - Listed mounted external volumes (e.g. `SANDISK-MO`) inside the Disk detail room with free space and 1-click **Eject** (`NSWorkspace.unmountAndEjectDevice`), identifying blocking apps via `lsof` if macOS refuses unmount.
5. **Real Sleep Blockers & Thermal Context (`MenuBar/SystemVitals.swift`, `MenuBar/MenuBarPanel.swift`):**
   - Parsed `pmset -g assertions` (throttled to 10s, panel-open only — `0.0%` idle CPU) for user-app sleep blockers (`Keeping Mac awake: <App>`, shown only when active) and appended calm `· Warm` / `· Hot` tint to the existing temperature capsule only when macOS reports elevated thermal pressure.

## 2026-12-06 — Housekeeper 0.38.11 (87): Single-Row Menu Bar Quick Actions (`Open App`, `Free RAM`, `Route Sweep`, `Speed Test`)

**What changed:**
- Decluttered `MenuBar/MenuBarPanel.swift`'s bottom launcher from 3 rows (12 tiles + expandable `More Tools` drawer) down to **one single clean row of 4 tiles**: **`Open App`**, **`Free RAM`**, **`Route Sweep`**, and **`Speed Test`**.
- Recorded the learned taste rule in `docs/DESIGN.md`.

## 2026-12-06 — Housekeeper 0.38.10 (86): Activity Monitor-Accurate RAM Breakdown, Real Metal/GPU Footprint (`ri_phys_footprint`) & Clear `oMLX Server` Attribution

**What changed:**
1. **Exact Activity Monitor Memory Accounting (`Core/MemoryBreakdown.swift`, `MenuBar/SystemVitals.swift`, `MenuBar/MenuBarPanel.swift`, `Housekeeper/HousekeeperTopic.swift`):**
   - Replaced the old `(active_count + wire_count + compressor_page_count)` formula (which double-counted active macOS File Cache) and fixed the decimal `/ 1_000_000_000` vs. binary GiB (`1_073_741_824`) mismatch in `MenuBarPanel` and `HousekeeperTopic`.
   - Added standalone `MemoryBreakdown` (`usedBytes = (internal - purgeable) + wired + compressed`; `cachedFilesBytes = external + purgeable` shown separately as auto-freed disk cache).
   - Added a 4-row **Apps / Wired & GPU / Compressed / Cached Files** breakdown and a 1-line reconciliation summary (`Your apps` vs. `macOS, kernel & root GPU`) to the Menu Bar Memory room, plus plain-English explanations for why local AI models drive Apple Silicon GPU to 85–95% while loading/answering.
2. **Clear `oMLX Server` Identification (`MenuBar/SystemVitals.swift`, `MenuBar/ProcessKnowledge.swift`):**
   - Identified heavy `python*` AI server processes via `KERN_PROCARGS2` / executable path so `omlx-server` shows up as **`oMLX Server`** instead of opaque `python3.11`, and added `oMLX Server` / `omlx-server` profiles to `ProcessKnowledge`.
3. **Real Apple Silicon Footprint in Background Activity (`Network/BackgroundActivity.swift`, `UI/BackgroundActivityView.swift`):**
   - Upgraded `BackgroundActivity.scan()` to enrich processes with `proc_pid_rusage(..., RUSAGE_INFO_V4)` `ri_phys_footprint` (capturing full Metal/GPU unified memory like `oMLX`'s `~22 GB` instead of half-counted `ps rss`), expanded search to match child process paths too, and added a top **Mac Memory Breakdown** banner with exact reconciliation against the filtered list.
4. **Harness & Regression Guardrails (`docs/failures/005-ram-accounting-file-cache-and-metal-footprint.md`, `HousekeepingTests/BackgroundAndMCPTests.swift`, `script/check_harness.py`):**
   - Added 5 unit assertions for `MemoryBreakdown` + live `BackgroundActivity.physicalFootprint`, plus 3 static drift checks in `script/check_harness.py`.

## 2026-12-04 — Housekeeper 0.38.9 (85): Hardware-Calculated AI Advisor, Decluttered Navigation, Menu Bar Cleanup & `~/Housekeeper Quarantine` Lock

**What changed:**
1. **Hardware-Calculated Mac AI & Agent Stack Advisor (`Core/HardwareProfile.swift`, `Models/ModelsView.swift`, `Models/LocalModels.swift`):**
   - Added pure hardware calculator `HardwareProfile.recommendAIStack(chipName:isAppleSilicon:ramGB:freeRAMGB:)` + `chipBrandName`, `isMfluxInstalled`, `isDrawThingsInstalled`, `isOCUInstalled`, `isCuaDriverInstalled`, and `detectInstalledHarnesses(...)` (Antigravity, DeepSeek Harness, Hermes, Codex / ChatGPT, Claude Code).
   - Moved `ModelMemory` into `HardwareProfile.swift` so telemetry and offline unit tests share one reader without duplication.
   - Upgraded `ModelsView` into **AI Advisor & Models**, displaying Best Local LLM, Best Image Gen, Best Agent & Control, concurrency headroom, detected runtimes/harnesses, and 1-click `Install mflux in Terminal` when missing on `>= 16 GB` Apple Silicon.
2. **Decluttered Sidebar & Command Deck + Selection Bug Fix (`UI/ContentView.swift`, `UI/OverviewView.swift`):**
   - Replaced the flat 5-section sidebar with a **Quick Jump (`⌘/`)** capsule pill, 3 concise primary groups (**Core Care**, **Network & AI**, **System**), and a collapsible **More Tools** disclosure (`@AppStorage("housekeeper.sidebarMoreTools")`, auto-expanded when any secondary tool is active).
   - Updated the Command Deck to feature **AI Advisor** in the 4-tile hero launchpad (`Clean Up`, `Clean VPN`, `Speed Test`, `AI Advisor`) and collapsed the 17-item utility grid into an expandable **All Utilities** pill while keeping instant live search filtering intact.
   - Fixed `selectedJobID` so `.cloudflareVPN` highlights correctly in the sidebar.
3. **Removed `"Made by Morad"` from the Menu Bar Popover (`MenuBar/MenuBarPanel.swift`):**
   - Removed `credit` from `MenuBarPanel` to reclaim popover vertical space while keeping `"Made by Morad"` inside the main window (`ContentView.swift`) and Settings (`SettingsView.swift`).
4. **Locked `~/Housekeeper Quarantine`, Legacy Migration & Copy Cleanup (`Cleanup/SafeCleanupEngine.swift`, `Cleanup/CleanupModels.swift`, `Cleaner/CleanerScanner.swift`, `Cleaner/CleanerModel.swift`, UI views, `docs/PRODUCT.md`, `HousekeepingTests/SafetyTests.swift`, `script/check_harness.py`, `docs/failures/004-quarantine-folder-naming.md`):**
   - Switched `CleanupEngine.quarantineFolderName` to `"Housekeeper Quarantine"`, added `legacyHousekeepingQuarantineURL(homeDirectory:)` into `legacyQuarantineURLs(homeDirectory:)` so legacy `~/Housekeeping Quarantine` items migrate cleanly at launch, and cleaned user-facing `"Housekeeping"` copy drift across `CleanupView`, `CleanerView`, `UninstallerModernView`, `SettingsView`, `BackgroundItemsView`, `ReconcileView`, and `DNSConfigView` (preserving internal bundle IDs and `Application Support/Housekeeping` paths).
   - Added permanent `~/Housekeeping Quarantine` migration tests and AI Advisor tier tests in `SafetyTests.swift` plus a static `"Housekeeping Quarantine"` drift guard in `script/check_harness.py` (`docs/failures/004-quarantine-folder-naming.md`).

## 2026-12-02 — Housekeeper 0.38.8 (84): Interactive Spotlight Guide, Route Sweep `TunnelState.parse("Disconnecting")` Fix & Harness Engineering

**What changed (lessons applied from RouteSweep `v0.4.0`):**
1. **Route Sweep `TunnelState.parse("Disconnecting")` Bug Fixed + Regression Test (`Routes/RouteModels.swift`, `Routes/RouteEngine.swift`, `HousekeepingTests/SafetyTests.swift`, `script/test_safety.sh`):**
   - Fixed the substring collision where `"disconnecting"` matched `contains("connecting")` and returned `.connecting` instead of `.disconnecting`.
   - Moved `BaselineSample` into `RouteModels.swift` and added 4 permanent regression assertions to `SafetyTests.swift` (total: **385 assertions**).
2. **Interactive Spotlight + Curved-Arrow Guided Tutorial (`UI/OverviewView.swift`):**
   - Added a **Guide** capsule button in the Command Deck header launching a 4-step spotlight walkthrough (Live Storage & Safe Scan → 4 Everyday Launch Tiles → Instant Tool Search → Mascot & Text Zoom) with a dimmed cutout, glowing maroon halo ring, curved dashed arrow, and frosted maroon speech-bubble callout.
3. **Harness Engineering (`AGENTS.md`, `docs/failures/001–003`, `script/check_harness.py`):**
   - Codified Housekeeper's safety invariants, Dock-icon alpha rules, `TunnelState` disconnecting guard, and past failure memory into an automated stdlib checker (`4/4` pass).
4. **Verified:** `check_harness.py` (`4/4`), `typecheck.sh` (`-warnings-as-errors`), `test_safety.sh` (`385` assertions), `test_background_mcp.py` (`85` assertions), `audit_ui_controls.py` (`0` inert controls / `142` files), `scan_ui_slop.py` (`0 BAN / 0 WARN`), universal build installed at `/Applications/Housekeeper.app`, pushed & released as `v0.38.8`.

## 2026-11-29 — Housekeeper 0.38.7 (83): Full Reliability Audit + Dedicated "AI Junk" & "Purgeable Space" Sections in Clean Up

**What changed:**
1. **Full Reliability & Silent-Failure Bug Sweep:**
   - Made `PrivilegedHelper.uninstall()` `async throws` off `@MainActor` (`Task.detached`), checked `terminationStatus`, and surfaced real cancel/error messages in `SettingsView.swift` (previously silently marked the helper removed even if the user clicked Cancel!).
   - Replaced silent `try? await PrivilegedHelper.shared.install()` in `ContentView.swift`'s legacy-helper alert with explicit error alert feedback.
   - Fixed inert Cancel button in `RoutesView.swift` (`audit_ui_controls.py` now reports `0` inert controls across all 142 Swift files).
   - Removed duplicated `.onAppear` / `.onReceive` shortcut modifiers on `CleanerView.cleanerBrowser`.
   - Improved Finder AppleScript cancel/error reporting in `CleanerModel.swift` and `UninstallerModernView.swift`.
   - Updated `HousekeepingBackdrop` (`ModernChrome.swift`) so all 15 sub-screens render seamlessly on the hovering translucent maroon Liquid Glass workspace sheet instead of painting an extra opaque inner slab.
2. **New Clean Up → AI Junk Section (`CleanerModels.swift`, `ModelStorageGuard.swift`, `ProtectedDataPolicy.swift`, `CleanerScanner.swift`, `CleanerModel.swift`, `CleanerView.swift`):**
   - Scans disposable local-AI clutter: `~/.omlx/cache` (KV-cache & GPU sidecars — ~20 GB on Morad's Mac), `~/.omlx/{logs,downloads}`, `~/.cache/huggingface/hub/.locks`, `~/.cache/huggingface/{xet,datasets}`, `~/.ollama/logs`, `~/.lmstudio/{logs,cache}`, `~/.cache/{triton,torch/inductor,torch/kernels,mlx}`, AI app logs/caches, Electron GPU/HTTP caches for AI desktop apps, and aborted `*.incomplete` / `*-partial*` / `*.part` / `*.tmp` model download fragments.
   - Added `.omlx/models` to `ModelStorageGuard.roots` and verified `ModelStorageGuard.isDisposableAIJunk` strictly protects all completed model weights (`~/.omlx/models`, Hugging Face weights, Ollama, LM Studio).
   - Included safe `aiJunk` in **Smart Select Safe Junk**.
3. **New Clean Up → Purgeable Space Section (`CleanerModels.swift`, `TrashService.swift` `PurgeableSpaceService`, `CleanerModel.swift`, `CleanerView.swift`, `HousekeepingCLI.swift`):**
   - Displays live macOS APFS **Purgeable Space**, **Strictly Free**, and **Available Total** metrics plus **APFS Local Time Machine Snapshots** (`tmutil listlocalsnapshots /`).
   - Adds 1-click **Reclaim Purgeable Space** (`tmutil thinlocalsnapshots` off `@MainActor` with honest before/after reporting), **Refresh Reading**, and **Open macOS Storage Settings**.
4. **Verified:** `-warnings-as-errors`, `381` safety + `85` MCP assertions, `0` inert controls across 142 Swift files, `0 BAN / 0 WARN / 0 INFO` anti-slop scan.

## 2026-11-29 — Housekeeper 0.38.6 (82): Fixed "Merge Into One" Background-Item Repair (Ad-Hoc `# designated =>` Code-Signature Requirement, Off-Main-Thread `osascript`, Reactive `@Published` Banner & Visible Error Reporting)

**Root cause of "Merge Into One" doing nothing when clicked:**
1. On machines without the optional local signing keychain (`housekeeper-signing.keychain-db`), `package_release.sh` signs ad-hoc, so `codesign -d -r-` outputs `# designated => cdhash H"..."` (with a leading `# `). `PrivilegedHelper.designatedRequirement(forApp:)` only matched `designated =>`, returned `nil`, and threw before the macOS admin password dialog ever appeared.
2. `OverviewView.swift` put `backgroundMergeMessage` in an `else if` behind `if helper.needsAssociationRepair`, so any error from `helper.install()` was completely hidden while the banner stayed visible.
3. `needsAssociationRepair` was a non-`@Published` computed property, and `install()` blocked `@MainActor` via synchronous `process.waitUntilExit()`.

**Fixed:**
- `PrivilegedHelper.designatedRequirement(forApp:)` now strips optional leading `#` on ad-hoc signatures and verifies the parsed requirement via `SecRequirementCreateWithString` (verified `errSecSuccess` for both `cdhash` and certificate requirements).
- `PrivilegedHelper.install()` runs `osascript` in `Task.detached` (never blocking the main UI thread), quotes the temp script path safely, surfaces clean cancel/error messages, and updates `@Published private(set) var associationRepairNeeded` immediately so the banner disappears as soon as the plist is updated.
- `OverviewView.duplicateBackgroundItemBanner` now displays any inline error directly inside the banner if the user cancels or an error occurs.
- Shortened `Direct check` → `Direct` on Surfshark's Route Sweep detected-client card to eliminate ellipsis truncation.

## 2026-11-29 — Housekeeper 0.38.5 (81): Update-Resilient Multi-VPN Route Sweep (Windscribe 2.25.8, Surfshark 4.31.0, ExpressVPN 14.3.1) & Active-VPN Protection Guard

**What changed:**
1. **Update-Resilient VPN Discovery (`Routes/RouteProviders.swift` `VPNClientLocator`):**
   - Locates installed VPN apps dynamically via macOS LaunchServices (`NSWorkspace.shared.urlForApplication(withBundleIdentifier:)`) + `/Applications` & `~/Applications` fallback, reads live `CFBundleShortVersionString` (`Windscribe 2.25.8`, `Surfshark 4.31.0`, `ExpressVPN 14.3.1`), searches inside `Contents/{MacOS,Helpers,Resources,SharedSupport,Library/Helpers}` with exact + fuzzy CLI matching, and recursively finds `clusters.json` even if an app update moves binaries or resources.
2. **Update-Proof Schema Parsing & Dynamic Discovery (`Routes/RouteProviders.swift`, `Routes/RouteLog.swift`, `Routes/RouteModels.swift`):**
   - `CLIOutput` strips ANSI + JSON log lines, parses both `Key: Value` prose and JSON objects, and extracts clean IPv4 literals (`extractIPv4`).
   - **Windscribe:** Supports both `2.24.x` (`Login state:` / `Connect state:` / `Public IP:`) and `2.25.8+` (`Login:` / `Connection:` / `IP:`) status schemas, dynamically discovers protocols from `windscribe-cli ports --help`, adds live `windscribe-cli locations` fallback (`200` locations), and falls back gracefully if a future update removes `-n` from `connect`.
   - **ExpressVPN:** Parses `14.3.1+` `"Connected to <region>"` & `"Protocol in use: ..."` cleanly, dynamically discovers protocols from `expressvpnctl --help`, and caches `get regions` to `expressvpn_regions.txt`.
   - **Surfshark:** Dynamic bundle `clusters.json` locator + schema-tolerant JSON key matching (`connectionName`/`hostname`/`host`/`domain`), keeping `managesSystemTunnel = false` (100% direct non-destructive probes).
3. **Live Multi-Client Detection UI & Active-VPN Safety Guard (`Routes/RoutesModel.swift`, `UI/RoutesView.swift`):**
   - Probes all 3 VPN clients concurrently (100% read-only) so **Windscribe**, **Surfshark**, and **ExpressVPN** all appear side-by-side with live status dots, versions, and readiness badges.
   - Detects any currently connected VPN (`activeConnectedVPN`), defaults to zero-disconnect Surfshark Direct Check when a VPN is already active, removes redundant opaque `HousekeepingBackdrop` inside `RoutesView`, and asks for explicit confirmation before running a tunnel-switching sweep while a VPN is live.

## 2026-11-29 — Housekeeper 0.38.4 (80, `bcbec0f`): Hovering Two-Sheet Maroon Liquid Glass, Zero Grey Titlebar Strip, Control-Center Floating Menu Bar Panel & Full Screen Verified

**What changed (0.38.2 → 0.38.4):**
1. **True Hovering Two-Sheet Maroon Liquid Glass Window (`HousekeepingApp.swift`, `AppDelegate.swift`, `UI/ContentView.swift`, `UI/RetroStyles.swift`, `UI/ModernChrome.swift`):**
   - Configured the main `NSWindow` to be transparent (`isOpaque = false`, `backgroundColor = .clear`, `hasShadow = false` while windowed; opaque rich maroon in Full Screen via `willEnterFullScreenNotification`/`didExitFullScreenNotification`) with two separated `28pt` continuous rounded maroon Liquid Glass sheets (`LiquidGlassGroup(spacing: 14)`) hovering side-by-side over the desktop wallpaper — **zero** solid outer box behind them.
   - Eliminated the `28px` opaque grey top titlebar bridge by using `.windowStyle(.hiddenTitleBar)` + `AppDelegate.clearTitlebarChrome(in:)` while preserving **100% working native macOS Full Screen** (`AXFullScreenButton` verified `present = true, enabled = true` via System Events) via delayed `.titled`/`.fullSizeContentView`/`.fullScreenPrimary`/`zoomButton.isEnabled = true` re-assertion and an integrated Full Screen toggle inside the workspace sheet header.
2. **Hovering Control-Center Maroon Liquid Glass Menu Bar Panel (`MenuBar/StatusItemController.swift`, `MenuBar/MenuBarPanel.swift`):**
   - Replaced the opaque `NSPopover` box with a transparent borderless `FloatingGlassPanel: NSPanel` (`isOpaque = false`, `backgroundColor = .clear`, `hasShadow = false`, global outside-click & Escape dismiss) so `24–26pt` glass modules, `20pt` tiles, and `Capsule()` bars hover directly over the wallpaper.
3. **Verified:**
   - `./script/typecheck.sh` (`-warnings-as-errors`): PASS
   - `./script/test_safety.sh`: 381 assertions PASS
   - `python3 script/test_background_mcp.py`: 85 assertions PASS
   - Visually inspected live `housekeeper_0384_main.png` (zero grey strip, zero outer frame, crisp maroon glass, traffic lights cleanly inside sidebar) & `menubar_0382.png`; live idle CPU **`0.0%`**, RAM **`240 MB`**.
   - Universal `dist/Housekeeper-macOS-universal.zip` built (`52` universal Mach-O files, SHA256 `68644cd75f7ccf1677127afc4c8d50e40aaeedb30c992187a02031addad3a385`), installed in `/Applications/Housekeeper.app`, and `bcbec0f` pushed to `origin/main`.
   - **GitHub Release `v0.38.4` intentionally held** per Morad's request until his additional items/requests are reviewed and included.

## 2026-11-29 — Housekeeper 0.38.2 (78): Seamless Edge-to-Edge Maroon Liquid Glass, Native Full Screen Restored & Runtime Dock Icon White-Box Fix

**What changed:**
1. **Removed Redundant Outer Frame Around Right Workspace (`UI/ContentView.swift`):** Removed the extra `22pt` box/border/padding around the right workspace so the translucent maroon Liquid Glass canvas flows seamlessly edge-to-edge behind the floating `22pt` maroon Liquid Glass left sidebar (matching native macOS 26/27 apps).
2. **Restored Native macOS Full Screen (`HousekeepingApp.swift`, `AppDelegate.swift`, `UI/ContentView.swift`):** Switched back from `.windowStyle(.hiddenTitleBar)` (which silently disabled the green Full Screen button) to `.windowStyle(.titleBar)` paired with `.fullSizeContentView`, `titlebarAppearsTransparent = true`, `titleVisibility = .hidden`, `.ignoresSafeArea()` on `HousekeepingBackdrop`, `.fullScreenPrimary`, and `standardWindowButton(.zoomButton)?.isEnabled = true` — giving both working native Full Screen AND zero grey titlebar strip.
3. **Eliminated Runtime Dock Icon White Box (`AppDelegate.swift`):** Deleted `enforceDefinitiveAppIcon()` (`NSApp.applicationIconImage = img`), which on macOS 26/27 overwrote the native full-bleed Liquid Glass bundle icon with a dynamic `NSImage` bitmap and forced macOS to wrap the running Dock icon in a white squircle-jail plate.

## 2026-11-28 — Housekeeper 0.38.1 (77): Trademark Maroon Liquid Glass Restored + Full-Bleed Opaque `AppIcon.icns` (Zero White Dock Box)

**What changed:**
1. **Trademark Maroon / Oxblood Liquid Glass Preserved (`RetroStyles.swift`, `ModernChrome.swift`, `ContentView.swift`, `MenuBarPanel.swift`):**
   - Kept 100% of the new floating `22pt` Liquid Glass sidebar, floating `22pt` rounded workspace stage, hidden titlebar, `16pt` vitals cards, `14pt` menu bar glass tiles, SF Rounded typography, and `Capsule()` controls.
   - Restored Housekeeper's signature rich **maroon / oxblood** glass identity across both Dark Mode (`rgb(38,10,12)` / `rgb(50,14,17)` / `rgb(60,18,22)`) and Light Mode (`#F9F4F1`), including the frosted maroon Menu Bar Popover (`HousekeepingInk.surface`).
2. **Eliminated the White Dock Box Forever (`Housekeeping/Resources/AppIcon.png`, `AppIcon.icns`):**
   - Commit `6100e8b` had reverted `AppIcon.icns` to `hasAlpha: yes` (transparent corners), causing macOS 26/27 to shrink the icon inside a thick white squircle-jail plate.
   - Re-composited the canonical Liquid Glass octopus icon onto a matching warm maroon edge backdrop (`rgb(118,42,42)`), zoomed `1.09x` edge-to-edge with **zero alpha channel (`hasAlpha: no`)** and zero black corners, and compiled all `.iconset` resolutions into `AppIcon.icns`.

## 2026-11-28 — Housekeeper 0.38.0 (76): True Floating Liquid Glass Main Shell, Modernized Obsidian-Glass Menu Bar Popover & Clean Up Polish

**What changed (after catching live visual defects in 0.37.1):**
1. **True Floating `22pt` Liquid Glass Main Shell (`HousekeepingApp.swift`, `UI/ContentView.swift`, `UI/OverviewView.swift`):**
   - Switched `WindowGroup` from `.windowStyle(.titleBar)` to `.windowStyle(.hiddenTitleBar)` so the opaque grey 2018 titlebar strip is completely gone.
   - Removed the duplicate `.housekeepingSurface(style)` on `sheetBody(workspace)` and duplicate `.background { HousekeepingBackdrop }` on `OverviewView`, which had been painting an opaque vertical seam at `x=236` right over the floating sidebar gap.
   - Wrapped the right workspace inside a matching floating `22pt` rounded glass stage card (`padding(.top/trailing/bottom, 12)`) beside the floating `22pt` Liquid Glass sidebar (`padding(.top, 38)` cleanly below the traffic lights) with luminous hairline edges and negative space between them.
2. **Modernized Menu Bar Popover (`UI/RetroStyles.swift` `HousekeepingInk`, `MenuBar/MenuBarPanel.swift`):**
   - Replaced flat dark-maroon retro surfaces (`rgb(40,7,5)` / `rgb(58,12,9)`) and monospace labels with frosted obsidian-glass surfaces (`Color.white.opacity(0.065)` over `.popover` vibrancy), crisp SF Rounded typography, `16pt` continuous glass `VitalsCard`s, `14pt` glass `DoorButton` tiles, `13pt` consumer rows, and `Capsule()` badges/pills (`TOP MEMORY` / `All (N)` / `Memory | Processor` / temp pill — fixing the truncated `APPS USING MEMO…`).
3. **Clean Up UI Polish (`UI/CleanerView.swift`):**
   - Fixed the clipped/overlapping `Arrange by:` segmented control, upgraded search bar / `Smart Select Safe Junk` / `Scan Info` / `Inspect…` / `Reveal` controls from sharp `4–8pt` boxes to sleek `Capsule()` pills.

## 2026-11-28 — Housekeeper 0.37.1 (75): Terminal Health False-Positive Fix (`npm`/`npx` Chained Symlinks) & First-Class Apple Silicon `oMLX` Detection

**What changed:**
1. **Terminal Health (`Environment/EnvironmentAudit.swift`):**
   - Fixed false-positive "Wrong copy" warnings for Homebrew's `node` formula (`npm`, `npx`) and any formula whose Cellar binary chains to another Homebrew-owned symlink (e.g. `/opt/homebrew/bin/npm` → `../Cellar/node/<ver>/bin/npm` → `lib/node_modules/npm/bin/npm-cli.js`). `shadowedCommands` now checks both the final resolved path AND the immediate first-hop symlink destination against `Cellar/<formula>` and `opt/<formula>`.
   - Enhanced `deadReferences` summaries so each broken-reference finding directly names the offending config file and missing path (e.g. `~/.hermes/config.yaml:375`) right on the card.
2. **First-Class `oMLX` & Apple Silicon Local AI Detection (`Core/HardwareProfile.swift`, `Models/LocalModels.swift`, `Models/ModelsView.swift`, `Housekeeper/HousekeeperConversation.swift`):**
   - Added `HardwareProfile.isOMLXInstalled`, `isMLXInstalled`, `isLMStudioInstalled`, `omlxAppPath`, and `installedLocalRuntimes`, recommending **oMLX / Apple Silicon MLX** ahead of Ollama on M-series Macs.
   - Added `ModelRuntime.omlx` and `LocalModelInventory.readOMLX()` reading `~/.omlx/settings.json` (host, port, `model_dirs`), `~/.omlx/model_settings.json` (`max_context_window`, `is_default`), non-destructive live `/v1/models` checks, and `~/.omlx/models/*` disk sizes & quantization badges.
   - Updated `ModelsView.hardwareAdvisorCard` so Apple Silicon Macs with oMLX or MLX already installed see a green **Detected: oMLX (Apple Silicon MLX)** card with **Open oMLX** & **Show Models Folder** buttons — never nagging the user to install Ollama or llama.cpp.
   - Added `oMLX models (.omlx/models)` to `HousekeeperConversation.readOnlyAnswer`.

## 2026-11-28 — Housekeeper 0.37.0 (74): Single Background Item, Non-Hanging Surfshark Route Sweep, Direct-Clean Uninstaller/Cleaner & Native macOS 26/27 Liquid Glass Overhaul

**What changed:**
1. **Single Background Item (`Core/PrivilegedHelper.swift`, `MenuBar/LoginItem.swift`, `UI/OverviewView.swift`, `UI/SettingsView.swift`):**
   - Root cause of the duplicate "Housekeeper" entry in System Settings → General → Login Items & Extensions (proven via `sfltool dumpbtm`): `/Library/LaunchDaemons/com.housekeeping.helper.plist` lacked `<key>AssociatedBundleIdentifiers</key><array><string>com.housekeeping.app</string></array>`, forcing macOS BTM to display the root helper as a second orphan developer row alongside `/Applications/Housekeeper.app`.
   - Added `AssociatedBundleIdentifiers` to `PrivilegedHelper.install()`, added `needsAssociationRepair` detection, added a 1-click **"Merge Into One"** / **"Merge Duplicate Background Item"** action on the Dashboard & Settings (uses standard macOS admin prompt once to refresh the root plist), and made `LoginItem.refresh()` auto-prune any legacy fallback `LaunchAgent` when `SMAppService.mainApp` is active.
2. **Route Sweep & Surfshark Route Sweep Completely Fixed (`Routes/RouteProcess.swift`, `Routes/RouteProviders.swift`, `Routes/RouteEngine.swift`, `Routes/RoutesModel.swift`, `Routes/RoutesView.swift`):**
   - Fixed `RouteProcess.run` hangs: implemented real thread-safe `ProcessBox` cancellation in `onCancel` (terminates child process in ~0.24s instead of hanging until timeout) and replaced unbounded `group.wait()` with a 0.5s timeout + handle close so inherited pipe FDs from background grandchildren can never deadlock.
   - Rebuilt `SurfsharkProvider` as a fast, non-destructive direct endpoint probe (`managesSystemTunnel = false`): Surfshark's Mac client exposes no CLI location/protocol switcher and `scutil --nc start` on its PacketTunnel hung indefinitely. Now reads live `/Applications/Surfshark.app/Contents/Resources/clusters.json` (178 clusters) / Surfshark API, resolves cluster hostnames via hard-deadline DNS, measures real non-blocking POSIX TCP handshake latency on ports `1443`/`443` + ICMP ping/jitter/loss, never touches or disconnects the active VPN, and finishes 3 countries in ~3.4s.
   - Fixed `RouteEngine` to skip tunnel teardown / `forceRestoreInternet()` for direct-probe providers, prevent double-`ensureTunnelDown` races on Stop, and bail out early on consecutive `.unknown` CLI states.
3. **Simple Direct-Clean Uninstaller & Clean Up + Optional First-Launch Quarantine Mode (`Cleanup/CleanupModels.swift`, `Cleaner/CleanerModel.swift`, `UI/CleanerView.swift`, `UI/UninstallerModernView.swift`, `UI/ContentView.swift`, `UI/SettingsView.swift`):**
   - Added `CleanupModeSettings` (`housekeeping.quarantineModeEnabled`, default `false` = Direct Clean straight to macOS Trash; `housekeeping.hasChosenCleanupMode`).
   - Added a calm, one-time first-open **Cleanup Mode Choice Sheet** letting the user pick **Direct Clean (Recommended)** vs **Quarantine Safety Net (Optional)**, also toggleable anytime in Settings → Cleaning & Safety.
   - Streamlined `UninstallerModernView`: replaced the 3-row toolbar with a single Liquid Glass control bar, decluttered app rows (removed redundant chevron & raw path/date noise), added 1-click **Quit & Uninstall** for open apps, and sends apps + leftovers straight to macOS Trash in Direct Clean mode (while still respecting `ProtectionList`).
   - Updated `CleanerModel` & `CleanerView`: safe caches clean straight to macOS Trash in 1 click (with `ProtectedDataPolicy` & `ProtectionList` still enforced at the chokepoint), added 1-click **Empty Trash** in the footer, and hides **Quarantine** from the sidebar unless Quarantine Mode is enabled or items remain in `~/Housekeeping Quarantine`.
4. **Native macOS 26/27 Liquid Glass ("Golden Gate") Overhaul (`UI/RetroStyles.swift`, `UI/ModernChrome.swift`, `UI/ContentView.swift`, `UI/OverviewView.swift`, `MenuBar/MenuBarPanel.swift`, `AppDelegate.swift`, `docs/DESIGN.md`, `docs/PRODUCT.md`):**
   - Enabled seamless full-size transparent titlebar (`.fullSizeContentView`, `.titlebarAppearsTransparent = true`) so the native `.sidebar` vibrancy flows behind traffic lights.
   - Built `@available(macOS 26.0, *)` `liquidGlassChrome` & `LiquidGlassGroup` (`GlassEffectContainer` + `.glassEffect(.regular.tint(...).interactive(), in: ...)`) with `.regularMaterial` fallback on macOS 13–15, applied selectively to navigation chrome, floating toolbar capsules, capsule buttons, active sidebar pill, search pill, Quick Jump, and 4 Hero Launch Tiles (never on scrolling list rows — preserving `0.0%` idle CPU and lean RAM).
   - Updated `MenuBarPanel` with native `.popover` vibrancy + translucent oxblood tint.

**Verified:**
- `./script/typecheck.sh` (`-warnings-as-errors`, Swift 6.4.2): PASS
- `./script/test_safety.sh`: 381 assertions PASS
- `python3 script/test_background_mcp.py`: 85 assertions PASS
- `python3 script/audit_ui_controls.py`: 0 inert controls across 142 Swift files
- `scan_ui_slop.py`: 0 BAN / 0 WARN / 0 INFO across 207 files
- Live non-destructive Surfshark probe verification: 178 clusters loaded, 3 countries (Turkey, UAE, Germany) completed in 3.40s, `RouteProcess` cancellation 0.24s, active VPN untouched.

## 2026-11-27 — Housekeeper 0.34.0 (71): Cloudflare Clean VPN Studio, Intel Auto-Detection & MediaDock Compatibility, Kitchen-Sink Menu Bar & Debugging

**What went into it:**
1. **Cloudflare Clean VPN Studio (`Network/CloudflareVPNModels.swift`, `Network/CloudflareVPNEngine.swift`, `UI/CloudflareVPNView.swift`):**
   - **Tab 1 — AmneziaWG WARP (Free, Zero Account, Zero Worker Abuse-Flag Risk):** Native `CryptoKit` Curve25519 keypair generation, live Cloudflare WARP registration (`api.cloudflareclient.com/v0a4005/reg`), curated WARP endpoints (`162.159.192/193/195.x`, `188.114.96–99.x` on ports `2408`/`500`/`1701`/`4500`), Light/Heavy/Custom junk packets, MTU/Keepalive, Amnezia 1.5 (`I1`) and 3.0/3.1 (`S3`/`S4`), 1-click Copy, Save `.conf`, and native `CoreImage` QR code.
   - **Tab 2 — Cloudflare Token & Clean IP Scanner (VLESS + TLS Fragment):** 3-step guided Cloudflare API token setup (stored in macOS Keychain), token verification + account/subdomain/existing-workers discovery, neutral-name private Worker deploy + 1-click Delete Worker (for Error 1101 / abuse-flag hygiene), real concurrent Cloudflare IPv4 TLS handshake scanner (`Quick 16` / `Standard 32` / `Thorough 64`), `vless://` links, TLS-Fragment Xray/sing-box JSON presets (`MCI / Light`, `Irancell / Heavy`), Iranian carrier stopgaps (`mci.ircf.space`, `mtn.ircf.space`, `rtl.ircf.space`), and QR code sharing.
   - Wired into sidebar (**Network & Routes** → **Cloudflare Clean VPN**), Quick Jump (`⌘/`), Jobs menu (`⌘⇧C`), Menu Bar popover (**Clean VPN**), and right-click status menu.
2. **Intel Mac Auto-Detection & MediaDock Compatibility (`Core/HardwareProfile.swift`, `MediaDock/{MediaDockModels,CommandRuntime,AppModel,MainViews}.swift`, `Update/{ProcessRunner,AppUpdateEngine}.swift`, `Phone/PhoneModels.swift`, `UI/SettingsView.swift`):**
   - `HardwareProfile` now auto-detects `Intel Mac (x86_64)` vs `Apple Silicon (arm64)`, orders `/usr/local/bin` before `/opt/homebrew/bin` on Intel, inspects Mach-O headers (`isExecutableCompatibleWithCurrentArch`) so Intel Macs never crash on migrated `arm64`-only binaries, and exposes Housekeeper's bundled universal (`arm64` + `x86_64`) `Bookbind/bin/ffmpeg` as an automatic fallback (`BUNDLED`) for MediaDock.
   - MediaDock **Setup** now shows an auto-detected Mac architecture banner, a 4-step Intel/Terminal setup guide, and 1-click **Install Homebrew in Terminal** / **Run All-in-One Setup in Terminal** buttons.
   - **Settings** gained a **This Mac & Compatibility** section showing detected chip, Homebrew folder, bundled universal runtime, and Intel feature availability.
3. **Kitchen-Sink Menu Bar & Debugging (`MenuBar/{MenuBarPanel,StatusItemController}.swift`, `UI/ContentView.swift`, `HousekeepingApp.swift`):**
   - Expanded `MenuBarPanel` from 4 buttons to a **12-button Quick Actions grid** (`Open App`, `Free RAM`, `Clean Up`, `Space Lens`, `Clean VPN`, `Route Sweep`, `Speed Test`, `DNS`, `MediaDock`, `Bookbind`, `Cooling`, `More Tools`) plus an expandable **More Tools** section (`VPNs`, `Battery`, `Uninstall`, `Local AI`, `Spoof GPS`, `Activity`, `Scan Mac`, `Ask AI`), keeping `0.0%` idle CPU.
   - Expanded the right-click status menu with all grouped kitchen-sink tools and updated `"Housekeeping"` strings to `"Housekeeper"`.
   - Fixed inert handler `UI/ContentView.swift:135` (`Button("Later", role: .cancel) { showLegacyHelperAlert = false }`), fixed duplicate `⌘⇧D` shortcut collision in `HousekeepingApp.swift` (`MediaDock 9…` → `⌘⇧J`), and synced all 3 new Swift files into `Housekeeping.xcodeproj/project.pbxproj`.
4. **Verified:** `./script/typecheck.sh` (`-warnings-as-errors`), `python3 script/audit_ui_controls.py` (`0` inert controls across 142 Swift files), `./script/test_safety.sh` (`381` assertions), `python3 script/test_background_mcp.py` (`85` assertions), and universal `./script/package_release.sh`. Guide updated at `~/Desktop/Housekeeper — a noob's guide.md`.

## 2026-11-25 — Housekeeper 0.33.0 (70): Fix Permissions deleted, icon made full-bleed

**Why.** Morad asked for two specific things after 0.32.3: the "Fix Permissions" option was
still in the app even though running it is what damaged this Mac, and the Dock icon still
showed a pale box behind the artwork.

**Fix Permissions is removed, not hidden.** Deleted `PermissionsDoctorView.swift` and
`PermissionsDoctorEngine.swift` (both in the Trash, both recoverable from git). Every entry
point went with them: `AppState.Screen.permissionsDoctor` and `showPermissionsDoctor`, the
view switch, the `allJobs` entry `fix-permissions`, its sidebar row, the quick-jump
destination, the window title/subtitle cases, the menu identifier, the `onReceive` for
`HousekeepingOpenPermissionsDoctor`, and that notification name in `StatusItemController`.
Both files were also stripped from `Housekeeping.xcodeproj/project.pbxproj` (8 lines;
`plutil -lint` passes). `grep -ri permissionsDoctor` over `Sources/` is now empty.

**The icon box was the system, not the artwork.** `AppIcon.png` was a glass tile drawn with
transparent margins (opaque bbox `30,25 → 996,995`). From macOS 26 on, an icon with
transparent margins is composited onto the system's own pale plate at roughly 80% — that
plate is the "box". Verified by A/B: a copy of the app with a full-bleed icns rendered
edge-to-edge in the Dock while the shipped one sat inside the plate.

**New artwork.** The 1024 tile is scaled 1.10 and centre-cropped so its edges run past the
canvas (`AppIcon.png`, opaque), and `AppIcon.icns` is regenerated from it with `iconutil`
(all 16–512 @1x/@2x entries). The originals are in the Trash as `AppIcon.pre-bleed.*`.
No `Assets.car`/`.icon` (Icon Composer) work was needed: full-bleed `.icns` is enough on
macOS 27.2.1.

**Verified.** `script/test_safety.sh` — 381 assertions pass. Universal (x86_64 + arm64),
signed `Authority=Housekeeper Local Signing`, designated requirement unchanged
(`certificate root = H"b42a…"`), so the Full Disk Access grant survives. Installed to
`/Applications/Housekeeper.app` as 0.33.0 (70); `dist/Housekeeper-macOS-universal.zip`
sha256 `216d964a4f05c2eb0f5dffc117a228be100ae4a49a3f78da869aad60a04c0c90`.

**Still running old code:** three `Housekeeper mcp` processes (ppid 1179, a Hermes tool
process) were left alone deliberately — they keep the 0.32.3 binary in memory until Hermes
restarts them. Nothing was killed.

**Next.** Confirm the Dock icon after the next relaunch; if macOS serves a cached thumbnail,
`killall Dock` once.

## 2026-11-24 — Housekeeper 0.32.3 (69): root-helper hole closed, App Repair reduced to a drop zone

**What was wrong.** 0.32.0 installed `/Library/LaunchDaemons/com.housekeeping.helper.plist`
pointing at `/Applications/Housekeeper.app/Contents/MacOS/Housekeeper --privileged-helper`.
That bundle is owned by `morad`, so any process running as him could replace the binary
and inherit root at the next boot. The socket was `0666`, and the helper checked only the
caller's uid, so any of his processes could ask root to kill a PID or change DNS.

**Fix, all in `PrivilegedHelper.swift`:**
- The helper binary is copied to `/Library/PrivilegedHelperTools/com.housekeeping.helper`,
  `root:wheel`, mode 755, and the daemon points there.
- Setup writes the app's designated requirement to
  `/var/db/com.housekeeping.helper.clientreq` (root:wheel 600). The helper reads it once
  and runs `SecCodeCopyGuestWithAttributes` + `SecCodeCheckValidity` on the peer PID
  (`LOCAL_PEERPID`), so the caller must be the signed app, not merely the same user.
- Socket mode is `0660`, group `staff`, instead of `0666`.
- `isInstalled` requires the new binary and the new plist path; `isLegacyInstall` detects
  a 0.32.0 layout. ContentView shows a one-time alert ("Replace the old root helper?")
  whose button calls `install()`.
- `uninstall()` removes the helper binary and the requirement file too.

**App Repair is now one job.** `AppRepairEngine` only runs `xattr -r -d com.apple.quarantine`
on the dropped bundle. `AppRepairView` is a single drop zone; the scan list, signature
diagnosis, multi-select and Gatekeeper button are deleted. Labels in the menu, quick jump
and UpdateView context menu now say "Open a Downloaded App" / "Clear Download Flag".

**Two build repairs found on the way:**
- `Housekeeping.xcodeproj` was missing 15 source files (the release path compiles with
  `swiftc`, so packaging worked while `xcodebuild` could not clean-build). Added.
- `script/test_safety.sh` had its no-re-signing guard inside the "Xcode missing" branch,
  so it never ran. Moved to the top, extended with an xattr guard and a guard that the
  daemon path is not inside the app bundle.
- `script/package_release.sh` now looks for the signing identity in the Housekeeper
  keychain explicitly; removing that keychain from the login search list (a separate
  cleanup) had silently made builds ad-hoc.

**Verified:** 381 safety assertions pass; universal build signs as
`Authority=Housekeeper Local Signing` with designated requirement
`identifier "com.housekeeping.app" and certificate root = H"b42a…"`; installed
`/Applications/Housekeeper.app` 0.32.3; the migration alert appears on launch (read from
the AX tree). Committed `864ba70`, release `v0.32.3`. The privileged half still needs
Morad's one password entry in that alert; until he presses it, the old root daemon (pid
634) keeps running from the replaced bundle.

## 2026-11-24 — Housekeeper 0.32.2 (68): Spoof Location actually works again

**Symptom**: pressing a place on *Mammad's iPhone* (iPhone 18,1, iOS 27.2.1) ended in
`pymobiledevice3 ERROR Failed to start service. Possible reasons are:` plus five guesses.

**Two causes, both verified on this Mac:**
1. `pymobiledevice3` was **10.9.0** and did not know iOS 27.2.1 (build 27B52). Upgraded with
   `pipx upgrade pymobiledevice3` → **11.63.1**. The CLI surface Housekeeper uses is unchanged.
2. The iPhone had **Developer Mode off** and **no developer disk image mounted**. Developer Mode
   cannot be enabled from the Mac while the phone has a passcode (`Cannot enable developer-mode
   when passcode is set`), so it has to be switched on the phone. It is now **on**, and the app
   mounts the image itself.

**Changed:**
- `Phone/PhoneModels.swift`: new `prepare(device:runner:)` runs `amfi developer-mode-status` first
  (plain-language Developer Mode message when false), then `mounter list` and, only if the image is
  absent, `mounter auto-mount`. `set(_:on:runner:)` now takes the runner. ANSI escapes stripped
  from helper output (`plain()`).
- `Phone/PhoneView.swift`: passes the runner; one-time-setup note names Developer Mode.
- `Info.plist`: 0.32.2 (68).

**Verified end to end** against Mammad's iPhone over USB in the installed app: New York set
(session held, `simulate-location` child alive), Real GPS cleared it, New York set again.

CLI equivalents used while diagnosing: `pymobiledevice3 usbmux list`,
`amfi developer-mode-status --udid X --userspace`, `mounter auto-mount ...`,
`developer dvt simulate-location set --udid X --userspace -- LAT LON`.

## 2026-11-24 — Housekeeper 0.32.1 (67): Emergency removal of the app re-signing bug

0.32.0's Repair screen ran `codesign --force --deep --sign -` and `xattr -r -c` on apps, plus a `spctl --master-disable` button. On 2026-11-24 15:27–15:28 it re-signed 65 bundles in `/Applications`; Chrome then refused to start because its own seal was gone.

Removed in 0.32.1:
- all `codesign` write paths in `AppRepairEngine.swift`; only read-only `codesign --verify` remains;
- `xattr -r -c` and `com.apple.provenance` stripping; repair now runs exactly `xattr -r -d com.apple.quarantine`;
- `enableGatekeeperAnywhere()` and the **Allow Anywhere** button;
- provenance from scan criteria (it made every downloaded app look broken);
- provenance removal in `PermissionsDoctorEngine`.

Added:
- the definitive supplied icon, copied byte for byte (`AppIcon.icns` checksum matches `/Users/Morad/Desktop/AppIcon.icns`); `generate_app_icon.sh` no longer resamples or wraps it;
- a destructive button style (filled red) and decluttered Clean Up / Quarantine action bars; the repair screen and its sidebar entry are renamed **Open a Downloaded App**;
- honest signature reporting in the repair screen (checks with `codesign --verify`, never changes it);
- `script/test_safety.sh` guard that fails the suite if any source can re-sign apps or disable Gatekeeper;
- password-free signing keychain (`housekeeper-signing`, empty password) and automatic unlock in `package_release.sh`, so unattended builds never show a SecurityAgent prompt. Same certificate fingerprint, so the Full Disk Access grant stays valid.

Recovery: `~/Desktop/Housekeeper — signature recovery.md` lists the 65 affected bundles and the route for each (Google installer for Chrome/Chrome Beta, `brew reinstall --cask` for LibreOffice/Phosphor, in-app updater for the rest).

## 2026-11-23 — Housekeeper 0.32.0 (66): One-Time Privileged Helper, Stable Signing, Working VPN Removal, Safe Route Sweeps, Intel AI, Multi-Select

What went into it:
1. **Privileged helper (`Core/PrivilegedHelper.swift`, `main.swift`)**: the app's own signed binary runs as a launch daemon with `--privileged-helper`, listens on `/var/run/com.housekeeping.helper.sock`, checks the peer uid against `/var/db/com.housekeeping.helper.owner`, and executes a fixed command vocabulary (ping, stopVPN, killPID, removeVPNService, resetNetwork, bootoutLabel, chownUser). No shell strings cross the socket.
2. **Stable signing (`script/setup_signing_identity.sh`, `script/package_release.sh`, `script/build_and_run.sh`)**: self-signed `Housekeeper Local Signing` identity in `~/Library/Keychains/housekeeper-signing.keychain-db`; packaging uses it when present, ad-hoc otherwise. This is what keeps a Full Disk Access grant across updates.
3. **VPN removal (`Network/VPNTunnelEngine.swift`)**: `networksetup -removenetworkservice` cannot remove a VPN (it is always the only service on its port). The helper edits `preferences.plist` after matching a Type=VPN entry by name, backs it up, removes it, HUPs configd and verifies the list. Added `forceRestoreInternet()` and a **Fix My Internet Now** button.
4. **Route Sweep safety (`Routes/RouteEngine.swift`, `UI/RoutesView.swift`, `AppDelegate.swift`)**: guaranteed `ensureTunnelDown` on stop/finish/quit, verification of the tunnel state, automatic network rescue when it will not close, a cleanup banner, and a live "Tunnel up / No tunnel" strip in the header.
5. **Intel AI (`Core/HardwareProfile.swift`, `Housekeeper/LlamaServer.swift`, `Models/LocalModels.swift`)**: MLX rows are non-loadable on Intel with a plain explanation; llama-server gets `--n-gpu-layers 0`, all cores, and a 240s readiness window.
6. **Multi-select (`Core/ProcessTerminator.swift`, Background/VPN/Uninstaller/Cleaner rows)**: plain / Command / Shift click via `RowSelection`; Stop Selected in Running Now and VPN Engines.
7. **DNS (`Network/DNSModels.swift`, `Network/DNSEngine.swift`)**: added Shecan, Begzar, Shelter, Beshkan, Electro Public (194.5.193.5/.6), 403.online, Radar, HostIran, Vanilla, plus Cloudflare Family, Mullvad, NextDNS, Control D, DNS0.eu and Yandex. Each address was queried with `dig @ip example.com A` from this Mac on 2026-11-23; carrier-only private addresses (10.202.10.x, 172.29.x, 10.139.177.x) timed out and say so in their description. `setDNS` was added to the helper (IPv4/IPv6 literal validation, read-back verification) so applying DNS no longer prompts.
8. **Simplification**: per-app uninstall is one press into Quarantine; Empty Trash no longer requires typing "ok"; Settings has a Permissions section.
8. **Verification**: typecheck (`-warnings-as-errors`), `audit_ui_controls.py`, `test_safety.sh` (381 assertions), universal build (`52` Mach-Os), installed at `/Applications/Housekeeper.app`.

Open: the helper has not been installed on this Mac yet — installing it needs the user to approve the one-time administrator prompt. Until then every privileged action falls back to the old prompt path.

## 2026-11-23 — Housekeeper 0.31.0 (65): App Updater Fixes, Native Full Screen, Cartoon Cleaning Mascot, Navigation Moveset & Route Sweep Overhaul

Universal bundle rebuilt (`./script/package_release.sh`), verified (`verify_release.py`), installed at `/Applications/Housekeeper.app`, and pushed to `origin/main` + tag `v0.31.0` on `aghamorad/Housekeeper`.

What went into it:
1. **Fixed App Updater Errors (`AppUpdateEngine.swift`, `UpdateView.swift`)**:
   - Fixed the `"<App>.app" couldn't be copied to "Applications" because an item with the same name already exists` error on `.dmg`/`.zip` replacements (`MarkEdit.app`, `calibre.app`): `replaceBundle` now downloads/extracts in an isolated per-run workspace, stages incoming bundles onto local APFS via `/usr/bin/ditto` (never calling `FileManager.moveItem` directly from a read-only mounted `.dmg`), strips `com.apple.quarantine`, clears collisions cleanly, and rolls back safely via `~/.Trash` with `@MainActor` `NSAppleScript` admin escalation if `/Applications` requires privileges.
   - Fixed Homebrew `sudo: a password is required` (`macfuse`) by running `brew` as the normal user with `SUDO_ASKPASS` pointing to a temporary `0700` `osascript` password prompt instead of running `brew` as `root`.
   - Added `repairBrewLink` (`brew unlink` + `brew link` + Homebrew-prefix-scoped `--overwrite`) and multi-line error reporting for `brew link` step failures (`ca-certificates`).
2. **Complete Native macOS Full Screen (`HousekeepingApp.swift`, `AppDelegate.swift`, `ContentView.swift`, `ReconcileView.swift`)**:
   - Replaced `CommandGroup(replacing: .toolbar)` with `CommandGroup(after: .toolbar)` so Apple's native View → Enter Full Screen (`⌃⌘F`) menu item stays intact.
   - Attached `WindowFullScreenConfigurator` + `AppDelegate.configureMainWindow` setting `.resizable`, `.fullScreenPrimary`, and unbounded `maxSize`, and removed the `940` max-width lock in `ReconcileView.swift`.
3. **Cartoon Animated Cleaning Mascot (`HousekeeperScanningBanner.swift`, `SweepView.swift`, `ContentView.swift`, `CleanerView.swift`, `OverviewView.swift`)**:
   - Added `AnimatedCleaningMascotStage` (`CleaningActivityMode`: `.scanningFolders`, `.cleaningItems`, `.emptyingTrash`, `.checkingUpdates`, `.updatingApps`, `.maintenance`) with articulated sweeping tentacles, blinking eyes, feather duster/broom/spray bottle/magnifying glass/wrench props, and animated folders passing along a track.
   - Wired across `HousekeeperScanningBanner`, `ScanningScreen`, `SweepWorkingScreen`, `CleanerView`, `UpdateView`, and interactive hover/tap in `OverviewView`; gated on `MotionBudget.shared.isTicking`, `onScreen`, `appActive`, and `!reduceMotion` (`0.0%` idle CPU).
4. **Cohesive Navigation, Non-Intimidating Clean Up & Space Lens Subfolder Search (`AppState.swift`, `ContentView.swift`, `SpaceAnalyzer.swift`, `SpaceLensView.swift`, `CleanerView.swift`)**:
   - Added `workspaceBackStack` / `workspaceForwardStack` (`⌘[` / `⌘]` / `⌘0`), top workspace navigation toolbar, and `Quick Jump…` (`⌘/`) command palette.
   - Added clickable breadcrumbs, `Choose Folder…` (`NSOpenPanel`), `Go to Path`, and recursive `Include Subfolders` search (`SpaceAnalyzer.runRecursiveSearch` + Spotlight supplement) in Space Lens.
   - Rebuilt `CleanerView` browsing controls into an un-squished two-row strip and made routine reversible Quarantine moves 1-click without requiring typed `"ok"`.
5. **Route Sweep Overhaul (`RouteModels.swift`, `RoutesModel.swift`, `RoutesView.swift`)**:
   - Expanded `RouteDepth` to 5 presets (`Super Quick`, `Quick`, `Standard`, `Thorough`, `Deep`) so quick sweeps take ~1–5 minutes instead of 90 minutes, and defaulted Simple mode to 3 fast starter countries (`Turkey`, `United Arab Emirates`, `Germany`).
   - Preserved selections when switching between Simple and Advanced or between `One per city` and `Every datacenter`, added region filter pills (`Middle East`, `Europe`, `Americas`, `Asia-Pacific`), `1 / Country`, and a 3-level Country → City → Datacenter tree in Advanced mode.
6. **Hardcoded Definitive App Icon (`AppIcon.png`, `AppIcon.icns`, `AppDelegate.swift`, `script/generate_app_icon.sh`, `.github/workflows/review-ux.yml`)**:
   - Hardcoded the approved Liquid Glass octopus icon (`/Users/Morad/Desktop/6bc73989-4346-4b8d-bb5d-5f3b49745307.png`) as `Housekeeping/Resources/AppIcon.png` & `AppIcon.icns`, enforced `NSApp.applicationIconImage` on launch, and removed legacy icon scripts/assets (`badge.png`, `octopus_red.png`, `render_app_icon.swift`).
7. **Verification**:
   - `./script/typecheck.sh` (`-warnings-as-errors`) passed.
   - `python3 script/audit_ui_controls.py` passed (`0` inert controls across 137 Swift files).
   - `./script/test_safety.sh` passed (`381` assertions, including Space Lens breadcrumb & recursive search checks).
   - `python3 script/test_background_mcp.py` passed (`85` assertions).

## 2026-11-21 — Housekeeper 0.30.2 (63): Space Lens Real App & Folder Sizing, Apps Tab, Large-File Fix & Safe Trash

Universal bundle rebuilt (`./script/package_release.sh`), installed at `/Applications/Housekeeper.app`, and pushed to `origin/main` on `aghamorad/Housekeeper`.

What went into it:
1. **Fixed Broken Folder & App Sizing in Space Lens (`SpaceAnalyzer.swift`)**:
   - Replaced `loadFolder(path:)`'s `vals?.fileSize ?? 0` stub (which always returned `0` for folders and `.app` packages) with a fast, concurrent `TaskGroup` directory & package sizer (`measurePathBytes`) using `.totalFileAllocatedSizeKey` / `.totalFileSizeKey` / `.fileSizeKey`, skipping symlinks and virtual root mounts (`/System/Volumes/Data`, etc.), deduplicating hard links, and caching measured sizes in memory for instant Back/Forward navigation.
   - Fixed `findLargeFiles` so it stats and sorts all matching files > 100 MB *before* taking the top 100 (previously took `lines.prefix(50)` before sorting), with a bounded `FileManager` fallback if Spotlight returns empty.
   - Replaced `du -sk` in `startCategoryAnalysis()` with parallel `measurePathBytes` updates so each category card populates immediately as it finishes.
   - Added `canTrash(_:)` (protecting `/`, `/System`, `/Applications`, `~`, etc.) and `moveToTrash(_:)` with cache invalidation and volume refresh.
2. **Upgraded Space Lens UI (`SpaceLensView.swift`, `ContentView.swift`)**:
   - Added a dedicated **Apps** tab listing all installed `.app` bundles (`/Applications`, `/Applications/Utilities`, `~/Applications`) with real macOS icons, version badges, exact sizes, proportional usage bars, search filter, sort options, Reveal in Finder, Move to Trash (with confirmation), and 1-click **Uninstall with Leftovers**.
   - Added **Largest Apps** and **Largest Files (> 100 MB)** preview cards on the **Storage Lens** tab, proportional disk share bars on category cards, working search filters, real macOS file/folder icons, a Hidden Files toggle, and Refresh + Move to Trash controls in **Folder Explorer**.
   - Renamed the sidebar entry from `"Browse the Disk"` to `"Space Lens"` in `ContentView.swift` for consistency with Overview and the menu bar.
3. **Verification**:
   - `./script/typecheck.sh` (`-warnings-as-errors`) passed.
   - `python3 script/audit_ui_controls.py` passed (`0` inert controls across 137 Swift files).
   - `./script/test_safety.sh` passed (`379` assertions, including new `spaceAnalyzerTests` for `.app` bundle sizing, symlink deduplication, and protected-path trash guards).

## 2026-11-20 — Housekeeper 0.30.1 (62): Signature Burgundy + Zero-Idle-Drain UI Magic & Liquid Glass Octopus Icon Restored

Universal bundle rebuilt (`./script/package_release.sh`), installed at `/Applications/Housekeeper.app` (codesign verified, `0.0%` idle CPU), and pushed to `origin/main` on `aghamorad/Housekeeper`.

What went into it:
1. **Liquid Glass Octopus Dock Icon Restored & Bad Cartoon Icon Permanently Removed**:
   - Permanently removed `Housekeeping/Resources/BenignMonster/housekeeper_octopus_maid.png` and `housekeeper_octopus_maid_expressive.png` (copies preserved in `~/.Trash/`) so the 3D cartoon room icon can never re-enter builds.
   - Restored `script/render_app_icon.swift` to the pearlescent Liquid Glass squircle box renderer (curved glass reflection + subtle drop shadow + centered `mascot.png`) and updated `generate_app_icon.sh`, `package_release.sh`, `verify_release.py`, and `ContentView.swift` to use `Housekeeping/Resources/BenignMonster/mascot.png`.
   - Regenerated checked-in `Housekeeping/Resources/AppIcon.icns` and `Housekeeping/Resources/AppIcon.png` directly from `mascot.png`.
2. **Signature Burgundy Identity Preserved + Zero-Idle-Drain UI Magic**:
   - Restored Housekeeper's signature burgundy palette (`HousekeepingPalette` and `HousekeepingInk` + dark-aqua burgundy menu bar popover).
   - Added 100% event-driven animations (zero background timers, `0.0%` CPU parked, Reduce Motion respected):
     - Gliding burgundy-glass sidebar selection indicator (`matchedGeometryEffect` spring).
     - Smooth workspace screen crossfade & micro-slide transition.
     - Tactile hover chevron nudge, icon scale, spring-animated storage bar, and hover-tilting octopus mascot in `OverviewView`.
     - Event-driven burgundy Liquid-Glass `SpeedArcGauge` in `SpeedTestView` with logarithmic spring sweep as live Mbps ticks arrive.

## 2026-11-20 — Housekeeper 0.30.0 (61): Native macOS Interface Overhaul, Silent Menu-Bar Login Startup & Built-In Speed Test

Universal bundle rebuilt (`./script/package_release.sh`), installed at `/Applications/Housekeeper.app` (codesign verified, `0.0%` idle CPU), and pushed to `origin/main` on `aghamorad/Housekeeper`.

What went into it:
1. **Non-AI-Slop Native macOS Interface Overhaul (`RetroStyles.swift`, `ModernChrome.swift`, `OverviewView.swift`, `ContentView.swift`, `HousekeepingApp.swift`, `MenuBarPanel.swift`)**:
   - Replaced custom maroon/burgundy tinted window surfaces (`HousekeepingPalette`, `HousekeepingInk`) with adaptive native macOS semantic colors (`NSColor.windowBackgroundColor`, `NSColor.controlBackgroundColor`, `NSColor.separatorColor`, `Color.accentColor`).
   - Replaced tinted `LinearGradient` + `RadialGradient` window backdrop with native `NSVisualEffectView` (`.sidebar`, `.behindWindow`) in the sidebar and flat native `windowBackgroundColor` in the main pane.
   - Stripped gradient card fills, glossy borders, heavy drop shadows (`radius: 20`), sliding button sheen, and hover scale gimmicks from `HousekeepingCardChrome` and `HousekeepingButtonStyle`.
   - Switched main window from `.windowStyle(.hiddenTitleBar)` (`1320×840`, `minWidth: 1180`) to native `.windowStyle(.titleBar)` (`1080×720`, `minWidth: 940`).
   - Redesigned `OverviewView` from shadowed bento grids into clean macOS System Settings-style grouped lists with a calm header, one-line scope note, and flat native storage bar; updated `SidebarNavigationRow` to native `Color.accentColor` selection with white label.
   - Removed forced `.darkAqua` appearance on `NSPopover` in `StatusItemController` so the menu bar panel natively follows Light/Dark mode.
2. **Silent Menu-Bar-Only Startup at Login / Reboot (`AppDelegate.swift`, `StatusItemController.swift`, `LoginItem.swift`, `SettingsView.swift`)**:
   - Added `LaunchBehavior` detecting login/reboot launches via `--background` / `--menubar-only` flags, Apple Event `keyAELaunchedAsLogInItem` / `keyAELaunchedAsServiceItem`, and `NSApplication.launchIsDefaultUserInfoKey == false`.
   - Added `WindowOpener.shared.beginSilentLaunchSuppression()` so SwiftUI's initial `WindowGroup(id: "main")` window is suppressed (`orderOut(nil)`) on login launches while staying immediately reopenable from the menu bar or Dock.
   - Disabled `window.isRestorable = false` on normal windows so macOS Reboot/Resume never reopens the main window in full screen.
   - Updated `LoginItem.writeAgent()` to launch via `/usr/bin/open -g -a <app> --args --background`, and added the **Open in menu bar only at login** toggle (default ON) in Settings → Startup.
   - Set existing System Events login item `Housekeeping` (`/Applications/Housekeeper.app`) to `hidden: true`.
3. **Built-In Speed Test (`SpeedTestEngine.swift`, `SpeedTestView.swift`, `AppState.swift`, `ContentView.swift`, `OverviewView.swift`, `StatusItemController.swift`, `MenuBarPanel.swift`)**:
   - Added `SpeedTestEngine` supporting **Cloudflare Edge** (default: live streaming Mbps download, upload, 5-sample median ping & jitter, edge city/colo metadata, interface/VPN detection) and **Apple Network Quality** (`/usr/bin/networkQuality -c -M 15` with a hard 20-second watchdog timeout so it never hangs on throttled links).
   - Added `SpeedTestView` with live progress, 3-column monospaced readouts (Download / Upload / Ping), plain-English quality verdict, 1-click Copy Result, and persistent 12-run history.
   - Wired Speed Test into the **Network & Routes** sidebar section, Overview, Jobs menu, menu bar popover quick actions, and status item right-click menu.

## 2026-11-19 — Housekeeper: `models` CLI & Local `mcp` Stdio Server

Universal bundle rebuilt (`./script/package_release.sh`), installed at `/Applications/Housekeeper.app` (codesign verified), and CLI shim refreshed at `/Users/Morad/.local/bin/housekeeping` (`./script/install_cli.sh`).

What went into it:
1. **Added `models` CLI subcommands (`HousekeepingCLI.swift`)**:
   - `housekeeping models list [--json]`
   - `housekeeping models load <name-or-id>`
   - `housekeeping models unload [<name-or-id>]`
2. **Added local `mcp` stdio JSON-RPC 2.0 server (`housekeeping mcp`)**:
   - Exposes `list_models`, `load_model`, and `unload_model` over newline-delimited stdio.
   - Verified `initialize`, `tools/list`, and `tools/call` (`list_models`).
   - Registered `housekeeper` in `~/.gemini/settings.json`, `~/.hermes/config.yaml`, `~/.hermes/profiles/local/config.yaml`, and `~/.hermes/profiles/ps5/config.yaml`.

## 2026-11-19 — Housekeeper: MLX & Hermes Load/Unload Reliability Fix

Universal bundle packaged (`x86_64` and `arm64`, 52 universal Mach-O binaries, codesign verified) via `./script/package_release.sh`.
Installed and verified running at `/Applications/Housekeeper.app` (PID 27735); previous `/Applications/Housekeeper.app` moved to `~/.Trash`.

What went into it:
1. **Fixed `LocalModels.swift` MLX / Hermes Load & Unload**:
   - Added `isMLXServerReachable()` and `ensureMLXServerRunning()` to check `launchctl print gui/<uid>/com.morad.mlx-vlm-server`, `launchctl bootstrap` the plist if not yet loaded into `launchd`, `launchctl kickstart -k`, and poll `/v1/models` / `/v1/metrics` for up to 20 s (replacing the blind 2 s sleep).
   - Fixed `unloadHermes()` to surface non-200 HTTP errors when the MLX server is reachable instead of silently discarding status.
   - Updated `loadInMLX` and `loadInHermes` to use `warmupMLX(target:)` and report explicit HTTP/connection errors when loading fails.

## 2026-11-13 — Housekeeper 0.29.1 (60) SHIPPED: Route Sweeper Tri-Provider (Windscribe, Surfshark & ExpressVPN) & Permissions Doctor Audit

Universal bundle packaged (x86_64 and arm64, 52 universal Mach-O binaries, codesign verified).
Installed and verified running at `/Applications/Housekeeper.app` (0.0% CPU parked; PID 19713).
Old `/Applications/Housekeeper.app` moved to `~/.Trash`.
Noob's guide delivered to `~/Desktop/Housekeeper — a noob's guide.md`.

What went into it:
1. **Fixed Windscribe Route Sweeper Visibility & Login State**:
   - Resolved key lookup bug in `WindscribeProvider`: `windscribe-cli status` output uses keys `Login:` ("login"), `Connection:` ("connection"), `IP:` ("ip"), and `Internet:` ("internet"). Prior code looked for `login state`, `connect state`, and `public ip`, causing logged-in clients to falsely report as "signed out" and disabling route tests.
   - Fixed `tunnelState()` and `publicIP()` parsing to properly extract the current connection state and active public IP.
2. **Bundled & Multi-Tier Location Fallbacks**:
   - Fixed `script/package_release.sh` to stage `locations.json` into the universal application bundle (`Contents/Resources/locations.json`).
   - Enhanced `RoutePaths.bundledLocations` and `WindscribeProvider.loadLocations()` with multi-tier fallback resolution (Application Support cache, app bundle resource, and project fallback), auto-seeding `~/Library/Application Support/Housekeeping/locations.json` on initial launch.
3. **First-Class Surfshark Route Sweeper Integration**:
   - Added `ProviderKind.surfshark` to `RouteModels.swift` and implemented `SurfsharkProvider` in `RouteProviders.swift`.
   - Bundled 178+ global datacenter clusters (`surfshark_clusters.json`) across 100 countries.
   - Added native WireGuard, OpenVPN UDP, and OpenVPN TCP protocol options.
   - Added macOS `scutil --nc` network service probing and tunnel control for Surfshark ("Surfshark. WireGuard®").
4. **Client Selector in Simple Mode**:
   - Added Step 1: "Which VPN client?" segmented selector directly in Simple Mode alongside Advanced Mode so users can select between Windscribe, Surfshark, and ExpressVPN with one click.
   - Updated step badges (Step 1: Client, Step 2: Locations, Step 3: Depth, Step 4: Run).
5. **Unified List Update**:
   - Generalised the "Update List" button across providers so datacenter lists and country chips can be refreshed on demand.
6. **Forensic Codebase Audit & Stability Fixes**:
   - `PermissionsDoctorEngine.swift`: Capped recursive file enumeration over large repositories like `~/C3PO` (skipping `.git`, `node_modules`, `venv`, `.build`) to prevent UI freezes.
   - `PermissionsDoctorEngine.swift`: Fixed dead `vpnAppsRunning` check that previously passed an empty bundle ID `""` to `runningApplications(withBundleIdentifier:)` (always false), restoring live process inspection via `NSWorkspace.shared.runningApplications`.

## 2026-11-13 — Housekeeper 0.29.0 (59) SHIPPED: Unified Studios, Permissions Doctor, Route Export & Senior Ergonomics

Universal bundle packaged (x86_64 and arm64, 52 universal Mach-O binaries, codesign verified).
Installed and verified running at `/Applications/Housekeeper.app` (0.0% CPU parked; PID 84670).
Old `/Applications/Housekeeper.app` moved to `~/.Trash`.
Noob's guide delivered to `~/Desktop/Housekeeper — a noob's guide.md`.

What went into it:
1. **Unified Application Architecture ("Coalesced & Unified")**:
   - Dismantled the "windows inside windows inside windows" nested feel. RouteSweep, Bookbind, and MediaDock are now integrated seamlessly as native primary workspace screens.
   - Removed artificial frame caps (`minWidth: 1040, maxWidth: 1040`) and redundant back buttons that trapped tools in modal boxes.
   - Modernized MediaDock: when in modern skin mode, replaced the second 178 pt inner sidebar and back button with a clean segmented header (`Download | Setup | Cookies | Troubleshooting`), providing full single-window continuity while preserving retro mode.
2. **Permissions Doctor ("Fix Permissions")**:
   - Created `PermissionsDoctorEngine` auditing 5 vital system health vectors:
     - User directory file permissions (checks for root-owned files/folders in `~/.gemini`, `~/.config`, `~/.codex`, etc.).
     - Network proxy settings (detects lingering/dead HTTP/HTTPS/SOCKS proxies).
     - Lingering VPN tunnel interfaces (`utun*` without active processes).
     - Gatekeeper quarantine attributes (`com.apple.quarantine` on developer binaries in `~/C3PO` and `~/Tools`).
     - Broken launch agents (plist files pointing to non-existent binaries).
   - Created `PermissionsDoctorView` with 1-click automatic repair for safe issues, category filters, and friendly status feedback.
3. **RouteSweep Multi-Format Export**:
   - Added `RouteExporter` supporting instant 1-click export of verified route probe diagnostics to Markdown (`.md`), CSV (`.csv`), Plain Text (`.txt`), and clipboard copy.
   - Accessible from both the header bar and the bottom summary bar after running route checks.
4. **"What does Housekeeper Recommend?" Advisory**:
   - Built senior-friendly advisory cards for Permissions Doctor and Background Activity explaining why items matter and what action to take in plain human terms.
5. **75-Year-Old Rule Ergonomics (Universal Senior Ergonomics)**:
   - Eliminated the requirement to type "clean", "uninstall", or "QUARANTINE" in confirmation dialogs. Replaced with simple "ok" acceptance or 1-tap auto-fill buttons.
   - Added "Select Safe", "Select Shown", and "Untick All" bulk selection toolbar buttons across finding screens.
   - Elevated all tools out of the collapsed "Advanced Tools" disclosure group into 5 clear, un-minimized sidebar sections: System Care, Hardware & Vitals, Creative Studios, Network & Routes, Maintenance & AI.

## 2026-11-11 — Housekeeper: Official App & GitHub Rename, MLX & Hermes Live Load/Unload Overhaul

Repository and Application renamed to **Housekeeper** across GitHub, bundle metadata, and interface.
Live GitHub repo renamed to `aghamorad/Housekeeper`; git remote updated to `https://github.com/aghamorad/Housekeeper.git`.
Local symlink `/Users/Morad/C3PO/Housekeeper` created in working tree.
Universal bundle packaged (x86_64 and arm64, 52 universal Mach-O binaries, codesign verified).
Installed and verified running at `/Applications/Housekeeper.app` (0.0% CPU parked; PID 43728).
Old `/Applications/Housekeeping.app` moved to `~/.Trash`.
Noob's guide delivered to `~/Desktop/Housekeeper — a noob's guide.md`.

What went into it:
1. **Official App & GitHub Rename to Housekeeper**:
   - Renamed GitHub repository `aghamorad/Housekeeping` -> `aghamorad/Housekeeper` via GitHub API with automatic redirection.
   - Updated git remote `origin` to `https://github.com/aghamorad/Housekeeper.git`.
   - Updated `CFBundleDisplayName`, `CFBundleName`, and `CFBundleExecutable` to `Housekeeper` in `Info.plist`.
   - Updated `package_release.sh` to package `Housekeeper.app` and `Housekeeper-macOS-universal.zip`.
   - Updated `SelfUpdateChecker` (`repo = "Housekeeper"`, `slug = "aghamorad/Housekeeper"`, URL `https://github.com/aghamorad/Housekeeper`) and `SelfUpdateEngine` to verify and stage `Housekeeper.app` / `Housekeeper`.
   - Updated `HousekeepingCLI.swift` `--version` and `help` commands to output `Housekeeper`.
   - Updated window chrome titles (`ScreenChrome(title: "Housekeeper")`), Overview/Dashboard headers, and Settings/About view to `Housekeeper`.
   - Updated GitHub Actions workflows (`release.yml`, `universal-candidate.yml`).

2. **Local Models Section Overhaul (MLX & Hermes Live Load / Unload)**:
   - Eradicated false claim that "MLX has no universal process-level load/unload API".
   - Integrated live communication with MLX server on port 18434 (`mlx_vlm.server` / `com.morad.mlx-vlm-server` LaunchAgent):
     - `GET /v1/models` and `GET /v1/metrics`: detects active loaded model (`"loaded": true`) and memory residency (`peak_memory_gb`).
     - `POST /unload`: directly releases active model from Metal buffer RAM on demand.
     - `POST /v1/chat/completions`: automatically warms and loads selected models into GPU RAM.
   - For MLX LLMs (`~/.mlx-lm/models` and `~/Models/llm`):
     - Loaded model displays `IN MEMORY` badge, memory footprint, and an active `Unload` button.
     - Unloaded models feature an active `Load` button that safely unloads any current model (protecting against OOM on 16 GB machines), updates `~/.mlx-lm/models/current`, and triggers server warmup.
   - For Hermes (MLX) local models:
     - Shows live loaded/unloaded residency status and direct `Load` / `Unload` buttons.
   - For non-LLM models (speech, voice, image):
     - Replaced misleading "Not loadable" labels with informative "On demand" and "Cached files" badges explaining their respective runtimes (VoiceStudio, DeepSeek Harness, Draw Things).
   - Passed typecheck with `-warnings-as-errors` and all 375 safety assertions.

## 2026-11-11 — Housekeeping 0.28.6 (58) SHIPPED: Approved Octopus Mascot Collection & Monochrome Menu Bar Template

Tag `v0.28.6` on `22dc9b0`; commit pushed to `origin/main` and tag `v0.28.6` pushed to `aghamorad/Housekeeping`.
Universal bundle packaged (x86_64 and arm64, 52 universal Mach-O binaries, codesign verified).
Installed and verified running at `/Applications/Housekeeping.app` (0.0% CPU parked).
Noob's guide delivered to `~/Desktop/Housekeeping — a noob's guide.md`.

What went into it:
- Official Housekeeper Octopus Icon Collection integrated across all application screens:
  - Menu Bar: monochrome maid template icon (maid bonnet, round cut-out eyes, curled tentacles, sparkles) with native isTemplate dynamic light/dark tinting and optical padding (18x18pt / 36x36px @2x, 54x54px @3x, multi-res TIFF).
  - Main Dashboard (`OverviewView`): Mac cleaning octopus (MacBook + feather duster + spray bottle).
  - Clean Up (`CleanerView`, `CleanupView`): Clutter-cleaning octopus (black rubbish bag with trash symbol).
  - Background Activity (`BackgroundActivityView`): System maintenance octopus (computer components, gear, broom).
  - Cooling & Fans (`FanControlView`): Vacuuming octopus beside functional hardware fan controls.
  - App Updates & Utilities (`SelfUpdateView`, `AppRepairView`): System maintenance octopus.
  - About Housekeeper (`SettingsView`): Original transparent housekeeper mascot (`mascot.png`).
  - Menu Bar Popover Header (`MenuBarPanel`): Compact Mac cleaning octopus.
  - Scanning Banner (`HousekeeperScanningBanner`): Animated floating mascot with reassuring breathing aura.
- Preserved official full-colour squircle macOS application icon (`AppIcon.icns`).
- Embedded base64 canonical template into `HousekeeperMascot.swift` for instant zero-IO rendering.
- Passed typecheck with -warnings-as-errors and all 375 safety test assertions.

## 2026-11-10 — Housekeeping 0.28.2 (54) SHIPPED: Codex's canonical octopus in the menu bar

Published latest stable: https://github.com/aghamorad/Housekeeping/releases/tag/v0.28.2
Not a prerelease. Tag `v0.28.2` on `16da92766f85aa75f1ba95cd7dfa23e1cc25ab59`; release workflow
run 42692848331 green; asset Housekeeping-macOS-universal.zip 162818026 bytes, SHA-256
`1e6c68eaa3cc8460dc6866a9b3c6ec5009e55abd7ace350f94b0c4e4641cb9a7` (matches SHA256SUMS.txt).

Why: Codex's icon work lived in open PR #1 ("Use the canonical maid-octopus template in the
menu bar") and was never merged, so releases carried the older menu-bar mark. This release
integrates the canonical icon from that PR directly:
- `HousekeeperMascot.canonicalMenuBarTemplate` embeds the 144 px alpha-mask PNG (116 base64
  chunks, 13,868 chars) so no Xcode resource registration or loose file can lose it; the
  original dark artwork is the tintable foreground and white cap/apron/details are cut-outs.
- `loadMenuBarTemplate()` returns it first at 18 pt with `isTemplate = true`, then keeps the
  previous bundle/dev-file fallbacks. Breathing animation, Reduce Motion and the
  accessibility label are unchanged.
- PR #1 was closed as superseded with a comment explaining the icon-only integration (its
  StatusItemController predates the 0.28.x health-alert and streaming changes).
Verified: embedded base64 decodes in a standalone AppKit probe to a 144×144 template image
and renders as an 18 pt template; 375 safety + 85 background/MCP assertions, static UI audit,
warnings-as-errors typecheck and Xcode build pass; universal package verifies (52 universal
Mach-Os, signature, stamped commit, Bookbind manifest); packaged CLI 0.28.2 (54) on arm64 and
under Rosetta. Downloaded the published asset fresh, checksum matched, verified and installed
at /Applications/Housekeeping.app (binary SHA-256
`e85533d8da43c6fff678c3d719dfe358ef814254435fd0511c004edc4800d625`), launched (PID 18808),
release published Latest. The 0.28.2 local test build was backed up to
`/Users/Morad/.Trash/Housekeeping-0.28.2-local-test-before-published-20261110-001143.app`.
Rollback targets: `~/.Trash/Housekeeping-0.28.0-before-0.28.1-20261109-225426.app` (0.28.0) or
re-download 0.28.1 from its GitHub release; the 0.28.1 published app itself was replaced in
place during the 0.28.2 test install and is not in the Trash.
Also refreshed LaunchServices registration (`lsregister -f`) and touched the app so Finder and
the Dock pick up the current bundle icon.

Limits: macOS places status items in the menu-bar overflow when the bar is full (this Mac runs
several menu-bar apps); the icon is correct and the system decides visibility without expanding
the overflow chevron. Intel verified through Rosetta only; the build is ad-hoc signed.

## 2026-11-09 — Housekeeping 0.28.1 (53) SHIPPED: living controls and a smarter, streaming Housekeeper

Published latest stable: https://github.com/aghamorad/Housekeeping/releases/tag/v0.28.1
Not a prerelease. Tag `v0.28.1` on `0cd347697ae59b512957ad773bd1b833953934c0`; release workflow
run 42686342083 green; asset Housekeeping-macOS-universal.zip 162789932 bytes, SHA-256
`2b214bbe0961aeb16e3cd8d81093f760fc8b8c66d6084419583a0ae1139e9eb4` (matches SHA256SUMS.txt).

What went into it (commits f0977b6, 6465500, f97828c, 0cd3476):
- Buttons/controls: `HousekeepingButtonStyle`, `RailButtonStyle`, `HousekeepingPressableStyle`
  add spring press travel, hover lift/glow, a travelling sheen and a trackpad tick; applied to
  themed buttons, rail buttons, sidebar rows, dashboard action cards and utility tiles.
  State-driven only, Reduce Motion respected, idle cost unchanged.
- Chat streaming: `AppleHousekeeper.stream` (FoundationModels `streamResponse`) and
  `LlamaServer.stream` (SSE `stream: true`) drive a new `Housekeeper.liveAnswer`; the panel
  shows "Thinking…" only until the first word, renders the answer live, keeps the partial
  answer if stopped, offers Copy on every answer and Simpler / What next? / Example chips.
- Prompt rewrite: warm, concrete, general-purpose; still forbids invented files/actions;
  names the real tool screens so a small model cannot invent features.
- Fixed general questions being hijacked: folder evidence now requires an explicit path, a
  named folder plus a folder noun, a distinctive name, or a focused "this folder" reference
  ("What is 17 times 23?" used to answer with folders named 23). Regression assertion added.
- Fixed general questions being buried in app status: app context is only sent when the
  question is about this Mac/Housekeeping or the chat is open about a folder; Mac questions
  get a volume reading taken at question time (older Disk Browser snapshots are labelled
  dated).
- Build scripts resolve the physical checkout path (`pwd -P`), fixing intermittent module
  cache collisions when the tree is opened through the C3PO symlink.

Verified locally before tagging: 375 safety assertions (incl. folder-hijack regression),
85 background/MCP, static UI audit, warnings-as-errors typecheck, Xcode build, universal
package (52 universal Mach-Os, signature, source stamp), headless model probe (first token
1.7-3.3 s, full 3.7-6.7 s on the Apple system model), live GUI pass on macOS 27.2/M1 Pro:
general internet question answered on topic without app noise, "What can you do?" returns
the exact tool list, disk-space question answers with a fresh 247.7 GB reading, streaming
visible, follow-up chips and copy rendered, buttons/layout unchanged otherwise.
Post-download verification of the published asset: signature OK, version 0.28.1 (53),
stamped commit equals tag, 52 universal Mach-Os, Bookbind manifest OK, CLI 0.28.1 on arm64
and Rosetta. Installed that exact app at /Applications/Housekeeping.app (binary SHA-256
`e1c4ebf594b5f41dbbf78ff45c567a24f541a1e4e4de132a43075c1a4ca7e29d`), launched it (PID
11909 at verification). Previous local test build backed up to
`/Users/Morad/.Trash/Housekeeping-0.28.1-local-test-before-published-20261109-234033.app`;
the 0.28.0 app is at
`/Users/Morad/.Trash/Housekeeping-0.28.0-before-0.28.1-20261109-225426.app`.

Limits recorded in the notes: Intel via Rosetta only; ad-hoc signed, not notarized; Stop's
partial-answer path not clicked by the automation (code/cancellation reviewed); the Apple
system model is small — the downloadable Qwen/Gemma options remain the better choice for
harder reasoning.

Build evidence: `.build/dist-0.28.1-v2` (last local package), `.build/release-v0.28.1`
(downloaded asset), `.build/release-v0.28.1-check` (extracted verified bundle). No local
service was stopped.

## 2026-11-09 — Housekeeping 0.28.0 (52) SHIPPED: released, verified, installed

Published latest stable: https://github.com/aghamorad/Housekeeping/releases/tag/v0.28.0
(Draft created, release workflow built it, assets verified from a fresh download, then
published with the Latest badge. Not a prerelease.)

Source: PR #5 `release-candidate/universal-ux-20261109` was marked ready and merged as
`3bbe7dc8e676d368f6ec920e8f9241010087ceea`; tag `v0.28.0` on that commit. The branch
carried five local fix commits on top of Codex's candidate:
- `8dc1d54` separate panel/health CPU baselines, honest Refresh Health Status (can clear a
  stale warning), uninstall copy now says related data starts excluded, Quarantine manifest
  reads moved off the main thread and once per activation, hidden-selection clearing is
  announced, scan notes restored on the Clean Up status line, first-party answers match
  intent (and are not written into model history), accessible menu-bar health label.
- `09b632f` + `8b3e428` the clearing notice survives typing and reports the cumulative
  number cleared, not just the last keystroke.
- `a735dca` CHANGELOG 0.28.0 and RELEASE_NOTES_v0.28.0.md.

Release workflow run 42676285784 succeeded in 10m18s (checkout → target checks → base
input restore → universal Bookbind runtime build → 373 safety + 85 MCP assertions →
universal package → ZIP/provider verification → asset upload). GitHub Actions artifact:
Housekeeping-macOS-universal.zip 162729709 bytes; SHA-256
4f8cc7a76bd5488a338f86b6569a7375ab665172ae39c2b2a54705490a65fd0e (matches SHA256SUMS.txt
attached to the release).

Published asset independently downloaded, checksum-checked, extracted, and verified:
codesign --deep --strict OK; 52 universal Mach-O files with no external absolute
libraries; stamped `HousekeepingSourceCommit` equals tag commit; Bookbind runtime manifest
and source comparisons pass; `lipo` x86_64 + arm64; packaged CLI reports 0.28.0 (52) on
arm64 and under `arch -x86_64`; `where --json` parses; bundled llama-server runs on both
slices. Installed that exact app at /Applications/Housekeeping.app (binary SHA-256
`e88abfd7c632c74b2c0645fd15d2db6efb3fe026c01b59fb3a2676fdea50aea1`), launched it
(PID 87509 at verification), and its UI reads 0.28.0 with "Made by Morad". Previous app
backed up to
`/Users/Morad/.Trash/Housekeeping-0.27.1-before-0.28.0-20261109-222405.app`.

GUI acceptance pass run live on macOS 27.2 / M1 Pro before tagging: every sidebar tool and
the Advanced Tools entries opened their own screen; Clean Up showed a completed scan and
scoped bulk selection; the review sheet listed exact paths; the uninstaller showed related
data excluded by default with "0 of 2 related files included" and exact-path review; a
search that hid selections showed "127 selected apps are hidden by the current search or
filter and were cleared"; Quarantine refreshed off the main thread; Local Models showed
model-on-disk versus runtime-resident wording; the assistant returned the tool list for
"What can you do?" and routed "What can you do about a full disk?" to the model; the
menu-bar panel opened with the octopus, rooms, processes and the accessibility label
"Housekeeping menu bar item: no sustained CPU or thermal warning"; quit + reopen produced
exactly one window.

Known limits recorded in the release notes: Intel verified through Rosetta on Apple
Silicon only; ad-hoc signature, not notarized; no live Ollama/LM Studio model load/unload
exercise; a status item's right-click menu is not enumerable by automation before a real
right-click, so those menu items were not clicked in this pass.

Local build evidence stays under `.build/`: worktree `rc-0.28` (branch + fix commits),
`dist-0.28-final2` (last local package), `release-v0.28.0` (downloaded assets) and
`release-v0.28.0-check` (extracted verified bundle). No local service was stopped.

## 2026-11-09 — Release candidate 0.28.0 (52) tested locally; test pass that led to the release above

Codex made the update through GitHub only (PR #5, draft, branch
`release-candidate/universal-ux-20261109` at `c676e52353e325c5a0bc3c0050241ebb2a160e0a`,
base `main` 2f5927d). It integrates PR #2 (model/menu-bar reliability) and PR #4
(cleanup/quarantine UX, mascot icon) and says it needs local testing. DeepSeek Harness
ran every gate that does not need a visible desktop.

Verified locally on 2026-11-09 (macOS 27.2, Xcode 27.2, M1 Pro; worktree
`Housekeeping/.build/rc-0.28`, which lives on the SanDisk volume via the C3PO symlink):
- Safety suite: 372 assertions pass (`script/test_safety.sh`).
- Background/fake-MCP: 85 assertions pass (`script/test_background_mcp.py`).
- UI no-op audit: clean, 161 buttons / 186 ThemeButtons over 131 sources
  (`script/audit_ui_controls.py`; new on this branch).
- `script/typecheck.sh` passes warnings-as-errors; `xcodebuild` Debug build succeeds.
- Mascot icon renderer passes: 1024 PNG, 16–512 iconset, two Icon Composer layers;
  legible at 32 px; packaged AppIcon.icns differs from the legacy source icon.
- Universal package built with `script/package_release.sh`: 52 universal Mach-O files,
  no external absolute libraries, ad-hoc signature verifies, stamped source commit
  matches `c676e52`, version 0.28.0 (52).
- Packaged CLI on both slices: `--version`, `help`, `where --json` under arm64 and
  under `arch -x86_64` (Rosetta). Bundled `llama-server --version` runs on both slices.
- Bookbind runtime inside the package passes on arm64 and x86_64: frozen server, static
  page, scan, transcode, AAC copy, chapters, tags, restore (script/test_bookbind_runtime.py).
- Read-only CLI on the packaged app: `scan --quick --json` (687 items) and
  `clean --json` both exit 0.
- Idle sample, 10 min, window open with the screen locked: CPU 0.0% throughout,
  RSS averaging 64.9 MB (range 18–143 MB), no crash reports.
- Artifact: `.build/rc-0.28/.build/dist-0.28/Housekeeping-macOS-universal.zip`
  (154 MB, SHA-256 `3d962ba963c4a5b34d6dcff61c96322f130bba60f69f010d342c949300931296`)
  plus `SHA256SUMS.txt`; extracted check bundle in `.build/check-0.28`.

Code review of the diff found real defects that the automated suites cannot see:
1. HIGH `Sources/MenuBar/SystemVitals.swift:391` (+`:176`) — `healthTick()` and the 1 s
   panel sampler share one `previousCPU` baseline. With the panel open the CPU headline
   becomes a 15 s average, and three unrelated ~1 s spikes 15 s apart can latch a false
   "Sustained high CPU load" alert. Separate baselines needed.
2. HIGH `Sources/MenuBar/StatusItemController.swift:517` — "Refresh Health Status" makes
   one sample, but CPU alerts need 3 high samples and warnings clear only after 2 clean
   samples, so the menu item usually cannot change what it shows.
3. MEDIUM `Sources/Cleaner/CleanerModel.swift:296,322,375` and
   `Sources/Cleaner/CleanerModels.swift:79` — copy still says related files are
   "included by default" and tells the user to "uncheck anything you want to keep",
   while the branch now excludes related data by default. The uninstall confirmation can
   read "The application and 0 included related items".
4. MEDIUM `Sources/UI/QuarantineView.swift:141` — every `didBecomeActive` reloads
   Quarantine manifests and transaction history synchronously on the main thread;
   duplicate of `onAppear`, scales with Quarantine size.
5. MEDIUM `Sources/UI/UninstallerModernView.swift:23,27,157` — changing search or filter
   silently drops selections that scrolled out of view, with no "outside this view"
   count (Clean Up does show one).
6. LOW `Sources/UI/CleanerView.swift:766` — the scan-notes branch was dropped from the
   status line; unreadable-folder notes now exist only inside Scan Details.
7. LOW `Sources/Housekeeper/Housekeeper.swift:277` — canned `readOnlyAnswer` matches run
   before the model check, so substring hits ("What can you do about a full disk?") get
   the generic tool answer even with a model loaded.
8. LOW `Sources/MenuBar/StatusItemController.swift:305` — the alert "!" has a tooltip
   only; no accessibility label/value.

Not verified, blocked or out of reach on this run: the GUI acceptance matrix (the Mac's
screen was locked — `CGSSessionScreenIsLocked=Yes` — so no window could be focused or
clicked), physical Intel hardware, live Ollama/LM Studio model load/unload, window-closed
idle energy, VoiceOver/keyboard navigation, Gatekeeper download experience, clean
install/rollback on a second Mac.

State: the candidate was not merged, tagged, released or installed; only this handoff
record was committed to `main` (414478e). The candidate build remains in `.build` only;
`/Applications/Housekeeping.app` is still 0.27.1 (51) and was relaunched after the test
(the test candidate itself was quit). Next: unlock the screen and run the GUI matrix;
decide fixes for defects 1–3 before any v0.28.0 release.

## Completed — 2026-11-08 — Housekeeping 0.27.1 (51), fully universal release

Codex; user requested a GitHub release explaining the uninstall fixes and then
required every bundled executable/library to support Intel and Apple Silicon.
Published latest stable: https://github.com/aghamorad/Housekeeping/releases/tag/v0.27.1
Release source/tag: d18c742343db5e16769da758a0c289d29277969b, v0.27.1.
Uninstaller implementation commit: 3becf47537b40048ecf093c9443c5c10d71f37ea.
main and both tags were pushed. The superseded empty v0.27.0 draft was deleted;
its historical source tag remains. No published v0.27.0 binary release exists.

Delivered: scoped macOS administrator recovery for app bundles, useful failure
reports, apps plus matched related files reviewed/default-included together,
app-before-data safety, shared animated removal workspace and durable results,
Quarantine search/batch restore/delete/empty. Full details in
RELEASE_NOTES_v0.27.1.md and CHANGELOG.md; earlier implementation evidence below.

Universal fix: Bookbind's launcher no longer excludes Intel. Versioned Bookbind
1.5.2 source/static is in Runtime/Bookbind. Project-local extracted, notarized
python.org 3.15.2 plus PyInstaller 6.22.3 builds a real universal2 onedir runtime;
all Python extensions/libraries and the bootloader contain both architectures.
FFmpeg/FFprobe 9.0 combine checksum-pinned original arm64 codecs with Evermeet
Intel static builds. CI bootstrap uses checksum-verified 0.26.8 media inputs;
the old frozen engine/Python is never reused. All 52 native files in the final
app contain arm64 + x86_64, use system/relative libraries and meet macOS 13.
Packaging rejects thin native files, external absolute dependencies and stale
engine source manifests. One universal download replaces architecture choices.
Runtime build/reuse instructions and third-party notices: Runtime/README.md.

Published assets (uploaded, downloaded fresh, checksum checked and extracted):
- Housekeeping-macOS-universal.zip — 160986148 bytes; SHA-256
  babd71593a166d1aa30a190673d726ad53988dd5c2abeb280d7f2dec27dc82f4
- SHA256SUMS.txt — 99 bytes.
GitHub /releases/latest confirms v0.27.1, draft=false and prerelease=false.
Public page independently read back with explanatory notes and Latest badge.

Validation: 358 safety assertions + 85 background/MCP assertions; no warnings.
Both optimized GUI architecture compilations pass with warnings-as-errors.
Native + Intel/Rosetta runtime execution passed actual frozen-engine health,
static UI, scan, transcode, AAC copy, chapter/tag checks and restoration of the
generated originals with matching hashes. Repeated on the packaged ZIP and on
the freshly downloaded GitHub ZIP. Both Housekeeping CLI slices report 0.27.1
(51). llama-server --version runs for both architecture requests. Deep strict
signatures, exact tagged source SHA, input fingerprint and all native slices
verified by script/verify_release.py. Intel execution is through Rosetta on this
Apple Silicon Mac, not a physical Intel Mac test.

Evidence: .build/release-v0.27.1-{package.log,check.log,check/validation.json,
download-check.log,download-check/validation.json,installation.json}; runtime
build/smoke/safety/MCP evidence under .build/universal-runtimes/. Canonical release
artifact .build/release-v0.27.1; published/downloaded copy
.build/release-v0.27.1-download. Earlier 0.27.0 packages are superseded.

Installed the exact verified downloaded app at /Applications/Housekeeping.app;
strict signature, whole-bundle content comparison and CLI version pass. Binary
SHA-256: 53dcd7171651dc27badb24dabd4c7f7f3033337f331b95d1bb073bdf71923389.
Old app backup: /Users/Morad/.Trash/Housekeeping-0.27.0-before-0.27.1-20261108-004224.app
Running Housekeeping PID 8150 stayed alive; no local service was stopped or
restarted. Visible Quarantine manifest count/digest match before/after (0 at the
checked root). Desktop guide updated with release/download, controls, verified
limits and the actual backup: /Users/Morad/Desktop/Housekeeping — a noob's guide.md.

User action: finish any existing media jobs, then Quit/reopen Housekeeping to
load the installed build. Live uninstall clicks, animation timing and the real
administrator prompt remain unverified because the native UI bridge could not
read the window; the prior static fixtures are not live interaction checks.
No real app or existing Quarantine item was removed as a test. No task work remains.

## Current work — 2026-11-07 — 0.27.0 (50): Animated uninstaller installed locally

Status: implementation, fixture validation, packaging and installation complete.
Updated 2026-11-07 23:57 +0330, Codex.
Project `/Volumes/SanDisk-AI/Apps & Games/Housekeeping`, main at `3b5f636`.
All session changes remain local/uncommitted and unpublished. No branch, commit,
push, tag or release was created. No real user app was removed for testing.

User's latest request: a proper uninstaller with animations while removing apps,
comparable in polish to CleanMyMac or Mole. Builds on the 0.26.9 work below.

Delivered:
- Both uninstall entry points show the shared `UI/UninstallActivityView.swift`:
  retained app icons, file-transfer animation, real item counts/progress ring,
  permission status, per-app/per-file outcomes and a persistent summary.
- The engine awaits UI progress before starting authorization, and emits successful
  item outcomes only after the recovery manifest is saved. Preflight refusals,
  app-before-data dependencies, canceled permission requests and partial failures
  remain visible. Interrupted reports retain recorded successes.
- Failed app rows expand with reasons and Finder actions. Results distinguish
  removed apps, removed related items and storage held in Quarantine. Restore/
  review access and Back to Apps remain available after completion.
- Review includes live counts/size, category labels, Include All and Keep All
  Related Files. Open apps offer a normal quit request. Removed apps disappear
  from the browser immediately; rescanning remains visible before another choice.
- Animation follows actual work without fake delays or copied-byte estimates.
  Existing window visibility tracking stops it when covered, minimized, hidden,
  inactive, waiting for permission, finished or Reduce Motion is on. No persistent
  animation timer was added. Actual idle performance has not been measured in the
  newly installed executable because the old process was deliberately left running.
- Legacy cleanup totals deduplicate candidate/app-leftover paths; interrupted
  operations no longer claim that nothing was moved.

Verified:
- 358 safety assertions pass without warnings. Fixtures check durable recovery
  visibility during success callbacks, ordered app-before-data progress,
  permission-before-helper, partial/interrupted summaries, and the prior 0.26.9
  protection/authorization/bulk-Quarantine cases.
  Log `.build/uninstall-experience-safety.log`.
- GUI typecheck and both optimized architecture compilations pass with warnings
  treated as errors. Final build log `.build/uninstall-experience-package-final.log`.
- Eight offscreen SwiftUI PNG fixtures rendered (removal, permission, completion,
  interruption in both themes) in `.build/uninstall-previews/`. Inspected modern
  removal/completion and Classic interruption layouts. The fixture process uses
  fake plans only and never invokes the cleanup engine or controls the live app.
- All three final archives were extracted and checked for version/build,
  strict deep signatures, expected app/runtime architectures, working bundled
  ffmpeg/ffprobe, Bookbind engine matching 1.5.2, and a source fingerprint matching
  the final source tree. `.build/uninstall-experience-validation.json` and
  `.build/uninstall-experience-artifact-check.log` record the checks.
- Installed `/Applications/Housekeeping.app` answers `Housekeeping 0.27.0 (build 50)`;
  its signature verifies and binary hash matches the final packaged app:
  `2984d496dc75650be54b0bddad134fa24f665b50975c86a996d57ad68c6b021e`.
- Installation preserved the running process/jobs. Recorded Quarantine manifest
  count/hash matched before/after (0 manifests at that visible root).
  `.build/uninstall-experience-installation.json` has the receipt.

Final artifacts: `.build/uninstaller-0.27.0-final/` (.app, three ZIPs, SHA256SUMS).
The first `.build/uninstaller-0.27.0` package is superseded by a final browser-refresh
fix; do not install/deliver it. Verifier/installer helpers:
`.build/verify_uninstall_experience.py`, `.build/install_uninstall_experience.py`.
Backup: `/Users/Morad/.Trash/Housekeeping-0.26.9-before-0.27.0-20261107-235633.app`.
Guide `/Users/Morad/Desktop/Housekeeping — a noob's guide.md` now describes 0.27.0,
review/quit/progress/results, bulk Quarantine, recovery and the verified limits.

Limits / user action: the native bridge still returns "The observed macOS window
disappeared" (normal/explicit-window reads), so live clicks, animation timing and
the actual administrator dialog remain unverified. Static rendering and fixture
tests are not an end-to-end live uninstall. Quit and reopen Housekeeping after
current Bookbind/MediaDock jobs finish to load the installed update.

Reusable constraints: report progress only after the durable state transition;
await UI authorization status before a blocking helper; retain icons before moving
bundles; use shared presentation/reducers for multiple removal entry points;
keep animation gated by per-window visibility and actual operation state.

## Current work — 2026-11-07 — 0.26.9 (49): Uninstaller and bulk Quarantine installed locally

Status: implementation, fixture validation and local installation complete.
Updated 2026-11-07 23:23 +0330, Codex.
Project `/Volumes/SanDisk-AI/Apps & Games/Housekeeping`; main remains at
`3b5f636`, with these changes uncommitted and unpublished. Current developer
instructions prohibit commits/pushes without an explicit request. No branch,
tag, release, remote change, or user-app cleanup was performed.

Objective: fix the wonky uninstall permission flow, include leftovers with an
app, and end one-at-a-time Quarantine management. Vinegar was already deleted
by hand before this task; it was not used as a test target.

Delivered:
- Both uninstall interfaces use CleanupEngine.uninstall with explicitRemoval;
  the dedicated screen previously used sweep intent and silently discarded errors.
- Matched related files start included and can be unchecked in exact-path review.
  Leave Alone is honored in both interfaces and the engine. Shared exact matches
  and parent folders containing another installed app's data are excluded.
- The app moves before its related files. Running, missing, protected, Apple or
  failed apps leave their related data untouched. Actual results and failures show.
- Permission recovery is restricted to validated third-party app bundles and
  their recorded Quarantine copies. A bounded macOS administrator request runs
  Foundation through an argument-encoded JXA command; restore and permanent delete
  use the same recovery. No ownership/access permissions are rewritten. One
  canceled/failed request suppresses further prompts in that batch.
- Quarantine has search, batch selection, Select All Shown, Clear Selection,
  bulk restore, Delete Selected and Empty Quarantine. Confirmation captures the
  reviewed entries and shows count/size. Bulk filesystem work runs off the UI
  actor. Failed items remain waiting. History restore now reports partial failures
  and prevents overlapping actions in that view.

Verified:
- 347 assertions pass (29 new), log `.build/uninstaller-safety.log`.
- GUI typecheck with warnings-as-errors passes, `.build/uninstaller-typecheck.log`.
- Both optimized architecture builds and universal packaging pass. All three ZIPs
  were extracted and checked for version/build, strict deep signatures, app/runtime
  architectures, working ffmpeg/ffprobe, and BookbindServer matching engine 1.5.2.
  The universal extracted binary also answers --version and matches the installed
  binary. Evidence `.build/uninstaller-validation.json` and artifact-check log.
- Fixtures exercise app+settings in one transaction, authorization success/cancel
  and canceled batches, permission recovery on restore/purge, no broad elevation
  for related data, missing/protected/Apple refusals, shared parent folders,
  multi-app deletion, bulk restoration collisions, and both single/bulk review
  defaults. The actual filesystem command was run without elevation against
  quotes/newlines/shell metacharacters. No real administrator prompt was exercised.
- Installed `/Applications/Housekeeping.app` is 0.26.9 (49), signature verifies,
  and its binary hash equals the packaged build. Installation did not stop the
  running 0.26.8 process or its services. Quit and reopen after current jobs finish.
- Old app backup: `/Users/Morad/.Trash/Housekeeping-0.26.8-before-0.26.9-20261107-232200.app`.
  Installation details: `.build/uninstaller-installation.json`.

Artifacts: `.build/uninstaller-0.26.9/` contains the .app, three ZIPs and
SHA256SUMS.txt. Package script now uses a fresh compiler cache per run (the old
cache caused a duplicate-module crash), preserves generated work in Trash, and
records base commit/input digest while omitting a false published-commit stamp
for a modified source tree. The updater will therefore show unknown source status
for this local build rather than claiming it equals the public commit.

Guide: `/Users/Morad/Desktop/Housekeeping — a noob's guide.md` updated, with
new actions, recovery, backup, and instructions not to rerun the old hkfix installer.

Limits / next action: the native computer-use bridge lists the running app but
both normal and explicit-window reads return "The observed macOS window
disappeared". No alternate UI mechanism was used. Visual layout/click verification
and an actual administrator prompt remain unverified. The new executable loads
on the user's next quit/reopen. No real user app or Quarantine item was removed
to test the update. Publication requires an explicit user request.

Reusable engineering constraints: route every uninstall surface through the same
intent-aware engine; make related-data moves depend on successful app moves;
exclude overlapping ownership as well as identical paths; preserve failed items
and cancellation as partial results; test the actual privilege-command encoding
without elevating fixture tests; bind confirmation to a reviewed batch snapshot.

## Current work — 2026-11-07 — 0.26.8 (48): Bookbind binds, menu bar answers

Objective: Bookbind sat on "Waiting for the engine", and the menu bar door and
quit were unreliable.

Root cause, engine: `Bookbind/app.py`'s `worker()` held the global `JOBS_LOCK`
around the whole `run_job`, so `/api/jobs` blocked behind ffmpeg and the page
never left its `queued` stage. Fixed by taking the lock only to claim the job.
`tests/test_job_queue.py` holds a job open and asserts the table stays readable;
it fails on the old code and passes on the new.

Root cause, shipped binary: Housekeeping ran the frozen
`Contents/Resources/Bookbind/bin/BookbindServer`, which was cut 29 October and
carried the same lock bug. `Bookbind/build/repack_server.py` replaces the `app`
entry in the PyInstaller archive, rewrites the table of contents, drops the old
signature command and pads the file back to its `__LINKEDIT` length; then
`codesign --force --sign -`. The rebuilt engine is in `Bookbind/bin/` and in the
0.26.8 bundle. `package_release.sh` now prefers the checkout's `bin` over
`/Applications/Bookbind.app`, which is how the stale engine got shipped.

Stale adoption: `BookbindEngine.boot()` used to adopt any server answering
`/api/home` on 8765–8774. It now checks `/api/health` (new endpoint: version,
pid, parent), adopts only the same version, clears an orphan whose parent died,
and otherwise starts its own. A four-second watchdog turns a dead engine into a
clear failure with Try Again.

Menu bar: `showPanel()` now shows the popover before `SystemVitals.start()` and
the layout measurement, both of which walk every process. `WindowOpener` orders
a closed-but-retained main window front before falling back to `openWindow`.
Quit waits 1.2 s for the housekeeper runtime and the phone helper, then kills.

Verified: GUI typecheck with `-warnings-as-errors` passes; 318 safety assertions
pass; the Bookbind queue test passes; the rebuilt server loads the patched
`app.py` (reaches `server_bind`); universal 0.26.8 package built and
`codesign --verify --deep --strict` passes.

Completed 2026-11-07 with full disk access. The installer copied the source into
both SanDisk-AI projects, installed the app, and pushed both repositories.
Fresh packages were then built from the pushed commit:

- Housekeeping 0.26.8 (48), source `c0bb49c`, released at
  https://github.com/aghamorad/Housekeeping/releases/tag/v0.26.8 with arm64,
  x86_64, universal and SHA256SUMS assets.
- Bookbind 1.5.2, source `1619b70`, released at
  https://github.com/aghamorad/bookbind/releases/tag/v1.5.2; CI passed.

The exact package from the Housekeeping release is now installed in
`/Applications`, with `HousekeepingSourceCommit` set to `c0bb49c`. Its strict
code signature verifies and its bundled engine hash matches Bookbind's.

Live GUI check on the installed release: the first menu bar click opens the
panel in 142 ms; "Open App" brings back a window closed moments before; Quit
exits in under two seconds with the panel open. The engine A/B was conclusive:
1.5.1 spent 4.2 s answering the first progress poll and never showed `encoding`;
1.5.2 answered in 1–2 ms and reported `encoding` during ffmpeg. Both the
Bookbind release zip and Housekeeping's downloaded copy completed a real
three-track merge with duration, chapter, decode and tag checks all passing.

The desktop guide still explains the installer under `.work/hkfix`; future
installs can be done from that folder. No unresolved app defect is known.

The queue test needs no audio stack: it supplies a `mutagen` stub when the
module is absent. Passing on `app.py` 1.5.2 and failing on the 1.5.1 copy from
`git show HEAD:app.py` was re-confirmed on 2026-11-07.

## Current work — 2026-11-06 — 0.26.7 (47) released

Shipped: v0.26.7 with three builds (arm64, universal, x86_64) at
https://github.com/aghamorad/Housekeeping/releases/tag/v0.26.7

- `RebuildCost` on every candidate: `.instant` or `.reDownload(why)`. A table in
  `CleanerScanner.rebuildCost` names the package stores (npm, gradle, uv, pip,
  npx, cargo, maven, brew, codex-runtimes, the updater cache). Rows carry a
  Re-download tag, the confirmation sheet totals the GB and warns about throttled
  connections, and the status line counts them.
- New CLI verb `housekeeping clean [--json]` — Clean Up, read only, with the same
  shelf grouping and the same warnings. The shim at `~/.local/bin/housekeeping`
  is installed and points at the app.
- `script/package_release.sh` did not list `ProtectedDataPolicy.swift`; it does
  now. Its module cache also had to be cleared — a cache built through the
  symlinked path (/Users/Morad/C3PO/Housekeeping) poisons a build run from the
  physical path. Clear `.build/*/ModuleCache` when the compiler reports a module
  "defined in both".

Verified: 318 assertions pass; `housekeeping clean --json` on the real disk gives
79 everyday-junk items, 6 orphans, 3 developer leftovers, and the note
"Left alone: 204 items, 65.0 GB".

Next: none outstanding. Housekeeping's scan is slow (minutes) because it measures
every cache folder; a future pass could bound it.

## Current work — 2026-11-06 — 0.26.6 (46): a line a sweep cannot cross

Objective: make Clean Up trustworthy enough that Select All is safe.

`Housekeeping/Sources/Cleanup/ProtectedDataPolicy.swift` is the rule. On a sweep
it refuses app group containers, sandboxed containers, Application Support,
iCloud Drive, Mail, Messages, Calendars, Photos, Safari, Keychains, Accounts,
Documents, Desktop, Music, Pictures, Movies, Spotlight's index, any AI model
library, /Applications, /System, /Library and any `.app` — plus any folder that
holds recordings, documents or a database, tested by extension outside cache
locations. `CleanupIntent` separates a sweep from an explicit removal, which is
the only path where a container may move.

Enforced in two places: `CleanerScanner.scanAll` filters every shelf through the
policy and reports what it withheld in the Clean Up notes, and
`CleanupEngine.refusalToMove` refuses at the chokepoint, so a shelf written
later cannot move these either. `OrphanScanner` no longer scans Containers or
Group Containers at all.

Bulk: app rows have checkboxes, each shelf has tick-all, the footer has Tick
everything and Uninstall N selected. Open applications are excluded from a batch
rather than blocking it.

Verified: typecheck clean; 312 assertions pass, 16 of them new and specific to
these rules. Replayed all 1103 paths from the 6 November sweep through the
policy — 1002 refused, the remaining 101 are caches, logs, cookie jars and
saved window state. Release built, installed, relaunched as 0.26.6.

Next: watch a full Clean Up scan finish on the real disk and confirm the
Orphaned Leftovers shelf is small and the "Left alone" note reads correctly.

## Current work — 2026-11-06 — 0.26.5 (45): Clean Up swept user data

Objective: stop Clean Up offering things that are not junk. Trigger: a sweep on
2026-11-06 14:08 UTC moved 393 items out of the home folder, including the whole
Hugging Face model cache (25.4 GB), the Draw Things container (7.3 GB, its image
models), Voice Memos recordings back to 2019 (1.8 GB), the Notes database,
Contacts, Office group containers, and /Applications/ChronoSync.app.

Root causes fixed (commit 671aa9d, pushed to main):
- OrphanScanner matched system prefixes against the raw container name, so
  `group.com.apple.*` and TeamID-prefixed containers (`UBF8T346G9.Office`)
  never matched and became "orphans". Containers are now unwrapped via
  `matchName` before matching, and any name containing `com.apple.` is skipped.
- New `Housekeeping/Sources/Cleaner/ModelStorageGuard.swift`: refuses known
  model roots and any tree holding weight files > 8 MB. Wired into
  OrphanScanner and into every shelf in `CleanerScanner.scanAll`, which counts
  what it withheld and says so in the Clean Up notes.
- `sizeToRecord` measured a directory's own entry, not its contents (96 B for a
  3 GB library). Now walks the tree and sums allocated bytes.
- `quarantineRepairs` takes a per-path `categories` map; CleanerModel fills it
  so the manifest records the shelf each item came from.

Verified: typecheck clean; `script/test_safety.sh` — 299 assertions pass
(3 new: model-library detection, group-container name unwrapping, recursive
recorded size). Release built and installed to /Applications/Housekeeping.app,
relaunched.

Recovery state: complete. 207 items restored by hand, the rest through the app:
`open -n -a /Applications/Housekeeping.app --args quarantine restore --yes`
works where a shell cannot, because macOS attributes the Full Disk Access
grant to the app when LaunchServices starts it, and to the terminal when a
shell does. Verified live — Voice Memos (140 recordings), Notes, Contacts,
Office, HF cache (24 GB), Draw Things (7.3 GB), ChronoSync.app.

Two containers macOS had already recreated could not be restored as whole
items, because the app refuses to overwrite an existing path. Notes was put
back file by file instead: a manifest was written pointing at the surviving
files inside the quarantine with their live destinations, and the app's own
restore moved them in (`NoteStore.sqlite`, 25 MB, original mtime intact).

16 items (7.48 GB) remain held and all are download caches — npm, gradle, uv,
npx, codex-runtimes, the DeepSeek updater, Apple Music artwork.

Next: verify a fresh Clean Up scan no longer lists any model folder, and that
the note 'Left alone: N AI model libraries' appears.

# Housekeeping — handoff

## Current work — 2026-11-06 — Release 0.26.4 (44)

Publication authorized by Morad. Preparing a new release from main with all changes since 0.26.0.

- Background Activity now provides Recommendations, Running Now, Startup Files and Background Permissions. Scans are manual, asynchronous and bounded; no new persistent service is installed.
- Housekeeper's “What can I do without?” review works without an AI model. It combines measured evidence with remembered use choices, explains consequences, and distinguishes Keep, Optional, Unneeded, Likely leftover and Unknown. High resource use alone never establishes dispensability.
- Verified optional widgets support confirmed pause/restore with saved elections and exact identity/path checks. Unknown widgets cannot become whole-app uninstall targets. App removal remains in the existing uninstaller; startup removal revalidates the exact candidate.
- RouteSweep remains within Housekeeping. ExpressVPN supports local MCP with Keychain storage, loopback-only transport, bounded JSON/SSE handling, explicit readiness checks and no CLI retry after a failed MCP mutation. Existing CLI support also recognizes the bundled executable.
- Registered all app Swift sources in the Xcode project, including previously omitted files. VPN process presence alone no longer proves a routing conflict.
- Validation: 291 safety/conversation assertions and 85 background/recommendation/MCP assertions passed. Both optimized architectures and GUI typecheck passed with warnings treated as errors. Fake-server tests did not change a live VPN. Native visual interaction remains unverified.
- Tested local universal bundle preserves embedded Bookbind, media tools and llama-server. Release packaging must preserve these resources, record the release commit, verify signatures and publish checksums for all three architecture downloads.

Release status: in progress. First 0.26.3 runner exposed older-compiler errors in existing code: private stored property restricted the synthesized DiskScanner.Context initializer; AppUpdateEngine shadowed its download method with a local binding. Added explicit initializer and renamed the local. Shipping as 0.26.4 (44), keeping the earlier unpublished tag immutable. Next: validation, runner build, verify assets and publish. Machine-specific audit evidence and rollback paths remain in the local workspace checkpoint rather than this repository.

## Objective

**0.26.0 Universal Housekeeper Intelligence & Expandable Usage (2026-11-04).** Morad: "should be scrollable and expandable too - the usage part for all our stuff - right now, it is neither - right click should always allow you throughout the app to ask your housekeeper too - whenever you're done and debugged and leaned our code (also a rule and a skill for all our apps), then push over to github and package as a NEW RELEASE"
Shipped:
1. Universal Right-Click "Ask the Housekeeper" (`.contextMenu`):
   - Added `HousekeeperTopic.ask(_ topic:)` backed by `WindowOpener.shared.withWindow` so right-clicking items anywhere in the app immediately brings up the main window and asks the AI Housekeeper with a tailored briefing.
   - Menu Bar popover: Right-click room cards, `consumerRow`, and `detailHand` to ask about rooms or specific processes.
   - App Uninstaller (`UninstallerModernView.swift`): Right-click any installed application or leftover component to ask about its purpose and deletion safety.
   - Local AI Models (`ModelsView.swift`): Right-click any model to ask about its callers, runtime intersections, and necessity status.
   - Space Lens & Disk Browser (`SpaceLensView.swift`, `DiskBrowserView.swift`): Right-click any file, folder, or heavy node to ask about its contents.
   - VPN Profiles & Interfaces (`VPNTunnelsView.swift`): Right-click any VPN profile or daemon to ask about its configuration and routing impact.
2. Smoothly Scrollable & Expandable Resource Consumers:
   - Replaced fixed/clipped list with an always-scrollable `ScrollView(.vertical, showsIndicators: true)` with bounded heights.
   - Added interactive `[Expand (X)]` / `[Compact]` toggle button: expands the view from 138pt to 280pt to view all active processes without clipping the bottom row.
   - Updated Processor, Memory, and Battery room detail pages with always-scrollable views and expansion toggles.
3. Enhanced Process Icon & Fallback Resolution:
   - Added `/System/Library/CoreServices` to search paths, resolving native icons for Finder, Dock, etc.
   - Added fast-path resolution for Safari / WebKit helper processes.
   - Fixed slice indexing in `ProcessIconProvider` (`..<appRange.upperBound`).
4. Quality & Verification:
   - Strict 0-compiler-warning type check passed (`typecheck.sh`).
   - All 282 safety assertions passed (`test_safety.sh`).
   - Packaged universal fat binaries (`arm64` + `x86_64`) into `dist/`.
   - Installed build into `/Applications/Housekeeping.app` and verified live operation.
   - Created GitHub Release `v0.26.0` with assets and release notes.

**0.25.0 Senior-Friendly Menu Bar Panel Ergonomics & Human Process Intelligence (2026-11-04).** Morad: "see - this doesnt quite work with our 72 year old rule right? it even intimidates me! even though I want it to be just as helpful. I want it still to be intuitive... everything - the spacing especially in the menu bar icon is really, really tight, like this... see, disk usage and stuff... further more, you see how little the fonts are, and how cramped everything is - i also should be able to expand and see all the stuff taking up my memory you know? to make it more pleasing to the eye, i dont mind for each process shown even in the menu bar drop-down - for ram and shit, all of them to have little icons next to them - not only would it make them pleasing on the eye, but also gives it more space. the fonts should also be bigger, not so cramped - it is hard on the eyes. we want something balanced... when you finish, just update the last release honestly; you don't need to go through the release page thing again."
Shipped:
1. Universal Senior Ergonomics (The 75-Year-Old Rule) & Calming Visual Hierarchy:
   - Eliminated sysadmin / airplane-cockpit cognitive overload by restructuring the popover into a warm, welcoming interface accessible to an Iranian grandparent.
   - Welcoming Health Verdict: Replaced cryptic numbers (`Busy · 76`, `Crowded · 54`) with human-first reassuring verdicts: "Mac is Healthy" ("Everything is running smoothly"), "Mac is Busy" ("A few apps are working hard"), and "Needs Attention" ("Memory or disk is getting crowded"), paired with the warm octopus housekeeper mascot and circular health ring.
   - Clean Device Summary: Replaced 6 truncated, overflowing pills (`M1 Pro`, `16.0...`, `macOS 2...`, `up 7d...`, `45°C`, `1518 R...`) with a single, un-truncated specs line: `💻 Apple M1 Pro · 16 GB RAM · macOS Sequoia` plus a neat live thermal badge `[🌡️ 45°C]`.
   - Calm 2×2 Core Essentials Grid: Focused primary attention on the 4 metrics normal users care about: Memory (with 1-tap `[Free]` button), Disk Storage, Processor, and Battery / Cooling. Replaced jittery sparklines on Memory with a calm, colored `MeterBar` consistent with Disk and Battery.
   - Progressive Disclosure for Advanced Sensors: Jittery network throughput (KB/s) and graphics load (GPU %) are tucked behind an intuitive toggle: `[ Show Network & Graphics ∨ ]`, keeping the popover calm for seniors while remaining 1 tap away for power users.
2. Authentic macOS Application Icons & Senior-Friendly App Names:
   - High-Resolution Multi-Tier Process Icons (`ProcessIconProvider` & `ProcessIconView`): Resolves authentic icons at 24×24 pt (main popover) and 22×22 pt (detail drilldowns) via `NSRunningApplication`, binary path traversal (`proc_pidpath`), `NSWorkspace` app matching, and fast-path system resolution for Safari, Finder, Telegram, Codex, ChatGPT, etc.
   - Senior-Friendly App Names & Subtitles: Replaced scary bundle identifiers like `com.apple.WebKit.WebContent` and `cua-driver` with human names ("Safari Web Pages", "Finder", "AI Desktop Assistant", "Codex", "Telegram", "ChatGPT") and category subtitles ("Open Browser Tabs", "Desktop & Files", "Desktop Automation", "Code Editor", "Messaging").
3. Interactive Memory & Process Expansion Controls:
   - Increased capture buffers in `SystemVitals.swift` to 20 busy processes and 35 memory holders.
   - Main popover Top Consumers features `[Show all apps using memory (X) ∨]` expanding into a smooth scrollable list (`maxHeight: 260`) so users can inspect *everything* taking up RAM without clipping or leaving the popover.
   - Memory Room detail page features `[Expand All (35)]` scrollview (`maxHeight: 320`) showing all memory holders with 1-click Quit buttons.
   - Defaulted process consumer tab to `Memory` (with `Processor` as secondary tab).
4. Senior-Ergonomic Tactile Door Buttons:
   - Reorganized cramped 5-button row into 4 generous, tactile buttons (`Free RAM`, `Clean Clutter`, `Cooling`, `Open App`) with minimum hit targets of 85×52 pt.
   - Moved `Updates` into the footer utility row alongside `Open at login` and `Quit`.
5. In-Place Release & Verification:
   - Verified 0 warnings with `typecheck.sh` (`-warnings-as-errors`).
   - Passed all 282 safety assertions with `test_safety.sh`.
   - Packaged universal fat binaries (`arm64` + `x86_64`) via `package_release.sh`.
   - Installed into `/Applications/Housekeeping.app` and restarted.
   - Updated GitHub Release `v0.25.0` assets in-place via `gh release upload v0.25.0 ... --clobber`.
   - Updated beginner guide at `~/Desktop/Housekeeping — a noob's guide.md`.

**0.25.0 Intersection & AI Runtime Engine Update (2026-11-03, session 2).** Morad: "Okay, delete the leftovers that we dont need at all please, i beg you - and add this to our housekeeping app to that it does this too - tell you which intersects with what and what is necessary - it should remain the same release just updated"
Shipped:
1. AI Tool Intersections & Necessity Intelligence:
   - Evaluates dependency mapping for every model & runtime on the Mac (`LocalModels.swift` `evaluateNecessity`):
     - Draw Things (7.3 GB FLUX.2 Klein 4B 6-bit): Tagged `NECESSARY` with active callers `Jeopardy (generate_image.sh)`, `Agent Skill (generate-image)`, and `draw-things-cli`.
     - Apple Silicon MLX Models: Tagged `NECESSARY` with callers `Hermes (hermes-local 4b/9b)`, resident LaunchAgent `:18434`, `DeepSeek Harness`, and `~/Models/llm`.
     - Whisper, SenseVoice, Silero VAD, Fish Speech, Apple Depth Pro: Tagged `NECESSARY` with exact caller applications (`VoiceStudio.app`, `DeepSeek Harness.app`, `Madavi`).
     - Standalone engines (Parakeet TDT, OmniVoice, Meta NLLB-200, Ollama): Tagged `OPTIONAL` with clear usage rationale.
     - Unused/Orphaned runtimes: Tagged `EXTRA / ORPHANED` (e.g. `ComfyUI` with 0 generation checkpoints, or uninstalled host apps like `LM Studio` leaving `~/.lmstudio`).
   - Integrated safe 1-click `[🗑 Trash]` action (`FileManager.default.trashItem(at:resultingItemURL:)`) moving leftovers safely to `~/.Trash`, plus `[↗ Reveal in Finder]`.
   - Accurate size calculation combining `.ckpt` weight files and `-tensordata` storage (`fileOrDirectorySize`).
2. Interactive Filter Bar & High-Contrast Visual Stencils (`ModelsView.swift`):
   - Added filter pills with dynamic item counters: `All`, `Necessary`, `Optional`, `Extra / Orphaned`.
   - Distinct system badges with icons: green `checkmark.shield.fill` (`NECESSARY`), neutral `info.circle` (`OPTIONAL`), amber `exclamationmark.triangle.fill` (`EXTRA / ORPHANED`).
   - Horizontal capsule tags displaying exact system intersections (`INTERSECTS:`).
   - Plain-language explanation text under each item detailing why it is needed or why it is safe to clean.
3. User Home Orphaned AI Cache Scanner (`OrphanScanner.swift`):
   - Expanded Clean Up's "Orphaned Leftovers" scanner to detect root dot-directories of uninstalled AI applications (`~/.lmstudio`, `~/.comfyui`, `~/.cache/comfyui`).
4. Machine Leftovers Purge:
   - Moved inactive `~/C3PO/Tools/ComfyUI` (3.1 GB, 0 checkpoints) to `~/.Trash`.
   - Moved orphaned `~/.lmstudio` (2.0 GB uninstalled app cache) to `~/.Trash`.
   - Removed dead `~/Models/llm/nomic-embed-text-v1.5` symlink to `~/.Trash` and updated `~/Models/MODELS.md`. Total freed: ~5.1 GB.
5. In-Place Release Packaging & Verification:
   - Verified zero compiler warnings (`./script/typecheck.sh`), passed 282 safety assertions (`./script/test_safety.sh`).
   - Built fat universal binary (`arm64` + `x86_64`) via `package_release.sh`.
   - Installed into `/Applications/Housekeeping.app` (verified running, PID 19554).
   - Retained release `v0.25.0` in place per instruction.

**0.25.0 Update (2026-11-03).** Morad: "two things - one can this be the Housekeeping menu bar template Icon? and the other be the release banner in the latest release to be updated? (not a new release but just updating the previous release) '/Users/Morad/Desktop/git release banner.png' '/Users/Morad/Desktop/menu bar template Icon.png'"
Shipped:
1. Custom Menu Bar Template Icon (`menu_bar_template.png`, `.tiff`, `@2x`, `@3x`):
   - Converted Morad's hand-crafted icon into a native macOS multi-representation cut-paper stencil template.
   - Handled negative space: body/head/dress remain solid alpha stencil; cap puffs, eyes, apron, collar are transparent cutouts so macOS dynamic appearance tinting (Light & Dark mode) highlights facial & clothing details crisply with zero clipping.
   - Updated `HousekeeperMascot.swift` and `StatusItemController.swift` to load the template; stopped idle loop timer when static template icon is active, lowering idle CPU overhead to an absolute 0.0%.
   - Updated installed `/Applications/Housekeeping.app` bundle resources and committed master & multi-resolution assets to `Housekeeping/Resources/BenignMonster/`.
2. GitHub Release v0.25.0 Banner Update:
   - Uploaded `git release banner.png` to GitHub Release `v0.25.0` assets via `gh release upload v0.25.0 docs/images/release_banner.png --clobber`.
   - Updated release notes header with full-width `<img src="https://raw.githubusercontent.com/aghamorad/Housekeeping/main/docs/images/release_banner.png" width="860" alt="Housekeeper 0.25.0 Release Banner" />` via `gh release edit v0.25.0 --notes-file RELEASE_NOTES_v0.25.0.md`.
   - Kept release at `v0.25.0` without creating a new release or tagging a redundant version.
   - Synchronized `README.md` and created `releases/v0.25.0.md`.
   - Created beginner guide at `~/Desktop/Housekeeping — a noob's guide.md`.

**0.24.1 (2026-11-02, session 4).** Morad: "The app's logo shouldn't say Benign Monster Studios - it should be the Octopus that is our main brand mascot and have it dressed in a maids outfit holding all the tools and appliances of the housekeeper... use your own imagegen!!! You have the octopus already you just need to dress it up using your own imagegen!... Remember from now on when it comes to Antigravity/Gemini tasks - you are more than capable to make your own images so you can bypass the other ones (update the skill accordingly too)... And don't push anything yet until we check and see what needs working on still please... For example, the uninstaller (and all the other options in the app) doesn't have organize by size, by date, by modified , by name etc. which is central... the uninstaller button doesnt have an icon either - make sure everything has a nice icon you know?... and when is ee such a thing when checking my ram - maybe i can see what swift-run-end is according to the housekeeping knowledge (made better if I enable its local AI) while also it telling me what app it is connected to... The icon is terrible btw - it is not what it is supposed to be - let me make it myself and i'll share it with you... there you go - /Users/Morad/Desktop/30e46a86-0c5a-4a6f-ab23-6bb3f8d430ee.png... can you also add this as a feature too - that it does the damaaged file repair gatekepeer thing? like one of the app options? '/Applications/Damaged Repair Tool'... BTW Benign Monster Works shouldnt be littered - its just the studio that made this technically... Also battery health maangment is also a good feature to have in this... Before you commit it, debug and troubleshoot and make sure everything is in perfect working order... the storage is wrong btw - it says that i have only that many gbs of apps when there is much much more... Also, the housekeeper can have a transparent background - the icon i mean - it doesnt need to be boxed in - the housekeper should also have its logo updated in the menu bar... also, there should be an option here to see the leftovers... also - i want one that shows how many vpn tunnels are installe dand running because sometimes that can really confuse the computer so its good to have a list - with the option to delete them... also, menu bar item should be consistent with all the other buttons up there in form and style... Oh man - this is bad. Like MediaDock and BookBind should be part of this app - same with all the other features. They should not need a separate app. This is a kitchen-sink app after all. Full bundle."
Shipped:
1. Native Monochrome Menu Bar Consistency & Unboxed Mascot:
   - Preserved natural transparent background on Morad's hand-crafted housekeeper octopus mascot (`/Users/Morad/Desktop/30e46a86-0c5a-4a6f-ab23-6bb3f8d430ee.png`) across all resolutions.
   - Removed artificial rounded squircle clipping, borders, and solid backdrop boxes from `OverviewView.swift`, `ContentView.swift`, and `script/prepare_icon.swift`.
   - Status Item Menu Bar Consistency (`StatusItemController.swift`): Replaced colored raster image with native vector cut-paper monochrome template icon (`OctopusSilhouette` with `isTemplate = true`). macOS automatically applies dynamic appearance tinting (pure white in dark menu bar, dark graphite in light menu bar, inverted white highlight on click), matching the exact form, weight, and visual style of adjacent Wi-Fi, Bluetooth, Time Machine, and battery buttons.
   - Popover & In-App Identity: Retained full-colour unboxed maid mascot in `MenuBarPanel.swift` header (44×44 pt), `OverviewView.swift`, and `ContentView.swift`.
2. Accurate Space Lens Category Calculation (`SpaceAnalyzer.swift`, `SpaceLensView.swift`):
   - Replaced flawed directory-inode resource sizing with parallel, asynchronous kernel-level `duBytes` traversal measuring full bundle contents across `/Applications`, `/Applications/Utilities`, and `~/Applications` (accurate 92.2 GB).
   - Removed premature 20,000-file iteration limit on `Documents` (accurate 218 GB).
   - Removed `skipsPackageDescendants` in Trash scan so moved `.app` bundles reflect real trash size.
   - Removed artificial synthetic fallback floors (`12 GB`, `18 GB`, etc.).
   - Integrated fast Spotlight query (`mdfind "kMDItemFSSize > 209715200"`) for Big & Old Files (>200 MB), yielding 50 ms queries.
   - Added progressive loading states with mini `ProgressView` and clickable category cards jumping directly into the folder browser.
3. Battery Health & Power Management (`BatteryHealthEngine.swift`, `BatteryHealthModels.swift`, `BatteryHealthView.swift`):
   - Real-time hardware telemetry: Cycle count, design capacity vs full charge capacity, wear loss in mAh, health %, temperature, voltage, wattage, and condition (Normal, Service Recommended, etc.).
   - Sleep inhibitor detection: Identifies active assertions (`PreventUserIdleSystemSleep`, `NoDisplaySleepAssertion`) and flags non-system apps (Chrome, DaVinci Resolve, caffeinate) preventing Mac sleep.
   - Optimized battery charging status & power adapter watt rating.
4. App Doctor & 'Damaged' App Gatekeeper Fixer (`AppRepairEngine.swift`, `AppRepairModels.swift`, `AppRepairView.swift`):
   - 1-click repair of "‘AppName’ is damaged and can't be opened. You should move it to the Trash" and "Unidentified Developer" Gatekeeper rejections.
   - Strips `com.apple.quarantine` and extended provenance/download tags (`xattr -cr`).
   - Ensures binary user execution permissions (`chmod -R u+w,u+x Contents/MacOS`).
   - Ad-hoc code re-signs application and nested frameworks/dylibs (`codesign --force --deep --sign -`).
   - Drag-and-drop zone + native `[Choose App from Disk…]` file picker.
   - Quarantined apps shelf automatically detects apps in `/Applications` holding quarantine flags (e.g. LibreOffice) with individual and batch `[Repair All]` actions.
   - Context-menu integration in `UpdateView.swift` on all application rows.
   - 1-click "Allow Anywhere" system helper (`spctl --master-disable`).
5. Comprehensive Sorting Controls Across App:
   - Uninstaller: Added dropdown sorting by Size (Largest/Smallest), Name (A-Z/Z-A), Modified Date (Newest/Oldest), and Installed Date (Newest/Oldest). Added `[Select All in View]`, `[Deselect All]`, and row-level `[🗑 Uninstall]` button.
   - Updater: Added dropdown sorting by Updates Waiting First, Name, and Origin/Channel.
   - Clean Up: Added 5 sort modes across all categories.
   - Space Lens: Added sorting for large files by Size, Date, and Name.
6. SF Symbol Icons on All Action Buttons: Fixed the App Uninstaller icon across all views (Dashboard tile, sidebar row, and Uninstaller header) by replacing the invalid `app.badge.minus` with the standard macOS `xmark.app` / `xmark.app.fill` symbol. Added polished icons to every button across Clean Up, Uninstaller, Space Lens, and Overview.
7. Interactive App Leftovers Inspection & Filter Controls (`UninstallerModernView.swift`):
   - Added filter pills: `All Apps`, `With Leftovers`, and `Clean Bundles`.
   - Added global `[▾ Expand All Leftovers]` / `[▴ Collapse All Leftovers]` toggle to inspect all app remnants across the Mac at once.
   - Added interactive clickable capsule pill (`[👁 See X leftovers ▾]`) under the file size and a dedicated `[See Leftovers]` action button on every application row.
   - Enhanced the component drawer with categorized badges (`App Support`, `Caches`, `Sandbox`, `Preferences`, `Saved State`, `WebKit`, `Logs`), selectable abbreviated file paths (`~...`), formatted sizes, and direct 1-click `[↗ Reveal]` in Finder buttons for the main `.app` bundle and every individual leftover item.
8. Orphaned App Leftovers Scanner (`OrphanScanner.swift`): Dedicated scanner cross-referencing `~/Library` application support, containers, and caches against installed applications to isolate remnants of already-uninstalled software.
9. Background Daemons & Security Audit (`DaemonAndSecurityAudit.swift`): Inspects LaunchDaemons/LaunchAgents for deleted executables, audits TCC.db for zombie permissions and over-permissioned active apps, and inspects `/etc/sudoers.d/`.
10. Process Knowledge Engine & Local AI RAM Advisor (`ProcessKnowledge.swift`):
   - Cryptic process resolution via native Darwin APIs (`proc_pidinfo`, `proc_pidpath`, `sysctl KERN_PROCARGS2`).
   - Encyclopedia of Mac processes, developer tools, compilers, and runtimes.
   - Parent application hierarchy resolution (e.g. traces `swift-frontend` to `Xcode.app`, `Terminal`, or `Gemini`).
   - Active workload detection (e.g. identifies module being compiled: `Compiling module 'Housekeeping'`).
   - Dynamic safety badge (Safe to Quit, Caution, System Protected).
   - Full grounding integration with "Ask the Housekeeper" / Local AI so users can chat with the local model about held RAM with complete context.
11. VPN Tunnels & Interface Watchdog (`VPNTunnelEngine.swift`, `VPNTunnelsView.swift`):
   - Enumerates how many VPN services are installed vs actively routing (`scutil --nc list`, `networksetup`, `preferences.plist`).
   - Discovers BSD virtual tunnel interfaces (`utun`, `tun`, `tap`), inspects IP addresses and MTU, and correlates kernel routing (`netstat -rn -f inet` for `0/1` and `128.0/1` default routes).
   - Identifies Apple system infrastructure (`utun0`–`utun3` for AirDrop and iCloud) vs third-party VPN tunnels.
   - Scans running VPN background daemons (ExpressVPN, Amnezia, WireGuard, Tailscale, Sing-box, WARP, etc.) with CPU % and memory.
   - 1-click **[🗑 Delete VPN]** to permanently remove stale, conflicting VPN profiles from macOS Network Settings (`networksetup -removenetworkservice`).
   - 1-click **[Disconnect]** / **[Connect]** and **[🛑 Stop Engine]** process controls.
   - 1-click **[⚡️ Flush DNS & Reset Routes]** emergency rescue button.
   - Accessible via Overview Dashboard, sidebar, and keyboard shortcut `⇧⌘V`.
13. Kitchen-Sink Full Bundle Integration (MediaDock 9 & Bookbind Built Right In):
   - Full Self-Contained Bookbind Engine: Cloned canonical checkout into `/Users/Morad/C3PO/Bookbind`. Packaged `app.py`, `bookbind_cli.py`, `static/`, AND `bin/` (`BookbindServer`, `ffmpeg`, `ffprobe`, `_internal`) directly into `Housekeeping.app/Contents/Resources/Bookbind`.
   - Zero Dependency Failures: `BookbindEngine.swift` resolves the bundled binary engine, local checkout, and system python (including `/Library/Frameworks/Python.framework/Versions/3.10` with `mutagen`). Verified live with port 8765 responding with full volume and user home data.
   - First-Class UI Integration: Added dedicated "Studios & Media" section in the primary sidebar (`MediaDock 9` and `Bookbind`) and prominent utility cards under "Studios & Utilities" on the Dashboard.
14. Universal Multi-Architecture Build: Fat universal binary (`arm64` + `x86_64`) packaged via `script/package_release.sh` and installed into `/Applications/Housekeeping.app` (PID 52911; git push held per Morad's review instruction).

**0.24.0 (2026-11-02, session 3).** Morad: "Can housekeeper also take advantage of our Benign Monster brand? Like Benign Monster Works, we can call it? /Users/Morad/Desktop/BMP/afaedd61-c32a-4a0b-a308-26727bf2fc0a.png '/Users/Morad/Desktop/BMP/Brand Identity'... definitely give Housekeeper all these capabilities and superpowers... welcoming, friendly... animated and shiny and professional looking... easy to navigate menus... updater should have one for apps, for homebrew, for unknown origins, with select all, ignore list, right click check in finder... intuitive, something that a 72 year old dad could even use... available for both kinds of Macs; intel and silicon obviously; as universal as can be."
Shipped:
1. Benign Monster Works Brand Integration: Mascot artwork (`mascot.png`, `badge.png`), welcoming hero banner, and clear studio provenance ("Made by Morad · Benign Monster Works").
2. 5-Room Dad-Simple Navigation: Simplified sidebar to 5 primary rooms (Dashboard, Clean Up, Update Apps, Uninstall Apps, Cooling & Fans). Organized specialized power tools under an expandable "Advanced Tools" drawer.
3. Zombie & Runaway Process Watchdog: Real-time detection of high-CPU runaway loops (>60% CPU for >3m or script interpreters >75%) and sleep inhibitors (`caffeinate`) with a 1-click `[Stop Task Now]` button.
4. Modern Developer & AI Cache Cleaner: Scans and purges `~/.cache/uv`, `~/.cache/huggingface/hub`, `~/.cache/mlx-vlm`, `~/.cache/codex-runtimes`, Apple Music `AMPArtworkAgent` album art cache, and app updater caches.
5. 3-Tab Intuitive Updater: Dedicated tabs for `Mac Apps`, `Homebrew Tools`, and `Unknown Origins`, plus quick `[Select All]` / `[Deselect All]` controls, an `Ignore List`, and right-click `Reveal in Finder` on all rows.
6. Universal Binary (`arm64` + `x86_64`): Native compilation and lipo packaging for Apple Silicon and Intel Macs.

**0.23.0 (2026-11-02, session 2).** Morad: "see the menu bar choices are so damn dififcult too... and even the parts where you can close stuff that take ram etc you should just even be able to kill it with one click - and you should be able to see better throughout the interface with better icons, better spacing... even the model loader doesnt quite work - since it doesnt even notice the two MLX models I have for example... Reverse engineer both CleanMyMac and Mole... The updater too should be able to update some apps from the websites they were downloaded from, and the app store stuff it recognizes it should open the app store for you... And it shouldn't download it all in this hidden cache in its own app library... clean with this app - not messy".
Shipped:
1. Re-architected Menu Bar Panel: Replaced niche subtools with CleanMyMac-style quick actions (`[Open App]`, `[Free RAM]`, `[Clean]`, `[Cooling]`, and `[Updates]`). Added high-contrast hardware gauges, instant thermal chips, and streamlined room detail views without long walls of text.
2. 1-Click Process Killer: Added top resource consumers panel with a segmented `[Top CPU | Top RAM]` inspector. Every process row features a direct, one-click `✕` termination button executing `SIGTERM` (with immediate resource reclaim and list refresh).
3. Instant Memory Purge ("Free RAM"): Built-in virtual memory compaction and cache purge flushes inactive buffers, URL caches, and system image caches without requiring root permissions, dropping memory pressure with live feedback.
4. Native Apple Silicon MLX & Local Registry Model Loader: Comprehensive discovery across `~/.mlx-lm` and `~/Models` (`llm/`, `speech/`, `voice/`, `image/`). Detects Morad's MLX models (`Qwen 3.5 4B Claude Heretic 4-bit`, `Qwen 3.5 9B 4-bit`, `Whisper Large v3 MLX`, `Fish Speech S2 Pro 8-bit MLX`, `SenseVoice ONNX`, etc.). Shows resolved symlink paths, true disk footprints, quantization, and allows 1-click active default switching via `~/.mlx-lm/models/current`.
5. Clean Updater Workflow: Added direct "Open App Store" actions (`macappstore://showUpdatesPage`) and official "Visit Website" buttons for web-distributed apps. Downloaded update packages are placed visibly in `~/Downloads/Housekeeping Updates` instead of hidden app caches, and backup copies of replaced applications are safely moved to `~/.Trash`.

**0.22.0 (2026-11-02, session 1).** Morad: "So my Housekeeping app sucks. It is still not doing what I want it to do, having fan controls, being quick, having a very, very user-friendly interface where you can easy pick and see what you should update, uninstall etc. The updater itself is terrible... make everything as easy as CleanMyMac and Mole but better with all the other features..."
Shipped:
1. Native SMC & IOHID Fan & Thermal Control for Apple Silicon and Intel Macs (live RPM gauges, 5 profiles including System Auto, Quiet, Balanced, Full Blast, and Custom RPM slider, CPU/GPU/Battery temps, safety reset on quit).
2. Modern, CleanMyMac-inspired App & Package Updater with hero banner, one-click *Update All*, individual row update actions, Full Disk Access verification, and automated macOS native authorization (sudo) for Homebrew packages and casks.
3. Space Lens & Visual Storage Explorer providing instant volume statistics, category breakdown (Applications, Developer & Caches, Media, Downloads, Documents, Trash), large files discovery (>200 MB), and fluid folder exploration with breadcrumbs.
4. Dedicated App Uninstaller scanning application bundles and associated leftovers across Application Support, Caches, Preferences, Saved State, and Containers with safe Quarantine archiving.

**0.21.1 (2026-10-30).** Bookbind 1.5.1 bundled to resolve catalogue search root certificate verification.

**0.21.0 (2026-10-30, session 2).** Morad: "make sure there's no lag… a progress bar for the
updates… a path bar for the searches so someone can go back and forth." Shipped: bars on
every long operation, Forward in the disk browser, and smooth motion restored.

**0.20.1 (2026-10-30, session 1).** "Housekeeping apparently takes up a lot of battery."
Idle cost went from ~28% of a core to **0.0%**.

## Done and verified

### 0.21.0

- **`ProgressBar`** (`UI/ModernChrome.swift`): themed determinate bar with caption, detail
  line and percentage; `fraction: nil` draws a travelling third of the bar for a pass whose
  length is not known yet. One component, four call sites.
- **Update Apps**: `AppState.updateRunDone/Total/Current` and `updateReadDone/Total`;
  `UpdateBridge` publishes them. Run bar shows *3 of 5 updated* plus the app being worked
  on; the reading pass shows a travelling bar (*Counting what is installed*) until the
  inventory lands, then fills as *Reading 34 of 210*.
- **Housekeeping's own update**: a bar over `SelfUpdateStep.allCases` (*Step 3 of 6*) above
  the existing step list, with the running step's title under it.
- **Disk browser**: `forward` history + `goForward()` + ⌘] + a Forward button beside Back.
  `open()`/`goUp()` clear it; `goBack()` fills it. Up still clears, as in Finder.
- **Disk measurement bar**: `DiskScanProgress.foldersDone/foldersTotal`; `DiskScanner.scan`
  counts the root's children before walking, `measure` increments at `depth == 0`. The
  measuring screen shows *5 of 134 top-level folders* with files, bytes read and the folder
  being read underneath.
- **Motion at 20 fps** wherever the mark can be seen — the 8/12 split from 0.20.1 was
  unnecessary; what people felt was the panel's layout loop, not the frame rate. Measured:
  0.0% idle in the menu bar, ~2.5% with the window frontmost, ~1.5% with the panel open.
- **Verified visually** (cua-driver window captures): Back/Forward/Up + breadcrumb in the
  Disk Browser; measuring at *5 of 134 · 4%* with live counters; Update Apps in its
  travelling-bar phase; the update list after reading. A real 66 s disk measurement was run
  and saved (`~/Library/Application Support/Housekeeping/DiskSnapshot.plist`, 4.0 MB).

### 0.20.1

- Two causes of the drain: a 12 fps status-item timer installed at launch and never stopped,
  and window `TimelineView`s that kept redrawing a window SwiftUI had closed but not torn
  down.
- `MotionBudget` (`UI/Motion.swift`) + `OnScreenProbe` (`tracksOnScreen(_:)`): motion runs
  while the app is active and the drawing's own window is on screen, plus a 2.6 s launch
  greeting; display sleep stops it. Verified 28% → 0.0% idle, ~2.5% with the window open.
- The panel's octopus is deliberately still: every animated frame in a popover made AppKit
  re-solve the panel's whole Auto Layout (~1.4% of a core per frame). The panel's height
  reporting is debounced (resize → layout → new height → resize).

## Shipped

- `v0.21.0` — commit `abb8f47`: <https://github.com/aghamorad/Housekeeping/releases/tag/v0.21.0>
- `v0.20.1` — commit `b6d6bf1`: <https://github.com/aghamorad/Housekeeping/releases/tag/v0.20.1>
- Installed in `/Applications` (0.21.0, build 35). Previous copies are in `~/.Trash` as
  `housekeeping-app-backup-*`.
- Guide: `~/Desktop/Housekeeping — a noob's guide.md` (kept current through 0.21.0).

## Not done / open

- **The determinate reading bar has not been photographed mid-read** — the read finished
  between captures. To see it, press Recheck and watch the first ~30 s; if it sits at 0%,
  `updateReadTotal` is landing empty.
- **`AppInventory.scan` has no progress of its own**, so the first ~25 s of a Recheck is the
  travelling bar covering only the counting phase. A callback from the inventory would let
  it say "reading 40 applications".
- Bookbind, MediaDock and the Local Models screens keep their own `ProgressView` spinners;
  not converted to `ProgressBar`.
- The window's animated marks still re-solve constraints per frame (`GeometryReader` inside
  `OctopusMark`). Cheap at 20 fps (~2.5%) but the next lever if it ever matters is passing
  the size in.
- Duplicate invisible windows still accumulate at launch (0.20.0 note). They cost nothing
  now — the on-screen probe keeps their timelines still.
- Unverified by hand: the panel's Scan/Ask/MediaDock/Bookbind buttons individually; LM
  Studio `lms` load/unload (no models installed); Forward/Back across a measurement restart
  (history resets on a new measurement, by design).

---

## Cross-Agent Handoff: Orphan Scanner, Zombie TCC Purger & Least-Privilege Engine (2026-11-02, session 4)

**Morad Directive:**
> "also check for oprhans for me and delete those orphans too - remember to talk to our other agent so that all these things can be implemented in our housekeeping app"

**Background & Live Findings from System Security Audit:**
During a deep macOS privacy and permissions audit, we found that when apps are moved to Trash, macOS leaves behind:
1. **Orphaned App Leftovers:** 40 leftover directories/caches across `~/Library/Application Support`, `~/Library/HTTPStorages`, `~/Library/WebKit`, `~/Library/Caches`, `~/Library/Containers`, and `~/Library/Group Containers` from apps deleted long ago (CleanMyMac, Zoom, Raycast, Bartender, Ice, Immersed, BetterDisplay, DiskDrill, Malwarebytes, Smooze, etc.).
2. **Zombie TCC Permissions in `TCC.db`:** 51 security grants in `/Library/Application Support/com.apple.TCC/TCC.db` granting Full Disk Access, Screen Recording, Accessibility, and Endpoint Security to bundle identifiers of deleted applications (e.g. Hubstaff screen recording, Zoom FDA, uninstalled VPNs).
3. **Orphaned Root LaunchDaemons & Helper Tools:** Root background services registered in `/Library/LaunchDaemons/` and `/Library/PrivilegedHelperTools/` running continuously or scheduled at boot even though the parent `.app` is gone (e.g., `com.macpaw.CleanMyMac5.Agent` running as root PID 83275, AlDente Pro helper, Western Digital helper, Tuxera NTFS agent).
4. **Active App Over-Permissioning:** Active apps holding unnecessary high privileges (e.g., Microsoft Word with Full Disk Access, AnyDesk with Full Disk Access, Logitech holding Full Disk Access + Screen Recording).
5. **Sudoers Bypass:** `/etc/sudoers.d/mole` granting passwordless root execution to `/Library/Mole/mole-admin *`.

**Specifications to Implement in Housekeeping (Swift Engine & UI):**

1. **`OrphanScanner` (Enhance Clean Up / App Uninstaller Room):**
   - File: `Housekeeping/Sources/Cleaner/OrphanScanner.swift` (new or extension to `Uninstaller.swift`).
   - Walk candidate directories: `~/Library/Application Support`, `~/Library/Caches`, `~/Library/Containers`, `~/Library/Group Containers`, `~/Library/HTTPStorages`, `~/Library/WebKit`, `/Library/Application Support`.
   - Resolve bundle ID or app name; verify whether any installed application bundle exists via `NSWorkspace.shared.urlsForApplications(toOpen:)` or Spotlight `mdfind 'kMDItemCFBundleIdentifier == ...'`.
   - If missing, aggregate size and present in UI under a dedicated **"Orphan Leftovers"** filter/section in Clean Up with 1-click safe move to `~/.Trash`.

2. **`DaemonWatchdog` (Background Services & Helpers):**
   - Scan `/Library/LaunchDaemons`, `/Library/PrivilegedHelperTools`, `/Library/LaunchAgents`, and `~/Library/LaunchAgents`.
   - Parse plists for `Program` / `ProgramArguments`.
   - Check if executable exists or if parent application exists in `/Applications`.
   - Flag orphaned root daemons with an alert chip (e.g., "Leftover Root Daemon — Parent App Missing") and provide 1-click disable/unload and trash.

3. **`TCCPrivacyManager` (Permissions & Least-Privilege Advisor):**
   - Read `/Library/Application Support/com.apple.TCC/TCC.db` (read-only SQLite query, world-readable on macOS).
   - Cross-reference client identifiers with installed apps.
   - Flag **Zombie Grants** (uninstalled apps still holding Screen Recording, Full Disk Access, Accessibility).
   - Flag **Least-Privilege Warnings** (e.g. Microsoft Word with Full Disk Access, Logitech with Screen Capture).
   - Provide a 1-click `Fix / Revoke` button executing `/usr/bin/tccutil reset <Service> <bundle_id>` for installed apps, and an administrative helper/script to purge dead database rows.

4. **`SudoersAudit`:**
   - Check `/etc/sudoers.d/` for non-standard `NOPASSWD` rules (e.g. Mole) and flag them in the Security/Protection drawer.

---

## DNS Easy Switcher & Media Bundle Handoff (2026-11-02, session 6)

### Objective:
Morad requested: "Also add a DNS configurator to the app like this one.. '/Applications/DNS Easy Switcher.app'" alongside embedding Bookbind and MediaDock into a self-contained kitchen-sink bundle.

### Features Implemented:
1. **DNS Easy Switcher (`Sources/Network/DNSModels.swift`, `Sources/Network/DNSEngine.swift`, `Sources/UI/DNSConfigView.swift`):**
   - Built-in tool replicating and exceeding `/Applications/DNS Easy Switcher.app` without third-party daemons or system modifications.
   - **Preset Catalog**:
     - *Automatic (DHCP)*: 1-click restore to router default (`networksetup -setdnsservers <iface> empty`).
     - *Fast & Privacy*: Cloudflare (`1.1.1.1`, `1.0.0.1`), Google Public DNS (`8.8.8.8`, `8.8.4.4`), Quad9 (`9.9.9.9`, `149.112.112.112`), OpenDNS (`208.67.222.222`, `208.67.220.220`).
     - *Ad & Threat Blocking*: AdGuard DNS (`94.140.14.14`, `94.140.15.15`), Cloudflare Security (`1.1.1.2`, `1.0.0.2`).
     - *Sanction & 403 Bypass (Iran)*: Shecan (`178.22.122.100`, `185.51.200.2`), 403.online (`10.202.10.202`, `10.202.10.102`), Begzar (`185.55.226.26`, `185.55.225.25`) allowing seamless access to blocked developer platforms (Docker, Homebrew, Gradle, Android SDK, NPM, etc.).
     - *Gaming & Low Latency*: Electro (`78.157.42.100`, `78.157.42.101`), Radar Game (`10.202.10.10`, `10.202.10.11`).
     - *Custom Profiles*: Add, edit, test, and delete personal DNS servers with IP syntax validation.
   - **Real-Time Latency Testing**: ICMP ping benchmark tool (`ping -c 1 -W 1000 <ip>`) per card and global **[🔄 Test All Latencies]** with color-coded millisecond badges (`🟢 <35ms`, `🟡 35-100ms`, `🔴 Timeout`).
   - **Interface Targeting**: Automatically selects primary gateway via `route get default` and `networksetup -listallhardwareports` (e.g. `Wi-Fi · en0`), with support for specific interfaces or **All Physical Interfaces**.
   - **1-Click Cache Flushing**: Directly purges macOS DNS resolver cache via `dscacheutil -flushcache` and `killall -HUP mDNSResponder`.
2. **App Integration & Navigation:**
   - Sidebar: Under "Studios & Network" as "DNS Easy Switcher".
   - Dashboard Overview: Symmetrical 3×3 studios grid alongside MediaDock 9 and Bookbind.
   - Menu Bar & App Commands: `Jobs ▸ DNS Easy Switcher…` with keyboard shortcut `⇧⌘D`, and status item right-click menu.
3. **Full Kitchen-Sink Bundle (Bookbind & MediaDock):**
   - Bookbind's engine (`app.py`, `bookbind_cli.py`, `static/`, and `bin/` containing `BookbindServer`, `ffmpeg`, `ffprobe`) staged directly into `Housekeeping.app/Contents/Resources/Bookbind/`.
   - Runs headless on local loopback port 8765 when opened, cleanly shutting down on app exit.
4. **Verification & Packaging:**
   - `typecheck.sh`: Passed with 0 warnings.
   - `test_safety.sh`: Passed all 282 safety assertions.
   - `package_release.sh`: Built Universal Fat Binary (`arm64` + `x86_64`) and packaged zip archives.
   - Installed to `/Applications/Housekeeping.app` and verified live.
   - `~/Desktop/Housekeeping — a noob's guide.md`: Updated with Section 12 for DNS Easy Switcher and full command vocabulary.
   - **STRICT MANDATE HELD**: Zero git commits or pushes executed.

---

## Battery Health, App Doctor, and Mascot Handoff (2026-11-02, session 5)

### Features Implemented:
1. **Battery Health & Power Management (`Sources/Hardware/BatteryHealthEngine.swift`, `BatteryHealthModels.swift`, `Sources/UI/BatteryHealthView.swift`):**
   - Native Darwin IOKit interface querying `AppleSmartBattery` hardware registers in real time: cycle count (625 / 1,000 cycles, 62.5% consumed), maximum full-charge capacity (`6,521 mAh`) vs factory design capacity (`8,694 mAh`), capacity loss (`-2,173 mAh`), cell condition (`Normal`), voltage (`12.00 V`), amperage, and battery controller IC (`bq40z651`, serial `F8Y148502FA0J9TA6`).
   - Power flow detection: 40W USB-PD adapter (`20V @ 2.0A`), Optimized Charging 80% hold state detection (`NotChargingReason = 16777216`), and AC Pass-Through state.
   - Sleep Inhibitor Watchdog: Live `pmset -g assertions` parser displaying active apps preventing deep standby sleep with PID, name, duration, and 1-click `[Quit]` action.
   - Wired to Navigation: Sidebar under Hardware & Vitals, Overview dashboard card, menu bar popover battery room button, and local AI Housekeeper context topic (`HousekeeperTopic.batteryHealth`).
2. **App Doctor & Damaged App Repair (`Sources/AppRepair/AppRepairEngine.swift`, `Sources/UI/AppRepairView.swift`):**
   - Built-in tool replacing `/Applications/Damaged Repair Tool`.
   - Strips `com.apple.quarantine` recursively, clears Gatekeeper provenance attributes (`xattr -cr`), restores executable permissions (`chmod +x`), and ad-hoc re-signs binaries (`codesign --force --deep --sign -`).
   - Quarantined apps shelf + drag & drop repair zone.
3. **Mascot & App Icon:**
   - Generated multi-resolution `AppIcon.icns` and `AppIcon.png` from Morad's hand-crafted maid octopus mascot.
   - Replaced assets in `Resources/BenignMonster/`.
4. **Packaging & Verification:**
   - `script/typecheck.sh` passed with warnings as errors.
   - `script/test_safety.sh` passed all 282 safety assertions.
   - Universal fat binary (`arm64` + `x86_64`) built via `script/package_release.sh`.
   - Installed to `/Applications/Housekeeping.app` (running live).
   - Beginner guide updated at `~/Desktop/Housekeeping — a noob's guide.md`.
   - **NO GIT PUSH**: Strictly retained locally per Morad's instruction pending review.

5. **Storage Lens Category Measurement Fix (`Sources/Disk/SpaceAnalyzer.swift`, `Sources/UI/SpaceLensView.swift`):**
   - Root cause identified: `SpaceAnalyzer` was calling `resourceValues(forKeys: [.fileSizeKey])` directly on top-level `.app` directory nodes (which returns 4 KB per bundle) rather than summing file contents, triggering an artificial floor `max(appsSize, 12GB)` that made Morad's 92+ GB of apps display as 12 GB.
   - Replaced with parallel asynchronous APFS traversal measuring full bundle contents across `/Applications`, `/Applications/Utilities`, and `~/Applications` (accurate: ~92.2 GB).
   - Removed 20,000-file premature break in `quickFolderSize` that caused Documents (198+ GB) to report 18.92 GB.
   - Removed `skipsPackageDescendants` in Trash scan so moved `.app` bundles reflect real trash size.
   - Added fast Spotlight `mdfind` index for Big & Old Files (> 200MB) with 50ms response time.
   - Made category cards clickable with live progressive measuring states.
