import AppKit
import Foundation

@MainActor
final class BookkeepingModel: ObservableObject {
    @Published var sources: [BookmarkSourceInfo] = []
    @Published var items: [BookmarkItem] = [] {
        didSet {
            rebuildCaches()
            persistDraft()
        }
    }
    @Published var stats: BookkeepingMergeStats?
    @Published var selectedBrain: BookkeepingBrainKind = .rulesOnly
    @Published var selectedMode: BookkeepingMode = .stepByStep
    @Published var modelName: String = ""
    @Published var customEndpointURL: String = ""
    @Published var customAPIKey: String = ""

    @Published var searchQuery: String = "" {
        didSet { rebuildFilteredItemsCache() }
    }
    @Published var selectedParentFilter: String = "All" {
        didSet { rebuildFilteredItemsCache() }
    }
    @Published private(set) var shelves: [BookmarkShelf] = []
    @Published private(set) var parentFolders: [String] = []
    @Published private(set) var filteredItems: [BookmarkItem] = []
    @Published var activeStepIndex: Int = 0
    @Published var isWorking: Bool = false
    @Published var statusMessage: String = ""
    @Published var errorMessage: String?
    @Published var latestExport: BookkeepingExportResult?
    @Published var undoStack: [BookkeepingSnapshot] = []

    private var rawCountLoaded: Int = 0
    private var suppressDraftSave: Bool = false

    private struct DraftEnvelope: Codable {
        let rawCountLoaded: Int
        let items: [BookmarkItem]
    }

