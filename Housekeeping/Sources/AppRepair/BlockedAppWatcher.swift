// Housekeeping — Blocked App & Download-Flag Watcher
//
// Zero-idle-CPU watcher that reacts only when macOS's Gatekeeper/quarantine UI
// (`CoreServicesUIAgent`) or System Settings activates after the user tries to
// open a newly downloaded app. Surfaces a menu bar badge and a 1-click
// "Approve & Open" prompt that clears ONLY `com.apple.quarantine` (never
// touching code signatures or disabling Gatekeeper).

import Foundation
import AppKit

public struct BlockedAppCandidate: Identifiable, Sendable, Equatable {
    public var id: String { path }
    public let name: String
    public let path: String
    public let sourceApp: String?
    public let detectedAt: Date

    public var url: URL { URL(fileURLWithPath: path) }
    public var folderLabel: String {
        let dir = url.deletingLastPathComponent().path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if dir == "/Applications" { return "/Applications" }
        if dir.hasPrefix(home) { return "~" + dir.dropFirst(home.count) }
        return dir
    }
}

@MainActor
public final class BlockedAppWatcher: ObservableObject {
    public static let shared = BlockedAppWatcher()

    public static let autoPopupKey = "housekeeping.autoPopupBlockedApps"

    @Published public private(set) var pendingApp: BlockedAppCandidate?
    @Published public private(set) var recentQuarantinedApps: [BlockedAppCandidate] = []
    @Published public var actionMessage: String?
    @Published public private(set) var showPrivacyFallback = false
    @Published public private(set) var isApproving = false

    private var observers: [NSObjectProtocol] = []
    private var dismissedPaths: Set<String> = []
    private var lastDetectionCheck = Date.distantPast
    private var isStarted = false
    private var detectionTask: Task<Void, Never>?

    public var onBlockedAppDetected: ((BlockedAppCandidate) -> Void)?

    private init() {
        UserDefaults.standard.register(defaults: [Self.autoPopupKey: true])
    }

