import Foundation

enum BookkeepingParserError: LocalizedError {
    case unreadableFile(String)
    case corruptSafariPlist(String)
    case corruptChromeJSON(String)
    case invalidZipArchive(String)
    case noHTMLInZip(String)
    case missingURLColumn(String)

    var errorDescription: String? {
        switch self {
        case .unreadableFile(let name):
            return "Cannot read \(name). Check file permissions or grant Full Disk Access in System Settings."
        case .corruptSafariPlist(let name):
            return "\(name) is not a valid Safari bookmarks plist file."
        case .corruptChromeJSON(let name):
            return "\(name) is not valid Chrome bookmarks JSON."
        case .invalidZipArchive(let name):
            return "\(name) is corrupted or password-protected and could not be unpacked."
        case .noHTMLInZip(let name):
            return "\(name) does not contain a Bookmarks.html file."
        case .missingURLColumn(let name):
            return "\(name) is missing a URL column (expected a header like URL, Link, or Href)."
        }
    }
}

/// Reads Safari `Bookmarks.plist`, Chrome `AccountBookmarks`/`Bookmarks` JSON,
/// Netscape Bookmark `.html`, Safari Export `.zip`, and `.csv` bookmark files.
enum BookkeepingParser {

    // MARK: - Local Browser Discovery

    static func discoverLocalSources() -> [BookmarkSourceInfo] {
        var sources: [BookmarkSourceInfo] = []
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser

        // 1. Safari Bookmarks.plist
        let safariPlist = home.appendingPathComponent("Library/Safari/Bookmarks.plist")
        if fm.fileExists(atPath: safariPlist.path) {
            let readable = fm.isReadableFile(atPath: safariPlist.path)
            sources.append(
                BookmarkSourceInfo(
                    id: "safari-plist",
                    kind: .safari,
                    name: "Safari",
                    detail: readable ? "Library/Safari/Bookmarks.plist" : "Needs Full Disk Access (or drop a Safari Export ZIP)",
                    fileURL: safariPlist,
                    isSelected: readable,
                    isReadable: readable,
                    unreadableReason: readable ? nil : "Grant Full Disk Access to Housekeeper in System Settings, or drop a Safari Export .zip file."
                )
            )
        }

        // 2. Chrome Profiles (Local State maps profile folder -> human name / email)
        let chromeRoot = home.appendingPathComponent("Library/Application Support/Google/Chrome")
        let localStateURL = chromeRoot.appendingPathComponent("Local State")
        let profileLabels = readChromeProfileLabels(from: localStateURL)

        if let entries = try? fm.contentsOfDirectory(at: chromeRoot, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            let sorted = entries.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            for dir in sorted {
                let folderName = dir.lastPathComponent
                guard folderName == "Default" || folderName.hasPrefix("Profile ") else { continue }
                // Modern synced Chrome uses AccountBookmarks; older/unsynced uses Bookmarks.
                let accountBookmarks = dir.appendingPathComponent("AccountBookmarks")
                let legacyBookmarks = dir.appendingPathComponent("Bookmarks")
                let target: URL?
                let fileTag: String
                if fm.fileExists(atPath: accountBookmarks.path) {
                    target = accountBookmarks
                    fileTag = "Synced AccountBookmarks"
                } else if fm.fileExists(atPath: legacyBookmarks.path) {
                    target = legacyBookmarks
                    fileTag = "Local Bookmarks"
                } else {
                    target = nil
                    fileTag = ""
                }
                guard let fileURL = target else { continue }
                let readable = fm.isReadableFile(atPath: fileURL.path)
                let label = profileLabels[folderName] ?? folderName
                let displayName = label == folderName ? "Chrome — \(folderName)" : "Chrome — \(label)"
                sources.append(
                    BookmarkSourceInfo(
                        id: "chrome-\(folderName)",
                        kind: .chrome,
                        name: displayName,
                        detail: "\(folderName) · \(fileTag)",
                        fileURL: fileURL,
                        isSelected: readable && isLikelyPrimaryChromeProfile(fileURL: fileURL),
                        isReadable: readable,
                        unreadableReason: readable ? nil : "File is not readable."
                    )
                )
            }
        }

        return sources
    }

