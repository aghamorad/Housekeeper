import Foundation
import Darwin
import AppKit

// MARK: - Process Safety Level

public enum ProcessSafetyLevel: String, Equatable, Codable, Sendable {
    case safeToQuit = "Safe to Quit"
    case caution = "Caution"
    case systemProtected = "System Protected"
}

// MARK: - AI Worker Kinds & Live Activity State

public enum AIWorkerKind: String, Equatable, Sendable {
    case omlx
    case voiceStudioBackend
    case voiceStudioSidecar
    case museInference
    case mlxLocalAI
    case ollama
    case llamaServer
    case speechToText
}

public enum AIWorkerActivityState: String, Equatable, Sendable {
    case active
    case idleModelInRAM
    case waitingUnloaded

    public var badgeText: String {
        switch self {
        case .active: return "Active"
        case .idleModelInRAM: return "Idle · model in RAM"
        case .waitingUnloaded: return "Waiting · unloaded"
        }
    }

    public func plainExplanation(memoryBytes: UInt64) -> String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(memoryBytes), countStyle: .memory)
        switch self {
        case .active:
            return "Working right now (CPU/GPU busy or active request). Wait until finished before unloading."
        case .idleModelInRAM:
            return "Finished / waiting — holding \(size) in RAM. Safe to unload to free memory."
        case .waitingUnloaded:
            return "Server running with minimal memory (no large model loaded)."
        }
    }
}

public struct WorkerClassification: Equatable, Sendable {
    public let displayName: String
    public let category: String
    public let summary: String
    public let safetyAdvice: String
    public let icon: String
    public let ownerApp: String?
    public let isAIWorker: Bool
    public let workerKind: AIWorkerKind?
    /// Approximate expected weight size on disk for bloat comparison when known (bytes).
    public let expectedWeightsBytes: UInt64?
}

public struct WebKitOwnerInfo: Equatable, Sendable {
    public let ownerApp: String
    public let displayName: String
    public let category: String
    public let summary: String
    public let icon: String
}

public enum AIWorkerStateClassifier {
    /// Classifies whether a local AI worker is actively computing, sitting idle
    /// while holding a model in unified RAM, or waiting unloaded with minimal RAM.
    public static func classify(
        kind: AIWorkerKind,
        memoryBytes: UInt64,
        cpuShare: Double,
        hasLoadedModel: Bool = false,
        hasActiveRequest: Bool = false
    ) -> AIWorkerActivityState {
        if hasActiveRequest || cpuShare >= 0.12 {
            return .active
        }
        if hasLoadedModel {
            return .idleModelInRAM
        }
        let threshold: UInt64
        switch kind {
        case .omlx:
            threshold = 1_500_000_000
        case .voiceStudioSidecar:
            threshold = 600_000_000
        case .voiceStudioBackend:
            threshold = 1_200_000_000
        case .museInference, .mlxLocalAI, .ollama, .llamaServer, .speechToText:
            threshold = 800_000_000
        }
        return memoryBytes >= threshold ? .idleModelInRAM : .waitingUnloaded
    }
}

// MARK: - GPU / MLX Memory Bloat Detector (Real phys_footprint, never ps RSS)

public struct GPUMemoryBloatAlert: Identifiable, Equatable, Sendable {
    public let id: String
    public let pid: pid_t
    public let processName: String
    public let currentBytes: UInt64
    public let peakBytes: UInt64
    public let growthBytes: UInt64
    public let windowSeconds: TimeInterval
    public let expectedWeightsBytes: UInt64?
    public let swapUsedBytes: UInt64
    public let swapRising: Bool
    public let title: String
    public let detail: String
    public let diagnosticCopyText: String
}

public struct AIMemoryBloatSample: Equatable, Sendable {
    public let timestamp: Date
    public let bytes: UInt64

    public init(timestamp: Date, bytes: UInt64) {
        self.timestamp = timestamp
        self.bytes = bytes
    }
}

/// Lightweight rolling tracker for heavy Python / MLX / PyTorch / AI workers.
/// Only updated while the panel/monitor is actively open (zero background drain).
public struct AIMemoryBloatTracker: Sendable {
    public static let steepGrowthThresholdBytes: UInt64 = 2 * 1_073_741_824 // +2 GiB
    public static let steepGrowthWindowSeconds: TimeInterval = 180          // 3 minutes
    public static let bloatFloorBytes: UInt64 = 3 * 1_073_741_824           // >= 3 GiB to avoid tiny cold-start noise
    public static let oversizedThresholdBytes: UInt64 = 12 * 1_073_741_824  // > 12 GiB

    private var samplesByPID: [pid_t: [AIMemoryBloatSample]] = [:]
    private var peakByPID: [pid_t: UInt64] = [:]
    private var swapHistory: [AIMemoryBloatSample] = []

    public init() {}

    public mutating func reset() {
        samplesByPID.removeAll()
        peakByPID.removeAll()
        swapHistory.removeAll()
    }

    public mutating func recordSwap(bytes: UInt64, at now: Date = Date()) -> Bool {
        swapHistory.append(AIMemoryBloatSample(timestamp: now, bytes: bytes))
        let cutoff = now.addingTimeInterval(-300)
        swapHistory.removeAll { $0.timestamp < cutoff }
        guard let earliest = swapHistory.first else { return false }
        return bytes > earliest.bytes &+ (256 * 1_048_576)
    }

    public mutating func prune(keeping activePIDs: Set<pid_t>) {
        samplesByPID = samplesByPID.filter { activePIDs.contains($0.key) }
        peakByPID = peakByPID.filter { activePIDs.contains($0.key) }
    }

    /// Records a real `phys_footprint` reading for a heavy AI/Python/MLX worker and
    /// returns a plain-English alert if steep GPU/MLX memory bloat is detected.
    public mutating func evaluate(
        pid: pid_t,
        processName: String,
        scriptHint: String?,
        workerKind: AIWorkerKind?,
        physFootprintBytes: UInt64,
        expectedWeightsBytes: UInt64?,
        swapUsedBytes: UInt64,
        swapRising: Bool,
        at now: Date = Date()
    ) -> GPUMemoryBloatAlert? {
        var history = samplesByPID[pid] ?? []
        history.append(AIMemoryBloatSample(timestamp: now, bytes: physFootprintBytes))
        let cutoff = now.addingTimeInterval(-300)
        history.removeAll { $0.timestamp < cutoff }
        samplesByPID[pid] = history

        let peak = max(peakByPID[pid] ?? 0, physFootprintBytes)
        peakByPID[pid] = peak

        // Compare against earliest sample within the 3-minute steep-growth window.
        let windowStart = now.addingTimeInterval(-Self.steepGrowthWindowSeconds)
        let recent = history.filter { $0.timestamp >= windowStart }
        let baseline = recent.first ?? AIMemoryBloatSample(timestamp: now, bytes: physFootprintBytes)
        let growthBytes = physFootprintBytes > baseline.bytes ? physFootprintBytes - baseline.bytes : 0
        let elapsed = max(0, now.timeIntervalSince(baseline.timestamp))

        let steepGrowth = physFootprintBytes >= Self.bloatFloorBytes
            && growthBytes >= Self.steepGrowthThresholdBytes
            && elapsed > 0
            && elapsed <= Self.steepGrowthWindowSeconds

        // Oversized check: > 12 GB when weights on disk are known to be much smaller
        // (excludes intentionally huge 20B+ LLM servers like oMLX and Muse Glimmer unless growing steeply).
        let isExpectedLargeLLM = (workerKind == .omlx || workerKind == .museInference)
        let oversizedVsWeights: Bool = {
            guard physFootprintBytes > Self.oversizedThresholdBytes else { return false }
            if let expected = expectedWeightsBytes, expected > 0 {
                return physFootprintBytes >= expected &* 2
            }
            // Speech sidecars and non-LLM MLX scripts should not exceed 12 GB unless leaking cache.
            return !isExpectedLargeLLM && (workerKind == .voiceStudioSidecar || workerKind == .speechToText)
        }()

        guard steepGrowth || oversizedVsWeights else { return nil }

        let fmtGB: (UInt64) -> String = { bytes in
            String(format: "%.1f GB", Double(bytes) / 1_073_741_824.0)
        }
        let growthRateText: String = {
            guard growthBytes >= 128 * 1_048_576, elapsed >= 5 else {
                return "holding \(fmtGB(physFootprintBytes)) (peak \(fmtGB(peak)))"
            }
            let mins = max(0.1, elapsed / 60.0)
            return String(format: "+%@ in %.1f min", fmtGB(growthBytes), mins)
        }()
        let swapText = swapRising
            ? "macOS swap is rising (\(fmtGB(swapUsedBytes)) on SSD)"
            : (swapUsedBytes > 0 ? "swap steady at \(fmtGB(swapUsedBytes))" : "no swap pressure yet")
        let guardHint = (workerKind == .voiceStudioSidecar || (scriptHint?.lowercased().contains("mlx") == true))
            ? "Check test_mlx_cache_guard.py and ensure mx.set_cache_limit() / mx.clear_cache() run between steps."
            : "Check MLX/PyTorch GPU cache limits (mx.set_cache_limit / mx.clear_cache / torch.mps.empty_cache)."

        let detail = "\(processName) is holding \(fmtGB(physFootprintBytes)) real physical+GPU memory (\(growthRateText)); \(swapText). \(guardHint)"
        let copyText = """
        Housekeeper GPU/MLX Memory Bloat Diagnostic
        Process: \(processName) (PID \(pid))
        Script/Target: \(scriptHint ?? processName)
        Real Memory (phys_footprint): \(fmtGB(physFootprintBytes)) (Peak: \(fmtGB(peak)))
        Growth: \(growthRateText)
        Swap: \(swapText)
        Likely Cause: Missing MLX/GPU cache cap or mx.clear_cache() between batches
        Hint: \(guardHint)
        """

        return GPUMemoryBloatAlert(
            id: "bloat-\(pid)",
            pid: pid,
            processName: processName,
            currentBytes: physFootprintBytes,
            peakBytes: peak,
            growthBytes: growthBytes,
            windowSeconds: elapsed,
            expectedWeightsBytes: expectedWeightsBytes,
            swapUsedBytes: swapUsedBytes,
            swapRising: swapRising,
            title: "GPU memory bloat detected — likely missing cache limit / mx.clear_cache()",
            detail: detail,
            diagnosticCopyText: copyText
        )
    }
}

