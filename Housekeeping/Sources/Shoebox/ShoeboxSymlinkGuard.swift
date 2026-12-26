// Housekeeper — Shoebox Checker Symlink-First Guard
//
// Safely inspects live workspaces and cloud-synced folders for symbolic links
// pointing to candidate folders or any of their descendants.
// Resolves relative/absolute links step-by-step, detects chains and cycles,
// distinguishes live links from obsolete historical archive links, and
// guarantees zero dangling links are introduced.

import Foundation
import Darwin

struct ShoeboxSymlinkScanResult: Equatable, Sendable {
    let links: [ShoeboxSymlinkRecord]
    let coverageIncomplete: Bool
    let inaccessiblePaths: [URL]
}

struct ShoeboxSymlinkRecord: Equatable, Hashable, Sendable {
    let linkPath: URL
    let rawDestination: String
    let resolvedTarget: URL?
    let isBroken: Bool
    let isCycle: Bool
    let chainDepth: Int
}

enum ShoeboxSymlinkGuard {
    private struct DevIno: Hashable {
        let dev: UInt64
        let ino: UInt64
    }

    private static let maxSymlinkHops = 32

    private static let archivePathMarkers: [String] = [
        "editorial archive",
        "earlier ",
        "prior candidate",
        "drafts and alternate",
        "old proofs",
        "closed archive",
        "superseded",
        "historical archive"
    ]

    /// Resolves a symbolic link step-by-step without relying on blind traversal,
    /// explicitly detecting broken targets, cycles, and relative paths.
    nonisolated static func resolveSymlinkSafely(_ linkURL: URL) -> ShoeboxSymlinkRecord {
        let fm = FileManager.default
        guard let initialDest = try? fm.destinationOfSymbolicLink(atPath: linkURL.path) else {
            return ShoeboxSymlinkRecord(
                linkPath: linkURL,
                rawDestination: "",
                resolvedTarget: nil,
                isBroken: true,
                isCycle: false,
                chainDepth: 0
            )
        }

        var current = linkURL
        var visitedPaths: Set<String> = [linkURL.standardizedFileURL.path]
        var hops = 0

        while hops < maxSymlinkHops {
            var st = stat()
            if lstat(current.path, &st) != 0 {
                return ShoeboxSymlinkRecord(
                    linkPath: linkURL,
                    rawDestination: initialDest,
                    resolvedTarget: current.standardizedFileURL,
                    isBroken: true,
                    isCycle: false,
                    chainDepth: hops
                )
            }

            if (st.st_mode & S_IFMT) != S_IFLNK {
                let canonical = canonicalizedExistingPath(current) ?? current.standardizedFileURL
                return ShoeboxSymlinkRecord(
                    linkPath: linkURL,
                    rawDestination: initialDest,
                    resolvedTarget: canonical,
                    isBroken: false,
                    isCycle: false,
                    chainDepth: hops
                )
            }

            guard let rawTarget = try? fm.destinationOfSymbolicLink(atPath: current.path) else {
                return ShoeboxSymlinkRecord(
                    linkPath: linkURL,
                    rawDestination: initialDest,
                    resolvedTarget: nil,
                    isBroken: true,
                    isCycle: false,
                    chainDepth: hops
                )
            }

            let nextURL: URL
            if rawTarget.hasPrefix("/") {
                nextURL = URL(fileURLWithPath: rawTarget).standardizedFileURL
            } else {
                nextURL = current.deletingLastPathComponent()
                    .appendingPathComponent(rawTarget)
                    .standardizedFileURL
            }

            hops += 1
            if visitedPaths.contains(nextURL.path) {
                return ShoeboxSymlinkRecord(
                    linkPath: linkURL,
                    rawDestination: initialDest,
                    resolvedTarget: nextURL,
                    isBroken: true,
                    isCycle: true,
                    chainDepth: hops
                )
            }
            visitedPaths.insert(nextURL.path)
            current = nextURL
        }

        return ShoeboxSymlinkRecord(
            linkPath: linkURL,
            rawDestination: initialDest,
            resolvedTarget: current.standardizedFileURL,
            isBroken: true,
            isCycle: true,
            chainDepth: hops
        )
    }

    /// Scans the supplied roots for all symbolic links without following directory symlinks.
    /// Flags incomplete coverage if any root or subfolder cannot be read.
    nonisolated static func scanSymlinks(in roots: [URL], maxDepth: Int = 12) -> ShoeboxSymlinkScanResult {
        var found: [ShoeboxSymlinkRecord] = []
        var inaccessible: [URL] = []
        var visitedDirs: Set<DevIno> = []

        for root in roots {
            var st = stat()
            if lstat(root.path, &st) != 0 {
                inaccessible.append(root)
                continue
            }
            if (st.st_mode & S_IFMT) == S_IFLNK {
                found.append(resolveSymlinkSafely(root))
                continue
            }
            walkDirectory(
                root,
                depth: 0,
                maxDepth: maxDepth,
                visitedDirs: &visitedDirs,
                found: &found,
                inaccessible: &inaccessible
            )
        }

        return ShoeboxSymlinkScanResult(
            links: found,
            coverageIncomplete: !inaccessible.isEmpty,
            inaccessiblePaths: inaccessible
        )
    }

