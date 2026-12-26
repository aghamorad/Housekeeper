# Interrupted sweep and stale launch tile

## Summary
Stopping before the first measurement looked like a new session. The compact results pane also truncated the winning datacenter name. An installed app replaced by an unrelated bundle at the same path could remain clickable as the old app in Simple Home.

## Root Cause
The views treated an empty results array as a never-started job, and put the full datacenter into one of four single-line tiles. Home treated path existence as bundle identity, counted launches before macOS confirmed them and ignored launch errors.

## Detection & Prevention
Run `bash script/test_result_presentation.sh` on macOS. Its native views are hosted in an offscreen window. Vision reads actual pixels after a synthetic synchronous Stop and after two mock successes at a narrow width. Disposable app bundles and isolated preferences exercise replacement at the same path, failed vs successful opens and clearing history while a launch completion is pending. No real VPN or application launches are necessary.

## Evidence
The fixed Simple and Advanced panels both show “Stopped by user”, zero tested and two canceled. The completed narrow pane paints the full winning datacenter. A mismatched bundle is pruned without launching it; failed opens do not change usage totals. This small host test does not certify screen-reader, trackpad or packaged window behavior.
