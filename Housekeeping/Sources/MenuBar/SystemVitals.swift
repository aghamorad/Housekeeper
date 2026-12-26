// Housekeeping — the house, measured
//
// The panel behind the octopus shows the machine as it is now, so every number
// here comes from a live reading rather than a stored file. Three of them are
// differences between two readings — processor time, network bytes, and the CPU
// time each process has spent — because a counter that only ever climbs says
// nothing on its own. Those deltas are why the readings are kept and subtracted
// rather than reported raw.
//
// Nothing here runs until the panel is opened. A menu bar app that measures once
// a second forever, with nobody looking, is the kind of thing this app exists to
// point at.

import Foundation
import AppKit
import Darwin
import IOKit
import IOKit.ps
import UserNotifications

struct ProcessLoad: Identifiable, Equatable {
    let id: pid_t
    let name: String
    /// Fraction of one core, so a busy process can read above 100%.
    let cpu: Double
    /// Physical memory the process is holding, the same figure Activity Monitor
    /// calls its memory. Read from the same rusage as the CPU time.
    let memory: UInt64
    /// Total CPU lifetime in seconds
    var totalCPUTime: TimeInterval = 0
    /// Whether this process is stuck in an infinite loop or runaway condition
    var isZombieCandidate: Bool = false
    /// Number of grouped helper/renderer processes represented by this row.
    var memberCount: Int = 1
    /// All PIDs belonging to this grouped app row (empty or single-item when ungrouped).
    var memberPIDs: [pid_t] = []
    /// Live activity state for local AI / speech workers (`Active`, `Idle · model in RAM`, `Waiting · unloaded`).
    var workerState: AIWorkerActivityState? = nil
    /// Recognized local AI worker kind when applicable.
    var workerKind: AIWorkerKind? = nil
    /// Non-nil when real `phys_footprint` reveals steep GPU/MLX memory bloat.
    var bloatAlert: GPUMemoryBloatAlert? = nil
}

struct ExternalVolume: Identifiable, Equatable {
    let id: String
    let name: String
    let path: String
    let freeBytes: UInt64
    let totalBytes: UInt64

    var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        let used = totalBytes > freeBytes ? totalBytes - freeBytes : 0
        return min(1, max(0, Double(used) / Double(totalBytes)))
    }
}

struct SleepBlocker: Equatable {
    let pid: pid_t
    let processName: String
    let reason: String
}

struct BatteryState: Equatable {
    let percent: Int
    let charging: Bool
    let onAC: Bool
    let minutesLeft: Int?
}

/// Read-only, conservative menu-bar warnings. macOS thermal pressure is not a
/// temperature in Celsius; CPU usage alone is not evidence of overheating.
enum SystemHealthAlert: Equatable {
    case sustainedCPU
    case seriousThermal
    case criticalThermal
    case gpuMemoryBloat(processName: String, memoryGB: Double)

    var title: String {
        switch self {
        case .sustainedCPU: return "Sustained high CPU load"
        case .seriousThermal: return "Mac under serious thermal pressure"
        case .criticalThermal: return "Mac under critical thermal pressure"
        case .gpuMemoryBloat(let name, let gb):
            return String(format: "AI memory bloat: %@ (%.1f GB)", name, gb)
        }
    }

    var explanation: String {
        switch self {
        case .sustainedCPU:
            return "CPU usage has remained above 90% for several readings. Check the busiest processes."
        case .seriousThermal:
            return "macOS reports serious thermal pressure. Check ventilation and running work."
        case .criticalThermal:
            return "macOS reports critical thermal pressure. Reduce heavy work and check cooling."
        case .gpuMemoryBloat(let name, let gb):
            return String(
                format: "%@ is holding %.1f GB of physical + GPU memory. Open Housekeeper to inspect or copy diagnostic.",
                name, gb
            )
        }
    }

    var isCritical: Bool {
        switch self {
        case .criticalThermal: return true
        case .gpuMemoryBloat(_, let gb): return gb >= 20.0
        default: return false
        }
    }
}

struct VitalsSnapshot: Equatable {
    var cpu: Double = 0
    var coreCount: Int = ProcessInfo.processInfo.processorCount
    var cpuHistory: [Double] = []

    var memoryUsed: UInt64 = 0
    var memoryTotal: UInt64 = 0
    var memoryBreakdown: MemoryBreakdown = MemoryBreakdown()
    /// Sum of `ri_phys_footprint` across every readable user process (not capped to top 35).
    var measuredAppsMemoryTotal: UInt64 = 0
    var memoryHistory: [Double] = []

    /// Portion of `memoryUsed` not attributed to readable user processes (macOS kernel,
    /// WindowServer/root daemons, and shared/unattributed GPU or compressed pages).
    var otherSystemMemory: UInt64 {
        memoryUsed > measuredAppsMemoryTotal ? memoryUsed - measuredAppsMemoryTotal : 0
    }

    var diskUsed: UInt64 = 0
    var diskTotal: UInt64 = 0
    var diskFree: UInt64 = 0
    var externalVolumes: [ExternalVolume] = []

    var downPerSecond: Double = 0
    var upPerSecond: Double = 0
    var networkHistory: [Double] = []

    var gpu: Double?
    var battery: BatteryState?
    var fanRPM: Double?
    var cpuTemperature: Double?
    var thermalState: ProcessInfo.ThermalState = .nominal
    var uptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    /// The busiest hands. Kept to four because the panel names the first three.
    var processes: [ProcessLoad] = []
    /// The biggest holders of memory, which are rarely the busiest hands — a
    /// browser idles at no processor time while holding gigabytes.
    var memoryHogs: [ProcessLoad] = []
    /// Detected task actively preventing sleep (e.g. caffeinate).
    var sleepInhibitor: ProcessLoad?
    /// Active user-app power assertion preventing Mac sleep (from pmset assertions).
    var sleepBlocker: SleepBlocker?
    /// Runaway zombie tasks trapped in infinite loops or consuming high CPU over time.
    var zombieCandidates: [ProcessLoad] = []
    /// Active GPU / MLX memory bloat alerts (real `phys_footprint`, never `ps` RSS).
    var gpuBloatAlerts: [GPUMemoryBloatAlert] = []

    var memoryFraction: Double {
        memoryTotal > 0 ? Double(memoryUsed) / Double(memoryTotal) : 0
    }

    var diskFraction: Double {
        diskTotal > 0 ? Double(diskUsed) / Double(diskTotal) : 0
    }

    /// One number for the ring beside her name. It is a summary, not a verdict
    /// about the machine's health: disk above 80% is the only part that gets
    /// sharply worse, because that is the one thing the reader has to act on.
    var healthScore: Int {
        let processor = cpu * 30
        let memory = memoryFraction * 35
        let disk = max(0, diskFraction - 0.8) * 120
        return max(0, min(100, Int((100 - processor - memory - disk).rounded())))
    }

    var isMeasuring: Bool { memoryTotal == 0 }
}

@MainActor
final class SystemVitals: NSObject, ObservableObject {
    static let shared = SystemVitals()

    @Published private(set) var snapshot = VitalsSnapshot()
    @Published var ramPurgeMessage: String?
    @Published var ejectMessage: String?
    @Published private(set) var healthAlert: SystemHealthAlert?

    let machineName: String
    let osVersion: String

