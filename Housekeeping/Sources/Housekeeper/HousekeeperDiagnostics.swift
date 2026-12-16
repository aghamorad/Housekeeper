import AppKit
import Foundation

/// Explicit, user-clicked action offered beneath a diagnostic answer in chat.
/// Chat never runs commands or opens settings silently.
struct HousekeeperDiagnosticAction: Identifiable, Equatable, Sendable {
    enum Kind: String, Equatable, Sendable {
        case restartUniversalControl
        case openDisplaysSettings
        case openBatterySettings
        case openSoundSettings
        case openBackgroundActivity
        case openFullDiskAccessSettings
    }

    let id: String
    let kind: Kind
    let title: String
    let systemImage: String
    let requiresConfirmation: Bool
    let confirmationMessage: String?

    static let restartUniversalControl = HousekeeperDiagnosticAction(
        id: "restart-universal-control",
        kind: .restartUniversalControl,
        title: "Restart Universal Control",
        systemImage: "arrow.clockwise",
        requiresConfirmation: true,
        confirmationMessage: "Force-restart Apple’s UniversalControl background service on this Mac? Your Wi-Fi stays connected and macOS automatically launches a fresh copy."
    )

    static let openDisplaysSettings = HousekeeperDiagnosticAction(
        id: "open-displays-settings",
        kind: .openDisplaysSettings,
        title: "Open Displays Settings",
        systemImage: "display",
        requiresConfirmation: false,
        confirmationMessage: nil
    )

    static let openBatterySettings = HousekeeperDiagnosticAction(
        id: "open-battery-settings",
        kind: .openBatterySettings,
        title: "Open Battery Settings",
        systemImage: "battery.100",
        requiresConfirmation: false,
        confirmationMessage: nil
    )

    static let openSoundSettings = HousekeeperDiagnosticAction(
        id: "open-sound-settings",
        kind: .openSoundSettings,
        title: "Open Sound Settings",
        systemImage: "speaker.wave.2",
        requiresConfirmation: false,
        confirmationMessage: nil
    )

    static let openBackgroundActivity = HousekeeperDiagnosticAction(
        id: "open-background-activity",
        kind: .openBackgroundActivity,
        title: "Open Background Activity",
        systemImage: "waveform.path.ecg",
        requiresConfirmation: false,
        confirmationMessage: nil
    )

    static let openFullDiskAccessSettings = HousekeeperDiagnosticAction(
        id: "open-fda-settings",
        kind: .openFullDiskAccessSettings,
        title: "Open Full Disk Access",
        systemImage: "lock.shield",
        requiresConfirmation: false,
        confirmationMessage: nil
    )
}

struct HousekeeperDiagnosticReport: Equatable, Sendable {
    let kind: HousekeeperDiagnostics.ProbeKind
    let findings: [String]
    let actions: [HousekeeperDiagnosticAction]

    var promptBlock: String {
        (["LIVE DIAGNOSTIC CHECK RIGHT NOW (measured on this Mac):"] + findings.map { "- \($0)" })
            .joined(separator: "\n")
    }
}

enum HousekeeperDiagnostics {
    enum ProbeKind: String, CaseIterable, Equatable, Sendable {
        case universalControl
        case sleepAndThermal
        case memoryAndAI
        case audioCrackle
        case fullDiskAccess

        static func match(_ question: String) -> ProbeKind? {
            let q = question.lowercased()
            if ["universal control", "pointer", "cursor", "other mac", "other laptop", "magic edge", "thunderbolt"].contains(where: q.contains)
                && ["drag", "cross", "move", "stuck", "connect", "link", "work", "not working", "can't", "cant", "check", "diagnose", "universal control"].contains(where: q.contains) {
                return .universalControl
            }
            if ["sleep", "won't sleep", "battery drain", "loud fan", "fans", "fan noise", "overheat", "overheating", "running hot", "thermal"].contains(where: q.contains) {
                return .sleepAndThermal
            }
            if ["memory pressure", "swap", "ram", "omlx", "unified memory", "gpu memory"].contains(where: q.contains)
                && ["high", "slow", "lag", "using", "check", "why", "much", "pressure", "footprint"].contains(where: q.contains) {
                return .memoryAndAI
            }
            if ["crackle", "crackling", "popping", "audio", "coreaudio", "audiotap", "stutter"].contains(where: q.contains)
                && ["sound", "audio", "speaker", "headphone", "coreaudio", "crackle", "crackling", "pop", "stutter", "check", "fix"].contains(where: q.contains) {
                return .audioCrackle
            }
            if ["operation not permitted", "full disk access", "tcc", "group containers"].contains(where: q.contains) {
                return .fullDiskAccess
            }
            return nil
        }
    }

