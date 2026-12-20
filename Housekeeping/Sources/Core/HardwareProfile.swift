// Housekeeping — what kind of Mac this is
//
// The app is one universal binary, so the same build runs on an M-series laptop
// and on an Intel desktop. Some features are not merely slower on one of them,
// they do not exist: MLX is Apple-silicon only, and Metal offload in llama.cpp
// has no Intel backend. Asking an Intel Mac to use either is not a slow path,
// it is a download followed by a failure — which is exactly what it used to do.
//
// One place answers the question, so no screen has to guess.

import Foundation

struct ModelMemory {
    var total: UInt64 = 0
    var used: UInt64 = 0

    var free: UInt64 { total > used ? total - used : 0 }
    var freeFraction: Double { total > 0 ? Double(free) / Double(total) : 0 }

    static func read() -> ModelMemory {
        var memory = ModelMemory()
        memory.total = ProcessInfo.processInfo.physicalMemory

        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride
        )
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return memory }

        // The same three figures the menu bar panel reads: what apps are using,
        // what cannot be paged out, and what the compressor is holding. Free is
        // what is left of the whole.
        let page = UInt64(vm_kernel_page_size)
        let used = (UInt64(stats.active_count) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
        memory.used = min(used, memory.total)
        return memory
    }
}

enum HardwareProfile {

    /// True on M1/M2/M3/M4 and later. False on every Intel Mac, and also false
    /// if the app is ever run through Rosetta, where the safe answer is the CPU.
    static let isAppleSilicon: Bool = {
        var info = utsname()
        guard uname(&info) == 0 else { return false }
        let machine = withUnsafeBytes(of: &info.machine) { raw -> String in
            let bytes = raw.prefix { $0 != 0 }
            return String(decoding: bytes, as: UTF8.self)
        }
        return machine == "arm64"
    }()

    static var isIntel: Bool { !isAppleSilicon }

    /// Compiler/mach architecture name (`arm64` or `x86_64`).
    static var archName: String {
        isAppleSilicon ? "arm64" : "x86_64"
    }

    /// Plain words for the screen. "Intel" is the word a reader recognises;
    /// "x86_64" is the word a compiler recognises.
    static var kind: String {
        isAppleSilicon ? "Apple silicon" : "Intel"
    }

    /// Friendly full label for settings and setup screens.
    static var displayLabel: String {
        isAppleSilicon ? "Apple Silicon (arm64)" : "Intel Mac (x86_64)"
    }

    /// The Homebrew prefix for this Mac's native architecture.
    static var preferredHomebrewPrefix: String {
        isAppleSilicon ? "/opt/homebrew" : "/usr/local"
    }

    /// Homebrew bin/sbin folders ordered so this Mac's native architecture is
    /// always found first (preventing an Intel Mac from picking up a migrated
    /// Apple-Silicon-only `/opt/homebrew/bin` binary).
    static var orderedHomebrewBinPaths: [String] {
        if isAppleSilicon {
            return ["/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin", "/usr/local/sbin"]
        }
        return ["/usr/local/bin", "/usr/local/sbin", "/opt/homebrew/bin", "/opt/homebrew/sbin"]
    }

