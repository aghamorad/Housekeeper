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

## Verification Commands (Run Before Shipping)
```bash
python3 script/check_harness.py
bash script/typecheck.sh
bash script/test_safety.sh
python3 script/test_background_mcp.py
python3 script/audit_ui_controls.py
python3 /Users/Morad/Skills/anti-slop-design/scripts/scan_ui_slop.py Housekeeping/Sources
bash script/package_release.sh
```
