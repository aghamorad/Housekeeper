# Public release checkpoint — Housekeeper 0.38.36

See `CHANGELOG.md` for the release changes and `docs/failures/` for the regression record (26 notes). This release upgrades local AI and process visibility (readable VoiceStudio/Python worker names, cached `lsappinfo` WebKit owner attribution, live `Active` / `Idle · model in RAM` / `Waiting · unloaded` state badges), replaces the old `/usr/sbin/purge` placebo with an interactive confirmation-gated **Clean Up RAM** checklist, tightens menu bar popover legibility, adds rolling `phys_footprint` Apple Silicon GPU/MLX bloat detection, and upgrades AI Workstation Services diagnostics with MCP target-closed/duplicate flags and on-open LaunchAgent stderr/fast-loop checks.

Local maintainers should keep detailed private worklogs outside the public source tree.
