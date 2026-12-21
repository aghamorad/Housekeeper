import AppKit
import Foundation

/// Deterministic merge, deduplication, title cleanup, and 2-level bookkeeping shelf engine.
enum BookkeepingEngine {

    static let trackingParams: Set<String> = [
        "utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content",
        "utm_id", "fbclid", "gclid", "igshid", "mc_cid", "mc_eid", "ref_src", "si"
    ]

    static let parentOrder: [String] = [
        "Downloads and Media",
        "Research and Academia",
        "Iran and Persian",
        "Reading List",
        "AI Services and Coding",
        "Tools and Infrastructure",
        "Finance and Work",
        "Culture and Leisure",
        "Bookmarklets",
        "Needs Review"
    ]

    // MARK: - Merge & Deduplicate

    static func mergeAndOrganize(_ rawRecords: [RawBookmarkRecord]) -> (items: [BookmarkItem], stats: BookkeepingMergeStats) {
        var groups: [String: [RawBookmarkRecord]] = [:]
        var keyOrder: [String] = []

        for record in rawRecords {
            let norm = normalizeURL(record.url)
            let key = norm.isEmpty ? "__empty__:\(record.title):\(record.sourceName)" : norm
            if groups[key] == nil {
                keyOrder.append(key)
            }
            groups[key, default: []].append(record)
        }

        var items: [BookmarkItem] = []
        var titlesCleaned = 0

        for key in keyOrder {
            guard let records = groups[key], !records.isEmpty else { continue }
            let bestURL = preferredURL(records.map(\.url))
            let cleanedCandidates = records.map { cleanTitle($0.title, url: bestURL) }
                .sorted { titleSortScore($0, url: bestURL) < titleSortScore($1, url: bestURL) }
            let bestTitle = cleanedCandidates.first ?? "Untitled Bookmark"
            let rawFirst = records.first?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if records.contains(where: { $0.title.trimmingCharacters(in: .whitespacesAndNewlines) != bestTitle }) {
                titlesCleaned += 1
            }

            let shelf = pickShelf(folderPaths: records.map(\.folderPath), url: bestURL, title: bestTitle)
            let sources = Array(Set(records.map(\.sourceName))).sorted()
            let origFolders = Array(Set(records.map { record -> String in
                let clean = record.folderPath.map { stripEmoji($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty && $0 != "Bookmarks Bar" && $0 != "Favorites" }
                return clean.isEmpty ? "(Root)" : clean.joined(separator: " / ")
            })).sorted()

            let earliestDate = records.compactMap(\.addDate).min()
            let domain = extractDomain(bestURL)

            items.append(
                BookmarkItem(
                    id: UUID(),
                    title: bestTitle,
                    originalTitle: rawFirst.isEmpty ? bestTitle : rawFirst,
                    url: bestURL,
                    normalizedURL: key,
                    domain: domain,
                    parentFolder: shelf.parent,
                    subFolder: shelf.sub,
                    sources: sources,
                    originalFolders: origFolders,
                    copiesMerged: records.count,
                    addDate: earliestDate,
                    aiSuggested: false,
                    aiReason: nil,
                    needsReview: shelf.parent == "Needs Review"
                )
            )
        }

        items = foldSingleItemSubfolders(items)
        items.sort {
            if $0.parentFolder != $1.parentFolder {
                return parentRank($0.parentFolder) < parentRank($1.parentFolder)
            }
            if $0.subFolder != $1.subFolder {
                return $0.subFolder.localizedStandardCompare($1.subFolder) == .orderedAscending
            }
            return $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }

        let stats = computeStats(items: items, rawCount: rawRecords.count, titlesCleaned: titlesCleaned)
        return (items, stats)
    }

    static func computeStats(items: [BookmarkItem], rawCount: Int, titlesCleaned: Int = 0) -> BookkeepingMergeStats {
        let parents = Set(items.map(\.parentFolder))
        let shelves = Set(items.map(\.shelfPath))
        let needsReview = items.filter { $0.parentFolder == "Needs Review" }.count
        return BookkeepingMergeStats(
            rawCount: rawCount,
            uniqueCount: items.count,
            duplicatesRemoved: max(0, rawCount - items.count),
            titlesCleaned: titlesCleaned,
            parentFolderCount: parents.count,
            shelfCount: shelves.count,
            needsReviewCount: needsReview
        )
    }

    static func groupIntoShelves(_ items: [BookmarkItem]) -> [BookmarkShelf] {
        let grouped = Dictionary(grouping: items) { "\($0.parentFolder)||\($0.subFolder)" }
        return grouped.compactMap { key, list -> BookmarkShelf? in
            guard let first = list.first else { return nil }
            let sorted = list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            return BookmarkShelf(id: key, parent: first.parentFolder, sub: first.subFolder, items: sorted)
        }
        .sorted {
            if $0.parent != $1.parent {
                return parentRank($0.parent) < parentRank($1.parent)
            }
            return $0.sub.localizedStandardCompare($1.sub) == .orderedAscending
        }
    }

    // MARK: - Single-Item Subfolder Folding

    /// Good bookkeeping never creates a subfolder for a single link.
    static func foldSingleItemSubfolders(_ items: [BookmarkItem]) -> [BookmarkItem] {
        var counts: [String: Int] = [:]
        for item in items where !item.subFolder.isEmpty {
            counts["\(item.parentFolder)||\(item.subFolder)", default: 0] += 1
        }
        var updated = items
        for i in updated.indices {
            guard !updated[i].subFolder.isEmpty else { continue }
            let key = "\(updated[i].parentFolder)||\(updated[i].subFolder)"
            if (counts[key] ?? 0) == 1 {
                updated[i].subFolder = fallbackSibling(for: updated[i].parentFolder)
            }
        }
        return updated
    }

    private static func fallbackSibling(for parent: String) -> String {
        switch parent {
        case "Downloads and Media": return "General Downloads"
        case "Research and Academia": return "Oxford and General Academia"
        case "Iran and Persian": return "General Persian"
        case "Reading List": return "Long Reads and Essays"
        case "AI Services and Coding": return "AI and Coding Tools"
        case "Tools and Infrastructure": return "Writing, Media and Social Tools"
        case "Finance and Work": return "Remote Jobs and Freelance"
        case "Culture and Leisure": return "Shopping and Services"
        default: return ""
        }
    }

    // MARK: - URL & Title Cleanup

    static func normalizeURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.lowercased().hasPrefix("javascript:") { return trimmed }
        guard var comps = URLComponents(string: trimmed),
              let scheme = comps.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else { return trimmed }

        var host = (comps.host ?? "").lowercased()
        if host.hasPrefix("www.") { host = String(host.dropFirst(4)) }
        var path = comps.path.replacingOccurrences(of: "/+", with: "/", options: .regularExpression)
        if path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        let filteredItems = comps.queryItems?
            .filter { !trackingParams.contains($0.name.lowercased()) }
            .sorted { ($0.name, $0.value ?? "") < ($1.name, $1.value ?? "") }

        comps.scheme = nil
        comps.host = host
        comps.path = path
        comps.queryItems = (filteredItems?.isEmpty == false) ? filteredItems : nil
        let result = comps.string ?? trimmed
        return result.hasPrefix("//") ? String(result.dropFirst(2)) : result
    }

