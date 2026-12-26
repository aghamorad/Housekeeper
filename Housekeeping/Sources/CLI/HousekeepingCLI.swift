// Housekeeping — the command line
//
// This is the same program as the window, reached a different way. It is not a
// second program built from the same code: it is the app's own binary, asked a
// question from a terminal instead of from a window, and it answers and exits
// before AppKit is ever started. Nothing is drawn, no dock icon appears, and no
// window is created — `main.swift` decides which of the two lives this launch is
// before either of them begins.
//
// That shape is deliberate. The alternative — a separate command-line program
// compiled from a subset of these sources — means every engine has to keep a
// second, narrower interface, and the subset is not clean anyway: the safety
// policy and the rule engine are the same objects whether a window is looking at
// them or not. So the CLI is a *view* of the app, in the same sense the window is.
// It reads the same rules, runs the same scanner, and asks the same policy for a
// verdict, which is the whole point: a verdict a script gets from here is the
// verdict the app would have shown.
//
// What the CLI will not do is act. There is no verb that quarantines or deletes.
// A program that can remove files on the say-so of another program is a program
// whose safety story is somebody else's; the cleanup verbs are deliberately left
// to a person looking at a screen. `quarantine restore` is the one exception,
// and it only ever puts things back.

import Foundation

@MainActor
enum HousekeepingCLI {

    // MARK: - Entry

    /// Whether this launch is a command rather than a window.
    ///
    /// Empty means the reader double-clicked the app, which is the window. The
    /// `-psn_` and `-NSDocumentRevisionsDebugMode` arguments are the system's own
    /// and arrive without anyone typing them, so a launch carrying only those is
    /// still a launch of the app.
    ///
    /// `nonisolated` because of where it is asked. `main.swift` is top-level code
    /// rather than a type's body, so it is not on the main actor, and the question
    /// has to be answered before there is any actor to hop to. It reads an array
    /// and returns a `Bool`; there is nothing here that could need one.
    nonisolated static func wantsCommandLine(_ arguments: [String]) -> Bool {
        let meaningful = arguments.filter { argument in
            !argument.hasPrefix("-psn_") && argument != "-NSDocumentRevisionsDebugMode"
        }
        guard let first = meaningful.first else { return false }
        return !first.hasPrefix("-") || first == "-h" || first == "--help" || first == "--version"
    }

    /// Runs the command and returns the exit status. `main.swift` hands this to
    /// `exit`, so every path through here ends the process rather than returning
    /// into a window that was never built.
    static func run() async -> Int32 {
        let arguments = Array(CommandLine.arguments.dropFirst())
        do {
            return try await dispatch(arguments)
        } catch let failure as Failure {
            // A failure the reader caused — a path that is not there, an unknown
            // verb. Said in one line, to stderr, with nothing pretending to be a
            // result on stdout.
            complain(failure.message)
            if let hint = failure.hint { complain("  \(hint)") }
            return failure.status
        } catch {
            complain(error.localizedDescription)
            return 1
        }
    }

    // MARK: - Dispatch

    private static func dispatch(_ arguments: [String]) async throws -> Int32 {
        var rest = arguments
        let verb = rest.removeFirst()

        switch verb {
        case "scan":       return try await scan(rest)
        case "clean":      return try await cleanUp(rest)
        case "explain":    return try explain(rest)
        case "where":      return whereIs(rest)
        case "version":    return version(rest)
        case "quarantine": return try await quarantine(rest)
        case "models":     return try await models(rest)
        case "vitals", "health": return vitals(rest)
        case "drives":     return await drives(rest)
        case "battery":    return await battery(rest)
        case "routes":     return await routes(rest)
        case "gatekeeper", "blocked": return try await gatekeeper(rest)
        case "diagnose":   return await diagnose(rest)
        case "ai-workstation": return await aiWorkstation(rest)
        case "dns":        return await dns(rest)
        case "apps":       return apps(rest)
        case "mcp":        return await runMCPServer()
        case "help":       return help()
        default:
            if verb.hasPrefix("-") {
                switch verb {
                case "-h", "--help": return help()
                case "--version":    return version(rest)
                default: throw Failure.unknownVerb(verb)
                }
            }
            throw Failure.unknownVerb(verb)
        }
    }

    private static func help() -> Int32 {
        say("""
        Housekeeper — the app's own command line.

        Look through a Mac, explain a folder in plain words, or see what is being
        held. Nothing here removes anything: the verbs that clean are in the app,
        where somebody can look at what is about to go.

          housekeeper scan [--quick] [--json]
              Look through this Mac and list what it found, with Housekeeper's
              own verdict on each thing.

          housekeeper clean [--json]
              What Clean Up would offer, shelf by shelf — read only. Each item
              says whether removing it frees space for good or only moves the
              download to later, which on a throttled line is the whole question.

          housekeeper explain <path> [--json]
              Everything Housekeeper knows about one file or folder — what it is,
              why it is there, whether it is needed, and what it would cost you.

          housekeeper quarantine [list|restore] [--json]
              What is being held, and putting things back. `restore` needs --yes.

          housekeeper models [list|load <name>|unload [<name>]] [--json]
              Inspect, load, or unload local models (MLX, Ollama, LM Studio, Housekeeper).

          housekeeper vitals [--json]
              Live RAM breakdown, memory pressure, swap, disk free space, and Full Disk Access.

          housekeeper drives [--json]
              Internal & external SSD SMART health, temperature, wear %, and USB link errors.

          housekeeper battery [--json]
              Battery charge, health %, cycle count, condition, and charger status.

          housekeeper routes [status|lazy-plan] [--provider surfshark|windscribe|expressvpn] [--json]
              Detected VPN clients, protocols (including Surfshark Dausos), and 10-minute
              Lazy Mode plan (excludes Israel). Read-only; never touches your active VPN.

          housekeeper gatekeeper [list|clear <app-path>] [--json]
              List apps with unapproved macOS download flags, or clear only `com.apple.quarantine`
              on an explicit .app bundle (never modifies code signatures or Gatekeeper).

          housekeeper diagnose [universal-control|sleep|memory|audio|fda|all] [--json]
              Run read-only live Mac diagnostic probes.

          housekeeper dns [--json]
              Inspect active macOS DNS resolvers.

          housekeeper apps [--json]
              List installed applications in /Applications and ~/Applications.

          housekeeper mcp
              Run a local stdio MCP server so AI agents can query vitals, drives, battery,
              routes, diagnostics, blocked apps, explain paths, and manage local AI models.

          housekeeper where [--json]
              Where Housekeeper keeps what it keeps.

          housekeeper version
          housekeeper help

        Options

          --json    Print the result as JSON instead of prose, for a program to
                    read. Anything on stdout is then JSON and nothing else;
                    progress and complaints go to stderr.

          --quick   Read less of the disk and answer sooner. It still reads every
                    place it knows about, it just does not look inside folders to
                    see what is in them.

        Exit status

          0  it worked
          1  something went wrong
          2  the command was not one Housekeeping knows
        """)
        return 0
    }