    private var timer: Timer?
    private var healthTimer: Timer?
    private var highCPUSamples = 0
    private var recoverySamples = 0
    /// Panel sampling and the background health watch must not consume each
    /// other's CPU baseline: a 15 s health read would turn the panel's headline
    /// into a 15 s average, and a 1 s panel read would let the sustained-load
    /// detector latch on unrelated momentary spikes.
    private var previousCPUPanel: (busy: Double, total: Double)?
    private var previousCPUHealth: (busy: Double, total: Double)?
    private var previousInterfaces: [String: (rx: UInt32, tx: UInt32)] = [:]
    private var previousProcessTimes: [pid_t: (cpu: UInt64, memory: UInt64)] = [:]
    private var lastProcessSample = Date()
    private var lastSleepBlockerSample = Date.distantPast
    private var cachedSleepBlocker: SleepBlocker?
    private var sleepBlockerCheckInFlight = false
    private var quickProcessSample = false
    private var bloatTracker = AIMemoryBloatTracker()
    private var backgroundBloatTracker = AIMemoryBloatTracker()
    private var bloatNotificationGate = GPUBloatNotificationGate()
    private var backgroundBloatTick = 0
    private var activeBackgroundBloatAlert: GPUMemoryBloatAlert? = nil
    private var voiceStudioBusyCheckAt = Date.distantPast
    private var voiceStudioHasActiveBatchJob = false
    private var voiceStudioBusyCheckInFlight = false

    @Published var ramCleanupItems: [RAMCleanupItem] = []
    @Published var isScanningRAMCleanup = false
    @Published var isCleaningRAM = false
    @Published var ramCleanupSummary: String?

    private var cpuHistory: [Double] = []
    private var memoryHistory: [Double] = []
    private var networkHistory: [Double] = []
    private static let historyLimit = 48

    private override init() {
        machineName = Self.readMachineName()
        osVersion = Self.readOSVersion()
        super.init()
    }

    // MARK: - Running