    private static func isLikelyPrimaryChromeProfile(fileURL: URL) -> Bool {
        let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int64) ?? 0
        // Auto-select meaningful profiles (> 10 KB) so tiny empty profiles don't clutter selection.
        return size > 10_240
    }

    private static func readChromeProfileLabels(from localStateURL: URL) -> [String: String] {
        guard let data = try? Data(contentsOf: localStateURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let profile = json["profile"] as? [String: Any],
              let infoCache = profile["info_cache"] as? [String: [String: Any]]
        else { return [:] }

        var labels: [String: String] = [:]
        for (dirName, meta) in infoCache {
            let userName = (meta["user_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let name = (meta["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !userName.isEmpty {
                labels[dirName] = userName
            } else if !name.isEmpty {
                labels[dirName] = name
            }
        }
        return labels
    }

    // MARK: - Source Loading Dispatcher

    static func loadSource(_ source: BookmarkSourceInfo) throws -> [RawBookmarkRecord] {
        switch source.kind {
        case .safari:
            return try parseSafariPlist(at: source.fileURL, sourceName: source.name)
        case .chrome:
            return try parseChromeJSON(at: source.fileURL, sourceName: source.name)
        case .htmlFile:
            let content = try readTextWithFallback(at: source.fileURL, sourceName: source.name)
            return parseNetscapeHTML(content, sourceName: source.name)
        case .zipFile:
            return try parseSafariZIP(at: source.fileURL, sourceName: source.name)
        case .csvFile:
            let content = try readTextWithFallback(at: source.fileURL, sourceName: source.name)
            return try parseCSVChecked(content, sourceName: source.name)
        }
    }

    private static func readTextWithFallback(at url: URL, sourceName: String) throws -> String {
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw BookkeepingParserError.unreadableFile(sourceName)
        }
        if let utf8 = try? String(contentsOf: url, encoding: .utf8) {
            return utf8
        }
        if let latin1 = try? String(contentsOf: url, encoding: .isoLatin1) {
            return latin1
        }
        throw BookkeepingParserError.unreadableFile(sourceName)
    }

    static func makeFileSource(for url: URL) -> BookmarkSourceInfo? {
        let ext = url.pathExtension.lowercased()
        let kind: BookmarkSourceKind
        switch ext {
        case "html", "htm": kind = .htmlFile
        case "zip": kind = .zipFile
        case "csv": kind = .csvFile
        case "plist": kind = .safari
        case "json": kind = .chrome
        default: return nil
        }
        let readable = FileManager.default.isReadableFile(atPath: url.path)
        return BookmarkSourceInfo(
            id: "file-\(url.path)",
            kind: kind,
            name: url.deletingPathExtension().lastPathComponent,
            detail: url.lastPathComponent,
            fileURL: url,
            isSelected: readable,
            isReadable: readable,
            unreadableReason: readable ? nil : "Cannot read this file."
        )
    }

    // MARK: - Safari Plist Parser

    static func parseSafariPlist(at url: URL, sourceName: String) throws -> [RawBookmarkRecord] {
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw BookkeepingParserError.unreadableFile(sourceName)
        }
        let data = try Data(contentsOf: url)
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let root = plist as? [String: Any]
        else {
            throw BookkeepingParserError.corruptSafariPlist(sourceName)
        }
        var out: [RawBookmarkRecord] = []
        walkSafariNode(root, stack: [], sourceName: sourceName, out: &out)
        return out
    }

    private static func walkSafariNode(_ node: [String: Any], stack: [String], sourceName: String, out: inout [RawBookmarkRecord]) {
        let type = node["WebBookmarkType"] as? String ?? ""
        if type == "WebBookmarkTypeLeaf" {
            guard let urlString = node["URLString"] as? String, !urlString.isEmpty else { return }
            let uriDict = node["URIDictionary"] as? [String: Any]
            let title = (uriDict?["title"] as? String) ?? (node["Title"] as? String) ?? ""
            out.append(RawBookmarkRecord(sourceName: sourceName, folderPath: stack, title: title, url: urlString, addDate: nil))
            return
        }
        guard type == "WebBookmarkTypeList", let children = node["Children"] as? [[String: Any]] else { return }
        let rawTitle = (node["Title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // Skip Safari's internal proxy / reading list wrapper names that aren't real bookmark folders.
        if rawTitle == "com.apple.ReadingList" || rawTitle == "History" { return }
        let nextStack: [String]
        if rawTitle.isEmpty || rawTitle == "BookmarksBar" || rawTitle == "BookmarksMenu" || rawTitle == "Favorites" {
            nextStack = stack
        } else {
            nextStack = stack + [rawTitle]
        }
        for child in children {
            walkSafariNode(child, stack: nextStack, sourceName: sourceName, out: &out)
        }
    }

    // MARK: - Chrome JSON Parser (AccountBookmarks & Bookmarks)

    static func parseChromeJSON(at url: URL, sourceName: String) throws -> [RawBookmarkRecord] {
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            throw BookkeepingParserError.unreadableFile(sourceName)
        }
        let data = try Data(contentsOf: url)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let roots = root["roots"] as? [String: Any]
        else {
            throw BookkeepingParserError.corruptChromeJSON(sourceName)
        }

        var out: [RawBookmarkRecord] = []
        for (_, nodeAny) in roots {
            guard let node = nodeAny as? [String: Any] else { continue }
            walkChromeNode(node, stack: [], sourceName: sourceName, isRoot: true, out: &out)
        }
        return out
    }

    private static func walkChromeNode(_ node: [String: Any], stack: [String], sourceName: String, isRoot: Bool, out: inout [RawBookmarkRecord]) {
        let type = node["type"] as? String ?? ""
        if type == "url" {
            guard let urlString = node["url"] as? String, !urlString.isEmpty else { return }
            let title = node["name"] as? String ?? ""
            let addDate = parseChromeTimestamp(node["date_added"] as? String)
            out.append(RawBookmarkRecord(sourceName: sourceName, folderPath: stack, title: title, url: urlString, addDate: addDate))
            return
        }
        guard let children = node["children"] as? [[String: Any]] else { return }
        let rawName = (node["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let nextStack = (isRoot || rawName.isEmpty) ? stack : stack + [rawName]
        for child in children {
            walkChromeNode(child, stack: nextStack, sourceName: sourceName, isRoot: false, out: &out)
        }
    }

    private static func parseChromeTimestamp(_ value: String?) -> Date? {
        guard let value, let micros = Double(value), micros > 0 else { return nil }
        // Chrome stores microseconds since 1601-01-01 UTC.
        let unixSeconds = (micros / 1_000_000.0) - 11_644_473_600.0
        guard unixSeconds > 0 else { return nil }
        return Date(timeIntervalSince1970: unixSeconds)
    }

    // MARK: - Safari Export ZIP Parser

    static func parseSafariZIP(at url: URL, sourceName: String) throws -> [RawBookmarkRecord] {
        let listProc = Process()
        listProc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        listProc.arguments = ["-Z1", url.path]
        let listPipe = Pipe()
        listProc.standardOutput = listPipe
        listProc.standardError = Pipe()
        try listProc.run()
        listProc.waitUntilExit()
        guard listProc.terminationStatus == 0 else {
            throw BookkeepingParserError.invalidZipArchive(sourceName)
        }
        let listData = listPipe.fileHandleForReading.readDataToEndOfFile()
        let entries = String(decoding: listData, as: UTF8.self)
            .split(separator: "\n")
            .map(String.init)
            .filter { $0.lowercased().hasSuffix(".html") && !$0.contains("__MACOSX/") }
        guard let htmlEntry = entries.first else {
            throw BookkeepingParserError.noHTMLInZip(sourceName)
        }

        let catProc = Process()
        catProc.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        catProc.arguments = ["-p", url.path, htmlEntry]
        let catPipe = Pipe()
        catProc.standardOutput = catPipe
        catProc.standardError = Pipe()
        try catProc.run()
        catProc.waitUntilExit()
        guard catProc.terminationStatus == 0 else {
            throw BookkeepingParserError.invalidZipArchive(sourceName)
        }
        let htmlData = catPipe.fileHandleForReading.readDataToEndOfFile()
        let html = String(decoding: htmlData, as: UTF8.self)
        return parseNetscapeHTML(html, sourceName: sourceName)
    }

    // MARK: - Netscape Bookmark HTML Parser

    static func parseNetscapeHTML(_ html: String, sourceName: String) -> [RawBookmarkRecord] {
        var out: [RawBookmarkRecord] = []
        var stack: [String] = []
        var index = html.startIndex

        while index < html.endIndex {
            guard let lt = html[index...].firstIndex(of: "<"),
                  let gt = html[lt...].firstIndex(of: ">")
            else { break }

            let rawTag = String(html[html.index(after: lt)..<gt])
            let lowerTag = rawTag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

            if lowerTag.hasPrefix("h3") {
                if let closeStart = html[gt...].range(of: "</h3", options: .caseInsensitive)?.lowerBound {
                    let inner = String(html[html.index(after: gt)..<closeStart])
                    let folder = decodeHTMLEntities(stripHTMLTags(inner)).trimmingCharacters(in: .whitespacesAndNewlines)
                    stack.append(folder)
                    index = closeStart
                    continue
                }
            } else if lowerTag.hasPrefix("a ") || lowerTag == "a" {
                let href = extractAttribute("href", from: rawTag) ?? ""
                let addDateStr = extractAttribute("add_date", from: rawTag)
                let addDate = addDateStr.flatMap(Double.init).map { Date(timeIntervalSince1970: $0) }
                if let closeStart = html[gt...].range(of: "</a", options: .caseInsensitive)?.lowerBound {
                    let inner = String(html[html.index(after: gt)..<closeStart])
                    let title = decodeHTMLEntities(stripHTMLTags(inner)).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !href.isEmpty {
                        out.append(RawBookmarkRecord(sourceName: sourceName, folderPath: stack, title: title, url: decodeHTMLEntities(href), addDate: addDate))
                    }
                    index = closeStart
                    continue
                }
            } else if lowerTag.hasPrefix("/dl") {
                if !stack.isEmpty { stack.removeLast() }
            }

            index = html.index(after: gt)
        }

        return out
    }

    private static func extractAttribute(_ name: String, from tag: String) -> String? {
        let pattern = "(?i)\\b\(NSRegularExpression.escapedPattern(for: name))\\s*=\\s*(\"([^\"]*)\"|'([^']*)'|([^\\s>]+))"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(tag.startIndex..., in: tag)
        guard let match = regex.firstMatch(in: tag, range: range) else { return nil }
        for group in 2...4 {
            let r = match.range(at: group)
            if r.location != NSNotFound, let swiftRange = Range(r, in: tag) {
                return String(tag[swiftRange])
            }
        }
        return nil
    }

    private static func stripHTMLTags(_ s: String) -> String {
        s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
    }

    static func decodeHTMLEntities(_ s: String) -> String {
        var result = s
        let named: [(String, String)] = [
            ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
            ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"),
            ("&nbsp;", " "), ("&mdash;", "—"), ("&ndash;", "–")
        ]
        for (entity, char) in named {
            result = result.replacingOccurrences(of: entity, with: char)
        }
        if let regex = try? NSRegularExpression(pattern: "&#(x?[0-9A-Fa-f]+);") {
            let matches = regex.matches(in: result, range: NSRange(result.startIndex..., in: result)).reversed()
            for match in matches {
                guard let fullRange = Range(match.range, in: result),
                      let numRange = Range(match.range(at: 1), in: result)
                else { continue }
                let token = String(result[numRange])
                let scalarVal: UInt32?
                if token.lowercased().hasPrefix("x") {
                    scalarVal = UInt32(token.dropFirst(), radix: 16)
                } else {
                    scalarVal = UInt32(token, radix: 10)
                }
                if let scalarVal, let scalar = UnicodeScalar(scalarVal) {
                    result.replaceSubrange(fullRange, with: String(scalar))
                }
            }
        }
        return result
    }

    // MARK: - CSV Parser (UTF-8 / BOM Aware)

    static func parseCSVChecked(_ content: String, sourceName: String) throws -> [RawBookmarkRecord] {
        let stripped = content.hasPrefix("\u{FEFF}") ? String(content.dropFirst()) : content
        let rows = parseCSVRows(stripped)
        guard let header = rows.first else { return [] }
        let lower = header.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        guard lower.contains(where: { $0.contains("url") || $0.contains("link") || $0.contains("href") }) else {
            throw BookkeepingParserError.missingURLColumn(sourceName)
        }
        return parseCSV(content, sourceName: sourceName)
    }

    static func parseCSV(_ content: String, sourceName: String) -> [RawBookmarkRecord] {
        let stripped = content.hasPrefix("\u{FEFF}") ? String(content.dropFirst()) : content
        let rows = parseCSVRows(stripped)
        guard let header = rows.first else { return [] }
        let lower = header.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

        let urlIdx = lower.firstIndex(where: { $0.contains("url") || $0.contains("link") || $0.contains("href") })
        let titleIdx = lower.firstIndex(where: { $0.contains("title") || $0.contains("name") })
        let parentIdx = lower.firstIndex(where: { $0 == "parent folder" || $0 == "folder" || $0 == "category" })
        let subIdx = lower.firstIndex(where: { $0 == "subfolder" || $0 == "sub folder" || $0 == "subcategory" })
        guard let urlIdx else { return [] }

        var out: [RawBookmarkRecord] = []
        for row in rows.dropFirst() {
            guard urlIdx < row.count else { continue }
            let url = row[urlIdx].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !url.isEmpty else { continue }
            let title = titleIdx.flatMap { $0 < row.count ? row[$0] : nil }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            var path: [String] = []
            if let parentIdx, parentIdx < row.count {
                let p = row[parentIdx].trimmingCharacters(in: .whitespacesAndNewlines)
                if !p.isEmpty { path.append(p) }
            }
            if let subIdx, subIdx < row.count {
                let s = row[subIdx].trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty { path.append(s) }
            }
            out.append(RawBookmarkRecord(sourceName: sourceName, folderPath: path, title: title, url: url, addDate: nil))
        }
        return out
    }

    private static func parseCSVRows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        field.append("\"")
                        i += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(c)
                }
            } else {
                if c == "\"" {
                    inQuotes = true
                } else if c == "," {
                    row.append(field)
                    field = ""
                } else if c == "\n" || c == "\r" {
                    if c == "\r" && i + 1 < chars.count && chars[i + 1] == "\n" {
                        i += 1
                    }
                    row.append(field)
                    field = ""
                    if row.contains(where: { !$0.isEmpty }) {
                        rows.append(row)
                    }
                    row = []
                } else {
                    field.append(c)
                }
            }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            if row.contains(where: { !$0.isEmpty }) {
                rows.append(row)
            }
        }
        return rows
    }
}