    /// Housekeeper ships a universal (Intel + Apple Silicon) `ffmpeg` and
    /// `ffprobe` inside its Bookbind runtime. MediaDock and other tools can
    /// fall back to it automatically without needing Homebrew installed first.
    static var bundledUniversalBinPath: String? {
        guard let url = Bundle.main.resourceURL?
            .appendingPathComponent("Bookbind", isDirectory: true)
            .appendingPathComponent("bin", isDirectory: true) else {
            return nil
        }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            return url.path
        }
        return nil
    }

    /// Checks whether a Mach-O executable or script can actually run on this Mac.
    /// Returns `false` when an Intel Mac encounters an `arm64`-only binary
    /// (e.g. copied over from an Apple Silicon Mac in `/opt/homebrew/bin`),
    /// which would otherwise fail with "Bad CPU type in executable".
    static func isExecutableCompatibleWithCurrentArch(_ path: String) -> Bool {
        architectureMismatchDetail(for: path) == nil
    }

    /// Returns a plain-language reason if an executable cannot run on this Mac's
    /// CPU, or `nil` when it is compatible (script, universal binary, or matching slice).
    static func architectureMismatchDetail(for path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let header = handle.readData(ofLength: 8)
        guard header.count >= 8 else { return nil }

        // Scripts (#!) are executed by their interpreter.
        if header[0] == 0x23 && header[1] == 0x21 { return nil }

        let magic = header.withUnsafeBytes { $0.load(as: UInt32.self) }
        // Universal (fat) binaries contain multiple slices (usually arm64 + x86_64).
        if magic == 0xBEBAFECA || magic == 0xCAFEBABE || magic == 0xBFBAFECA || magic == 0xCAFEBABF {
            return nil
        }
        // 64-bit Mach-O little-endian (MH_MAGIC_64 = 0xFEEDFACF).
        if magic == 0xFEEDFACF {
            let cpuType = header.withUnsafeBytes { $0.load(fromByteOffset: 4, as: UInt32.self) }
            let cpuTypeArm64: UInt32 = 0x0100000C
            if isIntel && cpuType == cpuTypeArm64 {
                return "Apple Silicon only (arm64) — cannot run on this Intel Mac."
            }
        }
        return nil
    }

    /// How Housekeeper's own model should be run here.
    static var localModelAdvice: String {
        if isAppleSilicon {
            return "Runs on this Mac's graphics chip, which is fast for small models."
        }
        return "This Intel Mac runs the model on its processor. It works — it is just slower, so pick the smallest model and expect a short wait for the first answer."
    }

    /// Why a runtime cannot be offered at all, or nil when it can.
    static var mlxUnavailableReason: String? {
        isAppleSilicon ? nil :
            "MLX is Apple-silicon only. It cannot load on this Intel Mac. Housekeeper's own model (the Qwen/Gemma GGUF choices in Settings) does run here, on the processor."
    }

    /// Total installed RAM in gigabytes (rounded to nearest GB).
    static var physicalMemoryGB: Int {
        max(1, Int((Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0).rounded()))
    }

    /// Best starter local AI model tag sized to this Mac's chip and RAM.
    static var recommendedLocalModelTag: String {
        let gb = physicalMemoryGB
        if isIntel {
            // Intel Macs run GGUF on CPU, so keep the starter fast and responsive.
            if gb >= 32 { return "qwen2.5:7b" }
            if gb >= 16 { return "qwen2.5:3b" }
            return "qwen2.5:1.5b"
        } else {
            if gb >= 32 { return "qwen2.5:14b" }
            if gb >= 16 { return "qwen2.5:7b" }
            return "qwen2.5:3b"
        }
    }

    /// Plain-language runtime recommendation for this Mac.
    static var recommendedLocalRuntimeLabel: String {
        isAppleSilicon ? "oMLX / Apple Silicon MLX (or Ollama / LM Studio)" : "Ollama or LM Studio (GGUF — CPU mode)"
    }

    /// Path to oMLX.app if installed.
    static var omlxAppPath: String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for candidate in ["/Applications/oMLX.app", "\(home)/Applications/oMLX.app"] {
            if FileManager.default.fileExists(atPath: candidate) { return candidate }
        }
        return nil
    }

    /// Whether oMLX (native Apple Silicon MLX server) is installed or configured on this Mac.
    static var isOMLXInstalled: Bool {
        guard isAppleSilicon else { return false }
        if omlxAppPath != nil { return true }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return FileManager.default.fileExists(atPath: "\(home)/.omlx/settings.json")
            || FileManager.default.fileExists(atPath: "\(home)/.omlx/models")
    }

    /// Whether LM Studio is installed on this Mac.
    static var isLMStudioInstalled: Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return FileManager.default.fileExists(atPath: "/Applications/LM Studio.app")
            || FileManager.default.fileExists(atPath: "\(home)/Applications/LM Studio.app")
    }

    /// Whether any MLX runtime or local MLX model store exists on Apple Silicon.
    static var isMLXInstalled: Bool {
        guard isAppleSilicon else { return false }
        if isOMLXInstalled { return true }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if let entries = try? FileManager.default.contentsOfDirectory(atPath: "\(home)/.mlx-lm/models"),
           entries.contains(where: { !$0.hasPrefix(".") && $0 != "current" }) {
            return true
        }
        return false
    }

    /// Whether `ollama` is already installed on a compatible architecture path.
    static var isOllamaInstalled: Bool {
        let candidates = orderedHomebrewBinPaths.map { "\($0)/ollama" } + ["/usr/local/bin/ollama", "/Applications/Ollama.app/Contents/Resources/ollama"]
        return candidates.contains { FileManager.default.isExecutableFile(atPath: $0) && isExecutableCompatibleWithCurrentArch($0) }
    }

    /// Human-readable list of local AI runtimes already installed on this Mac.
    static var installedLocalRuntimes: [String] {
        var found: [String] = []
        if isOMLXInstalled { found.append("oMLX (Apple Silicon MLX)") }
        else if isMLXInstalled { found.append("Apple Silicon MLX") }
        if isLMStudioInstalled { found.append("LM Studio") }
        if isOllamaInstalled { found.append("Ollama") }
        return found
    }

    /// One-click Terminal command to install Ollama and pull the right starter model for this Mac.
    static var localAIQuickSetupCommand: String {
        let prefix = preferredHomebrewPrefix
        let model = recommendedLocalModelTag
        return #"eval "$(\#(prefix)/bin/brew shellenv)" 2>/dev/null; (command -v ollama >/dev/null 2>&1 || brew install ollama) && (pgrep -x ollama >/dev/null 2>&1 || brew services start ollama 2>/dev/null || (ollama serve >/dev/null 2>&1 & sleep 2)) && ollama pull \#(model)"#
    }

    /// One-click Terminal command to pull the recommended starter model into Ollama.
    static var localAIPullRecommendedCommand: String {
        let prefix = preferredHomebrewPrefix
        let model = recommendedLocalModelTag
        return #"eval "$(\#(prefix)/bin/brew shellenv)" 2>/dev/null; ollama pull \#(model)"#
    }

    /// One-line Homebrew + tools setup command tailored to this Mac's chip.
    /// Zero pipx required: gamdl installs directly from Homebrew, and spotdl uses uv or a private MediaDock venv.
    static var mediaDockQuickSetupCommand: String {
        let prefix = preferredHomebrewPrefix
        return #"if ! [ -x \#(prefix)/bin/brew ]; then /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"; fi && eval "$(\#(prefix)/bin/brew shellenv)" && brew install yt-dlp deno ffmpeg gamdl && (command -v spotdl >/dev/null 2>&1 || [ -x "$HOME/Library/Application Support/MediaDock9/venv/spotdl/bin/spotdl" ] || (if command -v uv >/dev/null 2>&1; then uv tool install spotdl; else V="$HOME/Library/Application Support/MediaDock9/venv/spotdl"; mkdir -p "$(dirname "$V")" && python3 -m venv "$V" && "$V/bin/pip" install --upgrade spotdl; fi))"#
    }

    // MARK: - Mac AI & Agent Stack Advisor

    /// Exact hardware chip marketing string (e.g. "Apple M5 Pro" or "Intel Core i9").
    static let chipBrandName: String = {
        var size: Int = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        guard size > 0 else { return displayLabel }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0) == 0 else { return displayLabel }
        let raw = String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? displayLabel : raw
    }()

    /// Installed `mflux` CLI binary (native Apple Silicon MLX image generation).
    static var isMfluxInstalled: Bool {
        guard isAppleSilicon else { return false }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return FileManager.default.isExecutableFile(atPath: "\(home)/.local/bin/mflux-generate")
            || FileManager.default.isExecutableFile(atPath: "\(home)/.local/bin/mflux-generate-z-image-turbo")
    }

    /// Installed Draw Things macOS app.
    static var isDrawThingsInstalled: Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return FileManager.default.fileExists(atPath: "/Applications/Draw Things.app")
            || FileManager.default.fileExists(atPath: "\(home)/Applications/Draw Things.app")
    }

    /// Installed Open Computer Use (`ocu`) binary.
    static var isOCUInstalled: Bool {
        orderedHomebrewBinPaths.contains {
            FileManager.default.isExecutableFile(atPath: "\($0)/open-computer-use")
        }
    }

    /// Installed Cua Driver app.
    static var isCuaDriverInstalled: Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return FileManager.default.fileExists(atPath: "/Applications/CuaDriver.app/Contents/MacOS/cua-driver")
            || FileManager.default.isExecutableFile(atPath: "\(home)/.local/bin/cua-driver")
    }

    /// Installed AI coding/chat harnesses and whether computer control is wired.
    struct HarnessStatus: Identifiable, Equatable {
        let id: String
        let name: String
        let installed: Bool
        let hasComputerControl: Bool
    }

    static func detectInstalledHarnesses(homePath: String = FileManager.default.homeDirectoryForCurrentUser.path) -> [HarnessStatus] {
        let fm = FileManager.default

        let antigravityExists = fm.fileExists(atPath: "\(homePath)/.gemini/config")
        let antigravityMCP = (try? String(contentsOfFile: "\(homePath)/.gemini/config/mcp_config.json", encoding: .utf8)) ?? ""
        let antigravityHasCU = antigravityMCP.contains("cua-driver") || antigravityMCP.contains("open-computer-use")

        let dshPath = "\(homePath)/.dsh/profiles/desktop/cordis.patch.yml"
        let dshExists = fm.fileExists(atPath: "\(homePath)/.dsh")
        let dshPatch = (try? String(contentsOfFile: dshPath, encoding: .utf8)) ?? ""
        let dshHasCU = dshPatch.contains("cua-driver") || dshPatch.contains("open-computer-use")

        let hermesPath = "\(homePath)/.hermes/config.yaml"
        let hermesExists = fm.fileExists(atPath: "\(homePath)/.hermes")
        let hermesYaml = (try? String(contentsOfFile: hermesPath, encoding: .utf8)) ?? ""
        let hermesHasCU = hermesYaml.contains("open-computer-use") || hermesYaml.contains("cua-driver")

        let claudeExists = fm.fileExists(atPath: "\(homePath)/.claude")
        let codexExists = fm.fileExists(atPath: "\(homePath)/.codex")
        let codexHasCU = fm.fileExists(atPath: "\(homePath)/.codex/computer-use")

        return [
            HarnessStatus(id: "antigravity", name: "Antigravity (Gemini)", installed: antigravityExists, hasComputerControl: antigravityHasCU),
            HarnessStatus(id: "dsh", name: "DeepSeek Harness", installed: dshExists, hasComputerControl: dshHasCU),
            HarnessStatus(id: "hermes", name: "Hermes", installed: hermesExists, hasComputerControl: hermesHasCU),
            HarnessStatus(id: "codex", name: "Codex / ChatGPT", installed: codexExists, hasComputerControl: codexHasCU),
            HarnessStatus(id: "claude", name: "Claude Code", installed: claudeExists, hasComputerControl: false)
        ]
    }

    struct MacAIRecommendation: Equatable {
        let tierTitle: String
        let brainHeadline: String
        let brainDetail: String
        let imageHeadline: String
        let imageDetail: String
        let agentHeadline: String
        let agentDetail: String
        let concurrencyNote: String
        let mfluxSetupCommand: String
    }

    /// Pure hardware calculator for local AI models, image generation, and agents.
    static func recommendAIStack(
        chipName: String = chipBrandName,
        isAppleSilicon: Bool = isAppleSilicon,
        ramGB: Int = physicalMemoryGB,
        freeRAMGB: Int = max(1, Int(Double(ModelMemory.read().free) / 1_073_741_824.0))
    ) -> MacAIRecommendation {
        let mfluxCmd = #"export PATH="/opt/homebrew/bin:$HOME/.local/bin:$PATH" && uv tool install --python 3.13 mflux"#

        guard isAppleSilicon else {
            return MacAIRecommendation(
                tierTitle: "\(chipName) · \(ramGB) GB RAM (Intel CPU Mode)",
                brainHeadline: ramGB >= 32 ? "Ollama / LM Studio · Qwen 2.5 7B (GGUF)" : "Ollama / LM Studio · Qwen 2.5 1.5B–3B (GGUF)",
                brainDetail: "Intel Macs lack Apple MLX and Metal GPU acceleration for local LLMs. Keep local models small and use cloud agents for heavy coding.",
                imageHeadline: "Cloud Image Generators Only",
                imageDetail: "Skip local image models on Intel Mac — local diffusion runs slowly on CPU. Use Antigravity's built-in image generator or web tools.",
                agentHeadline: "Open Computer Use (ocu) + Cloud Harnesses",
                agentDetail: "Run cloud-backed harnesses (Antigravity, DeepSeek Harness, Hermes) with Open Computer Use for background app clicks.",
                concurrencyNote: "Keep only one small local GGUF loaded at a time (\(freeRAMGB) GB free right now).",
                mfluxSetupCommand: mfluxCmd
            )
        }

        if ramGB >= 40 {
            return MacAIRecommendation(
                tierTitle: "\(chipName) · \(ramGB) GB Unified RAM (Heavy Local Tier)",
                brainHeadline: "oMLX · Qwen 3.6 35B-A3B (4-bit MLX) + 9B Helper",
                brainDetail: "Your \(ramGB) GB unified memory easily runs ~20 GB 35B-class Mixture-of-Experts models at high speed via oMLX without swapping.",
                imageHeadline: "mflux (Apple MLX) + Draw Things · Z-Image Turbo / FLUX.2 / Qwen-Image 2.1",
                imageDetail: "Runs full-quality 4-bit/8-bit open image weights completely offline. Use mflux CLI for agents and Draw Things for visual editing.",
                agentHeadline: "Open Computer Use (default) + Cua Driver (pixel/virtual-screen)",
                agentDetail: "Use ocu for fast background UI clicks without stealing your cursor, and Cua Driver for Photoshop, Electron, or virtual-display workflows.",
                concurrencyNote: "\(freeRAMGB) GB currently free — enough to run a 20 GB oMLX LLM alongside mflux or a 9B assistant.",
                mfluxSetupCommand: mfluxCmd
            )
        }

        if ramGB >= 24 {
            return MacAIRecommendation(
                tierTitle: "\(chipName) · \(ramGB) GB Unified RAM (Mid-Pro Tier)",
                brainHeadline: "oMLX · Qwen 3.5 14B–27B (4-bit MLX)",
                brainDetail: "Sweet spot for 14B–27B 4-bit MLX coding and writing models via oMLX. Unload before launching heavy creative apps.",
                imageHeadline: "mflux or Draw Things · Z-Image Turbo / FLUX.2 Klein",
                imageDetail: "Runs fast Apple MLX image generation cleanly offline when no large LLM is resident in memory.",
                agentHeadline: "Open Computer Use + Cua Driver + Cloud Fallback",
                agentDetail: "Keep local MLX for private tasks and use Antigravity / DeepSeek Harness / Hermes free lanes for heavy multi-file builds.",
                concurrencyNote: "Run one heavy local model at a time (\(freeRAMGB) GB free right now).",
                mfluxSetupCommand: mfluxCmd
            )
        }

        if ramGB >= 14 {
            return MacAIRecommendation(
                tierTitle: "\(chipName) · \(ramGB) GB Unified RAM (16 GB Compact Tier)",
                brainHeadline: "oMLX / MLX · Qwen 3.5 9B or 4B (4-bit)",
                brainDetail: "Strictly load one model at a time (~5–6 GB). Avoid 27B/35B weights here — they push macOS into swap memory.",
                imageHeadline: "Draw Things / mflux · FLUX.2 Klein 4B (quantized) or Cloud",
                imageDetail: "Stick to lightweight 4B quantized weights when offline, or let Antigravity's cloud image generator save your RAM.",
                agentHeadline: "Cloud Harnesses + Open Computer Use",
                agentDetail: "Let cloud harnesses handle large context windows while keeping ocu + Cua Driver for desktop control.",
                concurrencyNote: "One model at a time only (\(freeRAMGB) GB free right now) — unload LLM before generating images.",
                mfluxSetupCommand: mfluxCmd
            )
        }

        return MacAIRecommendation(
            tierTitle: "\(chipName) · \(ramGB) GB Unified RAM (Entry Tier)",
            brainHeadline: "Housekeeper Built-in Small Model or 4B 4-bit MLX",
            brainDetail: "With \(ramGB) GB total RAM, keep local models tiny (<= 4B) and rely primarily on cloud agents.",
            imageHeadline: "Cloud Image Generators Recommended",
            imageDetail: "Use Antigravity's built-in image generator rather than loading multi-gigabyte diffusion weights locally.",
            agentHeadline: "Cloud Harnesses + Open Computer Use",
            agentDetail: "Run lightweight Open Computer Use for UI tasks without loading local LLMs simultaneously.",
            concurrencyNote: "Avoid running local LLMs and image models at the same time (\(freeRAMGB) GB free).",
            mfluxSetupCommand: mfluxCmd
        )
    }
}
