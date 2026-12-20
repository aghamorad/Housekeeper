# 016 — MediaDock Setup Detection, Chrome Profiles & Actionable Error Recovery

- **Date:** 2026-12-20
- **Apps:** Housekeeper (`0.38.26`–`0.38.27`, builds `102`–`103`) & MediaDock 9 standalone (`0.4.0`–`0.4.1`, builds `9`–`10`)

## What Broke
1. **False "yt-dlp is not installed or is not on the app's search path"**: `AppModel.makeDownloadCommand` checked only the cached asynchronous `dependencies` array without a live `RuntimeEnvironment.locate` fallback, and never refreshed automatically when returning from Terminal setup (`NSApplication.didBecomeActiveNotification`).
2. **`pipx list --short` regex mismatch**: `DependencyScanner` matched `(?m)^package\s+<name>\b` against `pipx list --short` output (`gamdl 5.0`, `spotdl 4.6.0`), which has no leading `package ` token. As a result, `spotdl` and `gamdl` were always misclassified as `External` and skipped by `Update All`.
3. **Incomplete one-click setup**: Standalone MediaDock 9 lacked an in-app "Install All Missing" batch, and `HardwareProfile.mediaDockQuickSetupCommand` chained `pipx install spotdl && pipx install gamdl` (aborting if `spotdl` was already installed) and did not install Homebrew or FFmpeg when missing.
4. **Opaque Chrome cookie failure (`could not find chrome cookies database`) & no Chrome profile picker**:
   - On macOS Sequoia/Tahoe/27, `~/Library/Application Support/Google/Chrome` is protected by `com.apple.macl` (App Data Protection). When a GUI app without Full Disk Access spawns `yt-dlp`, Python's `os.walk` swallows `EPERM` and `yt-dlp` reports the misleading error `"could not find chrome cookies database"`.
   - Passing bare `--cookies-from-browser chrome` picked whichever of the user's multiple Chrome profiles was most recently modified instead of letting the user choose the actual profile (`chrome:Default`, `chrome:Profile 4`, etc.).
5. **No actionable recovery guidance**: Failed runs only appended red text to the console log without separating missing tools, macOS permission denials, missing profiles, Keychain locks, rotated cookies, YouTube anti-bot sign-in gates, and network failures.

## Root-Cause Fix
- Added `MediaDockDiagnostics.swift` (`BrowserCookieProbe`, `BrowserAccessState`, `MediaDockErrorClassifier`, `MediaDockErrorDiagnosis`, `MediaDockRecoveryAction`) in both Housekeeper and standalone MediaDock 9.
- Fixed `pipx list --short` parsing (`BrowserCookieProbe.parsePipxManagedPackages`), made `DependencyScanner.scan()` concurrent with a single `brew list --formula -1` call, added live `RuntimeEnvironment.locate` fallback, and wired `NSApplication.didBecomeActiveNotification` auto-refresh.
- Added in-app `requestInstallMissing(...)` batching (supporting installing `pipx` + `pipx`-managed packages in one reviewed batch) and made `mediaDockQuickSetupCommand` idempotent.
- Added live per-process Chrome/Chromium/Safari/Firefox access probing + Chromium `Local State` profile display-name picker (reading ONLY `profile.info_cache[dir].name`; never reading, copying, logging, or exporting cookies, and never silently switching profiles).
- Added a prominent `RecoveryBanner` directly above the Activity Console separating every error class with 1-click next actions (Install Missing Tools, Open Full Disk Access, Show App in Finder, Recheck Access, Choose Browser / Profile, Use Browser Sign-In, Try Again, Update Tools).
- Dropped `pipx` as a required dependency (`0.38.27` / `0.4.1`): `gamdl` installs straight from Homebrew (`brew install gamdl`), and `spotdl` installs via `uv tool install spotdl` or MediaDock's own private virtual environment (`~/Library/Application Support/MediaDock9/venv/spotdl`, managed as `App Venv`), while still recognizing existing `uv` and legacy `pipx` installs as `MANAGED`.

## Regression Guards
- Permanent unit assertions in `HousekeepingTests/SafetyTests.swift` (`mediaDockTests`) and `MediaDock9/Sources/MediaDock9/SelfCheck.swift` (`--self-test`).
- Static invariants enforced in `Housekeeper/script/check_harness.py` and `MediaDock9/scripts/check_harness.py`.
