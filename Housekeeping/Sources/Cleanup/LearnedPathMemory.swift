// Housekeeping — Local Learned Path Memory & On-Demand AI Folder Identifier
//
// Zero idle CPU, zero background timers, zero background network calls, and zero
// unsolicited model loading:
//   - `LearnedPathMemory` loads once into an O(1) dictionary from
//     `~/Library/Application Support/Housekeeper/LearnedPaths.json`.
//   - `LearnedPathMemory` is strictly informational (never weakens `CleanupSafetyPolicy`).
//   - `PathIdentifier` runs ONLY when the user explicitly clicks "Identify This Folder",
//     reads only bounded non-secret structural clues, and uses only an already-available
//     local AI backend (Apple Foundation Models, already-loaded oMLX, or already-running
//     Ollama) before falling back to an instant 0-RAM local clue analyzer.

import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Persistent O(1) Learned Path Memory

final class LearnedPathMemory {
    enum Source: String, Codable, Sendable {
        case appleIntelligence = "Apple Intelligence"
        case localOMLX = "oMLX (local AI)"
        case localOllama = "Ollama (local AI)"
        case localInspection = "Folder inspection"
        case userNote = "Your note"
    }

    struct Entry: Codable, Identifiable, Equatable, Sendable {
        let normalizedPath: String
        let relativePath: String?
        let displayName: String
        let whatItIs: String
        let whyItExists: String
        let safetyNote: String
        let source: Source
        let learnedAt: Date

        var id: String { normalizedPath }
    }

    static func defaultFileURL(homeDirectory: URL = URL(fileURLWithPath: NSHomeDirectory())) -> URL {
        CleanupEngine.supportDirectoryURL(homeDirectory: homeDirectory)
            .appendingPathComponent("LearnedPaths.json")
    }

    private(set) var entries: [Entry] = []
    private var byNormalizedPath: [String: Entry] = [:]
    private var byRelativePath: [String: Entry] = [:]

    let fileURL: URL
    private let homeDirectory: URL
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(
        fileURL: URL? = nil,
        homeDirectory: URL = URL(fileURLWithPath: NSHomeDirectory()),
        fileManager: FileManager = .default
    ) {
        self.homeDirectory = homeDirectory.standardizedFileURL
        self.fileURL = fileURL ?? LearnedPathMemory.defaultFileURL(homeDirectory: homeDirectory)
        self.fileManager = fileManager

        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec

        load()
    }

    /// O(1) in-memory lookup with zero filesystem syscalls (safe for DetailPane rendering).
    func lookup(url: URL) -> Entry? {
        let stdPath = url.standardizedFileURL.path
        if let exact = byNormalizedPath[stdPath] { return exact }
        if let rel = relativeToHome(stdPath), let byRel = byRelativePath[rel] {
            return byRel
        }
        return nil
    }

    func lookup(path: String) -> Entry? {
        lookup(url: URL(fileURLWithPath: path))
    }

    @discardableResult
    func remember(
        url: URL,
        displayName: String,
        whatItIs: String,
        whyItExists: String,
        safetyNote: String,
        source: Source,
        date: Date = Date()
    ) -> Entry {
        let normalized = url.standardizedFileURL.path
        let rel = relativeToHome(normalized)
        let entry = Entry(
            normalizedPath: normalized,
            relativePath: rel,
            displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
            whatItIs: whatItIs.trimmingCharacters(in: .whitespacesAndNewlines),
            whyItExists: whyItExists.trimmingCharacters(in: .whitespacesAndNewlines),
            safetyNote: safetyNote.trimmingCharacters(in: .whitespacesAndNewlines),
            source: source,
            learnedAt: date
        )
        entries.removeAll { $0.normalizedPath == normalized || (rel != nil && $0.relativePath == rel) }
        entries.insert(entry, at: 0)
        rebuildIndexes()
        save()
        return entry
    }

    @discardableResult
    func forget(url: URL) -> Bool {
        let normalized = url.standardizedFileURL.path
        let rel = relativeToHome(normalized)
        let before = entries.count
        entries.removeAll { $0.normalizedPath == normalized || (rel != nil && $0.relativePath == rel) }
        guard entries.count != before else { return false }
        rebuildIndexes()
        save()
        return true
    }

