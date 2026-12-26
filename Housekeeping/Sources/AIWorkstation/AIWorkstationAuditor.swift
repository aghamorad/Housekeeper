// Housekeeper — AI Workstation Health Auditor & Safe Wiring Fixer
//
// Public, privacy-clean engine for auditing AI agent MCP configurations,
// running MCP server processes, stuck user LaunchAgents, macOS 26/27
// permission splits, disposable AI cache leftovers, local model RAM fit,
// universal skill symlink parity, external-drive dangling symlinks, and
// local loopback AI endpoints / companion devices.
//
// Every scan is strictly read-only. Every edit requires an explicit preview
// and user click, backs up the original file to ~/.Trash before writing,
// validates staged syntax before replacing the agreed original.

import Foundation
import AppKit
import CryptoKit
import Darwin

// MARK: - Models

enum AIWiringSeverity: String, Codable, Equatable, Sendable {
    case critical
    case warning
    case info

    var label: String {
        switch self {
        case .critical: return "Action Needed"
        case .warning: return "Worth Fixing"
        case .info: return "Note"
        }
    }
}

struct AIWiringFinding: Identifiable, Equatable, Sendable {
    let id: String
    let filePath: String
    let displayPath: String
    let severity: AIWiringSeverity
    let title: String
    let detail: String
    let fixProposal: AIWiringFixProposal?
}

enum AIWiringFixKind: String, Codable, Equatable, Sendable {
    case removeMacOSMCP
    case removeOpenSkydive
    case fixHousekeeperPath
    case useDirectOpenComputerUse
    case addLegacyMCPFlag
}

struct AIWiringFixProposal: Identifiable, Equatable, Sendable {
    let id: String
    let kind: AIWiringFixKind
    let filePath: String
    let displayPath: String
    let summary: String
    let reviewedDigest: Data
    let beforeSnippet: String
    let afterSnippet: String
}

struct AIWiringApplyResult: Equatable, Sendable {
    let succeeded: Bool
    let message: String
    let backupPath: String?
}

struct AIMCPWasteFlag: Identifiable, Equatable, Sendable {
    enum Kind: String, Equatable, Sendable {
        case targetAppClosed
        case duplicateSpawn
    }

    let id: String
    let kind: Kind
    let serverLabel: String
    let targetAppName: String?
    let pids: [pid_t]
    let memoryBytes: UInt64
    let summary: String
    let whyThisHappens: String
    let registeredInConfigs: [String]
}

struct AIRunningServiceGroup: Identifiable, Equatable, Sendable {
    let id: String
    let ownerName: String
    let ownerPID: Int32
    let processCount: Int
    let totalMemoryBytes: UInt64
    let serverNames: [String]
    var serverCounts: [String: Int] = [:]
    var wasteFlags: [AIMCPWasteFlag] = []
}

enum AILaunchAgentIssueKind: String, Equatable, Sendable {
    case nonZeroExit
    case fastRetryLoop
    case failingFastLoop
}

struct AILaunchAgentPlistInfo: Equatable, Sendable {
    let label: String
    let displayPath: String
    let throttleInterval: Int?
    let keepAlive: Bool
    let startInterval: Int?
    let standardErrorPath: String?
    let lastStderrLine: String?
}

struct AIStuckLaunchAgent: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    let pid: String
    let exitCode: Int
    let explanation: String
    var issueKind: AILaunchAgentIssueKind = .nonZeroExit
    var throttleInterval: Int? = nil
    var lastStderrLine: String? = nil
    var plistDisplayPath: String? = nil
    var isHarmless: Bool = false
    var costVerdict: String = "Check log for details"
}

struct AIPermissionEntry: Identifiable, Equatable, Sendable {
    let id: String
    let appName: String
    let appPath: String
    let accessibility: PermissionStatus
    let screenRecording: PermissionStatus
    let fullDiskAccess: PermissionStatus?
    let note: String?

    enum PermissionStatus: String, Equatable, Sendable {
        case granted = "Granted"
        case missing = "Needs Grant"
        case unknown = "Not Checked"
    }
}

struct AILeftoverItem: Identifiable, Equatable, Sendable {
    let id: String
    let path: String
    let displayPath: String
    let category: String
    let reason: String
    let sizeBytes: Int64
    var isSelected: Bool
}

struct AISkillStoreHealth: Identifiable, Equatable, Sendable {
    let id: String
    let storeName: String
    let displayPath: String
    let linkedCount: Int
    let canonicalCount: Int
    let brokenLinks: [String]
    let missingCount: Int

    var isHealthy: Bool { brokenLinks.isEmpty && missingCount == 0 }
}

struct AISkillCommitEntry: Identifiable, Equatable, Codable, Sendable {
    var id: String { sha }
    let sha: String
    let shortSHA: String
    let date: String
    let subject: String

    enum CodingKeys: String, CodingKey {
        case sha
        case shortSHA = "short_sha"
        case date
        case subject
    }
}

struct AISkillCatalogItem: Identifiable, Equatable, Codable, Sendable {
    var id: String { name }
    let name: String
    let description: String
    let sha256Short: String
    let modifiedAt: String
    let sizeBytes: Int64

    enum CodingKeys: String, CodingKey {
        case name
        case description
        case sha256Short = "sha256_short"
        case modifiedAt = "modified_at"
        case sizeBytes = "size_bytes"
    }
}

struct AISkillCloudUploadEntry: Equatable, Codable, Sendable {
    let service: String
    let uploadedCommit: String
    let uploadedAt: String
}

struct AISkillsSyncSnapshot: Equatable, Sendable {
    var syncState: String = "local_only"
    var statusLabel: String = "Not checked online yet"
    var statusDetail: String = "Click Check Now to compare your local skills with GitHub."
    var role: String = "publisher"
    var repoPath: String = ""
    var canonicalPath: String = ""
    var backupDir: String = ""
    var remoteBranch: String = "origin/main"
    var lastCheckAt: String? = nil
    var lastSuccessfulCheckAt: String? = nil
    var lastBackupAt: String? = nil
    var localCommit: String = ""
    var localCommitSubject: String = ""
    var remoteCommit: String = ""
    var aheadCount: Int = 0
    var behindCount: Int = 0
    var dirtyFiles: [String] = []
    var canonicalSkillCount: Int = 0
    var stores: [AISkillStoreHealth] = []
    var recentCommits: [AISkillCommitEntry] = []
    var skills: [AISkillCatalogItem] = []
    var hasSyncHelper: Bool = false

    static let empty = AISkillsSyncSnapshot()

    var needsAttention: Bool {
        syncState == "offline" || syncState == "behind" || syncState == "diverged"
            || stores.contains { !$0.isHealthy }
    }
}

struct AIEndpointStatus: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    let host: String
    let port: Int
    let isReachable: Bool
    let isCustom: Bool
}

struct AIRAMFitAssessment: Equatable, Sendable {
    let fitsComfortably: Bool
    let estimatedNeededBytes: UInt64
    let shortfallBytes: UInt64
    let message: String
}

struct AIWorkstationSnapshot: Equatable, Sendable {
    var scannedAt: Date = Date()
    var scannedConfigCount: Int = 0
    var wiringFindings: [AIWiringFinding] = []
    var logWarnings: [String] = []
    var serviceGroups: [AIRunningServiceGroup] = []
    var stuckAgents: [AIStuckLaunchAgent] = []
    var hermesGatewayPID: Int32? = nil
    var hermesActiveAgents: Int = 0
    var permissions: [AIPermissionEntry] = []
    var leftovers: [AILeftoverItem] = []
    var canonicalSkillCount: Int = 0
    var skillStores: [AISkillStoreHealth] = []
    var skillsSync: AISkillsSyncSnapshot = .empty
    var danglingSymlinks: [String] = []
    var mountedExternalVolumes: [String] = []
    var awdlPresent: Bool = false
    var universalControlRunning: Bool = false
    var endpoints: [AIEndpointStatus] = []
    var freeMemoryBytes: UInt64 = 0
    var memoryPressure: String = "Normal"
}

// MARK: - Observable Store

@MainActor
final class AIWorkstationStore: ObservableObject {
    static let shared = AIWorkstationStore()

    nonisolated static let customEndpointsKey = "housekeeper.aiWorkstation.customEndpoints"

    @Published private(set) var snapshot = AIWorkstationSnapshot()
    @Published private(set) var isScanning = false
    @Published var statusMessage: String? = nil
    @Published var lastError: String? = nil
    @Published var selectedLeftoverIDs: Set<String> = []
    @Published var customEndpointInput: String = ""
    @Published var cloudUploads: [String: AISkillCloudUploadEntry] = [:]
    @Published private(set) var isRunningSkillAction = false

    private init() {
        cloudUploads = AIWorkstationAuditor.loadCloudUploads()
    }

    func refreshIfEmpty() {
        guard snapshot.scannedConfigCount == 0 && !isScanning else { return }
        refresh()
    }

    func refresh() {
        guard !isScanning else { return }
        isScanning = true
        lastError = nil
        let customEndpoints = loadCustomEndpoints()
        Task.detached(priority: .userInitiated) {
            let result = AIWorkstationAuditor.scanAll(customEndpoints: customEndpoints)
            await MainActor.run {
                self.snapshot = result
                self.selectedLeftoverIDs = Set(result.leftovers.filter(\.isSelected).map(\.id))
                self.isScanning = false
            }
        }
    }

    func applyFix(_ proposal: AIWiringFixProposal) {
        statusMessage = nil
        lastError = nil
        Task.detached(priority: .userInitiated) {
            let outcome = AIWorkstationAuditor.applyFix(proposal)
            await MainActor.run {
                if outcome.succeeded {
                    self.statusMessage = outcome.message
                    self.refresh()
                } else {
                    self.lastError = outcome.message
                }
            }
        }
    }

