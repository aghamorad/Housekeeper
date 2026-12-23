import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Safe, named Housekeeper actions that Apple's on-device Foundation Model can invoke.
/// Every tool delegates to the exact same Swift engines used by Housekeeper's UI buttons,
/// never runs unrestricted shell commands, and verifies real state before returning.
enum HousekeeperToolRouter {
    enum NavigationTarget: String, CaseIterable {
        case cleanUp = "clean up"
        case diskBrowser = "disk browser"
        case localModels = "local models"
        case aiWorkstation = "ai workstation"
        case quarantine = "quarantine"
        case updateApps = "update apps"
        case backgroundActivity = "background activity"
        case driveHealth = "drive health"
        case batteryHealth = "battery health"
        case routeSweep = "route sweep"
        case speedTest = "speed test"
        case settings = "settings"
    }

    static func resolveModel(named rawQuery: String, loadedOnly: Bool) async -> (matches: [LocalModel], allLoaded: [LocalModel]) {
        await LocalModelInventory.shared.read()
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let allModels = await MainActor.run {
            LocalModelInventory.shared.groups.flatMap(\.models)
        }
        let allLoaded = allModels.filter(\.loaded)
        let pool = loadedOnly ? allLoaded : allModels

        if let exact = pool.first(where: { $0.name.lowercased() == query || $0.id.lowercased() == query }) {
            return ([exact], allLoaded)
        }
        let partial = pool.filter {
            $0.name.lowercased().contains(query) ||
            $0.id.lowercased().contains(query)
        }
        return (partial, allLoaded)
    }

    @MainActor
    static func navigate(to target: NavigationTarget) {
        NotificationCenter.default.post(
            name: .housekeepingToolNavigate,
            object: nil,
            userInfo: ["target": target.rawValue]
        )
    }
}

extension Notification.Name {
    static let housekeepingToolNavigate = Notification.Name("housekeeping.tool.navigate")
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
struct ListLocalModelsTool: Tool {
    let name = "list_local_models"
    let description = "List installed and currently loaded local AI models across oMLX, Ollama, LM Studio, Muse Inference, MLX, and Hermes, including their memory usage."

    @Generable
    struct Arguments {}

    func call(arguments: Arguments) async throws -> String {
        await LocalModelInventory.shared.read()
        return await MainActor.run {
            let groups = LocalModelInventory.shared.groups
            if groups.isEmpty {
                return "No local AI model runtimes were detected on this Mac."
            }
            var lines: [String] = []
            for group in groups {
                let loaded = group.models.filter(\.loaded)
                if loaded.isEmpty && group.models.isEmpty { continue }
                let loadedNames = loaded.map { model -> String in
                    let mem = model.residentBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .memory) } ?? "loaded"
                    return "\(model.name) (\(mem))"
                }
                if !loadedNames.isEmpty {
                    lines.append("\(group.runtime.title): LOADED — \(loadedNames.joined(separator: ", "))")
                } else {
                    lines.append("\(group.runtime.title): none loaded (\(group.models.count) on disk)")
                }
            }
            let totalLoaded = ByteCountFormatter.string(fromByteCount: LocalModelInventory.shared.loadedBytes, countStyle: .memory)
            lines.append("Total resident memory held by loaded models: \(totalLoaded).")
            return lines.joined(separator: "\n")
        }
    }
}

@available(macOS 26.0, *)
struct LoadLocalModelTool: Tool {
    let name = "load_model"
    let description = "Load a named local AI model into memory using Housekeeper's existing model manager. Never guesses if the name is ambiguous."

    @Generable
    struct Arguments {
        @Guide(description: "Exact or distinctive name of the local AI model to load.")
        var modelName: String
    }

    func call(arguments: Arguments) async throws -> String {
        let resolution = await HousekeeperToolRouter.resolveModel(named: arguments.modelName, loadedOnly: false)
        guard !resolution.matches.isEmpty else {
            return "No local model matched '\(arguments.modelName)'. Ask the user which model they mean or call list_local_models first."
        }
        guard resolution.matches.count == 1, let target = resolution.matches.first else {
            let names = resolution.matches.map(\.name).joined(separator: ", ")
            return "Multiple models matched '\(arguments.modelName)': \(names). Ask the user to pick one exact name before loading."
        }
        if target.loaded {
            return "\(target.name) is already loaded."
        }
        await LocalModelInventory.shared.load(target)
        await LocalModelInventory.shared.read()
        let verified = await MainActor.run {
            LocalModelInventory.shared.groups.flatMap(\.models).first(where: { $0.id == target.id })?.loaded ?? false
        }
        return verified
            ? "Verified: \(target.name) is now loaded."
            : "Load was requested for \(target.name), but Housekeeper could not verify it as loaded yet. Check Local AI Models for status."
    }
}

