# 008: Privacy-Clean Troubleshooting Playbooks & Read-Only Chat Probes

## Context
- Users asked Housekeeper’s local chat (whether using an optional downloaded GGUF model, Apple Intelligence, or offline fallback) to diagnose common macOS problems like stuck Universal Control, audio crackle, sleep blockers, and unified GPU memory pressure—and to reuse solved workflows without exposing any personal info in the public repo.

## Invariants
1. **Zero personal info in bundled playbooks:** `Housekeeping/Resources/TroubleshootingPlaybooks.json` must never contain personal names, hostnames, private LAN IPs, email addresses, or `/Users/...` machine paths. Enforced in both `SafetyTests.swift` and `script/check_harness.py`.
2. **Scoped context injection:** Playbooks are only injected into `HousekeeperConversation.messages(...)` when `HousekeeperPlaybooks.match(...)` finds a relevant topic; general questions stay free of Mac troubleshooting context.
3. **Read-only probes + explicit action confirmation:** `HousekeeperDiagnostics.runProbe(...)` performs strictly read-only inspection (`pgrep`, `defaults`, `pmset -g assertions`, `MemoryBreakdown.readLive()`, `/Library/Audio/Plug-Ins/HAL`). Any state-changing action (like `Restart Universal Control`) requires an explicit user button click + confirmation alert in `HousekeeperView.swift`.
4. **Bundle parity:** `script/package_release.sh` must copy `TroubleshootingPlaybooks.json` into `Housekeeper.app/Contents/Resources/`.