    /// Clean Up, from the command line, and read only.
    ///
    /// It answers the same question the screen does — what would be swept, what
    /// would be left alone — without the power to move anything. The app keeps
    /// that power because it is the place where the exact paths are read back
    /// before a move; a pipe has nobody to read them.
    private static func cleanUp(_ arguments: [String]) async throws -> Int32 {
        let json = arguments.contains("--json")
        if !json {
            complain("Reading the disk. Every cache folder is measured, so this takes a while.")
        }
        // Written straight to stderr rather than through `complain`: the scan
        // reports from its own context, and progress is not a result.
        let snapshot = CleanerScanner.scanAll(progress: { message in
            guard !json else { return }
            FileHandle.standardError.write(Data(("housekeeping: " + message + "\n").utf8))
        })

        let byShelf = Dictionary(grouping: snapshot.candidates, by: \.category)

        if json {
            var shelves: [[String: Any]] = []
            for shelf in CleanCategory.allCases where shelf != .uninstall && shelf != .trash && shelf != .purgeableSpace {
                let rows = byShelf[shelf] ?? []
                let items: [[String: Any]] = rows.map { candidate in
                    var entry: [String: Any] = [
                        "path": candidate.url.path,
                        "name": candidate.name,
                        "bytes": candidate.size,
                        "reDownload": candidate.rebuild.isDownload
                    ]
                    if let why = candidate.rebuild.explanation { entry["reDownloadNote"] = why }
                    return entry
                }
                shelves.append([
                    "shelf": shelf.title,
                    "items": rows.count,
                    "bytes": rows.reduce(Int64(0)) { $0 + $1.size },
                    "reDownloadItems": rows.filter { $0.rebuild.isDownload }.count,
                    "candidates": items
                ])
            }
            printJSON([
                "readOnly": true,
                "shelves": shelves,
                "apps": snapshot.apps.map { ["name": $0.name, "path": $0.url.path, "bytes": $0.size] },
                "notes": snapshot.notes
            ])
            return 0
        }

        say("Housekeeping — Clean Up, read only. Nothing has been moved.")
        say("")
        for shelf in CleanCategory.allCases where shelf != .uninstall && shelf != .trash && shelf != .purgeableSpace {
            let rows = byShelf[shelf] ?? []
            guard !rows.isEmpty else { continue }
            let bytes = rows.reduce(Int64(0)) { $0 + $1.size }
            let downloads = rows.filter { $0.rebuild.isDownload }
            var heading = "\(shelf.title) — \(rows.count) item\(rows.count == 1 ? "" : "s"), \(bytes.sizeDescription)"
            if !downloads.isEmpty {
                heading += " · \(downloads.count) would have to be downloaded again"
            }
            say(heading)
            for candidate in rows.sorted(by: { $0.size > $1.size }).prefix(12) {
                let marker = candidate.rebuild.isDownload ? "↓" : " "
                say("  \(marker) \(pad(candidate.size.sizeDescription, 9)) \(candidate.url.homeAbbreviatedPath)")
                if let why = candidate.rebuild.explanation {
                    say("      \(why)")
                }
            }
            if rows.count > 12 { say("  …and \(rows.count - 12) more") }
            say("")
        }
        for note in snapshot.notes { say(note) }
        say("To move any of it, use the app — it shows the exact paths and asks first.")
        return 0
    }

    private static func version(_ arguments: [String]) -> Int32 {
        let json = arguments.contains("--json")
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        if json {
            printJSON(["name": "Housekeeper", "version": short, "build": build])
        } else {
            say("Housekeeper \(short) (build \(build))")
        }
        return 0
    }

    private static func whereIs(_ arguments: [String]) -> Int32 {
        let json = arguments.contains("--json")
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let support = CleanupEngine.supportDirectoryURL(homeDirectory: home)
        let quarantine = CleanupEngine.quarantineURL(homeDirectory: home)
        let leftAlone = ProtectionList.defaultFileURL(homeDirectory: home)

        if json {
            printJSON([
                "support": support.path,
                "quarantine": quarantine.path,
                "left_alone": leftAlone.path,
                "rules": rulesDirectoryPath() ?? "",
            ])
            return 0
        }

        say("Housekeeping keeps things in three places, all of them readable:\n")
        say("  Quarantine    \(quarantine.homeAbbreviatedPath)")
        say("  Left alone    \(leftAlone.homeAbbreviatedPath)")
        say("  Its own notes \(support.homeAbbreviatedPath)")
        say("\nAnything Housekeeping takes sits in the quarantine folder, whole, until you delete it yourself.")
        return 0
    }

    // MARK: - Scanning

    private static func scan(_ arguments: [String]) async throws -> Int32 {
        let options = Options(arguments)
        let verbose = options.has("--verbose")
        let deep = !options.has("--quick")

        loadRules()

        let home = URL(fileURLWithPath: NSHomeDirectory())
        let scanner = Scanner(
            applications: RuleEngine.shared.applications,
            homeDirectory: home,
            deepSweep: deep
        )
        let policy = CleanupSafetyPolicy(protectedPaths: ProtectionList().entries.map(\.path))

        if !options.json {
            Section.head("Looking through this Mac…")
        }

        let started = Date()
        let results = try await scanner.scan { progress in
            guard !options.json, verbose else { return }
            note(progress.title)
        }
        let elapsed = Date().timeIntervalSince(started)

        let rows = results.foundItems.map { item in
            Row(item: item, assessment: policy.assess(item))
        }

        if options.json {
            printJSON(scanDocument(results: results, rows: rows, seconds: elapsed))
        } else {
            printScan(results: results, rows: rows, seconds: elapsed, deep: deep)
        }
        return 0
    }

    private static func scanDocument(
        results: ScanResults,
        rows: [Row],
        seconds: TimeInterval
    ) -> [String: Any] {
        let ready = rows.filter { $0.verdict == .ready }
        var document: [String: Any] = [
            "scanned": results.scannedPaths.map(\.path),
            "seconds": (seconds * 10).rounded() / 10,
            "counts": [
                "found": rows.count,
                "ready_to_clean": ready.count,
                "look_at_first": rows.filter { $0.verdict == .inspect }.count,
                "leave_alone": rows.filter { $0.verdict == .leave }.count,
            ],
            "bytes": [
                "found": rows.reduce(Int64(0)) { $0 + $1.item.size },
                "ready_to_clean": ready.reduce(Int64(0)) { $0 + $1.item.size },
            ],
            "items": rows.map(\.document),
        ]
        document["notes"] = results.scanNotes.map { ["phase": $0.phase, "message": $0.message] }
        return document
    }

    /// The prose scan. It leads with the answer to the question the reader
    /// actually asked — how much is there, and how much of it is safe — and puts
    /// the list underneath, because a list of forty paths with no total above it
    /// is a wall rather than an answer.
    private static func printScan(results: ScanResults, rows: [Row], seconds: TimeInterval, deep: Bool) {
        let ready = rows.filter { $0.verdict == .ready }
        let inspect = rows.filter { $0.verdict == .inspect }
        let leave = rows.filter { $0.verdict == .leave }
        let readyBytes = ready.reduce(Int64(0)) { $0 + $1.item.size }

        Section.head("Done. Housekeeping looked for \(String(format: "%.1f", seconds))s and found \(rows.count) things.")
        say("")

        if rows.isEmpty {
            say("  Nothing it would offer you. Your Mac has no leftovers it can name well")
            say("  enough to be sure about, which is the answer it would rather give than a")
            say("  guess.")
            return
        }

        say("  \(pad("\(ready.count)", 4)) ready to clean        \(bytes(readyBytes))")
        say("  \(pad("\(inspect.count)", 4)) it would rather you looked at first   \(bytes(inspect.reduce(Int64(0)) { $0 + $1.item.size }))")
        say("  \(pad("\(leave.count)", 4)) best left alone      \(bytes(leave.reduce(Int64(0)) { $0 + $1.item.size }))")
        say("")

        if !deep {
            say("  This was a quick look, so sizes are as much as it could see without opening")
            say("  every folder. Run it again without --quick for the whole figure.")
            say("")
        }

        if !ready.isEmpty {
            Section.head("Ready to clean")
            say("")
            for row in ready.sorted(by: { $0.item.size > $1.item.size }) {
                printRow(row)
            }
        }

        if !inspect.isEmpty {
            say("")
            Section.head("Look at these first")
            say("")
            for row in inspect.sorted(by: { $0.item.size > $1.item.size }) {
                printRow(row)
            }
        }

        say("")
        say("  To have any one of them explained in full:")
        say("      housekeeping explain \"<path>\"")
        say("")
        say("  Nothing has been changed. Housekeeping only looks — the app is where")
        say("  anything is ever moved.")
    }