    private nonisolated static func walkDirectory(
        _ dir: URL,
        depth: Int,
        maxDepth: Int,
        visitedDirs: inout Set<DevIno>,
        found: inout [ShoeboxSymlinkRecord],
        inaccessible: inout [URL]
    ) {
        if depth > maxDepth { return }

        var dirStat = stat()
        guard lstat(dir.path, &dirStat) == 0 else {
            inaccessible.append(dir)
            return
        }
        let key = DevIno(dev: UInt64(dirStat.st_dev), ino: UInt64(dirStat.st_ino))
        if visitedDirs.contains(key) { return }
        visitedDirs.insert(key)

        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil,
            options: []
        ) else {
            inaccessible.append(dir)
            return
        }

        for entry in entries {
            let name = entry.lastPathComponent
            if name == ".git" || name == ".Trash" || name == ".Trashes" || name == "node_modules" {
                continue
            }
            var st = stat()
            guard lstat(entry.path, &st) == 0 else {
                inaccessible.append(entry)
                continue
            }
            let fileType = st.st_mode & S_IFMT
            if fileType == S_IFLNK {
                found.append(resolveSymlinkSafely(entry))
            } else if fileType == S_IFDIR {
                walkDirectory(
                    entry,
                    depth: depth + 1,
                    maxDepth: maxDepth,
                    visitedDirs: &visitedDirs,
                    found: &found,
                    inaccessible: &inaccessible
                )
            }
        }
    }

    /// Computes every symlink pointing to `candidatePath` or any descendant inside it.
    nonisolated static func impacts(
        for candidatePath: URL,
        in scan: ShoeboxSymlinkScanResult,
        category: ShoeboxCategory
    ) -> [ShoeboxSymlinkImpact] {
        let canonicalCandidate = canonicalizedExistingPath(candidatePath)?.path
            ?? candidatePath.standardizedFileURL.path
        let candidatePrefix = canonicalCandidate.hasSuffix("/") ? canonicalCandidate : canonicalCandidate + "/"

        var results: [ShoeboxSymlinkImpact] = []

        for record in scan.links {
            // Skip links physically living inside the candidate directory itself;
            // those move with the directory cleanly.
            let linkStd = record.linkPath.standardizedFileURL.path
            if linkStd == canonicalCandidate || linkStd.hasPrefix(candidatePrefix) {
                continue
            }

            let targetPath: String?
            if let resolved = record.resolvedTarget {
                targetPath = resolved.path
            } else {
                targetPath = nil
            }

            let pointsDirect: Bool
            let pointsDescendant: Bool
            if let tPath = targetPath {
                pointsDirect = (tPath == canonicalCandidate)
                pointsDescendant = tPath.hasPrefix(candidatePrefix)
            } else {
                pointsDirect = false
                pointsDescendant = false
            }

            guard pointsDirect || pointsDescendant else { continue }

            if record.isCycle {
                results.append(ShoeboxSymlinkImpact(
                    linkPath: record.linkPath,
                    rawDestination: record.rawDestination,
                    resolvedTarget: record.resolvedTarget,
                    isLiveActiveLink: true,
                    isObsoleteArchiveLink: false,
                    isBrokenOrCycle: true,
                    pointsToDescendant: pointsDescendant,
                    note: "Circular symbolic link involves this folder; removal is blocked."
                ))
                continue
            }

            let isObsolete = (category == .closedProofHistory) && isExplicitArchiveLinkPath(record.linkPath)
            if isObsolete {
                results.append(ShoeboxSymlinkImpact(
                    linkPath: record.linkPath,
                    rawDestination: record.rawDestination,
                    resolvedTarget: record.resolvedTarget,
                    isLiveActiveLink: false,
                    isObsoleteArchiveLink: true,
                    isBrokenOrCycle: record.isBroken,
                    pointsToDescendant: pointsDescendant,
                    note: "Obsolete historical archive link; can move to Trash together with its target."
                ))
            } else {
                let scopeDesc = pointsDescendant ? "a file inside this folder" : "this folder"
                results.append(ShoeboxSymlinkImpact(
                    linkPath: record.linkPath,
                    rawDestination: record.rawDestination,
                    resolvedTarget: record.resolvedTarget,
                    isLiveActiveLink: true,
                    isObsoleteArchiveLink: false,
                    isBrokenOrCycle: record.isBroken,
                    pointsToDescendant: pointsDescendant,
                    note: "Live symbolic link at \(record.linkPath.lastPathComponent) points to \(scopeDesc); moving is blocked."
                ))
            }
        }

        return results
    }

    /// Re-scans `roots` after a move and counts newly dangling symlinks compared to `before`.
    nonisolated static func countNewDanglingLinks(before: ShoeboxSymlinkScanResult, roots: [URL]) -> Int {
        let previouslyBroken = Set(before.links.filter(\.isBroken).map { $0.linkPath.standardizedFileURL.path })
        let after = scanSymlinks(in: roots)
        return after.links.filter { $0.isBroken && !previouslyBroken.contains($0.linkPath.standardizedFileURL.path) }.count
    }

    nonisolated static func isExplicitArchiveLinkPath(_ url: URL) -> Bool {
        let lowered = url.path.lowercased()
        return archivePathMarkers.contains { lowered.contains($0) }
    }

    nonisolated static func canonicalizedExistingPath(_ url: URL) -> URL? {
        guard let resolved = realpath(url.path, nil) else { return nil }
        defer { free(resolved) }
        return URL(fileURLWithPath: String(cString: resolved))
    }
}
