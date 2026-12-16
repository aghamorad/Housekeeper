import Foundation

/// Curated, zero-personal-info troubleshooting recipe loaded from
/// `TroubleshootingPlaybooks.json`.
struct TroubleshootingPlaybook: Codable, Equatable, Identifiable {
    let id: String
    let title: String
    let summary: String
    let keywords: [String]
    let whyItHappens: String
    let checks: [String]
    let fixes: [String]

    func promptBlock() -> String {
        var lines: [String] = []
        lines.append("Playbook: \(title)")
        lines.append("Summary: \(summary)")
        lines.append("Cause: \(whyItHappens)")
        lines.append("What to check:")
        lines.append(contentsOf: checks.map { "- \($0)" })
        lines.append("Steps to fix:")
        lines.append(contentsOf: fixes.map { "- \($0)" })
        return lines.joined(separator: "\n")
    }

    func offlineReply(liveFindings: [String] = []) -> String {
        var sections: [String] = []
        sections.append("**\(title)**\n\(summary)")
        if !liveFindings.isEmpty {
            sections.append("**What I see on this Mac right now:**\n" + liveFindings.map { "• \($0)" }.joined(separator: "\n"))
        }
        sections.append("**Why it happens:** \(whyItHappens)")
        sections.append("**Steps to check & fix:**\n" + fixes.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))
        return sections.joined(separator: "\n\n")
    }
}

private struct TroubleshootingPlaybookCatalog: Codable {
    let version: Int
    let playbooks: [TroubleshootingPlaybook]
}

enum HousekeeperPlaybooks {
    static let shared: [TroubleshootingPlaybook] = loadDefaultCatalog()

    static func load(from url: URL) -> [TroubleshootingPlaybook] {
        guard let data = try? Data(contentsOf: url),
              let catalog = try? JSONDecoder().decode(TroubleshootingPlaybookCatalog.self, from: data) else {
            return []
        }
        return catalog.playbooks
    }

    static func loadDefaultCatalog() -> [TroubleshootingPlaybook] {
        for url in candidateURLs() {
            let loaded = load(from: url)
            if !loaded.isEmpty { return loaded }
        }
        return []
    }

    private static func candidateURLs() -> [URL] {
        var urls: [URL] = []
        if let bundleURL = Bundle.main.url(forResource: "TroubleshootingPlaybooks", withExtension: "json") {
            urls.append(bundleURL)
        }
        if let execPath = ProcessInfo.processInfo.arguments.first {
            let execDir = URL(fileURLWithPath: execPath).deletingLastPathComponent()
            urls.append(
                execDir.deletingLastPathComponent()
                    .appendingPathComponent("Resources/TroubleshootingPlaybooks.json")
            )
        }
        // Source-tree resolution for swiftc test binaries and local runs.
        let sourceURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // Housekeeper
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // Housekeeping
            .appendingPathComponent("Resources/TroubleshootingPlaybooks.json")
        urls.append(sourceURL)
        return urls
    }

    static func match(
        question: String,
        in playbooks: [TroubleshootingPlaybook] = shared,
        limit: Int = 2
    ) -> [TroubleshootingPlaybook] {
        let normalized = normalize(question)
        guard !normalized.isEmpty else { return [] }
        let queryWords = Set(normalized.split(separator: " ").map(String.init))

        let scored: [(playbook: TroubleshootingPlaybook, score: Int)] = playbooks.compactMap { playbook in
            var score = 0
            for rawKeyword in playbook.keywords {
                let keyword = normalize(rawKeyword)
                guard !keyword.isEmpty else { continue }
                if keyword.contains(" ") {
                    if normalized.contains(keyword) {
                        score += 6
                    }
                } else if queryWords.contains(keyword) || (keyword.count >= 5 && normalized.contains(keyword)) {
                    score += 4
                }
            }
            // Require at least one real keyword match so ordinary general questions stay clean.
            guard score >= 4 else { return nil }
            let titleWords = Set(normalize(playbook.title).split(separator: " ").map(String.init))
            score += queryWords.intersection(titleWords).filter { $0.count >= 4 }.count
            return (playbook, score)
        }

        return scored
            .sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                return $0.playbook.id < $1.playbook.id
            }
            .prefix(limit)
            .map(\.playbook)
    }

    static func promptContext(
        for question: String,
        in playbooks: [TroubleshootingPlaybook] = shared
    ) -> String? {
        let matches = match(question: question, in: playbooks, limit: 2)
        guard !matches.isEmpty else { return nil }
        return matches.map { $0.promptBlock() }.joined(separator: "\n\n")
    }

    private static func normalize(_ text: String) -> String {
        let lowered = text.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "wi-fi", with: "wifi")
        let scalars = lowered.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) || scalar == "'" || scalar == "." {
                return Character(scalar)
            }
            return " "
        }
        return String(scalars)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}