    private static func printRow(_ row: Row) {
        let item = row.item
        say("  \(pad(bytes(item.size), 10))  \(item.path.lastPathComponent)")
        var detail = "            \(item.path.deletingLastPathComponent().homeAbbreviatedPath)"
        if let app = item.primaryApplication?.name {
            detail += "  ·  \(app)"
        }
        say(detail)
    }

    // MARK: - Explaining one thing

    private static func explain(_ arguments: [String]) throws -> Int32 {
        let options = Options(arguments)
        guard let raw = options.positional.first else {
            throw Failure(2, "Housekeeping needs to be told what to explain.", "housekeeping explain \"/Users/you/Library/Caches/something\"")
        }

        let url = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath)
            .standardizedFileURL
            .resolvingSymlinksInPath()

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw Failure(1, "There is nothing at \(url.homeAbbreviatedPath).", "Check the spelling — Housekeeping only explains things that are actually there.")
        }

        loadRules()

        let item = explainItem(for: url)
        let assessment = CleanupSafetyPolicy(protectedPaths: ProtectionList().entries.map(\.path)).assess(item)
        let row = Row(item: item, assessment: assessment)

        if options.json {
            printJSON(row.document)
        } else {
            printExplanation(row)
        }
        return 0
    }

    /// A `FoundItem` for a path the reader named, which is the same shape the
    /// scanner produces — the guide, the category, and the verdict all come from
    /// the app's own tables, so this is the app's answer and not a second opinion.
    ///
    /// It is built the way a scan builds one: the item arrives carrying only what
    /// the filesystem can say about it — where it is, how big it is, when it
    /// changed — and the app's own classifier fills in the rest. Classifying it
    /// here rather than guessing at a category is what keeps `explain` from
    /// becoming a second, quietly different opinion about the same folder.
    private static func explainItem(for url: URL) -> FoundItem {
        let values = try? url.resourceValues(forKeys: [
            .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey,
            .fileSizeKey,
            .contentModificationDateKey,
            .contentAccessDateKey,
        ])
        let size = Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? values?.fileSize ?? 0)
        let rule = RuleEngine.shared.findBestMatch(for: url)

        let application = rule.map { rule in
            ApplicationRef(
                name: rule.name,
                bundleIdentifier: rule.bundleIdentifier,
                isInstalled: rule.bundleIdentifier.map { RuleEngine.shared.isInstalled(bundleIdentifier: $0) } ?? false
            )
        }

        let raw = FoundItem(
            path: url,
            size: size,
            modified: values?.contentModificationDate,
            lastAccessed: values?.contentAccessDate,
            category: ruleCategory(rule: rule, url: url),
            safetyLevel: .unknown,
            association: .unknown,
            primaryApplication: application,
            isUndeclared: rule == nil
        )

        return Classifier().classify(items: [raw]).first ?? raw
    }

    /// The category the matching rule declares for this exact path, taken from the
    /// rule's own known paths rather than from anywhere else. A rule lists several
    /// folders and each carries its own category — caches are not preferences —
    /// so the longest declared path that contains this one is the one that knows.
    /// With no rule, the classifier decides; a `.unknown` here is what tells it to.
    private static func ruleCategory(rule: ApplicationRule?, url: URL) -> ItemCategory {
        guard let rule else { return .unknown }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let target = url.standardizedFileURL.path

        let match = rule.knownPaths
            .filter { known in
                var declared = known.relativePath
                if declared.hasPrefix("~") {
                    declared = home + declared.dropFirst()
                } else if !declared.hasPrefix("/") {
                    declared = home + "/" + declared
                }
                let standard = URL(fileURLWithPath: declared).standardizedFileURL.path
                return target == standard || target.hasPrefix(standard + "/")
            }
            .max { $0.relativePath.count < $1.relativePath.count }

        return match?.category ?? .unknown
    }

    private static func printExplanation(_ row: Row) {
        let item = row.item
        let guide = item.readerGuide

        Section.head(item.path.lastPathComponent)
        say("")

        say("  \(pad("Path", 14))\(item.path.homeAbbreviatedPath)")
        say("  \(pad("Size", 14))\(row.isFolder ? "A folder — scan to have it counted" : bytes(item.size))")
        if let app = item.primaryApplication?.name {
            say("  \(pad("Belongs to", 14))\(app)")
        }
        say("  \(pad("Kind", 14))\(item.category.displayName)")
        say("  \(pad("Verdict", 14))\(row.verdict.shortLabel)")
        say("  \(pad("Why", 14))\(row.assessment.reason)")
        say("")

        say(wrapped(guide.whatItIs, indent: "  "))
        say("")
        say(wrapped(guide.whyItExists, indent: "  "))
        say("")
        say(wrapped(guide.necessity, indent: "  "))
        say("")
        say(wrapped("\(guide.risk.rawValue) — \(guide.riskExplanation)", indent: "  "))

        if item.isUndeclared {
            say("")
            say(wrapped("Housekeeping has no description of this path in the rules it ships with, so it treats it with more caution than usual and will not offer it for cleaning.", indent: "  "))
        }
    }

    // MARK: - Quarantine

    private static func quarantine(_ arguments: [String]) async throws -> Int32 {
        var rest = arguments
        let sub = rest.first?.hasPrefix("-") == false ? rest.removeFirst() : "list"
        let options = Options(rest)
        let engine = CleanupEngine()

        switch sub {
        case "list":
            let entries = engine.quarantineEntries()
            if options.json {
                printJSON([
                    "folder": CleanupEngine.quarantineURL().path,
                    "count": entries.count,
                    "entries": entries.map { entry in
                        [
                            "original_path": entry.originalPath,
                            "quarantine_path": entry.quarantinePath,
                            "bytes": entry.size,
                            "moved": isoDate(entry.date),
                            "belongs_to": entry.appName ?? "",
                            "still_there": entry.existsInQuarantine,
                        ] as [String: Any]
                    },
                ])
                return 0
            }

            if entries.isEmpty {
                say("Nothing is being held. Housekeeping has not moved anything, or everything it moved has been put back.")
                return 0
            }

            Section.head("\(entries.count) things being held, \(bytes(entries.reduce(Int64(0)) { $0 + $1.size }))")
            say("")
            for entry in entries.sorted(by: { $0.date > $1.date }) {
                say("  \(pad(bytes(entry.size), 10))  \((entry.originalPath as NSString).lastPathComponent)")
                say("            moved \(isoDate(entry.date))\(entry.existsInQuarantine ? "" : "  ·  no longer there")")
            }
            say("")
            say("  They are in \(CleanupEngine.quarantineURL().homeAbbreviatedPath)")
            say("  Nothing is deleted until you delete it. Put everything back with:")
            say("      housekeeping quarantine restore --yes")
            return 0

        case "restore":
            guard options.has("--yes") else {
                say("This puts every held item back where it came from.")
                say("Run it again with --yes if that is what you want.")
                return 2
            }
            let result: RestoreResult
            do {
                result = try await engine.undoLastCleanup()
            } catch {
                // The engine throws when there is no record of a cleanup to undo,
                // which is not a malfunction and should not read like one.
                throw Failure(1, "There is nothing held to put back.")
            }

            let names = result.restoredItems.map { entry -> [String: Any] in
                let record = entry.item
                var object: [String: Any] = ["bytes": record.size]
                if let moved = record.quarantinePath { object["from"] = moved }
                if let original = record.originalPath { object["to"] = original }
                if case .failed(_, let reason) = entry { object["problem"] = reason }
                return object
            }

            if options.json {
                printJSON([
                    "restored": result.totalRestored,
                    "bytes": result.totalSize,
                    "items": names,
                ])
            } else if result.totalRestored == 0 {
                say("Nothing needed putting back.")
            } else {
                say("Put back \(result.totalRestored) thing\(result.totalRestored == 1 ? "" : "s"), \(bytes(result.totalSize)).")
                for entry in result.restoredItems where !entry.success {
                    if case .failed(_, let reason) = entry {
                        note("Could not put back \(entry.item.quarantinePath ?? "one item"): \(reason)")
                    }
                }
            }
            return 0

        default:
            throw Failure.unknownVerb("quarantine \(sub)")
        }
    }

    // MARK: - Shared helpers

    private static func loadRules() {
        let engine = RuleEngine.shared
        guard engine.applications.isEmpty else { return }
        engine.loadRules()
    }

    private static func rulesDirectoryPath() -> String? {
        Bundle.main.resourceURL?.appendingPathComponent("Rules").path
    }

    private static func bytes(_ count: Int64) -> String {
        count == 0 ? "0 bytes" : ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    /// `nonisolated` because `Row` is a plain struct with no actor of its own,
    /// and building a JSON object out of one is not work that needs the main
    /// thread. Formatting a date is the same job wherever it is asked for.
    nonisolated private static func isoDate(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    private static func pad(_ text: String, _ width: Int) -> String {
        text.count >= width ? text + " " : text + String(repeating: " ", count: width - text.count)
    }

    /// Breaks a sentence at spaces so prose read in a terminal keeps a straight
    /// left edge. Word-wrapping is done here rather than left to the terminal
    /// because a paragraphs-worth of text arriving as one line is unreadable in a
    /// pipe and unreadable in a wide terminal.
    private static func wrapped(_ text: String, indent: String, width: Int = 76) -> String {
        var lines: [String] = []
        var line = ""
        for word in text.split(separator: " ") {
            if line.isEmpty {
                line = String(word)
            } else if line.count + word.count + 1 <= width - indent.count {
                line += " " + word
            } else {
                lines.append(indent + line)
                line = String(word)
            }
        }
        if !line.isEmpty { lines.append(indent + line) }
        return lines.joined(separator: "\n")
    }

    private static func say(_ text: String) {
        print(text)
    }

    /// Everything that is not the answer goes to stderr, so `--json` output can be
    /// handed straight to another program without a progress line landing in it.
    private static func note(_ text: String) {
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }

    private static func complain(_ text: String) {
        FileHandle.standardError.write(Data(("housekeeping: " + text + "\n").utf8))
    }

    private static func printJSON(_ object: [String: Any]) {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8)
        else {
            complain("could not put the answer into JSON")
            return
        }
        print(text)
    }

    // MARK: - One finding, as everything here wants it

    /// A finding and the app's verdict on it, together — because the two are never
    /// wanted apart, and pairing them here is what keeps a printed row, a JSON
    /// object, and the app's own list from drifting into three opinions.
    struct Row {
        let item: FoundItem
        let assessment: CleanupSafetyPolicy.Assessment

        var verdict: Verdict { Verdict.of(assessment.decision) }

        /// Whether this is a folder rather than a file.
        ///
        /// It matters because a folder has no size of its own — the filesystem
        /// will hand back the few bytes the directory entry occupies, which reads
        /// as an empty folder and is simply wrong. Asked of the filesystem rather
        /// than trusted from the path's spelling, since a trailing slash is not
        /// something a caller should have to remember.
        var isFolder: Bool {
            var directory: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: item.path.path, isDirectory: &directory)
            return exists && directory.boolValue
        }

        var document: [String: Any] {
            let guide = item.readerGuide
            var object: [String: Any] = [
                "path": item.path.path,
                "name": item.path.lastPathComponent,
                "category": item.category.displayName,
                "verdict": verdictKey,
                "verdict_label": verdict.shortLabel,
                "why": assessment.reason,
                "what_it_is": guide.whatItIs,
                "why_it_is_there": guide.whyItExists,
                "needed": guide.necessity,
                "risk": guide.risk.rawValue,
                "risk_explained": guide.riskExplanation,
                "undeclared": item.isUndeclared,
            ]
            if let app = item.primaryApplication?.name { object["belongs_to"] = app }
            if let modified = item.modified { object["modified"] = isoDate(modified) }
            // A folder carries `is_folder` and no `bytes`, rather than a size of
            // zero that a caller would reasonably read as "empty". The same rule
            // as the printed version, said in the shape a program wants.
            if isFolder {
                object["is_folder"] = true
            } else {
                object["bytes"] = item.size
            }
            return object
        }

        /// The verdict as a word a program can branch on, rather than as the
        /// sentence a reader wants. The sentence is beside it.
        private var verdictKey: String {
            switch verdict {
            case .ready: return "ready"
            case .inspect: return "look_first"
            case .leave: return "leave_alone"
            }
        }
    }

    // MARK: - Models & MCP

    private static func models(_ arguments: [String]) async throws -> Int32 {
        let options = Options(arguments)
        let action = options.positional.first ?? "list"
        let inventory = LocalModelInventory()
        await inventory.read()

        switch action {
        case "list":
            if options.json {
                let payload = modelsJSONPayload(inventory)
                if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
                   let text = String(data: data, encoding: .utf8) {
                    say(text)
                }
            } else {
                say(formatModelsSummary(inventory))
            }
            return 0

        case "load":
            guard options.positional.count >= 2 else {
                throw Failure(2, "Specify a model name or ID to load.", "housekeeper models load <name>")
            }
            let query = options.positional.dropFirst().joined(separator: " ")
            guard let target = findModel(query, in: inventory) else {
                throw Failure(1, "No local model matched \"\(query)\".", "housekeeper models list")
            }
            await inventory.load(target)
            if let problem = inventory.problem {
                throw Failure(1, problem)
            }
            say("Loaded \(target.name) (\(target.runtime.title)).")
            return 0

        case "unload":
            if options.positional.count >= 2 {
                let query = options.positional.dropFirst().joined(separator: " ")
                guard let target = findModel(query, in: inventory) else {
                    throw Failure(1, "No local model matched \"\(query)\".", "housekeeper models list")
                }
                await inventory.unload(target)
            } else {
                await inventory.freeEverything()
            }
            if let problem = inventory.problem {
                throw Failure(1, problem)
            }
            say("Unloaded.")
            return 0

        default:
            throw Failure(2, "Unknown models subcommand \"\(action)\".", "housekeeper models [list|load <name>|unload [<name>]]")
        }
    }

    private static func findModel(_ query: String, in inventory: LocalModelInventory) -> LocalModel? {
        let all = inventory.groups.flatMap { $0.models }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = all.first(where: {
            $0.id == trimmed || $0.reference == trimmed || $0.path == trimmed
                || $0.name.caseInsensitiveCompare(trimmed) == .orderedSame
        }) {
            return exact
        }
        let needle = trimmed.lowercased()
        return all.first(where: {
            $0.name.lowercased().contains(needle)
                || $0.id.lowercased().contains(needle)
                || ($0.path?.lowercased().contains(needle) ?? false)
        })
    }

    private static func modelsJSONPayload(_ inventory: LocalModelInventory) -> [String: Any] {
        let groups: [[String: Any]] = inventory.groups.map { group in
            let rows: [[String: Any]] = group.models.map { model in
                var row: [String: Any] = [
                    "id": model.id,
                    "name": model.name,
                    "runtime": group.runtime.title,
                    "loaded": model.loaded,
                    "can_load": model.control == .loadAndUnload,
                    "can_unload": model.control != .none
                ]
                if let bytes = model.bytes { row["disk_bytes"] = bytes }
                if let resident = model.residentBytes { row["resident_bytes"] = resident }
                if let path = model.path { row["path"] = path }
                if let note = model.note { row["note"] = note }
                return row
            }
            var entry: [String: Any] = [
                "runtime": group.runtime.title,
                "models": rows
            ]
            if let hint = group.hint { entry["hint"] = hint }
            return entry
        }
        return [
            "memory_free_bytes": inventory.memory.free,
            "memory_total_bytes": inventory.memory.total,
            "groups": groups
        ]
    }

    private static func formatModelsSummary(_ inventory: LocalModelInventory) -> String {
        let free = ByteCountFormatter.string(fromByteCount: Int64(inventory.memory.free), countStyle: .memory)
        let total = ByteCountFormatter.string(fromByteCount: Int64(inventory.memory.total), countStyle: .memory)
        var lines = ["Memory: \(free) free of \(total)"]
        for group in inventory.groups where !group.models.isEmpty {
            lines.append("")
            lines.append(group.runtime.title)
            for model in group.models {
                let status = model.loaded ? "[LOADED]" : "[idle]"
                let size = model.bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
                lines.append("  \(status) \(model.name) (\(size))  id=\(model.id)")
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func runMCPServer() async -> Int32 {
        let inventory = LocalModelInventory()

        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            guard let data = trimmed.data(using: .utf8),
                  let request = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }

            let method = request["method"] as? String ?? ""
            let id = request["id"]
            let params = request["params"] as? [String: Any] ?? [:]

            // Notifications have no id and expect no response.
            if id == nil { continue }

            let response: [String: Any]
            switch method {
            case "initialize":
                let clientVersion = (params["protocolVersion"] as? String) ?? "2024-11-05"
                response = mcpResult(id: id!, result: [
                    "protocolVersion": clientVersion,
                    "capabilities": ["tools": [:]],
                    "serverInfo": [
                        "name": "housekeeper",
                        "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
                    ]
                ])

            case "ping":
                response = mcpResult(id: id!, result: [:])

            case "tools/list":
                response = mcpResult(id: id!, result: ["tools": mcpToolsSchema()])

            case "tools/call":
                let toolName = params["name"] as? String ?? ""
                let args = params["arguments"] as? [String: Any] ?? [:]
                let (text, isError) = await callMCPTool(name: toolName, arguments: args, inventory: inventory)
                response = mcpResult(id: id!, result: [
                    "content": [["type": "text", "text": text]],
                    "isError": isError
                ])

            default:
                response = [
                    "jsonrpc": "2.0",
                    "id": id!,
                    "error": [
                        "code": -32601,
                        "message": "Method not found: \(method)"
                    ]
                ]
            }

            if let outData = try? JSONSerialization.data(withJSONObject: response, options: []),
               let outText = String(data: outData, encoding: .utf8) {
                print(outText)
                fflush(stdout)
            }
        }
        return 0
    }

    private static func mcpResult(id: Any, result: [String: Any]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    private static func mcpToolsSchema() -> [[String: Any]] {
        [
            [
                "name": "list_models",
                "description": "List all detected local AI models on this Mac (MLX, Ollama, LM Studio, Housekeeper) with loaded status, free RAM, and disk sizes.",
                "inputSchema": ["type": "object", "properties": [:]]
            ],
            [
                "name": "load_model",
                "description": "Load a local AI model into memory on this Mac.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "model": ["type": "string", "description": "Model name, path, or id from list_models."]
                    ],
                    "required": ["model"]
                ]
            ],
            [
                "name": "unload_model",
                "description": "Unload a loaded local AI model from RAM. Omit 'model' to unload all currently loaded models.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "model": ["type": "string", "description": "Optional model name, path, or id."]
                    ]
                ]
            ],
            [
                "name": "system_vitals",
                "description": "Read live Mac RAM breakdown (Activity Monitor accurate), memory pressure, swap used, disk free space, and Full Disk Access status.",
                "inputSchema": ["type": "object", "properties": [:]]
            ],
            [
                "name": "drive_health",
                "description": "Read internal and external SSD SMART health, temperature, wear percentage, and USB link errors.",
                "inputSchema": ["type": "object", "properties": [:]]
            ],
            [
                "name": "battery_health",
                "description": "Read Mac battery charge percentage, health percentage, cycle count, condition, and power adapter watts.",
                "inputSchema": ["type": "object", "properties": [:]]
            ],
            [
                "name": "explain_path",
                "description": "Explain a file or folder path on this Mac with Housekeeper's safety verdict and classification.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string", "description": "Absolute or ~-prefixed path to inspect."]
                    ],
                    "required": ["path"]
                ]
            ],
            [
                "name": "list_blocked_apps",
                "description": "List installed or downloaded .app bundles carrying an unapproved macOS com.apple.quarantine flag.",
                "inputSchema": ["type": "object", "properties": [:]]
            ],
            [
                "name": "clear_download_flag",
                "description": "Clear ONLY com.apple.quarantine on an explicit .app path (never modifies code signatures or disables Gatekeeper).",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "path": ["type": "string", "description": "Absolute path to an .app bundle."]
                    ],
                    "required": ["path"]
                ]
            ],
            [
                "name": "route_status",
                "description": "Inspect detected VPN clients (Surfshark, Windscribe, ExpressVPN), available protocols (including Surfshark Dausos), server counts, and the 10-minute Lazy Mode plan (excludes Israel). Read-only; never touches active VPN.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "provider": ["type": "string", "description": "Optional provider id: surfshark, windscribe, or expressvpn."]
                    ]
                ]
            ],
            [
                "name": "run_diagnostic",
                "description": "Run a read-only live Mac diagnostic probe: universal-control, sleep, memory, audio, fda, agent-wiring, or all.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "probe": ["type": "string", "description": "Probe name: universal-control, sleep, memory, audio, fda, agent-wiring, or all."]
                    ]
                ]
            ]
        ]
    }

    private static func callMCPTool(
        name: String,
        arguments: [String: Any],
        inventory: LocalModelInventory
    ) async -> (String, Bool) {
        switch name {
        case "list_models":
            await inventory.read()
            return (encodeJSON(modelsJSONPayload(inventory)) ?? formatModelsSummary(inventory), false)

        case "load_model":
            guard let query = arguments["model"] as? String, !query.isEmpty else {
                return ("Missing required 'model' argument.", true)
            }
            await inventory.read()
            guard let target = findModel(query, in: inventory) else {
                return ("No local model matched '\(query)'. Call list_models first.", true)
            }
            if target.loaded {
                return ("\(target.name) is already loaded in memory.", false)
            }
            await inventory.load(target)
            if let problem = inventory.problem {
                return (problem, true)
            }
            return ("Loaded \(target.name) (\(target.runtime.title)).", false)

        case "unload_model":
            await inventory.read()
            if let query = arguments["model"] as? String, !query.isEmpty {
                guard let target = findModel(query, in: inventory) else {
                    return ("No local model matched '\(query)'.", true)
                }
                await inventory.unload(target)
                if let problem = inventory.problem {
                    return (problem, true)
                }
                return ("Unloaded \(target.name).", false)
            } else {
                await inventory.freeEverything()
                if let problem = inventory.problem {
                    return (problem, true)
                }
                return ("Unloaded all loaded local models.", false)
            }

        case "system_vitals":
            return (encodeJSON(vitalsPayload()) ?? "Unable to encode system vitals.", false)

        case "drive_health":
            let payload = await drivesPayload()
            return (encodeJSON(payload) ?? "Unable to encode drive health.", false)

        case "battery_health":
            let payload = await batteryPayload()
            return (encodeJSON(payload) ?? "Unable to encode battery health.", false)

        case "explain_path":
            guard let rawPath = arguments["path"] as? String, !rawPath.isEmpty else {
                return ("Missing required 'path' argument.", true)
            }
            let expanded = (rawPath as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded).standardizedFileURL.resolvingSymlinksInPath()
            guard FileManager.default.fileExists(atPath: url.path) else {
                return ("Path does not exist: \(url.path)", true)
            }
            loadRules()
            let item = explainItem(for: url)
            let assessment = CleanupSafetyPolicy(protectedPaths: ProtectionList().entries.map(\.path)).assess(item)
            let row = Row(item: item, assessment: assessment)
            return (encodeJSON(row.document) ?? row.item.explanation ?? url.path, false)

        case "list_blocked_apps":
            let payload = blockedAppsPayload()
            return (encodeJSON(payload) ?? "Unable to encode blocked apps.", false)

        case "clear_download_flag":
            guard let rawPath = arguments["path"] as? String, !rawPath.isEmpty else {
                return ("Missing required 'path' argument.", true)
            }
            let url = URL(fileURLWithPath: (rawPath as NSString).expandingTildeInPath).standardizedFileURL
            await AppRepairEngine.shared.clearDownloadFlag(url: url)
            if let outcome = AppRepairEngine.shared.latestOutcome {
                let payload: [String: Any] = [
                    "appName": outcome.appName,
                    "path": outcome.url.path,
                    "succeeded": outcome.succeeded,
                    "message": outcome.message
                ]
                return (encodeJSON(payload) ?? outcome.message, !outcome.succeeded)
            }
            return ("No outcome returned from AppRepairEngine.", true)

        case "route_status":
            let filter = (arguments["provider"] as? String)?.lowercased()
            let payload = await routesPayload(providerFilter: filter, includeLazyPlan: true)
            return (encodeJSON(payload) ?? "Unable to encode route status.", false)

        case "run_diagnostic":
            let target = (arguments["probe"] as? String)?.lowercased() ?? "all"
            let payload = await diagnosticsPayload(target: target)
            return (encodeJSON(payload) ?? "Unable to encode diagnostic report.", false)

        default:
            return ("Unknown tool: \(name)", true)
        }
    }

    // MARK: - Robot-Ready Feature Subcommands

    private static func encodeJSON(_ object: Any) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private static func vitalsPayload() -> [String: Any] {
        let mem = MemoryBreakdown.readLive()
        let rootURL = URL(fileURLWithPath: "/")
        let rootValues = try? rootURL.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ])
        let attrs = try? FileManager.default.attributesOfFileSystem(forPath: "/")
        let diskTotal = rootValues?.volumeTotalCapacity.map(Int64.init)
            ?? (attrs?[.systemSize] as? NSNumber)?.int64Value ?? 0
        let diskStrictFree = rootValues?.volumeAvailableCapacity.map(Int64.init)
            ?? (attrs?[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
        let diskFree = rootValues?.volumeAvailableCapacityForImportantUsage ?? diskStrictFree
        let diskPurgeable = max(0, diskFree - diskStrictFree)
        let fda = PermissionProbe.hasFullDiskAccess()
        let freeMem = mem.totalBytes > mem.usedBytes ? mem.totalBytes - mem.usedBytes : 0
        return [
            "memory": [
                "totalBytes": mem.totalBytes,
                "usedBytes": mem.usedBytes,
                "freeBytes": freeMem,
                "appBytes": mem.appBytes,
                "wiredBytes": mem.wiredBytes,
                "compressedBytes": mem.compressedBytes,
                "cachedFilesBytes": mem.cachedFilesBytes,
                "swapUsedBytes": mem.swapUsedBytes,
                "pressure": mem.pressure.label
            ],
            "diskRoot": [
                "totalBytes": diskTotal,
                "freeBytes": diskFree,
                "strictFreeBytes": diskStrictFree,
                "purgeableBytes": diskPurgeable
            ],
            "fullDiskAccess": fda
        ]
    }

    private static func vitals(_ arguments: [String]) -> Int32 {
        let options = Options(arguments)
        let payload = vitalsPayload()
        if options.json {
            printJSON(payload)
            return 0
        }
        let mem = MemoryBreakdown.readLive()
        let fmt = ByteCountFormatter()
        fmt.countStyle = .binary
        Section.head("Mac Vitals")
        say("  Memory used:       \(fmt.string(fromByteCount: Int64(mem.usedBytes))) / \(fmt.string(fromByteCount: Int64(mem.totalBytes))) (\(mem.pressure.label))")
        say("  Swap used:         \(fmt.string(fromByteCount: Int64(mem.swapUsedBytes)))")
        if let root = payload["diskRoot"] as? [String: Any],
           let free = root["freeBytes"] as? Int64,
           let total = root["totalBytes"] as? Int64 {
            let dec = ByteCountFormatter()
            dec.countStyle = .file
            say("  Disk free (/):     \(dec.string(fromByteCount: free)) / \(dec.string(fromByteCount: total))")
        }
        say("  Full Disk Access:  \((payload["fullDiskAccess"] as? Bool) == true ? "Granted" : "Not granted")")
        return 0
    }

    private static func drivesPayload() async -> [String: Any] {
        let smartctl = DriveHealthEngine.findSmartctlBinary()
        let reports = await Task.detached(priority: .userInitiated) {
            DriveHealthEngine.collectDriveReports(smartctlPath: smartctl)
        }.value
        let items: [[String: Any]] = reports.map { d in
            var entry: [String: Any] = [
                "bsdName": d.bsdName,
                "name": d.displayName,
                "model": d.modelName,
                "protocol": d.protocolName,
                "internal": d.isInternal,
                "ssd": d.isSolidState,
                "totalBytes": d.totalBytes,
                "status": d.overallStatus.title,
                "diskutilSmart": d.diskutilSmartStatus,
                "summary": d.plainSummary
            ]
            if let free = d.freeBytes { entry["freeBytes"] = free }
            if let mount = d.mountPath { entry["mountPath"] = mount }
            if let smart = d.smart {
                var s: [String: Any] = [:]
                if let c = smart.temperatureCelsius { s["temperatureCelsius"] = c }
                if let u = smart.percentageUsed { s["percentageUsed"] = u }
                if let sp = smart.availableSparePercent { s["availableSparePercent"] = sp }
                if let h = smart.powerOnHours { s["powerOnHours"] = h }
                if let m = smart.mediaErrors { s["mediaErrors"] = m }
                entry["smart"] = s
            }
            if let usb = d.usb {
                entry["usb"] = [
                    "linkErrors": usb.linkErrorCount,
                    "ioReadErrors": usb.ioReadErrors,
                    "ioWriteErrors": usb.ioWriteErrors
                ]
            }
            return entry
        }
        return [
            "smartctlInstalled": smartctl != nil,
            "drives": items
        ]
    }

    private static func drives(_ arguments: [String]) async -> Int32 {
        let options = Options(arguments)
        let payload = await drivesPayload()
        if options.json {
            printJSON(payload)
            return 0
        }
        Section.head("Drive SMART Health")
        if let list = payload["drives"] as? [[String: Any]] {
            for d in list {
                let name = d["name"] as? String ?? "Drive"
                let status = d["status"] as? String ?? "Unknown"
                let summary = d["summary"] as? String ?? ""
                say("  \(name) [\(status)] — \(summary)")
            }
        }
        return 0
    }

    private static func batteryPayload() async -> [String: Any] {
        let t = await Task.detached(priority: .userInitiated) {
            BatteryHealthEngine.readHardwareTelemetry(tempCelsius: nil)
        }.value
        var dict: [String: Any] = [
            "hasBattery": t.hasBattery,
            "chargePercent": t.chargePercent,
            "healthPercent": t.healthPercent,
            "condition": t.condition.title,
            "cycleCount": t.cycleCount,
            "designCycleCount": t.designCycleCount,
            "isCharging": t.isCharging,
            "isPluggedIn": t.isPluggedIn,
            "isOptimizedHold": t.isOptimizedHold
        ]
        if let w = t.adapterWatts { dict["adapterWatts"] = w }
        if let c = t.temperatureCelsius { dict["temperatureCelsius"] = c }
        return dict
    }

    private static func battery(_ arguments: [String]) async -> Int32 {
        let options = Options(arguments)
        let payload = await batteryPayload()
        if options.json {
            printJSON(payload)
            return 0
        }
        Section.head("Battery Health")
        if (payload["hasBattery"] as? Bool) == true {
            say("  Charge:     \(payload["chargePercent"] ?? 0)% (\((payload["isPluggedIn"] as? Bool) == true ? "Plugged in" : "On battery"))")
            say("  Health:     \(payload["healthPercent"] ?? 0)% (\(payload["condition"] ?? "Unknown"))")
            say("  Cycles:     \(payload["cycleCount"] ?? 0) / \(payload["designCycleCount"] ?? 1000)")
        } else {
            say("  No internal battery detected.")
        }
        return 0
    }

    private static func routesPayload(providerFilter: String?, includeLazyPlan: Bool) async -> [String: Any] {
        var providersOut: [[String: Any]] = []
        for provider in ProviderRegistry.all {
            if let f = providerFilter, provider.kind.rawValue.lowercased() != f { continue }
            let st = await provider.probeStatus()
            let locs = await provider.loadLocations()
            let protos = await provider.protocolOptions()
            var entry: [String: Any] = [
                "id": provider.kind.rawValue,
                "name": provider.displayName,
                "managesSystemTunnel": provider.managesSystemTunnel,
                "installed": st.installed,
                "loggedIn": st.loggedIn,
                "tunnel": st.tunnel.rawValue,
                "detail": st.detail,
                "serverCount": locs.count,
                "protocols": protos.map { ["id": $0.id, "title": $0.title, "ports": $0.ports] }
            ]
            if let ver = st.appVersion { entry["appVersion"] = ver }
            if includeLazyPlan {
                let plan = LazySweepPlanner.plan(
                    locations: locs,
                    protocols: protos,
                    managesSystemTunnel: provider.managesSystemTunnel
                )
                entry["lazy10mPlan"] = [
                    "countriesCount": plan.countryNames.count,
                    "countries": plan.countryNames.sorted(),
                    "protocols": plan.protocolIDs.sorted(),
                    "estimatedSeconds": Int(plan.estimatedSeconds.rounded()),
                    "excludesIsrael": true
                ]
            }
            providersOut.append(entry)
        }
        return [
            "readOnly": true,
            "providers": providersOut
        ]
    }

    private static func routes(_ arguments: [String]) async -> Int32 {
        let options = Options(arguments)
        var providerFilter: String?
        if let idx = arguments.firstIndex(of: "--provider"), idx + 1 < arguments.count {
            providerFilter = arguments[idx + 1].lowercased()
        }
        let sub = options.positional.first?.lowercased() ?? "status"
        let payload = await routesPayload(providerFilter: providerFilter, includeLazyPlan: sub == "lazy-plan" || sub == "status")
        if options.json {
            printJSON(payload)
            return 0
        }
        Section.head("Route Sweep (\(sub))")
        if let list = payload["providers"] as? [[String: Any]] {
            for p in list {
                let name = p["name"] as? String ?? ""
                let detail = p["detail"] as? String ?? ""
                let count = p["serverCount"] as? Int ?? 0
                let protos = (p["protocols"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }.joined(separator: ", ")
                say("  \(name): \(detail) (\(count) servers · protocols: \(protos))")
                if sub == "lazy-plan", let plan = p["lazy10mPlan"] as? [String: Any] {
                    say("    Lazy 10m plan: \(plan["countriesCount"] ?? 0) countries, ~\(plan["estimatedSeconds"] ?? 0)s (Israel excluded)")
                }
            }
        }
        return 0
    }

    private static func blockedAppsPayload() -> [String: Any] {
        let apps = BlockedAppWatcher.scanUnapprovedQuarantinedApps(limitToRecentSeconds: nil)
        return [
            "count": apps.count,
            "apps": apps.map { [
                "name": $0.name,
                "path": $0.path,
                "folder": $0.folderLabel,
                "sourceApp": $0.sourceApp ?? ""
            ] }
        ]
    }

    private static func gatekeeper(_ arguments: [String]) async throws -> Int32 {
        let options = Options(arguments)
        let sub = options.positional.first?.lowercased() ?? "list"
        switch sub {
        case "list":
            let payload = blockedAppsPayload()
            if options.json {
                printJSON(payload)
                return 0
            }
            Section.head("Apps With Unapproved Download Flag")
            let list = payload["apps"] as? [[String: Any]] ?? []
            if list.isEmpty {
                say("  None found in /Applications, ~/Applications, ~/Downloads, or ~/Desktop.")
            } else {
                for a in list {
                    say("  \(a["name"] ?? "") — \(a["path"] ?? "")")
                }
            }
            return 0

        case "clear":
            guard options.positional.count >= 2 else {
                throw Failure(2, "Missing .app path for `gatekeeper clear`.", "housekeeper gatekeeper clear /Applications/SomeApp.app")
            }
            let url = URL(fileURLWithPath: (options.positional[1] as NSString).expandingTildeInPath).standardizedFileURL
            await AppRepairEngine.shared.clearDownloadFlag(url: url)
            guard let outcome = AppRepairEngine.shared.latestOutcome else { return 1 }
            if options.json {
                printJSON([
                    "appName": outcome.appName,
                    "path": outcome.url.path,
                    "succeeded": outcome.succeeded,
                    "message": outcome.message
                ])
            } else {
                say(outcome.message)
            }
            return outcome.succeeded ? 0 : 1

        default:
            throw Failure(2, "Unknown gatekeeper subcommand \"\(sub)\".", "housekeeper gatekeeper [list|clear <app-path>] [--json]")
        }
    }

    private static func diagnosticsPayload(target: String) async -> [String: Any] {
        let kinds: [HousekeeperDiagnostics.ProbeKind]
        switch target {
        case "universal-control", "uc": kinds = [.universalControl]
        case "sleep", "thermal":        kinds = [.sleepAndThermal]
        case "memory", "ram", "ai":     kinds = [.memoryAndAI]
        case "audio", "coreaudio":      kinds = [.audioCrackle]
        case "fda", "permissions":            kinds = [.fullDiskAccess]
        case "agent-wiring", "wiring", "mcp": kinds = [.agentWiring]
        default:                              kinds = HousekeeperDiagnostics.ProbeKind.allCases
        }
        let reports = await Task.detached(priority: .userInitiated) {
            kinds.map { HousekeeperDiagnostics.runProbe($0) }
        }.value
        return [
            "probes": reports.map { [
                "kind": $0.kind.rawValue,
                "findings": $0.findings
            ] }
        ]
    }

    private static func diagnose(_ arguments: [String]) async -> Int32 {
        let options = Options(arguments)
        let target = options.positional.first?.lowercased() ?? "all"
        let payload = await diagnosticsPayload(target: target)
        if options.json {
            printJSON(payload)
            return 0
        }
        Section.head("Diagnostics (\(target))")
        if let probes = payload["probes"] as? [[String: Any]] {
            for p in probes {
                say("  [\(p["kind"] ?? "")]")
                for line in (p["findings"] as? [String] ?? []) {
                    say("    - \(line)")
                }
            }
        }
        return 0
    }

    private static func aiWorkstation(_ arguments: [String]) async -> Int32 {
        let options = Options(arguments)
        let snap = await Task.detached(priority: .userInitiated) {
            AIWorkstationAuditor.scanAll(customEndpoints: UserDefaults.standard.stringArray(forKey: AIWorkstationStore.customEndpointsKey) ?? [])
        }.value
        if options.json {
            printJSON([
                "scannedConfigCount": snap.scannedConfigCount,
                "wiringFindings": snap.wiringFindings.map { [
                    "displayPath": $0.displayPath,
                    "severity": $0.severity.rawValue,
                    "title": $0.title,
                    "hasSafeFix": $0.fixProposal != nil
                ] },
                "logWarnings": snap.logWarnings,
                "runningServiceGroups": snap.serviceGroups.count,
                "stuckLaunchAgents": snap.stuckAgents.map(\.label),
                "leftoverCount": snap.leftovers.count,
                "leftoverBytes": snap.leftovers.reduce(Int64(0)) { $0 + $1.sizeBytes },
                "canonicalSkillCount": snap.canonicalSkillCount,
                "danglingSymlinks": snap.danglingSymlinks
            ])
            return 0
        }
        Section.head("AI Workstation")
        say("  Configs scanned: \(snap.scannedConfigCount), findings: \(snap.wiringFindings.count), log warnings: \(snap.logWarnings.count)")
        for f in snap.wiringFindings {
            say("  - [\(f.severity.rawValue)] \(f.displayPath): \(f.title)")
        }
        for w in snap.logWarnings {
            say("  - [log] \(w)")
        }
        say("  MCP host groups: \(snap.serviceGroups.count), failing LaunchAgents: \(snap.stuckAgents.count)")
        say("  Leftovers: \(snap.leftovers.count), canonical skills: \(snap.canonicalSkillCount), dangling links: \(snap.danglingSymlinks.count)")
        return 0
    }

    private static func dns(_ arguments: [String]) async -> Int32 {
        let options = Options(arguments)
        let raw = await Task.detached(priority: .userInitiated) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/scutil")
            p.arguments = ["--dns"]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = Pipe()
            try? p.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return String(data: data, encoding: .utf8) ?? ""
        }.value
        let nameservers = raw.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("nameserver[") }
            .compactMap { $0.components(separatedBy: ":").last?.trimmingCharacters(in: .whitespaces) }
        let unique = Array(NSOrderedSet(array: nameservers).compactMap { $0 as? String })
        if options.json {
            printJSON(["nameservers": unique])
        } else {
            Section.head("Active DNS Resolvers")
            say(unique.isEmpty ? "  None reported." : "  " + unique.joined(separator: ", "))
        }
        return 0
    }

    private static func apps(_ arguments: [String]) -> Int32 {
        let options = Options(arguments)
        let fm = FileManager.default
        let roots = ["/Applications", fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path]
        var list: [[String: Any]] = []
        for root in roots {
            guard let items = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for item in items.sorted() where item.lowercased().hasSuffix(".app") {
                let path = "\(root)/\(item)"
                let plist = NSDictionary(contentsOfFile: "\(path)/Contents/Info.plist")
                let bid = plist?["CFBundleIdentifier"] as? String ?? ""
                let ver = (plist?["CFBundleShortVersionString"] as? String) ?? (plist?["CFBundleVersion"] as? String) ?? ""
                let quarantined = getxattr(path, "com.apple.quarantine", nil, 0, 0, 0) >= 0
                list.append([
                    "name": (item as NSString).deletingPathExtension,
                    "path": path,
                    "bundleId": bid,
                    "version": ver,
                    "quarantined": quarantined
                ])
            }
        }
        if options.json {
            printJSON(["count": list.count, "apps": list])
        } else {
            Section.head("Installed Applications (\(list.count))")
            for a in list {
                let name = a["name"] as? String ?? ""
                let ver = a["version"] as? String ?? ""
                say("  \(name)\(ver.isEmpty ? "" : " (\(ver))")")
            }
        }
        return 0
    }

    // MARK: - Arguments

    struct Options {
        private(set) var flags: Set<String> = []
        private(set) var positional: [String] = []

        init(_ arguments: [String]) {
            for argument in arguments {
                if argument.hasPrefix("-") {
                    flags.insert(argument)
                } else {
                    positional.append(argument)
                }
            }
        }

        func has(_ flag: String) -> Bool { flags.contains(flag) }
        var json: Bool { flags.contains("--json") }
    }

    struct Failure: Error {
        let status: Int32
        let message: String
        var hint: String?

        init(_ status: Int32, _ message: String, _ hint: String? = nil) {
            self.status = status
            self.message = message
            self.hint = hint
        }

        static func unknownVerb(_ verb: String) -> Failure {
            Failure(2, "Housekeeping does not know the command \"\(verb)\".", "housekeeping help")
        }
    }

    enum Section {
        /// A heading with a rule under it, so the answer reads as a page rather
        /// than as one long scroll.
        static func head(_ text: String) {
            print(text)
            print(String(repeating: "─", count: min(text.count, 78)))
        }
    }
}