/// Rate-limits active macOS notifications for GPU/MLX memory bloat so the user
/// receives one calm alert per offending worker PID rather than repeated nags.
public struct GPUBloatNotificationGate: Sendable {
    public static let cooldownSeconds: TimeInterval = 1800 // 30 minutes per PID

    private var lastNotifiedByPID: [pid_t: Date] = [:]

    public init() {}

    public mutating func prune(keeping activePIDs: Set<pid_t>) {
        lastNotifiedByPID = lastNotifiedByPID.filter { activePIDs.contains($0.key) }
    }

    public mutating func shouldNotify(
        alert: GPUMemoryBloatAlert,
        panelIsOpen: Bool,
        at now: Date = Date()
    ) -> Bool {
        guard !panelIsOpen else { return false }
        if let last = lastNotifiedByPID[alert.pid], now.timeIntervalSince(last) < Self.cooldownSeconds {
            return false
        }
        lastNotifiedByPID[alert.pid] = now
        return true
    }

    public static func notificationCopy(for alert: GPUMemoryBloatAlert) -> (title: String, body: String) {
        let currentGB = String(format: "%.1f GB", Double(alert.currentBytes) / 1_073_741_824.0)
        let swapPart: String
        if alert.swapUsedBytes >= 512 * 1_048_576 {
            let swapGB = String(format: "%.1f GB", Double(alert.swapUsedBytes) / 1_073_741_824.0)
            swapPart = " (swap \(swapGB))"
        } else {
            swapPart = ""
        }
        return (
            title: "High AI memory detected",
            body: "\(alert.processName) is using \(currentGB)\(swapPart). Open Housekeeper to inspect or copy the diagnostic."
        )
    }
}

// MARK: - Real RAM Cleanup Planner (Zero Placebo Purge)

public struct RAMCleanupItem: Identifiable, Equatable, Sendable {
    public enum ActionKind: Equatable, Sendable {
        case unloadLocalModel(modelID: String, runtimeTitle: String)
        case flushVoiceStudioMemory(sidecarPIDs: [pid_t])
        case stopIdleSidecar(pid: pid_t)
        case stopIdleMCPHelper(pids: [pid_t], targetAppName: String)
    }

    public let id: String
    public let title: String
    public let owner: String
    public let bytesHeld: UInt64
    public let state: AIWorkerActivityState
    public let plainEffect: String
    public let action: ActionKind
    public let isProtectedActive: Bool
    public var isSelected: Bool

    public init(
        id: String,
        title: String,
        owner: String,
        bytesHeld: UInt64,
        state: AIWorkerActivityState,
        plainEffect: String,
        action: ActionKind,
        isProtectedActive: Bool? = nil,
        isSelected: Bool? = nil
    ) {
        self.id = id
        self.title = title
        self.owner = owner
        self.bytesHeld = bytesHeld
        self.state = state
        self.plainEffect = plainEffect
        self.action = action
        let protected = isProtectedActive ?? (state == .active)
        self.isProtectedActive = protected
        if protected {
            self.isSelected = false
        } else {
            self.isSelected = isSelected ?? (state == .idleModelInRAM)
        }
    }
}

public enum RAMCleanupPlanner {
    public static func selectedBytes(in items: [RAMCleanupItem]) -> UInt64 {
        items.filter { $0.isSelected && !$0.isProtectedActive }
            .reduce(UInt64(0)) { $0 &+ $1.bytesHeld }
    }

    public static func selectableIdleCount(in items: [RAMCleanupItem]) -> Int {
        items.filter { !$0.isProtectedActive }.count
    }

    public static func formatBeforeAfter(beforeUsed: UInt64, afterUsed: UInt64, releasedCount: Int) -> String {
        let fmt: (UInt64) -> String = { bytes in
            String(format: "%.1f GB", Double(bytes) / 1_073_741_824.0)
        }
        guard releasedCount > 0 else {
            return "Nothing idle was unloaded — memory is held by active apps or macOS caches."
        }
        if beforeUsed > afterUsed {
            let freed = beforeUsed - afterUsed
            if freed >= 100 * 1_048_576 {
                return "Before: \(fmt(beforeUsed)) → After: \(fmt(afterUsed)) (freed \(fmt(freed)))"
            }
        }
        return "Before: \(fmt(beforeUsed)) → After: \(fmt(afterUsed)) (unloaded cleanly; macOS reclaims pages as apps need them)"
    }
}

// MARK: - Process Identity

public struct ProcessIdentity: Equatable, Sendable {
    public let pid: pid_t
    public let name: String
    public let displayName: String
    public let category: String
    public let summary: String
    public let parentPid: pid_t?
    public let parentName: String?
    public let parentApp: String?
    public let workingOn: String?
    public let executablePath: String?
    public let safetyLevel: ProcessSafetyLevel
    public let safetyAdvice: String
    public let icon: String
    public let workerKind: AIWorkerKind?
    public let expectedWeightsBytes: UInt64?

    public var safetyLevelText: String {
        safetyLevel.rawValue
    }
}

// MARK: - Process Knowledge Engine

public enum ProcessKnowledge {

    private struct Profile {
        let displayName: String
        let category: String
        let summary: String
        let safetyLevel: ProcessSafetyLevel
        let safetyAdvice: String
        let icon: String
    }

    // MARK: - Encyclopedia of Common Mac & Developer Processes