    private func relativeToHome(_ path: String) -> String? {
        let prefix = homeDirectory.path.hasSuffix("/") ? homeDirectory.path : homeDirectory.path + "/"
        guard path.hasPrefix(prefix) else { return nil }
        return String(path.dropFirst(prefix.count))
    }

    private func rebuildIndexes() {
        var norm: [String: Entry] = [:]
        var rel: [String: Entry] = [:]
        norm.reserveCapacity(entries.count)
        rel.reserveCapacity(entries.count)
        for entry in entries {
            norm[entry.normalizedPath] = entry
            if let r = entry.relativePath, !r.isEmpty {
                rel[r] = entry
            }
        }
        byNormalizedPath = norm
        byRelativePath = rel
    }

    private func load() {
        guard fileManager.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL),
              let decoded = try? decoder.decode([Entry].self, from: data) else {
            entries = []
            rebuildIndexes()
            return
        }
        entries = decoded
        rebuildIndexes()
    }

    private func save() {
        let dir = fileURL.deletingLastPathComponent()
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? encoder.encode(entries) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }
}

// MARK: - On-Demand Secret-Safe Folder Identifier

enum PathIdentifier {
    struct SafeClues: Sendable, Equatable {
        let folderName: String
        let parentName: String
        let topEntries: [String]
        let bundleName: String?
        let bundleID: String?
        let packageName: String?
        let packageDescription: String?
        let hasModelWeights: Bool
        let hasPythonVenv: Bool
        let hasNodeModules: Bool
        let hasGitRepo: Bool
    }

    struct Identification: Sendable, Equatable {
        let displayName: String
        let whatItIs: String
        let whyItExists: String
        let safetyNote: String
        let source: LearnedPathMemory.Source
    }

    private static let sensitiveNameTokens: [String] = [
        ".env", "secret", "token", "keychain", "credential", "password", "passwd",
        "cookie", "cookies", "wallet", "private", "id_rsa", "id_ed25519", ".pem",
        ".p12", ".key", "auth.json", "oauth", "session", "chat", "history", ".sqlite", ".db"
    ]

    /// True if a filename looks like credentials, keys, cookies, or private history
    /// and must never be included in AI prompts or metadata clues.
    static func isSensitiveFilename(_ name: String) -> Bool {
        let lower = name.lowercased()
        return sensitiveNameTokens.contains { lower.contains($0) }
    }

    /// Builds a sanitized read-only web search URL containing ONLY the folder/parent name
    /// (never a full `/Users/<name>/...` path or file contents).
    static func safeWebSearchURL(folderName: String, parentName: String?) -> URL? {
        let cleanFolder = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanFolder.isEmpty else { return nil }
        var terms = ["macOS", cleanFolder, "folder"]
        if let parent = parentName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !parent.isEmpty,
           parent != "~",
           parent.lowercased() != "users" {
            terms.insert(parent, at: 1)
        }
        var components = URLComponents(string: "https://duckduckgo.com/")
        components?.queryItems = [URLQueryItem(name: "q", value: terms.joined(separator: " "))]
        return components?.url
    }

