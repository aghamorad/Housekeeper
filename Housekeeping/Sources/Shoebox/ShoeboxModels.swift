// Housekeeper — Shoebox Checker Data Models & Generic Configuration
//
// Plain-English project archive & build-clutter hygiene models.
// All personal workspace paths stay outside source control (selected via
// folder picker or read from an optional local config file in ~/.config/).

import Foundation

enum ShoeboxCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case keepLatestReleases = "keep_latest_releases"
    case ephemeralBuilds = "ephemeral_builds"
    case reproducibleCaches = "reproducible_caches"
    case oldMediaRenders = "old_media_renders"
    case gitLFSCache = "git_lfs_cache"
    case closedProofHistory = "closed_proof_history"
    case datedSnapshots = "dated_snapshots"
    case signpostHygiene = "signpost_hygiene"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .keepLatestReleases: return "Older Releases"
        case .ephemeralBuilds: return "Temporary Builds"
        case .reproducibleCaches: return "Rebuildable Caches"
        case .oldMediaRenders: return "Old Film Scores & Renders"
        case .gitLFSCache: return "Git LFS Download Cache"
        case .closedProofHistory: return "Closed Book Proof History"
        case .datedSnapshots: return "Dated Backup Snapshots"
        case .signpostHygiene: return "Project Signpost Hygiene"
        }
    }

    var systemImage: String {
        switch self {
        case .keepLatestReleases: return "shippingbox"
        case .ephemeralBuilds: return "hammer"
        case .reproducibleCaches: return "arrow.triangle.2.circlepath.circle"
        case .oldMediaRenders: return "film.stack"
        case .gitLFSCache: return "externaldrive.badge.icloud"
        case .closedProofHistory: return "books.vertical"
        case .datedSnapshots: return "clock.arrow.circlepath"
        case .signpostHygiene: return "doc.text.magnifyingglass"
        }
    }

    /// Whether this category is optional/review-oriented and never auto-checked.
    var isOptionalReviewCategory: Bool {
        switch self {
        case .oldMediaRenders, .gitLFSCache, .closedProofHistory, .datedSnapshots, .signpostHygiene:
            return true
        case .keepLatestReleases, .ephemeralBuilds, .reproducibleCaches:
            return false
        }
    }

    /// Plain-English summary suitable for non-technical users.
    var plainExplanation: String {
        switch self {
        case .keepLatestReleases:
            return "Older packaged release versions superseded by newer releases you already have."
        case .ephemeralBuilds:
            return "Temporary staging, hotfix, or candidate build folders left behind after testing."
        case .reproducibleCaches:
            return "Intermediate build folders that can be rebuilt from source and sit next to verified release checksums."
        case .oldMediaRenders:
            return "Earlier music scores or intermediate renders replaced by a documented newer cut. Masters and raw recordings stay protected."
        case .gitLFSCache:
            return "Read-only inspection of cached large Git LFS files already verified on the remote server. Never deletes .git/lfs directly."
        case .closedProofHistory:
            return "Archived print proofs from finished books. Protected unless a separate, independent backup copy is positively verified."
        case .datedSnapshots:
            return "Older dated snapshot folders superseded by newer verified backup sets."
        case .signpostHygiene:
            return "Oversized or outdated project handoff notes that still reference moved or missing folders."
        }
    }

    /// Whether items in this category may ever be moved to Trash by Shoebox Checker.
    var supportsTrashMove: Bool {
        switch self {
        case .gitLFSCache, .signpostHygiene:
            return false
        case .keepLatestReleases, .ephemeralBuilds, .reproducibleCaches,
             .oldMediaRenders, .closedProofHistory, .datedSnapshots:
            return true
        }
    }
}

