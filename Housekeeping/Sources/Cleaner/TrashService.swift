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
            contents = try checkedContents()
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
        let contents: [URL]
        do {
            contents = try checkedContents()
        } catch {
            return EmptyResult(failures: ["Could not read the home Trash. Nothing was removed. \(error.localizedDescription)"])
        }
        var result = EmptyResult()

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

    /// Check the actual directory, not just the path we built. A folder that
    /// is missing, is not a directory, or is a link must never be used here.
    private func checkedContents() throws -> [URL] {
        let url = trashURL
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink == false else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        return try FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: nil, options: []
        )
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
        if let snapshots = listLocalSnapshots() {
            summary.localSnapshots = snapshots
            summary.snapshotReadingAvailable = true
        }
        return summary
    }

    static func listLocalSnapshots() -> [String]? {
        guard let output = runTool(["listlocalsnapshots", "/"], timeout: 5) else { return nil }
        return output.split(separator: "\n").map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter {
            $0.hasPrefix("com.apple.TimeMachine.") || $0.hasPrefix("com.apple.apfs.")
        }
    }

    /// Use a fresh reading, only ask macOS once, and report what was measured
    /// separately from what the command said. Injected operations keep the
    /// regression suite off the host's real Time Machine snapshots.
    static func reclaim(
        targetBytes: Int64,
        measure: () -> PurgeableSpaceSummary = read,
        thin: (Int64) -> Bool = thinLocalSnapshots
    ) -> (summary: PurgeableSpaceSummary, reclaimedBytes: Int64, note: String) {
        let before = measure()
        let note: String
        var after = before
        var freeChange: Int64 = 0
        if !before.snapshotReadingAvailable {
            note = "Could not read local Time Machine snapshots. Nothing was changed."
        } else if !before.canThinLocalSnapshots {
            note = "No local Time Machine snapshots to thin. macOS manages the remaining purgeable space."
        } else {
            let accepted = thin(max(1, min(targetBytes, before.purgeableBytes)))
            after = measure()
            if before.totalCapacity > 0 && after.totalCapacity == before.totalCapacity {
                freeChange = max(0, after.strictAvailable - before.strictAvailable)
            }
            if !accepted {
                note = "macOS did not confirm the snapshot request. Refresh the reading before retrying."
            } else if !after.snapshotReadingAvailable {
                note = "macOS accepted the request, but the follow-up snapshot reading failed."
            } else {
                let gone = Set(before.localSnapshots.filter { $0.hasPrefix("com.apple.TimeMachine.") })
                    .subtracting(after.localSnapshots).count
                let observed = freeChange > 0
                    ? " Free space measured \(freeChange.sizeDescription) higher after the request."
                    : " No increase in free space was measured."
                note = (gone > 0
                    ? "\(gone) local Time Machine snapshot\(gone == 1 ? " is" : "s are") no longer listed."
                    : "No local Time Machine snapshots were removed.") + observed
            }
        }
        after.lastReclaimNote = note
        return (after, freeChange, note)
    }

    private static func thinLocalSnapshots(_ bytes: Int64) -> Bool {
        runTool(["thinlocalsnapshots", "/", String(bytes), "4"], timeout: 25) != nil
    }

    private static func runTool(_ args: [String], timeout: Double) -> String? {
        let path = "/usr/bin/tmutil"
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: path) else { return nil }
        let folder = fm.temporaryDirectory.appendingPathComponent("Housekeeper-SnapshotProbe-" + UUID().uuidString)
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch {
            return nil
        }
        defer { try? fm.removeItem(at: folder) }
        let capture = folder.appendingPathComponent("stdout")
        guard fm.createFile(atPath: capture.path, contents: nil),
              let handle = try? FileHandle(forWritingTo: capture) else { return nil }
        defer { try? handle.close() }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = handle
        proc.standardError = FileHandle.nullDevice

        let done = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in done.signal() }
        do {
            try proc.run()
        } catch {
            return nil
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            proc.terminate()
            return nil
        }
        guard proc.terminationReason == .exit, proc.terminationStatus == 0 else { return nil }
        return try? String(contentsOf: capture, encoding: .utf8)
    }
}