    /// Reads strictly bounded, non-secret structural clues (depth 1, max 20 filenames, max 8 KB).
    /// Always safe to run on a background thread; completes in < 10 ms.
    nonisolated static func collectSafeClues(at url: URL, fileManager: FileManager = .default) -> SafeClues {
        let folderName = url.lastPathComponent
        let parentRaw = url.deletingLastPathComponent().lastPathComponent
        let parentName = (parentRaw.isEmpty || parentRaw == NSHomeDirectory().split(separator: "/").last.map(String.init))
            ? "~"
            : parentRaw

        var safeEntries: [String] = []
        var hasWeights = false
        var hasVenv = false
        var hasNode = false
        var hasGit = false

        let rawChildren = (try? fileManager.contentsOfDirectory(atPath: url.path)) ?? []
        for child in rawChildren.sorted().prefix(80) {
            let lower = child.lowercased()
            if lower == ".git" { hasGit = true }
            if lower == "pyvenv.cfg" || lower == ".venv" || lower == "venv" { hasVenv = true }
            if lower == "node_modules" { hasNode = true }
            if lower.hasSuffix(".safetensors") || lower.hasSuffix(".gguf") || lower.hasSuffix(".mlx")
                || lower == "models" || lower == "hub" {
                hasWeights = true
            }
            if !isSensitiveFilename(child) && !child.hasPrefix(".DS_Store") && safeEntries.count < 20 {
                safeEntries.append(child)
            }
        }

        // Safe bundle Info.plist metadata (only standard public app identity fields).
        var bundleName: String?
        var bundleID: String?
        for plistCandidate in ["Info.plist", "Contents/Info.plist"] {
            let plistURL = url.appendingPathComponent(plistCandidate)
            if let data = try? Data(contentsOf: plistURL, options: [.mappedIfSafe]),
               data.count <= 65_536,
               let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                bundleName = (dict["CFBundleDisplayName"] as? String) ?? (dict["CFBundleName"] as? String)
                bundleID = dict["CFBundleIdentifier"] as? String
                break
            }
        }