enum ShoeboxDisposition: String, CaseIterable, Identifiable, Codable, Sendable {
    case safeCandidate = "safe_candidate"
    case needsReview = "needs_review"
    case protected = "protected"
    case insufficientEvidence = "insufficient_evidence"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .safeCandidate: return "Safe to Move"
        case .needsReview: return "Needs Review"
        case .protected: return "Protected"
        case .insufficientEvidence: return "Not Enough Evidence"
        }
    }

    var systemImage: String {
        switch self {
        case .safeCandidate: return "checkmark.shield"
        case .needsReview: return "eye.circle"
        case .protected: return "lock.shield"
        case .insufficientEvidence: return "questionmark.circle"
        }
    }

    var shortGuidance: String {
        switch self {
        case .safeCandidate:
            return "Supported by positive evidence. Moving to Trash is recoverable with a written journal."
        case .needsReview:
            return "Optional or advisory item. Read the note carefully before choosing to move anything."
        case .protected:
            return "Kept untouched because it is a final deliverable, currently deployed, git-tracked, active, or linked live."
        case .insufficientEvidence:
            return "Held back automatically because required proof, backups, or drive access could not be verified."
        }
    }

    var canSelectForMove: Bool {
        switch self {
        case .safeCandidate, .needsReview:
            return true
        case .protected, .insufficientEvidence:
            return false
        }
    }
}

struct ShoeboxSymlinkImpact: Identifiable, Equatable, Hashable, Sendable {
    var id: String { linkPath.path }
    let linkPath: URL
    let rawDestination: String
    let resolvedTarget: URL?
    let isLiveActiveLink: Bool
    let isObsoleteArchiveLink: Bool
    let isBrokenOrCycle: Bool
    let pointsToDescendant: Bool
    let note: String
}

struct ShoeboxItemFingerprint: Equatable, Hashable, Sendable {
    let exists: Bool
    let isDirectory: Bool
    let isSymlink: Bool
    let deviceID: UInt64
    let inode: UInt64
    let modificationTime: TimeInterval
    let entryCount: Int
    let deduplicatedBytes: Int64
}

struct ShoeboxCandidate: Identifiable, Equatable, Sendable {
    let id: String
    let projectName: String
    let displayName: String
    let path: URL
    let category: ShoeboxCategory
    let disposition: ShoeboxDisposition
    let bytes: Int64
    let fileCount: Int
    /// Concise, single-sentence plain-English explanation.
    let explanation: String
    let whatRemains: String
    let whatCouldGoWrong: String
    let undoGuidance: String
    let dependentSymlinks: [ShoeboxSymlinkImpact]
    let fingerprint: ShoeboxItemFingerprint
    let signpostGuidance: String?
    let lfsPreviewCommand: String?

    var canMoveToTrash: Bool {
        category.supportsTrashMove && disposition.canSelectForMove && !hasBlockingLiveSymlink
    }

    var hasBlockingLiveSymlink: Bool {
        dependentSymlinks.contains { $0.isLiveActiveLink || $0.isBrokenOrCycle }
    }

    var eligibleObsoleteSymlinks: [ShoeboxSymlinkImpact] {
        dependentSymlinks.filter { $0.isObsoleteArchiveLink && !$0.isLiveActiveLink && !$0.isBrokenOrCycle }
    }
}

struct ShoeboxUnavailableRoot: Identifiable, Equatable, Sendable {
    var id: String { path.path }
    let path: URL
    let reason: String
}

struct ShoeboxScanReport: Equatable, Sendable {
    let scannedAt: Date
    let rootsScanned: [URL]
    let unavailableRoots: [ShoeboxUnavailableRoot]
    let candidates: [ShoeboxCandidate]
    let symlinkCoverageIncomplete: Bool
    let symlinkCoverageNote: String?
    let totalSafeBytes: Int64
    let totalReviewBytes: Int64
    let elapsedSeconds: TimeInterval

    static let empty = ShoeboxScanReport(
        scannedAt: Date(),
        rootsScanned: [],
        unavailableRoots: [],
        candidates: [],
        symlinkCoverageIncomplete: false,
        symlinkCoverageNote: nil,
        totalSafeBytes: 0,
        totalReviewBytes: 0,
        elapsedSeconds: 0
    )

    func candidates(for disposition: ShoeboxDisposition) -> [ShoeboxCandidate] {
        candidates.filter { $0.disposition == disposition }
    }
}