    /// A very small background health check, deliberately separate from the
    /// per-second panel sampler. No process enumeration, GPU polling, disk scan,
    /// network inspection or temperature driver is run while the panel is closed.
    /// The timer has generous tolerance so it can coalesce with other work.
    func startHealthWatch() {
        guard healthTimer == nil else { return }
        refreshHealthWatch()
        let watch = Timer(timeInterval: 15, target: self,
                          selector: #selector(healthTick), userInfo: nil, repeats: true)
        watch.tolerance = 3
        RunLoop.main.add(watch, forMode: .common)
        healthTimer = watch
    }

    func refreshHealthWatch() {
        healthSample(manual: true)
    }

    @objc private func healthTick() {
        healthSample(manual: false)
    }

    private func healthSample(manual: Bool) {
        let cpu = readCPU(baseline: &previousCPUHealth)
        if cpu >= 0.90 {
            highCPUSamples += 1
        } else if cpu < 0.80 {
            highCPUSamples = 0
        }

        // Targeted background AI/MLX bloat watch (once per minute, pure C syscalls,
        // zero subprocesses, and only classifies workers holding >= 3 GiB).
        backgroundBloatTick += 1
        if manual || backgroundBloatTick == 1 || backgroundBloatTick % 4 == 0 {
            scanBackgroundAIBloat()
        }

        let proposed: SystemHealthAlert?
        switch ProcessInfo.processInfo.thermalState {
        case .critical: proposed = .criticalThermal
        case .serious: proposed = .seriousThermal
        case .nominal, .fair:
            if let bloat = activeBackgroundBloatAlert {
                proposed = .gpuMemoryBloat(
                    processName: bloat.processName,
                    memoryGB: Double(bloat.currentBytes) / 1_073_741_824.0
                )
            } else {
                proposed = highCPUSamples >= 3 ? .sustainedCPU : nil
            }
        @unknown default:
            if let bloat = activeBackgroundBloatAlert {
                proposed = .gpuMemoryBloat(
                    processName: bloat.processName,
                    memoryGB: Double(bloat.currentBytes) / 1_073_741_824.0
                )
            } else {
                proposed = highCPUSamples >= 3 ? .sustainedCPU : nil
            }
        }
        if let proposed {
            recoverySamples = 0
            healthAlert = proposed
        } else if healthAlert != nil {
            // The passive watch needs two clean samples so one quiet moment does
            // not erase a real warning. An explicit refresh reports the reading
            // it just took, so it can clear the warning in one step.
            recoverySamples += 1
            if manual || recoverySamples >= 2 {
                healthAlert = nil
                recoverySamples = 0
            }
        }
    }

    /// Ultra-lightweight background check (runs once per minute inside `healthSample`).
    /// Filters to known AI/Python process names in C before reading `proc_pid_rusage`,
    /// preserving Housekeeper's 0.0% idle CPU invariant while actively alerting on GPU bloat.
    private func scanBackgroundAIBloat() {
        let now = Date()
        let byteCount = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard byteCount > 0 else { return }

        var pids = [pid_t](repeating: 0, count: Int(byteCount) / MemoryLayout<pid_t>.size + 32)
        let filled = pids.withUnsafeMutableBytes { buffer in
            proc_listpids(UInt32(PROC_ALL_PIDS), 0, buffer.baseAddress, Int32(buffer.count))
        }
        guard filled > 0 else { return }

        let count = Int(filled) / MemoryLayout<pid_t>.size
        var candidatePIDs: Set<pid_t> = []
        var heavyCandidates: [(pid: pid_t, name: String, footprint: UInt64)] = []
        let selfPID = getpid()

        for index in 0..<count {
            let pid = pids[index]
            guard pid > 0, pid != selfPID else { continue }

            var nameBuffer = [CChar](repeating: 0, count: 64)
            let named = proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
            guard named > 0 else { continue }
            let rawName = String(cString: nameBuffer)
            let lower = rawName.lowercased()
            let isPossibleAI = lower.hasPrefix("python")
                || lower.contains("uvicorn")
                || lower.contains("omlx")
                || lower.contains("ollama")
                || lower.contains("llama-server")
            guard isPossibleAI else { continue }
            candidatePIDs.insert(pid)

            var usage = rusage_info_v4()
            let read = withUnsafeMutablePointer(to: &usage) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, rebound)
                }
            }
            guard read == 0, usage.ri_phys_footprint >= AIMemoryBloatTracker.bloatFloorBytes else { continue }
            heavyCandidates.append((pid: pid, name: rawName, footprint: usage.ri_phys_footprint))
        }

        backgroundBloatTracker.prune(keeping: candidatePIDs)
        bloatNotificationGate.prune(keeping: candidatePIDs)

        guard !heavyCandidates.isEmpty else {
            activeBackgroundBloatAlert = nil
            if timer == nil && !snapshot.gpuBloatAlerts.isEmpty {
                snapshot.gpuBloatAlerts = []
            }
            return
        }

        let swapUsed = MemoryBreakdown.readLive().swapUsedBytes
        let swapRising = backgroundBloatTracker.recordSwap(bytes: swapUsed, at: now)
        var detected: [GPUMemoryBloatAlert] = []

        for candidate in heavyCandidates {
            let execPath = ProcessKnowledge.path(for: candidate.pid)
            let args = ProcessKnowledge.commandLineArgs(for: candidate.pid)
            guard let worker = ProcessKnowledge.classifyWorker(
                name: candidate.name,
                execPath: execPath,
                args: args,
                memoryBytes: candidate.footprint,
                cpuShare: 0
            ) else { continue }

            let scriptHint = ProcessKnowledge.extractScriptOrModuleLabel(args: args)
            if let alert = backgroundBloatTracker.evaluate(
                pid: candidate.pid,
                processName: worker.displayName,
                scriptHint: scriptHint,
                workerKind: worker.workerKind,
                physFootprintBytes: candidate.footprint,
                expectedWeightsBytes: worker.expectedWeightsBytes,
                swapUsedBytes: swapUsed,
                swapRising: swapRising,
                at: now
            ) {
                detected.append(alert)
            }
        }

        activeBackgroundBloatAlert = detected.max(by: { $0.currentBytes < $1.currentBytes })
        if timer == nil {
            snapshot.gpuBloatAlerts = detected
        }

        if let topAlert = activeBackgroundBloatAlert,
           bloatNotificationGate.shouldNotify(alert: topAlert, panelIsOpen: timer != nil, at: now) {
            let copy = GPUBloatNotificationGate.notificationCopy(for: topAlert)
            Task {
                await Self.postGPUBloatNotification(id: topAlert.id, title: copy.title, body: copy.body)
            }
        }
    }

    private static func postGPUBloatNotification(id: String, title: String, body: String) async {
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        guard granted else { return }

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "housekeeping.gpu-bloat.\(id)",
            content: content,
            trigger: nil
        )
        try? await center.add(request)
    }

    func start() {
        guard timer == nil else { return }
        sample()

        // A process's CPU share is the difference between two readings, so the
        // first one is only a baseline. Without taking it here, that baseline
        // would be the first *scheduled* sample, and the panel would say
        // "watching…" for the first seconds it was open. Take it now, then let
        // the first tick a second later complete the pair.
        previousProcessTimes = readProcessUsage()
        lastProcessSample = Date()
        quickProcessSample = true

        let timer = Timer(
            timeInterval: 1,
            target: self,
            selector: #selector(tick),
            userInfo: nil,
            repeats: true
        )
        timer.tolerance = 0.15
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        bloatTracker.reset()
    }

    /// Re-reads now rather than up to 2.5 seconds from now. Used after the panel
    /// has stopped a process, so the list it is looking at does not keep naming it.
    /// The last process sample is backdated past the sampling threshold, which
    /// gives the CPU shares a real interval to divide by instead of a few
    /// milliseconds of noise.
    func refresh() {
        lastProcessSample = Date().addingTimeInterval(-0.6)
        sample()
    }

    /// Sends a stop signal to one process. Returns what went wrong, or nil.
    ///
    /// The normal signal is a request the process is free to answer on its own
    /// terms — save, close, exit. The force signal takes the memory away where it
    /// stands. Either way, the answer is Housekeeping's: a process it cannot signal
    /// is reported rather than retried harder.
    @discardableResult
    func stop(_ process: ProcessLoad, force: Bool) -> String? {
        let targets = process.memberPIDs.isEmpty ? [process.id] : process.memberPIDs
        let safeTargets = targets.filter { $0 > 1 && $0 != getpid() }
        guard !safeTargets.isEmpty else {
            return "Housekeeping will not stop that process."
        }
        var denied = false
        var lastError: String?
        var anyStopped = false
        for pid in safeTargets {
            if kill(pid, force ? SIGKILL : SIGTERM) == 0 {
                anyStopped = true
            } else {
                switch errno {
                case ESRCH:
                    anyStopped = true
                case EPERM:
                    denied = true
                default:
                    lastError = String(cString: strerror(errno))
                }
            }
        }
        refresh()
        if !anyStopped {
            if denied {
                return "macOS would not let Housekeeping stop \(process.name). It belongs to the system or to another user."
            }
            return lastError
        }
        return nil
    }

    /// Safely unmounts and ejects a mounted external volume. If macOS refuses because
    /// an app holds open files on the drive, identifies the blocking app in plain English.
    func ejectVolume(_ volume: ExternalVolume) {
        let url = URL(fileURLWithPath: volume.path)
        ejectMessage = "Ejecting \(volume.name)…"
        Task.detached(priority: .userInitiated) {
            do {
                try NSWorkspace.shared.unmountAndEjectDevice(at: url)
                await MainActor.run {
                    self.ejectMessage = "Ejected \(volume.name) safely."
                    self.refresh()
                }
            } catch {
                let blocker = Self.findVolumeBlocker(atPath: volume.path)
                await MainActor.run {
                    if let blocker {
                        self.ejectMessage = "\(blocker) is using \(volume.name) — close or unload it first."
                    } else {
                        self.ejectMessage = "Could not eject \(volume.name): \(error.localizedDescription)"
                    }
                    self.refresh()
                }
            }
            try? await Task.sleep(for: .seconds(4))
            await MainActor.run {
                self.ejectMessage = nil
            }
        }
    }

    nonisolated private static func findVolumeBlocker(atPath path: String) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        p.arguments = ["-F", "c", "+f", "--", path]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        do {
            try p.run()
        } catch {
            return nil
        }
        let deadline = Date().addingTimeInterval(1.5)
        while p.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if p.isRunning { p.terminate() }
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        for line in out.split(separator: "\n") where line.hasPrefix("c") {
            let raw = String(line.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            if !raw.isEmpty && raw != "lsof" && raw != "mds" && raw != "mds_stores" {
                return raw.replacingOccurrences(of: "\\x20", with: " ")
            }
        }
        return nil
    }

    // MARK: - Real RAM Cleanup (Zero Placebo Purge)

    /// Scans genuinely unloadable / reclaimable local AI models, idle VoiceStudio workers,
    /// and idle target-closed MCP helpers without interrupting active renders or inference.
    func scanCleanableRAM() async {
        guard !isScanningRAMCleanup else { return }
        isScanningRAMCleanup = true
        ramCleanupSummary = nil
        defer { isScanningRAMCleanup = false }

        // Refresh local model inventory and current process snapshot first.
        await LocalModelInventory.shared.read()
        refresh()

        let currentMemory = MemoryBreakdown.readLive()
        let usages = readProcessUsage()
        let activeVoiceStudioJob = await Self.probeVoiceStudioHasActiveJob(usages: usages, previous: previousProcessTimes, elapsed: 1.0)
        voiceStudioHasActiveBatchJob = activeVoiceStudioJob

        var items: [RAMCleanupItem] = []
        var seenModelTitles = Set<String>()

        // 1. Loaded local models from LocalModelInventory (oMLX, Muse, Ollama, LM Studio, MLX, Housekeeper).
        let omlxProcesses = snapshot.memoryHogs.filter { $0.workerKind == .omlx }
        let omlxCPU = omlxProcesses.reduce(0.0) { $0 + $1.cpu }
        let omlxFootprint = omlxProcesses.reduce(UInt64(0)) { $0 &+ $1.memory }

        for group in LocalModelInventory.shared.groups {
            for model in group.models where model.loaded {
                let heldBytes: UInt64 = {
                    if let res = model.residentBytes, res > 0 { return UInt64(res) }
                    if group.runtime == .omlx, omlxFootprint > 0 { return omlxFootprint }
                    if let disk = model.bytes, disk > 0 { return UInt64(disk) }
                    return 0
                }()
                guard heldBytes >= 64 * 1_048_576 else { continue }
                let isBusy: Bool = {
                    if model.isLoading { return true }
                    if group.runtime == .omlx { return omlxCPU >= 0.12 }
                    if group.runtime == .museInference {
                        return snapshot.memoryHogs.contains { $0.workerKind == .museInference && $0.cpu >= 0.12 }
                    }
                    return false
                }()
                let state: AIWorkerActivityState = isBusy ? .active : .idleModelInRAM
                let gbText = VitalsFormat.megabytes(heldBytes)
                let effect: String
                if isBusy {
                    effect = "Active inference or model load in progress — protected so your current chat/job isn't interrupted."
                } else if group.runtime == .omlx {
                    effect = "Frees ~\(gbText) now. Your chat history stays safe; next message takes ~8–15s to reload \(model.name)."
                } else {
                    effect = "Frees ~\(gbText) now. Model files stay on disk; next request reloads \(model.name) automatically."
                }
                let item = RAMCleanupItem(
                    id: "model:\(model.id)",
                    title: model.name,
                    owner: group.runtime.title,
                    bytesHeld: heldBytes,
                    state: state,
                    plainEffect: effect,
                    action: .unloadLocalModel(modelID: model.id, runtimeTitle: group.runtime.title)
                )
                items.append(item)
                seenModelTitles.insert(model.name.lowercased())
            }
        }

        // 2. VoiceStudio speech sidecars and backend (port 3900) holding memory.
        var voiceStudioSidecars: [(pid: pid_t, name: String, bytes: UInt64, cpu: Double)] = []
        var voiceStudioBackendMem: UInt64 = 0
        var voiceStudioBackendCPU: Double = 0

        for (pid, usage) in usages {
            guard usage.memory >= 128 * 1_048_576 else { continue }
            var nameBuffer = [CChar](repeating: 0, count: 128)
            let named = proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
            let rawName = named > 0 ? String(cString: nameBuffer) : ""
            let execPath = ProcessKnowledge.path(for: pid)
            let args = ProcessKnowledge.commandLineArgs(for: pid)
            let cpuShare: Double = {
                if let prev = previousProcessTimes[pid] {
                    return Double(usage.cpu &- prev.cpu) / 1_000_000_000.0 / max(1.0, Date().timeIntervalSince(lastProcessSample))
                }
                return 0
            }()
            guard let worker = ProcessKnowledge.classifyWorker(
                name: rawName,
                execPath: execPath,
                args: args,
                memoryBytes: usage.memory,
                cpuShare: cpuShare
            ) else { continue }

            if worker.workerKind == .voiceStudioSidecar {
                voiceStudioSidecars.append((pid: pid, name: worker.displayName, bytes: usage.memory, cpu: cpuShare))
            } else if worker.workerKind == .voiceStudioBackend && worker.displayName == "VoiceStudio Backend" {
                voiceStudioBackendMem &+= usage.memory
                voiceStudioBackendCPU += cpuShare
            }
        }

        for sidecar in voiceStudioSidecars {
            let isBusy = activeVoiceStudioJob || sidecar.cpu >= 0.12
            let state: AIWorkerActivityState = isBusy ? .active : .idleModelInRAM
            let gbText = VitalsFormat.megabytes(sidecar.bytes)
            let effect = isBusy
                ? "Active speech/audiobook render in progress — protected so your render isn't interrupted."
                : "Frees ~\(gbText) now. Saved voices and finished audio are untouched; next speech job reloads the model."
            items.append(RAMCleanupItem(
                id: "vs-sidecar:\(sidecar.pid)",
                title: sidecar.name,
                owner: "VoiceStudio",
                bytesHeld: sidecar.bytes,
                state: state,
                plainEffect: effect,
                action: .stopIdleSidecar(pid: sidecar.pid)
            ))
        }

        if voiceStudioBackendMem >= 600 * 1_048_576 {
            let isBusy = activeVoiceStudioJob || voiceStudioBackendCPU >= 0.12
            let state: AIWorkerActivityState = isBusy ? .active : .idleModelInRAM
            let gbText = VitalsFormat.megabytes(voiceStudioBackendMem)
            let effect = isBusy
                ? "VoiceStudio backend is serving an active render — protected."
                : "Flushes ~\(gbText) of cached VoiceStudio backend memory via its local API. Saved voices and finished audio stay untouched."
            items.append(RAMCleanupItem(
                id: "vs-backend",
                title: "VoiceStudio Backend",
                owner: "VoiceStudio (:3900)",
                bytesHeld: voiceStudioBackendMem,
                state: state,
                plainEffect: effect,
                action: .flushVoiceStudioMemory(sidecarPIDs: [])
            ))
        }

        // 3. Idle MCP helpers whose target app is closed (e.g. DaVinci Resolve MCP while Resolve is closed) — opt-in unchecked.
        let mcpGroups = await Task.detached(priority: .utility) {
            AIWorkstationAuditor.scanRunningMCPServices()
        }.value
        var closedTargetHelpers: [String: (label: String, targetApp: String, pids: [pid_t], bytes: UInt64)] = [:]
        for group in mcpGroups {
            for waste in group.wasteFlags where waste.kind == .targetAppClosed {
                let key = waste.serverLabel
                var entry = closedTargetHelpers[key] ?? (waste.serverLabel, waste.targetAppName ?? "Target App", [], 0)
                entry.pids.append(contentsOf: waste.pids)
                entry.bytes &+= waste.memoryBytes
                closedTargetHelpers[key] = entry
            }
        }
        for (_, entry) in closedTargetHelpers where entry.bytes >= 48 * 1_048_576 && !entry.pids.isEmpty {
            let mbText = VitalsFormat.megabytes(entry.bytes)
            items.append(RAMCleanupItem(
                id: "mcp-idle:\(entry.label)",
                title: "\(entry.label) MCP (\(entry.pids.count) idle)",
                owner: "\(entry.targetApp) is closed",
                bytesHeld: entry.bytes,
                state: .idleModelInRAM,
                plainEffect: "Frees ~\(mbText). \(entry.targetApp) isn't running right now; your AI app can restart this helper later if needed.",
                action: .stopIdleMCPHelper(pids: Array(Set(entry.pids)), targetAppName: entry.targetApp),
                isProtectedActive: false,
                isSelected: false
            ))
        }

        ramCleanupItems = items.sorted { lhs, rhs in
            if lhs.isProtectedActive != rhs.isProtectedActive { return !lhs.isProtectedActive }
            return lhs.bytesHeld > rhs.bytesHeld
        }
        _ = currentMemory
    }

    /// Gracefully releases only the items Morad checked in the Clean Up RAM picker,
    /// then waits ~1.5s and re-measures live VM accounting for an honest Before -> After report.
    func executeRAMCleanup(items: [RAMCleanupItem]) async -> String {
        let selected = items.filter { $0.isSelected && !$0.isProtectedActive }
        guard !selected.isEmpty else {
            let msg = "No idle items selected — nothing was changed."
            ramCleanupSummary = msg
            return msg
        }

        isCleaningRAM = true
        defer { isCleaningRAM = false }

        let before = MemoryBreakdown.readLive()
        var releasedCount = 0

        // Re-check VoiceStudio activity right before touching any VoiceStudio worker.
        let currentUsages = readProcessUsage()
        let vsNowActive = await Self.probeVoiceStudioHasActiveJob(usages: currentUsages, previous: previousProcessTimes, elapsed: 1.0)

        var flushedVoiceStudioAPI = false
        for item in selected {
            switch item.action {
            case .unloadLocalModel(let modelID, _):
                if let model = LocalModelInventory.shared.model(modelID), model.loaded {
                    await LocalModelInventory.shared.unload(model)
                    releasedCount += 1
                }
            case .flushVoiceStudioMemory:
                guard !vsNowActive else { continue }
                if !flushedVoiceStudioAPI {
                    flushedVoiceStudioAPI = await Self.callVoiceStudioFlushMemory()
                }
                if flushedVoiceStudioAPI { releasedCount += 1 }
            case .stopIdleSidecar(let pid):
                guard !vsNowActive, pid > 1, pid != getpid() else { continue }
                if !flushedVoiceStudioAPI {
                    flushedVoiceStudioAPI = await Self.callVoiceStudioFlushMemory()
                }
                // Give VoiceStudio's API flush a moment; if the checked idle sidecar still holds RAM,
                // send a graceful SIGTERM (never SIGKILL on a running job).
                try? await Task.sleep(for: .milliseconds(400))
                if kill(pid, 0) == 0 {
                    _ = kill(pid, SIGTERM)
                }
                releasedCount += 1
            case .stopIdleMCPHelper(let pids, _):
                for pid in pids where pid > 1 && pid != getpid() {
                    _ = kill(pid, SIGTERM)
                }
                releasedCount += 1
            }
        }

        // Wait ~1.5s for macOS VM accounting and GPU pages to settle, then re-measure honestly.
        try? await Task.sleep(for: .milliseconds(1500))
        await LocalModelInventory.shared.read()
        refresh()

        let after = MemoryBreakdown.readLive()
        let summary = RAMCleanupPlanner.formatBeforeAfter(
            beforeUsed: before.usedBytes,
            afterUsed: after.usedBytes,
            releasedCount: releasedCount
        )
        ramCleanupSummary = summary
        ramPurgeMessage = summary
        await scanCleanableRAM()

        DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) { [weak self] in
            if self?.ramPurgeMessage == summary {
                self?.ramPurgeMessage = nil
            }
        }
        return summary
    }

    nonisolated private static func callVoiceStudioFlushMemory() async -> Bool {
        guard let url = URL(string: "http://127.0.0.1:3900/system/flush-memory?unload_model=true") else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 4.0
        guard let (_, response) = try? await PrivateModelTransport.session.data(for: request),
              let http = response as? HTTPURLResponse else { return false }
        return (200..<300).contains(http.statusCode)
    }

    nonisolated private static func probeVoiceStudioHasActiveJob(
        usages: [pid_t: (cpu: UInt64, memory: UInt64)],
        previous: [pid_t: (cpu: UInt64, memory: UInt64)],
        elapsed: TimeInterval
    ) async -> Bool {
        // 1. Check live process list for active audiobook render scripts or CLI `voicestudio ... speak` invocations.
        for (pid, usage) in usages {
            let args = ProcessKnowledge.commandLineArgs(for: pid)
            let joined = args.prefix(12).joined(separator: " ").lowercased()
            if joined.contains("render_audiobook.py") || (joined.contains("/cli/voicestudio") && joined.contains(" speak")) {
                return true
            }
            if joined.contains("moss_clone_sidecar") || joined.contains("omnivoice") || joined.contains("fish_clone_sidecar") {
                if let prev = previous[pid], elapsed > 0.1 {
                    let share = Double(usage.cpu &- prev.cpu) / 1_000_000_000.0 / elapsed
                    if share >= 0.12 { return true }
                }
            }
        }
        // 2. Quick loopback check on VoiceStudio :3900 `/batch/jobs?status=running` (0.6s timeout).
        guard let url = URL(string: "http://127.0.0.1:3900/batch/jobs?status=running") else { return false }
        var req = URLRequest(url: url)
        req.timeoutInterval = 0.6
        if let (data, resp) = try? await PrivateModelTransport.session.data(for: req),
           let http = resp as? HTTPURLResponse, http.statusCode == 200,
           let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]], !arr.isEmpty {
            return true
        }
        return false
    }

    private func refreshVoiceStudioBatchActivityIfNeeded(hasVoiceStudioProcess: Bool) {
        guard hasVoiceStudioProcess else {
            voiceStudioHasActiveBatchJob = false
            return
        }
        let now = Date()
        guard !voiceStudioBusyCheckInFlight, now.timeIntervalSince(voiceStudioBusyCheckAt) >= 8 else { return }
        voiceStudioBusyCheckAt = now
        voiceStudioBusyCheckInFlight = true
        Task.detached(priority: .utility) {
            var active = false
            if let url = URL(string: "http://127.0.0.1:3900/batch/jobs?status=running") {
                var req = URLRequest(url: url)
                req.timeoutInterval = 0.6
                if let (data, resp) = try? await PrivateModelTransport.session.data(for: req),
                   let http = resp as? HTTPURLResponse, http.statusCode == 200,
                   let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]], !arr.isEmpty {
                    active = true
                }
            }
            let isActive = active
            await MainActor.run {
                self.voiceStudioHasActiveBatchJob = isActive
                self.voiceStudioBusyCheckInFlight = false
            }
        }
    }

    @objc private func tick() {
        sample()
    }

    // MARK: - Sampling

    private func sample() {
        let cpu = readCPU(baseline: &previousCPUPanel)
        let memory = readMemory()
        let disk = readDisk()
        let network = readNetwork()

        append(cpu, to: &cpuHistory)
        append(Double(memory.usedBytes) / Double(max(memory.totalBytes, 1)), to: &memoryHistory)
        append(min(1, (network.down + network.up) / (20 * 1024 * 1024)), to: &networkHistory)

        var next = VitalsSnapshot()
        next.cpu = cpu
        next.cpuHistory = cpuHistory
        next.memoryUsed = memory.usedBytes
        next.memoryTotal = memory.totalBytes
        next.memoryBreakdown = memory
        next.memoryHistory = memoryHistory
        next.diskUsed = disk.used
        next.diskTotal = disk.total
        next.diskFree = disk.free
        next.externalVolumes = readExternalVolumes()
        next.downPerSecond = network.down
        next.upPerSecond = network.up
        next.networkHistory = networkHistory
        next.gpu = readGPU()
        next.battery = readBattery()
        next.fanRPM = FanController.shared.fans.first?.currentRPM
        next.cpuTemperature = FanController.shared.cpuTemperature
        next.thermalState = ProcessInfo.processInfo.thermalState
        next.uptime = ProcessInfo.processInfo.systemUptime
        let hands = readProcesses(swapUsedBytes: memory.swapUsedBytes)
        next.processes = hands.busy
        next.memoryHogs = hands.holding
        next.measuredAppsMemoryTotal = hands.totalMemory
        next.zombieCandidates = hands.zombies
        next.sleepInhibitor = hands.inhibitor
        next.gpuBloatAlerts = hands.bloatAlerts
        refreshSleepBlockerIfNeeded()
        next.sleepBlocker = cachedSleepBlocker ?? hands.inhibitor.map {
            SleepBlocker(pid: $0.id, processName: $0.name, reason: "Preventing Mac sleep")
        }
        snapshot = next
    }

    private func append(_ value: Double, to history: inout [Double]) {
        history.append(value)
        if history.count > Self.historyLimit {
            history.removeFirst(history.count - Self.historyLimit)
        }
    }

    private func readCPU(baseline: inout (busy: Double, total: Double)?) -> Double {
        var info: processor_info_array_t?
        var count: mach_msg_type_number_t = 0
        var ncpu: natural_t = 0
        let result = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &ncpu, &info, &count)
        guard result == KERN_SUCCESS, let info else { return snapshot.cpu }
        defer {
            vm_deallocate(
                mach_task_self_,
                vm_address_t(UInt(bitPattern: UnsafeMutableRawPointer(info))),
                vm_size_t(count) * vm_size_t(MemoryLayout<integer_t>.stride)
            )
        }

        var busy: Double = 0
        var idle: Double = 0
        var index = 0
        while index + Int(CPU_STATE_MAX) <= Int(count) {
            busy += Double(info[index + Int(CPU_STATE_USER)])
            busy += Double(info[index + Int(CPU_STATE_SYSTEM)])
            busy += Double(info[index + Int(CPU_STATE_NICE)])
            idle += Double(info[index + Int(CPU_STATE_IDLE)])
            index += Int(CPU_STATE_MAX)
        }

        let total = busy + idle
        defer { baseline = (busy, total) }
        guard let previous = baseline else { return 0 }
        let busyDelta = busy - previous.busy
        let totalDelta = total - previous.total
        guard totalDelta > 0 else { return snapshot.cpu }
        return min(1, max(0, busyDelta / totalDelta))
    }

    private func readMemory() -> MemoryBreakdown {
        MemoryBreakdown.readLive()
    }

    private func readDisk() -> (used: UInt64, total: UInt64, free: UInt64) {
        guard let attributes = try? FileManager.default.attributesOfFileSystem(forPath: "/"),
              let total = (attributes[.systemSize] as? NSNumber)?.uint64Value,
              let free = (attributes[.systemFreeSize] as? NSNumber)?.uint64Value,
              total > 0 else { return (0, 0, 0) }
        return (total > free ? total - free : 0, total, free)
    }

    private func readExternalVolumes() -> [ExternalVolume] {
        let keys: [URLResourceKey] = [
            .volumeNameKey,
            .volumeIsInternalKey,
            .volumeIsLocalKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeTotalCapacityKey,
        ]
        guard let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys,
            options: [.skipHiddenVolumes]
        ) else { return [] }

        var volumes: [ExternalVolume] = []
        for url in urls {
            guard url.path.hasPrefix("/Volumes/"),
                  let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.volumeIsInternal == false,
                  let total = values.volumeTotalCapacity, total > 0 else { continue }
            let free: UInt64
            if let important = values.volumeAvailableCapacityForImportantUsage, important >= 0 {
                free = UInt64(important)
            } else if let avail = values.volumeAvailableCapacity, avail >= 0 {
                free = UInt64(avail)
            } else {
                free = 0
            }
            let name = values.volumeName ?? url.lastPathComponent
            volumes.append(ExternalVolume(
                id: url.path,
                name: name,
                path: url.path,
                freeBytes: min(free, UInt64(total)),
                totalBytes: UInt64(total)
            ))
        }
        return volumes.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func refreshSleepBlockerIfNeeded() {
        let now = Date()
        guard !sleepBlockerCheckInFlight, now.timeIntervalSince(lastSleepBlockerSample) >= 10 else { return }
        lastSleepBlockerSample = now
        sleepBlockerCheckInFlight = true
        Task.detached(priority: .utility) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            p.arguments = ["-g", "assertions"]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = Pipe()
            let output: String
            if (try? p.run()) != nil {
                p.waitUntilExit()
                output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            } else {
                output = ""
            }
            let parsed = Self.parseSleepAssertions(output)
            await MainActor.run {
                self.cachedSleepBlocker = parsed
                self.sleepBlockerCheckInFlight = false
            }
        }
    }

    /// Parses `pmset -g assertions` output for real user-app sleep blockers while
    /// ignoring routine macOS background power daemons.
    nonisolated static func parseSleepAssertions(_ text: String) -> SleepBlocker? {
        guard let match = HousekeeperDiagnostics.parseSleepAssertions(text) else { return nil }
        return SleepBlocker(pid: match.pid, processName: match.processName, reason: match.reason)
    }

    private func readNetwork() -> (down: Double, up: Double) {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let first = interfaces else { return (0, 0) }
        defer { freeifaddrs(interfaces) }

        var down: Double = 0
        var up: Double = 0
        var current: [String: (rx: UInt32, tx: UInt32)] = [:]
        var pointer = first

        while true {
            let entry = pointer.pointee
            if entry.ifa_addr?.pointee.sa_family == UInt8(AF_LINK), let raw = entry.ifa_data {
                let name = String(cString: entry.ifa_name)
                if !name.hasPrefix("lo") {
                    let stats = raw.assumingMemoryBound(to: if_data.self).pointee
                    let rx = stats.ifi_ibytes
                    let tx = stats.ifi_obytes
                    current[name] = (rx, tx)
                    if let previous = previousInterfaces[name] {
                        // The counters are 32-bit and wrap; wrapping subtraction is
                        // the difference, not a negative number.
                        down += Double(rx &- previous.rx)
                        up += Double(tx &- previous.tx)
                    }
                }
            }
            guard let next = entry.ifa_next else { break }
            pointer = next
        }

        previousInterfaces = current
        return (down, up)
    }

    private func readGPU() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IOAccelerator"),
            &iterator
        ) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        var service = IOIteratorNext(iterator)
        while service != 0 {
            if let statistics = IORegistryEntryCreateCFProperty(
                service,
                "PerformanceStatistics" as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue() as? [String: Any],
               let utilization = statistics["Device Utilization %"] as? NSNumber {
                IOObjectRelease(service)
                return min(1, max(0, utilization.doubleValue / 100))
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
        return nil
    }

    private func readBattery() -> BatteryState? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else {
            return nil
        }

        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  let current = description[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = description[kIOPSMaxCapacityKey] as? Int,
                  maximum > 0 else { continue }

            let minutes = (description[kIOPSTimeToEmptyKey] as? Int) ?? -1
            return BatteryState(
                percent: Int((Double(current) / Double(maximum) * 100).rounded()),
                charging: (description[kIOPSIsChargingKey] as? Bool) ?? false,
                onAC: (description[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue,
                minutesLeft: minutes > 0 ? minutes : nil
            )
        }
        return nil
    }

    /// CPU time and memory for every process, from one rusage each. The two
    /// readings are collected together because the second is free: `phys_footprint`
    /// is already in the structure that supplies the CPU time.
    private func readProcessUsage() -> [pid_t: (cpu: UInt64, memory: UInt64)] {
        let byteCount = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard byteCount > 0 else { return [:] }

        var pids = [pid_t](repeating: 0, count: Int(byteCount) / MemoryLayout<pid_t>.size + 32)
        let filled = pids.withUnsafeMutableBytes { buffer in
            proc_listpids(UInt32(PROC_ALL_PIDS), 0, buffer.baseAddress, Int32(buffer.count))
        }
        guard filled > 0 else { return [:] }

        var usageByPID: [pid_t: (cpu: UInt64, memory: UInt64)] = [:]
        let count = Int(filled) / MemoryLayout<pid_t>.size

        for index in 0..<count {
            let pid = pids[index]
            guard pid > 0, pid != getpid() else { continue }

            var usage = rusage_info_v4()
            let read = withUnsafeMutablePointer(to: &usage) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, rebound)
                }
            }
            guard read == 0 else { continue }

            // phys_footprint is the figure Activity Monitor calls memory: it is
            // what the process has charged against the machine, not what it has
            // merely reserved.
            usageByPID[pid] = (
                usage.ri_user_time &+ usage.ri_system_time,
                usage.ri_phys_footprint
            )
        }

        return usageByPID
    }

    private func readProcesses(swapUsedBytes: UInt64) -> (busy: [ProcessLoad], holding: [ProcessLoad], totalMemory: UInt64, zombies: [ProcessLoad], inhibitor: ProcessLoad?, bloatAlerts: [GPUMemoryBloatAlert]) {
        let now = Date()
        let elapsed = now.timeIntervalSince(lastProcessSample)
        // Every tick would mean reading a rusage for every process on the machine
        // once a second. Nothing in this panel moves that fast. The one exception
        // is the tick right after the panel opens, which finishes the pair the
        // baseline left half-done.
        guard elapsed >= (quickProcessSample ? 0.4 : 2.5) else {
            return (snapshot.processes, snapshot.memoryHogs, snapshot.measuredAppsMemoryTotal, snapshot.zombieCandidates, snapshot.sleepInhibitor, snapshot.gpuBloatAlerts)
        }
        lastProcessSample = now
        quickProcessSample = false

        let usages = readProcessUsage()
        let swapRising = bloatTracker.recordSwap(bytes: swapUsedBytes, at: now)
        bloatTracker.prune(keeping: Set(usages.keys))

        // Check LocalModelInventory cached state (zero extra I/O on tick).
        let omlxGroup = LocalModelInventory.shared.groups.first { $0.runtime == .omlx }
        let omlxHasLoaded = omlxGroup?.models.contains { $0.loaded } ?? false
        let omlxIsLoading = omlxGroup?.models.contains { $0.isLoading } ?? false
        let museHasLoaded = LocalModelInventory.shared.groups.first { $0.runtime == .museInference }?.models.contains { $0.loaded } ?? false
        let ollamaHasLoaded = LocalModelInventory.shared.groups.first { $0.runtime == .ollama }?.models.contains { $0.loaded } ?? false
        let mlxHasLoaded = LocalModelInventory.shared.groups.first { $0.runtime == .mlx || $0.runtime == .hermes }?.models.contains { $0.loaded } ?? false

        // Detect active VoiceStudio CLI/audiobook jobs from the live process table.
        var voiceStudioCLIActive = voiceStudioHasActiveBatchJob
        var hasAnyVoiceStudioProcess = false
        var preloadedArgs: [pid_t: [String]] = [:]

        for (pid, usage) in usages {
            var nameBuffer = [CChar](repeating: 0, count: 128)
            let named = proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
            let rawLower = (named > 0 ? String(cString: nameBuffer) : "").lowercased()
            if rawLower.contains("voicestudio") || ((rawLower.hasPrefix("python") || rawLower.contains("uvicorn")) && (usage.memory >= 12 * 1_048_576)) {
                let args = ProcessKnowledge.commandLineArgs(for: pid)
                preloadedArgs[pid] = args
                let joined = args.prefix(12).joined(separator: " ").lowercased()
                if joined.contains("render_audiobook.py") || (joined.contains("/cli/voicestudio") && joined.contains(" speak")) {
                    voiceStudioCLIActive = true
                }
                if joined.contains("voicestudio") || joined.contains("moss_clone_sidecar") || joined.contains("omnivoice") {
                    hasAnyVoiceStudioProcess = true
                }
            }
        }
        refreshVoiceStudioBatchActivityIfNeeded(hasVoiceStudioProcess: hasAnyVoiceStudioProcess)

        var loads: [ProcessLoad] = []
        var totalMemory: UInt64 = 0
        var sleepInhibitorCandidate: ProcessLoad?
        var bloatAlerts: [GPUMemoryBloatAlert] = []

        for (pid, usage) in usages {
            var effectiveMemory = usage.memory
            // The first reading of a process only establishes a baseline. Its
            // memory is real, though, so it still counts for the holders list.
            let share: Double
            if let previous = previousProcessTimes[pid] {
                let seconds = Double(usage.cpu &- previous.cpu) / 1_000_000_000
                share = seconds / elapsed
            } else {
                share = 0
            }

            var nameBuffer = [CChar](repeating: 0, count: 128)
            let named = proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
            var name = named > 0 ? String(cString: nameBuffer) : "pid \(pid)"
            var lowerName = name.lowercased()
            var workerState: AIWorkerActivityState? = nil
            var workerKind: AIWorkerKind? = nil
            var bloatAlert: GPUMemoryBloatAlert? = nil

            // Identify heavy Python/Node/Uvicorn/VoiceStudio/AI workers clearly instead of showing opaque "python3.11" / "uvicorn".
            let isCandidateWorker = lowerName.hasPrefix("muse_glimmer")
                || lowerName.contains("omlx")
                || lowerName.contains("ollama")
                || lowerName.contains("llama-server")
                || ((lowerName.hasPrefix("python") || lowerName == "node" || lowerName.contains("uvicorn")) && (usage.memory >= 64 * 1_048_576 || share >= 0.05))

            if lowerName.hasPrefix("muse_glimmer") {
                var taskInfo = proc_taskinfo()
                let infoSize = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &taskInfo, Int32(MemoryLayout<proc_taskinfo>.stride))
                if infoSize == Int32(MemoryLayout<proc_taskinfo>.stride) {
                    // ExecuTorch/Metal keeps model weights in resident memory (RSS) while ri_phys_footprint
                    // only counts the smaller private heap (~3.4 GB vs ~19.4 GB actual hold).
                    effectiveMemory = max(effectiveMemory, taskInfo.pti_resident_size)
                }
            }

            if isCandidateWorker {
                let execPath = ProcessKnowledge.path(for: pid)
                let args = preloadedArgs[pid] ?? ProcessKnowledge.commandLineArgs(for: pid)
                if let worker = ProcessKnowledge.classifyWorker(
                    name: name,
                    execPath: execPath,
                    args: args,
                    memoryBytes: effectiveMemory,
                    cpuShare: share
                ) {
                    name = worker.displayName
                    lowerName = worker.displayName.lowercased()
                    workerKind = worker.workerKind

                    if let kind = worker.workerKind {
                        let hasLoaded: Bool
                        let hasActiveReq: Bool
                        switch kind {
                        case .omlx:
                            hasLoaded = omlxHasLoaded
                            hasActiveReq = omlxIsLoading
                        case .voiceStudioSidecar, .voiceStudioBackend:
                            hasLoaded = false
                            hasActiveReq = voiceStudioCLIActive
                        case .museInference:
                            hasLoaded = museHasLoaded
                            hasActiveReq = false
                        case .ollama:
                            hasLoaded = ollamaHasLoaded
                            hasActiveReq = false
                        case .mlxLocalAI:
                            hasLoaded = mlxHasLoaded
                            hasActiveReq = false
                        case .llamaServer, .speechToText:
                            hasLoaded = false
                            hasActiveReq = false
                        }
                        workerState = AIWorkerStateClassifier.classify(
                            kind: kind,
                            memoryBytes: effectiveMemory,
                            cpuShare: share,
                            hasLoadedModel: hasLoaded,
                            hasActiveRequest: hasActiveReq
                        )
                    }

                    // Track rolling phys_footprint for heavy Python / MLX / PyTorch / VoiceStudio workers
                    // to catch silent Apple Silicon GPU memory leaks without ever auto-killing active work.
                    if worker.isAIWorker || lowerName.hasPrefix("python") {
                        let scriptHint = ProcessKnowledge.extractScriptOrModuleLabel(args: args)
                        if let alert = bloatTracker.evaluate(
                            pid: pid,
                            processName: worker.displayName,
                            scriptHint: scriptHint,
                            workerKind: worker.workerKind,
                            physFootprintBytes: effectiveMemory,
                            expectedWeightsBytes: worker.expectedWeightsBytes,
                            swapUsedBytes: swapUsedBytes,
                            swapRising: swapRising,
                            at: now
                        ) {
                            bloatAlert = alert
                            bloatAlerts.append(alert)
                        }
                    }
                }
            }
            totalMemory &+= effectiveMemory

            let totalSecs = Double(usage.cpu) / 1_000_000_000
            let isScript = ["python", "python3", "node", "ruby", "perl", "bash", "sh", "zsh", "swift"].contains { lowerName.contains($0) }
            // A runaway task: high continuous CPU (>60% of a core for >3 min) or script interpreter pinned >75%
            let isZombie = (share > 0.60 && totalSecs > 180) || (share > 0.75 && isScript) || (totalSecs > 1800 && share > 0.50)

            let item = ProcessLoad(
                id: pid,
                name: name,
                cpu: share,
                memory: effectiveMemory,
                totalCPUTime: totalSecs,
                isZombieCandidate: isZombie,
                workerState: workerState,
                workerKind: workerKind,
                bloatAlert: bloatAlert
            )
            loads.append(item)

            if lowerName == "caffeinate" {
                sleepInhibitorCandidate = item
            }
        }

        previousProcessTimes = usages

        // Group helper/renderer processes under their owning app so multi-tab browsers
        // and Electron/WebKit apps don't flood TOP MEMORY or TOP CPU with duplicate rows.
        let rawBusy = loads.filter { $0.cpu > 0.001 }
        let rawHolding = loads.filter { $0.memory > 8 * 1_048_576 }

        let busy = Self.groupProcesses(rawBusy, sortByMemory: false)
        let holding = Self.groupProcesses(rawHolding, sortByMemory: true)
        let zombies = loads
            .filter { $0.isZombieCandidate }
            .sorted { $0.cpu > $1.cpu }

        return (Array(busy.prefix(20)), Array(holding.prefix(35)), totalMemory, zombies, sleepInhibitorCandidate, bloatAlerts)
    }

    /// Combines sibling processes that resolve to the same app display name (for example
    /// multiple Gemini or Google Chrome helper processes) into a single summed row.
    static func groupProcesses(_ items: [ProcessLoad], sortByMemory: Bool) -> [ProcessLoad] {
        var buckets: [String: [ProcessLoad]] = [:]
        for item in items {
            let resolved = ProcessKnowledge.resolve(pid: item.id, name: item.name)
            let key = resolved.displayName.lowercased()
            buckets[key, default: []].append(item)
        }
        let grouped: [ProcessLoad] = buckets.values.compactMap { members in
            let sorted = members.sorted {
                sortByMemory ? ($0.memory > $1.memory) : ($0.cpu > $1.cpu)
            }
            guard let lead = sorted.first else { return nil }
            if sorted.count == 1 {
                return ProcessLoad(
                    id: lead.id,
                    name: lead.name,
                    cpu: lead.cpu,
                    memory: lead.memory,
                    totalCPUTime: lead.totalCPUTime,
                    isZombieCandidate: lead.isZombieCandidate,
                    memberCount: 1,
                    memberPIDs: [lead.id],
                    workerState: lead.workerState,
                    workerKind: lead.workerKind,
                    bloatAlert: lead.bloatAlert
                )
            }
            let totalCPU = sorted.reduce(0.0) { $0 + $1.cpu }
            let totalMem = sorted.reduce(UInt64(0)) { $0 &+ $1.memory }
            let maxTime = sorted.map(\.totalCPUTime).max() ?? lead.totalCPUTime
            let anyZombie = sorted.contains { $0.isZombieCandidate }
            let states = sorted.compactMap(\.workerState)
            let mergedState: AIWorkerActivityState? = states.contains(.active)
                ? .active
                : (states.contains(.idleModelInRAM) ? .idleModelInRAM : states.first)
            let mergedKind = sorted.compactMap(\.workerKind).first
            let mergedAlert = sorted.compactMap(\.bloatAlert).first
            return ProcessLoad(
                id: lead.id,
                name: lead.name,
                cpu: totalCPU,
                memory: totalMem,
                totalCPUTime: maxTime,
                isZombieCandidate: anyZombie,
                memberCount: sorted.count,
                memberPIDs: sorted.map(\.id),
                workerState: mergedState,
                workerKind: mergedKind,
                bloatAlert: mergedAlert
            )
        }
        return grouped.sorted {
            sortByMemory ? ($0.memory > $1.memory) : ($0.cpu > $1.cpu)
        }
    }

    /// Terminate any process with a clean signal (SIGTERM) or forced stop (SIGKILL).
    @discardableResult
    public static func terminate(pid: pid_t, force: Bool = false) -> Bool {
        let sig = force ? SIGKILL : SIGTERM
        return Darwin.kill(pid, sig) == 0
    }

    // MARK: - Machine

    private static func readMachineName() -> String {
        if let brand = sysctlString("machdep.cpu.brand_string"), !brand.isEmpty {
            if brand.contains("Intel") { return "Intel" }
            return brand.replacingOccurrences(of: "Apple ", with: "")
        }
        if let model = sysctlString("hw.model"), !model.isEmpty { return model }
        return "Mac"
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    private static func readOSVersion() -> String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(version.majorVersion).\(version.minorVersion)"
    }
}

