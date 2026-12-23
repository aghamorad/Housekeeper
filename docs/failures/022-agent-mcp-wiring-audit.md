# 022: Cross-Harness Agent MCP Wiring Audit & Accessibility Popup Loops

## Context
- A legacy `uvx`-launched MCP server (`macos-mcp`) remained active inside a single Hermes profile after the main config dropped it, failing Accessibility checks from a rotating `~/.cache/uv/archive-v0/<hash>/bin/python` path and repeatedly opening System Settings.
- Other harnesses silently hid a retired MCP binary (`open-skydive`) via `failOnStartupError: false`, missed the `--legacy-mcp` compatibility flag on `cua-driver` `0.82.x`, or invoked `open-computer-use` through its Homebrew Node wrapper.

## Invariants
1. **Privacy-clean bundled playbook:** `TroubleshootingPlaybooks.json` includes `ai-agent-mcp-wiring-popups` with zero personal names, hostnames, private LAN IPs, emails, or `/Users/...` paths.
2. **Read-only cross-harness probe:** `HousekeeperDiagnostics.ProbeKind.agentWiring` (exposed via chat, `housekeeper diagnose agent-wiring`, and MCP `run_diagnostic(probe="agent-wiring" | "all")`) inspects Claude, Codex, GapCode, Antigravity/Gemini, Cursor, Hermes main + profile configs, DSH profiles, and recent `mcp-stderr.log` tails (last 64 KB) without modifying any config.
3. **Environment Audit coverage:** `EnvironmentAudit.deadReferences` scans `~/.codex/config.toml`, `~/.gapcode/config.toml`, `~/.gemini/config/mcp_config.json`, `~/.cursor/mcp.json`, `~/.hermes/profiles/*/config.yaml`, and `~/.dsh/profiles/*/cordis.patch.yml` in addition to the original files.
4. **Regression tests:** `SafetyTests.swift` verifies playbook matching, `ProbeKind.match`, `parseAgentWiringIssues`, comment ignoring, clean-config zero-findings, and `parseMCPRetryWarnings`.