    private static let encyclopedia: [String: Profile] = [
        // Swift & Xcode Developer Tooling
        "swift-frontend": Profile(
            displayName: "Swift Compiler Frontend",
            category: "Developer Tool · Compiler",
            summary: "Compiles Swift source code into native machine code binaries and interface files.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Cancels the active build job cleanly without harming project source files.",
            icon: "swift"
        ),
        "swift-driver": Profile(
            displayName: "Swift Build Coordinator",
            category: "Developer Tool · Build System",
            summary: "Coordinates module build targets, dependency planning, and compiler sub-processes.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Stops the active build process.",
            icon: "hammer.fill"
        ),
        "swift": Profile(
            displayName: "Swift Language Runner",
            category: "Developer Tool",
            summary: "Executes Swift scripts, package manager actions, or command-line developer commands.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Terminates the running Swift script or package command.",
            icon: "swift"
        ),
        "clang": Profile(
            displayName: "Clang C/C++ Compiler",
            category: "Developer Tool · Compiler",
            summary: "Compiles C, C++, or Objective-C source files into binary object code.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Halts the compilation job without damaging source code.",
            icon: "hammer.fill"
        ),
        "clang++": Profile(
            displayName: "Clang C++ Compiler",
            category: "Developer Tool · Compiler",
            summary: "Compiles modern C++ source code into native binaries.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Halts the compilation job cleanly.",
            icon: "hammer.fill"
        ),
        "xcodebuild": Profile(
            displayName: "Xcode Build Engine",
            category: "Developer Tool · Build System",
            summary: "Command-line tool that coordinates building, testing, and packaging Xcode projects.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Cancels ongoing build or test execution.",
            icon: "hammer.fill"
        ),
        "lldb": Profile(
            displayName: "LLVM Debugger",
            category: "Developer Tool · Debugger",
            summary: "Interactive debugger inspecting, pausing, and controlling an application in development.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Detaches from or terminates the program under inspection.",
            icon: "ladybug.fill"
        ),
        "debugserver": Profile(
            displayName: "LLDB Debug Server",
            category: "Developer Tool · Debugger",
            summary: "Low-level kernel agent attaching debuggers (Xcode/VS Code) to target processes.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Ends the active debugging connection.",
            icon: "ladybug.fill"
        ),
        "SourceKitService": Profile(
            displayName: "Xcode SourceKit Service",
            category: "Developer Tool · Language Server",
            summary: "Powers real-time Swift autocompletion, type lookup, and syntax checking in Xcode.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Xcode automatically respawns it within seconds if indexing is active.",
            icon: "character.cursor.ibeam"
        ),
        "git": Profile(
            displayName: "Git Version Control",
            category: "Developer Tool · VCS",
            summary: "Tracks source code revisions, commits, diffs, branches, and remote synchronization.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. If stopped during a commit or rebase, you may need to clear an index lock.",
            icon: "arrow.triangle.branch"
        ),

        // Languages & Runtimes
        "node": Profile(
            displayName: "Node.js JavaScript Runtime",
            category: "Runtime Environment",
            summary: "Executes JavaScript code for local servers, development tools (Vite/Webpack), or scripts.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Stops the active local web server or script.",
            icon: "curlybraces"
        ),
        "bun": Profile(
            displayName: "Bun JavaScript Runtime",
            category: "Runtime Environment",
            summary: "Fast JavaScript and TypeScript runtime running local development servers and scripts.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Stops the running script or dev server.",
            icon: "curlybraces"
        ),
        "deno": Profile(
            displayName: "Deno TypeScript Runtime",
            category: "Runtime Environment",
            summary: "Secure JavaScript and TypeScript runtime running scripts or services.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Terminates the running program.",
            icon: "curlybraces"
        ),
        "python": Profile(
            displayName: "Python Runtime",
            category: "Scripting & Data Runtime",
            summary: "Executes Python scripts, automation tools, or machine learning pipelines.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Stops the active Python script.",
            icon: "curlybraces"
        ),
        "python3": Profile(
            displayName: "Python 3 Runtime",
            category: "Scripting & Data Runtime",
            summary: "Executes modern Python 3 scripts, background utilities, or data processing.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Stops the active Python script.",
            icon: "curlybraces"
        ),
        "ollama": Profile(
            displayName: "Ollama Local AI Server",
            category: "Artificial Intelligence",
            summary: "Serves local Large Language Models (LLMs) on Apple Silicon GPU and Neural Engine.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Instantly frees up multiple gigabytes of unified system RAM and VRAM.",
            icon: "sparkles"
        ),
        "llama-server": Profile(
            displayName: "llama.cpp AI Engine",
            category: "Artificial Intelligence",
            summary: "Runs local neural network inference for AI chatbots and embeddings.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Frees held model memory; can be restarted anytime an AI question is asked.",
            icon: "sparkles"
        ),
        "omlx-server": Profile(
            displayName: "oMLX Local AI Server",
            category: "Artificial Intelligence",
            summary: "Serves Apple Silicon MLX AI models in unified RAM and GPU memory.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Unload models in oMLX's menu bar or quit to free held RAM and GPU memory right away.",
            icon: "cpu.fill"
        ),
        "oMLX Server": Profile(
            displayName: "oMLX Local AI Server",
            category: "Artificial Intelligence",
            summary: "Serves Apple Silicon MLX AI models in unified RAM and GPU memory.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Unload models in oMLX's menu bar or quit to free held RAM and GPU memory right away.",
            icon: "cpu.fill"
        ),
        "muse_glimmer_batching_worker": Profile(
            displayName: "Muse Glimmer 1.5",
            category: "Artificial Intelligence",
            summary: "Meta’s local Muse Glimmer 1.5 (30B) model running on Apple Silicon Metal / ExecuTorch (port 8010).",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Unload in Housekeeper → Local Models (or stop here) to free unified RAM immediately.",
            icon: "sparkles"
        ),
        "muse-inference": Profile(
            displayName: "Muse Glimmer 1.5",
            category: "Artificial Intelligence",
            summary: "Meta’s muse-inference server hosting Muse Glimmer 1.5 on port 8010 (shared over LAN).",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Unload in Housekeeper → Local Models (or stop here) to free unified RAM immediately.",
            icon: "sparkles"
        ),
        "Muse Glimmer 1.5": Profile(
            displayName: "Muse Glimmer 1.5",
            category: "Artificial Intelligence",
            summary: "Meta’s local Muse Glimmer 1.5 (30B) model running on Apple Silicon Metal / ExecuTorch (port 8010).",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Unload in Housekeeper → Local Models (or stop here) to free unified RAM immediately.",
            icon: "sparkles"
        ),

        // macOS System & Windowing Services
        "WindowServer": Profile(
            displayName: "macOS Window Compositor",
            category: "macOS Core Graphics",
            summary: "The master engine that renders and composites all windows, screens, and visuals.",
            safetyLevel: .systemProtected,
            safetyAdvice: "System protected! Force quitting WindowServer will instantly terminate your session and log you out.",
            icon: "macwindow.on.rectangle"
        ),
        "kernel_task": Profile(
            displayName: "macOS Darwin Kernel",
            category: "Operating System Kernel",
            summary: "Core operating system kernel: manages memory virtualization, device drivers, and thermals.",
            safetyLevel: .systemProtected,
            safetyAdvice: "Cannot be terminated. It is the operating system itself.",
            icon: "cpu.fill"
        ),
        "launchd": Profile(
            displayName: "macOS Master Supervisor (PID 1)",
            category: "Operating System Core",
            summary: "The root initialization process that bootstraps the Mac and manages all daemons.",
            safetyLevel: .systemProtected,
            safetyAdvice: "Cannot be terminated. Stopping PID 1 crashes the operating system.",
            icon: "bolt.fill"
        ),
        "loginwindow": Profile(
            displayName: "macOS Login Window",
            category: "macOS System",
            summary: "Coordinates user authentication, desktop session startup, lock screens, and logout.",
            safetyLevel: .systemProtected,
            safetyAdvice: "Caution! Terminating loginwindow immediately logs out the current user session.",
            icon: "lock.desktopcomputer"
        ),
        "fseventsd": Profile(
            displayName: "File System Events Daemon",
            category: "macOS Core System",
            summary: "Broadcasts real-time file change events to Spotlight, Time Machine, and editors.",
            safetyLevel: .systemProtected,
            safetyAdvice: "Protected system daemon. Required for file tracking.",
            icon: "doc.badge.gearshape"
        ),
        "mds": Profile(
            displayName: "Spotlight Metadata Coordinator",
            category: "macOS Search & Indexing",
            summary: "Coordinates metadata indexing across internal drives and attached storage.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. macOS restarts it automatically. Search indexing temporarily pauses.",
            icon: "magnifyingglass"
        ),
        "mdworker": Profile(
            displayName: "Spotlight Content Indexer",
            category: "macOS Search & Indexing",
            summary: "Scans individual file contents and extracts search terms for Spotlight.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. macOS automatically restarts it if more files need indexing.",
            icon: "magnifyingglass"
        ),
        "mdworker_shared": Profile(
            displayName: "Spotlight Shared Indexer",
            category: "macOS Search & Indexing",
            summary: "Worker process extracting text and metadata from user documents and caches.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Will respawn automatically as needed.",
            icon: "magnifyingglass"
        ),
        "cloudd": Profile(
            displayName: "iCloud Sync Daemon",
            category: "Apple Cloud Services",
            summary: "Synchronizes files, photos, notes, and cloud databases across your Apple devices.",
            safetyLevel: .caution,
            safetyAdvice: "Caution. Quitting pauses active iCloud transfers. macOS will restart it automatically.",
            icon: "icloud.fill"
        ),
        "bird": Profile(
            displayName: "iCloud Documents Daemon",
            category: "Apple Cloud Services",
            summary: "Monitors iCloud Drive documents and coordinates desktop and document folder sync.",
            safetyLevel: .caution,
            safetyAdvice: "Caution. Quitting pauses active document syncing.",
            icon: "icloud.fill"
        ),
        "caffeinate": Profile(
            displayName: "macOS Sleep Inhibitor",
            category: "macOS Utility",
            summary: "Prevents your Mac or display from going to sleep while a long task runs.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Allows your Mac to resume normal energy-saving and display sleep.",
            icon: "cup.and.saucer.fill"
        ),
        "coreaudiod": Profile(
            displayName: "Core Audio Daemon",
            category: "macOS Audio Subsystem",
            summary: "Directs all audio input and output, microphone streams, and system sound effects.",
            safetyLevel: .caution,
            safetyAdvice: "Caution. Restarts the audio subsystem; will briefly silence playing music or calls.",
            icon: "speaker.wave.2.fill"
        ),
        "trustd": Profile(
            displayName: "Certificate Verification Daemon",
            category: "Security & Keychain",
            summary: "Checks SSL/TLS certificates and cryptographic code signatures for apps and websites.",
            safetyLevel: .systemProtected,
            safetyAdvice: "System protected security daemon. Managed by macOS.",
            icon: "shield.checkerboard"
        ),
        "syspolicyd": Profile(
            displayName: "Gatekeeper Security Policy",
            category: "Security & Privacy",
            summary: "Enforces macOS Gatekeeper checks, app notarization, and malware scans.",
            safetyLevel: .systemProtected,
            safetyAdvice: "System protected security service.",
            icon: "shield.checkerboard"
        ),
        "containermanagerd": Profile(
            displayName: "Sandbox Container Manager",
            category: "Security & Sandbox",
            summary: "Manages isolated sandboxed folders in ~/Library/Containers for Mac App Store apps.",
            safetyLevel: .systemProtected,
            safetyAdvice: "System protected service.",
            icon: "shippingbox.fill"
        ),
        "distnoted": Profile(
            displayName: "Distributed Notification Server",
            category: "macOS System IPC",
            summary: "Routes broadcast notifications between independent macOS applications.",
            safetyLevel: .systemProtected,
            safetyAdvice: "System protected IPC daemon.",
            icon: "bell.badge"
        ),
        "bluetoothd": Profile(
            displayName: "Bluetooth Subsystem",
            category: "macOS Wireless",
            summary: "Manages connections to Bluetooth keyboards, mice, trackpads, and AirPods.",
            safetyLevel: .caution,
            safetyAdvice: "Caution. Quitting will briefly disconnect wireless mice, keyboards, and audio.",
            icon: "antenna.radiowaves.left.and.right"
        ),

        // Web Browsers & Electron Subprocesses
        "Google Chrome Helper": Profile(
            displayName: "Google Chrome Tab Process",
            category: "Web Browser Subprocess",
            summary: "Isolated sandboxed process rendering a web page tab or extension in Google Chrome.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Only that single browser tab will crash with 'Aw, Snap!'. Chrome stays open.",
            icon: "globe"
        ),
        "Google Chrome Helper (Renderer)": Profile(
            displayName: "Chrome Web Renderer",
            category: "Web Browser Subprocess",
            summary: "Sandboxed engine rendering HTML, CSS, and JavaScript for a specific Chrome tab.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Only that specific webpage tab will display a crash notice.",
            icon: "globe"
        ),
        "Google Chrome Helper (GPU)": Profile(
            displayName: "Chrome GPU Compositor",
            category: "Web Browser Subprocess",
            summary: "Hardware GPU acceleration process powering WebGL and smooth scrolling in Chrome.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Chrome will restart GPU acceleration automatically.",
            icon: "display"
        ),
        "Safari Web Content": Profile(
            displayName: "Safari · Web Pages",
            category: "Open Browser Tabs",
            summary: "Renders web pages and open browser tabs in Apple Safari.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Closes or reloads background website tabs.",
            icon: "safari"
        ),
        "VoiceStudio Backend": Profile(
            displayName: "VoiceStudio Backend",
            category: "Speech Server",
            summary: "VoiceStudio's local FastAPI speech server handling local voice engines on port 3900.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to flush or quit when Idle. Saved voices and finished audio stay untouched.",
            icon: "waveform.circle.fill"
        ),
        "VoiceStudio · MOSS-MLX": Profile(
            displayName: "VoiceStudio · MOSS-MLX",
            category: "Speech Engine",
            summary: "VoiceStudio's local MOSS-MLX voice cloning sidecar running on Apple Silicon MLX.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to unload when Idle. Do not quit while an audiobook or speech render is Active.",
            icon: "waveform"
        ),
        "VoiceStudio · OmniVoice": Profile(
            displayName: "VoiceStudio · OmniVoice",
            category: "Speech Engine",
            summary: "VoiceStudio's local OmniVoice speech synthesis sidecar.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to unload when Idle. Do not quit while a speech render is Active.",
            icon: "waveform"
        ),
        "VoiceStudio · Whisper": Profile(
            displayName: "VoiceStudio · Whisper",
            category: "Speech-to-Text",
            summary: "VoiceStudio's local Whisper speech-to-text worker.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to unload when Idle; reloads automatically on the next transcription.",
            icon: "waveform"
        ),
        "cua-driver": Profile(
            displayName: "AI Desktop Assistant",
            category: "Desktop Automation",
            summary: "Manages native UI controls and automation actions for your AI assistant.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Stops active automated desktop tasks.",
            icon: "sparkles"
        ),
        "Finder": Profile(
            displayName: "Finder",
            category: "Desktop & Files",
            summary: "Manages desktop folders, open file windows, and connected drives.",
            safetyLevel: .caution,
            safetyAdvice: "Quitting restarts Finder to refresh desktop windows and drives.",
            icon: "macwindow"
        ),
        "Codex (Renderer)": Profile(
            displayName: "Codex",
            category: "Code Editor",
            summary: "The main editor window and project canvas in Codex.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Codex will reload the editor window.",
            icon: "curlybraces"
        ),
        "ChatGPT": Profile(
            displayName: "ChatGPT",
            category: "AI Chat",
            summary: "Desktop application for ChatGPT conversations and voice.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Closes the ChatGPT window.",
            icon: "bubble.left.and.bubble.right.fill"
        ),
        "Telegram": Profile(
            displayName: "Telegram",
            category: "Messaging",
            summary: "Telegram desktop messaging application.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Closes Telegram cleanly.",
            icon: "paperplane.fill"
        ),
        "Slack Helper": Profile(
            displayName: "Slack Workspace Renderer",
            category: "Desktop App Helper",
            summary: "Sandboxed Electron process rendering a Slack workspace, channel, or call view.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Slack will automatically reload the workspace view.",
            icon: "bubble.left.and.bubble.right.fill"
        ),
        "Slack Helper (Renderer)": Profile(
            displayName: "Slack Web Renderer",
            category: "Desktop App Helper",
            summary: "Sandboxed Electron process rendering Slack chat history or media.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Slack will reload the chat channel.",
            icon: "bubble.left.and.bubble.right.fill"
        ),
        "Discord Helper": Profile(
            displayName: "Discord Channel Helper",
            category: "Desktop App Helper",
            summary: "Sandboxed Electron process rendering Discord channels, streams, or voice audio.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Discord will reload the active view.",
            icon: "bubble.left.and.bubble.right.fill"
        ),
        "Code Helper": Profile(
            displayName: "VS Code Editor Helper",
            category: "Developer Tool · Editor",
            summary: "Isolated process running an editor window or terminal session in Visual Studio Code.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. Reloads that specific editor window.",
            icon: "chevron.left.forwardslash.chevron.right"
        ),
        "Code Helper (Renderer)": Profile(
            displayName: "VS Code Web Renderer",
            category: "Developer Tool · Editor",
            summary: "Renders the Monaco text editor canvas and extension views in Visual Studio Code.",
            safetyLevel: .safeToQuit,
            safetyAdvice: "Safe to quit. VS Code will prompt to reload the editor window.",
            icon: "chevron.left.forwardslash.chevron.right"
        )
    ]

