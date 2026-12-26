// Housekeeping — every model this Mac can run, and what it costs to hold it
//
// Local inference on a Mac is not one thing. Ollama keeps its own store and loads
// on demand; LM Studio keeps another and has to be told; the housekeeper keeps a
// third inside this app; and the Hugging Face cache keeps a fourth that nothing can
// run at all, because a download is not a runtime. The question a reader actually
// has — "what have I got, and what is eating the RAM right now" — is spread across
// all of them, so this reads all of them into one list.
//
// Two rules hold everywhere in this file:
//
// Nothing is downloaded. The only two things a row can do are put a model that is
// already on disk into memory, and take it out again.
//
// Nothing loads by itself, and nothing loads that does not fit. The machine this
// app was written on has 16 GB, and a model larger than the free memory does not
// fail politely — it takes the session down with it. So every load is measured
// against the memory that is actually free first, and the ones that do not fit are
// offered as a refusal with the arithmetic rather than as a button.

import AppKit
import Foundation

// MARK: - What a row is

enum ModelRuntime: String, CaseIterable, Identifiable {
    case omlx
    case museInference
    case mlx
    case drawThings
    case comfyUI
    case ollama
    case lmStudio
    case housekeeper
    case hermes
    case huggingFace

    var id: String { rawValue }

    var title: String {
        switch self {
        case .omlx: return "oMLX (Apple Silicon MLX)"
        case .museInference: return "Muse Inference (ExecuTorch Metal)"
        case .mlx: return "Apple Silicon MLX & Local Registry"
        case .drawThings: return "Draw Things (Metal / MPS)"
        case .comfyUI: return "ComfyUI"
        case .ollama: return "Ollama"
        case .lmStudio: return "LM Studio"
        case .housekeeper: return "The housekeeper"
        case .hermes: return "Hermes (MLX)"
        case .huggingFace: return "Hugging Face cache"
        }
    }

    /// What this runtime is, in one line, for a reader who has never had to know
    /// which of these is which. The last one is not a runtime at all, and says so.
    var summary: String {
        switch self {
        case .omlx: return "Native Apple Silicon MLX server with KV caching and automatic memory management (~/.omlx/models)."
        case .museInference: return "Meta’s ExecuTorch + Metal server on port 8010 with vision and DFlash speculative decoding."
        case .mlx: return "Apple Silicon MLX model store and active runtime on port 18434. Models can be loaded into memory or unloaded to free RAM."
        case .drawThings: return "Native Metal-accelerated image generation engine for Apple Silicon (~/Library/Containers/com.liuliu.draw-things)."
        case .comfyUI: return "Node-based visual image synthesis workbench and local server."
        case .ollama: return "A background service that loads a model when something asks and unloads it after a few idle minutes."
        case .lmStudio: return "An app with its own model store. Models are loaded into it explicitly, and stay loaded until they are taken out."
        case .housekeeper: return "This app's own chat model, run by the llama-server that ships inside Housekeeper."
        case .hermes: return "Resident MLX local lane on port 18434. Models can be loaded into memory or unloaded on demand."
        case .huggingFace: return "Downloaded files, not a runtime. Nothing here can be loaded from this screen — it is shown because it is where the disk goes."
        }
    }
}

enum NecessityStatus: String, CaseIterable, Identifiable, Sendable {
    case necessary = "Necessary"
    case optional = "Optional"
    case extra = "Extra / Orphaned"

    var id: String { rawValue }
}

struct LocalModel: Identifiable {
    /// What the row is allowed to do. A downloaded file that nothing can load is
    /// still worth listing, and listing it with a Load button would be a lie.
    enum Control {
        case loadAndUnload
        case unloadOnly
        case trash
        case none
    }

    let id: String
    let runtime: ModelRuntime
    let name: String
    /// Size, quantisation, parameter count — whatever the runtime would tell us.
    var facts: [String] = []
    var bytes: Int64?
    var loaded: Bool = false
    /// True when the runtime explicitly reports this model is loading or computing right now.
    var isLoading: Bool = false
    /// How much memory the runtime says the loaded model is holding, when it says.
    var residentBytes: Int64?
    var path: String?
    var control: Control = .none
    /// The name the runtime itself uses, which is not always what is shown.
    var reference: String?
    var note: String?

    var necessity: NecessityStatus = .optional
    var intersections: [String] = []
    var intersectionExplanation: String?

    var sizeLabel: String? {
        guard let bytes, bytes > 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

struct ModelGroup: Identifiable {
    let runtime: ModelRuntime
    var models: [LocalModel] = []
    /// Why the group is empty or partly unreadable, when the runtime said so.
    var hint: String?
    /// TCP port this runtime serves on, when it exposes a local HTTP endpoint.
    var port: Int?
    /// Whether that HTTP endpoint answered during the last read.
    var isServerLive: Bool = false
    /// OpenAI-compatible LAN URL reachable by other Macs on the local network when bound to 0.0.0.0 / LAN.
    var lanURL: String?

    var id: String { runtime.rawValue }
}

// MARK: - Memory

// `ModelMemory` lives in `HardwareProfile.swift` so core telemetry & tests share one reader.

// MARK: - The inventory

@MainActor
final class LocalModelInventory: ObservableObject {
    static let shared = LocalModelInventory()
    @Published private(set) var groups: [ModelGroup] = []
    @Published private(set) var memory = ModelMemory()
    @Published private(set) var isReading = false
    @Published private(set) var hasRead = false
    @Published private(set) var lastReadAt: Date?
    /// Rows with work in flight. Deliberately at most one at a time: two models
    /// loading together is how 16 GB becomes 8 GB twice.
    @Published private(set) var busy: String?
    @Published private(set) var note: String?
    @Published private(set) var problem: String?

    private let ollamaBase = URL(string: "http://127.0.0.1:11434")!
    private let lmStudioBase = URL(string: "http://127.0.0.1:1234")!
    private let hermesBase = URL(string: "http://127.0.0.1:18434")!
    private let museInferencePort = 8010
    private let museInferenceBase = URL(string: "http://127.0.0.1:8010")!

    /// Short live-port summary across HTTP model runtimes for the top strip in ModelsView.
    var livePortSummaries: [(label: String, port: Int, isLive: Bool, lanURL: String?)] {
        let desired: [(ModelRuntime, String)] = [
            (.omlx, "oMLX"),
            (.museInference, "Muse"),
            (.hermes, "MLX/Hermes"),
            (.ollama, "Ollama"),
            (.lmStudio, "LM Studio"),
        ]
        return desired.compactMap { runtime, label in
            guard let group = groups.first(where: { $0.runtime == runtime }),
                  let port = group.port else { return nil }
            return (label: label, port: port, isLive: group.isServerLive, lanURL: group.lanURL)
        }
    }

    var anythingLoaded: Bool {
        groups.contains { $0.models.contains { $0.loaded } }
    }

    var loadedBytes: Int64 {
        groups.reduce(0) { total, group in
            total + group.models.reduce(0) { $0 + ($1.loaded ? ($1.residentBytes ?? 0) : 0) }
        }
    }

    // MARK: Reading

    func readIfNeeded() async {
        // Revisit stale runtime state when the user returns to the screen,
        // without hammering model stores or APIs on every view recomposition.
        guard !hasRead || Date().timeIntervalSince(lastReadAt ?? .distantPast) >= 60 else { return }
        await read()
    }

    func read() async {
        guard !isReading else { return }
        isReading = true
        note = nil
        memory = ModelMemory.read()

        async let omlx = readOMLX()
        async let muse = readMuseInference()
        async let mlx = readMLX()
        async let ollama = readOllama()
        async let lmStudio = readLMStudio()
        async let hermes = readHermes()
        async let housekeeper = readHousekeeper()
        async let cache = readHuggingFace()

        let found = await [omlx, muse, mlx, ollama, lmStudio, housekeeper, hermes, cache]
        groups = found
            .filter { !$0.models.isEmpty || $0.hint != nil }
            .sorted { order($0.runtime) < order($1.runtime) }
        hasRead = true
        lastReadAt = Date()
        isReading = false
    }

    private func order(_ runtime: ModelRuntime) -> Int {
        ModelRuntime.allCases.firstIndex(of: runtime) ?? 0
    }

    // MARK: - oMLX (Native Apple Silicon MLX Server)

    private struct OMLXConnection {
        let host: String
        let port: Int
        let apiKey: String?
        let modelDirs: [String]

        var baseURL: URL? { PrivateModelTransport.localServerURL(bindHost: host, port: port) }
    }

    private func readOMLXConnection() -> OMLXConnection {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let omlxRoot = "\(home)/.omlx"
        let settingsPath = "\(omlxRoot)/settings.json"
        var host = "127.0.0.1"
        var port = 8000
        var apiKey: String? = nil
        var modelDirs: [String] = ["\(omlxRoot)/models"]

        if let data = try? Data(contentsOf: URL(fileURLWithPath: settingsPath)),
           let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            if let server = root["server"] as? [String: Any] {
                if let h = server["host"] as? String, !h.isEmpty { host = h }
                if let p = server["port"] as? Int, p > 0 { port = p }
            }
            if let auth = root["auth"] as? [String: Any],
               let key = auth["api_key"] as? String, !key.isEmpty {
                apiKey = key
            }
            if let modelCfg = root["model"] as? [String: Any] {
                if let dirs = modelCfg["model_dirs"] as? [String], !dirs.isEmpty {
                    modelDirs = dirs
                } else if let dir = modelCfg["model_dir"] as? String, !dir.isEmpty {
                    modelDirs = [dir]
                }
            }
        }
        return OMLXConnection(host: host, port: port, apiKey: apiKey, modelDirs: modelDirs)
    }

    private func readOMLX() async -> ModelGroup {
        var group = ModelGroup(runtime: .omlx)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let omlxRoot = "\(home)/.omlx"
        let modelSettingsPath = "\(omlxRoot)/model_settings.json"
        let conn = readOMLXConnection()
        let host = conn.host
        let port = conn.port
        let modelDirs = conn.modelDirs

        let perModelSettings: [String: [String: Any]] = {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: modelSettingsPath)),
                  let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let modelsMap = root["models"] as? [String: [String: Any]] else {
                return [:]
            }
            return modelsMap
        }()

