// Housekeeper — Shoebox Checker View Model (@MainActor Store)
//
// Coordinates background scans off the main thread, persists user-added folder
// roots in UserDefaults, manages dry-run selection & explicit confirmation,
// and executes recoverable same-volume Trash moves cleanly.

import Foundation
import AppKit
import Combine

@MainActor
final class ShoeboxStore: ObservableObject {
    static let shared = ShoeboxStore()
    static let savedRootsKey = "housekeeper.shoebox.savedRoots"
    static let keepReleasesKey = "housekeeper.shoebox.keepReleases"
    static let keepSnapshotsKey = "housekeeper.shoebox.keepSnapshots"

    @Published var config: ShoeboxScanConfig
    @Published var report: ShoeboxScanReport = .empty
    @Published var isScanning: Bool = false
    @Published var isMoving: Bool = false
    @Published var hasCompletedInitialScan: Bool = false
    @Published var selectedCandidateIDs: Set<String> = []
    @Published var activeDispositionFilter: ShoeboxDisposition? = nil
    @Published var activePreview: ShoeboxMovePreview? = nil
    @Published var lastMoveResult: ShoeboxMoveResult? = nil
    @Published var lastError: String? = nil

    private var scanTask: Task<Void, Never>? = nil
    private var moveTask: Task<Void, Never>? = nil

    private init() {
        var loaded = ShoeboxEngine.loadLocalConfig()
        if loaded.roots.isEmpty, let saved = UserDefaults.standard.stringArray(forKey: Self.savedRootsKey) {
            loaded.roots = saved.map { URL(fileURLWithPath: $0, isDirectory: true) }
        }
        let savedKeep = UserDefaults.standard.integer(forKey: Self.keepReleasesKey)
        if savedKeep >= 1 && savedKeep <= 10 {
            loaded.keepReleases = savedKeep
        }
        let savedSnaps = UserDefaults.standard.integer(forKey: Self.keepSnapshotsKey)
        if savedSnaps >= 1 && savedSnaps <= 10 {
            loaded.keepSnapshots = savedSnaps
        }
        self.config = loaded
    }

    func scanIfNeeded() {
        guard !hasCompletedInitialScan && !isScanning && !config.roots.isEmpty else { return }
        startScan()
    }

    func startScan() {
        scanTask?.cancel()
        lastError = nil
        lastMoveResult = nil

        guard !config.roots.isEmpty else {
            report = .empty
            hasCompletedInitialScan = true
            selectedCandidateIDs = []
            return
        }

        isScanning = true
        let snapshotConfig = config
        scanTask = Task { [weak self] in
            let scanned = await Task.detached(priority: .userInitiated) {
                ShoeboxEngine.scan(config: snapshotConfig)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.report = scanned
            self.isScanning = false
            self.hasCompletedInitialScan = true
            // Keep only still-valid selections; never auto-select optional review or blocked items.
            let validIDs = Set(scanned.candidates.filter(\.canMoveToTrash).map(\.id))
            self.selectedCandidateIDs = self.selectedCandidateIDs.intersection(validIDs)
        }
    }

    func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
    }

    func addFolderViaPanel() {
        let panel = NSOpenPanel()
        panel.title = "Choose a Project Folder for Shoebox Checker"
        panel.message = "Housekeeper will scan this folder read-only first and never move anything without your confirmation."
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        guard panel.runModal() == .OK else { return }
        var changed = false
        for url in panel.urls {
            if !config.roots.contains(where: { $0.standardizedFileURL == url.standardizedFileURL }) {
                config.roots.append(url)
                changed = true
            }
        }
        if changed {
            persistSettings()
            startScan()
        }
    }

    func removeRoot(_ url: URL) {
        config.roots.removeAll { $0.standardizedFileURL == url.standardizedFileURL }
        persistSettings()
        startScan()
    }

    func setKeepReleases(_ value: Int) {
        let clamped = min(max(value, 1), 10)
        guard clamped != config.keepReleases else { return }
        config.keepReleases = clamped
        persistSettings()
        if !config.roots.isEmpty { startScan() }
    }

    func setKeepSnapshots(_ value: Int) {
        let clamped = min(max(value, 1), 10)
        guard clamped != config.keepSnapshots else { return }
        config.keepSnapshots = clamped
        persistSettings()
        if !config.roots.isEmpty { startScan() }
    }

    func toggleOptionalCategory(_ category: ShoeboxCategory) {
        if config.includeOptionalCategories.contains(category) {
            config.includeOptionalCategories.remove(category)
        } else {
            config.includeOptionalCategories.insert(category)
        }
        if !config.roots.isEmpty { startScan() }
    }

    func toggleSelection(for candidate: ShoeboxCandidate) {
        guard candidate.canMoveToTrash else { return }
        if selectedCandidateIDs.contains(candidate.id) {
            selectedCandidateIDs.remove(candidate.id)
        } else {
            selectedCandidateIDs.insert(candidate.id)
        }
    }

    func selectAllSafeCandidates() {
        let safeIDs = report.candidates
            .filter { $0.disposition == .safeCandidate && $0.canMoveToTrash }
            .map(\.id)
        selectedCandidateIDs.formUnion(safeIDs)
    }

    func clearSelection() {
        selectedCandidateIDs.removeAll()
    }

    func openMovePreview() {
        let preview = ShoeboxEngine.buildPreview(
            from: report.candidates,
            selectedIDs: selectedCandidateIDs,
            config: config
        )
        guard !preview.selectedCandidates.isEmpty else {
            lastError = "Select at least one eligible item to preview a move."
            return
        }
        lastError = nil
        activePreview = preview
    }

    func executeConfirmedPreview() {
        guard let preview = activePreview, !isMoving else { return }
        let confirmed = Set(preview.selectedCandidates.map(\.id))
        let snapshotConfig = config
        isMoving = true
        lastError = nil

        moveTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                ShoeboxEngine.executeMove(
                    preview: preview,
                    confirmedIDs: confirmed,
                    config: snapshotConfig
                )
            }.value
            guard let self else { return }
            self.isMoving = false
            self.activePreview = nil
            self.lastMoveResult = result
            self.selectedCandidateIDs.subtract(confirmed)
            self.startScan()
        }
    }

    func openRecoveryJournal() {
        guard let url = lastMoveResult?.journalPath, FileManager.default.fileExists(atPath: url.path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func revealTrashBucket() {
        guard let url = lastMoveResult?.trashBucketPath, FileManager.default.fileExists(atPath: url.path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func revealCandidateInFinder(_ candidate: ShoeboxCandidate) {
        NSWorkspace.shared.activateFileViewerSelecting([candidate.path])
    }

    func copyLFSCommand(_ command: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
    }

    var visibleCandidates: [ShoeboxCandidate] {
        if let filter = activeDispositionFilter {
            return report.candidates(for: filter)
        }
        return report.candidates
    }

    var selectedTotals: (count: Int, bytes: Int64) {
        let chosen = report.candidates.filter { selectedCandidateIDs.contains($0.id) && $0.canMoveToTrash }
        let dedup = ShoeboxEngine.deduplicatedSelectionTotals(chosen)
        return (dedup.kept.count, dedup.bytes)
    }

    private func persistSettings() {
        UserDefaults.standard.set(config.roots.map(\.path), forKey: Self.savedRootsKey)
        UserDefaults.standard.set(config.keepReleases, forKey: Self.keepReleasesKey)
        UserDefaults.standard.set(config.keepSnapshots, forKey: Self.keepSnapshotsKey)
    }
}
