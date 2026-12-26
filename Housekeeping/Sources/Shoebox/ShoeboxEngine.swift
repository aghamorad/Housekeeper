// Housekeeper — Shoebox Checker Retention Engine & Safe Same-Volume Trash Mover
//
// Implements all retention categories (A–G + Signpost Hygiene), Final-Draft-Only
// conservatism, Symlink-First Guard integration, deduplicated sizing (hardlink &
// nested-tree safe), preview-to-execution revalidation, same-volume Trash moves,
// collision-safe naming, and Markdown recovery journals.

import Foundation
import Darwin

enum ShoeboxEngine {
    private struct DevIno: Hashable {
        let dev: UInt64
        let ino: UInt64
    }

    private struct SemVer: Comparable, Hashable {
        let major: Int
        let minor: Int
        let patch: Int

        static func < (lhs: SemVer, rhs: SemVer) -> Bool {
            if lhs.major != rhs.major { return lhs.major < rhs.major }
            if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
            return lhs.patch < rhs.patch
        }

        var description: String { "\(major).\(minor).\(patch)" }
    }

    private static let protectedNames: Set<String> = [
        "what dots did", "what dot did", "docs", "design", "resources", "sources",
        "tests", "housekeepingtests", "00 - final approved", "03 - psds",
        "deriveddata", "runtime-data", "sha256sums.txt", "production workbench",
        "new score", "originals", "masters", "raw footage", "voice"
    ]

    private static let mediaProtectedExtensions: Set<String> = [
        "drp", "fcpxml", "prproj", "logicx", "als", "aep", "wav", "aiff", "flac", "psd", "ai", "indd"
    ]

    // MARK: - Local Config Loader (Privacy-Clean)

    nonisolated static func loadLocalConfig(from url: URL = ShoeboxScanConfig.defaultConfigFileURL()) -> ShoeboxScanConfig {
        var config = ShoeboxScanConfig(roots: [])

        // Optional environment override for automated/QA fixture sessions.
        if let envRoot = ProcessInfo.processInfo.environment["HOUSEKEEPER_SHOEBOX_ROOT"], !envRoot.isEmpty {
            let paths = envRoot.split(separator: ":").map { URL(fileURLWithPath: String($0), isDirectory: true) }
            config.roots = paths
            if let envSym = ProcessInfo.processInfo.environment["HOUSEKEEPER_SHOEBOX_SYMLINK_ROOTS"], !envSym.isEmpty {
                config.symlinkScanRoots = envSym.split(separator: ":").map { URL(fileURLWithPath: String($0), isDirectory: true) }
            }
            return config
        }

        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(ShoeboxLocalConfigFile.self, from: data) else {
            return config
        }

        let expand: (String) -> URL = { raw in
            let expanded = (raw as NSString).expandingTildeInPath
            return URL(fileURLWithPath: expanded, isDirectory: true)
        }

        if let roots = decoded.roots {
            config.roots = roots.filter { !$0.isEmpty }.map(expand)
        }
        if let symRoots = decoded.symlinkScanRoots {
            config.symlinkScanRoots = symRoots.filter { !$0.isEmpty }.map(expand)
        }
        if let backups = decoded.independentBackupRoots {
            config.independentBackupRoots = backups.filter { !$0.isEmpty }.map(expand)
        }
        if let keepR = decoded.keepReleases {
            config.keepReleases = min(max(keepR, 1), 10)
        }
        if let keepS = decoded.keepSnapshots {
            config.keepSnapshots = min(max(keepS, 1), 10)
        }
        if let jDir = decoded.journalDirectory, !jDir.isEmpty {
            config.journalDirectory = expand(jDir)
        }
        return config
    }

    // MARK: - Main Scan Entry Point (Read-Only Dry Run)

    nonisolated static func scan(config: ShoeboxScanConfig) -> ShoeboxScanReport {
        let start = Date()
        let fm = FileManager.default
        var scannedRoots: [URL] = []
        var unavailableRoots: [ShoeboxUnavailableRoot] = []
        var candidates: [ShoeboxCandidate] = []
        var seenCandidatePaths: Set<String> = []

        let deployedVersions = discoverDeployedAppVersions(in: config.deployedAppDirectories)

        // Pre-scan symlink roots once for the entire run.
        let symlinkScan: ShoeboxSymlinkScanResult
        if config.symlinkScanRoots.isEmpty {
            symlinkScan = ShoeboxSymlinkScanResult(links: [], coverageIncomplete: false, inaccessiblePaths: [])
        } else {
            symlinkScan = ShoeboxSymlinkGuard.scanSymlinks(in: config.symlinkScanRoots)
        }

        for root in config.roots {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
                let reason = root.path.hasPrefix("/Volumes/")
                    ? "This external drive or folder is not currently connected."
                    : "This folder does not exist or cannot be reached."
                unavailableRoots.append(ShoeboxUnavailableRoot(path: root, reason: reason))
                continue
            }
            guard (try? fm.contentsOfDirectory(atPath: root.path)) != nil else {
                unavailableRoots.append(ShoeboxUnavailableRoot(
                    path: root,
                    reason: "Permission denied when opening this folder. Grant folder access in System Settings."
                ))
                continue
            }
            scannedRoots.append(root)

            let projects = discoverProjects(in: root)
            for project in projects {
                let projectItems = scanProject(
                    project,
                    config: config,
                    deployedVersions: deployedVersions,
                    symlinkScan: symlinkScan
                )
                for item in projectItems {
                    let canonicalKey = (ShoeboxSymlinkGuard.canonicalizedExistingPath(item.path)?.path ?? item.path.standardizedFileURL.path)
                        + "::" + item.category.rawValue
                    if !seenCandidatePaths.contains(canonicalKey) {
                        seenCandidatePaths.insert(canonicalKey)
                        candidates.append(item)
                    }
                }
            }
        }

        // Sort deterministically: disposition priority, then descending bytes, then display name.
        candidates.sort { lhs, rhs in
            if lhs.disposition != rhs.disposition {
                return dispositionRank(lhs.disposition) < dispositionRank(rhs.disposition)
            }
            if lhs.bytes != rhs.bytes { return lhs.bytes > rhs.bytes }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }

        let safeTotal = deduplicatedSelectionTotals(candidates.filter { $0.disposition == .safeCandidate }).bytes
        let reviewTotal = deduplicatedSelectionTotals(candidates.filter { $0.disposition == .needsReview && $0.category.supportsTrashMove }).bytes

        let coverageNote: String? = symlinkScan.coverageIncomplete
            ? "Could not read \(symlinkScan.inaccessiblePaths.count) folder(s) while checking symbolic links, so unsafe moves are held back."
            : nil

