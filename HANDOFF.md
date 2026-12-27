# Public release checkpoint — Housekeeper 0.38.40

See `CHANGELOG.md` for the release changes and `docs/failures/` for the regression record (27 notes). This release extends Clean Up (`CleanerScanner.swift`, `ModelStorageGuard.swift`, `ProtectedDataPolicy.swift`) with zero-idle-overhead scanning for stale (≥ 6h), user-owned leftovers in `/private/tmp` and macOS per-user `T/` & `C/` temp/compiler caches (strictly skipping active files, system UI caches, and `X/` APFS clone buckets), plus `~/.hermes/cache/pnpm`, `~/.hermes/cache/uv`, `~/.nuget/packages`, and `~/.local/share/NuGet/http-cache`, with full regression coverage in `SafetyTests.swift`.

Local maintainers should keep detailed private worklogs outside the public source tree.