    // MARK: - Cached lsappinfo Lookup for WebKit Owners (Strict Off-Main-Thread)

    private struct CachedWebKitEntry {
        let info: WebKitOwnerInfo?
        let fetchedAt: Date
    }

    private struct CachedIdentityEntry {
        let name: String
        let identity: ProcessIdentity
        let fetchedAt: Date
    }

    private static let webKitCacheLock = NSLock()
    private static var webKitOwnerCache: [pid_t: CachedWebKitEntry] = [:]
    private static var inFlightWebKitPIDs: Set<pid_t> = []
    private static let webKitCacheTTL: TimeInterval = 180

    private static let identityCacheLock = NSLock()
    private static var identityCache: [pid_t: CachedIdentityEntry] = [:]
    private static let identityCacheTTL: TimeInterval = 30

    public static func clearWebKitCache() {
        webKitCacheLock.lock()
        webKitOwnerCache.removeAll()
        inFlightWebKitPIDs.removeAll()
        webKitCacheLock.unlock()
    }

    public static func clearIdentityCache() {
        identityCacheLock.lock()
        identityCache.removeAll()
        identityCacheLock.unlock()
    }

    /// Resolves the true owning app of a `com.apple.WebKit.*` XPC process via
    /// `lsappinfo`, cached per PID. Never blocks the main UI thread: if called on
    /// the main thread on a cache miss, schedules a deduplicated background fetch
    /// and returns `nil` immediately.
    public static func webKitOwner(for pid: pid_t, processName: String) -> WebKitOwnerInfo? {
        guard pid > 0 else { return nil }
        let now = Date()
        webKitCacheLock.lock()
        if let entry = webKitOwnerCache[pid], now.timeIntervalSince(entry.fetchedAt) < webKitCacheTTL {
            webKitCacheLock.unlock()
            return entry.info
        }
        if Thread.isMainThread {
            let shouldFetch = !inFlightWebKitPIDs.contains(pid)
            if shouldFetch {
                inFlightWebKitPIDs.insert(pid)
            }
            webKitCacheLock.unlock()
            if shouldFetch {
                DispatchQueue.global(qos: .utility).async {
                    let output = runLSAppInfoName(for: pid)
                    let parsed = parseLSAppInfoWebKitOwner(lsappinfoOutput: output, processName: processName)
                    let fetchedNow = Date()
                    webKitCacheLock.lock()
                    if webKitOwnerCache.count > 256 {
                        webKitOwnerCache = webKitOwnerCache.filter { fetchedNow.timeIntervalSince($0.value.fetchedAt) < webKitCacheTTL }
                    }
                    webKitOwnerCache[pid] = CachedWebKitEntry(info: parsed, fetchedAt: fetchedNow)
                    inFlightWebKitPIDs.remove(pid)
                    webKitCacheLock.unlock()
                    // Invalidate cached identity for this PID so the next snapshot picks up the owner.
                    identityCacheLock.lock()
                    identityCache.removeValue(forKey: pid)
                    identityCacheLock.unlock()
                }
            }
            return nil
        }
        webKitCacheLock.unlock()

        let output = runLSAppInfoName(for: pid)
        let parsed = parseLSAppInfoWebKitOwner(lsappinfoOutput: output, processName: processName)

        webKitCacheLock.lock()
        if webKitOwnerCache.count > 256 {
            webKitOwnerCache = webKitOwnerCache.filter { now.timeIntervalSince($0.value.fetchedAt) < webKitCacheTTL }
        }
        webKitOwnerCache[pid] = CachedWebKitEntry(info: parsed, fetchedAt: now)
        webKitCacheLock.unlock()
        return parsed
    }