    private static var draftFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("Housekeeper/bookkeeping-draft.json")
    }

    init() {
        refreshSources()
        restoreDraftIfPresent()
    }

    private func rebuildCaches() {
        shelves = BookkeepingEngine.groupIntoShelves(items)
        let present = Set(items.map(\.parentFolder))
        parentFolders = BookkeepingEngine.parentOrder.filter { present.contains($0) }
        rebuildFilteredItemsCache()
    }

    private func rebuildFilteredItemsCache() {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        filteredItems = items.filter { item in
            if selectedParentFilter != "All" && item.parentFolder != selectedParentFilter {
                return false
            }
            if q.isEmpty { return true }
            return item.title.lowercased().contains(q)
                || item.domain.lowercased().contains(q)
                || item.url.lowercased().contains(q)
                || item.shelfPath.lowercased().contains(q)
        }
    }

    private func persistDraft() {
        guard !suppressDraftSave else { return }
        let url = Self.draftFileURL
        guard !items.isEmpty else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let payload = DraftEnvelope(rawCountLoaded: rawCountLoaded, items: items)
        if let data = try? JSONEncoder().encode(payload) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private func restoreDraftIfPresent() {
        let url = Self.draftFileURL
        guard let data = try? Data(contentsOf: url),
              let draft = try? JSONDecoder().decode(DraftEnvelope.self, from: data),
              !draft.items.isEmpty
        else { return }
        suppressDraftSave = true
        rawCountLoaded = draft.rawCountLoaded
        items = draft.items
        stats = BookkeepingEngine.computeStats(items: items, rawCount: max(rawCountLoaded, items.count))
        statusMessage = "Restored your last session (\(items.count) bookmarks)."
        suppressDraftSave = false
    }

    func discardDraft() {
        undoStack.removeAll()
        items = []
        stats = nil
        rawCountLoaded = 0
        latestExport = nil
        statusMessage = "Cleared saved Bookkeeping draft."
    }

    var activeStepShelf: BookmarkShelf? {
        let list = shelves
        guard !list.isEmpty else { return nil }
        let safeIndex = min(max(0, activeStepIndex), list.count - 1)
        return list[safeIndex]
    }

    var canUndo: Bool {
        !undoStack.isEmpty
    }

    func refreshSources() {
        let existingFiles = sources.filter { $0.id.hasPrefix("file-") }
        sources = BookkeepingParser.discoverLocalSources() + existingFiles
    }

    func addFileURLs(_ urls: [URL]) {
        for url in urls {
            guard let info = BookkeepingParser.makeFileSource(for: url) else { continue }
            if !sources.contains(where: { $0.id == info.id }) {
                sources.append(info)
            }
        }
        errorMessage = nil
    }

    func removeSource(_ id: String) {
        sources.removeAll { $0.id == id }
    }

    func toggleSource(_ id: String) {
        guard let idx = sources.firstIndex(where: { $0.id == id }) else { return }
        guard sources[idx].isReadable else { return }
        sources[idx].isSelected.toggle()
    }

    func mergeAndOrganize() async {
        let selected = sources.filter { $0.isSelected && $0.isReadable }
        guard !selected.isEmpty else {
            errorMessage = "Select at least one browser profile or drop a bookmark file first."
            return
        }

        isWorking = true
        errorMessage = nil
        statusMessage = "Reading selected bookmark sources…"
        latestExport = nil

        var allRaw: [RawBookmarkRecord] = []
        var warnings: [String] = []
        for source in selected {
            do {
                let loaded = try BookkeepingParser.loadSource(source)
                allRaw.append(contentsOf: loaded)
            } catch {
                warnings.append("\(source.name): \(error.localizedDescription)")
            }
        }

        guard !allRaw.isEmpty else {
            isWorking = false
            statusMessage = ""
            errorMessage = warnings.isEmpty
                ? "No bookmarks were found in the selected sources."
                : warnings.joined(separator: "\n")
            return
        }

        rawCountLoaded = allRaw.count
        var result = BookkeepingEngine.mergeAndOrganize(allRaw)

        if selectedBrain.usesAI {
            let batchToPolish: [BookmarkItem]
            if selectedMode == .stepByStep {
                let firstShelf = BookkeepingEngine.groupIntoShelves(result.items).first
                batchToPolish = firstShelf?.items ?? []
                statusMessage = "Running \(selectedBrain.title) on the first shelf (\(batchToPolish.count) items)…"
            } else {
                batchToPolish = result.items
                statusMessage = "Running \(selectedBrain.title) across \(batchToPolish.count) bookmarks…"
            }

            let suggestions = await BookkeepingAIOrganizer.organizeBatch(
                batchToPolish,
                brain: selectedBrain,
                modelName: modelName,
                endpointURL: customEndpointURL,
                apiKey: customAPIKey
            )
            if !suggestions.isEmpty {
                result.items = applySuggestions(suggestions, to: result.items)
            }
        }

        items = result.items
        stats = BookkeepingEngine.computeStats(items: items, rawCount: rawCountLoaded, titlesCleaned: result.stats.titlesCleaned)
        selectedParentFilter = "All"
        activeStepIndex = 0
        undoStack.removeAll()
        isWorking = false

        let dupText = stats?.duplicatesRemoved ?? 0
        statusMessage = "Merged \(rawCountLoaded) bookmarks into \(items.count) unique items (\(dupText) duplicates removed)."
        if !warnings.isEmpty {
            errorMessage = "Some sources could not be read:\n" + warnings.joined(separator: "\n")
        }
    }

    func runAIOnActiveShelf() async {
        guard selectedBrain.usesAI, let shelf = activeStepShelf else { return }
        pushUndo(label: "AI polish on \(shelf.displayName)")
        isWorking = true
        statusMessage = "Asking \(selectedBrain.title) to review \(shelf.displayName)…"
        let suggestions = await BookkeepingAIOrganizer.organizeBatch(
            shelf.items,
            brain: selectedBrain,
            modelName: modelName,
            endpointURL: customEndpointURL,
            apiKey: customAPIKey
        )
        if !suggestions.isEmpty {
            items = applySuggestions(suggestions, to: items)
            stats = BookkeepingEngine.computeStats(items: items, rawCount: rawCountLoaded)
            statusMessage = "Updated \(suggestions.count) bookmark(s) in \(shelf.displayName)."
        } else {
            statusMessage = "No changes suggested (or model was unavailable)."
        }
        isWorking = false
    }

    private func applySuggestions(_ suggestions: [UUID: BookkeepingAISuggestion], to list: [BookmarkItem]) -> [BookmarkItem] {
        var updated = list
        for i in updated.indices {
            guard let suggestion = suggestions[updated[i].id] else { continue }
            updated[i].title = suggestion.title
            updated[i].parentFolder = suggestion.parentFolder
            updated[i].subFolder = suggestion.subFolder
            updated[i].aiSuggested = true
            updated[i].aiReason = suggestion.reason
            updated[i].needsReview = suggestion.parentFolder == "Needs Review"
        }
        return BookkeepingEngine.foldSingleItemSubfolders(updated)
    }

    func updateTitle(id: UUID, newTitle: String) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let cleaned = BookkeepingEngine.stripEmoji(newTitle).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned != items[idx].title else { return }
        pushUndo(label: "Rename bookmark")
        items[idx].title = cleaned
    }

    func moveItem(id: UUID, toParent parent: String, subFolder: String) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        pushUndo(label: "Move bookmark")
        items[idx].parentFolder = parent
        items[idx].subFolder = BookkeepingEngine.stripEmoji(subFolder).trimmingCharacters(in: .whitespacesAndNewlines)
        items[idx].needsReview = (parent == "Needs Review")
        stats = BookkeepingEngine.computeStats(items: items, rawCount: rawCountLoaded)
    }

    func undo() {
        guard let snapshot = undoStack.popLast() else { return }
        items = snapshot.items
        stats = BookkeepingEngine.computeStats(items: items, rawCount: rawCountLoaded)
        statusMessage = "Undid: \(snapshot.label)"
    }

    private func pushUndo(label: String) {
        undoStack.append(BookkeepingSnapshot(items: items, label: label))
        if undoStack.count > 20 { undoStack.removeFirst() }
    }

    func exportOrganized(to directory: URL) {
        guard let currentStats = stats, !items.isEmpty else { return }
        do {
            let result = try BookkeepingEngine.exportAll(items: items, stats: currentStats, to: directory)
            latestExport = result
            errorMessage = nil
            statusMessage = "Exported HTML, CSV, and Merge Report to \(directory.lastPathComponent)."
        } catch {
            errorMessage = "Export failed: \(error.localizedDescription)"
        }
    }
}
