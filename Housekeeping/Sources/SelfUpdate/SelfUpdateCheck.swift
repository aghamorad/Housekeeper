import Foundation

// Housekeeper — 1-click Release & Commit Self-Update Checker
//
// Checks GitHub Releases (`releases/latest`) first so any user can download,
// SHA-256 verify, replace, and relaunch Housekeeper completely inside the app
// without ever opening GitHub or installing Xcode. When no newer release is
// published, falls back cleanly to up-to-date (or commit comparison if a local
// developer source tree is attached).

final class SelfUpdateChecker {
    static let owner = "aghamorad"
    static let repo = "Housekeeper"
    static let branch = "main"
    static let slug = "\(owner)/\(repo)"
    static let repositoryURL = URL(string: "https://github.com/\(owner)/\(repo)")!
    static let latestReleaseAPI = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/releases/latest")!

    private let session: URLSession

    init(session injected: URLSession? = nil) {
        if let injected { session = injected; return }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 24
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration)
    }

    func check(provenance: BuildProvenance, hasSourceTree: Bool = false) async -> SelfUpdateState {
        let localVersion = Self.normalizeVersion(provenance.version)
        guard Self.stableParts(localVersion) != nil else { return .unknown(reason: "Could not read the installed version.", latest: nil) }

        // 1. Primary path (everyone): check published GitHub Release binaries.
        if let releaseAnswer = await fetchLatestRelease() {
            switch releaseAnswer {
            case .found(let release):
                if !localVersion.isEmpty && Self.isNewerVersion(release.version, than: localVersion) {
                    let report = SelfUpdateReport(
                        localCommit: provenance.commit,
                        remoteCommit: "v\(release.version)",
                        behindBy: 1,
                        commits: [],
                        release: release
                    )
                    return .available(report)
                }
                // Release is current or older than this build. If developer has a local
                // source tree and commit provenance, still check main commits for dev builds.
                if hasSourceTree, let localCommit = provenance.commit {
                    return await compare(local: localCommit)
                }
                return .upToDate(
                    SelfUpdateReport(
                        localCommit: provenance.commit,
                        remoteCommit: "v\(release.version)",
                        behindBy: 0,
                        commits: [],
                        release: nil
                    )
                )
            case .tagWithoutAsset(let version):
                if hasSourceTree, let localCommit = provenance.commit {
                    return await compare(local: localCommit)
                }
                return Self.resolveTagWithoutAssetState(
                    tagVersion: version,
                    localVersion: localVersion,
                    commit: provenance.commit
                )
            case .noReleaseYet:
                break
            case .failure(let reason):
                if hasSourceTree, let localCommit = provenance.commit {
                    return await compare(local: localCommit)
                }
                return .unknown(reason: reason, latest: nil)
            }
        }

        // 2. Fallback: commit comparison when no binary release exists yet.
        guard hasSourceTree, let local = provenance.commit else {
            return .upToDate(
                SelfUpdateReport(
                    localCommit: provenance.commit,
                    remoteCommit: localVersion.isEmpty ? "" : "v\(localVersion)",
                    behindBy: 0,
                    commits: [],
                    release: nil
                )
            )
        }
        return await compare(local: local)
    }

    // MARK: - Release Feed

    private enum ReleaseAnswer {
        case found(SelfUpdateRelease)
        case tagWithoutAsset(String)
        case noReleaseYet
        case failure(String)
    }

    private func fetchLatestRelease() async -> ReleaseAnswer? {
        switch await get(Self.latestReleaseAPI) {
        case .failure(let reason):
            if reason.contains("404") { return .noReleaseYet }
            // Shared VPN exit IPs routinely hit GitHub's 60 req/hr unauthenticated
            // REST API limit (HTTP 403/429). Fall back to github.com's direct
            // releases/latest redirect + SHA256SUMS.txt, which has no API quota.
            if let redirectAnswer = await fetchLatestReleaseViaRedirect() {
                return redirectAnswer
            }
            return .failure(reason)
        case .success(let data):
            guard let payload = try? JSONDecoder().decode(ReleasePayload.self, from: data) else {
                return .failure("Could not read the release information from GitHub.")
            }
            let version = Self.normalizeVersion(payload.tag_name)
            guard Self.stableParts(version) != nil else { return .failure("GitHub did not return a stable release version.") }

            let assets = (payload.assets ?? []).compactMap { a -> (name: String, url: URL)? in
                guard let url = URL(string: a.browser_download_url) else { return nil }
                return (a.name, url)
            }
            #if arch(arm64)
            let isArm64 = true
            #else
            let isArm64 = false
            #endif
            guard let selected = Self.selectMacOSAsset(from: assets, isArm64: isArm64), selected.checksumsURL != nil else {
                return .tagWithoutAsset(version)
            }
            let htmlURL = payload.html_url.flatMap(URL.init(string:)) ?? Self.repositoryURL
            let release = SelfUpdateRelease(
                version: version,
                title: (payload.name?.isEmpty == false ? payload.name! : "Housekeeper v\(version)"),
                notes: payload.body ?? "",
                htmlURL: htmlURL,
                assetName: selected.assetName,
                downloadURL: selected.downloadURL,
                checksumsURL: selected.checksumsURL
            )
            return .found(release)
        }
    }

    /// Zero-API-quota fallback for shared/VPN IPs when `api.github.com` returns 403/429.
    /// Follows `https://github.com/<owner>/<repo>/releases/latest` to its `/releases/tag/vX.Y.Z`
    /// URL, then verifies that `SHA256SUMS.txt` is live and lists the universal macOS archive.
    private func fetchLatestReleaseViaRedirect() async -> ReleaseAnswer? {
        guard let latestPage = URL(string: "https://github.com/\(Self.slug)/releases/latest") else {
            return nil
        }
        var headReq = URLRequest(url: latestPage)
        headReq.httpMethod = "HEAD"
        headReq.setValue("Housekeeper-SelfUpdate", forHTTPHeaderField: "User-Agent")
        guard let (_, response) = try? await session.data(for: headReq),
              let http = response as? HTTPURLResponse,
              (200...399).contains(http.statusCode),
              let finalURL = http.url,
              let version = Self.parseRedirectTagVersion(from: finalURL) else {
            return nil
        }

        let tag = finalURL.lastPathComponent
        let assetName = "Housekeeper-macOS-universal.zip"
        guard let checksumsURL = URL(string: "https://github.com/\(Self.slug)/releases/download/\(tag)/SHA256SUMS.txt"),
              let downloadURL = URL(string: "https://github.com/\(Self.slug)/releases/download/\(tag)/\(assetName)") else {
            return .tagWithoutAsset(version)
        }

        guard case .success(let sumsData) = await get(checksumsURL),
              let sumsText = String(data: sumsData, encoding: .utf8),
              Self.parseExpectedSHA256(sumsText, assetName: assetName) != nil else {
            return .tagWithoutAsset(version)
        }

        let release = SelfUpdateRelease(
            version: version,
            title: "Housekeeper v\(version)",
            notes: "",
            htmlURL: finalURL,
            assetName: assetName,
            downloadURL: downloadURL,
            checksumsURL: checksumsURL
        )
        return .found(release)
    }

    static func parseRedirectTagVersion(from redirectURL: URL) -> String? {
        let comps = redirectURL.pathComponents
        guard redirectURL.scheme == "https", redirectURL.host?.lowercased() == "github.com",
              comps.count == 6, comps[1].lowercased() == "aghamorad",
              comps[2].lowercased() == "housekeeper", comps[3] == "releases", comps[4] == "tag",
              stableParts(comps[5]) != nil else { return nil }
        return normalizeVersion(comps[5])
    }

    // MARK: - Pure Testable Helpers

    static func resolveTagWithoutAssetState(
        tagVersion: String,
        localVersion: String,
        commit: String?
    ) -> SelfUpdateState {
        let normalizedTag = normalizeVersion(tagVersion)
        let normalizedLocal = normalizeVersion(localVersion)
        if !normalizedLocal.isEmpty && isNewerVersion(normalizedTag, than: normalizedLocal) {
            return .unknown(
                reason: "Housekeeper v\(normalizedTag) is tagged on GitHub, but its macOS download archive has not finished uploading yet.",
                latest: nil
            )
        }
        return .upToDate(
            SelfUpdateReport(
                localCommit: commit,
                remoteCommit: "v\(normalizedTag)",
                behindBy: 0,
                commits: [],
                release: nil
            )
        )
    }

    static func normalizeVersion(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        return trimmed
    }

    // Only numeric production tags; a malformed/prerelease tag is not evidence of currency.
    static func stableParts(_ version: String) -> [Int]? {
        let text = version.trimmingCharacters(in: .whitespacesAndNewlines)
        let clean = text.first == "v" || text.first == "V" ? String(text.dropFirst()) : text
        let fields = clean.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(fields.count),
              fields.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy({ (48...57).contains($0) }) && Int($0) != nil }) else { return nil }
        return fields.compactMap { Int($0) } + Array(repeating: 0, count: 3 - fields.count)
    }

    static func isNewerVersion(_ candidate: String, than current: String) -> Bool {
        guard let a = stableParts(candidate), let b = stableParts(current) else { return false }
        return b.lexicographicallyPrecedes(a)
    }

    struct SelectedAsset: Equatable {
        let assetName: String
        let downloadURL: URL
        let checksumsURL: URL?
    }

    static func selectMacOSAsset(from assets: [(name: String, url: URL)], isArm64: Bool) -> SelectedAsset? {
        var universal: (String, URL)?
        var arm: (String, URL)?
        var intel: (String, URL)?
        var genericZip: (String, URL)?
        var checksumsURL: URL?

        for asset in assets {
            let lower = asset.name.lowercased()
            if lower == "sha256sums.txt" || lower == "checksums.txt" {
                checksumsURL = asset.url
            } else if ["housekeeper-macos-universal.zip", "housekeeper-macos-arm64.zip", "housekeeper-macos-x86_64.zip", "housekeeper-macos.zip"].contains(lower) {
                if lower.contains("universal") {
                    universal = (asset.name, asset.url)
                } else if lower.contains("arm64") || lower.contains("silicon") {
                    arm = (asset.name, asset.url)
                } else if lower.contains("x86_64") || lower.contains("intel") {
                    intel = (asset.name, asset.url)
                } else if lower.contains("macos") || lower.contains("housekeeper") {
                    genericZip = (asset.name, asset.url)
                }
            }
        }

        let chosen = isArm64
            ? (universal ?? arm ?? genericZip)
            : (universal ?? intel ?? genericZip)
        guard let chosen else { return nil }
        return SelectedAsset(assetName: chosen.0, downloadURL: chosen.1, checksumsURL: checksumsURL)
    }

    static func parseExpectedSHA256(_ checksumsText: String, assetName: String) -> String? {
        var found: String?
        for line in checksumsText.split(whereSeparator: { $0.isNewline }) {
            let parts = line.split(whereSeparator: { $0.isWhitespace })
            guard let last = parts.last else { continue }
            let name = last.first == "*" ? String(last.dropFirst()) : String(last)
            guard name == assetName else { continue }
            let hash = String(parts[0]).lowercased()
            guard parts.count == 2, hash.utf8.count == 64,
                  hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
                  found == nil || found == hash else { return nil }
            found = hash
        }
        return found
    }

    // MARK: - Commit Comparison (Developer Source Tree Fallback)

    private func compare(local: String) async -> SelfUpdateState {
        guard let url = URL(string: "https://api.github.com/repos/\(Self.slug)/compare/\(local)...\(Self.branch)") else {
            return .unknown(reason: "Housekeeper could not form the address to check for updates.", latest: nil)
        }

        switch await get(url) {
        case .failure(let reason):
            return .unknown(reason: reason, latest: nil)

        case .success(let data):
            guard let payload = try? JSONDecoder().decode(ComparePayload.self, from: data) else {
                return .unknown(reason: "GitHub answered, but not in a format Housekeeper could read.", latest: nil)
            }

            let commits = (payload.commits ?? []).map(\.asCommit).reversed()

            if payload.status == "identical" || payload.status == "behind" {
                return .upToDate(
                    SelfUpdateReport(
                        localCommit: local,
                        remoteCommit: payload.commits?.last?.sha ?? local,
                        behindBy: 0,
                        commits: []
                    )
                )
            }

            guard payload.status == "ahead" else {
                return .unknown(
                    reason: "This copy was built from a branch that diverged from main.",
                    latest: payload.commits?.last?.asCommit
                )
            }

            let behind = payload.ahead_by ?? commits.count
            let report = SelfUpdateReport(
                localCommit: local,
                remoteCommit: payload.commits?.last?.sha ?? "",
                behindBy: behind,
                commits: Array(commits)
            )
            return .available(report)
        }
    }

    private func newestCommit() async throws -> SelfUpdateCommit? {
        guard let url = URL(string: "https://api.github.com/repos/\(Self.slug)/commits/\(Self.branch)?per_page=1") else {
            return nil
        }
        switch await get(url) {
        case .success(let data):
            return try? JSONDecoder().decode([CommitPayload].self, from: data).first?.asCommit
        case .failure:
            return nil
        }
    }

    // MARK: - Transport

    private enum Answer {
        case success(Data)
        case failure(String)
    }

    private func get(_ url: URL) async -> Answer {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Housekeeper", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")

        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            switch status {
            case 200...299:
                return .success(data)
            case 404:
                return .failure("HTTP 404 from GitHub.")
            case 403, 429:
                return .failure("GitHub is rate-limiting requests right now. Try again in a few minutes.")
            default:
                return .failure("GitHub answered with status \(status).")
            }
        } catch {
            return .failure("Housekeeper could not reach GitHub right now. Try again when you are back online.")
        }
    }

    // MARK: - Wire formats

    private struct ReleasePayload: Decodable {
        let tag_name: String
        let name: String?
        let body: String?
        let html_url: String?
        let assets: [ReleaseAssetPayload]?
    }

    private struct ReleaseAssetPayload: Decodable {
        let name: String
        let browser_download_url: String
    }

    private struct ComparePayload: Decodable {
        let status: String
        let ahead_by: Int?
        let behind_by: Int?
        let commits: [CommitPayload]?
    }

    private struct CommitPayload: Decodable {
        struct Inner: Decodable {
            struct Author: Decodable {
                let name: String?
                let date: String?
            }
            let message: String
            let author: Author?
        }

        let sha: String
        let commit: Inner

        var asCommit: SelfUpdateCommit {
            SelfUpdateCommit(
                sha: sha,
                message: commit.message,
                author: commit.author?.name ?? "unknown",
                date: commit.author?.date.flatMap(BuildProvenance.parseDate)
            )
        }
    }
}
