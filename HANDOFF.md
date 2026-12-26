# Public release checkpoint — Housekeeper 0.38.39

See `CHANGELOG.md` for the release changes and `docs/failures/` for the regression record (27 notes). This release adds zero-idle-overhead folder learning on top of `0.38.38`: 6 new public AI/dev rules (`hermes.json`, `cursor.json`, `rust.json`, `opencode.json`, `dsh.json`, `voicestudio.json`), O(1) local `LearnedPathMemory` (`LearnedPaths.json`, strictly informational), and strictly on-demand **Identify & Remember** + **Look Up Online** in Findings' `DetailPane` (bounded secret-safe clue collector, Apple Foundation Models / already-loaded oMLX / already-running Ollama without ever cold-loading models into RAM, plus instant 0-RAM local fallback).

Local maintainers should keep detailed private worklogs outside the public source tree.