        // Live probe of oMLX.app (/admin/api/models with local Bearer token, falling back to /v1/models).
        let baseURL = conn.baseURL
        let adminResp = baseURL != nil ? await getJSON(baseURL!.appendingPathComponent("admin/api/models"), bearerToken: conn.apiKey) : nil
        let v1Resp = (adminResp == nil && baseURL != nil) ? await getJSON(baseURL!.appendingPathComponent("v1/models"), bearerToken: conn.apiKey) : nil
        let isServerRunning = adminResp != nil || v1Resp != nil
        group.port = port
        group.isServerLive = isServerRunning
        group.lanURL = Self.lanEndpoint(bindHost: host, port: port)

        var liveLoadedIDs = Set<String>()
        var liveLoadingIDs = Set<String>()
        var liveResidentBytes: [String: Int64] = [:]
        if let items = adminResp?["models"] as? [[String: Any]] {
            for item in items {
                guard let id = item["id"] as? String else { continue }
                let loadedFlag = (item["loaded"] as? Bool) ?? false
                let loadingFlag = (item["is_loading"] as? Bool) ?? false
                if loadingFlag {
                    liveLoadingIDs.insert(id)
                }
                if loadedFlag {
                    liveLoadedIDs.insert(id)
                    if let actual = (item["actual_size"] as? NSNumber)?.int64Value, actual > 0 {
                        liveResidentBytes[id] = actual
                    } else if let est = (item["estimated_size"] as? NSNumber)?.int64Value, est > 0 {
                        liveResidentBytes[id] = est
                    }
                }
            }
        } else if let items = v1Resp?["data"] as? [[String: Any]] {
            for item in items {
                if let id = item["id"] as? String {
                    let loadedFlag = (item["loaded"] as? Bool) ?? (item["is_loaded"] as? Bool) ?? false
                    if loadedFlag { liveLoadedIDs.insert(id) }
                }
            }
        }

        var models: [LocalModel] = []
        var seenPaths = Set<String>()

        for dirPath in modelDirs {
            let dirURL = URL(fileURLWithPath: dirPath)
            guard let entries = try? FileManager.default.contentsOfDirectory(
                at: dirURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for entry in entries {
                var isDir: ObjCBool = false
                let resolved = entry.resolvingSymlinksInPath()
                guard FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDir),
                      isDir.boolValue,
                      !seenPaths.contains(resolved.path) else { continue }
                seenPaths.insert(resolved.path)

                let name = entry.lastPathComponent
                let bytes = await Task.detached(priority: .utility) { Self.directorySize(resolved) }.value
                let cfg = perModelSettings[name]
                let isDefault = (cfg?["is_default"] as? Bool) == true
                let isLoaded = isServerRunning && (liveLoadedIDs.contains(name) || liveLoadedIDs.contains(resolved.path))
                let isLoadingNow = isServerRunning && (liveLoadingIDs.contains(name) || liveLoadingIDs.contains(resolved.path))
                let resident = isLoaded ? (liveResidentBytes[name] ?? liveResidentBytes[resolved.path]) : nil

                var facts: [String] = ["oMLX", "Apple Silicon MLX"]
                if isLoaded {
                    if let resident, resident > 0 {
                        facts.append("IN MEMORY (\(ByteCountFormatter.string(fromByteCount: resident, countStyle: .memory)))")
                    } else {
                        facts.append("IN MEMORY (:\(port))")
                    }
                }
                if isDefault { facts.append("Default") }
                if name.lowercased().contains("4bit") || name.lowercased().contains("oq4") { facts.append("4-bit") }
                if name.lowercased().contains("8bit") { facts.append("8-bit") }
                if let ctx = cfg?["max_context_window"] as? Int, ctx > 0 {
                    facts.append("\(ctx / 1024)K ctx")
                }
                if bytes > 0 {
                    facts.append(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                }

                models.append(LocalModel(
                    id: "omlx:\(entry.path)",
                    runtime: .omlx,
                    name: Self.formatMLXModelName(name),
                    facts: facts,
                    bytes: bytes,
                    loaded: isLoaded,
                    isLoading: isLoadingNow,
                    residentBytes: resident,
                    path: resolved.path,
                    control: isServerRunning ? .loadAndUnload : .none,
                    reference: name,
                    note: isServerRunning
                        ? (isLoaded ? "Loaded in oMLX on \(host):\(port). Click Unload to release unified RAM immediately." : "Ready in oMLX on \(host):\(port). Click Load to warm it into RAM.")
                        : "Stored on disk for oMLX. Open oMLX.app to serve and control it on \(host):\(port).",
                    necessity: .necessary,
                    intersections: ["oMLX.app (:\(port))", "Hermes Desktop"],
                    intersectionExplanation: "Primary native Apple Silicon MLX model managed by oMLX.app."
                ))
            }
        }

        group.models = models.sorted {
            if $0.loaded != $1.loaded { return $0.loaded && !$1.loaded }
            return ($0.bytes ?? 0) > ($1.bytes ?? 0)
        }

        if let reason = HardwareProfile.mlxUnavailableReason {
            if !group.models.isEmpty { group.hint = reason }
            return group
        }

        if !group.models.isEmpty {
            let loadedCount = group.models.filter(\.loaded).count
            group.hint = isServerRunning
                ? "oMLX.app is live on \(host):\(port) (\(loadedCount) loaded in RAM, \(group.models.count) total). Load or unload models right here."
                : "oMLX.app is closed (\(group.models.count) model\(group.models.count == 1 ? "" : "s") on disk — open oMLX.app to serve on :\(port))."
        } else if HardwareProfile.isOMLXInstalled {
            group.hint = "oMLX.app is installed, with no model folders in ~/.omlx/models yet."
        }

        if baseURL == nil {
            group.hint = "Local model files are shown, but the oMLX listening address or port does not belong to this Mac. No management request was sent."
        }
        return group
    }

    private func loadInOMLX(_ model: LocalModel) async {
        let conn = readOMLXConnection()
        guard let base = conn.baseURL, let ref = model.reference else {
            problem = "oMLX is not configured for \(model.name)."
            return
        }
        let encoded = ref.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ref
        let url = base.appendingPathComponent("admin/api/models/\(encoded)/load")
        let status = await postJSON(url, [:], bearerToken: conn.apiKey)
        if status == nil || (status! < 200 || status! >= 300) {
            problem = "oMLX did not confirm loading \(model.name) (HTTP \(status.map(String.init) ?? "no response"))."
        }
    }

    private func unloadFromOMLX(_ model: LocalModel) async {
        let conn = readOMLXConnection()
        guard let base = conn.baseURL, let ref = model.reference else {
            problem = "oMLX is not configured for \(model.name)."
            return
        }
        let encoded = ref.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ref
        let url = base.appendingPathComponent("admin/api/models/\(encoded)/unload")
        let status = await postJSON(url, [:], bearerToken: conn.apiKey)
        if status == nil || (status! < 200 || status! >= 300) {
            problem = "oMLX did not confirm unloading \(model.name) (HTTP \(status.map(String.init) ?? "no response"))."
        }
    }

    // MARK: - Muse Inference (Meta ExecuTorch Metal Server on :8010)

    nonisolated private static let museCLIPath = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/muse-cli").path
    nonisolated private static let musePIDFile: String = {
        let appSupport = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Housekeeper", isDirectory: true)
        return appSupport.appendingPathComponent("muse-inference.pid").path
    }()
    nonisolated private static let museLogFile: String = {
        let appSupport = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Housekeeper", isDirectory: true)
        return appSupport.appendingPathComponent("muse-inference.log").path
    }()