    func moveSelectedLeftoversToTrash() {
        let targets = snapshot.leftovers.filter { selectedLeftoverIDs.contains($0.id) }
        guard !targets.isEmpty else { return }
        statusMessage = nil
        lastError = nil
        Task.detached(priority: .userInitiated) {
            let (movedCount, freedBytes, failures) = AIWorkstationAuditor.trashLeftovers(targets)
            await MainActor.run {
                let fmt = ByteCountFormatter.string(fromByteCount: freedBytes, countStyle: .file)
                if failures.isEmpty {
                    self.statusMessage = "Moved \(movedCount) item\(movedCount == 1 ? "" : "s") (\(fmt)) to Trash."
                } else {
                    self.lastError = "Moved \(movedCount) (\(fmt)); skipped \(failures.count): \(failures.first ?? "")"
                }
                self.refresh()
            }
        }
    }

    func restartHermesGateway() {
        guard snapshot.hermesActiveAgents == 0 else {
            lastError = "Hermes currently has \(snapshot.hermesActiveAgents) active agent(s). Wait until idle before restarting."
            return
        }
        statusMessage = nil
        lastError = nil
        Task.detached(priority: .userInitiated) {
            let result = AIWorkstationAuditor.restartHermesGatewayIfIdle()
            await MainActor.run {
                if result.succeeded {
                    self.statusMessage = result.message
                    self.refresh()
                } else {
                    self.lastError = result.message
                }
            }
        }
    }

    func addCustomEndpoint() {
        let trimmed = customEndpointInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = AIWorkstationAuditor.parseHostPort(trimmed) else {
            lastError = "Enter an address like 127.0.0.1:8080 or my-host.local:8081."
            return
        }
        var existing = loadCustomEndpoints()
        let entry = "\(parsed.host):\(parsed.port)"
        if !existing.contains(entry) {
            existing.append(entry)
            UserDefaults.standard.set(existing, forKey: Self.customEndpointsKey)
        }
        customEndpointInput = ""
        lastError = nil
        statusMessage = "Added local check for \(entry)."
        refresh()
    }

    func removeCustomEndpoint(_ entry: String) {
        let next = loadCustomEndpoints().filter { $0 != entry }
        UserDefaults.standard.set(next, forKey: Self.customEndpointsKey)
        refresh()
    }

    func loadCustomEndpoints() -> [String] {
        UserDefaults.standard.stringArray(forKey: Self.customEndpointsKey) ?? []
    }

    func checkSkillsOnline() {
        runSkillHelper(args: ["--check"], workingMessage: "Checking GitHub for skill updates…")
    }

    func syncSkillsNow() {
        runSkillHelper(args: ["--sync"], workingMessage: "Syncing skills and updating Desktop backup…")
    }

    func saveSkillsBackup() {
        runSkillHelper(args: ["--backup-only"], workingMessage: "Updating Desktop backup…")
    }

    func restoreSkill(_ skillName: String, toCommit sha: String) {
        runSkillHelper(args: ["--restore", skillName, sha], workingMessage: "Restoring \(skillName) from \(String(sha.prefix(7)))…")
    }

    func markCloudServiceUploaded(_ service: String) {
        let rev = snapshot.skillsSync.localCommit.isEmpty ? "local" : snapshot.skillsSync.localCommit
        let now = ISO8601DateFormatter().string(from: Date())
        cloudUploads[service] = AISkillCloudUploadEntry(service: service, uploadedCommit: rev, uploadedAt: now)
        AIWorkstationAuditor.saveCloudUploads(cloudUploads)
        statusMessage = "Recorded \(service) as uploaded at revision \(rev)."
        lastError = nil
    }

    func openSkillsBackupFolder() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let raw = snapshot.skillsSync.backupDir.isEmpty ? "\(home)/Desktop/AI Skills Backup" : snapshot.skillsSync.backupDir
        let target = FileManager.default.fileExists(atPath: raw) ? raw : "\(home)/Skills"
        NSWorkspace.shared.open(URL(fileURLWithPath: target))
    }

    private func runSkillHelper(args: [String], workingMessage: String) {
        guard !isRunningSkillAction else { return }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        guard let helper = AIWorkstationAuditor.resolveSkillsSyncHelper(home: home) else {
            lastError = "No automatic sync helper script was found on this Mac. Local skill links are still shown below."
            return
        }
        isRunningSkillAction = true
        statusMessage = workingMessage
        lastError = nil
        Task.detached(priority: .userInitiated) {
            let result = HousekeeperDiagnostics.runCommand("/usr/bin/python3", arguments: [helper] + args)
            let updatedSync = AIWorkstationAuditor.loadSkillsSyncSnapshot(home: home)
            await MainActor.run {
                self.snapshot.skillsSync = updatedSync
                if !updatedSync.stores.isEmpty {
                    self.snapshot.canonicalSkillCount = updatedSync.canonicalSkillCount
                    self.snapshot.skillStores = updatedSync.stores
                }
                self.isRunningSkillAction = false
                if result.status == 0 {
                    let trimmed = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.statusMessage = trimmed.isEmpty ? updatedSync.statusLabel : trimmed
                } else {
                    let trimmed = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.lastError = trimmed.isEmpty ? "Skill sync action did not finish cleanly." : trimmed
                    self.statusMessage = nil
                }
            }
        }
    }
}

// MARK: - Pure & IO Auditor Engine

enum AIWorkstationAuditor {
    static let nativeOCUBinaryPath = "/opt/homebrew/lib/node_modules/open-computer-use/dist/Open Computer Use.app/Contents/MacOS/OpenComputerUse"
    static let wrapperOCUBinaryPath = "/opt/homebrew/bin/open-computer-use"
    static let housekeeperBinaryPath = "/Applications/Housekeeper.app/Contents/MacOS/Housekeeper"

    // MARK: Full Scan

    nonisolated static func scanAll(
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path,
        customEndpoints: [String] = []
    ) -> AIWorkstationSnapshot {
        final class ParallelResults: @unchecked Sendable {
            let lock = NSLock()
            var scannedConfigCount = 0
            var wiringFindings: [AIWiringFinding] = []
            var logWarnings: [String] = []
            var serviceGroups: [AIRunningServiceGroup] = []
            var stuckAgents: [AIStuckLaunchAgent] = []
            var hermesGatewayPID: Int32? = nil
            var hermesActiveAgents = 0
            var permissions: [AIPermissionEntry] = []
            var leftovers: [AILeftoverItem] = []
            var canonicalSkillCount = 0
            var skillStores: [AISkillStoreHealth] = []
            var skillsSync = AISkillsSyncSnapshot()
            var mountedExternalVolumes: [String] = []
            var danglingSymlinks: [String] = []
            var endpoints: [AIEndpointStatus] = []
            var awdlPresent = false
            var universalControlRunning = false
        }

        let results = ParallelResults()
        let group = DispatchGroup()
        let queue = DispatchQueue.global(qos: .userInitiated)

        // Run all 8 independent audit phases concurrently so total wall-clock time
        // equals the slowest single probe rather than the sum of every subprocess.
        group.enter()
        queue.async {
            let fm = FileManager.default
            let configPaths = discoverConfigPaths(home: homeDirectory)
            var findings: [AIWiringFinding] = []
            var scanned = 0
            let nativeOCUExists = fm.isExecutableFile(atPath: nativeOCUBinaryPath)
            for path in configPaths {
                guard fm.fileExists(atPath: path),
                      let attrs = try? fm.attributesOfItem(atPath: path),
                      let size = (attrs[.size] as? NSNumber)?.intValue,
                      size < 2_000_000,
                      let content = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
                scanned += 1
                let display = abbreviate(path, home: homeDirectory)
                findings.append(contentsOf: analyzeConfigContent(
                    filePath: path,
                    displayPath: display,
                    content: content,
                    nativeOCUAvailable: nativeOCUExists
                ))
            }
            let logs = scanMCPLogWarnings(home: homeDirectory)
            let gwState = readHermesGatewayState(home: homeDirectory)
            results.lock.lock()
            results.scannedConfigCount = scanned
            results.wiringFindings = findings
            results.logWarnings = logs
            results.hermesGatewayPID = gwState.pid
            results.hermesActiveAgents = gwState.activeAgents
            results.lock.unlock()
            group.leave()
        }

        group.enter()
        queue.async {
            let services = scanRunningMCPServices(homeDirectory: homeDirectory)
            results.lock.lock()
            results.serviceGroups = services
            results.lock.unlock()
            group.leave()
        }

        group.enter()
        queue.async {
            let stuck = scanStuckLaunchAgents(homeDirectory: homeDirectory)
            results.lock.lock()
            results.stuckAgents = stuck
            results.lock.unlock()
            group.leave()
        }

        group.enter()
        queue.async {
            let perms = scanPermissions()
            results.lock.lock()
            results.permissions = perms
            results.lock.unlock()
            group.leave()
        }

        group.enter()
        queue.async {
            let leftovers = scanLeftovers(home: homeDirectory)
            results.lock.lock()
            results.leftovers = leftovers
            results.lock.unlock()
            group.leave()
        }

        group.enter()
        queue.async {
            let skillResult = scanSkillsParity(home: homeDirectory)
            let syncSnap = loadSkillsSyncSnapshot(home: homeDirectory, fallbackCount: skillResult.canonicalCount, fallbackStores: skillResult.stores)
            results.lock.lock()
            results.canonicalSkillCount = skillResult.canonicalCount
            results.skillStores = skillResult.stores
            results.skillsSync = syncSnap
            results.lock.unlock()
            group.leave()
        }

        group.enter()
        queue.async {
            let vols = scanMountedExternalVolumes()
            let dangling = scanDanglingSymlinks(home: homeDirectory)
            results.lock.lock()
            results.mountedExternalVolumes = vols
            results.danglingSymlinks = dangling
            results.lock.unlock()
            group.leave()
        }

        group.enter()
        queue.async {
            let endpoints = scanEndpoints(customEntries: customEndpoints)
            let awdl = HousekeeperDiagnostics.runCommand("/sbin/ifconfig", arguments: ["awdl0"], timeout: 2.0).status == 0
            let ucOut = HousekeeperDiagnostics.runCommand("/usr/bin/pgrep", arguments: ["-x", "UniversalControl"], timeout: 2.0).output
            let ucRunning = !ucOut.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            results.lock.lock()
            results.endpoints = endpoints
            results.awdlPresent = awdl
            results.universalControlRunning = ucRunning
            results.lock.unlock()
            group.leave()
        }

        let mem = MemoryBreakdown.readLive()
        group.wait()

        var snap = AIWorkstationSnapshot()
        snap.freeMemoryBytes = mem.totalBytes > mem.usedBytes ? mem.totalBytes - mem.usedBytes : 0
        snap.memoryPressure = mem.pressure.label
        snap.scannedConfigCount = results.scannedConfigCount
        snap.wiringFindings = results.wiringFindings
        snap.logWarnings = results.logWarnings
        snap.serviceGroups = results.serviceGroups
        snap.stuckAgents = results.stuckAgents
        snap.hermesGatewayPID = results.hermesGatewayPID
        snap.hermesActiveAgents = results.hermesActiveAgents
        snap.permissions = results.permissions
        snap.leftovers = results.leftovers
        snap.canonicalSkillCount = results.canonicalSkillCount
        snap.skillStores = results.skillStores
        snap.skillsSync = results.skillsSync
        snap.mountedExternalVolumes = results.mountedExternalVolumes
        snap.danglingSymlinks = results.danglingSymlinks
        snap.endpoints = results.endpoints
        snap.awdlPresent = results.awdlPresent
        snap.universalControlRunning = results.universalControlRunning
        return snap
    }