    public func start() {
        guard !isStarted else { return }
        isStarted = true

        let wsCenter = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didLaunchApplicationNotification
        ]
        for name in names {
            let obs = wsCenter.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                let bundleID = app.bundleIdentifier ?? ""
                Task { @MainActor in
                    self?.handleActivatedApp(bundleID: bundleID)
                }
            }
            observers.append(obs)
        }
    }

    public func stop() {
        detectionTask?.cancel()
        detectionTask = nil
        let wsCenter = NSWorkspace.shared.notificationCenter
        for obs in observers {
            wsCenter.removeObserver(obs)
        }
        observers.removeAll()
        isStarted = false
    }

    public func dismissPending() {
        if let pending = pendingApp {
            dismissedPaths.insert(pending.path)
        }
        pendingApp = nil
        actionMessage = nil
        showPrivacyFallback = false
    }

    /// Lightweight check run when the user opens the menu bar panel, in case
    /// Gatekeeper's dialog appeared while `syspolicyd` was still logging.
    public func refreshPendingIfNeeded() {
        guard pendingApp == nil else { return }
        let dismissed = dismissedPaths
        Task.detached(priority: .userInitiated) {
            let detected = Self.detectMostLikelyBlockedApp(excluding: dismissed)
            await MainActor.run {
                guard self.pendingApp == nil, let detected else { return }
                self.pendingApp = detected
                self.actionMessage = nil
                self.showPrivacyFallback = false
                if !self.recentQuarantinedApps.contains(where: { $0.path == detected.path }) {
                    self.recentQuarantinedApps.insert(detected, at: 0)
                }
            }
        }
    }

    public func refreshQuarantinedList() {
        Task.detached(priority: .userInitiated) {
            let candidates = Self.scanUnapprovedQuarantinedApps(limitToRecentSeconds: nil)
            await MainActor.run {
                self.recentQuarantinedApps = candidates
            }
        }
    }

    public func approveAndOpen(_ candidate: BlockedAppCandidate) {
        guard !isApproving else { return }
        isApproving = true
        actionMessage = nil
        showPrivacyFallback = false

        Task {
            await AppRepairEngine.shared.clearDownloadFlag(url: candidate.url)
            let outcome = AppRepairEngine.shared.latestOutcome
            isApproving = false

            if let outcome, outcome.succeeded {
                recentQuarantinedApps.removeAll { $0.path == candidate.path }

                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                NSWorkspace.shared.openApplication(at: candidate.url, configuration: config) { _, error in
                    Task { @MainActor in
                        if let error {
                            self.pendingApp = candidate
                            self.showPrivacyFallback = true
                            self.actionMessage = "Cleared the download flag on \(candidate.name), but macOS still refused to launch it (\(error.localizedDescription)). Click Open Privacy & Security to allow it."
                        } else {
                            self.pendingApp = nil
                            self.dismissedPaths.remove(candidate.path)
                            self.showPrivacyFallback = false
                        }
                    }
                }
            } else {
                self.pendingApp = candidate
                self.showPrivacyFallback = true
                actionMessage = (outcome?.message ?? "Could not clear the download flag on \(candidate.name).") + " Click Open Privacy & Security to allow it in System Settings."
            }
        }
    }

    public func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Security") {
            NSWorkspace.shared.open(url)
        }
    }

    private func handleActivatedApp(bundleID: String) {
        // CoreServicesUIAgent presents Gatekeeper's "cannot be verified / not opened" dialog.
        guard bundleID == "com.apple.coreservices.uiagent" else { return }
        let now = Date()
        guard now.timeIntervalSince(lastDetectionCheck) > 1.5 else { return }
        lastDetectionCheck = now

        let dismissed = dismissedPaths
        let autoPopup = UserDefaults.standard.bool(forKey: Self.autoPopupKey)

        detectionTask?.cancel()
        detectionTask = Task.detached(priority: .userInitiated) {
            // Try quickly after Gatekeeper triggers, then retry once for slow
            // syspolicyd verification / notarization log flushes.
            let delays: [UInt64] = [250_000_000, 1_100_000_000]
            for delay in delays {
                try? await Task.sleep(nanoseconds: delay)
                if Task.isCancelled { return }
                if let detected = Self.detectMostLikelyBlockedApp(excluding: dismissed) {
                    await MainActor.run {
                        self.pendingApp = detected
                        self.actionMessage = nil
                        self.showPrivacyFallback = false
                        if !self.recentQuarantinedApps.contains(where: { $0.path == detected.path }) {
                            self.recentQuarantinedApps.insert(detected, at: 0)
                        }
                        if autoPopup {
                            self.onBlockedAppDetected?(detected)
                        }
                    }
                    return
                }
            }
        }
    }

    // MARK: - Pure / Off-Main Detection Helpers

    /// Parses a `com.apple.quarantine` extended attribute value (`flags;timestamp;agent;uuid`).
    /// Returns `true` if bit `0x0040` (already passed/approved by user) is NOT set.
    public nonisolated static func isUnapprovedQuarantineAttribute(_ rawValue: String) -> (unapproved: Bool, sourceApp: String?) {
        let parts = rawValue.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ";", omittingEmptySubsequences: false)
        guard let hexPart = parts.first, let flags = UInt32(hexPart, radix: 16) else {
            return (true, nil)
        }
        let userApprovedBit: UInt32 = 0x0040
        let source = parts.count > 2 && !parts[2].isEmpty ? String(parts[2]) : nil
        return ((flags & userApprovedBit) == 0, source)
    }

    /// Extracts an `.app` bundle path from recent `syspolicyd` / `CoreServicesUIAgent` compact log text.
    /// Handles `file://` URLs with percent-encoding, quoted paths with spaces, and nested `Contents/...` paths.
    public nonisolated static func extractAppPath(
        fromGatekeeperLog logText: String,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> String? {
        for rawLine in logText.split(separator: "\n").reversed() {
            let line = String(rawLine)
            guard let appRange = line.range(of: ".app") else { continue }
            let prefix = line[..<appRange.upperBound]

            // First handle explicit file:///... URLs (e.g. file:///Applications/My%20App.app).
            if let fileURLRange = prefix.range(of: "file://", options: .backwards) {
                let rawURLPath = String(prefix[fileURLRange.upperBound...])
                let decoded = (rawURLPath.removingPercentEncoding ?? rawURLPath)
                    .trimmingCharacters(in: CharacterSet(charactersIn: " \"'()[]"))
                if decoded.hasPrefix("/"), decoded.hasSuffix(".app"), fileExists(decoded) {
                    return decoded
                }
            }

            if let slashIdx = prefix.lastIndex(of: "/") {
                // Walk backwards across valid path characters to the leading "/".
                var start = slashIdx
                while start > prefix.startIndex {
                    let prev = prefix.index(before: start)
                    let ch = prefix[prev]
                    if ch == "\"" || ch == "'" || ch == "(" || ch == "[" || ch == "=" || ch == ":" {
                        break
                    }
                    if ch == " " {
                        // Allow spaces inside "/Applications/My App.app" only if an earlier root exists.
                        let before = prefix[..<prev]
                        if before.contains("/Applications") || before.contains("/Users/") || before.contains("/Downloads") || before.contains("/Desktop") {
                            start = prev
                            continue
                        }
                        break
                    }
                    start = prev
                }
                let rawCandidate = String(prefix[start...]).trimmingCharacters(in: .whitespaces)
                let candidate = rawCandidate.removingPercentEncoding ?? rawCandidate
                if candidate.hasPrefix("/"), candidate.hasSuffix(".app"), fileExists(candidate) {
                    return candidate
                }
            }
        }
        return nil
    }

    private nonisolated static func detectMostLikelyBlockedApp(excluding dismissed: Set<String>) -> BlockedAppCandidate? {
        let logText = readRecentGatekeeperLogs()
        if let logPath = extractAppPath(fromGatekeeperLog: logText),
           !dismissed.contains(logPath),
           let candidate = buildCandidateIfQuarantined(atPath: logPath, requireUnapproved: false) {
            return candidate
        }
        // Only auto-pick from apps touched/added in the last 3 minutes so we never
        // surface an unrelated old unapproved app (such as a months-old download).
        let recent = scanUnapprovedQuarantinedApps(limitToRecentSeconds: 180)
        return recent.first { !dismissed.contains($0.path) }
    }

    public nonisolated static func scanUnapprovedQuarantinedApps(limitToRecentSeconds: TimeInterval?) -> [BlockedAppCandidate] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let roots = [
            "/Applications",
            "\(home)/Applications",
            "\(home)/Downloads",
            "\(home)/Desktop"
        ]
        var found: [(candidate: BlockedAppCandidate, scoreDate: Date)] = []
        let now = Date()

        for root in roots {
            guard let items = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for item in items where item.lowercased().hasSuffix(".app") {
                let fullPath = "\(root)/\(item)"
                if fullPath.hasSuffix("/Housekeeper.app") { continue }
                guard let candidate = buildCandidateIfQuarantined(atPath: fullPath, requireUnapproved: true) else { continue }
                let vals = try? URL(fileURLWithPath: fullPath).resourceValues(forKeys: [.contentAccessDateKey, .addedToDirectoryDateKey, .contentModificationDateKey])
                let touchDate = [vals?.contentAccessDate, vals?.addedToDirectoryDate, vals?.contentModificationDate]
                    .compactMap { $0 }
                    .max() ?? Date.distantPast
                if let limit = limitToRecentSeconds, now.timeIntervalSince(touchDate) > limit {
                    continue
                }
                found.append((candidate, touchDate))
            }
        }

        return found
            .sorted { $0.scoreDate > $1.scoreDate }
            .map(\.candidate)
    }

    private nonisolated static func buildCandidateIfQuarantined(atPath path: String, requireUnapproved: Bool) -> BlockedAppCandidate? {
        let len = getxattr(path, "com.apple.quarantine", nil, 0, 0, 0)
        guard len > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: len + 1)
        let readLen = getxattr(path, "com.apple.quarantine", &buffer, len, 0, 0)
        guard readLen > 0 else { return nil }
        let raw = String(cString: buffer)
        let parsed = isUnapprovedQuarantineAttribute(raw)
        if requireUnapproved && !parsed.unapproved { return nil }
        let url = URL(fileURLWithPath: path)
        return BlockedAppCandidate(
            name: url.deletingPathExtension().lastPathComponent,
            path: path,
            sourceApp: parsed.sourceApp,
            detectedAt: Date()
        )
    }

    private nonisolated static func readRecentGatekeeperLogs() -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        process.arguments = [
            "show", "--last", "15s", "--style", "compact",
            "--predicate", "process == \"syspolicyd\" OR process == \"CoreServicesUIAgent\""
        ]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return ""
        }
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now() + 2.5)
        timer.setEventHandler {
            if process.isRunning { process.terminate() }
        }
        timer.resume()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timer.cancel()
        return String(data: data, encoding: .utf8) ?? ""
    }
}
