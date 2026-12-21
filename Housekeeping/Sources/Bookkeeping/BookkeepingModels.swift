import Foundation

// MARK: - Sources

enum BookmarkSourceKind: String, Codable, Hashable {
    case safari
    case chrome
    case htmlFile
    case zipFile
    case csvFile

    var label: String {
        switch self {
        case .safari: return "Safari"
        case .chrome: return "Chrome"
        case .htmlFile: return "HTML Export"
        case .zipFile: return "Safari ZIP"
        case .csvFile: return "CSV File"
        }
    }

    var systemImage: String {
        switch self {
        case .safari: return "safari"
        case .chrome: return "globe"
        case .htmlFile: return "doc.text"
        case .zipFile: return "doc.zipper"
        case .csvFile: return "tablecells"
        }
    }
}

struct BookmarkSourceInfo: Identifiable, Hashable {
    let id: String
    let kind: BookmarkSourceKind
    let name: String
    let detail: String
    let fileURL: URL
    var isSelected: Bool
    let isReadable: Bool
    let unreadableReason: String?

    init(
        id: String,
        kind: BookmarkSourceKind,
        name: String,
        detail: String,
        fileURL: URL,
        isSelected: Bool = true,
        isReadable: Bool = true,
        unreadableReason: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.detail = detail
        self.fileURL = fileURL
        self.isSelected = isSelected
        self.isReadable = isReadable
        self.unreadableReason = unreadableReason
    }
}

// MARK: - Raw & Organized Bookmarks

struct RawBookmarkRecord: Hashable {
    let sourceName: String
    let folderPath: [String]
    let title: String
    let url: String
    let addDate: Date?
}

struct BookmarkItem: Identifiable, Hashable, Codable {
    let id: UUID
    var title: String
    let originalTitle: String
    let url: String
    let normalizedURL: String
    let domain: String
    var parentFolder: String
    var subFolder: String
    let sources: [String]
    let originalFolders: [String]
    let copiesMerged: Int
    let addDate: Date?
    var aiSuggested: Bool
    var aiReason: String?
    var needsReview: Bool

    var shelfPath: String {
        subFolder.isEmpty ? parentFolder : "\(parentFolder) / \(subFolder)"
    }
}

struct BookmarkShelf: Identifiable, Hashable {
    let id: String
    let parent: String
    let sub: String
    let items: [BookmarkItem]

    var displayName: String {
        sub.isEmpty ? parent : "\(parent) / \(sub)"
    }
}

// MARK: - Organizer Brain & Modes

enum BookkeepingBrainKind: String, CaseIterable, Identifiable, Hashable {
    case rulesOnly
    case appleFoundation
    case localOllama
    case localOMLX
    case customAPI

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rulesOnly: return "Rules Only (Instant)"
        case .appleFoundation: return "Apple Foundation (On-Device)"
        case .localOllama: return "Ollama (Local)"
        case .localOMLX: return "oMLX (Local)"
        case .customAPI: return "Custom OpenAI-Compatible API"
        }
    }

    var shortSummary: String {
        switch self {
        case .rulesOnly:
            return "Zero AI. Normalizes URLs, removes duplicates, strips emojis, and sorts into clean 2-level shelves."
        case .appleFoundation:
            return "Private on-device macOS model. Zero download, zero API key, nothing leaves your Mac."
        case .localOllama:
            return "Uses a model already running in Ollama on localhost:11434."
        case .localOMLX:
            return "Uses a model already running in oMLX on localhost:8000."
        case .customAPI:
            return "Sends only domain, title, and old folder name to your own endpoint with your key."
        }
    }

    var usesAI: Bool {
        self != .rulesOnly
    }
}

enum BookkeepingMode: String, CaseIterable, Identifiable, Hashable {
    case stepByStep
    case organizeAll

    var id: String { rawValue }

    var title: String {
        switch self {
        case .stepByStep: return "Step by Step"
        case .organizeAll: return "Organize All at Once"
        }
    }

    var summary: String {
        switch self {
        case .stepByStep:
            return "Review one shelf at a time. Approve, rename, or move anything before moving on."
        case .organizeAll:
            return "Run the full merge and organization in one pass. You can still undo or edit before exporting."
        }
    }
}

struct BookkeepingSnapshot {
    let items: [BookmarkItem]
    let label: String
}

struct BookkeepingExportResult: Identifiable, Hashable {
    let id = UUID()
    let directory: URL
    let htmlURL: URL
    let csvURL: URL
    let reportURL: URL
    let itemCount: Int
    let duplicatesRemoved: Int
}

struct BookkeepingMergeStats: Hashable {
    let rawCount: Int
    let uniqueCount: Int
    let duplicatesRemoved: Int
    let titlesCleaned: Int
    let parentFolderCount: Int
    let shelfCount: Int
    let needsReviewCount: Int
}