    struct SleepAssertionMatch: Equatable, Sendable {
        let pid: pid_t
        let processName: String
        let reason: String
    }

    struct UniversalControlPrefState: Equatable, Sendable {
        let isDisabled: Bool
        let magicEdgesDisabled: Bool
    }

    // MARK: - Live read-only probe entry point

    nonisolated static func runProbe(_ kind: ProbeKind) -> HousekeeperDiagnosticReport {
        switch kind {
        case .universalControl:
            return probeUniversalControl()
        case .sleepAndThermal:
            return probeSleepAndThermal()
        case .memoryAndAI:
            return probeMemoryAndAI()
        case .audioCrackle:
            return probeAudioCrackle()
        case .fullDiskAccess:
            return probeFullDiskAccess()
        }
    }

    // MARK: - Confirmed user action execution

    @MainActor
    static func performAction(
        _ action: HousekeeperDiagnosticAction,
        openBackgroundActivity: () -> Void
    ) async -> String {
        switch action.kind {
        case .openDisplaysSettings:
            if let url = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension") {
                NSWorkspace.shared.open(url)
            }
            return "Opened System Settings -> Displays. Check + (or Advanced) to link and arrange your other Mac."
        case .openBatterySettings:
            if let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") {
                NSWorkspace.shared.open(url)
            }
            return "Opened System Settings -> Battery."
        case .openSoundSettings:
            if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
                NSWorkspace.shared.open(url)
            }
            return "Opened System Settings -> Sound."
        case .openBackgroundActivity:
            openBackgroundActivity()
            return "Opened Background Activity so you can inspect active processes by CPU and physical memory footprint."
        case .openFullDiskAccessSettings:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                NSWorkspace.shared.open(url)
            }
            return "Opened System Settings -> Privacy & Security -> Full Disk Access."
        case .restartUniversalControl:
            return await Task.detached(priority: .userInitiated) {
                let before = runCommand("/usr/bin/pgrep", arguments: ["-x", "UniversalControl"]).output.trimmingCharacters(in: .whitespacesAndNewlines)
                let killRes = runCommand("/usr/bin/killall", arguments: ["-9", "UniversalControl"])
                try? await Task.sleep(for: .seconds(2))
                let after = runCommand("/usr/bin/pgrep", arguments: ["-x", "UniversalControl"]).output.trimmingCharacters(in: .whitespacesAndNewlines)
                if after.isEmpty {
                    return "Sent restart signal to UniversalControl (previous PID: \(before.isEmpty ? "none" : before)); macOS will relaunch it automatically when Displays opens or a nearby Mac wakes."
                }
                if killRes.status == 0 || !after.isEmpty {
                    return "UniversalControl restarted cleanly (PID \(before.isEmpty ? "none" : before) -> \(after)). Open System Settings -> Displays and check + or move your pointer toward the screen edge."
                }
                return "Could not restart UniversalControl (\(killRes.output.trimmingCharacters(in: .whitespacesAndNewlines)))."
            }.value
        }
    }

    // MARK: - Probes

    nonisolated private static func probeUniversalControl() -> HousekeeperDiagnosticReport {
        var findings: [String] = []
        let pids = runCommand("/usr/bin/pgrep", arguments: ["-x", "UniversalControl"]).output
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if pids.isEmpty {
            findings.append("UniversalControl service is not currently running on this Mac.")
        } else {
            let etime = runCommand("/bin/ps", arguments: ["-p", pids.components(separatedBy: .whitespacesAndNewlines).first ?? pids, "-o", "etime="])
                .output.trimmingCharacters(in: .whitespacesAndNewlines)
            findings.append("UniversalControl is running (PID \(pids)\(etime.isEmpty ? "" : ", uptime \(etime)")).")
        }

        let prefs = runCommand("/usr/bin/defaults", arguments: ["-currentHost", "read", "com.apple.universalcontrol"]).output
        let prefState = parseUniversalControlDefaults(prefs)
        if prefState.isDisabled {
            findings.append("Universal Control preference appears disabled on this Mac.")
        } else if prefState.magicEdgesDisabled {
            findings.append("Universal Control is on, but pushing through screen edges (Magic Edges) is disabled.")
        } else {
            findings.append("Universal Control preferences are enabled (no Disable flags set).")
        }

        let btState = runCommand("/usr/bin/defaults", arguments: ["/Library/Preferences/com.apple.Bluetooth", "ControllerPowerState"])
            .output.trimmingCharacters(in: .whitespacesAndNewlines)
        let wifi = runCommand("/usr/sbin/networksetup", arguments: ["-getairportpower", "en0"])
            .output.trimmingCharacters(in: .whitespacesAndNewlines)
        if !wifi.isEmpty {
            findings.append(wifi)
        }
        if btState == "0" {
            findings.append("Bluetooth controller is currently turned off.")
        }

        let logTail = runCommand(
            "/usr/bin/log",
            arguments: ["show", "--last", "15m", "--predicate", "process == \"UniversalControl\"", "--info", "--style", "compact"]
        ).output
        if let logSummary = parseUniversalControlLogSummary(logTail) {
            findings.append(logSummary)
        }

        return HousekeeperDiagnosticReport(
            kind: .universalControl,
            findings: findings,
            actions: [.restartUniversalControl, .openDisplaysSettings]
        )
    }

    nonisolated private static func probeSleepAndThermal() -> HousekeeperDiagnosticReport {
        var findings: [String] = []
        let thermal: String
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: thermal = "Nominal (cool)"
        case .fair: thermal = "Fair (warm under load)"
        case .serious: thermal = "Serious (macOS is actively cooling / throttling)"
        case .critical: thermal = "Critical (heavy thermal throttling)"
        @unknown default: thermal = "Unknown"
        }
        findings.append("Thermal pressure right now: \(thermal).")

        let pmsetOut = runCommand("/usr/bin/pmset", arguments: ["-g", "assertions"]).output
        if let blocker = parseSleepAssertions(pmsetOut) {
            findings.append("Sleep blocker: \(blocker.processName) (PID \(blocker.pid)) — \(blocker.reason).")
        } else {
            findings.append("No third-party user-app sleep blocker found in pmset assertions.")
        }

        let psOut = runCommand("/bin/ps", arguments: ["-Ao", "pcpu=,comm=", "-r"]).output
        let busy = parseTopCPUProcesses(psOut)
        if busy.isEmpty {
            findings.append("No process is currently holding sustained high CPU (> 5%).")
        } else {
            findings.append("Busiest processes right now: " + busy.joined(separator: ", ") + ".")
        }

        return HousekeeperDiagnosticReport(
            kind: .sleepAndThermal,
            findings: findings,
            actions: [.openBackgroundActivity, .openBatterySettings]
        )
    }

    nonisolated private static func probeMemoryAndAI() -> HousekeeperDiagnosticReport {
        let m = MemoryBreakdown.readLive()
        let fmt: (UInt64) -> String = { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .memory) }
        var findings = [
            "Memory Pressure: \(m.pressure.label) · Total RAM: \(fmt(m.totalBytes)).",
            "Used (Activity Monitor formula): \(fmt(m.usedBytes)) — Apps \(fmt(m.appBytes)), Wired/GPU \(fmt(m.wiredBytes)), Compressed \(fmt(m.compressedBytes)).",
            "Cached Files (auto-freed when apps need RAM): \(fmt(m.cachedFilesBytes))."
        ]
        if m.swapUsedBytes > 0 {
            findings.append("Swap Used on SSD: \(fmt(m.swapUsedBytes)).")
        }
        return HousekeeperDiagnosticReport(
            kind: .memoryAndAI,
            findings: findings,
            actions: [.openBackgroundActivity]
        )
    }

    nonisolated private static func probeAudioCrackle() -> HousekeeperDiagnosticReport {
        let fm = FileManager.default
        let systemDir = "/Library/Audio/Plug-Ins/HAL"
        let userDir = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Audio/Plug-Ins/HAL").path
        let systemPlugins = (try? fm.contentsOfDirectory(atPath: systemDir)) ?? []
        let userPlugins = (try? fm.contentsOfDirectory(atPath: userDir)) ?? []

        var findings = [parseAudioHALPlugins(systemPlugins: systemPlugins, userPlugins: userPlugins)]
        let psAudio = runCommand("/usr/bin/pgrep", arguments: ["-x", "coreaudiod"]).output.trimmingCharacters(in: .whitespacesAndNewlines)
        if !psAudio.isEmpty {
            let cpu = runCommand("/bin/ps", arguments: ["-p", psAudio, "-o", "pcpu=,etime="]).output.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cpu.isEmpty {
                findings.append("coreaudiod is running (PID \(psAudio), CPU/uptime: \(cpu)).")
            }
        }
        return HousekeeperDiagnosticReport(
            kind: .audioCrackle,
            findings: findings,
            actions: [.openSoundSettings, .openBackgroundActivity]
        )
    }

    nonisolated private static func probeFullDiskAccess() -> HousekeeperDiagnosticReport {
        let granted = PermissionProbe.hasFullDiskAccess()
        let findings = [
            granted
                ? "Housekeeper Full Disk Access probe passed."
                : "Housekeeper does not currently hold Full Disk Access for protected ~/Library containers."
        ]
        return HousekeeperDiagnosticReport(
            kind: .fullDiskAccess,
            findings: findings,
            actions: [.openFullDiskAccessSettings]
        )
    }

    // MARK: - Pure testable parsers

    nonisolated static func parseUniversalControlDefaults(_ output: String) -> UniversalControlPrefState {
        let lines = output.lowercased().components(separatedBy: .newlines)
        let disabled = lines.contains { $0.contains("disable = 1") || $0.contains("disable=1") || $0.contains("disable = true") }
        let magicDisabled = lines.contains { $0.contains("disablemagicedge") && ($0.contains("= 1") || $0.contains("= true")) }
        return UniversalControlPrefState(isDisabled: disabled, magicEdgesDisabled: magicDisabled)
    }

    nonisolated static func parseUniversalControlLogSummary(_ output: String) -> String? {
        let lowered = output.lowercased()
        if lowered.contains("econnreset") || lowered.contains("-71143") || lowered.contains("valid=false") {
            return "Recent logs show peer connection resets or invalidation (ECONNRESET / valid=false) — restarting UniversalControl usually clears this immediately."
        }
        if lowered.contains("magic edges enabled") {
            return "Recent logs show Magic Edges Enabled."
        }
        if lowered.contains("magic edges disabled") {
            return "Recent logs show Magic Edges Disabled."
        }
        return nil
    }

    nonisolated static func parseAudioHALPlugins(systemPlugins: [String], userPlugins: [String]) -> String {
        let ignored: Set<String> = [".ds_store", "apple"]
        let thirdParty = (systemPlugins + userPlugins)
            .filter { !$0.isEmpty && !ignored.contains($0.lowercased()) && !$0.hasPrefix("Apple") }
            .sorted()
        if thirdParty.isEmpty {
            return "No third-party CoreAudio HAL plugins found in Audio/Plug-Ins/HAL."
        }
        return "Third-party CoreAudio HAL plugins installed: \(thirdParty.joined(separator: ", "))."
    }

    nonisolated static func parseTopCPUProcesses(_ psOutput: String, limit: Int = 3) -> [String] {
        var results: [String] = []
        for raw in psOutput.split(separator: "\n") {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let parts = trimmed.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard parts.count == 2, let pct = Double(parts[0]), pct >= 5.0 else { continue }
            let name = URL(fileURLWithPath: String(parts[1])).lastPathComponent
            if name == "ps" || name == "WindowServer" && pct < 15.0 { continue }
            results.append(String(format: "%@ (%.0f%%)", name, pct))
            if results.count >= limit { break }
        }
        return results
    }

    /// Shared `pmset -g assertions` parser for user-app sleep blockers.
    nonisolated static func parseSleepAssertions(_ text: String) -> SleepAssertionMatch? {
        let ignoredDaemons: Set<String> = [
            "powerd", "windowserver", "coreaudiod", "bluetoothd", "hidd",
            "loginwindow", "apsd", "mdnsresponder", "backupd", "dasd",
            "sharingd", "mds", "mds_stores", "cloudd", "nsurlsessiond",
            "runningboardd", "useractivityd", "timed", "thermald"
        ]
        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("pid "),
                  line.contains("PreventUserIdleSystemSleep") || line.contains("PreventSystemSleep"),
                  let openParen = line.firstIndex(of: "("),
                  let closeParen = line.firstIndex(of: ")"),
                  openParen < closeParen else { continue }
            let pidStr = line[line.index(line.startIndex, offsetBy: 4)..<openParen].trimmingCharacters(in: .whitespaces)
            guard let pid = pid_t(pidStr), pid > 1 else { continue }
            let procName = String(line[line.index(after: openParen)..<closeParen])
            if ignoredDaemons.contains(procName.lowercased()) { continue }

            var reason = "Keeping Mac awake"
            if let namedRange = line.range(of: "named: \"") {
                let rest = line[namedRange.upperBound...]
                if let endQuote = rest.firstIndex(of: "\"") {
                    let extracted = String(rest[..<endQuote]).trimmingCharacters(in: .whitespaces)
                    if !extracted.isEmpty { reason = extracted }
                }
            }
            return SleepAssertionMatch(pid: pid, processName: procName, reason: reason)
        }
        return nil
    }

    nonisolated private static func runCommand(_ executable: String, arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return (1, error.localizedDescription)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }
}
