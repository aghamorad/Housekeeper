#!/usr/bin/env python3
"""Housekeeper Live Runtime Performance & Lean-Architecture Gate (stdlib-only).

Catches the runtime regressions that static string-greps and single screenshots miss:
  1. Static anti-pattern audit (main-thread subprocesses, Thread.sleep, SwiftUI body lookups,
     immortal timers, unpaused repeatForever animations, isMovableByWindowBackground drag thrash).
  2. Live background-window CPU & memory footprint test (catches _resetDragMargins / animation burn).
  3. Live closed-window idle CPU & stack-sample test (catches leaked timers like FanController).
"""
from __future__ import annotations

import argparse
import os
import pathlib
import re
import signal
import subprocess
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent


def read_text(rel: str) -> str:
    return (ROOT / rel).read_text(encoding="utf-8")


def run_static_lean_checks() -> list[str]:
    errors: list[str] = []

    app_del = read_text("Housekeeping/Sources/AppDelegate.swift")
    if "window.isMovableByWindowBackground = true" in app_del:
        errors.append("AppDelegate.swift enables isMovableByWindowBackground = true on the main SwiftUI window (triggers 50%+ CPU _resetDragMargins thrash).")

    settings = read_text("Housekeeping/Sources/UI/SettingsView.swift")
    if "window.isMovableByWindowBackground = true" in settings:
        errors.append("SettingsView.swift enables isMovableByWindowBackground = true on the Settings SwiftUI window.")

    motion = read_text("Housekeeping/Sources/UI/Motion.swift")
    if "object: NSApp" not in motion:
        errors.append("Motion.swift OnScreenProbe must bind NSApplication activation notifications to NSApp, not window.")
    if "struct BreathingHaloModifier" in motion:
        halo_section = motion.split("struct BreathingHaloModifier", 1)[1]
        if "MotionBudget.shared" not in halo_section or "tracksOnScreen(" not in halo_section or "disablesAnimations = true" not in halo_section:
            errors.append("Motion.swift BreathingHaloModifier must pause on MotionBudget + tracksOnScreen with disablesAnimations cancellation.")

    fan = read_text("Housekeeping/Sources/Hardware/FanController.swift")
    fan_init = fan.split("public init()", 1)[1].split("public func", 1)[0] if "public init()" in fan else ""
    if "startMonitoring()" in fan_init or "Timer.scheduledTimer" in fan_init:
        errors.append("FanController.init() must never auto-start a repeating timer (causes forever idle CPU drain).")
    if "refreshInFlight" not in fan or "beginMonitoring(owner:" not in fan or "endMonitoring(owner:" not in fan:
        errors.append("FanController must enforce refreshInFlight overlap guard and owner-scoped beginMonitoring/endMonitoring.")
    if "private let lock = NSLock()" not in fan:
        errors.append("ThermalReader must serialize IOHID sensor reads with NSLock.")

    pk = read_text("Housekeeping/Sources/MenuBar/ProcessKnowledge.swift")
    if "Thread.sleep" in pk:
        errors.append("ProcessKnowledge.swift must never call Thread.sleep (use DispatchSemaphore + terminationHandler off main thread).")
    if "Thread.isMainThread" not in pk or "identityCache" not in pk:
        errors.append("ProcessKnowledge.swift must guard webKitOwner against main-thread blocking and cache resolve() results.")

    sv = read_text("Housekeeping/Sources/MenuBar/SystemVitals.swift")
    if "isSamplingInFlight" not in sv or "isBackgroundBloatInFlight" not in sv or "collectSampleOffMain(" not in sv:
        errors.append("SystemVitals.swift must run sample() and scanBackgroundAIBloat() off @MainActor with in-flight guards.")
    if 'FanController.shared.endMonitoring(owner: "menuBarPanel")' not in sv:
        errors.append("SystemVitals.stop() must release FanController menuBarPanel monitoring.")

    mbp = read_text("Housekeeping/Sources/MenuBar/MenuBarPanel.swift")
    for fn_name in ("private func consumerRow(", "struct ProcessIconView: View"):
        if fn_name in mbp:
            snippet = mbp.split(fn_name, 1)[1][:2200]
            if "ProcessKnowledge.resolve(" in snippet:
                errors.append(f"MenuBarPanel.swift calls ProcessKnowledge.resolve() inside SwiftUI body ({fn_name}); use pre-resolved ProcessLoad fields.")
    if "CachedIconEntry" not in mbp:
        errors.append("ProcessIconProvider in MenuBarPanel.swift must cache nil icon misses via CachedIconEntry.")

    return errors


def parse_ps_cputime_seconds(raw: str) -> float:
    """Parse macOS ps TIME format ([DD-]HH:MM:SS.cc or MM:SS.cc) to seconds."""
    text = raw.strip()
    if not text:
        return 0.0
    days = 0
    if "-" in text:
        d_part, text = text.split("-", 1)
        days = int(d_part)
    parts = text.split(":")
    if len(parts) == 3:
        h, m, s = int(parts[0]), int(parts[1]), float(parts[2])
        return days * 86400 + h * 3600 + m * 60 + s
    if len(parts) == 2:
        m, s = int(parts[0]), float(parts[1])
        return days * 86400 + m * 60 + s
    return float(parts[0])


def read_cpu_seconds(pid: int) -> float | None:
    out = subprocess.run(
        ["/bin/ps", "-p", str(pid), "-o", "time="],
        capture_output=True, text=True, check=False,
    )
    if out.returncode != 0 or not out.stdout.strip():
        return None
    return parse_ps_cputime_seconds(out.stdout)


