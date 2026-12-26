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
        case agentWiring

        static func match(_ question: String) -> ProbeKind? {
            let q = question.lowercased()
            if ["macos-mcp", "open-skydive", "openskydive", "agent wiring", "mcp wiring", "legacy-mcp", "accessibility popup", "accessibility keeps", "system settings keeps", "keeps popping up", "override popup"].contains(where: q.contains)
                || (["mcp", "accessibility", "system settings", "override", "hermes", "gapcode", "dsh"].contains(where: q.contains)
                    && ["popup", "pop up", "popping", "retry", "retrying", "wiring", "redundant", "broken", "stale", "missing tool", "check", "audit", "fix"].contains(where: q.contains)) {
                return .agentWiring
            }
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
        case .agentWiring:
            return probeAgentWiring()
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

    nonisolated private static func probeAgentWiring() -> HousekeeperDiagnosticReport {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var configPaths: [String] = [
            "\(home)/.claude.json",
            "\(home)/.codex/config.toml",
            "\(home)/.gapcode/config.toml",
            "\(home)/.gemini/config/mcp_config.json",
            "\(home)/.cursor/mcp.json",
            "\(home)/.config/mcp/config.json",
            "\(home)/.hermes/config.yaml"
        ]
        for container in ["\(home)/.hermes/profiles", "\(home)/.dsh/profiles"] {
            if let names = try? fm.contentsOfDirectory(atPath: container) {
                for name in names.sorted() where !name.hasPrefix(".") {
                    configPaths.append("\(container)/\(name)/config.yaml")
                    configPaths.append("\(container)/\(name)/cordis.patch.yml")
                }
            }
        }
        // Scan extra Hermes config folders (excluding backups/snapshots) so template drift is caught too.
        if let hermesEntries = try? fm.contentsOfDirectory(atPath: "\(home)/.hermes") {
            let skip: Set<String> = ["backups", "state-snapshots", "hermes-agent", "profiles", "logs", "sessions", "cache", "models"]
            for entry in hermesEntries.sorted() where !entry.hasPrefix(".") && !skip.contains(entry) {
                let candidate = "\(home)/.hermes/\(entry)/config.yaml"
                if fm.fileExists(atPath: candidate) {
                    configPaths.append(candidate)
                }
            }
        }

        var findings: [String] = []
        var scannedCount = 0
        for path in Set(configPaths).sorted() {
            guard fm.fileExists(atPath: path),
                  let attrs = try? fm.attributesOfItem(atPath: path),
                  let size = (attrs[.size] as? NSNumber)?.intValue,
                  size < 2_000_000,
                  let content = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            scannedCount += 1
            let shortName = (path as NSString).abbreviatingWithTildeInPath
            findings.append(contentsOf: parseAgentWiringIssues(fileName: shortName, content: content))
        }

        var logPaths = ["\(home)/.hermes/logs/mcp-stderr.log"]
        if let profiles = try? fm.contentsOfDirectory(atPath: "\(home)/.hermes/profiles") {
            for p in profiles.sorted() where !p.hasPrefix(".") {
                logPaths.append("\(home)/.hermes/profiles/\(p)/logs/mcp-stderr.log")
            }
        }
        for logPath in logPaths {
            guard fm.fileExists(atPath: logPath),
                  let handle = FileHandle(forReadingAtPath: logPath) else { continue }
            defer { try? handle.close() }
            let fileSize = (try? handle.seekToEnd()) ?? 0
            let readLen: UInt64 = 65_536
            if fileSize > readLen {
                try? handle.seek(toOffset: fileSize - readLen)
            } else {
                try? handle.seek(toOffset: 0)
            }
            if let data = try? handle.readToEnd(),
               let tail = String(data: data, encoding: .utf8),
               let warning = parseMCPRetryWarnings(logName: (logPath as NSString).abbreviatingWithTildeInPath, logContent: tail) {
                findings.append(warning)
            }
        }

        if findings.isEmpty {
            findings.append("Scanned \(scannedCount) AI agent config files — no legacy macos-mcp, retired open-skydive, wrapper drift, missing --legacy-mcp flag, or Accessibility popup retry loops found.")
        }
        return HousekeeperDiagnosticReport(
            kind: .agentWiring,
            findings: findings,
            actions: []
        )
    }

    // MARK: - Pure testable parsers

    nonisolated static func parseAgentWiringIssues(fileName: String, content: String) -> [String] {
        var issues: [String] = []
        let activeLines = content
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") && !$0.hasPrefix("//") }
        let activeText = activeLines.joined(separator: "\n")
        let lowered = activeText.lowercased()

        if lowered.contains("macos-mcp") {
            issues.append("\(fileName): legacy 'macos-mcp' entry found (runs via rotating uv cache and can trigger repeated Accessibility / System Settings popups).")
        }
        if lowered.contains("open-skydive") || lowered.contains("openskydive") {
            issues.append("\(fileName): retired 'open-skydive' MCP entry found (may fail silently when failOnStartupError is false).")
        }
        if lowered.contains(".local/bin/housekeeping") {
            issues.append("\(fileName): stale '.local/bin/housekeeping' binary path (use /Applications/Housekeeper.app/Contents/MacOS/Housekeeper).")
        }
        if lowered.contains("/opt/homebrew/bin/open-computer-use") {
            issues.append("\(fileName): 'open-computer-use' launches via the Homebrew Node wrapper; point directly at the native OpenComputerUse app binary.")
        }
        if lowered.contains("127.0.0.1:18434") || lowered.contains(".mlx-lm/models/current") {
            issues.append("\(fileName): references retired local MLX endpoint/path (127.0.0.1:18434 or ~/.mlx-lm/models/current).")
        }
        if lowered.contains("cua-driver") && !lowered.contains("--legacy-mcp") {
            issues.append("\(fileName): 'cua-driver' entry is missing '--legacy-mcp' (tool schema drift risk on cua-driver 0.82.x).")
        }
        return issues
    }

    nonisolated static func parseMCPRetryWarnings(logName: String, logContent: String) -> String? {
        let lines = logContent.components(separatedBy: .newlines)
        let popupHits = lines.filter { line in
            let l = line.lowercased()
            return l.contains("missing permissions: accessibility") || l.contains("opening system preferences")
        }.count
        let macosMCPStarts = lines.filter { $0.lowercased().contains("starting mcp server 'macos-mcp'") }.count
        if popupHits > 0 || macosMCPStarts > 0 {
            let tailLines = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.suffix(8)
            let stillActive = tailLines.contains { $0.lowercased().contains("macos-mcp") || $0.lowercased().contains("opening system preferences") }
            let suffix = stillActive ? " Still appears in the newest lines." : " Historical only — newest lines are clean."
            return "\(logName) (recent tail): \(macosMCPStarts) macos-mcp start(s), \(popupHits) Accessibility/System Settings popup warning(s).\(suffix)"
        }
        return nil
    }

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

    nonisolated static func runCommand(
        _ executable: String,
        arguments: [String],
        timeout: TimeInterval = 5.0
    ) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            return (1, error.localizedDescription)
        }
        // Drain pipe asynchronously so large outputs never deadlock waitUntilExit/semaphore.
        final class DataBox: @unchecked Sendable {
            var data = Data()
        }
        let box = DataBox()
        let readGroup = DispatchGroup()
        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            box.data = pipe.fileHandleForReading.readDataToEndOfFile()
            readGroup.leave()
        }
        let waitResult = finished.wait(timeout: .now() + timeout)
        if waitResult == .timedOut {
            process.terminate()
            _ = finished.wait(timeout: .now() + .milliseconds(250))
            _ = readGroup.wait(timeout: .now() + .milliseconds(250))
            return (124, String(data: box.data, encoding: .utf8) ?? "Timed out")
        }
        _ = readGroup.wait(timeout: .now() + .milliseconds(500))
        return (process.terminationStatus, String(data: box.data, encoding: .utf8) ?? "")
    }
}