    /// Dynamically discovers a local or external-volume Muse Inference model cache without hardcoding
    /// any machine-specific volume name.
    nonisolated private static func resolveMuseModelsRoot() -> (root: String, storageLabel: String)? {
        let fm = FileManager.default
        let env = ProcessInfo.processInfo.environment
        for key in ["MUSE_MODELS_DIR", "HF_HOME"] {
            if let raw = env[key], !raw.isEmpty, fm.fileExists(atPath: "\(raw)/hub") {
                return (raw, "Local cache")
            }
        }
        let home = fm.homeDirectoryForCurrentUser.path
        for rel in ["Models/Muse Inference", ".cache/huggingface"] {
            let candidate = "\(home)/\(rel)"
            if fm.fileExists(atPath: "\(candidate)/hub") {
                return (candidate, "Internal SSD")
            }
        }
        if let volumes = try? fm.contentsOfDirectory(atPath: "/Volumes") {
            for vol in volumes.sorted() where !vol.hasPrefix(".") {
                for rel in ["AI Work/Models/Muse Inference", "Models/Muse Inference"] {
                    let candidate = "/Volumes/\(vol)/\(rel)"
                    if fm.fileExists(atPath: candidate) {
                        return (candidate, vol)
                    }
                }
            }
        }
        return nil
    }