def read_footprint_mb(pid: int) -> float | None:
    out = subprocess.run(
        ["/usr/bin/footprint", str(pid)],
        capture_output=True, text=True, check=False,
    )
    m = re.search(r"Footprint:\s*([0-9.]+)\s*(KB|MB|GB|B)\b", out.stdout)
    if not m:
        return None
    val = float(m.group(1))
    unit = m.group(2)
    if unit == "GB":
        return val * 1024.0
    if unit == "MB":
        return val
    if unit == "KB":
        return val / 1024.0
    return val / (1024.0 * 1024.0)


def measure_cpu_pct(pid: int, duration_s: float) -> float:
    t0 = read_cpu_seconds(pid)
    wall0 = time.monotonic()
    if t0 is None:
        raise RuntimeError(f"Process {pid} exited before measurement window.")
    time.sleep(duration_s)
    t1 = read_cpu_seconds(pid)
    wall1 = time.monotonic()
    if t1 is None:
        raise RuntimeError(f"Process {pid} exited during measurement window.")
    elapsed = max(0.1, wall1 - wall0)
    return max(0.0, ((t1 - t0) / elapsed) * 100.0)


def run_live_checks(app_path: pathlib.Path, max_bg_cpu: float, max_idle_cpu: float, max_footprint_mb: float) -> list[str]:
    errors: list[str] = []
    binary = app_path / "Contents/MacOS/Housekeeper"
    if not binary.is_file():
        return [f"Built binary not found at {binary}"]

    env = os.environ.copy()
    env["HOUSEKEEPER_INITIAL_SCREEN"] = "overview"

    proc = subprocess.Popen(
        [str(binary)],
        env=env,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    try:
        # Let startup settle
        time.sleep(3.5)
        if proc.poll() is not None:
            return [f"Housekeeper exited prematurely with code {proc.returncode}"]

        # Push Housekeeper to background so we test the exact non-frontmost scenario
        # that triggered the 54% cpu_resource.diag alert.
        subprocess.run(
            ["/usr/bin/osascript", "-e", 'tell application "Finder" to activate'],
            capture_output=True, check=False, timeout=5,
        )
        time.sleep(1.5)

        bg_cpu = measure_cpu_pct(proc.pid, 5.0)
        bg_fp = read_footprint_mb(proc.pid)
        fp_str = f"{bg_fp:.1f} MB" if bg_fp is not None else "n/a"
        print(f"[LIVE] Background open-window CPU (5s): {bg_cpu:.2f}% | Footprint: {fp_str}")
        if bg_cpu > max_bg_cpu:
            errors.append(f"Background open-window CPU too high: {bg_cpu:.2f}% > {max_bg_cpu:.1f}%")
        if bg_fp is not None and bg_fp > max_footprint_mb:
            errors.append(f"Physical footprint too high: {bg_fp:.1f} MB > {max_footprint_mb:.1f} MB")

        # Close all windows on the launched PID to verify true closed-window idle CPU
        subprocess.run(
            [
                "/usr/bin/osascript", "-e",
                f'tell application "System Events" to tell (first process whose unix id is {proc.pid}) to click (every button whose subrole is "AXCloseButton") of every window',
            ],
            capture_output=True, check=False, timeout=5,
        )
        time.sleep(2.5)

        idle_cpu = measure_cpu_pct(proc.pid, 5.0)
        idle_fp = read_footprint_mb(proc.pid)
        idle_fp_str = f"{idle_fp:.1f} MB" if idle_fp is not None else "n/a"
        print(f"[LIVE] Closed-window idle CPU (5s): {idle_cpu:.2f}% | Footprint: {idle_fp_str}")
        if idle_cpu > max_idle_cpu:
            errors.append(f"Closed-window idle CPU too high: {idle_cpu:.2f}% > {max_idle_cpu:.1f}%")

        # Sample the idle process for 2s to verify zero leaked FanController / ThermalReader polling
        sample_out = subprocess.run(
            ["/usr/bin/sample", str(proc.pid), "2"],
            capture_output=True, text=True, check=False, timeout=15,
        )
        sample_text = sample_out.stdout + "\n" + sample_out.stderr
        if "ThermalReader.readTemps" in sample_text or "FanController.refresh" in sample_text:
            errors.append("Idle 2s stack sample caught FanController.refresh / ThermalReader.readTemps running while idle!")
        else:
            print("[LIVE] Idle 2s stack sample: 0 FanController/ThermalReader wakeups")

    finally:
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait(timeout=2)

    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description="Housekeeper lean-runtime & live performance gate")
    parser.add_argument("--app", type=pathlib.Path, default=ROOT / "dist/Housekeeper.app")
    parser.add_argument("--static-only", action="store_true", help="Run only static lean-runtime anti-pattern checks")
    parser.add_argument("--max-bg-cpu", type=float, default=2.5)
    parser.add_argument("--max-idle-cpu", type=float, default=0.5)
    parser.add_argument("--max-footprint-mb", type=float, default=260.0)
    args = parser.parse_args()

    errors = run_static_lean_checks()
    if errors:
        print("[FAIL] Static lean-runtime checks failed:", file=sys.stderr)
        for e in errors:
            print(f"  - {e}", file=sys.stderr)
        return 1
    print("[PASS] Static lean-runtime anti-pattern checks (6/6)")

    if not args.static_only:
        live_errors = run_live_checks(args.app, args.max_bg_cpu, args.max_idle_cpu, args.max_footprint_mb)
        if live_errors:
            print("[FAIL] Live runtime performance checks failed:", file=sys.stderr)
            for e in live_errors:
                print(f"  - {e}", file=sys.stderr)
            return 1
        print("[PASS] Live runtime performance checks (background CPU, idle CPU, footprint, idle stack sample)")

    return 0


if __name__ == "__main__":
    sys.exit(main())
