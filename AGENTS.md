# Housekeeper (macOS) — Agent Instructions & Harness Rules

See `HANDOFF.md` for release history and `docs/PRODUCT.md` / `docs/DESIGN.md` for product and UI contracts.

## Architecture
- **Mother app (`Housekeeping/Sources/`):** Native Swift 6 / SwiftUI macOS utility (Hovering Two-Sheet Maroon Liquid Glass, Control-Center menu bar panel, Safe Clean Up + AI Junk + Purgeable Space, Space Lens, Uninstaller, Cloudflare Clean VPN, Route Sweep, Bookbind, MediaDock 9, Local AI Models, Terminal Health, Privileged Helper).
- **One-way thoroughfare:** Updates to shared studios (Route Sweep, Bookbind, MediaDock9) must be propagated downstream to standalone repos (`aghamorad/routesweep`, `aghamorad/bookbind`, `aghamorad/MediaDock9`).

## Non-Negotiable Safety & Craft Invariants
1. **Never re-sign third-party apps (`codesign --force` / `--sign`), never run `xattr -c`, and never disable Gatekeeper (`spctl --master-disable`).** Enforced in `script/test_safety.sh`.
2. **Never point the privileged helper daemon inside `/Applications/Housekeeper.app`.** It must live at `/Library/PrivilegedHelperTools/com.housekeeping.helper` (`root:wheel`).
3. **Never ship transparent-alpha `AppIcon.icns` (`hasAlpha: no`) and never assign `NSApp.applicationIconImage` at runtime** (prevents the macOS 26/27 white Dock squircle-jail box).
4. **Never disconnect an active VPN during Surfshark Route Sweep or automated tests** (`SurfsharkProvider.managesSystemTunnel == false`).
5. **Protect all completed local AI weights (`~/.omlx/models`, Hugging Face weights, Ollama, LM Studio)** in `ModelStorageGuard` and `ProtectedDataPolicy`.
6. **Zero idle CPU (`0.0%`), zero inert controls (`audit_ui_controls.py`), zero `RANT` links, and `"Made by Morad"` visible.**
7. **Bookkeeping (`Sources/Bookkeeping/` + `Sources/UI/BookkeepingView.swift`):** Never overwrite Safari `Bookmarks.plist` or Chrome `AccountBookmarks`/`EncryptedAccountBookmarks2` directly (cloud sync restores or creates duplicates). Keep shelves **2 levels max**, **zero emojis**, **zero single-item subfolders**, and export UTF-8-BOM CSV (for Persian in Numbers/Excel) + Netscape HTML + Merge Report. AI sorting (Apple `FoundationModels` guarded by `#if canImport(FoundationModels)` + `@available(macOS 26.0, *)`, or local Ollama/oMLX/custom endpoint) receives only `domain`, `title`, and `originalFolders` — never cookies, tokens, or page contents.

## Relevant Skills to Load
- `harness-engineering` — architecture-first changes, regression tests, `check_harness.py`, honest pass/fail reporting.
- `anti-slop-design` + `grandparent-ergonomics` — Liquid Glass craft, 75-Year-Old Rule, zero jargon, `scan_ui_slop.py`.
- `macos-app-craft` — zero idle drain, Swift 6 / macOS 13+ compatibility (`-warnings-as-errors`), APFS/TCC hygiene.
- `final-quality-gate` — visual inspection, deterministic checks, `HANDOFF.md`, `WORKLOG.md`, and Obsidian guide updates before calling work done.

## Verification Commands (Run Before Shipping)
```bash
python3 script/check_harness.py
bash script/typecheck.sh
bash script/test_safety.sh
python3 script/test_background_mcp.py
python3 script/audit_ui_controls.py
python3 "$HOME/Skills/anti-slop-design/scripts/scan_ui_slop.py" Housekeeping/Sources
bash script/package_release.sh
python3 script/test_runtime_perf.py --app dist/Housekeeper.app
```
