# Housekeeper 0.38.24 release | 19 December 2026

GitHub: https://github.com/aghamorad/Housekeeper/releases/tag/v0.38.24, latest stable (verified via authenticated Releases API). Remote main and tag both point to `224519248ca8f65d46702be2d1af1822ca960c7b`. Candidate checkout `~/C3PO/Housekeeper Safety Review`, branch dot/housekeeper-safety-review. Prior local main and installed bundle were not replaced.

Version 0.38.24 build 100. Universal ZIP and SHA256SUMS.txt are in `dist/v0.38.24`. ZIP SHA-256 `a6bfc6320ee88d4579dcc2d8277180ee1b0acdcd4bb5c67fe2e55e3b12dbaaba`. Both remote asset digests matched their local counterparts before publishing. Signature is ad hoc, not Developer ID notarization.

Verified 466 safety assertions, 31 harness checks, 92 background/MCP assertions with a local fake server, warnings-as-errors typecheck, and storage view-model preview/cancel/readiness with disposable fixtures. Extracted the released ZIP and verified exact source/tag provenance, strict signature, version, 52 universal Mach-O files, and generated-audio Bookbind workflows on Apple silicon and Intel via Rosetta. The packaged read-only CLI described a disposable file without changing its checksum on either CPU slice.

No real Trash or Time Machine snapshots touched, no VPN changes, no manual click-through of every screen. Installed 0.38.23 remains unchanged (executable SHA-256 `918d6ec8c5f060c7b66f9e1158c9b0f8bbeca04c7ea6924d729a1fad68c9b1c2`). Next: only if requested, preserve 0.38.23 for rollback, install 0.38.24, and run a non-destructive GUI smoke check. No subagents used.