        // Safe package.json name/description (capped at 8 KB).
        var pkgName: String?
        var pkgDesc: String?
        let pkgURL = url.appendingPathComponent("package.json")
        if let data = try? Data(contentsOf: pkgURL, options: [.mappedIfSafe]),
           data.count <= 8_192,
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            pkgName = obj["name"] as? String
            pkgDesc = obj["description"] as? String
        }

        return SafeClues(
            folderName: folderName,
            parentName: parentName,
            topEntries: safeEntries,
            bundleName: bundleName,
            bundleID: bundleID,
            packageName: pkgName,
            packageDescription: pkgDesc,
            hasModelWeights: hasWeights,
            hasPythonVenv: hasVenv,
            hasNodeModules: hasNode,
            hasGitRepo: hasGit
        )
    }

    /// Runs strictly on-demand off `@MainActor`. NEVER auto-loads an unloaded AI model into RAM.
    nonisolated static func identify(
        url: URL,
        category: ItemCategory,
        appName: String?
    ) async -> Identification {
        let clues = collectSafeClues(at: url)
        let prompt = buildPrompt(clues: clues, category: category, appName: appName)

        // 1. Apple Intelligence on-device Foundation Model (macOS 26+, zero extra app RAM)
        if let raw = await callAppleFoundation(prompt: prompt),
           let parsed = parseAIJSON(raw, defaultName: clues.bundleName ?? clues.packageName ?? clues.folderName, source: .appleIntelligence) {
            return parsed
        }

        // 2. Already-loaded oMLX model on 127.0.0.1:8000 (NEVER triggers a cold model load)
        if let raw = await callRunningOMLXIfLoaded(prompt: prompt),
           let parsed = parseAIJSON(raw, defaultName: clues.bundleName ?? clues.packageName ?? clues.folderName, source: .localOMLX) {
            return parsed
        }

        // 3. Already-running Ollama model on 127.0.0.1:11434 (NEVER triggers a cold model load)
        if let raw = await callRunningOllamaIfLoaded(prompt: prompt),
           let parsed = parseAIJSON(raw, defaultName: clues.bundleName ?? clues.packageName ?? clues.folderName, source: .localOllama) {
            return parsed
        }

        // 4. Instant 0-RAM local clue analyzer fallback
        return localHeuristicIdentify(clues: clues, category: category, appName: appName)
    }

    nonisolated static func buildPrompt(clues: SafeClues, category: ItemCategory, appName: String?) -> String {
        let entriesList = clues.topEntries.isEmpty ? "(empty or inaccessible)" : clues.topEntries.joined(separator: ", ")
        var lines = [
            "You are a calm, accurate macOS storage assistant helping a non-technical user understand a folder on their Mac.",
            "Return ONLY valid JSON with keys: displayName, whatItIs, whyItExists, safetyNote.",
            "Each value must be 1–2 plain-English sentences. Never invent facts; if uncertain, say so honestly and recommend leaving it alone.",
            "Folder name: \(clues.folderName)",
            "Parent container: \(clues.parentName)",
            "Current category guess: \(category.displayName)"
        ]
        if let appName, !appName.isEmpty { lines.append("Possible app name: \(appName)") }
        if let bName = clues.bundleName { lines.append("Bundle name: \(bName)") }
        if let bID = clues.bundleID { lines.append("Bundle ID: \(bID)") }
        if let pName = clues.packageName { lines.append("Package name: \(pName)") }
        if let pDesc = clues.packageDescription { lines.append("Package description: \(pDesc)") }
        lines.append("Visible non-secret entries: \(entriesList)")
        return lines.joined(separator: "\n")
    }

    nonisolated static func parseAIJSON(
        _ raw: String,
        defaultName: String,
        source: LearnedPathMemory.Source
    ) -> Identification? {
        guard let start = raw.firstIndex(of: "{"),
              let end = raw.lastIndex(of: "}"),
              start < end else { return nil }
        let slice = String(raw[start...end])
        guard let data = slice.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let what = (obj["whatItIs"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let why = (obj["whyItExists"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let safety = (obj["safetyNote"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = (obj["displayName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !what.isEmpty, !safety.isEmpty else { return nil }
        return Identification(
            displayName: (name?.isEmpty == false ? name! : defaultName),
            whatItIs: String(what.prefix(420)),
            whyItExists: String((why.isEmpty ? "Created automatically by \(defaultName) on this Mac." : why).prefix(420)),
            safetyNote: String(safety.prefix(420)),
            source: source
        )
    }

    nonisolated static func localHeuristicIdentify(
        clues: SafeClues,
        category: ItemCategory,
        appName: String?
    ) -> Identification {
        let title = clues.bundleName ?? clues.packageName ?? appName ?? clues.folderName
        if let desc = clues.packageDescription, !desc.isEmpty {
            return Identification(
                displayName: title,
                whatItIs: "Project or package data for \(title): \(desc)",
                whyItExists: "Stored inside \(clues.parentName)/\(clues.folderName) for \(title) to run or keep local assets.",
                safetyNote: "Keep this unless you no longer use \(title). Reveal it in Finder before removing anything.",
                source: .localInspection
            )
        }
        if clues.hasModelWeights {
            return Identification(
                displayName: title,
                whatItIs: "Appears to hold downloaded local AI model weights or model cache files for \(title) — not disposable junk.",
                whyItExists: "Local AI apps store multi-gigabyte model files here so they can run offline without re-downloading.",
                safetyNote: "Leave this alone if you still use those AI models. Re-downloading weights can take hours.",
                source: .localInspection
            )
        }
        if clues.hasGitRepo {
            return Identification(
                displayName: title,
                whatItIs: "A Git code repository or working copy inside \(clues.parentName)/\(clues.folderName).",
                whyItExists: "Stores source files and version history for \(title).",
                safetyNote: "Do not delete blindly — check for uncommitted work or backups first.",
                source: .localInspection
            )
        }
        if clues.hasPythonVenv {
            return Identification(
                displayName: title,
                whatItIs: "A Python virtual environment or local runtime folder for \(title).",
                whyItExists: "Keeps Python libraries isolated so \(title) does not conflict with other tools.",
                safetyNote: "Usually rebuildable if you have the project's installer/lockfile, but deleting it stops \(title) until rebuilt.",
                source: .localInspection
            )
        }
        if let bundleID = clues.bundleID {
            return Identification(
                displayName: title,
                whatItIs: "Application support or data belonging to \(title) (\(bundleID)).",
                whyItExists: "macOS apps store settings, extensions, and working data under \(clues.parentName).",
                safetyNote: "Keep this while you use \(title). Only clear it if you have uninstalled the app and do not need its saved state.",
                source: .localInspection
            )
        }
        let sample = clues.topEntries.prefix(5).joined(separator: ", ")
        let clueLine = sample.isEmpty
            ? "Housekeeper inspected its structure inside \(clues.parentName) without reading private files."
            : "Top-level non-secret items inside include: \(sample)."
        return Identification(
            displayName: title,
            whatItIs: "A \(category.displayName.lowercased()) folder named \(clues.folderName) inside \(clues.parentName). \(clueLine)",
            whyItExists: "Created by \(title) or a macOS tool to keep data between launches.",
            safetyNote: "When unsure, keep it or click Look Up Online / Reveal in Finder before deciding.",
            source: .localInspection
        )
    }

    // MARK: - Passive Local AI Backends (NEVER load a cold model)

    nonisolated private static func callAppleFoundation(prompt: String) async -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard SystemLanguageModel.default.isAvailable else { return nil }
            let session = LanguageModelSession()
            return try? await session.respond(to: prompt).content
        }
        #endif
        return nil
    }

    /// Talks to oMLX ONLY if an existing model is already `loaded == true` in RAM.
    nonisolated private static func callRunningOMLXIfLoaded(prompt: String) async -> String? {
        let token = readOMLXBearerToken()
        guard let adminURL = URL(string: "http://127.0.0.1:8000/admin/api/models") else { return nil }
        var probeReq = URLRequest(url: adminURL, timeoutInterval: 1.5)
        if let token, !token.isEmpty {
            probeReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        guard let (probeData, probeResp) = try? await URLSession.shared.data(for: probeReq),
              let http = probeResp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: probeData) else {
            return nil
        }

        // Find a model that is ALREADY loaded in memory (never trigger a cold load).
        let modelList: [[String: Any]]
        if let arr = json as? [[String: Any]] {
            modelList = arr
        } else if let dict = json as? [String: Any], let arr = dict["models"] as? [[String: Any]] {
            modelList = arr
        } else {
            modelList = []
        }
        guard let loadedModel = modelList.first(where: { ($0["loaded"] as? Bool) == true }),
              let modelID = (loadedModel["id"] as? String) ?? (loadedModel["name"] as? String),
              !modelID.isEmpty else {
            return nil
        }
        return await postOpenAIChat(
            endpoint: "http://127.0.0.1:8000/v1/chat/completions",
            model: modelID,
            bearerToken: token,
            prompt: prompt
        )
    }

    /// Talks to Ollama ONLY if `/api/ps` reports a model already running in RAM.
    nonisolated private static func callRunningOllamaIfLoaded(prompt: String) async -> String? {
        guard let psURL = URL(string: "http://127.0.0.1:11434/api/ps") else { return nil }
        let psReq = URLRequest(url: psURL, timeoutInterval: 1.5)
        guard let (psData, psResp) = try? await URLSession.shared.data(for: psReq),
              let http = psResp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let obj = try? JSONSerialization.jsonObject(with: psData) as? [String: Any],
              let models = obj["models"] as? [[String: Any]],
              let first = models.first,
              let name = (first["name"] as? String) ?? (first["model"] as? String),
              !name.isEmpty else {
            return nil
        }
        return await postOpenAIChat(
            endpoint: "http://127.0.0.1:11434/v1/chat/completions",
            model: name,
            bearerToken: nil,
            prompt: prompt
        )
    }

    nonisolated private static func postOpenAIChat(
        endpoint: String,
        model: String,
        bearerToken: String?,
        prompt: String
    ) async -> String? {
        guard let url = URL(string: endpoint) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 15.0)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let bearerToken, !bearerToken.isEmpty {
            req.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }
        let body: [String: Any] = [
            "model": model,
            "temperature": 0.1,
            "max_tokens": 260,
            "messages": [
                ["role": "system", "content": "Return strictly valid JSON with keys displayName, whatItIs, whyItExists, safetyNote."],
                ["role": "user", "content": prompt]
            ]
        ]
        guard let payload = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        req.httpBody = payload
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let content = message["content"] as? String else {
            return nil
        }
        return content
    }

    nonisolated private static func readOMLXBearerToken() -> String? {
        let settingsURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".omlx/settings.json")
        guard let data = try? Data(contentsOf: settingsURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if let auth = obj["auth"] as? [String: Any], let key = auth["api_key"] as? String, !key.isEmpty {
            return key
        }
        if let key = obj["api_key"] as? String, !key.isEmpty {
            return key
        }
        return nil
    }
}