        return ShoeboxScanReport(
            scannedAt: Date(),
            rootsScanned: scannedRoots,
            unavailableRoots: unavailableRoots,
            candidates: candidates,
            symlinkCoverageIncomplete: symlinkScan.coverageIncomplete,
            symlinkCoverageNote: coverageNote,
            totalSafeBytes: safeTotal,
            totalReviewBytes: reviewTotal,
            elapsedSeconds: Date().timeIntervalSince(start)
        )
    }

    private nonisolated static func dispositionRank(_ d: ShoeboxDisposition) -> Int {
        switch d {
        case .safeCandidate: return 0
        case .needsReview: return 1
        case .insufficientEvidence: return 2
        case .protected: return 3
        }
    }

    private nonisolated static func discoverProjects(in root: URL) -> [URL] {
        let fm = FileManager.default
        // If root itself looks like a single project (has .git, dist/, Distribution/, .build/, HANDOFF.md, Publications/),
        // scan it directly AND also check its immediate subdirectories if it is a container folder.
        let projectMarkers = [".git", "dist", "Distribution", ".build", "HANDOFF.md", "Read Me.md", "Publications", "Production Workbench"]
        let rootIsProject = projectMarkers.contains { fm.fileExists(atPath: root.appendingPathComponent($0).path) }

        var results: [URL] = []
        if rootIsProject {
            results.append(root)
        }

        if let children = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]) {
            let childDirs = children.filter { url in
                var st = stat()
                guard lstat(url.path, &st) == 0 else { return false }
                let mode = st.st_mode & S_IFMT
                if mode == S_IFDIR { return true }
                // Follow top-level workspace symlinks only if they point to a real existing directory.
                if mode == S_IFLNK {
                    var targetSt = stat()
                    return stat(url.path, &targetSt) == 0 && (targetSt.st_mode & S_IFMT) == S_IFDIR
                }
                return false
            }
            if !rootIsProject {
                results.append(contentsOf: childDirs.sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending })
            }
        }
        return results
    }

    // MARK: - Per-Project Category Evaluation

    private nonisolated static func scanProject(
        _ project: URL,
        config: ShoeboxScanConfig,
        deployedVersions: [String: Set<String>],
        symlinkScan: ShoeboxSymlinkScanResult
    ) -> [ShoeboxCandidate] {
        var out: [ShoeboxCandidate] = []
        let projectName = project.lastPathComponent

        // Category A: Keep-Latest-N Releases
        out.append(contentsOf: scanReleases(
            project: project,
            projectName: projectName,
            config: config,
            deployedVersions: deployedVersions,
            symlinkScan: symlinkScan
        ))

        // Category B: Ephemeral Builds
        out.append(contentsOf: scanEphemeralBuilds(
            project: project,
            projectName: projectName,
            config: config,
            symlinkScan: symlinkScan
        ))

        // Category C: Reproducible Build Caches
        out.append(contentsOf: scanReproducibleCaches(
            project: project,
            projectName: projectName,
            config: config,
            symlinkScan: symlinkScan
        ))

        // Category D: Old Film Scores & Intermediate Renders (always review or protected, never auto-safe)
        if config.includeOptionalCategories.contains(.oldMediaRenders) {
            out.append(contentsOf: scanOldMediaRenders(
                project: project,
                projectName: projectName,
                symlinkScan: symlinkScan
            ))
        }

        // Category E: Git LFS Download Cache (read-only inspection)
        if config.includeOptionalCategories.contains(.gitLFSCache) {
            if let lfsItem = scanGitLFSCache(project: project, projectName: projectName, config: config) {
                out.append(lfsItem)
            }
        }

        // Category F: Closed Book Proof History
        if config.includeOptionalCategories.contains(.closedProofHistory) {
            out.append(contentsOf: scanClosedProofHistory(
                project: project,
                projectName: projectName,
                config: config,
                symlinkScan: symlinkScan
            ))
        }

        // Category G: Dated Snapshot Dumps
        if config.includeOptionalCategories.contains(.datedSnapshots) {
            out.append(contentsOf: scanDatedSnapshots(
                project: project,
                projectName: projectName,
                config: config,
                symlinkScan: symlinkScan
            ))
        }

        // Signpost Hygiene (advisory only)
        if config.includeOptionalCategories.contains(.signpostHygiene) {
            out.append(contentsOf: scanSignpostHygiene(project: project, projectName: projectName))
        }

        return out
    }

    // MARK: - Category A: Keep-Latest-N Releases

    private struct ReleaseEntry {
        let url: URL
        let familyKey: String
        let version: SemVer?
        let versionText: String
        let isCleanRelease: Bool
        let isPinned: Bool
        let isDeployed: Bool
        let isDirectory: Bool
    }

    private nonisolated static func scanReleases(
        project: URL,
        projectName: String,
        config: ShoeboxScanConfig,
        deployedVersions: [String: Set<String>],
        symlinkScan: ShoeboxSymlinkScanResult
    ) -> [ShoeboxCandidate] {
        let fm = FileManager.default
        var results: [ShoeboxCandidate] = []
        let keepN = max(1, config.keepReleases)

        for folderName in ["dist", "Distribution"] {
            let relDir = project.appendingPathComponent(folderName, isDirectory: true)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: relDir.path, isDirectory: &isDir), isDir.boolValue else { continue }
            guard let items = try? fm.contentsOfDirectory(at: relDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                continue
            }

            var grouped: [String: [ReleaseEntry]] = [:]
            var ambiguous: [URL] = []

            for item in items {
                let name = item.lastPathComponent
                if name.lowercased() == "sha256sums.txt" || name.hasSuffix(".sha256") { continue }
                if name.lowercased().hasSuffix("-staging") { continue } // Handled by Category B

                var st = stat()
                guard lstat(item.path, &st) == 0 else { continue }
                let itemIsDir = (st.st_mode & S_IFMT) == S_IFDIR
                let isZip = !itemIsDir && item.pathExtension.lowercased() == "zip"
                guard itemIsDir || isZip else { continue }

                if let parsed = parseReleaseName(name, isDirectory: itemIsDir, fallbackProduct: projectName) {
                    let isPinned = itemIsDir && (
                        fm.fileExists(atPath: item.appendingPathComponent(".shoebox-pin").path) ||
                        fm.fileExists(atPath: item.appendingPathComponent(".keep").path)
                    )
                    let deployedSet = deployedVersions[parsed.productKey] ?? deployedVersions[normalizeProductKey(projectName)] ?? []
                    let isDeployed = deployedSet.contains(parsed.version.description)
                    let entry = ReleaseEntry(
                        url: item,
                        familyKey: "\(parsed.productKey)::\(itemIsDir ? "dir" : "zip")",
                        version: parsed.version,
                        versionText: parsed.version.description,
                        isCleanRelease: parsed.isClean,
                        isPinned: isPinned,
                        isDeployed: isDeployed,
                        isDirectory: itemIsDir
                    )
                    grouped[entry.familyKey, default: []].append(entry)
                } else if looksVersionLikeButAmbiguous(name) {
                    ambiguous.append(item)
                }
            }

            // Conservative handling for ambiguous version names.
            for ambURL in ambiguous {
                let item = makeCandidate(
                    project: project,
                    projectName: projectName,
                    url: ambURL,
                    category: .keepLatestReleases,
                    baseDisposition: .insufficientEvidence,
                    explanation: "Version order for \"\(ambURL.lastPathComponent)\" is unclear, so it is held back for safety.",
                    whatRemains: "Nothing in \(folderName)/ will be moved automatically for this item.",
                    whatCouldGoWrong: "Guessing the order of non-standard version labels could remove the wrong release.",
                    symlinkScan: symlinkScan,
                    symlinkCoverageIncomplete: symlinkScan.coverageIncomplete
                )
                results.append(item)
            }

            // Evaluate each release family independently so unrelated products never mix.
            for (_, entries) in grouped.sorted(by: { $0.key < $1.key }) {
                let cleanVersions = Array(Set(entries.compactMap { $0.isCleanRelease ? $0.version : nil })).sorted(by: >)
                let keepSet = Set(cleanVersions.prefix(keepN))
                let keptLabels = cleanVersions.prefix(keepN).map { "v\($0.description)" }.joined(separator: ", ")

                for entry in entries {
                    guard let ver = entry.version else { continue }
                    let isNewestKept = entry.isCleanRelease && keepSet.contains(ver)

                    if isNewestKept {
                        results.append(makeCandidate(
                            project: project,
                            projectName: projectName,
                            url: entry.url,
                            category: .keepLatestReleases,
                            baseDisposition: .protected,
                            explanation: "Protected as one of your latest \(keepN) clean release(s) (v\(ver.description)).",
                            whatRemains: "Kept in \(folderName)/ as your current release.",
                            whatCouldGoWrong: "Removing your newest release could leave you without a working copy.",
                            symlinkScan: symlinkScan,
                            symlinkCoverageIncomplete: symlinkScan.coverageIncomplete
                        ))
                        continue
                    }

                    if entry.isPinned {
                        results.append(makeCandidate(
                            project: project,
                            projectName: projectName,
                            url: entry.url,
                            category: .keepLatestReleases,
                            baseDisposition: .protected,
                            explanation: "Protected because this release is pinned (.shoebox-pin / .keep).",
                            whatRemains: "Kept untouched alongside \(keptLabels.isEmpty ? "other releases" : keptLabels).",
                            whatCouldGoWrong: "Unpinning manually is required before moving a pinned release.",
                            symlinkScan: symlinkScan,
                            symlinkCoverageIncomplete: symlinkScan.coverageIncomplete
                        ))
                        continue
                    }

                    if entry.isDeployed {
                        results.append(makeCandidate(
                            project: project,
                            projectName: projectName,
                            url: entry.url,
                            category: .keepLatestReleases,
                            baseDisposition: .protected,
                            explanation: "Protected because v\(ver.description) matches the version currently installed in Applications.",
                            whatRemains: "Kept untouched while v\(ver.description) is deployed.",
                            whatCouldGoWrong: "Removing the archive of a currently installed version complicates rollback.",
                            symlinkScan: symlinkScan,
                            symlinkCoverageIncomplete: symlinkScan.coverageIncomplete
                        ))
                        continue
                    }

                    if !entry.isCleanRelease && cleanVersions.isEmpty {
                        results.append(makeCandidate(
                            project: project,
                            projectName: projectName,
                            url: entry.url,
                            category: .keepLatestReleases,
                            baseDisposition: .protected,
                            explanation: "Kept because no newer clean release exists to replace this prerelease (v\(ver.description)).",
                            whatRemains: "Kept until a newer clean release is packaged.",
                            whatCouldGoWrong: "Removing the only packaged prerelease could lose your latest build.",
                            symlinkScan: symlinkScan,
                            symlinkCoverageIncomplete: symlinkScan.coverageIncomplete
                        ))
                        continue
                    }

                    if !entry.isCleanRelease {
                        // Only treat a prerelease as superseded if a clean release of >= version exists.
                        let highestClean = cleanVersions.first
                        if let hc = highestClean, hc >= ver {
                            results.append(makeCandidate(
                                project: project,
                                projectName: projectName,
                                url: entry.url,
                                category: .keepLatestReleases,
                                baseDisposition: .safeCandidate,
                                explanation: "Superseded prerelease build replaced by clean release \(keptLabels).",
                                whatRemains: "Clean release(s) \(keptLabels) remain untouched in \(folderName)/.",
                                whatCouldGoWrong: "If you still need this prerelease test build, restore it from Trash.",
                                symlinkScan: symlinkScan,
                                symlinkCoverageIncomplete: symlinkScan.coverageIncomplete
                            ))
                        } else {
                            results.append(makeCandidate(
                                project: project,
                                projectName: projectName,
                                url: entry.url,
                                category: .keepLatestReleases,
                                baseDisposition: .protected,
                                explanation: "Protected because this prerelease (v\(ver.description)) is newer than the latest clean release.",
                                whatRemains: "Kept untouched alongside \(keptLabels).",
                                whatCouldGoWrong: "Removing an unreleased preview build could discard active test work.",
                                symlinkScan: symlinkScan,
                                symlinkCoverageIncomplete: symlinkScan.coverageIncomplete
                            ))
                        }
                        continue
                    }

                    // Older clean release beyond Keep-Latest-N
                    results.append(makeCandidate(
                        project: project,
                        projectName: projectName,
                        url: entry.url,
                        category: .keepLatestReleases,
                        baseDisposition: .safeCandidate,
                        explanation: "Older release v\(ver.description) replaced by newer release(s) \(keptLabels).",
                        whatRemains: "Release(s) \(keptLabels) remain safely in \(folderName)/.",
                        whatCouldGoWrong: "If you ever need v\(ver.description) again, restore it from Trash using the recovery journal.",
                        symlinkScan: symlinkScan,
                        symlinkCoverageIncomplete: symlinkScan.coverageIncomplete
                    ))
                }
            }
        }
        return results
    }

    private struct ParsedRelease {
        let productKey: String
        let version: SemVer
        let isClean: Bool
    }

    private nonisolated static func parseReleaseName(_ name: String, isDirectory: Bool, fallbackProduct: String) -> ParsedRelease? {
        // Directory: v1.2.3, 1.2.3, v1.2.3-rc1, Product-v1.2.3, Product-1.2.3-beta
        let base = isDirectory ? name : (name as NSString).deletingPathExtension
        let pattern = #"^(?:([A-Za-z0-9][A-Za-z0-9._ -]*?)[-_ ])?v?(\d+)\.(\d+)\.(\d+)(.*)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: base, range: NSRange(base.startIndex..., in: base)) else {
            return nil
        }

        func capture(_ idx: Int) -> String? {
            let r = match.range(at: idx)
            guard r.location != NSNotFound, let range = Range(r, in: base) else { return nil }
            return String(base[range])
        }

        guard let majStr = capture(2), let minStr = capture(3), let patStr = capture(4),
              let maj = Int(majStr), let min = Int(minStr), let pat = Int(patStr) else {
            return nil
        }

        let rawPrefix = capture(1) ?? fallbackProduct
        let tail = (capture(5) ?? "").lowercased()

        // Architecture / platform suffixes on zips (e.g. -universal, -macos-arm64, -win-x64) are clean releases.
        let prereleaseTokens = ["-rc", ".rc", "-beta", ".beta", "-alpha", ".alpha", "-hotfix", "-dev", "-pre", "-draft", "-test", "-preview", "-staging"]
        let isPrerelease = prereleaseTokens.contains { tail.contains($0) }

        // If tail has unexpected non-platform text, treat conservatively unless empty or recognized arch/os tag.
        let allowedCleanTails = ["", "-universal", "-arm64", "-x64", "-x86_64", "-macos", "-macos-universal", "-macos-arm64", "-windows-x64", "-windows-arm64", "-win-x64", "-win-arm64"]
        let isKnownCleanTail = allowedCleanTails.contains(tail)
        if !isPrerelease && !isKnownCleanTail && !tail.isEmpty {
            // Ambiguous suffix -> decline to parse so it's treated conservatively as ambiguous!
            return nil
        }

        return ParsedRelease(
            productKey: normalizeProductKey(rawPrefix),
            version: SemVer(major: maj, minor: min, patch: pat),
            isClean: !isPrerelease
        )
    }

    private nonisolated static func looksVersionLikeButAmbiguous(_ name: String) -> Bool {
        let lower = name.lowercased()
        let hasDigit = lower.contains(where: \.isNumber)
        if lower.hasPrefix("v") && lower.dropFirst().first?.isNumber == true { return true }
        if hasDigit && (lower.contains("release") || lower.contains("version") || lower.contains("final")) { return true }
        return false
    }

    private nonisolated static func normalizeProductKey(_ raw: String) -> String {
        raw.lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: "_", with: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: "-_. "))
    }

    private nonisolated static func discoverDeployedAppVersions(in directories: [URL]) -> [String: Set<String>] {
        let fm = FileManager.default
        var map: [String: Set<String>] = [:]
        for dir in directories {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                continue
            }
            for item in items where item.pathExtension.lowercased() == "app" {
                let plistURL = item.appendingPathComponent("Contents/Info.plist")
                guard let data = try? Data(contentsOf: plistURL),
                      let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                      let shortVer = dict["CFBundleShortVersionString"] as? String else {
                    continue
                }
                let appName = (item.lastPathComponent as NSString).deletingPathExtension
                let key = normalizeProductKey(appName)
                map[key, default: []].insert(shortVer)
                if let bundleName = dict["CFBundleName"] as? String {
                    map[normalizeProductKey(bundleName), default: []].insert(shortVer)
                }
            }
        }
        return map
    }

    // MARK: - Category B: Ephemeral Builds

    private nonisolated static func scanEphemeralBuilds(
        project: URL,
        projectName: String,
        config: ShoeboxScanConfig,
        symlinkScan: ShoeboxSymlinkScanResult
    ) -> [ShoeboxCandidate] {
        let fm = FileManager.default
        var results: [ShoeboxCandidate] = []
        let now = Date()

        func evaluateEphemeral(_ item: URL, label: String) {
            let name = item.lastPathComponent
            if protectedNames.contains(name.lowercased()) { return }
            let isActive = isBuildActive(at: item, now: now, graceSeconds: config.activeBuildGraceSeconds)
            if isActive {
                results.append(makeCandidate(
                    project: project,
                    projectName: projectName,
                    url: item,
                    category: .ephemeralBuilds,
                    baseDisposition: .protected,
                    explanation: "Protected because this temporary build was modified very recently or holds an active lock.",
                    whatRemains: "Kept untouched while active build or test work is underway.",
                    whatCouldGoWrong: "Moving an in-progress build folder can interrupt an active compile or test run.",
                    symlinkScan: symlinkScan,
                    symlinkCoverageIncomplete: symlinkScan.coverageIncomplete
                ))
            } else {
                results.append(makeCandidate(
                    project: project,
                    projectName: projectName,
                    url: item,
                    category: .ephemeralBuilds,
                    baseDisposition: .safeCandidate,
                    explanation: "Idle \(label) folder left behind after an earlier build finished.",
                    whatRemains: "Your source code and finished releases remain untouched.",
                    whatCouldGoWrong: "If you still need this temporary build output, restore it from Trash.",
                    symlinkScan: symlinkScan,
                    symlinkCoverageIncomplete: symlinkScan.coverageIncomplete
                ))
            }
        }

        let dotBuild = project.appendingPathComponent(".build", isDirectory: true)
        if let items = try? fm.contentsOfDirectory(at: dotBuild, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for item in items {
                var st = stat()
                guard lstat(item.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { continue }
                let name = item.lastPathComponent
                if name.hasPrefix("candidate-") || name.hasPrefix("final-v") || name.hasSuffix("-staging") || name.hasPrefix("staging-") {
                    evaluateEphemeral(item, label: "candidate/staging build")
                }
            }
        }

        for relDirName in ["dist", "Distribution"] {
            let relDir = project.appendingPathComponent(relDirName, isDirectory: true)
            if let items = try? fm.contentsOfDirectory(at: relDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                for item in items {
                    var st = stat()
                    guard lstat(item.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { continue }
                    let name = item.lastPathComponent.lowercased()
                    if name.hasSuffix("-staging") || name.hasPrefix("candidate-") {
                        evaluateEphemeral(item, label: "staging release")
                    }
                }
            }
        }

        return results
    }

    private nonisolated static func isBuildActive(at dir: URL, now: Date, graceSeconds: TimeInterval) -> Bool {
        let fm = FileManager.default
        let lockNames = [".lock", "build.lock", ".in-progress", "build.pid", ".building"]
        for lock in lockNames where fm.fileExists(atPath: dir.appendingPathComponent(lock).path) {
            return true
        }
        guard graceSeconds > 0 else { return false }
        if let attrs = try? fm.attributesOfItem(atPath: dir.path),
           let mdate = attrs[.modificationDate] as? Date,
           now.timeIntervalSince(mdate) < graceSeconds {
            return true
        }
        return false
    }

    // MARK: - Category C: Reproducible Build Caches

    struct ChecksumManifestValidation: Equatable, Sendable {
        let isValid: Bool
        let verifiedEntries: Int
        let reason: String
    }

    nonisolated static func validateChecksumManifest(at sumsURL: URL, distDirectory: URL) -> ChecksumManifestValidation {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sumsURL.path) else {
            return ChecksumManifestValidation(isValid: false, verifiedEntries: 0, reason: "Sibling dist/SHA256SUMS.txt is missing.")
        }
        guard let content = try? String(contentsOf: sumsURL, encoding: .utf8) else {
            return ChecksumManifestValidation(isValid: false, verifiedEntries: 0, reason: "dist/SHA256SUMS.txt could not be read as text.")
        }

        let lines = content.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }

        guard !lines.isEmpty else {
            return ChecksumManifestValidation(isValid: false, verifiedEntries: 0, reason: "dist/SHA256SUMS.txt is empty and proves no release artifacts.")
        }

        let lineRegex = try? NSRegularExpression(pattern: #"^([0-9a-fA-F]{64})[ \t]+\*?(.+)$"#)
        var verified = 0

        for line in lines {
            guard let regex = lineRegex,
                  let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let pathRange = Range(match.range(at: 2), in: line) else {
                return ChecksumManifestValidation(isValid: false, verifiedEntries: 0, reason: "dist/SHA256SUMS.txt contains a malformed checksum line.")
            }
            let relPath = String(line[pathRange]).trimmingCharacters(in: .whitespaces)
            if relPath.hasPrefix("/") || relPath.contains("..") {
                return ChecksumManifestValidation(isValid: false, verifiedEntries: 0, reason: "dist/SHA256SUMS.txt references an unsafe path outside dist/.")
            }
            let artifactURL = distDirectory.appendingPathComponent(relPath)
            var st = stat()
            guard lstat(artifactURL.path, &st) == 0,
                  (st.st_mode & S_IFMT) == S_IFREG,
                  st.st_size > 0 else {
                return ChecksumManifestValidation(isValid: false, verifiedEntries: 0, reason: "Release file \"\(relPath)\" listed in SHA256SUMS.txt is missing or empty.")
            }
            verified += 1
        }

        return ChecksumManifestValidation(isValid: true, verifiedEntries: verified, reason: "Verified \(verified) release artifact(s) in dist/SHA256SUMS.txt.")
    }

    private nonisolated static func scanReproducibleCaches(
        project: URL,
        projectName: String,
        config: ShoeboxScanConfig,
        symlinkScan: ShoeboxSymlinkScanResult
    ) -> [ShoeboxCandidate] {
        let fm = FileManager.default
        var results: [ShoeboxCandidate] = []

        var checkRoots: [URL] = [project]
        if let children = try? fm.contentsOfDirectory(at: project, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for child in children {
                var st = stat()
                if lstat(child.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR {
                    let lname = child.lastPathComponent.lowercased()
                    if !protectedNames.contains(lname) && lname != "build" && lname != "dist" && lname != "distribution" {
                        checkRoots.append(child)
                    }
                }
            }
        }

        for container in checkRoots {
            let buildDir = container.appendingPathComponent("build", isDirectory: true)
            let distDir = container.appendingPathComponent("dist", isDirectory: true)
            var bIsDir: ObjCBool = false
            var dIsDir: ObjCBool = false
            guard fm.fileExists(atPath: buildDir.path, isDirectory: &bIsDir), bIsDir.boolValue,
                  fm.fileExists(atPath: distDir.path, isDirectory: &dIsDir), dIsDir.boolValue else {
                continue
            }

            let sumsURL = distDir.appendingPathComponent("SHA256SUMS.txt")
            let validation = validateChecksumManifest(at: sumsURL, distDirectory: distDir)
            if validation.isValid {
                results.append(makeCandidate(
                    project: project,
                    projectName: projectName,
                    url: buildDir,
                    category: .reproducibleCaches,
                    baseDisposition: .safeCandidate,
                    explanation: "Intermediate build cache sitting next to a verified dist/ release (\(validation.verifiedEntries) checksummed file(s)).",
                    whatRemains: "Finished release files and SHA256SUMS.txt in dist/ plus all source files stay intact.",
                    whatCouldGoWrong: "Rebuilding later will recreate this cache from source, or you can restore it from Trash.",
                    symlinkScan: symlinkScan,
                    symlinkCoverageIncomplete: symlinkScan.coverageIncomplete
                ))
            } else {
                results.append(makeCandidate(
                    project: project,
                    projectName: projectName,
                    url: buildDir,
                    category: .reproducibleCaches,
                    baseDisposition: .insufficientEvidence,
                    explanation: "Held back because \(validation.reason)",
                    whatRemains: "Kept untouched until a valid dist/SHA256SUMS.txt confirms finished output.",
                    whatCouldGoWrong: "Removing build/ without verified finished outputs could discard an incomplete build.",
                    symlinkScan: symlinkScan,
                    symlinkCoverageIncomplete: symlinkScan.coverageIncomplete
                ))
            }
        }
        return results
    }

    // MARK: - Category D: Old Film Scores & Intermediate Renders

    private nonisolated static func scanOldMediaRenders(
        project: URL,
        projectName: String,
        symlinkScan: ShoeboxSymlinkScanResult
    ) -> [ShoeboxCandidate] {
        let fm = FileManager.default
        var results: [ShoeboxCandidate] = []

        // Require positive evidence of a documented newer current cut or score.
        let hasNewScore = fm.fileExists(atPath: project.appendingPathComponent("New Score").path)
        let signpostText = [project.appendingPathComponent("HANDOFF.md"), project.appendingPathComponent("Read Me.md")]
            .compactMap { try? String(contentsOf: $0, encoding: .utf8) }
            .joined(separator: "\n")
            .lowercased()
        let documentsCurrentCut = signpostText.contains("current cut") ||
            signpostText.contains("locked") ||
            signpostText.contains("new score") ||
            signpostText.contains("final cut")

        let candidateNames = ["Score", "Old Score", "Working Picture Sources", "Intermediate Renders"]
        for cname in candidateNames {
            let dir = project.appendingPathComponent(cname, isDirectory: true)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else { continue }

            let containsProtectedCreative = directoryContainsCreativeMasters(dir)
            if containsProtectedCreative {
                results.append(makeCandidate(
                    project: project,
                    projectName: projectName,
                    url: dir,
                    category: .oldMediaRenders,
                    baseDisposition: .protected,
                    explanation: "Protected because this folder contains project files or raw audio/master assets.",
                    whatRemains: "Kept untouched so original recordings and edit projects are never lost.",
                    whatCouldGoWrong: "Creative project files and raw voice recordings cannot be rebuilt.",
                    symlinkScan: symlinkScan,
                    symlinkCoverageIncomplete: symlinkScan.coverageIncomplete
                ))
            } else if hasNewScore || documentsCurrentCut {
                results.append(makeCandidate(
                    project: project,
                    projectName: projectName,
                    url: dir,
                    category: .oldMediaRenders,
                    baseDisposition: .needsReview,
                    explanation: "Earlier score or intermediate render folder sitting beside a documented newer cut; review before moving.",
                    whatRemains: "Your final master videos, New Score, project files, and raw recordings remain untouched.",
                    whatCouldGoWrong: "Creative drafts are irreplaceable if you later want an earlier take — always review first.",
                    symlinkScan: symlinkScan,
                    symlinkCoverageIncomplete: symlinkScan.coverageIncomplete
                ))
            } else {
                results.append(makeCandidate(
                    project: project,
                    projectName: projectName,
                    url: dir,
                    category: .oldMediaRenders,
                    baseDisposition: .insufficientEvidence,
                    explanation: "Held back because no newer final cut or New Score is documented in this project.",
                    whatRemains: "Kept untouched until a newer finished version is clearly established.",
                    whatCouldGoWrong: "Never assume a creative folder is disposable without confirming its replacement.",
                    symlinkScan: symlinkScan,
                    symlinkCoverageIncomplete: symlinkScan.coverageIncomplete
                ))
            }
        }

        // Also inspect work/review-* scratch render folders
        let workDir = project.appendingPathComponent("work", isDirectory: true)
        if let workItems = try? fm.contentsOfDirectory(at: workDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            let reviewDirs = workItems.filter { $0.lastPathComponent.lowercased().hasPrefix("review-") }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            if reviewDirs.count > 1 {
                for older in reviewDirs.dropLast() {
                    let newestName = reviewDirs.last?.lastPathComponent ?? "latest review"
                    let hasMasters = directoryContainsCreativeMasters(older)
                    results.append(makeCandidate(
                        project: project,
                        projectName: projectName,
                        url: older,
                        category: .oldMediaRenders,
                        baseDisposition: hasMasters ? .protected : .needsReview,
                        explanation: hasMasters
                            ? "Protected because this older review folder contains project or raw audio files."
                            : "Older intermediate review folder superseded by \(newestName); review before moving.",
                        whatRemains: "Latest review folder (\(newestName)) and all masters remain intact.",
                        whatCouldGoWrong: "Review copies can be restored from Trash if you need an earlier note.",
                        symlinkScan: symlinkScan,
                        symlinkCoverageIncomplete: symlinkScan.coverageIncomplete
                    ))
                }
            }
        }

        return results
    }

    private nonisolated static func directoryContainsCreativeMasters(_ dir: URL) -> Bool {
        guard let enumerator = FileManager.default.enumerator(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return true } // Fail closed if unreadable
        var checked = 0
        while let obj = enumerator.nextObject() as? URL {
            checked += 1
            if checked > 2000 { break }
            let ext = obj.pathExtension.lowercased()
            let nameLower = obj.lastPathComponent.lowercased()
            if mediaProtectedExtensions.contains(ext) || nameLower.contains("master") || nameLower.contains("final") {
                return true
            }
        }
        return false
    }

    // MARK: - Category E: Git LFS (Read-Only Dry Run Only)

    private nonisolated static func scanGitLFSCache(
        project: URL,
        projectName: String,
        config: ShoeboxScanConfig
    ) -> ShoeboxCandidate? {
        let fm = FileManager.default
        let lfsDir = project.appendingPathComponent(".git/lfs", isDirectory: true)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: lfsDir.path, isDirectory: &isDir), isDir.boolValue else { return nil }

        let fp = captureFingerprint(for: lfsDir)
        let cmdString = "git -C \"\(project.path)\" lfs prune --dry-run --verify-remote"

        guard config.allowSystemGitLFSProbe else {
            return ShoeboxCandidate(
                id: lfsDir.path + "::" + ShoeboxCategory.gitLFSCache.rawValue,
                projectName: projectName,
                displayName: "\(projectName) — Git LFS Cache",
                path: lfsDir,
                category: .gitLFSCache,
                disposition: .insufficientEvidence,
                bytes: fp.deduplicatedBytes,
                fileCount: fp.entryCount,
                explanation: "Git LFS is not installed on this Mac, so the .git/lfs cache cannot be safely verified and stays protected.",
                whatRemains: "All Git LFS objects and working files stay completely untouched.",
                whatCouldGoWrong: "Never delete files inside .git/lfs manually — that can corrupt your repository.",
                undoGuidance: "No files are moved for Git LFS; inspection is strictly read-only.",
                dependentSymlinks: [],
                fingerprint: fp,
                signpostGuidance: nil,
                lfsPreviewCommand: cmdString
            )
        }

        // 1. Check if git-lfs is installed
        let verProc = runSubprocess(config.gitBinaryPath, arguments: ["lfs", "version"], currentDirectory: project, timeout: 8)
        guard verProc.exitCode == 0 else {
            return ShoeboxCandidate(
                id: lfsDir.path + "::" + ShoeboxCategory.gitLFSCache.rawValue,
                projectName: projectName,
                displayName: "\(projectName) — Git LFS Cache",
                path: lfsDir,
                category: .gitLFSCache,
                disposition: .insufficientEvidence,
                bytes: fp.deduplicatedBytes,
                fileCount: fp.entryCount,
                explanation: "Git LFS is not installed in this environment, so cached objects cannot be verified against the remote.",
                whatRemains: "All files inside .git/lfs remain protected and untouched.",
                whatCouldGoWrong: "Manually deleting .git/lfs without remote verification can permanently lose unpushed large files.",
                undoGuidance: "Install git-lfs and run a dry-run verification before ever pruning.",
                dependentSymlinks: [],
                fingerprint: fp,
                signpostGuidance: nil,
                lfsPreviewCommand: cmdString
            )
        }

        // 2. Check if a remote exists
        let remoteProc = runSubprocess(config.gitBinaryPath, arguments: ["remote"], currentDirectory: project, timeout: 8)
        let remotes = remoteProc.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard remoteProc.exitCode == 0 && !remotes.isEmpty else {
            return ShoeboxCandidate(
                id: lfsDir.path + "::" + ShoeboxCategory.gitLFSCache.rawValue,
                projectName: projectName,
                displayName: "\(projectName) — Git LFS Cache",
                path: lfsDir,
                category: .gitLFSCache,
                disposition: .insufficientEvidence,
                bytes: fp.deduplicatedBytes,
                fileCount: fp.entryCount,
                explanation: "This repository has no remote configured, so Git LFS cannot verify remote copies and keeps the cache protected.",
                whatRemains: "Your entire local .git/lfs history stays untouched.",
                whatCouldGoWrong: "Pruning without a verified remote backup would discard local-only versions.",
                undoGuidance: "Add and push to a remote backup before considering Git LFS pruning.",
                dependentSymlinks: [],
                fingerprint: fp,
                signpostGuidance: nil,
                lfsPreviewCommand: cmdString
            )
        }

        // 3. Dry-run verification ONLY — never actual prune
        let dryProc = runSubprocess(config.gitBinaryPath, arguments: ["lfs", "prune", "--dry-run", "--verify-remote"], currentDirectory: project, timeout: 20)
        if dryProc.exitCode == 0 {
            let summaryLine = dryProc.stdout.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty } ?? "Dry-run completed with no prunable objects."
            return ShoeboxCandidate(
                id: lfsDir.path + "::" + ShoeboxCategory.gitLFSCache.rawValue,
                projectName: projectName,
                displayName: "\(projectName) — Git LFS Cache",
                path: lfsDir,
                category: .gitLFSCache,
                disposition: .needsReview,
                bytes: fp.deduplicatedBytes,
                fileCount: fp.entryCount,
                explanation: "Read-only Git LFS check succeeded: \(summaryLine)",
                whatRemains: "Nothing is deleted automatically; current working files and .git/lfs stay intact.",
                whatCouldGoWrong: "Only run git lfs prune explicitly after confirming all branches are pushed.",
                undoGuidance: "Read-only inspection only — no files were changed.",
                dependentSymlinks: [],
                fingerprint: fp,
                signpostGuidance: nil,
                lfsPreviewCommand: cmdString
            )
        } else {
            return ShoeboxCandidate(
                id: lfsDir.path + "::" + ShoeboxCategory.gitLFSCache.rawValue,
                projectName: projectName,
                displayName: "\(projectName) — Git LFS Cache",
                path: lfsDir,
                category: .gitLFSCache,
                disposition: .insufficientEvidence,
                bytes: fp.deduplicatedBytes,
                fileCount: fp.entryCount,
                explanation: "Remote verification for Git LFS failed or is offline, so the .git/lfs cache stays protected.",
                whatRemains: "All local Git LFS objects stay completely untouched.",
                whatCouldGoWrong: "Pruning while offline or unverified risks losing unpushed objects.",
                undoGuidance: "No files were modified; retry when connected to the Git remote.",
                dependentSymlinks: [],
                fingerprint: fp,
                signpostGuidance: nil,
                lfsPreviewCommand: cmdString
            )
        }
    }

    // MARK: - Category F: Closed Book Proof History

    struct IndependentBackupCheck: Equatable, Sendable {
        let verified: Bool
        let matchedBackupURL: URL?
        let reason: String
    }

    /// Positively verifies that a genuinely independent second backup exists:
    /// - Exists on disk and is non-empty
    /// - Not a symlink pointing to the candidate
    /// - Distinct realpath AND distinct (st_dev, st_ino) from the candidate
    nonisolated static func verifyIndependentBackup(
        for candidate: URL,
        projectName: String,
        backupRoots: [URL]
    ) -> IndependentBackupCheck {
        guard !backupRoots.isEmpty else {
            return IndependentBackupCheck(
                verified: false,
                matchedBackupURL: nil,
                reason: "No independent backup folder is configured to verify a second copy."
            )
        }

        var candSt = stat()
        guard lstat(candidate.path, &candSt) == 0 else {
            return IndependentBackupCheck(verified: false, matchedBackupURL: nil, reason: "Candidate folder could not be inspected.")
        }
        let candReal = ShoeboxSymlinkGuard.canonicalizedExistingPath(candidate)?.path ?? candidate.standardizedFileURL.path
        let candDevIno = DevIno(dev: UInt64(candSt.st_dev), ino: UInt64(candSt.st_ino))

        var sawSameUnderlying = false
        for bRoot in backupRoots {
            var candidatesToProbe: [URL] = [
                bRoot.appendingPathComponent(projectName).appendingPathComponent(candidate.lastPathComponent),
                bRoot.appendingPathComponent(candidate.lastPathComponent)
            ]
            if bRoot.lastPathComponent.caseInsensitiveCompare(candidate.lastPathComponent) == .orderedSame {
                candidatesToProbe.append(bRoot)
            }
            for probe in candidatesToProbe {
                var pSt = stat()
                guard lstat(probe.path, &pSt) == 0 else { continue }
                // Reject symbolic links as independent backups!
                if (pSt.st_mode & S_IFMT) == S_IFLNK {
                    sawSameUnderlying = true
                    continue
                }
                let pReal = ShoeboxSymlinkGuard.canonicalizedExistingPath(probe)?.path ?? probe.standardizedFileURL.path
                let pDevIno = DevIno(dev: UInt64(pSt.st_dev), ino: UInt64(pSt.st_ino))

                if pReal == candReal || pDevIno == candDevIno {
                    sawSameUnderlying = true
                    continue
                }
                // Check that backup is non-empty and not inside the candidate itself
                let candPrefix = candReal.hasSuffix("/") ? candReal : candReal + "/"
                if pReal.hasPrefix(candPrefix) {
                    sawSameUnderlying = true
                    continue
                }
                if let entries = try? FileManager.default.contentsOfDirectory(atPath: probe.path), !entries.isEmpty {
                    // Also check first regular file inside isn't hardlinked to same inode as candidate's file
                    if !sharesOnlyHardlinks(candidateDir: candidate, backupDir: probe) {
                        return IndependentBackupCheck(
                            verified: true,
                            matchedBackupURL: probe,
                            reason: "Verified separate independent backup at \(probe.lastPathComponent)."
                        )
                    } else {
                        sawSameUnderlying = true
                    }
                }
            }
        }

        if sawSameUnderlying {
            return IndependentBackupCheck(
                verified: false,
                matchedBackupURL: nil,
                reason: "The backup path points to the same underlying folder or linked file — not a separate backup."
            )
        }
        return IndependentBackupCheck(
            verified: false,
            matchedBackupURL: nil,
            reason: "No verified second copy was found in the configured backup locations."
        )
    }

    private nonisolated static func sharesOnlyHardlinks(candidateDir: URL, backupDir: URL) -> Bool {
        let fm = FileManager.default
        guard let cItems = try? fm.contentsOfDirectory(at: candidateDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]),
              let bItems = try? fm.contentsOfDirectory(at: backupDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return false
        }
        var cInodes: Set<DevIno> = []
        for item in cItems {
            var st = stat()
            if lstat(item.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG {
                cInodes.insert(DevIno(dev: UInt64(st.st_dev), ino: UInt64(st.st_ino)))
            }
        }
        guard !cInodes.isEmpty else { return false }
        var bRegCount = 0
        var sharedCount = 0
        for item in bItems {
            var st = stat()
            if lstat(item.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG {
                bRegCount += 1
                if cInodes.contains(DevIno(dev: UInt64(st.st_dev), ino: UInt64(st.st_ino))) {
                    sharedCount += 1
                }
            }
        }
        return bRegCount > 0 && sharedCount == bRegCount
    }

    private nonisolated static func scanClosedProofHistory(
        project: URL,
        projectName: String,
        config: ShoeboxScanConfig,
        symlinkScan: ShoeboxSymlinkScanResult
    ) -> [ShoeboxCandidate] {
        let fm = FileManager.default
        let workbench = project.appendingPathComponent("Production Workbench", isDirectory: true)
        var wbIsDir: ObjCBool = false
        guard fm.fileExists(atPath: workbench.path, isDirectory: &wbIsDir), wbIsDir.boolValue else { return [] }

        var results: [ShoeboxCandidate] = []
        for archiveName in ["Publications", "Proof History", "Closed Proofs"] {
            let archiveDir = project.appendingPathComponent(archiveName, isDirectory: true)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: archiveDir.path, isDirectory: &isDir), isDir.boolValue else { continue }

            let backupCheck = verifyIndependentBackup(
                for: archiveDir,
                projectName: projectName,
                backupRoots: config.independentBackupRoots
            )

            if backupCheck.verified {
                results.append(makeCandidate(
                    project: project,
                    projectName: projectName,
                    url: archiveDir,
                    category: .closedProofHistory,
                    baseDisposition: .needsReview,
                    explanation: "Closed proof history with a verified independent backup; review before moving.",
                    whatRemains: "Production Workbench and your verified independent backup remain untouched.",
                    whatCouldGoWrong: "Obsolete archive symlinks (if any) move to Trash together so zero broken links remain.",
                    symlinkScan: symlinkScan,
                    symlinkCoverageIncomplete: symlinkScan.coverageIncomplete
                ))
            } else {
                results.append(makeCandidate(
                    project: project,
                    projectName: projectName,
                    url: archiveDir,
                    category: .closedProofHistory,
                    baseDisposition: .insufficientEvidence,
                    explanation: "Protected because \(backupCheck.reason)",
                    whatRemains: "Both \(archiveName)/ and Production Workbench/ stay completely untouched.",
                    whatCouldGoWrong: "Never remove closed proof history without confirming an independent second copy.",
                    symlinkScan: symlinkScan,
                    symlinkCoverageIncomplete: symlinkScan.coverageIncomplete
                ))
            }
        }
        return results
    }

    // MARK: - Category G: Dated Snapshot Dumps

    private nonisolated static func scanDatedSnapshots(
        project: URL,
        projectName: String,
        config: ShoeboxScanConfig,
        symlinkScan: ShoeboxSymlinkScanResult
    ) -> [ShoeboxCandidate] {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(at: project, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return []
        }

        let keepN = max(1, config.keepSnapshots)
        let dateRegex = try? NSRegularExpression(pattern: #"^([A-Za-z][A-Za-z0-9 _-]+?)\s*[-–]\s*(\d{4}-\d{2}-\d{2})$"#)

        var groups: [String: [(date: String, url: URL)]] = [:]
        var ambiguous: [URL] = []

        for child in children {
            var st = stat()
            guard lstat(child.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { continue }
            let name = child.lastPathComponent
            let lower = name.lowercased()
            let looksLikeSnapshot = lower.hasPrefix("updates") || lower.hasPrefix("backups") || lower.hasPrefix("backup") || lower.hasPrefix("snapshot")
            guard looksLikeSnapshot else { continue }

            if let regex = dateRegex,
               let match = regex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
               let prefixRange = Range(match.range(at: 1), in: name),
               let dateRange = Range(match.range(at: 2), in: name) {
                let prefix = String(name[prefixRange]).trimmingCharacters(in: .whitespaces).lowercased()
                let dateStr = String(name[dateRange])
                groups[prefix, default: []].append((date: dateStr, url: child))
            } else {
                ambiguous.append(child)
            }
        }

        var results: [ShoeboxCandidate] = []
        for amb in ambiguous {
            results.append(makeCandidate(
                project: project,
                projectName: projectName,
                url: amb,
                category: .datedSnapshots,
                baseDisposition: .protected,
                explanation: "Protected because this snapshot folder does not use a clear YYYY-MM-DD date label.",
                whatRemains: "Kept untouched to avoid guessing snapshot age.",
                whatCouldGoWrong: "Ambiguously named backups might hold unique material.",
                symlinkScan: symlinkScan,
                symlinkCoverageIncomplete: symlinkScan.coverageIncomplete
            ))
        }

        for (_, list) in groups.sorted(by: { $0.key < $1.key }) {
            let sorted = list.sorted { $0.date > $1.date }
            let kept = Array(sorted.prefix(keepN))
            let keptNames = kept.map { $0.url.lastPathComponent }.joined(separator: ", ")

            for item in kept {
                results.append(makeCandidate(
                    project: project,
                    projectName: projectName,
                    url: item.url,
                    category: .datedSnapshots,
                    baseDisposition: .protected,
                    explanation: "Protected as one of your latest \(keepN) dated snapshot(s).",
                    whatRemains: "Kept in \(projectName) as your current backup set.",
                    whatCouldGoWrong: "Removing recent snapshots weakens rollback coverage.",
                    symlinkScan: symlinkScan,
                    symlinkCoverageIncomplete: symlinkScan.coverageIncomplete
                ))
            }

            for older in sorted.dropFirst(keepN) {
                results.append(makeCandidate(
                    project: project,
                    projectName: projectName,
                    url: older.url,
                    category: .datedSnapshots,
                    baseDisposition: .needsReview,
                    explanation: "Older dated snapshot superseded by \(keptNames); review before moving.",
                    whatRemains: "Newer snapshot(s) \(keptNames) remain untouched.",
                    whatCouldGoWrong: "Verify no unique file exists only inside this older snapshot before moving it.",
                    symlinkScan: symlinkScan,
                    symlinkCoverageIncomplete: symlinkScan.coverageIncomplete
                ))
            }
        }
        return results
    }

    // MARK: - Signpost Hygiene (Advisory Only)

    private nonisolated static func scanSignpostHygiene(project: URL, projectName: String) -> [ShoeboxCandidate] {
        let fm = FileManager.default
        var results: [ShoeboxCandidate] = []
        let signpostNames = ["HANDOFF.md", "Read Me.md"]

        for name in signpostNames {
            let fileURL = project.appendingPathComponent(name)
            var st = stat()
            guard lstat(fileURL.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { continue }
            guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            let lineCount = content.components(separatedBy: .newlines).count
            let bytes = Int64(st.st_size)

            // Detect references to missing subfolders written as `FolderName/` in backticks
            var missingRefs: [String] = []
            if let regex = try? NSRegularExpression(pattern: #"`([A-Za-z0-9][A-Za-z0-9 ._-]{1,60})/`"#) {
                let matches = regex.matches(in: content, range: NSRange(content.startIndex..., in: content))
                for m in matches {
                    if let r = Range(m.range(at: 1), in: content) {
                        let ref = String(content[r])
                        if ref.contains("http") || ref.hasPrefix(".") { continue }
                        let probe = project.appendingPathComponent(ref)
                        if !fm.fileExists(atPath: probe.path) && !missingRefs.contains(ref) {
                            missingRefs.append(ref)
                        }
                    }
                }
            }

            let isSprawling = bytes > 20_480 || lineCount > 300
            if isSprawling || !missingRefs.isEmpty {
                var notes: [String] = []
                if isSprawling {
                    notes.append("\(name) has grown to \(lineCount) lines (\(ShoeboxFormatting.bytesString(bytes))) — archive older log sections and keep a short current summary.")
                }
                if !missingRefs.isEmpty {
                    let listed = missingRefs.prefix(4).joined(separator: ", ")
                    notes.append("Lists folder(s) no longer present on disk: \(listed).")
                }
                let fp = captureFingerprint(for: fileURL)
                results.append(ShoeboxCandidate(
                    id: fileURL.path + "::" + ShoeboxCategory.signpostHygiene.rawValue,
                    projectName: projectName,
                    displayName: "\(projectName) / \(name)",
                    path: fileURL,
                    category: .signpostHygiene,
                    disposition: .needsReview,
                    bytes: bytes,
                    fileCount: 1,
                    explanation: "Advisory only: \(notes.first ?? "\(name) could be trimmed for clarity.")",
                    whatRemains: "Shoebox Checker never edits or deletes \(name) automatically.",
                    whatCouldGoWrong: "Trimming carelessly could lose pending tasks — archive old entries instead of deleting them.",
                    undoGuidance: "No files are moved; open \(name) in your editor to archive superseded sections.",
                    dependentSymlinks: [],
                    fingerprint: fp,
                    signpostGuidance: notes.joined(separator: " "),
                    lfsPreviewCommand: nil
                ))
            }
        }
        return results
    }

    // MARK: - Candidate Builder with Universal Safety Overrides

    private nonisolated static func makeCandidate(
        project: URL,
        projectName: String,
        url: URL,
        category: ShoeboxCategory,
        baseDisposition: ShoeboxDisposition,
        explanation: String,
        whatRemains: String,
        whatCouldGoWrong: String,
        symlinkScan: ShoeboxSymlinkScanResult,
        symlinkCoverageIncomplete: Bool
    ) -> ShoeboxCandidate {
        let fp = captureFingerprint(for: url)
        let impacts = ShoeboxSymlinkGuard.impacts(for: url, in: symlinkScan, category: category)

        var finalDisposition = baseDisposition
        var finalExplanation = explanation

        // Universal Guard 1: Git-tracked folders are NEVER flagged as removable.
        if baseDisposition.canSelectForMove && isGitTracked(repo: project, target: url) {
            finalDisposition = .protected
            finalExplanation = "Protected because files inside this item are tracked by Git."
        }

        // Universal Guard 2: iCloud placeholders / evicted files -> insufficient evidence.
        if finalDisposition.canSelectForMove && containsICloudPlaceholder(at: url) {
            finalDisposition = .insufficientEvidence
            finalExplanation = "Held back because this folder contains unloaded iCloud placeholder files."
        }

        // Universal Guard 3: Incomplete symlink coverage blocks unsafe moves.
        if finalDisposition.canSelectForMove && symlinkCoverageIncomplete {
            finalDisposition = .insufficientEvidence
            finalExplanation = "Held back because some linked folders could not be scanned for symbolic links."
        }

        // Universal Guard 4: Live or circular symlinks block moving.
        if finalDisposition.canSelectForMove, let blocker = impacts.first(where: { $0.isLiveActiveLink || $0.isBrokenOrCycle }) {
            finalDisposition = .protected
            finalExplanation = blocker.note
        }

        return ShoeboxCandidate(
            id: url.standardizedFileURL.path + "::" + category.rawValue,
            projectName: projectName,
            displayName: "\(projectName) / \(url.lastPathComponent)",
            path: url,
            category: category,
            disposition: finalDisposition,
            bytes: fp.deduplicatedBytes,
            fileCount: fp.entryCount,
            explanation: finalExplanation,
            whatRemains: whatRemains,
            whatCouldGoWrong: whatCouldGoWrong,
            undoGuidance: "Moves only to same-volume Trash with a Markdown recovery journal so you can put it back in one step.",
            dependentSymlinks: impacts,
            fingerprint: fp,
            signpostGuidance: nil,
            lfsPreviewCommand: nil
        )
    }

    // MARK: - Deduplicated Sizing, Fingerprints, iCloud & Git Helpers

    nonisolated static func captureFingerprint(for url: URL) -> ShoeboxItemFingerprint {
        var st = stat()
        guard lstat(url.path, &st) == 0 else {
            return ShoeboxItemFingerprint(
                exists: false, isDirectory: false, isSymlink: false,
                deviceID: 0, inode: 0, modificationTime: 0, entryCount: 0, deduplicatedBytes: 0
            )
        }
        let fileType = st.st_mode & S_IFMT
        let isDir = fileType == S_IFDIR
        let isLink = fileType == S_IFLNK
        let mtime = Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1_000_000_000.0

        var seenInodes: Set<DevIno> = []
        let stats = measureDeduplicated(url: url, seenInodes: &seenInodes)

        return ShoeboxItemFingerprint(
            exists: true,
            isDirectory: isDir,
            isSymlink: isLink,
            deviceID: UInt64(st.st_dev),
            inode: UInt64(st.st_ino),
            modificationTime: mtime,
            entryCount: stats.files,
            deduplicatedBytes: stats.bytes
        )
    }

    private nonisolated static func measureDeduplicated(url: URL, seenInodes: inout Set<DevIno>) -> (bytes: Int64, files: Int) {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return (0, 0) }
        let fileType = st.st_mode & S_IFMT

        if fileType == S_IFLNK {
            return (Int64(st.st_size), 1)
        }
        if fileType == S_IFREG {
            let key = DevIno(dev: UInt64(st.st_dev), ino: UInt64(st.st_ino))
            if seenInodes.contains(key) {
                return (0, 0) // Hard link already counted!
            }
            seenInodes.insert(key)
            return (Int64(st.st_size), 1)
        }
        guard fileType == S_IFDIR else { return (0, 0) }

        var totalBytes: Int64 = 0
        var totalFiles = 0
        var visitedDirs: Set<DevIno> = [DevIno(dev: UInt64(st.st_dev), ino: UInt64(st.st_ino))]

        func walk(_ dir: URL) {
            guard let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: []) else {
                return
            }
            for item in items {
                var childSt = stat()
                guard lstat(item.path, &childSt) == 0 else { continue }
                let childType = childSt.st_mode & S_IFMT
                if childType == S_IFLNK {
                    totalFiles += 1
                } else if childType == S_IFREG {
                    let key = DevIno(dev: UInt64(childSt.st_dev), ino: UInt64(childSt.st_ino))
                    if !seenInodes.contains(key) {
                        seenInodes.insert(key)
                        totalBytes += Int64(childSt.st_size)
                        totalFiles += 1
                    }
                } else if childType == S_IFDIR {
                    let dKey = DevIno(dev: UInt64(childSt.st_dev), ino: UInt64(childSt.st_ino))
                    if !visitedDirs.contains(dKey) {
                        visitedDirs.insert(dKey)
                        walk(item)
                    }
                }
            }
        }
        walk(url)
        return (totalBytes, totalFiles)
    }

    /// Removes nested candidates whose ancestor is already included and deduplicates shared hard links.
    nonisolated static func deduplicatedSelectionTotals(_ selected: [ShoeboxCandidate]) -> (kept: [ShoeboxCandidate], skippedNested: Int, bytes: Int64, files: Int) {
        let sorted = selected.sorted { $0.path.standardizedFileURL.path.count < $1.path.standardizedFileURL.path.count }
        var kept: [ShoeboxCandidate] = []
        var keptPrefixes: [String] = []
        var skippedNested = 0

        for candidate in sorted {
            let std = candidate.path.standardizedFileURL.path
            let isNested = keptPrefixes.contains { prefix in
                std == prefix || std.hasPrefix(prefix + "/")
            }
            if isNested {
                skippedNested += 1
            } else {
                kept.append(candidate)
                keptPrefixes.append(std)
            }
        }

        var seenInodes: Set<DevIno> = []
        var totalBytes: Int64 = 0
        var totalFiles = 0
        for item in kept {
            let m = measureDeduplicated(url: item.path, seenInodes: &seenInodes)
            totalBytes += m.bytes
            totalFiles += m.files
        }
        return (kept, skippedNested, totalBytes, totalFiles)
    }

    nonisolated static func containsICloudPlaceholder(at url: URL) -> Bool {
        let name = url.lastPathComponent
        if name.hasPrefix(".") && name.hasSuffix(".icloud") { return true }
        if let values = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]),
           let status = values.ubiquitousItemDownloadingStatus,
           status == .notDownloaded {
            return true
        }
        var st = stat()
        guard lstat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return false }
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.ubiquitousItemDownloadingStatusKey], options: []) else {
            return false
        }
        var count = 0
        while let child = enumerator.nextObject() as? URL {
            count += 1
            if count > 2000 { break }
            let cname = child.lastPathComponent
            if cname.hasPrefix(".") && cname.hasSuffix(".icloud") {
                return true
            }
            if let vals = try? child.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]),
               let status = vals.ubiquitousItemDownloadingStatus,
               status == .notDownloaded {
                return true
            }
        }
        return false
    }

    private nonisolated static func isGitTracked(repo: URL, target: URL) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: repo.appendingPathComponent(".git").path) else { return false }
        let repoPath = repo.standardizedFileURL.path
        let targetPath = target.standardizedFileURL.path
        guard targetPath.hasPrefix(repoPath + "/") else { return false }
        let rel = String(targetPath.dropFirst(repoPath.count + 1))
        let proc = runSubprocess("/usr/bin/git", arguments: ["-C", repoPath, "ls-files", "--", rel], currentDirectory: repo, timeout: 6)
        return proc.exitCode == 0 && !proc.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private struct SubprocessResult {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    private nonisolated static func runSubprocess(_ executable: String, arguments: [String], currentDirectory: URL, timeout: TimeInterval) -> SubprocessResult {
        guard FileManager.default.isExecutableFile(atPath: executable) else {
            return SubprocessResult(exitCode: 127, stdout: "", stderr: "Executable not found")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = currentDirectory
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        let currentPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        if !currentPath.contains("/opt/homebrew/bin") {
            env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + currentPath
        }
        process.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        do {
            try process.run()
        } catch {
            return SubprocessResult(exitCode: 127, stdout: "", stderr: error.localizedDescription)
        }

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            return SubprocessResult(exitCode: 124, stdout: "", stderr: "Timed out")
        }
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        return SubprocessResult(
            exitCode: process.terminationStatus,
            stdout: String(data: outData, encoding: .utf8) ?? "",
            stderr: String(data: errData, encoding: .utf8) ?? ""
        )
    }

    // MARK: - Preview & Safe Same-Volume Trash Execution

    nonisolated static func buildPreview(
        from candidates: [ShoeboxCandidate],
        selectedIDs: Set<String>,
        config: ShoeboxScanConfig
    ) -> ShoeboxMovePreview {
        let chosen = candidates.filter { selectedIDs.contains($0.id) && $0.canMoveToTrash }
        let dedup = deduplicatedSelectionTotals(chosen)
        let obsoleteLinks = dedup.kept.flatMap(\.eligibleObsoleteSymlinks)

        let stamp = formatStamp(Date())
        let journalURL = config.journalDirectory.appendingPathComponent("Shoebox-Recovery-\(stamp).md")

        return ShoeboxMovePreview(
            createdAt: Date(),
            selectedCandidates: dedup.kept,
            bundledObsoleteSymlinks: obsoleteLinks,
            deduplicatedBytes: dedup.bytes,
            deduplicatedFileCount: dedup.files,
            skippedNestedCount: dedup.skippedNested,
            journalPreviewPath: journalURL
        )
    }

    /// Executes ONLY the explicitly confirmed candidates in `preview`, revalidating
    /// every item right before moving, refusing cross-volume moves and journal errors,
    /// handling name collisions, and writing a complete Markdown recovery journal.
    nonisolated static func executeMove(
        preview: ShoeboxMovePreview,
        confirmedIDs: Set<String>,
        config: ShoeboxScanConfig,
        isCancelled: @escaping @Sendable () -> Bool = { false }
    ) -> ShoeboxMoveResult {
        let fm = FileManager.default
        let now = Date()
        let stamp = formatStamp(now)

        // Never broaden scope beyond what was previewed AND confirmed.
        let targets = preview.selectedCandidates.filter { confirmedIDs.contains($0.id) }
        guard !targets.isEmpty else {
            return ShoeboxMoveResult(
                executedAt: now,
                outcomes: [],
                journalPath: nil,
                trashBucketPath: nil,
                newDanglingSymlinksDetected: 0,
                summaryMessage: "Nothing was confirmed to move."
            )
        }

        // 1. Fail-closed journal check BEFORE moving a single file.
        let journalURL = config.journalDirectory.appendingPathComponent("Shoebox-Recovery-\(stamp).md")
        do {
            try fm.createDirectory(at: config.journalDirectory, withIntermediateDirectories: true)
            let initialHeader = "# Shoebox Checker Recovery Journal (\(stamp))\n\nStatus: In progress...\n"
            try initialHeader.write(to: journalURL, atomically: true, encoding: .utf8)
        } catch {
            let blockedOutcomes = targets.map { cand in
                ShoeboxMoveItemOutcome(
                    candidateID: cand.id,
                    originalPath: cand.path,
                    recoveryPath: nil,
                    bytes: cand.bytes,
                    status: .failedJournal,
                    reason: "Refused to move files because the recovery journal could not be created: \(error.localizedDescription)",
                    movedObsoleteSymlinks: []
                )
            }
            return ShoeboxMoveResult(
                executedAt: now,
                outcomes: blockedOutcomes,
                journalPath: nil,
                trashBucketPath: nil,
                newDanglingSymlinksDetected: 0,
                summaryMessage: "Move stopped before touching any files: could not write the recovery journal."
            )
        }

        // Capture symlink baseline before moving so we can verify 0 newly dangling links after.
        let preSymlinkScan = config.symlinkScanRoots.isEmpty
            ? ShoeboxSymlinkScanResult(links: [], coverageIncomplete: false, inaccessiblePaths: [])
            : ShoeboxSymlinkGuard.scanSymlinks(in: config.symlinkScanRoots)

        var outcomes: [ShoeboxMoveItemOutcome] = []
        var firstBucket: URL? = nil

        for cand in targets {
            if isCancelled() {
                outcomes.append(ShoeboxMoveItemOutcome(
                    candidateID: cand.id,
                    originalPath: cand.path,
                    recoveryPath: nil,
                    bytes: cand.bytes,
                    status: .interrupted,
                    reason: "Operation was cancelled before this item was moved.",
                    movedObsoleteSymlinks: []
                ))
                continue
            }

            guard cand.canMoveToTrash else {
                outcomes.append(ShoeboxMoveItemOutcome(
                    candidateID: cand.id,
                    originalPath: cand.path,
                    recoveryPath: nil,
                    bytes: cand.bytes,
                    status: .blockedNotMovable,
                    reason: "Item is not eligible for Trash move.",
                    movedObsoleteSymlinks: []
                ))
                continue
            }

            // Revalidate immediately before moving.
            let currentFP = captureFingerprint(for: cand.path)
            if !currentFP.exists ||
               currentFP.isDirectory != cand.fingerprint.isDirectory ||
               currentFP.isSymlink != cand.fingerprint.isSymlink ||
               currentFP.deviceID != cand.fingerprint.deviceID ||
               currentFP.inode != cand.fingerprint.inode ||
               abs(currentFP.modificationTime - cand.fingerprint.modificationTime) > 0.001 ||
               currentFP.entryCount != cand.fingerprint.entryCount ||
               currentFP.deduplicatedBytes != cand.fingerprint.deduplicatedBytes {
                outcomes.append(ShoeboxMoveItemOutcome(
                    candidateID: cand.id,
                    originalPath: cand.path,
                    recoveryPath: nil,
                    bytes: cand.bytes,
                    status: .skippedChanged,
                    reason: "Skipped because this item changed on disk after preview. Re-scan to review the updated contents.",
                    movedObsoleteSymlinks: []
                ))
                continue
            }

            // Re-check live symlinks immediately before moving.
            if !config.symlinkScanRoots.isEmpty {
                let liveImpacts = ShoeboxSymlinkGuard.impacts(for: cand.path, in: preSymlinkScan, category: cand.category)
                if preSymlinkScan.coverageIncomplete || liveImpacts.contains(where: { $0.isLiveActiveLink || $0.isBrokenOrCycle }) {
                    outcomes.append(ShoeboxMoveItemOutcome(
                        candidateID: cand.id,
                        originalPath: cand.path,
                        recoveryPath: nil,
                        bytes: cand.bytes,
                        status: .blockedLiveSymlink,
                        reason: "Blocked because a live or unreadable symbolic link depends on this item.",
                        movedObsoleteSymlinks: []
                    ))
                    continue
                }
            }

            // Resolve same-volume Trash root — strictly refuse cross-volume moves!
            guard let trashRoot = resolveSameVolumeTrashRoot(for: cand.path, override: config.testTrashRootOverride) else {
                outcomes.append(ShoeboxMoveItemOutcome(
                    candidateID: cand.id,
                    originalPath: cand.path,
                    recoveryPath: nil,
                    bytes: cand.bytes,
                    status: .blockedCrossVolume,
                    reason: "Blocked because no same-volume Trash folder is available. Cross-volume copy-and-delete is never used.",
                    movedObsoleteSymlinks: []
                ))
                continue
            }

            let bucket = trashRoot.appendingPathComponent("Housekeeper-Shoebox-\(stamp)", isDirectory: true)
            do {
                try fm.createDirectory(at: bucket, withIntermediateDirectories: true)
            } catch {
                outcomes.append(ShoeboxMoveItemOutcome(
                    candidateID: cand.id,
                    originalPath: cand.path,
                    recoveryPath: nil,
                    bytes: cand.bytes,
                    status: .failedPermission,
                    reason: "Could not prepare Trash recovery folder: \(error.localizedDescription)",
                    movedObsoleteSymlinks: []
                ))
                continue
            }

            // Double-check source and bucket share the EXACT same device ID (st_dev) before rename/move.
            if !areOnSameVolume(cand.path, bucket) {
                outcomes.append(ShoeboxMoveItemOutcome(
                    candidateID: cand.id,
                    originalPath: cand.path,
                    recoveryPath: nil,
                    bytes: cand.bytes,
                    status: .blockedCrossVolume,
                    reason: "Blocked because destination Trash is on a different volume from the source.",
                    movedObsoleteSymlinks: []
                ))
                continue
            }

            let destination = uniqueDestinationURL(in: bucket, preferredName: cand.path.lastPathComponent)

            // Use POSIX rename() first so cross-volume fallback is physically impossible at the OS level.
            if rename(cand.path.path, destination.path) == 0 {
                if firstBucket == nil { firstBucket = bucket }
                var movedLinks: [(original: URL, recovery: URL)] = []

                // Bundle eligible obsolete archive symlinks into recoverable Trash on their own same-volume Trash.
                for linkImpact in cand.eligibleObsoleteSymlinks {
                    if let linkTrashRoot = resolveSameVolumeTrashRoot(for: linkImpact.linkPath, override: config.testTrashRootOverride) {
                        let linkBucket = linkTrashRoot.appendingPathComponent("Housekeeper-Shoebox-Links-\(stamp)", isDirectory: true)
                        try? fm.createDirectory(at: linkBucket, withIntermediateDirectories: true)
                        if areOnSameVolume(linkImpact.linkPath, linkBucket) {
                            let linkDest = uniqueDestinationURL(in: linkBucket, preferredName: linkImpact.linkPath.lastPathComponent)
                            if rename(linkImpact.linkPath.path, linkDest.path) == 0 {
                                movedLinks.append((original: linkImpact.linkPath, recovery: linkDest))
                            }
                        }
                    }
                }

                outcomes.append(ShoeboxMoveItemOutcome(
                    candidateID: cand.id,
                    originalPath: cand.path,
                    recoveryPath: destination,
                    bytes: cand.bytes,
                    status: .moved,
                    reason: cand.explanation,
                    movedObsoleteSymlinks: movedLinks
                ))
            } else {
                let errCode = errno
                let status: ShoeboxMoveOutcomeStatus
                if errCode == EXDEV {
                    status = .blockedCrossVolume
                } else if errCode == EACCES || errCode == EPERM {
                    status = .failedPermission
                } else {
                    status = .failedOther
                }
                let msg = String(cString: strerror(errCode))
                outcomes.append(ShoeboxMoveItemOutcome(
                    candidateID: cand.id,
                    originalPath: cand.path,
                    recoveryPath: nil,
                    bytes: cand.bytes,
                    status: status,
                    reason: "Could not move item to Trash: \(msg) (original left untouched).",
                    movedObsoleteSymlinks: []
                ))
            }
        }

        let newDangling = config.symlinkScanRoots.isEmpty
            ? 0
            : ShoeboxSymlinkGuard.countNewDanglingLinks(before: preSymlinkScan, roots: config.symlinkScanRoots)

        // Write final Markdown recovery journal.
        let markdown = renderRecoveryJournal(
            executedAt: now,
            outcomes: outcomes,
            newDanglingLinks: newDangling
        )
        try? markdown.write(to: journalURL, atomically: true, encoding: .utf8)

        let movedCount = outcomes.filter { $0.status == .moved }.count
        let movedBytes = outcomes.filter { $0.status == .moved }.reduce(0) { $0 + $1.bytes }
        let skippedCount = outcomes.count - movedCount
        let summary: String
        if movedCount > 0 && skippedCount == 0 {
            summary = "Moved \(movedCount) item(s) (\(ShoeboxFormatting.bytesString(movedBytes))) to recoverable Trash. Recovery journal saved."
        } else if movedCount > 0 {
            summary = "Moved \(movedCount) item(s) (\(ShoeboxFormatting.bytesString(movedBytes))) to Trash; \(skippedCount) item(s) skipped or blocked safely."
        } else {
            summary = "No items were moved (\(skippedCount) skipped or blocked safely)."
        }

        return ShoeboxMoveResult(
            executedAt: now,
            outcomes: outcomes,
            journalPath: journalURL,
            trashBucketPath: firstBucket,
            newDanglingSymlinksDetected: newDangling,
            summaryMessage: summary
        )
    }

    /// Restores a previously moved item from its Trash recovery path back to its original path
    /// (same-volume rename, refusing to overwrite an existing file at originalPath).
    nonisolated static func recoverItem(from recoveryPath: URL, to originalPath: URL) -> Result<Void, Error> {
        let fm = FileManager.default
        guard fm.fileExists(atPath: recoveryPath.path) else {
            return .failure(NSError(domain: "ShoeboxChecker", code: 1, userInfo: [NSLocalizedDescriptionKey: "Recovery copy no longer exists in Trash."]))
        }
        if fm.fileExists(atPath: originalPath.path) {
            return .failure(NSError(domain: "ShoeboxChecker", code: 2, userInfo: [NSLocalizedDescriptionKey: "A file already exists at the original location; refusing to overwrite."]))
        }
        let parent = originalPath.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        } catch {
            return .failure(error)
        }
        guard areOnSameVolume(recoveryPath, parent) else {
            return .failure(NSError(domain: "ShoeboxChecker", code: 3, userInfo: [NSLocalizedDescriptionKey: "Recovery source and destination are on different volumes."]))
        }
        if rename(recoveryPath.path, originalPath.path) == 0 {
            return .success(())
        }
        let msg = String(cString: strerror(errno))
        return .failure(NSError(domain: "ShoeboxChecker", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: msg]))
    }

    nonisolated static func resolveSameVolumeTrashRoot(for source: URL, override: URL?) -> URL? {
        if let override {
            return areOnSameVolume(source, override) ? override : nil
        }

        let fm = FileManager.default
        let homeTrash = fm.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true)
        if areOnSameVolume(source, homeTrash) {
            return homeTrash
        }

        // External volume: /Volumes/<VolName>/.Trashes/<uid>
        if let volURL = (try? source.resourceValues(forKeys: [.volumeURLKey]))?.volume {
            let uid = getuid()
            let volTrash = volURL.appendingPathComponent(".Trashes/\(uid)", isDirectory: true)
            if fm.fileExists(atPath: volTrash.path) && areOnSameVolume(source, volTrash) {
                return volTrash
            }
            // Try creating .Trashes/<uid> on that same volume if .Trashes exists
            let trashesParent = volURL.appendingPathComponent(".Trashes", isDirectory: true)
            if fm.fileExists(atPath: trashesParent.path) {
                try? fm.createDirectory(at: volTrash, withIntermediateDirectories: true)
                if fm.fileExists(atPath: volTrash.path) && areOnSameVolume(source, volTrash) {
                    return volTrash
                }
            }
        }
        return nil
    }

    nonisolated static func areOnSameVolume(_ a: URL, _ b: URL) -> Bool {
        var stA = stat()
        var stB = stat()
        let pathA = FileManager.default.fileExists(atPath: a.path) ? a.path : a.deletingLastPathComponent().path
        let pathB = FileManager.default.fileExists(atPath: b.path) ? b.path : b.deletingLastPathComponent().path
        guard lstat(pathA, &stA) == 0, lstat(pathB, &stB) == 0 else { return false }
        return stA.st_dev == stB.st_dev
    }

    nonisolated static func uniqueDestinationURL(in directory: URL, preferredName: String) -> URL {
        let fm = FileManager.default
        let base = directory.appendingPathComponent(preferredName)
        if !fm.fileExists(atPath: base.path) { return base }

        var st = stat()
        let existingIsDir = (lstat(base.path, &st) == 0) && ((st.st_mode & S_IFMT) == S_IFDIR)
        let ns = preferredName as NSString
        let rawExt = ns.pathExtension
        // Treat directories and numeric version tails (e.g. v1.0.0) as extensionless stems.
        let useExt = !existingIsDir && !rawExt.isEmpty && !rawExt.allSatisfy(\.isNumber)
        let ext = useExt ? rawExt : ""
        let stem = useExt ? ns.deletingPathExtension : preferredName

        for counter in 2...999 {
            let candidateName = ext.isEmpty ? "\(stem)-\(counter)" : "\(stem)-\(counter).\(ext)"
            let candidate = directory.appendingPathComponent(candidateName)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
        }
        let fallbackName = "\(stem)-\(UUID().uuidString.prefix(8))" + (ext.isEmpty ? "" : ".\(ext)")
        return directory.appendingPathComponent(fallbackName)
    }

    private nonisolated static func formatStamp(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        return fmt.string(from: date)
    }

    private nonisolated static func renderRecoveryJournal(
        executedAt: Date,
        outcomes: [ShoeboxMoveItemOutcome],
        newDanglingLinks: Int
    ) -> String {
        let iso = ISO8601DateFormatter().string(from: executedAt)
        let moved = outcomes.filter { $0.status == .moved }
        let totalBytes = moved.reduce(0) { $0 + $1.bytes }

        var lines: [String] = [
            "# Shoebox Checker Recovery Journal",
            "",
            "- **Timestamp:** `\(iso)`",
            "- **Items moved to recoverable Trash:** `\(moved.count)` (**\(ShoeboxFormatting.bytesString(totalBytes))**)",
            "- **Items skipped or blocked:** `\(outcomes.count - moved.count)`",
            "- **New dangling symlinks introduced:** `\(newDanglingLinks)`",
            "",
            "## How to Restore Any Moved Item",
            "",
            "1. Open Finder and press **Shift + Command + G** (Go to Folder).",
            "2. Paste the **Recovery Path** from the table below and press **Return**.",
            "3. Drag the item back to its **Original Path** (nothing was permanently deleted).",
            "",
            "## Item Outcomes",
            "",
            "| Status | Original Path | Recovery Path | Size | Reason |",
            "|---|---|---|---:|---|"
        ]

        for o in outcomes {
            let rec = o.recoveryPath?.path ?? "—"
            let cleanReason = o.reason.replacingOccurrences(of: "|", with: "/")
            lines.append("| `\(o.status.rawValue)` | `\(o.originalPath.path)` | `\(rec)` | \(ShoeboxFormatting.bytesString(o.bytes)) | \(cleanReason) |")
            for link in o.movedObsoleteSymlinks {
                lines.append("| `moved_obsolete_link` | `\(link.original.path)` | `\(link.recovery.path)` | — | Obsolete archive link moved alongside its target |")
            }
        }
        lines.append("")
        return lines.joined(separator: "\n")
    }
}
