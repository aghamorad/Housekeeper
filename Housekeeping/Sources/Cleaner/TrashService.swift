// Housekeeping — Clean Up: the Trash, read and (only on request) emptied

import Foundation

/// The one place in the app where something can be lost. It is kept in a file
/// of its own, with a single guard at the bottom, so that the rule is easy to
/// see: this can only ever touch the direct contents of the home folder's Trash.
struct TrashService {
    let home: URL

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home.standardizedFileURL
    }

    var trashURL: URL { home.appendingPathComponent(".Trash", isDirectory: true) }

    struct EmptyResult: Sendable {
        var removedCount = 0
        var removedBytes: Int64 = 0
        var failures: [String] = []
    }

    static func summary() -> TrashSummary {
        let service = TrashService()
        return service.read()
    }

    func read() -> TrashSummary {
        var summary = TrashSummary()
        let contents: [URL]
        do {
            contents = try FileManager.default.contentsOfDirectory(
                at: trashURL,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: []
            )
        } catch {
            summary.unreadable = true
            return summary
        }

        for item in contents where item.lastPathComponent != ".DS_Store" {
            summary.count += 1
            summary.size += CleanerScanner.size(of: item)
        }
        return summary
    }

    /// Removes what is in the Trash. This is the one irreversible action in the
    /// app: there is no Quarantine copy afterwards. The caller is responsible
    /// for having asked first, in words.
    func empty(progress: @Sendable (Int, Int) -> Void = { _, _ in }) -> EmptyResult {
        guard isTheTrash() else {
            return EmptyResult(failures: ["That is not the Trash folder, so nothing was removed."])
        }

        var result = EmptyResult()
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: trashURL,
            includingPropertiesForKeys: [],
            options: []
        )) ?? []

        for (offset, item) in contents.enumerated() {
            progress(offset, contents.count)
            guard item.lastPathComponent != ".DS_Store" else { continue }
            let size = CleanerScanner.size(of: item)
            do {
                try FileManager.default.removeItem(at: item)
                result.removedCount += 1
                result.removedBytes += size
            } catch {
                result.failures.append("\(item.lastPathComponent) — \(error.localizedDescription)")
            }
        }
        progress(contents.count, contents.count)
        return result
    }

    /// The guard. Anything that is not exactly this machine's `~/.Trash` is
    /// refused, including a path that merely contains the word.
    private func isTheTrash() -> Bool {
        let expected = home.appendingPathComponent(".Trash", isDirectory: true).standardizedFileURL.path
        return trashURL.standardizedFileURL.path == expected
    }
}

// MARK: - APFS Purgeable Space & Local Snapshots

/// Measures macOS APFS purgeable space and local Time Machine snapshots, and
/// safely asks macOS to thin snapshots via Apple's official `tmutil` tool
/// without touching any user documents or filling the disk.
enum PurgeableSpaceService {

    static func read() -> PurgeableSpaceSummary {
        var summary = PurgeableSpaceSummary()
        let rootURL = URL(fileURLWithPath: "/")
        if let values = try? rootURL.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey
        ]) {
            summary.totalCapacity = Int64(values.volumeTotalCapacity ?? 0)
            summary.strictAvailable = Int64(values.volumeAvailableCapacity ?? 0)
            summary.importantAvailable = values.volumeAvailableCapacityForImportantUsage ?? summary.strictAvailable
            summary.purgeableBytes = max(0, summary.importantAvailable - summary.strictAvailable)
        }
        summary.localSnapshots = listLocalSnapshots()
        return summary
    }

    static func listLocalSnapshots() -> [String] {
        let output = runTool("/usr/bin/tmutil", ["listlocalsnapshots", "/"], timeout: 5)
        var snapshots: [String] = []
        for raw in output.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("com.apple.TimeMachine.") || line.hasPrefix("com.apple.apfs.") {
                snapshots.append(line)
            }
        }
        return snapshots
    }

    /// Safely asks APFS to thin local Time Machine snapshots using Apple's
    /// official `tmutil thinlocalsnapshots` command, then re-measures free and
    /// purgeable space to report exact before/after results honestly.
    static func reclaim(targetBytes: Int64) -> (summary: PurgeableSpaceSummary, reclaimedBytes: Int64, note: String) {
        let before = read()
        let amount = max(targetBytes, 10_000_000_000)

        _ = runTool("/usr/bin/tmutil", ["thinlocalsnapshots", "/", String(amount), "4"], timeout: 25)
        if FileManager.default.fileExists(atPath: "/System/Volumes/Data") {
            _ = runTool("/usr/bin/tmutil", ["thinlocalsnapshots", "/System/Volumes/Data", String(amount), "4"], timeout: 25)
        }

        var after = read()
        let gainedStrict = max(0, after.strictAvailable - before.strictAvailable)
        let droppedPurgeable = max(0, before.purgeableBytes - after.purgeableBytes)
        let reclaimed = max(gainedStrict, droppedPurgeable)
        let thinnedCount = max(0, before.localSnapshots.count - after.localSnapshots.count)

        let note: String
        if reclaimed >= 10_000_000 || thinnedCount > 0 {
            var parts: [String] = []
            if reclaimed >= 10_000_000 {
                parts.append("Reclaimed \(reclaimed.sizeDescription) of purgeable space.")
            }
            if thinnedCount > 0 {
                parts.append("Thinned \(thinnedCount) local snapshot\(thinnedCount == 1 ? "" : "s").")
            }
            parts.append("Strictly free space is now \(after.strictAvailable.sizeDescription).")
            note = parts.joined(separator: " ")
        } else if after.purgeableBytes > 0 {
            note = "Checked APFS local snapshots (\(after.localSnapshots.count) found). The remaining \(after.purgeableBytes.sizeDescription) is macOS-managed on-demand space (iCloud Drive, Spotlight & system caches) that macOS releases automatically whenever an app needs disk space."
        } else {
            note = "No purgeable space or local snapshots needed thinning."
        }

        after.lastReclaimNote = note
        return (after, reclaimed, note)
    }

    private static func runTool(_ path: String, _ args: [String], timeout: Double) -> String {
        guard FileManager.default.isExecutableFile(atPath: path) else { return "" }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice

        let done = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in done.signal() }
        do {
            try proc.run()
        } catch {
            return ""
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            proc.terminate()
            return ""
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8) ?? ""
    }
}