    // MARK: Config Discovery & Analysis

    nonisolated static func discoverConfigPaths(home: String) -> [String] {
        let fm = FileManager.default
        var paths: [String] = [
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
                    paths.append("\(container)/\(name)/config.yaml")
                    paths.append("\(container)/\(name)/cordis.patch.yml")
                }
            }
        }
        if let hermesEntries = try? fm.contentsOfDirectory(atPath: "\(home)/.hermes") {
            let skip: Set<String> = ["backups", "state-snapshots", "hermes-agent", "profiles", "logs", "sessions", "cache", "models"]
            for entry in hermesEntries.sorted() where !entry.hasPrefix(".") && !skip.contains(entry) {
                let candidate = "\(home)/.hermes/\(entry)/config.yaml"
                if fm.fileExists(atPath: candidate) {
                    paths.append(candidate)
                }
            }
        }
        return Array(Set(paths)).sorted()
    }

    nonisolated static func analyzeConfigContent(
        filePath: String,
        displayPath: String,
        content: String,
        nativeOCUAvailable: Bool
    ) -> [AIWiringFinding] {
        var results: [AIWiringFinding] = []
        let lines = content.components(separatedBy: .newlines)
        let activeLines = lines.filter {
            let t = $0.trimmingCharacters(in: .whitespaces)
            return !t.isEmpty && !t.hasPrefix("#") && !t.hasPrefix("//")
        }
        let lowered = activeLines.joined(separator: "\n").lowercased()
        let ext = URL(fileURLWithPath: filePath).pathExtension.lowercased()

        // 1. Legacy macos-mcp
        if lowered.contains("macos-mcp") {
            let proposal = (ext == "yaml" || ext == "yml")
                ? makeProposal(filePath: filePath, displayPath: displayPath, kind: .removeMacOSMCP, content: content)
                : nil
            results.append(AIWiringFinding(
                id: "macos-mcp:\(filePath)",
                filePath: filePath,
                displayPath: displayPath,
                severity: .critical,
                title: "Legacy macos-mcp server still enabled",
                detail: "Launches via a rotating uv cache Python binary, which fails Accessibility checks and opens System Settings repeatedly.",
                fixProposal: proposal
            ))
        }

        // 2. Retired open-skydive
        if lowered.contains("open-skydive") || lowered.contains("openskydive") {
            let proposal = (ext == "toml" || ext == "yml" || ext == "yaml")
                ? makeProposal(filePath: filePath, displayPath: displayPath, kind: .removeOpenSkydive, content: content)
                : nil
            results.append(AIWiringFinding(
                id: "open-skydive:\(filePath)",
                filePath: filePath,
                displayPath: displayPath,
                severity: .warning,
                title: "Retired open-skydive entry",
                detail: "Points to a retired desktop driver; hidden silently when startup errors are ignored.",
                fixProposal: proposal
            ))
        }

        // 3. Stale .local/bin/housekeeping path
        if lowered.contains(".local/bin/housekeeping") {
            let proposal = makeProposal(filePath: filePath, displayPath: displayPath, kind: .fixHousekeeperPath, content: content)
            results.append(AIWiringFinding(
                id: "housekeeping-path:\(filePath)",
                filePath: filePath,
                displayPath: displayPath,
                severity: .warning,
                title: "Outdated Housekeeper MCP path",
                detail: "Uses .local/bin/housekeeping instead of /Applications/Housekeeper.app/Contents/MacOS/Housekeeper.",
                fixProposal: proposal
            ))
        }

        // 4. Homebrew Node wrapper for Open Computer Use
        if lowered.contains(wrapperOCUBinaryPath.lowercased()) {
            let proposal = nativeOCUAvailable
                ? makeProposal(filePath: filePath, displayPath: displayPath, kind: .useDirectOpenComputerUse, content: content)
                : nil
            results.append(AIWiringFinding(
                id: "ocu-wrapper:\(filePath)",
                filePath: filePath,
                displayPath: displayPath,
                severity: .info,
                title: "Open Computer Use launches through a Node wrapper",
                detail: "Spawns an extra Node process per app and can fail when Homebrew is missing from PATH. Launching the native app binary directly is cleaner.",
                fixProposal: proposal
            ))
        }

        // 5. Missing --legacy-mcp on cua-driver
        if lowered.contains("cua-driver") && !lowered.contains("--legacy-mcp") {
            let proposal = (ext == "toml")
                ? makeProposal(filePath: filePath, displayPath: displayPath, kind: .addLegacyMCPFlag, content: content)
                : nil
            results.append(AIWiringFinding(
                id: "cua-legacy-mcp:\(filePath)",
                filePath: filePath,
                displayPath: displayPath,
                severity: .warning,
                title: "cua-driver missing --legacy-mcp flag",
                detail: "Without --legacy-mcp, cua-driver 0.82.x exposes a different tool schema than other harnesses expecting granular tools.",
                fixProposal: proposal
            ))
        }

        // 6. Dead local MLX endpoint/path
        if lowered.contains("127.0.0.1:18434") || lowered.contains(".mlx-lm/models/current") {
            results.append(AIWiringFinding(
                id: "dead-mlx:\(filePath)",
                filePath: filePath,
                displayPath: displayPath,
                severity: .warning,
                title: "References retired local MLX path or port 18434",
                detail: "Check whether this model endpoint is still active. Modern local MLX serving on Apple Silicon typically runs via oMLX on port 8000.",
                fixProposal: nil
            ))
        }

        return results
    }

    // MARK: Safe Preview → Apply Patch Generator

    nonisolated static func makeProposal(
        filePath: String,
        displayPath: String,
        kind: AIWiringFixKind,
        content: String
    ) -> AIWiringFixProposal? {
        guard let patched = applyTransform(kind: kind, content: content),
              patched.content != content else { return nil }
        return AIWiringFixProposal(
            id: "\(kind.rawValue):\(filePath)",
            kind: kind,
            filePath: filePath,
            displayPath: displayPath,
            summary: patched.summary,
            reviewedDigest: Data(SHA256.hash(data: Data(content.utf8))),
            // Arguments and section bodies can contain arbitrary private values.
            // Describe the approved operation without putting those values in UI.
            beforeSnippet: {
                switch kind {
                case .removeMacOSMCP: return "macos-mcp section (values hidden)"
                case .removeOpenSkydive: return "open-skydive section (values hidden)"
                case .addLegacyMCPFlag: return "cua-driver: mcp"
                default: return patched.before  // fixed app paths, never config content
                }
            }(),
            afterSnippet: kind == .addLegacyMCPFlag ? "cua-driver: mcp --legacy-mcp" : patched.after
        )
    }

    nonisolated static func applyTransform(
        kind: AIWiringFixKind,
        content: String
    ) -> (content: String, summary: String, before: String, after: String)? {
        switch kind {
        case .removeMacOSMCP:
            let lines = content.components(separatedBy: .newlines)
            guard let start = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "macos-mcp:" }) else {
                return nil
            }
            let baseIndent = leadingSpaces(lines[start])
            var end = start + 1
            while end < lines.count {
                let l = lines[end]
                if l.trimmingCharacters(in: .whitespaces).isEmpty { break }
                if leadingSpaces(l) > baseIndent { end += 1 } else { break }
            }
            let removed = lines[start..<end].joined(separator: "\n")
            var out = lines
            out.removeSubrange(start..<end)
            return (out.joined(separator: "\n"), "Remove legacy macos-mcp block", removed, "(removed)")

        case .removeOpenSkydive:
            let lines = content.components(separatedBy: .newlines)
            // TOML section
            if let start = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "[mcp_servers.open-skydive]" }) {
                var end = start + 1
                while end < lines.count {
                    let t = lines[end].trimmingCharacters(in: .whitespaces)
                    if t.hasPrefix("[") { break }
                    end += 1
                }
                let removed = lines[start..<end].joined(separator: "\n").trimmingCharacters(in: .newlines)
                var out = lines
                out.removeSubrange(start..<end)
                return (out.joined(separator: "\n"), "Remove retired [mcp_servers.open-skydive] section", removed, "(removed)")
            }
            // YAML list item (- id: mcp-open-skydive)
            if let start = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "- id: mcp-open-skydive" }) {
                let baseIndent = leadingSpaces(lines[start])
                var end = start + 1
                while end < lines.count {
                    let l = lines[end]
                    let t = l.trimmingCharacters(in: .whitespaces)
                    if t.isEmpty { end += 1; continue }
                    if leadingSpaces(l) <= baseIndent && t.hasPrefix("- ") { break }
                    if leadingSpaces(l) < baseIndent { break }
                    end += 1
                }
                let removed = lines[start..<end].joined(separator: "\n")
                var out = lines
                out.removeSubrange(start..<end)
                return (out.joined(separator: "\n"), "Remove retired mcp-open-skydive entry", removed, "(removed)")
            }
            return nil

        case .fixHousekeeperPath:
            let pattern = "[^\\s\"']+\\.local/bin/housekeeping"
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
            let range = NSRange(content.startIndex..., in: content)
            guard regex.firstMatch(in: content, range: range) != nil else { return nil }
            let updated = regex.stringByReplacingMatches(in: content, range: range, withTemplate: housekeeperBinaryPath)
            return (updated, "Point housekeeper MCP at Housekeeper.app", "~/.local/bin/housekeeping", housekeeperBinaryPath)

        case .useDirectOpenComputerUse:
            guard content.contains(wrapperOCUBinaryPath) else { return nil }
            let updated = content.replacingOccurrences(of: wrapperOCUBinaryPath, with: nativeOCUBinaryPath)
            return (updated, "Use direct OpenComputerUse app binary", wrapperOCUBinaryPath, nativeOCUBinaryPath)

        case .addLegacyMCPFlag:
            let lines = content.components(separatedBy: .newlines)
            guard let idx = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "[mcp_servers.cua-driver]" }) else {
                return nil
            }
            var end = idx + 1
            while end < lines.count {
                let t = lines[end].trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("[") { break }
                if t.hasPrefix("args") && t.contains("\"mcp\"") && !t.contains("--legacy-mcp") {
                    var out = lines
                    let before = out[end]
                    out[end] = before.replacingOccurrences(of: "[\"mcp\"]", with: "[\"mcp\", \"--legacy-mcp\"]")
                    if out[end] == before { return nil }
                    return (out.joined(separator: "\n"), "Add --legacy-mcp to cua-driver args", before, out[end])
                }
                end += 1
            }
            return nil
        }
    }

    nonisolated static func applyFix(_ proposal: AIWiringFixProposal, backupDirectory: URL? = nil) -> AIWiringApplyResult {
        let fm = FileManager.default
        let url = URL(fileURLWithPath: proposal.filePath)
        let stale = AIWiringApplyResult(succeeded: false, message: "The file changed or is linked. Refresh and review it again.", backupPath: nil)
        func stillReviewed() -> Data? {
            guard let attrs = try? fm.attributesOfItem(atPath: url.path),
                  attrs[.type] as? FileAttributeType == .typeRegular,
                  let bytes = try? Data(contentsOf: url),
                  Data(SHA256.hash(data: bytes)) == proposal.reviewedDigest else { return nil }
            return bytes
        }
        guard let bytes = stillReviewed(), let original = String(data: bytes, encoding: .utf8),
              let transformed = applyTransform(kind: proposal.kind, content: original),
              transformed.content != original else { return stale }

        let staging = url.deletingLastPathComponent().appendingPathComponent(".housekeeper-wiring-" + UUID().uuidString)
        let candidate = staging.appendingPathComponent(url.lastPathComponent)
        let backupDir = backupDirectory ?? fm.homeDirectoryForCurrentUser.appendingPathComponent(".Trash/Housekeeper Wiring Backups", isDirectory: true)
        let backup = backupDir.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
        var backedUp = false
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? fm.removeItem(at: staging) } // only our own unique scratch directory
            try Data(transformed.content.utf8).write(to: candidate, options: .withoutOverwriting)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: candidate.path)
            guard validateConfigSyntax(path: candidate.path) else {
                return AIWiringApplyResult(succeeded: false, message: "Could not validate this change. The original file was not modified.", backupPath: nil)
            }
            guard stillReviewed() != nil else { return stale }
            try fm.createDirectory(at: backupDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            guard try fm.attributesOfItem(atPath: backupDir.path)[.type] as? FileAttributeType == .typeDirectory else {
                return AIWiringApplyResult(succeeded: false, message: "The backup folder is linked or unavailable. No change was made.", backupPath: nil)
            }
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: backupDir.path)
            try bytes.write(to: backup, options: .withoutOverwriting)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
            backedUp = true
            guard stillReviewed() != nil else {
                return AIWiringApplyResult(succeeded: false, message: stale.message, backupPath: backup.path)
            }
            // Same volume, metadata inherited from the original, no interval with invalid config on disk.
            _ = try fm.replaceItemAt(url, withItemAt: candidate)
        } catch {
            return AIWiringApplyResult(succeeded: false, message: "Could not safely finish the wiring change: \(error.localizedDescription)", backupPath: backedUp ? backup.path : nil)
        }
        return AIWiringApplyResult(succeeded: true, message: "Updated \(proposal.displayPath) (original saved to Trash). Restart that agent app to load the change.", backupPath: backup.path)
    }

    nonisolated static func validateConfigSyntax(path: String) -> Bool {
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        if ext == "json" {
            guard let data = FileManager.default.contents(atPath: path) else { return false }
            return (try? JSONSerialization.jsonObject(with: data)) != nil
        }
        if ext == "yaml" || ext == "yml" {
            return HousekeeperDiagnostics.runCommand("/usr/bin/ruby", arguments: ["-rpsych", "-e", "Psych.parse_stream(File.read(ARGV[0]))", path]).status == 0
        }
        if ext == "toml" {
            // No parser means no write. -I excludes project-local modules and environment overrides.
            for py in ["/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"] where FileManager.default.isExecutableFile(atPath: py) {
                let script = "import sys, pathlib\ntry:\n import tomllib\nexcept ImportError:\n sys.exit(86)\ntomllib.loads(pathlib.Path(sys.argv[1]).read_text(encoding='utf-8'))"
                let status = HousekeeperDiagnostics.runCommand(py, arguments: ["-I", "-c", script, path]).status
                if status != 86 { return status == 0 }
            }
        }
        return false
    }

    // MARK: Log Retry Loops

    nonisolated static func scanMCPLogWarnings(home: String) -> [String] {
        let fm = FileManager.default
        var logPaths = ["\(home)/.hermes/logs/mcp-stderr.log"]
        if let profiles = try? fm.contentsOfDirectory(atPath: "\(home)/.hermes/profiles") {
            for p in profiles.sorted() where !p.hasPrefix(".") {
                logPaths.append("\(home)/.hermes/profiles/\(p)/logs/mcp-stderr.log")
            }
        }
        var warnings: [String] = []
        for path in logPaths {
            guard let handle = FileHandle(forReadingAtPath: path) else { continue }
            defer { try? handle.close() }
            let size = (try? handle.seekToEnd()) ?? 0
            let readLen: UInt64 = 65_536
            if size > readLen { try? handle.seek(toOffset: size - readLen) } else { try? handle.seek(toOffset: 0) }
            guard let data = try? handle.readToEnd(), let tail = String(data: data, encoding: .utf8) else { continue }
            if let note = HousekeeperDiagnostics.parseMCPRetryWarnings(logName: abbreviate(path, home: home), logContent: tail) {
                warnings.append(note)
            }
        }
        return warnings
    }

    // MARK: Running MCP Services & Stuck / Fast-Looping LaunchAgents

    nonisolated private static func livePhysFootprint(for pid: pid_t) -> UInt64? {
        guard pid > 0 else { return nil }
        var usage = rusage_info_v4()
        let rc = withUnsafeMutablePointer(to: &usage) { ptr in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                proc_pid_rusage(pid, RUSAGE_INFO_V4, rebound)
            }
        }
        return rc == 0 ? usage.ri_phys_footprint : nil
    }

    /// Maps normalized MCP server keys to the config files that registered them (read-only).
    nonisolated static func mapMCPServerConfigRegistrations(home: String) -> [String: [String]] {
        let fm = FileManager.default
        let configPaths = discoverConfigPaths(home: home)
        let searchKeys: [(label: String, needles: [String])] = [
            ("DaVinci Resolve", ["davinci-resolve-mcp", "davinci-resolve"]),
            ("Adobe MCP", ["adobe-mcp", "adobe_mcp"]),
            ("Playwright", ["playwright/mcp", "@playwright/mcp", "chrome-mcp", "playwright"]),
            ("Obscura", ["obscura"]),
            ("Cua Driver", ["cua-driver"]),
            ("Open Computer Use", ["opencomputeruse", "open-computer-use"]),
            ("Housekeeper", ["housekeeper", "housekeeping"]),
            ("macos-mcp (legacy)", ["macos-mcp"]),
        ]
        var mapping: [String: [String]] = [:]
        for path in configPaths {
            guard fm.fileExists(atPath: path),
                  let content = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            let activeLower = content.components(separatedBy: .newlines)
                .filter {
                    let t = $0.trimmingCharacters(in: .whitespaces)
                    return !t.isEmpty && !t.hasPrefix("#") && !t.hasPrefix("//")
                }
                .joined(separator: "\n")
                .lowercased()
            let display = abbreviate(path, home: home)
            for item in searchKeys {
                if item.needles.contains(where: { activeLower.contains($0) }) {
                    mapping[item.label, default: []].append(display)
                }
            }
        }
        return mapping
    }

    nonisolated static func scanRunningMCPServices(
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> [AIRunningServiceGroup] {
        let psOut = HousekeeperDiagnostics.runCommand("/bin/ps", arguments: ["-axo", "pid=,ppid=,rss=,command="]).output
        let configMap = mapMCPServerConfigRegistrations(home: homeDirectory)
        return parseRunningMCPServices(
            psOutput: psOut,
            configRegistrations: configMap,
            memoryLookup: { pid in livePhysFootprint(for: pid) }
        )
    }

    nonisolated static func parseRunningMCPServices(
        psOutput: String,
        configRegistrations: [String: [String]] = [:],
        memoryLookup: ((pid_t) -> UInt64?)? = nil
    ) -> [AIRunningServiceGroup] {
        struct MCPMarker {
            let needle: String
            let label: String
            let requiredAppName: String?
            let requiredAppNeedles: [String]
        }
        let markers: [MCPMarker] = [
            MCPMarker(needle: "opencomputeruse mcp", label: "Open Computer Use", requiredAppName: nil, requiredAppNeedles: []),
            MCPMarker(needle: "open-computer-use mcp", label: "Open Computer Use", requiredAppName: nil, requiredAppNeedles: []),
            MCPMarker(needle: "cua-driver mcp", label: "Cua Driver", requiredAppName: nil, requiredAppNeedles: []),
            MCPMarker(needle: "obscura mcp", label: "Obscura", requiredAppName: nil, requiredAppNeedles: []),
            MCPMarker(needle: "housekeeper mcp", label: "Housekeeper", requiredAppName: nil, requiredAppNeedles: []),
            MCPMarker(needle: "adobe-mcp", label: "Adobe MCP", requiredAppName: "Adobe Photoshop / InDesign", requiredAppNeedles: ["adobe photoshop", "adobe indesign", "photoshop.app", "indesign.app"]),
            MCPMarker(needle: "playwright/mcp", label: "Playwright", requiredAppName: nil, requiredAppNeedles: []),
            MCPMarker(needle: "chrome-mcp", label: "Playwright", requiredAppName: nil, requiredAppNeedles: []),
            MCPMarker(needle: "davinci-resolve-mcp", label: "DaVinci Resolve", requiredAppName: "DaVinci Resolve", requiredAppNeedles: ["davinci resolve.app/contents/macos/resolve", "/macos/resolve"]),
            MCPMarker(needle: "macos-mcp", label: "macos-mcp (legacy)", requiredAppName: nil, requiredAppNeedles: []),
        ]

        struct Row {
            let pid: Int32
            let ppid: Int32
            let rssBytes: UInt64
            let command: String
            let lowerCommand: String
        }

        var rows: [Row] = []
        var commByPID: [Int32: String] = [:]

        for raw in psOutput.components(separatedBy: .newlines) {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let parts = trimmed.split(maxSplits: 3, whereSeparator: \.isWhitespace)
            guard parts.count == 4,
                  let pid = Int32(parts[0]),
                  let ppid = Int32(parts[1]),
                  let rssKB = UInt64(parts[2]) else { continue }
            let cmd = String(parts[3])
            commByPID[pid] = cmd
            rows.append(Row(pid: pid, ppid: ppid, rssBytes: rssKB &* 1024, command: cmd, lowerCommand: cmd.lowercased()))
        }

        // Check whether target GUI apps (like DaVinci Resolve or Photoshop/InDesign) are running.
        func isTargetAppRunning(_ needles: [String]) -> Bool {
            guard !needles.isEmpty else { return true }
            return rows.contains { row in
                !row.lowerCommand.contains("-mcp") && needles.contains { row.lowerCommand.contains($0) }
            }
        }

        struct HitInstance {
            let pid: Int32
            let label: String
            let memBytes: UInt64
            let requiredAppName: String?
            let targetRunning: Bool
        }

        var groupedHits: [Int32: [HitInstance]] = [:]
        for row in rows {
            if row.lowerCommand.contains("grep") { continue }
            if let hit = markers.first(where: { row.lowerCommand.contains($0.needle) }) {
                let realBytes = memoryLookup?(row.pid) ?? row.rssBytes
                let running = isTargetAppRunning(hit.requiredAppNeedles)
                groupedHits[row.ppid, default: []].append(
                    HitInstance(
                        pid: row.pid,
                        label: hit.label,
                        memBytes: realBytes,
                        requiredAppName: hit.requiredAppName,
                        targetRunning: running
                    )
                )
            }
        }

        let whyEagerStdio = "Standard stdio MCP servers start eagerly as soon as the AI app opens, even before you use those tools."

        return groupedHits.map { ppid, hits in
            let ownerCmd = commByPID[ppid] ?? "Background Host"
            let ownerName = friendlyOwnerName(ownerCmd)
            let totalMem = hits.reduce(UInt64(0)) { $0 &+ $1.memBytes }
            var countsByServer: [String: Int] = [:]
            var pidsByServer: [String: [pid_t]] = [:]
            var memByServer: [String: UInt64] = [:]
            var closedTargetByServer: [String: String] = [:]

            for h in hits {
                countsByServer[h.label, default: 0] += 1
                pidsByServer[h.label, default: []].append(h.pid)
                memByServer[h.label, default: 0] &+= h.memBytes
                if !h.targetRunning, let target = h.requiredAppName {
                    closedTargetByServer[h.label] = target
                }
            }

            var wasteFlags: [AIMCPWasteFlag] = []
            for label in countsByServer.keys.sorted() {
                let count = countsByServer[label] ?? 0
                let pids = pidsByServer[label] ?? []
                let mem = memByServer[label] ?? 0
                let memStr = ByteCountFormatter.string(fromByteCount: Int64(mem), countStyle: .memory)
                let configs = configRegistrations[label] ?? []

                if let targetApp = closedTargetByServer[label] {
                    wasteFlags.append(AIMCPWasteFlag(
                        id: "closed:\(ppid):\(label)",
                        kind: .targetAppClosed,
                        serverLabel: label,
                        targetAppName: targetApp,
                        pids: pids,
                        memoryBytes: mem,
                        summary: "\(label) MCP is holding \(memStr) (\(count) \(count == 1 ? "copy" : "copies")) while \(targetApp) isn't running.",
                        whyThisHappens: whyEagerStdio,
                        registeredInConfigs: configs
                    ))
                }
                if count >= 2 {
                    wasteFlags.append(AIMCPWasteFlag(
                        id: "dup:\(ppid):\(label)",
                        kind: .duplicateSpawn,
                        serverLabel: label,
                        targetAppName: nil,
                        pids: pids,
                        memoryBytes: mem,
                        summary: "Duplicate spawn: \(ownerName) launched \(label) MCP \(count) times (\(memStr) combined) — often caused by multiple active profiles registering the same server.",
                        whyThisHappens: whyEagerStdio,
                        registeredInConfigs: configs
                    ))
                }
            }

            return AIRunningServiceGroup(
                id: "ppid:\(ppid)",
                ownerName: ownerName,
                ownerPID: ppid,
                processCount: hits.count,
                totalMemoryBytes: totalMem,
                serverNames: countsByServer.keys.sorted(),
                serverCounts: countsByServer,
                wasteFlags: wasteFlags
            )
        }.sorted { $0.totalMemoryBytes > $1.totalMemoryBytes }
    }

    nonisolated private static func friendlyOwnerName(_ command: String) -> String {
        let lower = command.lowercased()
        if lower.contains("hermes") { return "Hermes Agent" }
        if lower.contains("deepseek harness") { return "DeepSeek Harness" }
        if lower.contains("helpers/agy") || lower.contains("antigravity") || lower.contains("gemini.app") { return "Gemini / Antigravity" }
        if lower.contains("gapcode") || lower.contains("gapgpt") { return "GapCode" }
        if lower.contains("codex") || lower.contains("chatgpt.app") { return "Codex / ChatGPT" }
        if lower.contains("claude") { return "Claude" }
        let first = command.split(separator: " ", maxSplits: 1).first.map(String.init) ?? command
        return URL(fileURLWithPath: first).lastPathComponent
    }

    nonisolated static func readUserLaunchAgentPlists(home: String) -> [String: AILaunchAgentPlistInfo] {
        let fm = FileManager.default
        let dir = "\(home)/Library/LaunchAgents"
        guard let entries = try? fm.contentsOfDirectory(atPath: dir) else { return [:] }
        var map: [String: AILaunchAgentPlistInfo] = [:]
        for file in entries where file.hasSuffix(".plist") {
            let full = "\(dir)/\(file)"
            guard let data = fm.contents(atPath: full),
                  let dict = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any],
                  let label = dict["Label"] as? String,
                  !label.hasPrefix("com.apple.") else { continue }
            let throttle = (dict["ThrottleInterval"] as? NSNumber)?.intValue
            let startInterval = (dict["StartInterval"] as? NSNumber)?.intValue
            let keepAlive: Bool = {
                if let b = dict["KeepAlive"] as? Bool { return b }
                if let d = dict["KeepAlive"] as? [String: Any], !d.isEmpty { return true }
                return false
            }()
            let errPath = dict["StandardErrorPath"] as? String
            let lastLine = errPath.flatMap { readLastNonEmptyLine(atPath: $0) }
            map[label] = AILaunchAgentPlistInfo(
                label: label,
                displayPath: abbreviate(full, home: home),
                throttleInterval: throttle,
                keepAlive: keepAlive,
                startInterval: startInterval,
                standardErrorPath: errPath,
                lastStderrLine: lastLine
            )
        }
        return map
    }

    nonisolated private static func readLastNonEmptyLine(atPath path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        guard size > 0 else { return nil }
        let readLen: UInt64 = min(size, 8192)
        try? handle.seek(toOffset: size - readLen)
        guard let data = try? handle.readToEnd(), let text = String(data: data, encoding: .utf8) else { return nil }
        for line in text.components(separatedBy: .newlines).reversed() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed.count > 180 ? String(trimmed.prefix(177)) + "…" : trimmed
            }
        }
        return nil
    }

    nonisolated static func scanStuckLaunchAgents(
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> [AIStuckLaunchAgent] {
        let out = HousekeeperDiagnostics.runCommand("/bin/launchctl", arguments: ["list"]).output
        let plists = readUserLaunchAgentPlists(home: homeDirectory)
        return parseLaunchAgentDiagnostics(launchctlOutput: out, plists: plists)
    }

    nonisolated static func parseStuckLaunchAgents(launchctlOutput: String) -> [AIStuckLaunchAgent] {
        parseLaunchAgentDiagnostics(launchctlOutput: launchctlOutput, plists: [:])
    }

    nonisolated static func parseLaunchAgentDiagnostics(
        launchctlOutput: String,
        plists: [String: AILaunchAgentPlistInfo]
    ) -> [AIStuckLaunchAgent] {
        var results: [AIStuckLaunchAgent] = []
        var seenLabels = Set<String>()

        for raw in launchctlOutput.components(separatedBy: .newlines) {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("PID") else { continue }
            let parts = trimmed.split(maxSplits: 2, whereSeparator: \.isWhitespace)
            guard parts.count == 3 else { continue }
            let pid = String(parts[0])
            let label = String(parts[2])
            guard !label.hasPrefix("com.apple."),
                  let code = Int(parts[1]) else { continue }

            let plist = plists[label]
            let isRunning = pid != "-"
            let effectiveThrottle = plist?.throttleInterval ?? (plist?.keepAlive == true ? 10 : nil)
            let isNonZero = code != 0 && !(isRunning && code == -15)
            let isFastRetry = (plist?.keepAlive == true) && (effectiveThrottle ?? 60) < 60 && (isNonZero || !isRunning || (plist?.throttleInterval ?? 60) < 30)

            guard isNonZero || isFastRetry else { continue }
            seenLabels.insert(label)

            let stderrLower = (plist?.lastStderrLine ?? "").lowercased()
            let issueKind: AILaunchAgentIssueKind = (isNonZero && isFastRetry)
                ? .failingFastLoop
                : (isFastRetry ? .fastRetryLoop : .nonZeroExit)

            let explanation: String
            let isHarmless: Bool
            let costVerdict: String

            if stderrLower.contains("permissionerror") || stderrLower.contains("operation not permitted") {
                explanation = "Exit \(code) — macOS blocked background folder/removable-volume access (PermissionError). Grant Files & Folders / Removable Volumes access or run manually."
                isHarmless = !isFastRetry
                costVerdict = isFastRetry ? "Costing CPU/log churn — fast retry loop" : "Harmless (runs infrequently; no steady RAM/CPU cost)"
            } else if code == 255 || stderrLower.contains("connection refused") || stderrLower.contains("no route to host") || stderrLower.contains("operation timed out") {
                if let t = effectiveThrottle, t < 60 {
                    explanation = "Exit \(code) — remote host or SSH tunnel is unreachable (device asleep/offline), and ThrottleInterval=\(t)s retries faster than every 60s. Recommend 300s+."
                    isHarmless = false
                    costVerdict = "Costing CPU wakeups & log writes — raise ThrottleInterval to 300s+"
                } else {
                    explanation = "Exit 255 — remote host or SSH tunnel unreachable (target device may be asleep or offline)."
                    isHarmless = true
                    costVerdict = "Harmless while peer is asleep (throttled safely)"
                }
            } else if !isNonZero && isFastRetry, let t = effectiveThrottle {
                explanation = "KeepAlive agent uses ThrottleInterval=\(t)s (< 60s). If the target host or service goes offline, launchd will retry rapidly — recommend 300s+ for network/SSH agents."
                isHarmless = false
                costVerdict = "Fast retry config (ThrottleInterval=\(t)s) — recommend 300s+"
            } else {
                switch code {
                case 127:
                    explanation = "Exit 127 — command or executable path not found."
                    isHarmless = !isFastRetry
                    costVerdict = isFastRetry ? "Costing repeated launchd respawns" : "Harmless (not holding RAM)"
                case 126:
                    explanation = "Exit 126 — file exists but is not executable."
                    isHarmless = !isFastRetry
                    costVerdict = isFastRetry ? "Costing repeated launchd respawns" : "Harmless (not holding RAM)"
                case 78:
                    explanation = "Exit 78 — configuration error in LaunchAgent plist."
                    isHarmless = true
                    costVerdict = "Harmless (launchd stopped retrying)"
                default:
                    if let t = effectiveThrottle, t < 60, plist?.keepAlive == true {
                        explanation = isRunning
                            ? "Running (PID \(pid)); previous run exited with status \(code) and ThrottleInterval=\(t)s (< 60s). Recommend 300s+ if it depends on an offline peer."
                            : "Exited with status \(code) and ThrottleInterval=\(t)s (< 60s). Recommend raising ThrottleInterval to 300s+."
                        isHarmless = false
                        costVerdict = "Fast retry risk (ThrottleInterval=\(t)s) — check stderr"
                    } else {
                        explanation = isRunning
                            ? "Running (PID \(pid)); previous run exited with status \(code)."
                            : "Exited with status \(code)."
                        isHarmless = (plist?.startInterval ?? 600) >= 300
                        costVerdict = isHarmless ? "Harmless (periodic task; low overhead)" : "Check stderr for recurring failure"
                    }
                }
            }

            results.append(AIStuckLaunchAgent(
                id: label,
                label: label,
                pid: pid,
                exitCode: code,
                explanation: explanation,
                issueKind: issueKind,
                throttleInterval: effectiveThrottle,
                lastStderrLine: plist?.lastStderrLine,
                plistDisplayPath: plist?.displayPath,
                isHarmless: isHarmless,
                costVerdict: costVerdict
            ))
        }

        // Also catch unloaded/unlisted plists with KeepAlive + ThrottleInterval < 60 if not already seen.
        for (label, plist) in plists where !seenLabels.contains(label) {
            if plist.keepAlive, let t = plist.throttleInterval, t < 60 {
                results.append(AIStuckLaunchAgent(
                    id: label,
                    label: label,
                    pid: "-",
                    exitCode: 0,
                    explanation: "KeepAlive LaunchAgent sets ThrottleInterval=\(t)s (< 60s). If its target goes offline, it will retry rapidly — recommend 300s+.",
                    issueKind: .fastRetryLoop,
                    throttleInterval: t,
                    lastStderrLine: plist.lastStderrLine,
                    plistDisplayPath: plist.displayPath,
                    isHarmless: false,
                    costVerdict: "Fast retry config (ThrottleInterval=\(t)s) — recommend 300s+"
                ))
            }
        }

        return results.sorted { lhs, rhs in
            if lhs.isHarmless != rhs.isHarmless { return !lhs.isHarmless }
            return lhs.label < rhs.label
        }
    }

    nonisolated static func readHermesGatewayState(home: String) -> (pid: Int32?, activeAgents: Int) {
        let path = "\(home)/.hermes/gateway_state.json"
        guard let data = FileManager.default.contents(atPath: path),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return (nil, 0)
        }
        return (json["pid"] as? Int32 ?? (json["pid"] as? Int).map(Int32.init), json["active_agents"] as? Int ?? 0)
    }

    nonisolated static func restartHermesGatewayIfIdle() -> AIWiringApplyResult {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let state = readHermesGatewayState(home: home)
        guard state.activeAgents == 0 else {
            return AIWiringApplyResult(succeeded: false, message: "Refused restart: \(state.activeAgents) Hermes agent(s) are active.", backupPath: nil)
        }
        let uid = getuid()
        let res = HousekeeperDiagnostics.runCommand("/bin/launchctl", arguments: ["kickstart", "-k", "gui/\(uid)/ai.hermes.gateway"])
        if res.status == 0 {
            return AIWiringApplyResult(succeeded: true, message: "Hermes gateway restarted cleanly.", backupPath: nil)
        }
        return AIWiringApplyResult(succeeded: false, message: "Could not restart Hermes gateway: \(res.output.trimmingCharacters(in: .whitespacesAndNewlines))", backupPath: nil)
    }

    // MARK: Permissions Split Checker

    nonisolated static func scanPermissions() -> [AIPermissionEntry] {
        let fm = FileManager.default
        var entries: [AIPermissionEntry] = []

        // Housekeeper itself
        let hkFDA = PermissionProbe.hasFullDiskAccess()
        entries.append(AIPermissionEntry(
            id: "housekeeper",
            appName: "Housekeeper",
            appPath: "/Applications/Housekeeper.app",
            accessibility: .unknown,
            screenRecording: .unknown,
            fullDiskAccess: hkFDA ? .granted : .missing,
            note: "Full Disk Access lets Housekeeper scan caches and browser profiles cleanly."
        ))

        // Cua Driver
        let cuaBin = "/Applications/CuaDriver.app/Contents/MacOS/cua-driver"
        if fm.isExecutableFile(atPath: cuaBin) {
            let out = HousekeeperDiagnostics.runCommand(cuaBin, arguments: ["permissions", "status"]).output.lowercased()
            let ax: AIPermissionEntry.PermissionStatus = out.contains("accessibility") && out.contains("on") ? .granted : (out.contains("off") ? .missing : .unknown)
            let sr: AIPermissionEntry.PermissionStatus = out.contains("screen recording") && out.contains("on") ? .granted : (out.contains("screen recording") && out.contains("off") ? .missing : .unknown)
            entries.append(AIPermissionEntry(
                id: "cua-driver",
                appName: "Cua Driver",
                appPath: "/Applications/CuaDriver.app",
                accessibility: ax,
                screenRecording: sr,
                fullDiskAccess: nil,
                note: "Primary native-window automation driver."
            ))
        }

        // Open Computer Use
        let ocuCLI = "/opt/homebrew/bin/open-computer-use"
        if fm.isExecutableFile(atPath: ocuCLI) {
            let out = HousekeeperDiagnostics.runCommand("/usr/bin/env", arguments: ["PATH=/opt/homebrew/bin:/usr/bin:/bin", ocuCLI, "doctor"]).output.lowercased()
            let ax: AIPermissionEntry.PermissionStatus = out.contains("accessibility=granted") || out.contains("accessibility=true") ? .granted : (out.contains("accessibility=denied") ? .missing : .unknown)
            let sr: AIPermissionEntry.PermissionStatus = out.contains("screenrecording=granted") || out.contains("screen recording=true") ? .granted : (out.contains("screenrecording=denied") ? .missing : .unknown)
            entries.append(AIPermissionEntry(
                id: "open-computer-use",
                appName: "Open Computer Use",
                appPath: "/opt/homebrew/lib/node_modules/open-computer-use/dist/Open Computer Use.app",
                accessibility: ax,
                screenRecording: sr,
                fullDiskAccess: nil,
                note: "Alternate native-window automation driver."
            ))
        }

        // Opensky (optional local front-end)
        if fm.fileExists(atPath: "/Applications/Opensky.app") {
            entries.append(AIPermissionEntry(
                id: "opensky",
                appName: "Opensky",
                appPath: "/Applications/Opensky.app",
                accessibility: .unknown,
                screenRecording: .unknown,
                fullDiskAccess: nil,
                note: "Verify inside Opensky settings. Avoid granting broader System & App Protection Override unless explicitly intended."
            ))
        }

        return entries
    }

    // MARK: AI Leftovers & Disposable Cache Bloat

    nonisolated static func scanLeftovers(home: String) -> [AILeftoverItem] {
        let fm = FileManager.default
        var items: [AILeftoverItem] = []

        // 1. Orphaned uv archive venvs holding retired packages (macos-mcp / open-skydive)
        let uvArchiveRoot = "\(home)/.cache/uv/archive-v0"
        if let dirs = try? fm.contentsOfDirectory(atPath: uvArchiveRoot) {
            for d in dirs.sorted() {
                let full = "\(uvArchiveRoot)/\(d)"
                let binDir = "\(full)/bin"
                let hasLegacy = fm.fileExists(atPath: "\(binDir)/macos-mcp") || fm.fileExists(atPath: "\(binDir)/openskydive")
                if hasLegacy {
                    items.append(AILeftoverItem(
                        id: "uv:\(full)",
                        path: full,
                        displayPath: abbreviate(full, home: home),
                        category: "Retired uv Archive",
                        reason: "Cached Python environment for a retired MCP server (macos-mcp / open-skydive).",
                        sizeBytes: directorySize(full),
                        isSelected: true
                    ))
                }
            }
        }

        // 2. Hermes emergency DB backups & old config/env .bak files
        let hermesDir = "\(home)/.hermes"
        if let entries = try? fm.contentsOfDirectory(atPath: hermesDir) {
            for name in entries.sorted() {
                let full = "\(hermesDir)/\(name)"
                if name.hasPrefix("state.db.pre-update-emergency-") && name.hasSuffix(".bak") {
                    items.append(AILeftoverItem(
                        id: "dbbak:\(full)",
                        path: full,
                        displayPath: abbreviate(full, home: home),
                        category: "Emergency DB Backup",
                        reason: "Pre-update SQLite safety backup. Safe to trash once Hermes runs normally.",
                        sizeBytes: fileOrDirSize(full),
                        isSelected: false
                    ))
                } else if name.hasPrefix("config.yaml.bak-") || name.hasPrefix(".env.bak-") {
                    items.append(AILeftoverItem(
                        id: "cfgbak:\(full)",
                        path: full,
                        displayPath: abbreviate(full, home: home),
                        category: "Old Config Backup",
                        reason: "Superseded config backup file.",
                        sizeBytes: fileOrDirSize(full),
                        isSelected: false
                    ))
                }
            }
        }

        // 3. Deleted Hermes profiles
        let deletedProfiles = "\(home)/.hermes/profiles/.deleted"
        if let entries = try? fm.contentsOfDirectory(atPath: deletedProfiles) {
            for name in entries.sorted() where !name.hasPrefix(".") {
                let full = "\(deletedProfiles)/\(name)"
                items.append(AILeftoverItem(
                    id: "delprof:\(full)",
                    path: full,
                    displayPath: abbreviate(full, home: home),
                    category: "Deleted Profile",
                    reason: "Previously removed Hermes profile leftover.",
                    sizeBytes: fileOrDirSize(full),
                    isSelected: true
                ))
            }
        }

        // 4. DSH .bak files
        let dshProfiles = "\(home)/.dsh/profiles"
        if let profs = try? fm.contentsOfDirectory(atPath: dshProfiles) {
            for p in profs.sorted() where !p.hasPrefix(".") {
                let pDir = "\(dshProfiles)/\(p)"
                if let files = try? fm.contentsOfDirectory(atPath: pDir) {
                    for f in files.sorted() where f.contains(".bak-") {
                        let full = "\(pDir)/\(f)"
                        items.append(AILeftoverItem(
                            id: "dshbak:\(full)",
                            path: full,
                            displayPath: abbreviate(full, home: home),
                            category: "Old Config Backup",
                            reason: "Superseded DSH profile backup.",
                            sizeBytes: fileOrDirSize(full),
                            isSelected: false
                        ))
                    }
                }
            }
        }

        // 5. Large npx caches
        let npxRoot = "\(home)/.npm/_npx"
        if let entries = try? fm.contentsOfDirectory(atPath: npxRoot) {
            for name in entries.sorted() where !name.hasPrefix(".") {
                let full = "\(npxRoot)/\(name)"
                let sz = directorySize(full)
                if sz >= 20_000_000 {
                    items.append(AILeftoverItem(
                        id: "npx:\(full)",
                        path: full,
                        displayPath: abbreviate(full, home: home),
                        category: "npx Cache",
                        reason: "Temporary package cache downloaded by npx. Re-downloaded automatically if ever needed.",
                        sizeBytes: sz,
                        isSelected: false
                    ))
                }
            }
        }

        return items.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    nonisolated static func trashLeftovers(_ items: [AILeftoverItem]) -> (moved: Int, freedBytes: Int64, failures: [String]) {
        let fm = FileManager.default
        var moved = 0
        var freed: Int64 = 0
        var failures: [String] = []
        for item in items {
            let url = URL(fileURLWithPath: item.path)
            guard fm.fileExists(atPath: url.path) else { continue }
            do {
                try fm.trashItem(at: url, resultingItemURL: nil)
                moved += 1
                freed &+= item.sizeBytes
            } catch {
                failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return (moved, freed, failures)
    }

    // MARK: Skills Sync Parity

    nonisolated static func scanSkillsParity(home: String) -> (canonicalCount: Int, stores: [AISkillStoreHealth]) {
        let fm = FileManager.default
        let canonicalRoot = "\(home)/Skills"
        guard let entries = try? fm.contentsOfDirectory(atPath: canonicalRoot) else {
            return (0, [])
        }
        let canonical = entries.filter { name in
            !name.hasPrefix(".") && fm.fileExists(atPath: "\(canonicalRoot)/\(name)/SKILL.md")
        }.sorted()
        guard !canonical.isEmpty else { return (0, []) }

        let candidates: [(name: String, path: String)] = [
            ("Claude Code", "\(home)/.claude/skills"),
            ("Codex CLI", "\(home)/.codex/skills"),
            ("Gemini / Antigravity", "\(home)/.gemini/config/skills"),
            ("DeepSeek Harness", "\(home)/.dsh/skills"),
            ("Hermes", "\(home)/.hermes/skills"),
            ("OpenCode", "\(home)/.config/opencode/skills"),
            ("Agents", "\(home)/.agents/skills")
        ]

        var stores: [AISkillStoreHealth] = []
        for c in candidates where fm.fileExists(atPath: c.path) {
            let items = (try? fm.contentsOfDirectory(atPath: c.path)) ?? []
            var broken: [String] = []
            var present: Set<String> = []
            for item in items where !item.hasPrefix(".") {
                let full = "\(c.path)/\(item)"
                if fm.fileExists(atPath: full) {
                    present.insert(item)
                } else {
                    broken.append(item)
                }
            }
            let missing = canonical.filter { !present.contains($0) }.count
            stores.append(AISkillStoreHealth(
                id: c.path,
                storeName: c.name,
                displayPath: abbreviate(c.path, home: home),
                linkedCount: canonical.count - missing,
                canonicalCount: canonical.count,
                brokenLinks: broken.sorted(),
                missingCount: missing
            ))
        }
        return (canonical.count, stores)
    }

    // MARK: Skills Sync Status, Backup & Cloud Tracker

    nonisolated static func skillsSyncConfigDir(home: String = FileManager.default.homeDirectoryForCurrentUser.path) -> String {
        "\(home)/.config/c3po-skills-sync"
    }

    nonisolated static func resolveSkillsSyncHelper(home: String) -> String? {
        let fm = FileManager.default
        let configPath = "\(skillsSyncConfigDir(home: home))/config.json"
        if let data = fm.contents(atPath: configPath),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let configured = obj["helper_path"] as? String,
           !configured.isEmpty,
           fm.fileExists(atPath: configured) {
            return configured
        }
        let candidates = [
            "\(home)/C3PO/Tools/skills-cloud-sync.py",
            "\(home)/Skills/auto-skill-learning/scripts/skills-cloud-sync.py"
        ]
        return candidates.first { fm.fileExists(atPath: $0) }
    }

    nonisolated static func loadCloudUploads(home: String = FileManager.default.homeDirectoryForCurrentUser.path) -> [String: AISkillCloudUploadEntry] {
        let path = "\(skillsSyncConfigDir(home: home))/cloud-uploads.json"
        guard let data = FileManager.default.contents(atPath: path),
              let decoded = try? JSONDecoder().decode([String: AISkillCloudUploadEntry].self, from: data) else {
            return [:]
        }
        return decoded
    }

    nonisolated static func saveCloudUploads(_ entries: [String: AISkillCloudUploadEntry], home: String = FileManager.default.homeDirectoryForCurrentUser.path) {
        let dir = skillsSyncConfigDir(home: home)
        let fm = FileManager.default
        try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let path = "\(dir)/cloud-uploads.json"
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
    }

    nonisolated static func loadSkillsSyncSnapshot(
        home: String,
        fallbackCount: Int = 0,
        fallbackStores: [AISkillStoreHealth] = []
    ) -> AISkillsSyncSnapshot {
        let fm = FileManager.default
        let hasHelper = resolveSkillsSyncHelper(home: home) != nil
        let statusPath = "\(skillsSyncConfigDir(home: home))/status.json"

        var snap = AISkillsSyncSnapshot()
        snap.canonicalPath = "\(home)/Skills"
        snap.backupDir = "\(home)/Desktop/AI Skills Backup"
        snap.canonicalSkillCount = fallbackCount
        snap.stores = fallbackStores
        snap.hasSyncHelper = hasHelper

        if let data = fm.contents(atPath: statusPath),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            snap.syncState = (obj["sync_state"] as? String) ?? "local_only"
            snap.statusLabel = (obj["status_label"] as? String) ?? "Not checked online yet"
            snap.statusDetail = (obj["status_detail"] as? String) ?? ""
            snap.role = (obj["role"] as? String) ?? "publisher"
            snap.repoPath = (obj["repo_path"] as? String) ?? ""
            snap.canonicalPath = (obj["canonical_path"] as? String) ?? snap.canonicalPath
            snap.backupDir = (obj["backup_dir"] as? String) ?? snap.backupDir
            snap.remoteBranch = (obj["remote_branch"] as? String) ?? "origin/main"
            snap.lastCheckAt = obj["last_check_at"] as? String
            snap.lastSuccessfulCheckAt = obj["last_successful_check_at"] as? String
            snap.lastBackupAt = obj["last_backup_at"] as? String
            snap.localCommit = (obj["local_commit"] as? String) ?? ""
            snap.localCommitSubject = (obj["local_commit_subject"] as? String) ?? ""
            snap.remoteCommit = (obj["remote_commit"] as? String) ?? ""
            snap.aheadCount = (obj["ahead_count"] as? Int) ?? 0
            snap.behindCount = (obj["behind_count"] as? Int) ?? 0
            snap.dirtyFiles = (obj["dirty_files"] as? [String]) ?? []
            if let count = obj["canonical_skill_count"] as? Int {
                snap.canonicalSkillCount = count
            }
            if let rawStores = obj["stores"] as? [[String: Any]] {
                let parsed: [AISkillStoreHealth] = rawStores.compactMap { row in
                    guard let name = row["name"] as? String,
                          let path = row["path"] as? String else { return nil }
                    let linked = (row["linked"] as? Int) ?? 0
                    let canonical = (row["canonical"] as? Int) ?? snap.canonicalSkillCount
                    let broken = (row["broken"] as? [String]) ?? []
                    let missing = (row["missing"] as? Int) ?? 0
                    return AISkillStoreHealth(
                        id: path,
                        storeName: name,
                        displayPath: path,
                        linkedCount: linked,
                        canonicalCount: canonical,
                        brokenLinks: broken,
                        missingCount: missing
                    )
                }
                if !parsed.isEmpty { snap.stores = parsed }
            }
            if let rawCommits = obj["recent_commits"] as? [[String: Any]],
               let cData = try? JSONSerialization.data(withJSONObject: rawCommits),
               let decoded = try? JSONDecoder().decode([AISkillCommitEntry].self, from: cData) {
                snap.recentCommits = decoded
            }
            if let rawSkills = obj["skills"] as? [[String: Any]],
               let sData = try? JSONSerialization.data(withJSONObject: rawSkills),
               let decoded = try? JSONDecoder().decode([AISkillCatalogItem].self, from: sData) {
                snap.skills = decoded
            }
        } else if fallbackCount > 0 {
            snap.syncState = "local_only"
            snap.statusLabel = hasHelper ? "Not checked online yet" : "Local skills only"
            snap.statusDetail = hasHelper
                ? "Click Check Now to compare your \(fallbackCount) local skills with GitHub."
                : "Found \(fallbackCount) local skills. Add a sync helper to check GitHub automatically."
        }
        return snap
    }

    nonisolated static func formatFriendlyTimestamp(_ iso: String?) -> String {
        guard let iso, !iso.isEmpty else { return "Never" }
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var date = parser.date(from: iso)
        if date == nil {
            parser.formatOptions = [.withInternetDateTime]
            date = parser.date(from: iso)
        }
        guard let resolved = date else { return iso }
        let fmt = DateFormatter()
        fmt.dateFormat = "MMM d, yyyy — HH:mm"
        return fmt.string(from: resolved)
    }

    // MARK: External Drives & Dangling Symlinks

    nonisolated static func scanMountedExternalVolumes() -> [String] {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: "/Volumes")) ?? []
        return names.filter { name in
            !name.hasPrefix(".") && name != "Macintosh HD" && name != "Preboot" && name != "Recovery" && name != "VM"
        }.sorted()
    }

    nonisolated static func scanDanglingSymlinks(home: String) -> [String] {
        let fm = FileManager.default
        var dangling: [String] = []
        // Only probe TCC-protected Desktop/Documents folders when Full Disk Access is granted,
        // so opening AI Workstation never hangs behind an unexpected macOS permission sheet.
        var roots = ["\(home)/Developer", "\(home)/Projects"]
        if PermissionProbe.hasFullDiskAccess() {
            roots.insert(contentsOf: ["\(home)/Desktop", "\(home)/Documents"], at: 0)
        }
        for root in roots where fm.fileExists(atPath: root) {
            guard let items = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for name in items where !name.hasPrefix(".") {
                let full = "\(root)/\(name)"
                if let attrs = try? fm.attributesOfItem(atPath: full),
                   attrs[.type] as? FileAttributeType == .typeSymbolicLink,
                   !fm.fileExists(atPath: full) {
                    dangling.append(abbreviate(full, home: home))
                }
            }
        }
        return dangling.sorted()
    }

    // MARK: Endpoints & RAM Fit

    nonisolated static func parseHostPort(_ raw: String) -> (host: String, port: Int)? {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "http://", with: "")
            .replacingOccurrences(of: "https://", with: "")
            .split(separator: "/").first.map(String.init) ?? ""
        let parts = cleaned.split(separator: ":", maxSplits: 1)
        guard parts.count == 2,
              !parts[0].isEmpty,
              let port = Int(parts[1]),
              (1...65535).contains(port) else { return nil }
        return (String(parts[0]), port)
    }

    nonisolated static func scanEndpoints(customEntries: [String]) -> [AIEndpointStatus] {
        var targets: [(label: String, host: String, port: Int, custom: Bool)] = [
            ("oMLX", "127.0.0.1", 8000, false),
            ("Ollama", "127.0.0.1", 11434, false),
            ("LM Studio", "127.0.0.1", 1234, false)
        ]
        for entry in customEntries {
            if let hp = parseHostPort(entry) {
                targets.append((hp.host, hp.host, hp.port, true))
            }
        }
        final class EndpointBox: @unchecked Sendable {
            let lock = NSLock()
            var values: [Int: AIEndpointStatus] = [:]
        }
        let box = EndpointBox()
        let group = DispatchGroup()
        for (idx, t) in targets.enumerated() {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                let reachable = probeTCPReachable(host: t.host, port: t.port, timeoutMs: 250)
                let status = AIEndpointStatus(
                    id: "\(t.host):\(t.port)",
                    label: t.label,
                    host: t.host,
                    port: t.port,
                    isReachable: reachable,
                    isCustom: t.custom
                )
                box.lock.lock()
                box.values[idx] = status
                box.lock.unlock()
                group.leave()
            }
        }
        group.wait()
        return (0..<targets.count).compactMap { box.values[$0] }
    }

    /// Native non-blocking POSIX TCP reachability probe (~1 ms on loopback, bounded by `timeoutMs`),
    /// avoiding sequential `/usr/bin/nc` subprocess forks.
    nonisolated static func probeTCPReachable(host: String, port: Int, timeoutMs: Int32 = 250) -> Bool {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var result: UnsafeMutablePointer<addrinfo>?
        let rc = getaddrinfo(host, "\(port)", &hints, &result)
        guard rc == 0, let first = result else { return false }
        defer { freeaddrinfo(first) }

        var ptr: UnsafeMutablePointer<addrinfo>? = first
        while let current = ptr {
            let ai = current.pointee
            let fd = Darwin.socket(ai.ai_family, ai.ai_socktype, ai.ai_protocol)
            if fd >= 0 {
                defer { Darwin.close(fd) }
                let flags = fcntl(fd, F_GETFL, 0)
                _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
                let conn = Darwin.connect(fd, ai.ai_addr, ai.ai_addrlen)
                if conn == 0 {
                    return true
                }
                if errno == EINPROGRESS {
                    var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    let ready = Darwin.poll(&pfd, 1, timeoutMs)
                    if ready > 0 && (pfd.revents & Int16(POLLOUT)) != 0 {
                        var soError: Int32 = 0
                        var len = socklen_t(MemoryLayout<Int32>.size)
                        if getsockopt(fd, SOL_SOCKET, SO_ERROR, &soError, &len) == 0 && soError == 0 {
                            return true
                        }
                    }
                }
            }
            ptr = ai.ai_next
        }
        return false
    }

    /// Pure testable pre-load RAM fit check (~15% runtime/KV overhead buffer).
    nonisolated static func evaluateRAMFit(modelBytes: UInt64, freeBytes: UInt64, pressureLabel: String) -> AIRAMFitAssessment {
        let overhead = UInt64(Double(modelBytes) * 1.15)
        if pressureLabel.lowercased() == "critical" {
            return AIRAMFitAssessment(
                fitsComfortably: false,
                estimatedNeededBytes: overhead,
                shortfallBytes: overhead > freeBytes ? overhead - freeBytes : 0,
                message: "Memory pressure is Critical. Unload an active model or close heavy apps before loading."
            )
        }
        if overhead <= freeBytes {
            return AIRAMFitAssessment(
                fitsComfortably: true,
                estimatedNeededBytes: overhead,
                shortfallBytes: 0,
                message: "Fits comfortably in free memory."
            )
        }
        let shortfall = overhead - freeBytes
        let needStr = ByteCountFormatter.string(fromByteCount: Int64(shortfall), countStyle: .memory)
        return AIRAMFitAssessment(
            fitsComfortably: false,
            estimatedNeededBytes: overhead,
            shortfallBytes: shortfall,
            message: "Needs ~\(needStr) more free RAM to avoid swap. Unload another model or close heavy apps first."
        )
    }

    // MARK: Helpers

    nonisolated private static func leadingSpaces(_ line: String) -> Int {
        line.prefix(while: { $0 == " " }).count
    }

    nonisolated private static func abbreviate(_ path: String, home: String) -> String {
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    nonisolated private static func fileOrDirSize(_ path: String) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDir) else { return 0 }
        if isDir.boolValue { return directorySize(path) }
        return ((try? fm.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    nonisolated private static func directorySize(_ path: String) -> Int64 {
        let fm = FileManager.default
        let rootURL = URL(fileURLWithPath: path, isDirectory: true)
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey]
        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: keys,
            options: []
        ) else { return 0 }
        var total: Int64 = 0
        var seen = 0
        for case let fileURL as URL in enumerator {
            seen += 1
            if seen > 25_000 { break }
            if let values = try? fileURL.resourceValues(forKeys: Set(keys)),
               values.isRegularFile == true {
                total &+= Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
            }
        }
        return total
    }
}