    /// Best-effort IPv4 address of en0 (Wi-Fi) so other Macs on the LAN can copy a ready URL.
    nonisolated static func currentLANIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var fallback: String?
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            guard let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: current.pointee.ifa_name)
            guard name != "lo0" else { continue }
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: hostname)
            guard !ip.hasPrefix("169.254.") else { continue }
            if name == "en0" { return ip }
            if fallback == nil { fallback = ip }
        }
        return fallback
    }

    nonisolated static func lanEndpoint(bindHost: String, port: Int) -> String? {
        guard bindHost == "0.0.0.0" || bindHost == "::" else { return nil }
        guard let ip = currentLANIPv4() else { return nil }
        return "http://\(ip):\(port)/v1"
    }

    nonisolated private static func museExecutablePath() -> String? {
        let fm = FileManager.default
        if let envCLI = ProcessInfo.processInfo.environment["MUSE_CLI_PATH"], fm.isExecutableFile(atPath: envCLI) {
            return envCLI
        }
        if fm.isExecutableFile(atPath: museCLIPath) { return museCLIPath }
        for dir in ["/opt/homebrew/bin", "/usr/local/bin"] {
            for bin in ["muse-cli", "muse-inference"] {
                let candidate = "\(dir)/\(bin)"
                if fm.isExecutableFile(atPath: candidate) { return candidate }
            }
        }
        return nil
    }

    nonisolated private static func scanMuseInferenceModels(at root: String) -> [(name: String, variant: String, path: String, bytes: Int64, hasVision: Bool)] {
        let fm = FileManager.default
        let hubPath = "\(root)/hub"
        guard let repos = try? fm.contentsOfDirectory(atPath: hubPath) else { return [] }
        var results: [(String, String, String, Int64, Bool)] = []
        for repo in repos where repo.hasPrefix("models--meta-models--Muse-") {
            let snapshotsDir = "\(hubPath)/\(repo)/snapshots"
            guard let snapshots = try? fm.contentsOfDirectory(atPath: snapshotsDir) else { continue }
            let prettyRepo = repo
                .replacingOccurrences(of: "models--meta-models--", with: "")
                .replacingOccurrences(of: "-ExecuTorch", with: "")
                .replacingOccurrences(of: "-", with: " ")
            for snap in snapshots {
                let snapPath = "\(snapshotsDir)/\(snap)"
                guard let variants = try? fm.contentsOfDirectory(atPath: snapPath) else { continue }
                for variant in variants where !variant.hasPrefix(".") {
                    let variantPath = "\(snapPath)/\(variant)"
                    let ptePath = "\(variantPath)/model.pte"
                    guard fm.fileExists(atPath: ptePath) else { continue }
                    let hasVision = fm.fileExists(atPath: "\(variantPath)/pos_embed.bin") || variant.contains("vision")
                    let bytes = directorySize(URL(fileURLWithPath: variantPath))
                    results.append((prettyRepo, variant, variantPath, bytes, hasVision))
                }
            }
        }
        return results
    }

    private func readMuseInference() async -> ModelGroup {
        var group = ModelGroup(runtime: .museInference)
        group.port = museInferencePort
        let v1Resp = await getJSON(museInferenceBase.appendingPathComponent("v1/models"))
        let isLive = v1Resp != nil
        group.isServerLive = isLive
        group.lanURL = Self.lanEndpoint(bindHost: "0.0.0.0", port: museInferencePort)

        let resolvedRoot = Self.resolveMuseModelsRoot()
        let diskMounted = resolvedRoot != nil
        let storageLabel = resolvedRoot?.storageLabel ?? "External SSD"
        let cliPath = Self.museExecutablePath()
        let onDisk = resolvedRoot != nil
            ? await Task.detached(priority: .utility) { Self.scanMuseInferenceModels(at: resolvedRoot!.root) }.value
            : []

        var liveIDs = Set<String>()
        if let items = v1Resp?["data"] as? [[String: Any]] {
            for item in items {
                if let id = item["id"] as? String { liveIDs.insert(id) }
            }
        }

        group.models = onDisk.map { entry in
            let isLoaded = isLive
            var facts: [String] = []
            if isLoaded {
                facts.append("IN MEMORY (:\(museInferencePort))")
            }
            facts.append(entry.variant)
            if entry.hasVision { facts.append("Vision") }
            facts.append("DFlash")
            facts.append("4-bit INT4")
            facts.append("128K ctx")
            facts.append(storageLabel)
            if entry.bytes > 0 {
                facts.append(ByteCountFormatter.string(fromByteCount: entry.bytes, countStyle: .file))
            }
            let canControl = cliPath != nil && (diskMounted || isLive)
            return LocalModel(
                id: "muse:\(entry.path)",
                runtime: .museInference,
                name: entry.name,
                facts: facts,
                bytes: entry.bytes,
                loaded: isLoaded,
                residentBytes: isLoaded ? entry.bytes : nil,
                path: entry.path,
                control: canControl ? .loadAndUnload : .none,
                reference: liveIDs.first ?? "glimmer_1_5",
                note: isLoaded
                    ? "Live on 127.0.0.1:\(museInferencePort)\(group.lanURL.map { " and \($0)" } ?? ""). Click Unload to stop the server and free unified RAM."
                    : (canControl
                        ? "Stored on \(storageLabel). Click Load to start muse-inference on :\(museInferencePort) (reachable over LAN)."
                        : "Install muse-cli at ~/.local/bin/muse-cli to launch from Housekeeper."),
                necessity: .optional,
                intersections: ["Hermes (muse-inference)", "Local LAN"],
                intersectionExplanation: "ExecuTorch Metal model served on port \(museInferencePort) for local and LAN clients."
            )
        }

        if isLive && group.models.isEmpty {
            let liveName = liveIDs.first ?? "glimmer_1_5"
            group.models.append(LocalModel(
                id: "muse:live:\(liveName)",
                runtime: .museInference,
                name: "Muse Glimmer 1.5 (\(liveName))",
                facts: ["IN MEMORY (:\(museInferencePort))", "ExecuTorch Metal", "DFlash"],
                loaded: true,
                control: .unloadOnly,
                reference: liveName,
                note: "Responding on :\(museInferencePort). Click Unload to stop the server and free RAM.",
                necessity: .optional,
                intersections: ["Hermes (muse-inference)", "Local LAN"]
            ))
        }

        if isLive {
            let lanNote = group.lanURL.map { " · LAN: \($0)" } ?? ""
            group.hint = "Muse Inference is live on 127.0.0.1:\(museInferencePort)\(lanNote). Click Unload to stop and free RAM."
        } else if !diskMounted {
            group.hint = "No Muse Inference model directory found. Connect your model drive or set MUSE_MODELS_DIR."
        } else if !group.models.isEmpty {
            group.hint = "Muse Inference is stopped (port :\(museInferencePort) idle). Click Load to warm it into RAM for local and LAN clients."
        } else if cliPath != nil {
            group.hint = "muse-inference is installed, but no .pte model was found in the detected Muse Inference directory."
        }
        return group
    }

    private func loadInMuseInference(_ model: LocalModel) async {
        guard let cli = Self.museExecutablePath() else {
            problem = "muse-inference CLI was not found at ~/.local/bin/muse-cli."
            return
        }
        guard let resolvedRoot = Self.resolveMuseModelsRoot() else {
            problem = "No Muse Inference model directory is mounted. Connect your model drive or set MUSE_MODELS_DIR."
            return
        }
        let fm = FileManager.default
        let supportDir = (Self.musePIDFile as NSString).deletingLastPathComponent
        try? fm.createDirectory(atPath: supportDir, withIntermediateDirectories: true)
        fm.createFile(atPath: Self.museLogFile, contents: nil)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: cli)
        process.arguments = ["serve", "--host", "0.0.0.0", "--port", String(museInferencePort)]
        var env = ProcessInfo.processInfo.environment
        env["HF_HOME"] = resolvedRoot.root
        process.environment = env
        let logHandle = FileHandle(forWritingAtPath: Self.museLogFile)
        process.standardOutput = logHandle ?? FileHandle.nullDevice
        process.standardError = logHandle ?? FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
            try? "\(process.processIdentifier)\n".write(toFile: Self.musePIDFile, atomically: true, encoding: .utf8)
        } catch {
            problem = "Could not start muse-inference: \(error.localizedDescription)"
            try? logHandle?.close()
            return
        }

        // Wait for /v1/models readiness (up to 120s for a cold 17 GB Metal load).
        for _ in 0..<240 {
            if !process.isRunning {
                let tail = (try? String(contentsOfFile: Self.museLogFile, encoding: .utf8))?
                    .split(separator: "\n").suffix(4).joined(separator: " ") ?? ""
                problem = "muse-inference exited while loading (code \(process.terminationStatus)). \(tail)"
                try? fm.removeItem(atPath: Self.musePIDFile)
                try? logHandle?.close()
                return
            }
            if await getJSON(museInferenceBase.appendingPathComponent("v1/models")) != nil {
                try? logHandle?.close()
                return
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
        try? logHandle?.close()
        problem = "muse-inference started (PID \(process.processIdentifier)), but port \(museInferencePort) did not respond within 120 seconds."
    }

    private func unloadFromMuseInference(_ model: LocalModel) async {
        var pids: [pid_t] = []
        if let raw = try? String(contentsOfFile: Self.musePIDFile, encoding: .utf8),
           let pid = pid_t(raw.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 1 {
            pids.append(pid)
        }
        if let lsofOut = await run("/usr/sbin/lsof", ["-t", "-iTCP:\(museInferencePort)", "-sTCP:LISTEN"], timeout: 5) {
            for line in lsofOut.split(separator: "\n") {
                if let pid = pid_t(line.trimmingCharacters(in: .whitespacesAndNewlines)),
                   pid > 1, !pids.contains(pid),
                   let cmd = await run("/bin/ps", ["-p", "\(pid)", "-o", "command="], timeout: 3),
                   (cmd.contains("muse-inference") || cmd.contains("muse_inference") || cmd.contains("muse_glimmer")) {
                    pids.append(pid)
                }
            }
        }
        for pid in pids {
            kill(pid, SIGTERM)
        }
        for _ in 0..<25 {
            if await getJSON(museInferenceBase.appendingPathComponent("v1/models")) == nil { break }
            try? await Task.sleep(for: .milliseconds(200))
        }
        if await getJSON(museInferenceBase.appendingPathComponent("v1/models")) != nil {
            for pid in pids {
                kill(pid, SIGKILL)
            }
            try? await Task.sleep(for: .milliseconds(300))
        }
        try? FileManager.default.removeItem(atPath: Self.musePIDFile)
    }

    // MARK: - Apple Silicon MLX & Local Registry

    private func readMLX() async -> ModelGroup {
        var group = ModelGroup(runtime: .mlx)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let mlxModelsURL = URL(fileURLWithPath: home + "/.mlx-lm/models")
        let registryURL = URL(fileURLWithPath: home + "/Models")

        // Current symlink in ~/.mlx-lm/models/current
        let currentLink = home + "/.mlx-lm/models/current"
        let currentTarget = URL(fileURLWithPath: currentLink).resolvingSymlinksInPath().path

        // Check live MLX server on port 18434
        let serverMetrics = await getJSON(hermesBase.appendingPathComponent("v1/metrics"))
        let serverModels = await getJSON(hermesBase.appendingPathComponent("v1/models"))
        let isServerRunning = (serverMetrics != nil || serverModels != nil)

        let serverInfo = serverMetrics?["server"] as? [String: Any]
        let loadedModelPath = serverInfo?["loaded_model"] as? String
        let latestMetrics = serverMetrics?["latest"] as? [String: Any]
        let peakMemoryGB = (latestMetrics?["peak_memory_gb"] as? NSNumber)?.doubleValue
        let residentBytes = peakMemoryGB != nil ? Int64(peakMemoryGB! * 1_073_741_824) : nil

        var loadedIDs = Set<String>()
        if let data = serverModels?["data"] as? [[String: Any]] {
            for item in data where (item["loaded"] as? Bool) == true {
                if let id = item["id"] as? String {
                    loadedIDs.insert(id)
                }
            }
        }
        if let loadedModelPath, !loadedModelPath.isEmpty {
            loadedIDs.insert(loadedModelPath)
        }

        var models: [LocalModel] = []
        var seenPaths = Set<String>()

        // 1. Scan ~/.mlx-lm/models
        if let entries = try? FileManager.default.contentsOfDirectory(at: mlxModelsURL, includingPropertiesForKeys: [.isDirectoryKey]) {
            for entry in entries {
                let name = entry.lastPathComponent
                guard !name.hasPrefix("."), name != "current" else { continue }
                let resolved = entry.resolvingSymlinksInPath()
                guard !seenPaths.contains(resolved.path) else { continue }
                seenPaths.insert(resolved.path)

                let bytes = await Task.detached(priority: .utility) { Self.directorySize(resolved) }.value
                let isCurrent = (currentTarget == resolved.path) || (currentTarget == entry.path)

                let isLoaded = isServerRunning && (
                    (isCurrent && (loadedIDs.contains(currentLink) || loadedIDs.contains(mlxModelsURL.appendingPathComponent("current").path)))
                    || loadedIDs.contains(resolved.path)
                    || loadedIDs.contains(entry.path)
                    || (loadedModelPath != nil && (loadedModelPath == resolved.path || loadedModelPath == entry.path))
                )

                var facts: [String] = ["MLX Metal", "LLM"]
                if isLoaded { facts.append("IN MEMORY") }
                if name.lowercased().contains("4bit") { facts.append("4-bit") }
                if name.lowercased().contains("8bit") { facts.append("8-bit") }
                if isCurrent { facts.append("Active Default") }
                if bytes > 0 { facts.append(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) }
                if isLoaded, let residentBytes {
                    facts.append(ByteCountFormatter.string(fromByteCount: residentBytes, countStyle: .memory))
                }

                let mlxSupported = HardwareProfile.isAppleSilicon
                models.append(LocalModel(
                    id: "mlx:\(entry.path)",
                    runtime: .mlx,
                    name: Self.formatMLXModelName(name),
                    facts: facts,
                    bytes: bytes,
                    loaded: isLoaded,
                    residentBytes: isLoaded ? residentBytes : nil,
                    path: resolved.path,
                    control: mlxSupported ? .loadAndUnload : .none,
                    reference: entry.path,
                    note: mlxSupported
                        ? (isLoaded ? "Currently resident in memory on port 18434. Click Unload to release RAM." : (isCurrent ? "Active default symlink in ~/.mlx-lm/models/current. Click Load to warm it into memory." : "Stored MLX weights. Click Load to switch active model and load into RAM."))
                        : "MLX cannot run on this Intel Mac. These files stay listed so you can see the disk they use; use Housekeeper's own model instead."
                ))
            }
        }

        // 2. Scan ~/Models (llm, speech, voice, image)
        let categories = ["llm", "speech", "voice", "image"]
        for category in categories {
            let catURL = registryURL.appendingPathComponent(category)
            guard let entries = try? FileManager.default.contentsOfDirectory(at: catURL, includingPropertiesForKeys: [.isDirectoryKey]) else { continue }

            for entry in entries {
                let name = entry.lastPathComponent
                guard !name.hasPrefix(".") else { continue }
                let resolved = entry.resolvingSymlinksInPath()
                guard !seenPaths.contains(resolved.path) else { continue }
                seenPaths.insert(resolved.path)

                let bytes = await Task.detached(priority: .utility) { Self.directorySize(resolved) }.value
                let isCurrent = (currentTarget == resolved.path)
                let isLLM = (category == "llm")

                let isLoaded = isServerRunning && isLLM && (
                    (isCurrent && (loadedIDs.contains(currentLink) || loadedIDs.contains(mlxModelsURL.appendingPathComponent("current").path)))
                    || loadedIDs.contains(resolved.path)
                    || loadedIDs.contains(entry.path)
                    || (loadedModelPath != nil && (loadedModelPath == resolved.path || loadedModelPath == entry.path))
                )

                var facts: [String] = []
                switch category {
                case "llm": facts.append("LLM")
                case "speech": facts.append("Speech-to-Text")
                case "voice": facts.append("Voice Synthesis")
                case "image": facts.append("Image Gen")
                default: facts.append(category.uppercased())
                }

                if isLoaded { facts.append("IN MEMORY") }
                if name.lowercased().contains("mlx") || resolved.path.contains("mlx") { facts.append("MLX Metal") }
                if name.lowercased().contains("4bit") { facts.append("4-bit") }
                if name.lowercased().contains("8bit") { facts.append("8-bit") }
                if name.lowercased().contains("onnx") { facts.append("ONNX") }
                if isCurrent { facts.append("Active Default") }
                if bytes > 0 { facts.append(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) }
                if isLoaded, let residentBytes {
                    facts.append(ByteCountFormatter.string(fromByteCount: residentBytes, countStyle: .memory))
                }

                let note: String
                if isLoaded {
                    note = "Currently resident in memory on port 18434. Click Unload to release RAM."
                } else if isLLM {
                    note = isCurrent ? "Active default symlink in ~/.mlx-lm/models/current. Click Load to warm it into memory." : "Stored MLX weights. Click Load to switch active model and load into RAM."
                } else {
                    note = "Stored in ~/Models/\(category)/. Loaded on demand by \(category) workflows."
                }

                models.append(LocalModel(
                    id: "registry:\(entry.path)",
                    runtime: .mlx,
                    name: Self.formatRegistryModelName(name),
                    facts: facts,
                    bytes: bytes,
                    loaded: isLoaded,
                    residentBytes: isLoaded ? residentBytes : nil,
                    path: resolved.path,
                    control: isLLM ? .loadAndUnload : .none,
                    reference: entry.path,
                    note: note
                ))
            }
        }

        group.models = models.sorted {
            if $0.loaded != $1.loaded { return $0.loaded && !$1.loaded }
            return ($0.bytes ?? 0) > ($1.bytes ?? 0)
        }

        if group.models.isEmpty {
            group.hint = "No models detected in ~/Models or ~/.mlx-lm/models."
        } else if isServerRunning {
            let loadedCount = group.models.filter(\.loaded).count
            if loadedCount > 0 {
                group.hint = "MLX server is active on port 18434 with \(loadedCount) model loaded in RAM. Models can be loaded and unloaded directly."
            } else {
                group.hint = "MLX server is active on port 18434 (idle, no model in RAM). Click Load on any model to load it into memory."
            }
        } else {
            group.hint = "Found \(group.models.count) model\(group.models.count == 1 ? "" : "s") on disk. Click Load on any model to start the MLX server and load it into RAM."
        }

        if let reason = HardwareProfile.mlxUnavailableReason {
            group.hint = reason
        }

        return group
    }

    private static func formatMLXModelName(_ raw: String) -> String {
        switch raw {
        case "Qwen3.5-4B-Claude-Heretic-4bit":
            return "Qwen 3.5 4B (Claude Heretic 4-bit MLX)"
        case "Qwen3.5-9B-4bit":
            return "Qwen 3.5 9B (4-bit MLX)"
        default:
            return raw
                .replacingOccurrences(of: "-", with: " ")
                .replacingOccurrences(of: "_", with: " ")
        }
    }

    private static func formatRegistryModelName(_ raw: String) -> String {
        switch raw {
        case "qwen3.5-4b-mlx-4bit":
            return "Qwen 3.5 4B (Claude Heretic 4-bit MLX)"
        case "qwen3.5-9b-mlx-4bit":
            return "Qwen 3.5 9B (4-bit MLX)"
        case "whisper-large-v3-mlx":
            return "Whisper Large v3 (MLX)"
        case "fish-speech-s2-pro-8bit-mlx":
            return "Fish Speech S2 Pro (8-bit MLX)"
        case "whisper-large-v3-faster":
            return "Whisper Large v3 (faster-whisper)"
        case "whisper-base-faster":
            return "Whisper Base (faster-whisper)"
        case "sensevoice-onnx":
            return "SenseVoice (int8 ONNX)"
        case "nllb-200-distilled-600M":
            return "Meta NLLB-200 Distilled (Translation)"
        case "omnivoice":
            return "OmniVoice (TTS Clone)"
        case "moss-tts-nano":
            return "OpenMOSS TTS Nano"
        case "moss-tts-nano-100m":
            return "OpenMOSS TTS Nano (100M)"
        default:
            return raw
                .replacingOccurrences(of: "-", with: " ")
                .replacingOccurrences(of: "_", with: " ")
        }
    }

    // MARK: Ollama

    private func readOllama() async -> ModelGroup {
        var group = ModelGroup(runtime: .ollama)
        group.port = 11434
        let installedOnDisk = FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/ollama")
            || FileManager.default.isExecutableFile(atPath: "/usr/local/bin/ollama")
        // A reachable Ollama daemon is authoritative even if its executable lives
        // inside an app bundle or a custom installation path.
        guard let tags = await getJSON(ollamaBase.appendingPathComponent("api/tags")),
              let installed = tags["models"] as? [[String: Any]] else {
            if installedOnDisk {
                group.hint = "Ollama is installed but its API is not answering. Start Ollama to manage models here."
            }
            return group
        }
        group.isServerLive = true

        var running: [String: Int64] = [:]
        if let ps = await getJSON(ollamaBase.appendingPathComponent("api/ps")),
           let loaded = ps["models"] as? [[String: Any]] {
            for entry in loaded {
                guard let name = entry["name"] as? String else { continue }
                running[name] = (entry["size"] as? NSNumber)?.int64Value ?? 0
            }
        }

        group.models = installed.compactMap { entry in
            guard let name = entry["name"] as? String else { return nil }
            let size = (entry["size"] as? NSNumber)?.int64Value
            let details = entry["details"] as? [String: Any] ?? [:]
            var facts: [String] = []
            if let size, size > 0 { facts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)) }
            if let quant = details["quantization_level"] as? String, !quant.isEmpty { facts.append(quant) }
            if let params = details["parameter_size"] as? String, !params.isEmpty { facts.append(params) }
            if let family = details["family"] as? String, !family.isEmpty { facts.append(family) }

            return LocalModel(
                id: "ollama:\(name)",
                runtime: .ollama,
                name: name,
                facts: facts,
                bytes: size,
                loaded: running[name] != nil,
                residentBytes: running[name],
                control: .loadAndUnload,
                reference: name
            )
        }
        if group.models.isEmpty {
            group.hint = "Ollama is running and has no models installed."
        }
        return group
    }

    private func loadInOllama(_ model: LocalModel) async {
        // A model is loaded by asking for one token from it. `keep_alive` is what
        // decides whether it stays: the runtime unloads it on its own afterwards.
        let status = await postJSON(
            ollamaBase.appendingPathComponent("api/generate"),
            ["model": model.reference ?? model.name, "prompt": " ", "stream": false, "keep_alive": "10m", "options": ["num_predict": 1]]
        )
        if status != 200 { problem = "Ollama did not confirm loading \(model.name) (HTTP \(status.map(String.init) ?? "no response"))." }
    }

    private func unloadFromOllama(_ model: LocalModel) async {
        // `keep_alive: 0` is the documented way to take a model out of memory
        // without unloading every other model the reader is using.
        let status = await postJSON(
            ollamaBase.appendingPathComponent("api/generate"),
            ["model": model.reference ?? model.name, "prompt": "", "stream": false, "keep_alive": 0]
        )
        if status != 200 { problem = "Ollama did not confirm unloading \(model.name) (HTTP \(status.map(String.init) ?? "no response"))." }
    }

    // MARK: LM Studio

    private var lmStudioCLI: String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for path in ["\(home)/.lmstudio/bin/lms", "/opt/homebrew/bin/lms", "/usr/local/bin/lms"]
        where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    /// What LM Studio has on disk, and what it has in memory if it is running.
    ///
    /// Deliberately no `lms ls`: that command *wakes the app*, waits for it, and
    /// can sit there forever when it is closed — which is both a hang and a side
    /// effect this screen has no business causing while reading. The store is a
    /// folder, so it is read as one; the REST surface answers only when the app is
    /// already up, so it is asked only then.
    private func readLMStudio() async -> ModelGroup {
        var group = ModelGroup(runtime: .lmStudio)
        group.port = 1234

        var loaded: [String: Int64] = [:]
        var isRunning = false
        if let answer = await getJSON(lmStudioBase.appendingPathComponent("api/v0/models")),
           let list = answer["data"] as? [[String: Any]] {
            isRunning = true
            for entry in list where (entry["state"] as? String) == "loaded" {
                guard let id = entry["id"] as? String else { continue }
                loaded[id] = 0
            }
        }
        group.isServerLive = isRunning

        let onDisk = await Task.detached(priority: .utility) { Self.scanLMStudioStore() }.value

        let canControl = isRunning && lmStudioCLI != nil
        var models: [LocalModel] = onDisk.map { entry in
            // Use the runtime identifier for unload, not the local file path.
            // A vague substring match can otherwise mark the wrong quantization loaded.
            let matches = loaded.keys.filter { id in
                id == entry.name || id == entry.path
                    || URL(fileURLWithPath: id).lastPathComponent == URL(fileURLWithPath: entry.path).lastPathComponent
            }
            // Ambiguous local names are not a safe identity for unloading.
            let loadedID = matches.count == 1 ? matches[0] : nil
            let isLoaded = loadedID != nil
            return LocalModel(
                id: "lmstudio:\(entry.path)",
                runtime: .lmStudio,
                name: entry.name,
                facts: entry.facts,
                bytes: entry.bytes,
                loaded: isLoaded,
                control: canControl ? .loadAndUnload : .none,
                reference: loadedID ?? entry.path,
                note: !isRunning ? "LM Studio is not running. Housekeeping will not wake it without asking." : (!canControl ? "The LM Studio CLI (lms) is unavailable, so load/unload controls are disabled." : nil)
            )
        }

        // A loaded model the file list did not match still belongs on screen,
        // because it is holding memory right now.
        for id in loaded.keys where !models.contains(where: { $0.name == id || $0.reference == id }) {
            models.insert(LocalModel(
                id: "lmstudio:\(id)",
                runtime: .lmStudio,
                name: id,
                facts: ["in memory"],
                loaded: true,
                control: canControl ? .unloadOnly : .none,
                reference: id
            ), at: 0)
        }

        group.models = models.sorted { ($0.bytes ?? 0) > ($1.bytes ?? 0) }
        if isRunning && !canControl {
            group.hint = "LM Studio is responding, but its lms command is not installed or not executable. The runtime must provide a working CLI before Housekeeping can manage its models."
        }
        if models.isEmpty {
            group.hint = FileManager.default.fileExists(atPath: Self.lmStudioStore.path)
                ? "LM Studio is installed and has no models."
                : "LM Studio is not installed on this Mac."
        }
        return group
    }

    nonisolated private static var lmStudioStore: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".lmstudio/models", isDirectory: true)
    }

    private struct StoreEntry {
        let name: String
        let path: String
        let bytes: Int64
        let facts: [String]
    }

    /// Walks LM Studio's own store, which is laid out as
    /// `publisher/model/quantisation/file.gguf` — so the folder names say what the
    /// file is without opening it. Sharded MLX weights are one model per folder and
    /// are added up rather than listed shard by shard.
    nonisolated private static func scanLMStudioStore() -> [StoreEntry] {
        let manager = FileManager.default
        let root = lmStudioStore
        guard let enumerator = manager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .totalFileAllocatedSizeKey],
            options: [.skipsHiddenFiles],
            errorHandler: nil
        ) else { return [] }

        var entries: [StoreEntry] = []
        var shards: [String: (bytes: Int64, count: Int)] = [:]

        for case let file as URL in enumerator {
            // Four levels of folder plus the file: deeper than this is not a model.
            let depth = file.pathComponents.count - root.pathComponents.count
            if depth > 6 { enumerator.skipDescendants(); continue }

            let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .totalFileAllocatedSizeKey])
            guard values?.isRegularFile == true else { continue }
            let size = Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)

            let name = file.lastPathComponent.lowercased()
            if name.hasSuffix(".gguf") {
                let folder = file.deletingLastPathComponent()
                entries.append(StoreEntry(
                    name: file.deletingPathExtension().lastPathComponent,
                    path: file.path,
                    bytes: size,
                    facts: [folder.lastPathComponent, folder.deletingLastPathComponent().lastPathComponent]
                        .filter { !$0.isEmpty }
                ))
            } else if name.hasSuffix(".safetensors") {
                let folder = file.deletingLastPathComponent()
                var current = shards[folder.path] ?? (0, 0)
                current.bytes += size
                current.count += 1
                shards[folder.path] = current
            }
        }

        for (path, total) in shards {
            let folder = URL(fileURLWithPath: path)
            entries.append(StoreEntry(
                name: folder.lastPathComponent,
                path: path,
                bytes: total.bytes,
                facts: [total.count == 1 ? "1 file" : "\(total.count) files", "MLX"]
            ))
        }
        return entries
    }

    private func loadInLMStudio(_ model: LocalModel) async {
        guard let cli = lmStudioCLI else {
            problem = "LM Studio’s lms command is not installed. Open LM Studio to install its CLI integration."
            return
        }
        if await run(cli, ["load", model.reference ?? model.name, "--yes"], timeout: 120) == nil {
            problem = "LM Studio did not confirm loading \(model.name). Check the LM Studio app for an error."
        }
    }

    private func unloadFromLMStudio(_ model: LocalModel) async {
        guard let cli = lmStudioCLI else {
            problem = "LM Studio’s lms command is not installed. Unload the model inside LM Studio."
            return
        }
        guard let reference = model.reference else { return }
        // Never unload *all* models as a fallback for a failed targeted unload.
        if await run(cli, ["unload", reference], timeout: 30) == nil {
            problem = "LM Studio did not confirm unloading \(model.name). Other models were left alone."
        }
    }

    // MARK: The housekeeper's own model

    private func readHousekeeper() async -> ModelGroup {
        var group = ModelGroup(runtime: .housekeeper)
        let weights = HousekeeperWeights.shared
        let server = Housekeeper.shared.server
        let loadedPath = server.loadedModelPath
        let port = server.state.port

        group.models = weights.storedFiles
            .filter { !$0.url.lastPathComponent.hasSuffix(".partial") }
            .sorted { $0.bytes > $1.bytes }
            .map { file in
                let isLoaded = loadedPath == file.url.standardizedFileURL.path
                let eval = Self.evaluateNecessity(
                    runtime: .housekeeper,
                    name: file.url.deletingPathExtension().lastPathComponent,
                    path: file.url.path,
                    bytes: file.bytes,
                    isLoaded: isLoaded,
                    isCurrentMLX: false
                )
                return LocalModel(
                    id: "housekeeper:\(file.url.lastPathComponent)",
                    runtime: .housekeeper,
                    name: file.url.deletingPathExtension().lastPathComponent,
                    facts: [file.sizeLabel],
                    bytes: file.bytes,
                    loaded: isLoaded,
                    control: LlamaServer.isAvailable ? .loadAndUnload : .none,
                    reference: file.url.path,
                    note: isLoaded ? "This exact model is running on port \(port!)." : "Stored on disk, not currently running.",
                    necessity: eval.status,
                    intersections: eval.intersections,
                    intersectionExplanation: eval.explanation
                )
            }

        if group.models.isEmpty {
            group.hint = "No weights are downloaded. The Housekeeper screen (⌘K) offers them."
        }
        return group
    }

    // MARK: Hermes

    private func readHermes() async -> ModelGroup {
        var group = ModelGroup(runtime: .hermes)
        group.port = 18434
        guard let answer = await getJSON(hermesBase.appendingPathComponent("v1/models")),
              let list = answer["data"] as? [[String: Any]], !list.isEmpty else {
            return group
        }
        group.isServerLive = true

        let serverMetrics = await getJSON(hermesBase.appendingPathComponent("v1/metrics"))
        let latestMetrics = serverMetrics?["latest"] as? [String: Any]
        let peakMemoryGB = (latestMetrics?["peak_memory_gb"] as? NSNumber)?.doubleValue
        let residentBytes = peakMemoryGB != nil ? Int64(peakMemoryGB! * 1_073_741_824) : nil

        group.hint = "Hermes local server is active on port 18434. Models can be loaded into memory or unloaded on demand."
        group.models = list.compactMap { (entry: [String: Any]) -> LocalModel? in
            guard let id = entry["id"] as? String else { return nil }
            let isLoaded = (entry["loaded"] as? Bool) == true
            let eval = Self.evaluateNecessity(
                runtime: .hermes,
                name: id,
                path: nil,
                bytes: nil,
                isLoaded: isLoaded,
                isCurrentMLX: false
            )
            var facts: [String] = []
            if isLoaded {
                facts.append("IN MEMORY (port 18434)")
                if let residentBytes {
                    facts.append(ByteCountFormatter.string(fromByteCount: residentBytes, countStyle: .memory))
                }
            } else {
                facts.append("served on port 18434")
            }
            return LocalModel(
                id: "hermes:\(id)",
                runtime: .hermes,
                name: id.replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".mlx-lm/models").path + "/", with: ""),
                facts: facts,
                loaded: isLoaded,
                residentBytes: isLoaded ? residentBytes : nil,
                control: .loadAndUnload,
                reference: id,
                note: isLoaded ? "Currently resident in memory on port 18434. Click Unload to release RAM." : "Available on local Hermes server. Click Load to warm it into memory.",
                necessity: eval.status,
                intersections: eval.intersections,
                intersectionExplanation: eval.explanation
            )
        }
        return group
    }

    private func unloadHermes() async {
        // Only surface an error if the server is reachable and rejects /unload;
        // if it is already offline, nothing is resident in RAM.
        if let status = await postJSON(hermesBase.appendingPathComponent("unload"), [:]),
           status != 200 {
            problem = "MLX server did not confirm unloading (HTTP \(status))."
        }
    }

    private func isMLXServerReachable() async -> Bool {
        if await getJSON(hermesBase.appendingPathComponent("v1/models")) != nil {
            return true
        }
        return await getJSON(hermesBase.appendingPathComponent("v1/metrics")) != nil
    }

    private func ensureMLXServerRunning() async -> Bool {
        if await isMLXServerReachable() {
            return true
        }

        let domain = "gui/\(getuid())"
        let label = "com.morad.mlx-vlm-server"
        let plistPath = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist").path

        if await run("/bin/launchctl", ["print", "\(domain)/\(label)"], timeout: 10) == nil {
            guard FileManager.default.fileExists(atPath: plistPath) else {
                problem = "Local MLX server is not running and \(plistPath) was not found."
                return false
            }
            _ = await run("/bin/launchctl", ["bootstrap", domain, plistPath], timeout: 15)
        }

        _ = await run("/bin/launchctl", ["kickstart", "-k", "\(domain)/\(label)"], timeout: 15)

        // Python + MLX + FastAPI cold boot takes a few seconds; poll until ready.
        for _ in 0..<40 {
            if await isMLXServerReachable() {
                return true
            }
            try? await Task.sleep(for: .milliseconds(500))
        }

        problem = "Local MLX server on port 18434 did not respond in time after starting."
        return false
    }

    private func warmupMLX(target: String) async -> Int? {
        let payload: [String: Any] = [
            "model": target,
            "messages": [["role": "user", "content": "hi"]],
            "max_tokens": 1
        ]
        if let status = await postJSON(hermesBase.appendingPathComponent("v1/chat/completions"), payload),
           status == 200 {
            return status
        }
        return await postJSON(hermesBase.appendingPathComponent("chat/completions"), payload)
    }

    private func loadInMLX(_ model: LocalModel) async {
        // Unload any current model from RAM first if the server is already up.
        if await isMLXServerReachable() {
            await unloadHermes()
            guard problem == nil else { return }
        }

        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let currentLink = home + "/.mlx-lm/models/current"

        if let path = model.path, FileManager.default.fileExists(atPath: path) {
            try? FileManager.default.removeItem(atPath: currentLink)
            try? FileManager.default.createSymbolicLink(atPath: currentLink, withDestinationPath: path)
        }

        guard await ensureMLXServerRunning() else { return }

        let target = model.path ?? currentLink
        var status = await warmupMLX(target: target)
        if status != 200, target != currentLink {
            status = await warmupMLX(target: currentLink)
        }
        if status != 200 {
            problem = "MLX server failed to load \(model.name) (\(status.map { "HTTP \($0)" } ?? "no response"))."
        }
    }

    private func loadInHermes(_ model: LocalModel) async {
        if await isMLXServerReachable() {
            await unloadHermes()
            guard problem == nil else { return }
        } else {
            guard await ensureMLXServerRunning() else { return }
        }

        let target = model.reference ?? model.name
        let status = await warmupMLX(target: target)
        if status != 200 {
            problem = "Hermes MLX server failed to load \(model.name) (\(status.map { "HTTP \($0)" } ?? "no response"))."
        }
    }

    // MARK: Hugging Face cache

    private func readHuggingFace() async -> ModelGroup {
        var group = ModelGroup(runtime: .huggingFace)
        let root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/huggingface/hub", isDirectory: true)

        let folders = await Task.detached(priority: .utility) { () -> [(String, Int64)] in
            let manager = FileManager.default
            guard let entries = try? manager.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { return [] }

            return entries
                .filter { $0.lastPathComponent.hasPrefix("models--") }
                .map { url in (url.lastPathComponent, Self.directorySize(url)) }
                .filter { $0.1 > 0 }
                .sorted { $0.1 > $1.1 }
        }.value

        group.models = folders.map { name, bytes in
            let readable = name
                .replacingOccurrences(of: "models--", with: "")
                .replacingOccurrences(of: "--", with: "/")
            let eval = Self.evaluateNecessity(
                runtime: .huggingFace,
                name: readable,
                path: nil,
                bytes: bytes,
                isLoaded: false,
                isCurrentMLX: false
            )
            return LocalModel(
                id: "hf:\(name)",
                runtime: .huggingFace,
                name: readable,
                facts: [ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)],
                bytes: bytes,
                control: .none,
                necessity: eval.status,
                intersections: eval.intersections,
                intersectionExplanation: eval.explanation
            )
        }
        if group.models.isEmpty {
            group.hint = "Nothing has been downloaded into the Hugging Face cache."
        }
        return group
    }

    // MARK: - Necessity & Intersections Engine

    static func evaluateNecessity(
        runtime: ModelRuntime,
        name: String,
        path: String?,
        bytes: Int64?,
        isLoaded: Bool,
        isCurrentMLX: Bool
    ) -> (status: NecessityStatus, intersections: [String], explanation: String) {
        let lower = (name + " " + (path ?? "")).lowercased()

        // 1. Draw Things / FLUX.2
        if runtime == .drawThings || lower.contains("draw-things") || lower.contains("flux_2") || lower.contains("flux") {
            return (
                status: .necessary,
                intersections: ["Jeopardy (generate_image.sh)", "Agent Skill (generate-image)", "draw-things-cli"],
                explanation: "Actively used as the local offline image generation engine by Jeopardy (generate_image.sh) and the universal 'generate-image' agent skill. Essential to retain."
            )
        }

        // 2. Qwen & Inkling MLX Models
        if lower.contains("qwen") || lower.contains("inkling") || lower.contains("heretic") {
            let activeNote = isCurrentMLX ? " (Active Default)" : ""
            return (
                status: .necessary,
                intersections: ["oMLX.app (:8000)", "Hermes Desktop"],
                explanation: "Primary local MLX model\(activeNote) served by oMLX.app on port 8000 and wired into Hermes Desktop."
            )
        }

        // 3. Speech-to-text: Whisper
        if lower.contains("whisper") {
            return (
                status: .necessary,
                intersections: ["VoiceStudio.app (mlx-whisper / faster-whisper)", "mlx_whisper CLI", "DeepSeek Harness"],
                explanation: "Core speech-to-text model for VoiceStudio and local transcription workflows."
            )
        }

        // 4. Speech-to-text: SenseVoice & Silero
        if lower.contains("sensevoice") || lower.contains("silero") {
            return (
                status: .necessary,
                intersections: ["DeepSeek Harness.app (Live Dictation / Mic)"],
                explanation: "DeepSeek Harness microphone input and speech-to-text engine. Removing this breaks the in-app dictation mic."
            )
        }

        // 5. Voice Synthesis: Fish Speech
        if lower.contains("fish-speech") || lower.contains("fishaudio") {
            return (
                status: .necessary,
                intersections: ["VoiceStudio.app (fish-clone engine via mlx-speech)"],
                explanation: "Local voice cloning and audio synthesis engine utilized by VoiceStudio."
            )
        }

        // 6. Vision: Apple Depth Pro
        if lower.contains("depth-pro") || lower.contains("depth_pro") {
            return (
                status: .necessary,
                intersections: ["Madavi Project (depth.py)"],
                explanation: "Metric depth field estimation engine utilized by the Madavi project."
            )
        }

        // 7. Speech-to-text: Parakeet
        if lower.contains("parakeet") {
            return (
                status: .optional,
                intersections: ["VoiceStudio.app (High-Speed English ASR)"],
                explanation: "Ultra-fast English transcription model; optional high-speed alternative to Whisper."
            )
        }

        // 8. Voice Synthesis: OmniVoice / MOSS TTS
        if lower.contains("omnivoice") || lower.contains("moss-tts") {
            return (
                status: .optional,
                intersections: ["VoiceStudio.app (CPU TTS Clone)"],
                explanation: "Standalone voice synthesis runtime. Available when CPU-based voice cloning is requested."
            )
        }

        // 9. Translation: NLLB-200
        if lower.contains("nllb") {
            return (
                status: .optional,
                intersections: ["Local Persian↔English Translation Tools"],
                explanation: "Offline translation model for Persian↔English when internet connectivity is unavailable."
            )
        }

        // 10. ComfyUI
        if runtime == .comfyUI || lower.contains("comfyui") {
            return (
                status: .extra,
                intersections: ["None (No Active Workflows)"],
                explanation: "No image generation checkpoints found in ComfyUI models directory. Redundant with native Draw Things engine; safe to clean to reclaim space."
            )
        }

        // 11. LM Studio
        if runtime == .lmStudio || lower.contains("lmstudio") {
            let appExists = FileManager.default.fileExists(atPath: "/Applications/LM Studio.app")
                || FileManager.default.fileExists(atPath: FileManager.default.homeDirectoryForCurrentUser.path + "/Applications/LM Studio.app")
            if !appExists {
                return (
                    status: .extra,
                    intersections: ["None (App uninstalled)"],
                    explanation: "LM Studio.app is uninstalled from /Applications. Leftover ~/.lmstudio data contains orphaned backends and caches."
                )
            } else {
                return (
                    status: .optional,
                    intersections: ["LM Studio.app"],
                    explanation: "Model installed inside LM Studio's store."
                )
            }
        }

        // 12. Ollama
        if runtime == .ollama || lower.contains("ollama") {
            return (
                status: .optional,
                intersections: ["Ollama Service (:11434)"],
                explanation: "Available for on-demand local inference when Ollama service is running."
            )
        }

        // 13. Hugging Face Cache
        if runtime == .huggingFace || lower.contains("huggingface") {
            return (
                status: .optional,
                intersections: ["Hugging Face Download Cache"],
                explanation: "Cached model weights downloaded from Hugging Face hub. Can be purged or re-downloaded."
            )
        }

        // Fallback
        if isLoaded {
            return (
                status: .necessary,
                intersections: ["Active Running Process"],
                explanation: "Currently loaded into system memory."
            )
        }

        return (
            status: .optional,
            intersections: ["Local Standalone Storage"],
            explanation: "Installed locally on disk."
        )
    }

    func moveToTrash(_ model: LocalModel) async {
        guard let path = model.path, !path.isEmpty else { return }
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: url.path) else { return }

        busy = model.id
        problem = nil
        note = "Moving \(model.name) to the Trash…"

        do {
            var trashedURL: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &trashedURL)
            note = "Moved \(model.name) to the Trash."
            await read()
        } catch {
            problem = "Could not move \(model.name) to the Trash: \(error.localizedDescription)"
        }
        busy = nil
        note = nil
    }

    nonisolated private static func fileOrDirectorySize(_ url: URL) -> Int64 {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if isDir.boolValue {
            return directorySize(url)
        } else {
            var total: Int64 = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            let tensordata = URL(fileURLWithPath: url.path + "-tensordata")
            if FileManager.default.fileExists(atPath: tensordata.path) {
                let tensorSize = (try? tensordata.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
                total += tensorSize
            }
            return total
        }
    }

    nonisolated private static func directorySize(_ url: URL) -> Int64 {
        let manager = FileManager.default
        guard let enumerator = manager.enumerator(
            at: url,
            includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey],
            options: [.skipsHiddenFiles],
            errorHandler: nil
        ) else { return 0 }

        var total: Int64 = 0
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey])
            let size = values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0
            total += Int64(size)
        }
        return total
    }

    // MARK: Loading and unloading

    /// What stands between a model and being loaded, in the app's own words. Nil
    /// means there is room. The multiplication is deliberate: a model's file size is
    /// not the memory it holds — the context window and the runtime's own buffers
    /// sit on top of it.
    func refusal(for model: LocalModel) -> String? {
        guard !model.loaded, model.control != .none else { return nil }
        guard let bytes = model.bytes, bytes > 0 else { return nil }
        let needed = UInt64(Double(bytes) * 1.15) + 700_000_000
        guard needed > memory.free else { return nil }

        let need = ByteCountFormatter.string(fromByteCount: Int64(needed), countStyle: .memory)
        let free = ByteCountFormatter.string(fromByteCount: Int64(memory.free), countStyle: .memory)
        return "This one needs about \(need) and \(free) is free. Something has to be unloaded first — \(model.name) is not worth the crash."
    }

    func load(_ model: LocalModel) async {
        if model.runtime == .mlx, let reason = HardwareProfile.mlxUnavailableReason {
            problem = reason
            return
        }
        guard busy == nil, !model.loaded, model.control == .loadAndUnload else { return }
        if let refusal = refusal(for: model) {
            problem = refusal
            return
        }
        busy = model.id
        problem = nil
        note = "Loading \(model.name)…"

        switch model.runtime {
        case .omlx: await loadInOMLX(model)
        case .museInference: await loadInMuseInference(model)
        case .mlx: await loadInMLX(model)
        case .hermes: await loadInHermes(model)
        case .ollama: await loadInOllama(model)
        case .lmStudio: await loadInLMStudio(model)
        case .housekeeper:
            if let reference = model.reference, LlamaServer.isAvailable {
                let server = Housekeeper.shared.server
                server.start(model: URL(fileURLWithPath: reference))
                // start() launches asynchronously. Wait for actual /health readiness
                // before refreshing inventory; otherwise every cold load looks failed.
                for _ in 0..<360 {
                    if case .ready = server.state { break }
                    if case .failed(let reason) = server.state {
                        problem = reason
                        break
                    }
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
        case .huggingFace, .drawThings, .comfyUI: break
        }

        busy = nil
        note = nil
        await read()
        if problem == nil, let fresh = self.model(model.id), !fresh.loaded {
            problem = "\(model.name) did not load. \(model.runtime.title) did not report it as running afterwards."
        }
    }

    func unload(_ model: LocalModel) async {
        guard busy == nil, model.loaded || model.control == .unloadOnly else { return }
        busy = model.id
        problem = nil
        note = "Unloading \(model.name)…"

        switch model.runtime {
        case .omlx: await unloadFromOMLX(model)
        case .museInference: await unloadFromMuseInference(model)
        case .mlx, .hermes: await unloadHermes()
        case .ollama: await unloadFromOllama(model)
        case .lmStudio: await unloadFromLMStudio(model)
        case .housekeeper:
            let server = Housekeeper.shared.server
            server.stop()
            for _ in 0..<40 {
                if case .idle = server.state { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            if case .idle = server.state {
                // Model memory was released by the actual child exit.
            } else {
                problem = "The Housekeeper runtime has not confirmed that it stopped yet. Check again before loading another large model."
            }
        case .huggingFace, .drawThings, .comfyUI: break
        }

        busy = nil
        note = nil
        await read()
        if problem == nil, let fresh = self.model(model.id), fresh.loaded {
            problem = "\(model.name) still reports itself as loaded. \(model.runtime.title) may be keeping it for another request."
        }
    }

    /// Every loaded model, one at a time — the "make room" button, for a reader who
    /// does not want to hunt for whichever row is holding the memory.
    func freeEverything() async {
        guard busy == nil else { return }
        let loaded = groups.flatMap { $0.models }.filter { $0.loaded }
        for model in loaded {
            await unload(model)
        }
    }

    func model(_ id: String) -> LocalModel? {
        groups.flatMap { $0.models }.first { $0.id == id }
    }

    // MARK: Talking to the machine

    private func getJSON(_ url: URL, bearerToken: String? = nil) async -> [String: Any]? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 2
        request.httpMethod = "GET"
        if let bearerToken, !bearerToken.isEmpty {
            request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }
        guard let (data, response) = try? await PrivateModelTransport.session.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return object
    }

    @discardableResult
    private func postJSON(_ url: URL, _ body: [String: Any], bearerToken: String? = nil) async -> Int? {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let bearerToken, !bearerToken.isEmpty {
            request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }
        // A load can take a while on a large model; a refusal comes back at once.
        request.timeoutInterval = 120
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (_, response) = try? await PrivateModelTransport.session.data(for: request),
              let http = response as? HTTPURLResponse else { return nil }
        return http.statusCode
    }

    /// Runs a command-line tool and returns its output, or nil if it failed. The
    /// timeout exists because a runtime that hangs must not hang the screen with it.
    private func run(_ launchPath: String, _ arguments: [String], timeout: TimeInterval = 90) async -> String? {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: launchPath)
            process.arguments = arguments
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = Pipe()
            let gate = CompletionGate()

            process.terminationHandler = { finishedProcess in
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                let text = String(data: data, encoding: .utf8) ?? ""
                guard gate.claim() else { return }
                continuation.resume(returning: finishedProcess.terminationStatus == 0 ? text : nil)
            }

            do {
                try process.run()
            } catch {
                if gate.claim() { continuation.resume(returning: nil) }
                return
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
                if process.isRunning { process.terminate() }
                if gate.claim() { continuation.resume(returning: nil) }
            }
        }
    }
}

/// A continuation may only be resumed once, and a process can finish at the same
/// moment its timeout fires. This decides which of the two gets to answer.
private final class CompletionGate: @unchecked Sendable {
    private var used = false
    private let lock = NSLock()

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if used { return false }
        used = true
        return true
    }
}