    private static func runLSAppInfoName(for pid: pid_t) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/lsappinfo")
        p.arguments = ["info", "-only", "name", "-app", "\(pid)"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        do {
            try p.run()
        } catch {
            return ""
        }
        if done.wait(timeout: .now() + .milliseconds(350)) == .timedOut {
            p.terminate()
            _ = done.wait(timeout: .now() + .milliseconds(100))
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8) ?? ""
    }

    /// Pure parser for `lsappinfo info -only name -app <pid>` output on WebKit processes.
    /// Examples:
    ///   `"Gemini Web Content" ASN:0x0-...` -> owner `"Gemini"`, display `"Gemini · Web View"`
    ///   `"Safari Web Content" ASN:0x0-...` -> owner `"Safari"`, display `"Safari · Web Pages"`
    ///   `"Google Drive Graphics and Media" ASN:...` -> owner `"Google Drive"`, display `"Google Drive · Web Graphics"`
    public static func parseLSAppInfoWebKitOwner(lsappinfoOutput: String, processName: String) -> WebKitOwnerInfo? {
        // Extract first quoted string: `"Gemini Web Content" ASN:...` or `LSDisplayName="Gemini Web Content"`
        let rawName: String? = {
            if let firstQuote = lsappinfoOutput.firstIndex(of: "\"") {
                let afterFirst = lsappinfoOutput.index(after: firstQuote)
                if let secondQuote = lsappinfoOutput[afterFirst...].firstIndex(of: "\"") {
                    let candidate = String(lsappinfoOutput[afterFirst..<secondQuote]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !candidate.isEmpty, !candidate.hasPrefix("com.apple.WebKit") {
                        return candidate
                    }
                }
            }
            return nil
        }()
        guard let rawName else { return nil }

        let lowerProc = processName.lowercased()
        let lowerRaw = rawName.lowercased()

        enum WebKitRole { case webContent, gpu, networking }
        let role: WebKitRole = {
            if lowerProc.contains(".gpu") || lowerRaw.contains("graphics and media") || lowerRaw.contains("graphics") {
                return .gpu
            }
            if lowerProc.contains(".networking") || lowerRaw.contains("networking") {
                return .networking
            }
            return .webContent
        }()

        var owner = rawName
        let suffixes = [
            " Web Content (Prewarmed)",
            " Web Content",
            " Graphics and Media",
            " Graphics",
            " Networking",
            " WebView",
        ]
        for suffix in suffixes {
            if owner.lowercased().hasSuffix(suffix.lowercased()) {
                owner = String(owner.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        guard !owner.isEmpty, !owner.lowercased().hasPrefix("com.apple.webkit") else { return nil }

        let isSafari = owner.caseInsensitiveCompare("Safari") == .orderedSame
        switch role {
        case .webContent:
            if isSafari {
                return WebKitOwnerInfo(
                    ownerApp: "Safari",
                    displayName: "Safari · Web Pages",
                    category: "Open Browser Tabs",
                    summary: "Renders web pages and open browser tabs in Apple Safari.",
                    icon: "safari"
                )
            }
            return WebKitOwnerInfo(
                ownerApp: owner,
                displayName: "\(owner) · Web View",
                category: "Embedded Web View",
                summary: "WebKit page renderer running inside \(owner) (not Safari).",
                icon: "globe"
            )
        case .gpu:
            if isSafari {
                return WebKitOwnerInfo(
                    ownerApp: "Safari",
                    displayName: "Safari · Video & Graphics",
                    category: "Web Browser",
                    summary: "Accelerates video playback and graphics rendering in Safari.",
                    icon: "safari"
                )
            }
            return WebKitOwnerInfo(
                ownerApp: owner,
                displayName: "\(owner) · Web Graphics",
                category: "Embedded Web View",
                summary: "WebKit graphics and media helper running inside \(owner).",
                icon: "display"
            )
        case .networking:
            if isSafari {
                return WebKitOwnerInfo(
                    ownerApp: "Safari",
                    displayName: "Safari · Network",
                    category: "Web Browser",
                    summary: "Handles web downloads and secure network connections for Safari.",
                    icon: "safari"
                )
            }
            return WebKitOwnerInfo(
                ownerApp: owner,
                displayName: "\(owner) · Web Network",
                category: "Embedded Web View",
                summary: "WebKit networking helper running inside \(owner).",
                icon: "network"
            )
        }
    }

    // MARK: - Readable Python, Node & Local AI Worker Classification

    /// Classifies Python, Node, Uvicorn, and local AI worker processes into readable
    /// names so heavy workers never display as opaque `python3.11` or `uvicorn`.
    public static func classifyWorker(
        name: String,
        execPath: String,
        args: [String],
        memoryBytes: UInt64 = 0,
        cpuShare: Double = 0
    ) -> WorkerClassification? {
        let lowerName = name.lowercased()
        let lowerExec = execPath.lowercased()
        let joinedArgs = args.prefix(16).joined(separator: " ")
        let lowerJoined = (execPath + " " + joinedArgs).lowercased()

        // 1. Named local AI engines & VoiceStudio speech workers (always detected regardless of RAM).
        if lowerName.hasPrefix("muse_glimmer") || lowerJoined.contains("muse-inference")
            || lowerJoined.contains("muse_inference") || lowerJoined.contains("muse_glimmer") {
            return WorkerClassification(
                displayName: "Muse Glimmer 1.5",
                category: "Local AI",
                summary: "Meta’s local Muse Glimmer 1.5 model running on Apple Silicon Metal / ExecuTorch (port 8010).",
                safetyAdvice: "Safe to unload when Idle via Clean Up RAM or Local Models.",
                icon: "sparkles",
                ownerApp: "Muse Inference",
                isAIWorker: true,
                workerKind: .museInference,
                expectedWeightsBytes: nil
            )
        }

        if lowerName.contains("omlx") || lowerJoined.contains("omlx-server")
            || lowerJoined.contains("omlx.app") || lowerJoined.contains("/omlx/") {
            return WorkerClassification(
                displayName: "oMLX Server",
                category: "Local AI",
                summary: "Serves Apple Silicon MLX AI models in unified RAM and GPU memory.",
                safetyAdvice: "Unload idle models in Clean Up RAM or Local Models to free unified RAM safely.",
                icon: "cpu.fill",
                ownerApp: "oMLX",
                isAIWorker: true,
                workerKind: .omlx,
                expectedWeightsBytes: nil
            )
        }

        if lowerJoined.contains("moss_clone_sidecar") || lowerJoined.contains("moss-mlx") || lowerJoined.contains("moss_mlx") {
            return WorkerClassification(
                displayName: "VoiceStudio · MOSS-MLX",
                category: "Speech Engine",
                summary: "VoiceStudio's local MOSS-MLX voice cloning sidecar running on Apple Silicon MLX.",
                safetyAdvice: "Safe to unload when Idle. Do not quit while an audiobook or speech render is Active.",
                icon: "waveform",
                ownerApp: "VoiceStudio",
                isAIWorker: true,
                workerKind: .voiceStudioSidecar,
                expectedWeightsBytes: 4_500_000_000
            )
        }

        if lowerJoined.contains("omnivoice") {
            return WorkerClassification(
                displayName: "VoiceStudio · OmniVoice",
                category: "Speech Engine",
                summary: "VoiceStudio's local OmniVoice voice cloning and speech synthesis sidecar.",
                safetyAdvice: "Safe to unload when Idle. Do not quit while a speech render is Active.",
                icon: "waveform",
                ownerApp: "VoiceStudio",
                isAIWorker: true,
                workerKind: .voiceStudioSidecar,
                expectedWeightsBytes: 3_500_000_000
            )
        }

        if lowerJoined.contains("fish_clone_sidecar") || (lowerJoined.contains("fish-clone") && lowerJoined.contains("sidecar")) {
            return WorkerClassification(
                displayName: "VoiceStudio · Fish Speech",
                category: "Speech Engine",
                summary: "VoiceStudio's local Fish Speech voice cloning sidecar.",
                safetyAdvice: "Safe to unload when Idle. Do not quit while a speech render is Active.",
                icon: "waveform",
                ownerApp: "VoiceStudio",
                isAIWorker: true,
                workerKind: .voiceStudioSidecar,
                expectedWeightsBytes: 4_500_000_000
            )
        }

        if lowerJoined.contains("mlx-whisper") || lowerJoined.contains("mlx_whisper")
            || lowerJoined.contains("faster-whisper") || lowerJoined.contains("whisper")
            || lowerJoined.contains("sherpa") {
            let isVoiceStudio = lowerJoined.contains("voicestudio")
            let isSherpa = lowerJoined.contains("sherpa")
            let display: String
            if isVoiceStudio {
                display = isSherpa ? "VoiceStudio · Speech-to-Text" : "VoiceStudio · Whisper"
            } else {
                display = isSherpa ? "Speech-to-Text · Sherpa" : "Speech-to-Text · Whisper"
            }
            return WorkerClassification(
                displayName: display,
                category: "Speech-to-Text",
                summary: "Local speech recognition worker transcribing audio on this Mac.",
                safetyAdvice: "Safe to unload when Idle; reloads automatically on the next transcription.",
                icon: "waveform",
                ownerApp: isVoiceStudio ? "VoiceStudio" : nil,
                isAIWorker: true,
                workerKind: isVoiceStudio ? .voiceStudioSidecar : .speechToText,
                expectedWeightsBytes: 3_000_000_000
            )
        }

        let isVoiceStudioBackend = (lowerJoined.contains("voicestudio") && (lowerJoined.contains("uvicorn") || lowerJoined.contains("main:app") || lowerJoined.contains("--port 3900") || lowerJoined.contains("backend/main.py")))
            || ((lowerName.contains("uvicorn") || lowerJoined.contains("uvicorn")) && lowerJoined.contains("main:app") && lowerJoined.contains("3900"))
        if isVoiceStudioBackend {
            let isSupervisor = lowerJoined.contains("--supervise")
            return WorkerClassification(
                displayName: isSupervisor ? "VoiceStudio Supervisor" : "VoiceStudio Backend",
                category: "Speech Server",
                summary: isSupervisor
                    ? "Supervises local VoiceStudio speech sidecar workers."
                    : "VoiceStudio's local FastAPI speech backend serving voice engines on port 3900.",
                safetyAdvice: "Safe to flush memory when Idle. Saved voices and finished audio stay untouched.",
                icon: "waveform.circle.fill",
                ownerApp: "VoiceStudio",
                isAIWorker: true,
                workerKind: .voiceStudioBackend,
                expectedWeightsBytes: 4_000_000_000
            )
        }

        if lowerName.contains("ollama") || lowerExec.hasSuffix("/ollama") {
            return WorkerClassification(
                displayName: "Ollama Local AI",
                category: "Local AI",
                summary: "Serves local Large Language Models on Apple Silicon GPU and Neural Engine.",
                safetyAdvice: "Unload idle models in Clean Up RAM or Local Models to free unified RAM.",
                icon: "sparkles",
                ownerApp: "Ollama",
                isAIWorker: true,
                workerKind: .ollama,
                expectedWeightsBytes: nil
            )
        }

        if lowerName.contains("llama-server") || lowerExec.hasSuffix("/llama-server") {
            return WorkerClassification(
                displayName: "llama.cpp AI Engine",
                category: "Local AI",
                summary: "Runs local neural network inference for chat and embeddings.",
                safetyAdvice: "Safe to unload when Idle; restarts automatically when needed.",
                icon: "sparkles",
                ownerApp: nil,
                isAIWorker: true,
                workerKind: .llamaServer,
                expectedWeightsBytes: nil
            )
        }

        let isPython = lowerName.hasPrefix("python") || lowerExec.contains("/python")
        let isNode = lowerName == "node" || lowerExec.hasSuffix("/node")
        let isUvicorn = lowerName.contains("uvicorn") || lowerJoined.contains("uvicorn")

        guard isPython || isNode || isUvicorn else { return nil }

        if lowerJoined.contains("hermes_cli") || lowerJoined.contains("hermes-agent") {
            return WorkerClassification(
                displayName: "Hermes Agent",
                category: "AI Assistant",
                summary: "Runs the local Hermes AI assistant runtime.",
                safetyAdvice: "Safe to quit when no agent tasks are running.",
                icon: "sparkles",
                ownerApp: "Hermes",
                isAIWorker: false,
                workerKind: nil,
                expectedWeightsBytes: nil
            )
        }

        if lowerJoined.contains("mlx_vlm") || lowerJoined.contains("mlx_lm") || lowerJoined.contains("mlx-lm") {
            return WorkerClassification(
                displayName: "MLX Local AI",
                category: "Artificial Intelligence",
                summary: "Local Apple Silicon MLX inference worker.",
                safetyAdvice: "Safe to unload when Idle to release unified RAM.",
                icon: "sparkles",
                ownerApp: nil,
                isAIWorker: true,
                workerKind: .mlxLocalAI,
                expectedWeightsBytes: nil
            )
        }

        // Generic readable fallback for heavy Python / Node / Uvicorn workers (>= 64 MB, or when resolving details).
        let isHeavyOrDetailed = (memoryBytes == 0 && cpuShare == 0) || memoryBytes >= 64 * 1_048_576 || cpuShare >= 0.05
        guard isHeavyOrDetailed else { return nil }

        let runtimeLabel: String = isNode ? "Node" : (isUvicorn && !isPython ? "Uvicorn" : "Python")
        let isMLXOrTorch = lowerJoined.contains("mlx") || lowerJoined.contains("torch") || lowerJoined.contains("transformers")

        if let target = extractScriptOrModuleLabel(args: args) {
            return WorkerClassification(
                displayName: "\(runtimeLabel) · \(target)",
                category: isMLXOrTorch ? "Local AI Worker" : (isNode ? "Node.js Worker" : "Python Worker"),
                summary: "Running \(target) in \(runtimeLabel).",
                safetyAdvice: "Safe to quit if you are not waiting on this script to finish.",
                icon: isMLXOrTorch ? "sparkles" : "curlybraces",
                ownerApp: nil,
                isAIWorker: isMLXOrTorch,
                workerKind: isMLXOrTorch ? .mlxLocalAI : nil,
                expectedWeightsBytes: nil
            )
        }

        return nil
    }

    /// Extracts the actual script filename (e.g. `render_audiobook.py`, `server.js`) or
    /// `-m <module>` target from command-line arguments so we never show bare `python3.11`.
    public static func extractScriptOrModuleLabel(args: [String]) -> String? {
        let searchArgs = args.count > 1 ? Array(args.dropFirst()) : args
        // 1. Look for `-m <module>` (e.g. `python -m uvicorn main:app` -> `uvicorn (main:app)`).
        for (idx, arg) in searchArgs.enumerated() {
            if arg == "-m", idx + 1 < searchArgs.count {
                let mod = searchArgs[idx + 1]
                if !mod.hasPrefix("-") && !mod.isEmpty {
                    if mod == "uvicorn", idx + 2 < searchArgs.count, !searchArgs[idx + 2].hasPrefix("-") {
                        return "uvicorn (\(searchArgs[idx + 2]))"
                    }
                    return mod
                }
            }
        }
        // 2. Look for script filenames (.py, .js, .mjs, .cjs, .ts).
        let scriptExts = [".py", ".js", ".mjs", ".cjs", ".ts"]
        for arg in searchArgs {
            guard !arg.hasPrefix("-") else { continue }
            let lower = arg.lowercased()
            if scriptExts.contains(where: { lower.hasSuffix($0) }) {
                let fileName = URL(fileURLWithPath: arg).lastPathComponent
                if !fileName.isEmpty {
                    return fileName
                }
            }
        }
        // 3. Look for uvicorn ASGI app target (`module:app`).
        for arg in searchArgs where !arg.hasPrefix("-") && arg.contains(":") && !arg.contains("://") {
            let trimmed = arg.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count >= 3 && trimmed.count <= 48 {
                return trimmed
            }
        }
        return nil
    }

    // MARK: - Inspection & Resolution

    public static func resolve(pid: pid_t, name: String) -> ProcessIdentity {
        let now = Date()
        if pid > 0 {
            identityCacheLock.lock()
            if let cached = identityCache[pid],
               cached.name == name,
               now.timeIntervalSince(cached.fetchedAt) < identityCacheTTL {
                identityCacheLock.unlock()
                return cached.identity
            }
            identityCacheLock.unlock()
        }

        let resolved = resolveUncached(pid: pid, name: name)
        if pid > 0 {
            identityCacheLock.lock()
            if identityCache.count > 512 {
                identityCache = identityCache.filter { now.timeIntervalSince($0.value.fetchedAt) < identityCacheTTL }
            }
            identityCache[pid] = CachedIdentityEntry(name: name, identity: resolved, fetchedAt: now)
            identityCacheLock.unlock()
        }
        return resolved
    }

    private static func resolveUncached(pid: pid_t, name: String) -> ProcessIdentity {
        let execPath = path(for: pid)
        let (parentApp, parentPid, parentName) = resolveParentHierarchy(pid: pid)
        let containingApp = extractBundleAppName(from: execPath)
        var effectiveApp = parentApp ?? containingApp

        let args = commandLineArgs(for: pid)
        let work = detectWorkload(name: name, args: args)

        // 1. Resolve true WebKit XPC owner via cached lsappinfo (never falsely blame Safari).
        if name.contains("WebKit") || name.contains("WebContent") {
            if let owner = webKitOwner(for: pid, processName: name) {
                return ProcessIdentity(
                    pid: pid,
                    name: name,
                    displayName: owner.displayName,
                    category: owner.category,
                    summary: owner.summary,
                    parentPid: parentPid,
                    parentName: parentName,
                    parentApp: owner.ownerApp,
                    workingOn: work,
                    executablePath: execPath.isEmpty ? nil : execPath,
                    safetyLevel: .safeToQuit,
                    safetyAdvice: "Safe to quit. \(owner.ownerApp) reloads its web view automatically if needed.",
                    icon: owner.icon,
                    workerKind: nil,
                    expectedWeightsBytes: nil
                )
            }
        }

        // 2. Classify heavy Python, Node, Uvicorn, VoiceStudio & local AI workers accurately.
        if let worker = classifyWorker(name: name, execPath: execPath, args: args) {
            effectiveApp = worker.ownerApp ?? effectiveApp
            return ProcessIdentity(
                pid: pid,
                name: name,
                displayName: worker.displayName,
                category: worker.category,
                summary: worker.summary,
                parentPid: parentPid,
                parentName: parentName,
                parentApp: effectiveApp,
                workingOn: work,
                executablePath: execPath.isEmpty ? nil : execPath,
                safetyLevel: .safeToQuit,
                safetyAdvice: worker.safetyAdvice,
                icon: worker.icon,
                workerKind: worker.workerKind,
                expectedWeightsBytes: worker.expectedWeightsBytes
            )
        }

        // 3. Exact match or base executable match in encyclopedia
        let baseExec = URL(fileURLWithPath: execPath).lastPathComponent
        let baseProfile = encyclopedia[name]
            ?? encyclopedia[name.lowercased()]
            ?? encyclopedia[baseExec]
            ?? fallbackProfile(name: name, execPath: execPath, effectiveApp: effectiveApp)

        // Upgrade generic Python / server labels to the real loaded model name when detectable.
        let modelLabel = detectModelName(name: name, baseExec: baseExec, args: args)
        let displayName = modelLabel ?? baseProfile.displayName
        let category = modelLabel != nil ? "Artificial Intelligence" : baseProfile.category
        let icon = modelLabel != nil ? "sparkles" : baseProfile.icon

        return ProcessIdentity(
            pid: pid,
            name: name,
            displayName: displayName,
            category: category,
            summary: baseProfile.summary,
            parentPid: parentPid,
            parentName: parentName,
            parentApp: effectiveApp,
            workingOn: work,
            executablePath: execPath.isEmpty ? nil : execPath,
            safetyLevel: baseProfile.safetyLevel,
            safetyAdvice: baseProfile.safetyAdvice,
            icon: icon,
            workerKind: nil,
            expectedWeightsBytes: nil
        )
    }

    /// Extracts a human-readable AI model name from launch arguments for python / local model servers.
    static func detectModelName(name: String, baseExec: String, args: [String]) -> String? {
        let lowerName = name.lowercased()
        let lowerExec = baseExec.lowercased()
        let isCandidate = lowerName.contains("python") || lowerExec.contains("python")
            || lowerName.contains("omlx") || lowerExec.contains("omlx")
            || lowerName.contains("mlx") || lowerExec.contains("mlx")
            || lowerName.contains("llama-server") || lowerExec.contains("llama-server")
            || lowerName.contains("ollama") || lowerExec.contains("ollama")
            || lowerName.contains("vllm") || lowerExec.contains("vllm")
            || lowerName.contains("muse") || lowerExec.contains("muse")
        guard isCandidate else { return nil }

        // 1. Explicit --model / -m / --model-path / --model_path / --ckpt flags.
        let modelFlags = ["--model", "-m", "--model-path", "--model_path", "--model-dir", "--model_dir", "--ckpt", "--weights"]
        for (idx, arg) in args.enumerated() {
            if modelFlags.contains(arg), idx + 1 < args.count {
                let candidate = args[idx + 1]
                if !candidate.hasPrefix("-"), let cleaned = prettifyModelIdentifier(candidate) {
                    return cleaned
                }
            }
            for flag in modelFlags where arg.hasPrefix(flag + "=") {
                let value = String(arg.dropFirst(flag.count + 1))
                if let cleaned = prettifyModelIdentifier(value) {
                    return cleaned
                }
            }
        }

        // 2. Direct model artifact file paths in arguments (.gguf, .pte, .safetensors, .mlx).
        for arg in args {
            let lower = arg.lowercased()
            if lower.hasSuffix(".gguf") || lower.hasSuffix(".pte") || lower.hasSuffix(".safetensors") || lower.hasSuffix(".bin") {
                if let cleaned = prettifyModelIdentifier(arg) {
                    return cleaned
                }
            }
        }

        // 3. Recognize common runtime module markers when launched via `python -m <runtime>`.
        let joined = args.joined(separator: " ").lowercased()
        if joined.contains("omlx") { return "oMLX Local AI Server" }
        if joined.contains("mlx_lm") { return "MLX Local Model" }
        if joined.contains("vllm") { return "vLLM Local Model" }
        if joined.contains("muse_glimmer") || joined.contains("muse-inference") { return "Muse Glimmer 1.5" }
        if joined.contains("comfyui") { return "ComfyUI" }
        if joined.contains("whisper") { return "Whisper Speech Model" }
        if joined.contains("kokoro") { return "Kokoro Voice Model" }
        return nil
    }

    private static func prettifyModelIdentifier(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
        guard !value.isEmpty, value.count >= 2 else { return nil }
        // Ignore short python module invocations like `-m mlx_lm.server` or `-m http.server`.
        if value.hasSuffix(".server") || value.hasSuffix(".cli") || value == "venv" || value == "pip" {
            return nil
        }
        // Take the last path component (or repo name after `/`) for clean display.
        if value.contains("/") {
            let parts = value.split(separator: "/").map(String.init).filter { !$0.isEmpty }
            if let last = parts.last {
                value = last
            }
        }
        for suffix in [".gguf", ".pte", ".safetensors", ".bin"] {
            if value.lowercased().hasSuffix(suffix) {
                value = String(value.dropLast(suffix.count))
            }
        }
        // Trim noisy trailing quantization tags for readability if long.
        value = value.replacingOccurrences(of: "_", with: " ")
        return value.isEmpty ? nil : value
    }

    // MARK: - Parent Hierarchy Resolution

    private static func resolveParentHierarchy(pid: pid_t) -> (parentApp: String?, parentPid: pid_t?, parentName: String?) {
        var currentPid = pid
        var directParentPid: pid_t?
        var directParentName: String?

        for depth in 0..<4 {
            var bsdInfo = proc_bsdinfo()
            let size = proc_pidinfo(currentPid, PROC_PIDTBSDINFO, 0, &bsdInfo, Int32(MemoryLayout<proc_bsdinfo>.stride))
            guard size == MemoryLayout<proc_bsdinfo>.stride else { break }

            let ppid = pid_t(bsdInfo.pbi_ppid)
            guard ppid > 1, ppid != currentPid else { break }

            let ppath = path(for: ppid)
            let pname = URL(fileURLWithPath: ppath).lastPathComponent

            if depth == 0 {
                directParentPid = ppid
                directParentName = pname.isEmpty ? nil : pname
            }

            // Check if NSRunningApplication knows this parent
            if let runningApp = NSRunningApplication(processIdentifier: ppid),
               let appName = runningApp.localizedName, !appName.isEmpty {
                return (appName, ppid, directParentName)
            }

            // Check if parent's executable path is inside a .app bundle
            if let bundleName = extractBundleAppName(from: ppath) {
                return (bundleName, ppid, directParentName)
            }

            // Check known interactive shells or IDE parent executables
            if ["zsh", "bash", "sh", "fish"].contains(pname) {
                // Keep walking up from shell to find Terminal, Ghostty, iTerm, Xcode, etc.
                currentPid = ppid
                continue
            }

            if !ppath.isEmpty && depth > 0 {
                // If we found a meaningful parent executable
                return (pname, ppid, directParentName)
            }

            currentPid = ppid
        }

        return (nil, directParentPid, directParentName)
    }

    // MARK: - Workload Detection

    private static func detectWorkload(name: String, args: [String]) -> String? {
        guard !args.isEmpty else { return nil }
        let lower = name.lowercased()

        if lower.contains("swift-frontend") || lower == "swift" {
            if let idx = args.firstIndex(of: "-module-name"), idx + 1 < args.count {
                let mod = args[idx + 1]
                if !mod.hasPrefix("-") {
                    return "Compiling module '\(mod)'"
                }
            }
            if let swiftFile = args.first(where: { $0.hasSuffix(".swift") }) {
                let fileName = URL(fileURLWithPath: swiftFile).lastPathComponent
                return "Compiling \(fileName)"
            }
            return "Compiling Swift code"
        }

        if lower.contains("clang") || lower == "cc" || lower == "c++" {
            if let srcFile = args.first(where: {
                $0.hasSuffix(".c") || $0.hasSuffix(".cpp") || $0.hasSuffix(".m") || $0.hasSuffix(".mm")
            }) {
                let fileName = URL(fileURLWithPath: srcFile).lastPathComponent
                return "Compiling \(fileName)"
            }
            return "Compiling C/C++ source"
        }

        if lower == "xcodebuild" {
            if let idx = args.firstIndex(of: "-scheme"), idx + 1 < args.count {
                return "Building scheme '\(args[idx + 1])'"
            }
            if let proj = args.first(where: { $0.hasSuffix(".xcodeproj") || $0.hasSuffix(".xcworkspace") }) {
                return "Building \(URL(fileURLWithPath: proj).lastPathComponent)"
            }
            return "Running Xcode build"
        }

        if lower.contains("python") {
            if let script = args.first(where: { $0.hasSuffix(".py") }) {
                return "Running script '\(URL(fileURLWithPath: script).lastPathComponent)'"
            }
            return "Executing Python script"
        }

        if lower == "node" || lower == "bun" || lower == "deno" {
            if let script = args.first(where: { $0.hasSuffix(".js") || $0.hasSuffix(".ts") || $0.hasSuffix(".mjs") }) {
                return "Running '\(URL(fileURLWithPath: script).lastPathComponent)'"
            }
            return "Running JavaScript server or script"
        }

        if lower == "git" {
            let subcommands = ["status", "commit", "push", "pull", "fetch", "checkout", "diff", "merge", "rebase", "clone"]
            if let sub = args.first(where: { subcommands.contains($0) }) {
                return "git \(sub)"
            }
            return "Git repository operation"
        }

        if lower == "caffeinate" {
            return "Holding display or system awake"
        }

        return nil
    }

    // MARK: - Dynamic Fallback Profile

    private static func fallbackProfile(name: String, execPath: String, effectiveApp: String?) -> Profile {
        if name.contains("WebKit") || name.contains("WebContent") {
            let lower = name.lowercased()
            let roleLabel = lower.contains(".gpu") ? "WebKit · Web Graphics"
                : (lower.contains(".networking") ? "WebKit · Web Network" : "WebKit · Web View")
            let ownerPrefix = (effectiveApp != nil && effectiveApp != "WebKit") ? "\(effectiveApp!) · Web View" : roleLabel
            return Profile(
                displayName: ownerPrefix,
                category: "Embedded Web View",
                summary: "macOS WebKit helper rendering embedded web content for an app on this Mac.",
                safetyLevel: .safeToQuit,
                safetyAdvice: "Safe to quit. The owning app reloads its web view if needed.",
                icon: "globe"
            )
        }

        if name.contains("Safari") {
            return Profile(
                displayName: "Safari · Web Pages",
                category: "Open Browser Tabs",
                summary: "Renders web pages and open browser tabs in Safari.",
                safetyLevel: .safeToQuit,
                safetyAdvice: "Safe to quit. Closes or reloads background website tabs.",
                icon: "safari"
            )
        }

        if let app = effectiveApp {
            return Profile(
                displayName: "\(app)",
                category: "App Background Task",
                summary: "Background task helping \(app) run smoothly.",
                safetyLevel: .safeToQuit,
                safetyAdvice: "Safe to quit. \(app) will reload or restart the task as needed.",
                icon: "app.fill"
            )
        }

        if execPath.hasPrefix("/System/Library") || execPath.hasPrefix("/usr/libexec") {
            return Profile(
                displayName: name,
                category: "macOS System Service",
                summary: "Built-in macOS operating system service or daemon.",
                safetyLevel: .systemProtected,
                safetyAdvice: "System service. Terminating may impact macOS system stability.",
                icon: "gearshape.2.fill"
            )
        }

        if execPath.contains("homebrew") || execPath.hasPrefix("/opt/homebrew") || execPath.hasPrefix("/usr/local") {
            return Profile(
                displayName: name,
                category: "Homebrew CLI Tool",
                summary: "Command-line tool or package installed via Homebrew.",
                safetyLevel: .safeToQuit,
                safetyAdvice: "Safe to quit. Stops the command-line task cleanly.",
                icon: "terminal.fill"
            )
        }

        return Profile(
            displayName: name,
            category: "Background Process",
            summary: "Active running process on macOS.",
            safetyLevel: .caution,
            safetyAdvice: "Quit asks the process to exit cleanly. Force Quit immediately reclaims its held memory.",
            icon: "gearshape.fill"
        )
    }

    // MARK: - Darwin System API Wrappers

    public static func path(for pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, 4096)
        guard length > 0 else { return "" }
        return String(cString: buffer)
    }

    public static func extractBundleAppName(from path: String) -> String? {
        guard let range = path.range(of: ".app") else { return nil }
        let prefix = path[..<range.lowerBound]
        guard let base = prefix.split(separator: "/").last else { return nil }
        return String(base)
    }

    public static func commandLineArgs(for pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size: size_t = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else {
            return []
        }

        var buffer = [CChar](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else {
            return []
        }

        let argc = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        var offset = MemoryLayout<Int32>.size

        // Skip executable path
        while offset < size && buffer[offset] != 0 { offset += 1 }
        // Skip trailing null bytes after executable path
        while offset < size && buffer[offset] == 0 { offset += 1 }

        var args: [String] = []
        while offset < size && args.count < argc {
            let start = offset
            while offset < size && buffer[offset] != 0 { offset += 1 }
            if offset > start {
                let data = buffer[start..<offset].map { UInt8(bitPattern: $0) }
                if let str = String(bytes: data, encoding: .utf8) {
                    args.append(str)
                }
            }
            offset += 1
        }
        return args
    }
}
