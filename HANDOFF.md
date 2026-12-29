# Prospective source candidate — Housekeeper 0.38.42 (build 118)

This is not a published release, installed app, or confirmed full native package. Full desktop identity, existing platform repository histories and public version remain unchanged until explicit promotion. The security-refreshed frozen Bookbind dependency uses actual Python3.15.3 (prior frozen output ineligible); the fresh dependency verification is recorded in [runtime lock](docs/runtime-dependency-lock.json) and [runtime provenance](docs/full-desktop-runtime-provenance.md). Historical vendor runtime restoration commands are deliberately held; only an independently verified fresh package and complete redistribution/privacy review may be promoted. Public source must not include maintainer private worklogs, credentials, user files or raw private machine receipts.

---

# Public release checkpoint — Housekeeper 0.38.40

See `CHANGELOG.md` for the release changes and `docs/failures/` for the regression record (27 notes). This release extends Clean Up (`CleanerScanner.swift`, `ModelStorageGuard.swift`, `ProtectedDataPolicy.swift`) with zero-idle-overhead scanning for stale (≥ 6h), user-owned leftovers in `/private/tmp` and macOS per-user `T/` & `C/` temp/compiler caches (strictly skipping active files, system UI caches, and `X/` APFS clone buckets), plus `~/.hermes/cache/pnpm`, `~/.hermes/cache/uv`, `~/.nuget/packages`, and `~/.local/share/NuGet/http-cache`, with full regression coverage in `SafetyTests.swift`.

Local maintainers should keep detailed private worklogs outside the public source tree.