@available(macOS 26.0, *)
struct UnloadLocalModelTool: Tool {
    let name = "unload_model"
    let description = "Unload a named local AI model from memory using Housekeeper's existing model manager. Verifies state afterward and never guesses ambiguous names."

    @Generable
    struct Arguments {
        @Guide(description: "Exact or distinctive name of the loaded local AI model to unload.")
        var modelName: String
    }

    func call(arguments: Arguments) async throws -> String {
        let resolution = await HousekeeperToolRouter.resolveModel(named: arguments.modelName, loadedOnly: true)
        guard !resolution.matches.isEmpty else {
            if resolution.allLoaded.isEmpty {
                return "No local AI models are currently loaded in memory."
            }
            let loadedNames = resolution.allLoaded.map(\.name).joined(separator: ", ")
            return "No loaded model matched '\(arguments.modelName)'. Currently loaded: \(loadedNames)."
        }
        guard resolution.matches.count == 1, let target = resolution.matches.first else {
            let names = resolution.matches.map(\.name).joined(separator: ", ")
            return "Multiple loaded models matched '\(arguments.modelName)': \(names). Ask the user to pick one exact name before unloading."
        }
        await LocalModelInventory.shared.unload(target)
        await LocalModelInventory.shared.read()
        let stillLoaded = await MainActor.run {
            LocalModelInventory.shared.groups.flatMap(\.models).first(where: { $0.id == target.id })?.loaded ?? false
        }
        return stillLoaded
            ? "Unload was requested for \(target.name), but it still reports as loaded. It may still be busy or managed externally."
            : "Verified: \(target.name) is unloaded and no longer held in memory."
    }
}

@available(macOS 26.0, *)
struct MemorySummaryTool: Tool {
    let name = "memory_summary"
    let description = "Read live macOS memory usage including total RAM, active/wired/compressed memory, swap, and unified GPU/AI memory."

    @Generable
    struct Arguments {}

    func call(arguments: Arguments) async throws -> String {
        let b = MemoryBreakdown.readLive()
        let fmt: (UInt64) -> String = { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .memory) }
        return """
        Memory pressure: \(b.pressure.label)
        Total RAM: \(fmt(b.totalBytes))
        Used: \(fmt(b.usedBytes)) (App: \(fmt(b.appBytes)), Wired/GPU: \(fmt(b.wiredBytes)), Compressed: \(fmt(b.compressedBytes)))
        Cached files (reclaimable): \(fmt(b.cachedFilesBytes))
        Swap used: \(fmt(b.swapUsedBytes))
        """
    }
}

@available(macOS 26.0, *)
struct OpenHousekeeperTool: Tool {
    let name = "open_tool"
    let description = "Open a Housekeeper screen in the main window (clean up, disk browser, local models, quarantine, update apps, background activity, drive health, battery health, route sweep, speed test, settings)."

    @Generable
    struct Arguments {
        @Guide(description: "Name of the Housekeeper screen to open, e.g. 'clean up', 'local models', 'disk browser', 'settings'.")
        var screenName: String
    }

    func call(arguments: Arguments) async throws -> String {
        let query = arguments.screenName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let target = HousekeeperToolRouter.NavigationTarget.allCases.first(where: {
            query.contains($0.rawValue) || $0.rawValue.contains(query)
        }) else {
            let options = HousekeeperToolRouter.NavigationTarget.allCases.map(\.rawValue).joined(separator: ", ")
            return "Unknown screen '\(arguments.screenName)'. Available screens: \(options)."
        }
        await MainActor.run {
            HousekeeperToolRouter.navigate(to: target)
        }
        return "Opened Housekeeper's \(target.rawValue.capitalized) screen."
    }
}

@available(macOS 26.0, *)
enum HousekeeperAppleTools {
    static let all: [any Tool] = [
        ListLocalModelsTool(),
        LoadLocalModelTool(),
        UnloadLocalModelTool(),
        MemorySummaryTool(),
        OpenHousekeeperTool(),
    ]
}
#endif
