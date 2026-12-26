# Housekeeper: test harness isolation, updater and export integrity

## Summary
Archived packaged acceptance could delete an existing caller-supplied work directory and still exit successfully. Malformed/unverified update responses could report "up to date"; a refused launch could leave the replacement active. CSV output needed independent literal-text verification.
Clear Trash also deleted an item that arrived after review; direct uninstall counted a missing primary app as moved. Local preview and runtime lifecycle required stricter handling.

## Root Cause
The packaged acceptance runner unconditionally removed its work URL before setting up fixtures, and ignored errors writing its report. The update feed and replacement path conflated discovery, verification, launch acceptance and survival. CSV encoding was not adequately escaped/sanitized.
Trash deletion read a fresh list rather than the approved snapshot; direct moves treated absent parents as success. The model transport used a shared session and could lose track of an overlapping child. Wiring preview recomputed from later bytes.

## Detection & Prevention
- Run `python3 script/test_packaged_acceptance_guard.py /path/to/unpacked/app/Contents/MacOS/executable` using an isolated candidate. It verifies nonempty and symlinked directories, unowned relaunch, existing report, invalid phase/preferences, malformed fixture, valid primary and owned relaunch. Temporary preference suites only; report write failure is not a pass.
- `bash script/test_update_feed.sh`, `python3 script/test_update_swap.py`, `python3 script/test_export_literals.py`, `bash script/test_result_presentation.sh` exercise synthetic feed, failures, literal fields and actual hosted result panes.
- `bash script/test_safety.sh`, `bash script/test_local_runtime_privacy.sh`, `bash script/test_wiring_consent.sh` verify snapshot/refusal, dependency ordering, local child lifecycle and exact approved config bytes. Descriptor-relative Trash verification does not make stat/unlink atomic under hostile concurrent rename. Do not call it such.
- Per-architecture FFmpeg notices must be captured from actual bundled slices; exact corresponding source and patches are a separate binary-release gate.

## Evidence
The disposable sentinel was removed by the archived baseline (exit 0). The permanent candidate test asserts it survives and exit is nonzero. Worker regression tests use mock transports/temporary fixture files only. Real provider traffic, native Windows, physical accessibility and delayed updater startup are separate acceptance obligations; no published or installed replacement is implied by passing these tests.
