// Housekeeping — Clean Up: the Trash, read and (only on request) emptied

import Foundation
import Darwin

/// A confirmation approves specific entries in one Trash, not a path that
/// might contain different files by the time the dialog is answered.
struct TrashReview: Equatable, Sendable {
    struct Identity: Hashable, Sendable {
        let device: dev_t
        let inode: ino_t
        let type: mode_t
        let birthSeconds: Int
        let birthNanos: Int
        init(_ value: stat) {
            device = value.st_dev; inode = value.st_ino; type = value.st_mode & S_IFMT
            birthSeconds = value.st_birthtimespec.tv_sec; birthNanos = value.st_birthtimespec.tv_nsec
        }
    }
    struct Entry: Equatable, Sendable {
        let name: String
        let identity: Identity
        let seconds: Int
        let nanos: Int
        let linkCount: nlink_t
        let modifiedSeconds: Int
        let modifiedNanos: Int
        let children: [Entry]
        let bytes: Int64
        init(_ name: String, _ info: stat, children: [Entry]) {
            self.name = name; identity = Identity(info)
            seconds = info.st_ctimespec.tv_sec; nanos = info.st_ctimespec.tv_nsec
            linkCount = info.st_nlink; modifiedSeconds = info.st_mtimespec.tv_sec; modifiedNanos = info.st_mtimespec.tv_nsec
            self.children = children
            bytes = identity.type == S_IFREG ? info.st_blocks * 512 : children.reduce(0) { $0 + $1.bytes }
        }
        func matches(_ info: stat, linksRemoved: Int = 0) -> Bool {
            guard identity == Identity(info) else { return false }
            if seconds == info.st_ctimespec.tv_sec && nanos == info.st_ctimespec.tv_nsec { return true }
            // Unlinking another reviewed name for this same inode changes its
            // ctime, but not its contents or modification time.
            return linksRemoved > 0 && identity.type == S_IFREG &&
                Int(info.st_nlink) + linksRemoved == Int(linkCount) &&
                info.st_mtimespec.tv_sec == modifiedSeconds && info.st_mtimespec.tv_nsec == modifiedNanos
        }
    }
    let root: Identity
    let items: [Entry]
}

struct TrashService {
    let home: URL
    init(home: URL = FileManager.default.homeDirectoryForCurrentUser) { self.home = home.standardizedFileURL }
    var trashURL: URL { home.appendingPathComponent(".Trash", isDirectory: true) }

    struct EmptyResult: Sendable {
        var removedCount = 0
        var removedBytes: Int64 = 0
        var failures: [String] = []
    }

    static func summary() -> TrashSummary { TrashService().read() }

    func read() -> TrashSummary {
        do {
            return try withTrash { fd in
                let review = try snapshot(fd)
                return TrashSummary(count: review.items.count, size: review.items.reduce(0) { $0 + $1.bytes }, review: review)
            }
        } catch { return TrashSummary(unreadable: true, failureReason: error.localizedDescription) }
    }

    func empty(reviewed: TrashSummary, progress: @Sendable (Int, Int) -> Void = { _, _ in }) -> EmptyResult {
        var result = EmptyResult()
        do {
            guard !reviewed.unreadable, let review = reviewed.review else { throw Refusal.unreadable }
            try withTrash { fd in
                guard try snapshot(fd) == review else { throw Refusal.changed }
                var linksRemoved: [TrashReview.Identity: Int] = [:]
                for (offset, item) in review.items.enumerated() {
                    progress(offset, review.items.count)
                    try Task.checkCancellation()
                    try remove(item, from: fd, linksRemoved: &linksRemoved)
                    result.removedCount += 1
                    result.removedBytes += item.bytes
                }
                progress(review.items.count, review.items.count)
            }
        } catch { result.failures.append(error.localizedDescription) }
        return result
    }

    private enum Refusal: LocalizedError {
        case changed, unreadable, tooLarge
        var errorDescription: String? {
            switch self {
            case .changed: return "The Trash changed. Removal stopped. Review its current contents before trying again."
            case .unreadable: return "Could not safely read everything in the home Trash. Use Finder to review it."
            case .tooLarge: return "This Trash is too large to verify safely here. Review and empty it in Finder."
            }
        }
    }