    static func preferredURL(_ urls: [String]) -> String {
        let cleaned: [String] = urls.compactMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            if !trimmed.lowercased().hasPrefix("http://") && !trimmed.lowercased().hasPrefix("https://") {
                return trimmed
            }
            guard var comps = URLComponents(string: trimmed) else { return trimmed }
            comps.scheme = comps.scheme?.lowercased()
            let filtered = comps.queryItems?.filter { !trackingParams.contains($0.name.lowercased()) }
            comps.queryItems = (filtered?.isEmpty == false) ? filtered : nil
            return comps.string ?? trimmed
        }
        return cleaned.sorted {
            let aHTTPS = $0.hasPrefix("https://") ? 0 : 1
            let bHTTPS = $1.hasPrefix("https://") ? 0 : 1
            if aHTTPS != bHTTPS { return aHTTPS < bHTTPS }
            return $0.count < $1.count
        }.first ?? ""
    }

    static func cleanTitle(_ raw: String, url: String) -> String {
        var title = BookkeepingParser.decodeHTMLEntities(raw)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let clutterSuffixes = [" - Home", " | Home", " — Home", " - Official Site", " | Official Site"]
        for suffix in clutterSuffixes {
            if title.hasSuffix(suffix), title.count > suffix.count + 3 {
                title = String(title.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        if title.isEmpty || title.lowercased() == url.lowercased() || title.lowercased() == url.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/")) {
            if url.lowercased().hasPrefix("javascript:") { return "Bookmarklet" }
            let host = extractDomain(url).replacingOccurrences(of: "www.", with: "")
            let pathLast = URL(string: url)?.lastPathComponent.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? ""
            if !host.isEmpty && !pathLast.isEmpty { return "\(host) — \(pathLast)" }
            if !host.isEmpty { return host }
            return "Untitled Bookmark"
        }
        return title
    }

    static func stripEmoji(_ text: String) -> String {
        let filtered = text.unicodeScalars.filter { scalar in
            if scalar.properties.isEmojiPresentation { return false }
            if scalar.value == 0xFE0F || scalar.value == 0x200D { return false }
            if (0x2600...0x27BF).contains(scalar.value) { return false }
            if (0x1F1E6...0x1F1FF).contains(scalar.value) { return false }
            return true
        }
        return String(String.UnicodeScalarView(filtered)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func titleSortScore(_ title: String, url: String) -> (Int, Int, Int) {
        let isURL = (title.isEmpty || title.hasPrefix("http://") || title.hasPrefix("https://") || title == url) ? 1 : 0
        let hasEmoji = title.unicodeScalars.contains { $0.properties.isEmojiPresentation } ? 1 : 0
        return (isURL, hasEmoji, abs(title.count - 42))
    }

    static func extractDomain(_ url: String) -> String {
        if url.lowercased().hasPrefix("javascript:") { return "javascript" }
        return URLComponents(string: url)?.host?.lowercased() ?? ""
    }

    static func parentRank(_ parent: String) -> Int {
        parentOrder.firstIndex(of: parent) ?? parentOrder.count
    }

    // MARK: - 2-Level Shelf Classifier (Zero Emojis)

    static func pickShelf(folderPaths: [[String]], url: String, title: String) -> (parent: String, sub: String) {
        if url.lowercased().hasPrefix("javascript:") { return ("Bookmarklets", "") }
        if url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return ("Needs Review", "") }

        let joined = folderPaths.map { path in
            path.map { stripEmoji($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && $0 != "Bookmarks Bar" && $0 != "Favorites" }
                .joined(separator: " / ")
                .lowercased()
        }.filter { !$0.isEmpty }.joined(separator: " | ")

        let dom = extractDomain(url)
        let tl = title.lowercased()

        func hasAny(_ terms: [String]) -> Bool {
            terms.contains { joined.contains($0) }
        }

        if hasAny(["bookmarklet"]) {
            return ("Bookmarklets", "")
        }

        // AI Services and Coding
        if hasAny(["ai services", "ai & coding", "ai gateways", "comparison & guides", "gapgpt", "avalai", "liara ai", "netarz", "deepfa", "fastaig", "heroai", "sinox", "boxapi", "sepidour", "darvareh", "1xai"]) {
            if hasAny(["comparison & guides"]) || tl.contains("guide") {
                return ("AI Services and Coding", "AI Guides and Comparisons")
            }
            if hasAny(["ai & coding"]) {
                return ("AI Services and Coding", "AI and Coding Tools")
            }
            return ("AI Services and Coding", "AI Gateways and Providers")
        }

        // Research and Academia
        if hasAny(["scholarship", "funding"]) { return ("Research and Academia", "Scholarships and Funding") }
        if hasAny(["sources / style"]) { return ("Research and Academia", "Style and Writing Guides") }
        if hasAny(["digital libraries"]) { return ("Research and Academia", "Digital Libraries") }
        if hasAny(["university press", "journals"]) { return ("Research and Academia", "University Presses and Journals") }
        if hasAny(["find & databases"]) { return ("Research and Academia", "Databases and Finding Aids") }
        if hasAny(["media ecology", "media studies"]) { return ("Research and Academia", "Media Ecology and Studies") }
        if hasAny(["courses & learning", "courses"]) { return ("Research and Academia", "Courses and Learning") }
        if hasAny(["iranian research", "academia / iran", "مجید دوامی", "oxford / iran"]) { return ("Research and Academia", "Iranian Research") }
        if hasAny(["oxford", "university admin", "digital humanities", "research & academia", "academia"]) { return ("Research and Academia", "Oxford and General Academia") }

        // Iran and Persian
        if hasAny(["iranian bookstores", "bookstores", "books & publishing"]) { return ("Iran and Persian", "Bookstores and Publishing") }
        if hasAny(["persian books", "persian ebooks", "iranian books"]) { return ("Iran and Persian", "Persian eBooks") }
        if hasAny(["iranian movies", "persian video", "video & tv", "iran piracy"]) { return ("Iran and Persian", "Iranian Movies and TV") }
        if hasAny(["persian reference", "language tools", "reference (فارسی)"]) { return ("Iran and Persian", "Language and Reference") }
        if hasAny(["iranian download", "iran stuff", "iran & persian / news"]) { return ("Iran and Persian", "General Persian") }

        // Tools and Infrastructure
        if hasAny(["vpn panels"]) { return ("Tools and Infrastructure", "VPN Panels and Configs") }
        if hasAny(["vpn guides"]) { return ("Tools and Infrastructure", "VPN Guides") }
        if hasAny(["vps & servers", "servers & other"]) { return ("Tools and Infrastructure", "VPS and Servers") }
        if hasAny(["github"]) { return ("Tools and Infrastructure", "GitHub and Tech Lists") }
        if hasAny(["file sharing", "archives & wayback"]) { return ("Tools and Infrastructure", "File Sharing and Archives") }
        if hasAny(["bypass paywall", "search engines"]) { return ("Tools and Infrastructure", "Search and Paywall Tools") }
        if hasAny(["language & writing", "translation & tools", "media tools", "social & communication", "social & lists", "video guides", "essentials / writing"]) {
            return ("Tools and Infrastructure", "Writing, Media and Social Tools")
        }

        // Finance and Work
        if hasAny(["bank"]) { return ("Finance and Work", "Banks") }
        if hasAny(["crypto", "betting"]) { return ("Finance and Work", "Crypto and Betting") }
        if hasAny(["remote jobs", "jobs & freelance", "career"]) { return ("Finance and Work", "Remote Jobs and Freelance") }

        // Downloads and Media
        if hasAny(["games — switch", "console"]) { return ("Downloads and Media", "Games — Switch and Console") }
        if hasAny(["games — mac"]) { return ("Downloads and Media", "Games — Mac") }
        if hasAny(["games — pc"]) { return ("Downloads and Media", "Games — PC") }
        if hasAny(["mac software", "software & apps", "applications"]) { return ("Downloads and Media", "Mac Apps and Software") }
        if hasAny(["trackers"]) { return ("Downloads and Media", "Trackers and Indexes") }
        if hasAny(["movies & tv", "piracy / movies"]) { return ("Downloads and Media", "Movies and TV") }
        if hasAny(["ebook libraries", "piracy / books", "other free things / books"]) { return ("Downloads and Media", "eBooks") }
        if hasAny(["comics", "comic books", "magazines"]) { return ("Downloads and Media", "Comics and Magazines") }
        if hasAny(["ios & jailbreak"]) { return ("Downloads and Media", "iOS and Jailbreak") }
        if hasAny(["music"]) { return ("Downloads and Media", "Music") }
        if hasAny(["games"]) { return ("Downloads and Media", "Games — General") }
        if hasAny(["downloads & media", "piracy"]) {
            if ["movie", "film", "series", "tv", "stream", "torrent", "yts", "1337x", "rutracker"].contains(where: { tl.contains($0) || dom.contains($0) }) {
                return ("Downloads and Media", "Movies and TV")
            }
            if ["mac", "appstorrent", "cmacked", "macked", "nmac", "dmg"].contains(where: { tl.contains($0) || dom.contains($0) }) {
                return ("Downloads and Media", "Mac Apps and Software")
            }
            if ["comic", "manga", "magazine", "pdf"].contains(where: { tl.contains($0) || dom.contains($0) }) {
                return ("Downloads and Media", "Comics and Magazines")
            }
            if ["book", "libgen", "annas", "zlib", "epub"].contains(where: { tl.contains($0) || dom.contains($0) }) {
                return ("Downloads and Media", "eBooks")
            }
            if ["game", "rom", "switch", "nsw", "fitgirl", "dodi"].contains(where: { tl.contains($0) || dom.contains($0) }) {
                return ("Downloads and Media", "Games — General")
            }
            return ("Downloads and Media", "General Downloads")
        }

        // Reading List
        if hasAny(["books, literature & criticism", "books & criticism", "poetry & literature"]) { return ("Reading List", "Books, Literature and Criticism") }
        if hasAny(["film, television & performance", "reading list / film & television"]) { return ("Reading List", "Film, TV and Performance") }
        if hasAny(["iran & middle east", "iranian history", "history, politics & society"]) { return ("Reading List", "Iran, History and Politics") }
        if hasAny(["notes & documents", "reading list / reference"]) { return ("Reading List", "Notes and References") }
        if hasAny(["long reads", "reading list", "read later", "things to either read or watch", "art, design & fashion", "fashion & culture"]) {
            return ("Reading List", "Long Reads and Essays")
        }

        // Culture and Leisure
        if hasAny(["wrestling"]) { return ("Culture and Leisure", "Wrestling") }
        if hasAny(["reddit", "forums"]) { return ("Culture and Leisure", "Reddit and Forums") }
        if hasAny(["shopping", "services", "design & inspiration", "radio & audio", "games & puzzles", "film & television", "culture, leisure", "interesting websites"]) {
            return ("Culture and Leisure", "Shopping and Services")
        }

        // Domain fallback for root items
        if ["ox.ac.uk", "jstor.org", "archive.org", "scholar.google", "cambridge.org", "oxfordacademic", "tandfonline", "iranicaonline"].contains(where: { dom.contains($0) }) {
            return ("Research and Academia", "Oxford and General Academia")
        }
        if ["github.com", "openai.com", "anthropic.com", "huggingface.co", "deepseek", "gemini"].contains(where: { dom.contains($0) }) {
            return ("AI Services and Coding", "AI and Coding Tools")
        }
        if ["wikipedia.org", "reddit.com", "youtube.com", "nytimes.com", "newyorker.com", "lrb.co.uk", "theguardian.com"].contains(where: { dom.contains($0) }) {
            return ("Reading List", "Long Reads and Essays")
        }
        if title.unicodeScalars.contains(where: { (0x0600...0x06FF).contains($0.value) }) {
            return ("Iran and Persian", "General Persian")
        }
        return ("Needs Review", "")
    }

    // MARK: - Exporters (HTML + UTF-8-BOM CSV + Markdown Report)

    static func exportAll(items: [BookmarkItem], stats: BookkeepingMergeStats, to directory: URL) throws -> BookkeepingExportResult {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let htmlURL = directory.appendingPathComponent("Bookmarks — Merged and Clean.html")
        let csvURL = directory.appendingPathComponent("Bookmarks — Merged and Clean.csv")
        let reportURL = directory.appendingPathComponent("Merge Report.md")

        try renderNetscapeHTML(items: items).write(to: htmlURL, atomically: true, encoding: .utf8)
        // UTF-8 with BOM so Apple Numbers and Microsoft Excel render Persian correctly.
        let csvText = "\u{FEFF}" + renderCSV(items: items)
        try csvText.write(to: csvURL, atomically: true, encoding: .utf8)
        try renderReport(items: items, stats: stats).write(to: reportURL, atomically: true, encoding: .utf8)

        return BookkeepingExportResult(
            directory: directory,
            htmlURL: htmlURL,
            csvURL: csvURL,
            reportURL: reportURL,
            itemCount: items.count,
            duplicatesRemoved: stats.duplicatesRemoved
        )
    }

    static func renderNetscapeHTML(items: [BookmarkItem]) -> String {
        let grouped = Dictionary(grouping: items, by: \.parentFolder)
        var lines: [String] = [
            "<!DOCTYPE NETSCAPE-Bookmark-file-1>",
            "<!-- Exported by Housekeeper Bookkeeping -->",
            "<META HTTP-EQUIV=\"Content-Type\" CONTENT=\"text/html; charset=UTF-8\">",
            "<TITLE>Bookmarks</TITLE>",
            "<H1>Bookmarks</H1>",
            "<DL><p>"
        ]

        let allParents = Array(Set(items.map(\.parentFolder))).sorted { parentRank($0) < parentRank($1) }
        for parent in allParents {
            guard let parentItems = grouped[parent], !parentItems.isEmpty else { continue }
            lines.append("    <DT><H3>\(escapeHTML(parent))</H3>")
            lines.append("    <DL><p>")
            let bySub = Dictionary(grouping: parentItems, by: \.subFolder)
            for sub in bySub.keys.sorted() {
                let list = (bySub[sub] ?? []).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
                if sub.isEmpty {
                    for r in list {
                        lines.append("        <DT><A HREF=\"\(escapeHTML(r.url))\">\(escapeHTML(r.title))</A>")
                    }
                } else {
                    lines.append("        <DT><H3>\(escapeHTML(sub))</H3>")
                    lines.append("        <DL><p>")
                    for r in list {
                        lines.append("            <DT><A HREF=\"\(escapeHTML(r.url))\">\(escapeHTML(r.title))</A>")
                    }
                    lines.append("        </DL><p>")
                }
            }
            lines.append("    </DL><p>")
        }
        lines.append("</DL><p>")
        return lines.joined(separator: "\n") + "\n"
    }

    static func renderCSV(items: [BookmarkItem]) -> String {
        var lines: [String] = ["Parent Folder,Subfolder,Title,URL,Domain,Sources,Copies Merged,Original Folders"]
        for r in items {
            let cols = [
                r.parentFolder,
                r.subFolder,
                r.title,
                r.url,
                r.domain,
                r.sources.joined(separator: ", "),
                String(r.copiesMerged),
                r.originalFolders.joined(separator: " | ")
            ]
            lines.append(cols.map(escapeCSV).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func renderReport(items: [BookmarkItem], stats: BookkeepingMergeStats) -> String {
        let shelves = groupIntoShelves(items)
        var lines: [String] = [
            "# Bookkeeping Merge Report",
            "",
            "Organized into 2-level bookkeeping shelves with zero emojis. Original browser files were left untouched.",
            "",
            "## Summary",
            "- Raw bookmarks read: \(stats.rawCount)",
            "- Unique bookmarks kept: \(stats.uniqueCount)",
            "- Duplicates removed: \(stats.duplicatesRemoved)",
            "- Titles cleaned or harmonized: \(stats.titlesCleaned)",
            "- Shelves: \(stats.shelfCount)",
            "",
            "## Shelf Breakdown",
            ""
        ]
        for shelf in shelves {
            lines.append("- **\(shelf.displayName):** \(shelf.items.count)")
        }
        let review = items.filter { $0.parentFolder == "Needs Review" }
        if !review.isEmpty {
            lines.append("")
            lines.append("## Needs Review")
            lines.append("")
            for item in review {
                lines.append("- [\(item.title)](\(item.url))")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func escapeHTML(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func escapeCSV(_ s: String) -> String {
        if s.contains(",") || s.contains("\"") || s.contains("\n") || s.contains("\r") {
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return s
    }

    // MARK: - Guided Browser Import Helpers

    static func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    static func openChromeBookmarksManager() {
        guard let chromeURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome"),
              let target = URL(string: "chrome://bookmarks")
        else { return }
        let config = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open([target], withApplicationAt: chromeURL, configuration: config, completionHandler: nil)
    }

    static func openSafari() {
        if let safariURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari") {
            NSWorkspace.shared.openApplication(at: safariURL, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        }
    }
}