struct ShoeboxScanConfig: Equatable, Sendable {
    var roots: [URL]
    var keepReleases: Int = 1
    var keepSnapshots: Int = 2
    var includeOptionalCategories: Set<ShoeboxCategory> = []
    var symlinkScanRoots: [URL] = []
    var independentBackupRoots: [URL] = []
    var deployedAppDirectories: [URL] = [URL(fileURLWithPath: "/Applications", isDirectory: true)]
    var journalDirectory: URL = ShoeboxScanConfig.defaultJournalDirectory()
    /// Optional explicit same-volume Trash root override used strictly in isolated tests.
    var testTrashRootOverride: URL? = nil
    /// Active build grace window in seconds (recent builds stay protected).
    var activeBuildGraceSeconds: TimeInterval = 600
    /// Optional explicit git-lfs binary override for testing unavailable/mock environments.
    var gitBinaryPath: String = "/usr/bin/git"
    var allowSystemGitLFSProbe: Bool = true

    static func defaultJournalDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("Housekeeper", isDirectory: true)
            .appendingPathComponent("Shoebox Journals", isDirectory: true)
    }

    static func defaultConfigFileURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/housekeeper/shoebox.json")
    }
}

/// Optional local-only JSON configuration loaded from `~/.config/housekeeper/shoebox.json`
/// so users can pre-register workspace roots without hardcoding private paths in source.
struct ShoeboxLocalConfigFile: Codable, Sendable {
    var roots: [String]?
    var symlinkScanRoots: [String]?
    var independentBackupRoots: [String]?
    var keepReleases: Int?
    var keepSnapshots: Int?
    var journalDirectory: String?
}

struct ShoeboxMovePreview: Identifiable, Equatable, Sendable {
    var id: String { journalPreviewPath.path }
    let createdAt: Date
    let selectedCandidates: [ShoeboxCandidate]
    let bundledObsoleteSymlinks: [ShoeboxSymlinkImpact]
    let deduplicatedBytes: Int64
    let deduplicatedFileCount: Int
    let skippedNestedCount: Int
    let journalPreviewPath: URL
}

enum ShoeboxMoveOutcomeStatus: String, Equatable, Sendable {
    case moved
    case skippedChanged
    case blockedLiveSymlink
    case blockedCrossVolume
    case blockedUnconfirmed
    case blockedNotMovable
    case failedPermission
    case failedJournal
    case interrupted
    case failedOther
}

struct ShoeboxMoveItemOutcome: Identifiable, Equatable, Sendable {
    var id: String { candidateID }
    let candidateID: String
    let originalPath: URL
    let recoveryPath: URL?
    let bytes: Int64
    let status: ShoeboxMoveOutcomeStatus
    let reason: String
    let movedObsoleteSymlinks: [(original: URL, recovery: URL)]

    static func == (lhs: ShoeboxMoveItemOutcome, rhs: ShoeboxMoveItemOutcome) -> Bool {
        lhs.candidateID == rhs.candidateID &&
        lhs.originalPath == rhs.originalPath &&
        lhs.recoveryPath == rhs.recoveryPath &&
        lhs.bytes == rhs.bytes &&
        lhs.status == rhs.status &&
        lhs.reason == rhs.reason &&
        lhs.movedObsoleteSymlinks.count == rhs.movedObsoleteSymlinks.count
    }
}

struct ShoeboxMoveResult: Equatable, Sendable {
    let executedAt: Date
    let outcomes: [ShoeboxMoveItemOutcome]
    let journalPath: URL?
    let trashBucketPath: URL?
    let newDanglingSymlinksDetected: Int
    let summaryMessage: String

    var movedCount: Int { outcomes.filter { $0.status == .moved }.count }
    var movedBytes: Int64 { outcomes.filter { $0.status == .moved }.reduce(0) { $0 + $1.bytes } }
    var failedOrBlockedCount: Int { outcomes.filter { $0.status != .moved }.count }
}

/// Plain-English formatter for sizes used consistently across Shoebox Checker.
enum ShoeboxFormatting {
    nonisolated static func bytesString(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB, .useTB]
        formatter.countStyle = .file
        formatter.includesUnit = true
        return formatter.string(fromByteCount: max(0, bytes))
    }
}