    private var directoryFlags: Int32 { O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC }

    private func withTrash<T>(_ body: (Int32) throws -> T) throws -> T {
        let fd = open(trashURL.path, directoryFlags)
        guard fd >= 0 else { throw Refusal.unreadable }
        defer { close(fd) }
        return try body(fd)
    }

    private func snapshot(_ fd: Int32) throws -> TrashReview {
        var root = stat(), budget = 100_000
        guard fstat(fd, &root) == 0 else { throw Refusal.unreadable }
        return try TrashReview(root: .init(root), items: list(fd, device: root.st_dev, depth: 0, budget: &budget))
    }

    private func list(_ parent: Int32, device: dev_t, depth: Int, budget: inout Int) throws -> [TrashReview.Entry] {
        try Task.checkCancellation()
        guard depth < 128 else { throw Refusal.tooLarge }
        let copy = openat(parent, ".", directoryFlags)
        guard copy >= 0 else { throw Refusal.unreadable }
        guard let dir = fdopendir(copy) else { close(copy); throw Refusal.unreadable }
        defer { closedir(dir) }
        var entries: [TrashReview.Entry] = []
        while true {
            try Task.checkCancellation()
            errno = 0
            guard let raw = readdir(dir) else {
                if errno != 0 { throw Refusal.unreadable }; break
            }
            let name = withUnsafeBytes(of: &raw.pointee.d_name) {
                String(validatingCString: $0.baseAddress!.assumingMemoryBound(to: CChar.self))
            }
            guard let name else { throw Refusal.unreadable }
            if name == "." || name == ".." || (depth == 0 && name == ".DS_Store") { continue }
            guard budget > 0 else { throw Refusal.tooLarge }
            budget -= 1
            var info = stat()
            guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_dev == device else { throw Refusal.unreadable }
            var children: [TrashReview.Entry] = []
            if info.st_mode & S_IFMT == S_IFDIR {
                let child = openat(parent, name, directoryFlags)
                guard child >= 0 else { throw Refusal.unreadable }
                defer { close(child) }
                var opened = stat()
                guard fstat(child, &opened) == 0, TrashReview.Identity(opened) == TrashReview.Identity(info) else { throw Refusal.changed }
                children = try list(child, device: device, depth: depth + 1, budget: &budget)
            }
            entries.append(.init(name, info, children: children))
        }
        return entries.sorted { $0.name.utf8.lexicographicallyPrecedes($1.name.utf8) }
    }

    /// Never remove a directory recursively by path. Unlink only reviewed
    /// leaves, then remove the now-empty directory. An unexpected new child
    /// therefore survives even if it arrives after preflight.
    private func remove(_ item: TrashReview.Entry, from parent: Int32, linksRemoved: inout [TrashReview.Identity: Int]) throws {
        try Task.checkCancellation()
        var info = stat()
        guard fstatat(parent, item.name, &info, AT_SYMLINK_NOFOLLOW) == 0, item.matches(info, linksRemoved: linksRemoved[item.identity] ?? 0) else { throw Refusal.changed }
        let isDirectory = item.identity.type == S_IFDIR
        if isDirectory {
            let child = openat(parent, item.name, directoryFlags)
            guard child >= 0 else { throw Refusal.unreadable }
            defer { close(child) }
            guard fstat(child, &info) == 0, item.matches(info) else { throw Refusal.changed }
            for entry in item.children { try remove(entry, from: child, linksRemoved: &linksRemoved) }
            guard fstatat(parent, item.name, &info, AT_SYMLINK_NOFOLLOW) == 0, TrashReview.Identity(info) == item.identity else { throw Refusal.changed }
        }
        guard unlinkat(parent, item.name, isDirectory ? AT_REMOVEDIR : 0) == 0 else {
            if errno == ENOTEMPTY { throw Refusal.changed }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        if item.identity.type == S_IFREG && item.linkCount > 1 { linksRemoved[item.identity, default: 0] += 1 }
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