// MARK: - Wording

enum VitalsFormat {
    static func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }

    /// Per-process CPU is a fraction of one core, and the busiest hand on an idle
    /// Mac is usually well under one percent — rounding to whole numbers would
    /// report a column of zeros. Tenths until the number is big enough to speak
    /// for itself.
    static func share(_ value: Double) -> String {
        let percent = value * 100
        if percent < 9.95 { return String(format: "%.1f%%", percent) }
        return "\(Int(percent.rounded()))%"
    }

    static func gigabytes(_ bytes: UInt64) -> String {
        let gigabytes = Double(bytes) / 1_073_741_824
        return gigabytes >= 100 ? String(format: "%.0f GB", gigabytes) : String(format: "%.1f GB", gigabytes)
    }

    /// Numeric gigabytes in binary GiB (1,073,741,824 bytes) matching `gigabytes(_:)` and Activity Monitor.
    static func gigabytesNumber(_ bytes: UInt64) -> String {
        let gigabytes = Double(bytes) / 1_073_741_824
        return gigabytes >= 100 ? String(format: "%.0f", gigabytes) : String(format: "%.1f", gigabytes)
    }

    /// For a process, where whole gigabytes would round most of the list to zero.
    static func megabytes(_ bytes: UInt64) -> String {
        let megabytes = Double(bytes) / 1_048_576
        if megabytes >= 1024 { return String(format: "%.1f GB", megabytes / 1024) }
        return "\(Int(megabytes.rounded())) MB"
    }

    static func rate(_ bytes: Double) -> String {
        if bytes < 1024 { return "0 KB/s" }
        if bytes < 1_048_576 { return String(format: "%.0f KB/s", bytes / 1024) }
        return String(format: "%.1f MB/s", bytes / 1_048_576)
    }

    static func uptime(_ interval: TimeInterval) -> String {
        let minutes = Int(interval) / 60
        let days = minutes / 1440
        let hours = (minutes % 1440) / 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(minutes % 60)m" }
        return "\(minutes)m"
    }

    static func minutes(_ value: Int?) -> String? {
        guard let value, value > 0 else { return nil }
        return "\(value / 60)h \(String(format: "%02d", value % 60))m"
    }
}
