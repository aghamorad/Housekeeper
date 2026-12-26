import AppKit
import Darwin
import Foundation
import Security

// MARK: - Cryptographic Vendor Code-Trust Verification (Fail-Closed)

struct VendorSigningPolicy: Equatable, Sendable {
    let expectedTeamIDs: [String]
    let expectedBundleIDs: [String]
    let expectedCLINames: [String]
    let allowedRelativeSubdirs: [String]

    static let defaultAllowedSubdirs = [
        "Contents/MacOS",
        "Contents/Helpers",
        "Contents/Resources/bin",
    ]

    /// Verified locally from /Applications/Windscribe.app (v2.25.8) via read-only codesign -dv:
    /// Developer ID Application: Windscribe Limited (GYZJYS7XUG), Identifier=com.windscribe.client, CLI=windscribe-cli.
    static let windscribe = VendorSigningPolicy(
        expectedTeamIDs: ["GYZJYS7XUG"],
        expectedBundleIDs: [
            "com.windscribe.client",
            "com.windscribe.gui.macos",
            "com.aaa.windscribe.gui",
        ],
        expectedCLINames: ["windscribe-cli"],
        allowedRelativeSubdirs: defaultAllowedSubdirs
    )

    /// Verified locally from /Applications/ExpressVPN.app (v14.3.1) via read-only codesign -dv:
    /// Developer ID Application: Expressco Services, LLC (TC292Y5427), Identifier=com.express.vpn, CLI=expressvpnctl.
    static let expressvpn = VendorSigningPolicy(
        expectedTeamIDs: ["TC292Y5427"],
        expectedBundleIDs: [
            "com.express.vpn",
            "com.expressvpn.ExpressVPN",
        ],
        expectedCLINames: ["expressvpnctl", "expressvpn"],
        allowedRelativeSubdirs: defaultAllowedSubdirs
    )
}

enum CodeTrustOutcome: Equatable, Sendable {
    case trusted(signingIdentifier: String?, teamID: String?)
    case rejected(String)
}

/// Injectable solely for isolated synthetic unit/acceptance tests; production always uses
/// `AppleSecurityCodeTrustVerifier` with zero env/defaults bypass.
protocol CodeTrustVerifying: Sendable {
    func verify(cliPath: String, bundlePath: String, policy: VendorSigningPolicy) -> CodeTrustOutcome
}

struct AppleSecurityCodeTrustVerifier: CodeTrustVerifying {
    func verify(cliPath: String, bundlePath: String, policy: VendorSigningPolicy) -> CodeTrustOutcome {
        let teamIDs = policy.expectedTeamIDs
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !teamIDs.isEmpty else {
            return .rejected("No verified vendor Team ID policy configured (fail-closed)")
        }

        let teamClauses = teamIDs.map { "certificate leaf[subject.OU] = \"\($0)\"" }.joined(separator: " or ")
        let reqString = "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */ and (\(teamClauses))"

        var requirement: SecRequirement?
        let reqStatus = SecRequirementCreateWithString(reqString as CFString, [], &requirement)
        guard reqStatus == errSecSuccess, let secRequirement = requirement else {
            return .rejected("Failed to compile Security framework requirement (OSStatus \(reqStatus))")
        }

        let strictFlags = SecCSFlags(rawValue: kSecCSStrictValidate)

        // 1. Verify enclosing .app bundle signature + signed CFBundleIdentifier (sealed, not raw Info.plist)
        var bundleCode: SecStaticCode?
        let bCreate = SecStaticCodeCreateWithPath(URL(fileURLWithPath: bundlePath) as CFURL, [], &bundleCode)
        guard bCreate == errSecSuccess, let bStatic = bundleCode else {
            return .rejected("Could not inspect bundle code signature for \(bundlePath) (OSStatus \(bCreate))")
        }
        var bErr: Unmanaged<CFError>?
        let bValid = SecStaticCodeCheckValidityWithErrors(bStatic, strictFlags, secRequirement, &bErr)
        guard bValid == errSecSuccess else {
            let msg = bErr?.takeRetainedValue().localizedDescription ?? "OSStatus \(bValid)"
            return .rejected("Enclosing app bundle failed Developer ID signature validation: \(msg)")
        }
        guard let bInfo = signingInfo(for: bStatic) else {
            return .rejected("Could not read bundle signing information for \(bundlePath)")
        }
        let allowedBundleIDs = Set(policy.expectedBundleIDs.map { $0.lowercased() })
        guard let signedBundleID = bInfo.identifier, allowedBundleIDs.contains(signedBundleID.lowercased()) else {
            return .rejected("Signed bundle identifier '\(bInfo.identifier ?? "none")' does not match expected vendor bundle IDs")
        }
        let allowedTeams = Set(teamIDs)
        guard let bundleTeam = bInfo.teamID, allowedTeams.contains(bundleTeam) else {
            return .rejected("Signed bundle Team ID '\(bInfo.teamID ?? "none")' does not match expected vendor Team ID")
        }

        // 2. Verify CLI executable itself is validly Developer ID signed by the exact same vendor Team ID
        var cliCode: SecStaticCode?
        let cCreate = SecStaticCodeCreateWithPath(URL(fileURLWithPath: cliPath) as CFURL, [], &cliCode)
        guard cCreate == errSecSuccess, let cStatic = cliCode else {
            return .rejected("Could not inspect CLI code signature for \(cliPath) (OSStatus \(cCreate))")
        }
        var cErr: Unmanaged<CFError>?
        let cValid = SecStaticCodeCheckValidityWithErrors(cStatic, strictFlags, secRequirement, &cErr)
        guard cValid == errSecSuccess else {
            let msg = cErr?.takeRetainedValue().localizedDescription ?? "OSStatus \(cValid)"
            return .rejected("CLI executable failed Developer ID signature validation: \(msg)")
        }
        guard let cInfo = signingInfo(for: cStatic),
              let cliTeam = cInfo.teamID,
              allowedTeams.contains(cliTeam) else {
            return .rejected("CLI executable Team ID does not match expected vendor Team ID")
        }

        return .trusted(signingIdentifier: cInfo.identifier ?? signedBundleID, teamID: cliTeam)
    }

    private func signingInfo(for staticCode: SecStaticCode) -> (identifier: String?, teamID: String?)? {
        var infoCF: CFDictionary?
        let status = SecCodeCopySigningInformation(
            staticCode,
            SecCSFlags(rawValue: kSecCSSigningInformation),
            &infoCF
        )
        guard status == errSecSuccess, let dict = infoCF as? [String: Any] else { return nil }
        let ident = dict[kSecCodeInfoIdentifier as String] as? String
        let team = dict[kSecCodeInfoTeamIdentifier as String] as? String
        return (ident, team)
    }
}

// MARK: - Update-Resilient Client Discovery

enum VPNClientLocator {

    static func findApp(bundleIDs: [String], appNames: [String]) -> URL? {
        let fm = FileManager.default

        for bundleID in bundleIDs {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
               fm.fileExists(atPath: url.path) {
                return url
            }
        }

        let homeApps = (NSHomeDirectory() as NSString).appendingPathComponent("Applications")
        let roots = ["/Applications", homeApps]
        for root in roots {
            for name in appNames {
                let candidate = (root as NSString).appendingPathComponent("\(name).app")
                if fm.fileExists(atPath: candidate) {
                    return URL(fileURLWithPath: candidate)
                }
            }
        }

        let loweredNames = appNames.map { $0.lowercased() }
        for root in roots {
            guard let items = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for item in items where item.lowercased().hasSuffix(".app") {
                let stem = item.lowercased()
                if loweredNames.contains(where: { stem.contains($0) }) {
                    return URL(fileURLWithPath: (root as NSString).appendingPathComponent(item))
                }
            }
        }

        return nil
    }

    static func appVersion(at appURL: URL?) -> String? {
        guard let appURL else { return nil }
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let dict = NSDictionary(contentsOf: plistURL) else { return nil }
        if let short = dict["CFBundleShortVersionString"] as? String, !short.isEmpty {
            return short
        }
        if let build = dict["CFBundleVersion"] as? String, !build.isEmpty {
            return build
        }
        return nil
    }

    static func findCLI(
        in appURL: URL?,
        exactNames: [String],
        fuzzySubstrings: [String] = []
    ) -> String? {
        let fm = FileManager.default

        if let appURL {
            let subdirs = [
                "Contents/MacOS",
                "Contents/Helpers",
                "Contents/Resources",
                "Contents/SharedSupport",
                "Contents/Library/Helpers",
            ]
            for subdir in subdirs {
                let dirURL = appURL.appendingPathComponent(subdir, isDirectory: true)
                for name in exactNames {
                    let candidate = dirURL.appendingPathComponent(name).path
                    if fm.isExecutableFile(atPath: candidate) {
                        return candidate
                    }
                }
            }
            if !fuzzySubstrings.isEmpty {
                for subdir in subdirs {
                    let dirURL = appURL.appendingPathComponent(subdir, isDirectory: true)
                    guard let items = try? fm.contentsOfDirectory(atPath: dirURL.path) else { continue }
                    for item in items {
                        let low = item.lowercased()
                        guard fuzzySubstrings.allSatisfy({ low.contains($0) }) else { continue }
                        let full = dirURL.appendingPathComponent(item).path
                        var isDir: ObjCBool = false
                        if fm.fileExists(atPath: full, isDirectory: &isDir),
                           !isDir.boolValue,
                           fm.isExecutableFile(atPath: full) {
                            return full
                        }
                    }
                }
            }
        }

        for name in exactNames {
            if let found = RouteProcess.which(name) { return found }
            for binDir in ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"] {
                let candidate = "\(binDir)/\(name)"
                if fm.isExecutableFile(atPath: candidate) { return candidate }
            }
        }

        return nil
    }

    static func findResourceFile(
        in appURL: URL?,
        preferredRelativePaths: [String],
        matchingFileName: String
    ) -> URL? {
        guard let appURL else { return nil }
        let fm = FileManager.default

        for rel in preferredRelativePaths {
            let candidate = appURL.appendingPathComponent(rel)
            if fm.fileExists(atPath: candidate.path) {
                return candidate
            }
        }

        let resourcesURL = appURL.appendingPathComponent("Contents/Resources", isDirectory: true)
        guard let enumerator = fm.enumerator(
            at: resourcesURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        let targetLower = matchingFileName.lowercased()
        for case let fileURL as URL in enumerator {
            if fileURL.lastPathComponent.lowercased() == targetLower {
                return fileURL
            }
        }
        return nil
    }

    /// Read-only detection of any connected macOS NetworkExtension / system VPN service.
    static func activeSystemVPNServiceName() async -> String? {
        guard let output = try? await RouteProcess.run("/usr/sbin/scutil", ["--nc", "list"], timeout: 4) else {
            return nil
        }
        for raw in output.stdout.split(separator: "\n") {
            let line = String(raw)
            guard line.lowercased().contains("(connected)") else { continue }
            if let firstQuote = line.firstIndex(of: "\""),
               let lastQuote = line.lastIndex(of: "\""),
               firstQuote < lastQuote {
                return String(line[line.index(after: firstQuote)..<lastQuote])
            }
            return "Active macOS VPN"
        }
        return nil
    }

    // MARK: - Trust-Bounded Persisted CLI Resolution (Fail-Closed)

    struct CLIResolutionResult: Equatable, Sendable {
        let state: CLIResolutionState
        let cliPath: String?
        let bundlePath: String?
        let bundleID: String?
        let appVersion: String?
        let detail: String?
    }

    static var defaultTrustedAppRoots: [String] {
        [
            "/Applications",
            (NSHomeDirectory() as NSString).appendingPathComponent("Applications"),
        ]
    }

    static func cliDefaultsKey(for provider: ProviderKind) -> String {
        "housekeeper.routes.validatedCLI.\(provider.rawValue)"
    }

    static func loadPersistedCLI(for provider: ProviderKind, defaults: UserDefaults = .standard) -> ValidatedCLIRecord? {
        guard let data = defaults.data(forKey: cliDefaultsKey(for: provider)) else { return nil }
        return try? JSONDecoder().decode(ValidatedCLIRecord.self, from: data)
    }

    static func savePersistedCLI(_ record: ValidatedCLIRecord, defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(record) {
            defaults.set(data, forKey: cliDefaultsKey(for: record.provider))
        }
    }

    static func clearPersistedCLI(for provider: ProviderKind, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: cliDefaultsKey(for: provider))
    }

    /// Validates that `cliPath` resolves to a regular, non-world-writable, allowlisted executable
    /// inside a non-world-writable trusted `.app` bundle, whose sealed code signature and CLI
    /// executable signature both pass Developer ID trust verification (`Security.framework`).
    /// Never executes the binary; fails closed on spoofed plists, unsigned/ad-hoc binaries,
    /// unexpected executables inside an app, world-writable paths, or symlink escapes.
    static func validateOfficialCLIPath(
        _ cliPath: String,
        policy: VendorSigningPolicy,
        trustedAppRoots: [String] = defaultTrustedAppRoots,
        trustVerifier: any CodeTrustVerifying = AppleSecurityCodeTrustVerifier()
    ) -> CLIResolutionResult {
        let fm = FileManager.default
        let resolvedCLI = URL(fileURLWithPath: cliPath).resolvingSymlinksInPath().standardizedFileURL.path
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: resolvedCLI, isDirectory: &isDir), !isDir.boolValue else {
            return CLIResolutionResult(state: .missing, cliPath: nil, bundlePath: nil, bundleID: nil, appVersion: nil, detail: "CLI executable no longer exists at \(cliPath)")
        }
        guard fm.isExecutableFile(atPath: resolvedCLI) else {
            return CLIResolutionResult(state: .untrustedPathRejected, cliPath: nil, bundlePath: nil, bundleID: nil, appVersion: nil, detail: "File at \(resolvedCLI) is not executable")
        }
        if isWorldWritable(resolvedCLI) {
            return CLIResolutionResult(state: .untrustedPathRejected, cliPath: nil, bundlePath: nil, bundleID: nil, appVersion: nil, detail: "Refused world-writable executable at \(resolvedCLI)")
        }
        let parentDir = (resolvedCLI as NSString).deletingLastPathComponent
        if isWorldWritable(parentDir) {
            return CLIResolutionResult(state: .untrustedPathRejected, cliPath: nil, bundlePath: nil, bundleID: nil, appVersion: nil, detail: "Refused executable inside world-writable directory \(parentDir)")
        }

        var cursor = URL(fileURLWithPath: resolvedCLI)
        var foundBundle: URL?
        while cursor.path != "/" && !cursor.path.isEmpty {
            if cursor.pathExtension.lowercased() == "app" {
                foundBundle = cursor
                break
            }
            cursor.deleteLastPathComponent()
        }
        guard let bundleURL = foundBundle else {
            return CLIResolutionResult(state: .untrustedPathRejected, cliPath: nil, bundlePath: nil, bundleID: nil, appVersion: nil, detail: "Refused CLI outside an official .app bundle: \(resolvedCLI)")
        }

        let resolvedBundle = bundleURL.resolvingSymlinksInPath().standardizedFileURL.path
        if isWorldWritable(resolvedBundle) {
            return CLIResolutionResult(state: .untrustedPathRejected, cliPath: nil, bundlePath: resolvedBundle, bundleID: nil, appVersion: nil, detail: "Refused world-writable .app bundle: \(resolvedBundle)")
        }

        let normalizedRoots = trustedAppRoots.map {
            URL(fileURLWithPath: $0).resolvingSymlinksInPath().standardizedFileURL.path
        }
        let inTrustedRoot = normalizedRoots.contains { root in
            resolvedBundle == root || resolvedBundle.hasPrefix(root.hasSuffix("/") ? root : root + "/")
        }
        guard inTrustedRoot else {
            return CLIResolutionResult(state: .untrustedPathRejected, cliPath: nil, bundlePath: resolvedBundle, bundleID: nil, appVersion: nil, detail: "Refused .app outside trusted Applications folders: \(resolvedBundle)")
        }

        let bundlePrefix = resolvedBundle.hasSuffix("/") ? resolvedBundle : resolvedBundle + "/"
        guard resolvedCLI.hasPrefix(bundlePrefix) else {
            return CLIResolutionResult(state: .untrustedPathRejected, cliPath: nil, bundlePath: resolvedBundle, bundleID: nil, appVersion: nil, detail: "CLI escaped enclosing bundle boundary: \(resolvedCLI)")
        }
        let relativePath = String(resolvedCLI.dropFirst(bundlePrefix.count))
        let execName = (relativePath as NSString).lastPathComponent
        let relParent = (relativePath as NSString).deletingLastPathComponent
        let allowedNames = Set(policy.expectedCLINames)
        guard !allowedNames.isEmpty, allowedNames.contains(execName) else {
            return CLIResolutionResult(state: .untrustedPathRejected, cliPath: nil, bundlePath: resolvedBundle, bundleID: nil, appVersion: nil, detail: "Refused unexpected executable '\(execName)' inside \(resolvedBundle)")
        }
        let allowedSubdirs = Set(policy.allowedRelativeSubdirs)
        guard !allowedSubdirs.isEmpty, allowedSubdirs.contains(relParent) else {
            return CLIResolutionResult(state: .untrustedPathRejected, cliPath: nil, bundlePath: resolvedBundle, bundleID: nil, appVersion: nil, detail: "Refused executable outside expected bundle directory ('\(relParent)')")
        }

        let plistURL = URL(fileURLWithPath: resolvedBundle).appendingPathComponent("Contents/Info.plist")
        guard let plist = NSDictionary(contentsOf: plistURL),
              let bundleID = plist["CFBundleIdentifier"] as? String,
              !bundleID.isEmpty else {
            return CLIResolutionResult(state: .untrustedPathRejected, cliPath: nil, bundlePath: resolvedBundle, bundleID: nil, appVersion: nil, detail: "Missing CFBundleIdentifier in \(resolvedBundle)")
        }

        let allowedSet = Set(policy.expectedBundleIDs.map { $0.lowercased() })
        guard allowedSet.contains(bundleID.lowercased()) else {
            return CLIResolutionResult(state: .untrustedPathRejected, cliPath: nil, bundlePath: resolvedBundle, bundleID: bundleID, appVersion: nil, detail: "Bundle ID '\(bundleID)' does not match official provider identity")
        }

        switch trustVerifier.verify(cliPath: resolvedCLI, bundlePath: resolvedBundle, policy: policy) {
        case .trusted:
            let version = appVersion(at: URL(fileURLWithPath: resolvedBundle))
            return CLIResolutionResult(
                state: .verified,
                cliPath: resolvedCLI,
                bundlePath: resolvedBundle,
                bundleID: bundleID,
                appVersion: version,
                detail: nil
            )
        case .rejected(let reason):
            return CLIResolutionResult(
                state: .untrustedPathRejected,
                cliPath: nil,
                bundlePath: resolvedBundle,
                bundleID: bundleID,
                appVersion: nil,
                detail: reason
            )
        }
    }

    private static func isWorldWritable(_ path: String) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let posix = attrs[.posixPermissions] as? NSNumber else {
            return true
        }
        return (posix.intValue & 0o002) != 0
    }

    static func resolveValidatedCLI(
        provider: ProviderKind,
        policy: VendorSigningPolicy,
        appNames: [String],
        trustedAppRoots: [String] = defaultTrustedAppRoots,
        useWorkspaceLookup: Bool = true,
        defaults: UserDefaults = .standard,
        trustVerifier: any CodeTrustVerifying = AppleSecurityCodeTrustVerifier()
    ) -> CLIResolutionResult {
        let persisted = loadPersistedCLI(for: provider, defaults: defaults)
        var sawUntrustedPersisted = false
        var hadPriorValidRecord = false

        if let rec = persisted {
            hadPriorValidRecord = true
            let check = validateOfficialCLIPath(
                rec.cliPath,
                policy: policy,
                trustedAppRoots: trustedAppRoots,
                trustVerifier: trustVerifier
            )
            if check.state == .verified {
                let versionChanged = rec.appVersion != check.appVersion
                if versionChanged {
                    let updated = ValidatedCLIRecord(
                        provider: provider,
                        cliPath: check.cliPath!,
                        bundlePath: check.bundlePath!,
                        bundleID: check.bundleID!,
                        appVersion: check.appVersion,
                        verifiedAt: Date()
                    )
                    savePersistedCLI(updated, defaults: defaults)
                    return CLIResolutionResult(
                        state: .recoveredAfterMove,
                        cliPath: check.cliPath,
                        bundlePath: check.bundlePath,
                        bundleID: check.bundleID,
                        appVersion: check.appVersion,
                        detail: "Updated \(provider.displayName) CLI verified (\(rec.appVersion ?? "unknown") -> \(check.appVersion ?? "unknown"))"
                    )
                }
                return check
            }
            if check.state == .untrustedPathRejected {
                sawUntrustedPersisted = true
            }
        }

        var candidateApps: [URL] = []
        if useWorkspaceLookup {
            for bid in policy.expectedBundleIDs {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
                    candidateApps.append(url)
                }
            }
        }
        let fm = FileManager.default
        let loweredNames = appNames.map { $0.lowercased() }
        for root in trustedAppRoots {
            for name in appNames {
                let exact = URL(fileURLWithPath: root).appendingPathComponent("\(name).app")
                if fm.fileExists(atPath: exact.path) { candidateApps.append(exact) }
            }
            if let entries = try? fm.contentsOfDirectory(atPath: root) {
                for entry in entries where entry.lowercased().hasSuffix(".app") {
                    let low = entry.lowercased()
                    if loweredNames.contains(where: { low.contains($0) }) {
                        candidateApps.append(URL(fileURLWithPath: root).appendingPathComponent(entry))
                    }
                }
            }
        }

        var seenApps = Set<String>()
        for appURL in candidateApps {
            let resolvedApp = appURL.resolvingSymlinksInPath().standardizedFileURL
            guard seenApps.insert(resolvedApp.path).inserted else { continue }
            guard let candidateCLI = findCLIInBundleOnly(
                in: resolvedApp,
                exactNames: policy.expectedCLINames,
                allowedSubdirs: policy.allowedRelativeSubdirs
            ) else {
                continue
            }
            let validated = validateOfficialCLIPath(
                candidateCLI,
                policy: policy,
                trustedAppRoots: trustedAppRoots,
                trustVerifier: trustVerifier
            )
            if validated.state == .verified, let cliPath = validated.cliPath, let bPath = validated.bundlePath, let bID = validated.bundleID {
                let record = ValidatedCLIRecord(
                    provider: provider,
                    cliPath: cliPath,
                    bundlePath: bPath,
                    bundleID: bID,
                    appVersion: validated.appVersion,
                    verifiedAt: Date()
                )
                savePersistedCLI(record, defaults: defaults)
                return CLIResolutionResult(
                    state: hadPriorValidRecord ? .recoveredAfterMove : .verified,
                    cliPath: cliPath,
                    bundlePath: bPath,
                    bundleID: bID,
                    appVersion: validated.appVersion,
                    detail: hadPriorValidRecord ? "Recovered \(provider.displayName) CLI at \(cliPath)" : nil
                )
            }
        }

        if sawUntrustedPersisted {
            return CLIResolutionResult(
                state: .untrustedPathRejected,
                cliPath: nil,
                bundlePath: nil,
                bundleID: nil,
                appVersion: nil,
                detail: "Saved CLI path failed trust validation and no official \(provider.displayName) app was found."
            )
        }
        return CLIResolutionResult(
            state: hadPriorValidRecord ? .stale : .missing,
            cliPath: nil,
            bundlePath: nil,
            bundleID: nil,
            appVersion: nil,
            detail: hadPriorValidRecord
                ? "Previously verified \(provider.displayName) CLI is missing; reopen or reinstall \(provider.displayName)."
                : "\(provider.displayName) CLI not found."
        )
    }

    private static func findCLIInBundleOnly(
        in appURL: URL,
        exactNames: [String],
        allowedSubdirs: [String]
    ) -> String? {
        let fm = FileManager.default
        for subdir in allowedSubdirs {
            let dirURL = appURL.appendingPathComponent(subdir, isDirectory: true)
            for name in exactNames {
                let candidate = dirURL.appendingPathComponent(name).path
                if fm.isExecutableFile(atPath: candidate) { return candidate }
            }
        }
        return nil
    }
}

protocol VPNProvider: Sendable {

    var kind: ProviderKind { get }
    var displayName: String { get }
    var managesSystemTunnel: Bool { get }

    func probeStatus() async -> ProviderStatus
    func loadLocations() async -> [VPNLocation]
    func loadCatalog() async -> CatalogLoadResult
    func protocolOptions() async -> [ProtocolOption]
    func prepare(_ target: RouteTarget) async throws
    func beginConnect(_ target: RouteTarget) async throws
    func disconnect() async
    func tunnelState() async -> TunnelState

    func probeDirectRoute(
        _ target: RouteTarget,
        options: RouteOptions,
        probeHost: String,
        probeURL: String
    ) async -> RouteResult?

    func publicIP() async -> String?
}

extension VPNProvider {
    var managesSystemTunnel: Bool { true }
    func prepare(_ target: RouteTarget) async throws {}
    func publicIP() async -> String? { nil }
    func probeDirectRoute(
        _ target: RouteTarget,
        options: RouteOptions,
        probeHost: String,
        probeURL: String
    ) async -> RouteResult? { nil }

    func loadCatalog() async -> CatalogLoadResult {
        let locs = VPNLocation.normalizeCatalog(await loadLocations())
        return CatalogLoadResult(
            locations: locs,
            metadata: Self.buildMetadata(for: locs, source: locs.isEmpty ? .unavailable : .bundledSnapshot, note: nil)
        )
    }

    static func buildMetadata(
        for locations: [VPNLocation],
        source: CatalogSource,
        note: String? = nil,
        degradedReason: String? = nil
    ) -> CatalogMetadata {
        let standard = locations.filter(\.isStandard).count
        let staticCount = locations.filter(\.isStatic).count
        let cities = Set(locations.map(RouteSelectionPolicy.cityKey)).count
        let countries = Set(locations.map(\.country)).count
        let effectiveSource: CatalogSource = locations.isEmpty ? .unavailable : source
        let loadState: CatalogLoadState
        if locations.isEmpty {
            loadState = .failed(note ?? "Server catalog returned no servers.")
        } else if let degradedReason, !degradedReason.isEmpty {
            loadState = .degradedFallback(degradedReason)
        } else if source == .bundledSnapshot {
            loadState = .degradedFallback(note ?? "Bundled snapshot")
        } else {
            loadState = .loaded
        }
        return CatalogMetadata(
            source: effectiveSource,
            loadedAt: Date(),
            totalServers: locations.count,
            standardServers: standard,
            staticServers: staticCount,
            cityCount: cities,
            countryCount: countries,
            note: note,
            state: loadState
        )
    }
}

enum ProviderRegistry {
    static let all: [any VPNProvider] = [
        SurfsharkProvider(),
        WindscribeProvider(),
        ExpressVPNProvider(),
    ]

    static func provider(for kind: ProviderKind) -> any VPNProvider {
        all.first { $0.kind == kind } ?? SurfsharkProvider()
    }
}

// MARK: - Shared CLI output handling

enum CLIOutput {

    static func stripANSI(_ text: String) -> String {
        text.replacingOccurrences(
            of: #"\u{001B}\[[0-9;]*[A-Za-z]"#,
            with: "",
            options: .regularExpression
        )
    }

    static func stripLogLines(_ text: String) -> String {
        let clean = stripANSI(text)
        let lines = clean.split(separator: "\n", omittingEmptySubsequences: false)
        let nonJSON = lines.filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("{") }
        let joined = nonJSON.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? clean.trimmingCharacters(in: .whitespacesAndNewlines) : joined
    }

    static func keyValuePairs(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        let trimmed = stripANSI(text).trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.hasPrefix("{"),
           let data = trimmed.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for (k, v) in dict {
                let key = k.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let value = String(describing: v).trimmingCharacters(in: .whitespacesAndNewlines)
                if !key.isEmpty && !value.isEmpty { out[key] = value }
            }
        }

        for raw in trimmed.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[line.startIndex..<colon]
                .trimmingCharacters(in: .whitespaces)
                .lowercased()
            let value = line[line.index(after: colon)...]
                .trimmingCharacters(in: .whitespaces)
            if !key.isEmpty && !value.isEmpty { out[key] = value }
        }
        return out
    }

    static func extractIPv4(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        guard let range = text.range(
            of: #"\b(?:(?:25[0-5]|2[0-4]\d|[01]?\d\d?)\.){3}(?:25[0-5]|2[0-4]\d|[01]?\d\d?)\b"#,
            options: .regularExpression
        ) else { return nil }
        return String(text[range])
    }

    static func parseIntList(_ text: String) -> [Int] {
        text.split(whereSeparator: { !$0.isNumber })
            .compactMap { Int($0) }
    }

    /// Parses strictly comma/whitespace-separated valid TCP/UDP port numbers (1...65535),
    /// rejecting error/usage prose lines so CLI errors with numbers (e.g. "Error 404") never become ports.
    static func parsePortList(_ text: String) -> [Int] {
        let clean = stripLogLines(text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return [] }
        let low = clean.lowercased()
        let errorMarkers = ["error", "usage:", "unknown", "invalid", "not found", "failed", "warning"]
        if errorMarkers.contains(where: low.contains) { return [] }

        var ports: [Int] = []
        var seen = Set<Int>()
        for token in clean.split(whereSeparator: { $0 == "," || $0.isWhitespace }) {
            let s = String(token)
            guard s.allSatisfy(\.isNumber), let n = Int(s), (1...65535).contains(n) else {
                return []
            }
            if seen.insert(n).inserted {
                ports.append(n)
            }
        }
        return ports
    }

    static func isAuthUnavailableError(_ text: String) -> Bool {
        let low = text.lowercased()
        return low.contains("not logged in")
            || low.contains("signed out")
            || low.contains("please login")
            || low.contains("please sign in")
            || low.contains("not activated")
            || low.contains("authentication required")
            || low.contains("account expired")
    }

    static func isDaemonUnavailableError(_ text: String) -> Bool {
        let low = text.lowercased()
        return low.contains("gui client must be running")
            || low.contains("daemon is inactive")
            || low.contains("background service is not running")
            || low.contains("not found. install")
            || low.contains("no such file or directory")
            || low.contains("service is not running")
            || low.contains("app is not running")
    }
}

// MARK: - Windscribe

struct WindscribeProvider: VPNProvider {

    let kind: ProviderKind = .windscribe
    let displayName = "Windscribe"

    private static let bundleIDs = [
        "com.windscribe.client",
        "com.windscribe.gui.macos",
        "com.aaa.windscribe.gui",
    ]

    private static let fallbackPorts: [String: [Int]] = [
        "wireguard": [443, 80, 53, 123, 1194, 65142],
        "ikev2": [500],
        "udp": [443, 80, 53, 123, 1194, 54783],
        "tcp": [443, 587, 21, 22, 80, 123, 143, 3306, 8080, 54783, 1194],
        "stealth": [443, 587, 21, 22, 80, 123, 143, 3306, 8080, 54783, 8443],
        "wstunnel": [443],
    ]

    private static let protocolOrder = ["wireguard", "ikev2", "udp", "tcp", "stealth", "wstunnel"]

    private static let protocolNotes: [String: String] = [
        "wireguard": "Fastest, least overhead — UDP-based tunnel.",
        "ikev2": "Fixed on UDP port 500.",
        "udp": "OpenVPN over UDP. Quick when UDP is not throttled.",
        "tcp": "OpenVPN over TCP. Slower, but carries over restrictive firewalls.",
        "stealth": "Obfuscated TLS/TCP encapsulation built for active filtering.",
        "wstunnel": "Wraps OpenVPN inside a WebSocket on TCP 443.",
    ]

    private static func transport(for proto: String) -> RouteTransport {
        switch proto.lowercased() {
        case "wireguard", "udp", "amneziawg": return .udp
        case "ikev2": return .ikev2
        case "tcp": return .tcp
        case "stealth": return .tls
        case "wstunnel": return .websocket
        default: return .unknown
        }
    }

    static func appURL() -> URL? {
        VPNClientLocator.findApp(bundleIDs: bundleIDs, appNames: ["Windscribe"])
    }

    static func resolveCLI(
        trustedAppRoots: [String] = VPNClientLocator.defaultTrustedAppRoots,
        useWorkspaceLookup: Bool = true,
        defaults: UserDefaults = .standard,
        trustVerifier: any CodeTrustVerifying = AppleSecurityCodeTrustVerifier()
    ) -> VPNClientLocator.CLIResolutionResult {
        VPNClientLocator.resolveValidatedCLI(
            provider: .windscribe,
            policy: .windscribe,
            appNames: ["Windscribe"],
            trustedAppRoots: trustedAppRoots,
            useWorkspaceLookup: useWorkspaceLookup,
            defaults: defaults,
            trustVerifier: trustVerifier
        )
    }

    static func cliPath() -> String? {
        resolveCLI().cliPath
    }

    private func requireCLI() throws -> String {
        let resolved = Self.resolveCLI()
        guard let path = resolved.cliPath else {
            throw RouteProcessError.launchFailed(
                resolved.detail ?? "windscribe-cli not found. Install or reopen the Windscribe client for macOS."
            )
        }
        return path
    }

    private func run(_ args: [String], timeout: Double = 20) async throws -> String {
        let output = try await RouteProcess.run(requireCLI(), args, timeout: timeout)
        if output.timedOut {
            throw RouteProcessError.timedOut(timeout)
        }
        return CLIOutput.stripLogLines(output.stdout + "\n" + output.stderr)
    }

    func probeStatus() async -> ProviderStatus {
        let resolved = Self.resolveCLI()
        let bundle = resolved.bundlePath.map { URL(fileURLWithPath: $0) } ?? Self.appURL()
        let version = resolved.appVersion ?? VPNClientLocator.appVersion(at: bundle)
        guard let path = resolved.cliPath else {
            if let bundle {
                return ProviderStatus(
                    cliPath: nil, installed: true, loggedIn: false,
                    detail: resolved.detail ?? "Windscribe app detected, but CLI helper was not found inside it.",
                    advisory: resolved.state == .untrustedPathRejected
                        ? "Saved Windscribe CLI path failed trust validation. Reinstall Windscribe into /Applications."
                        : "Open Windscribe once or reinstall it if a recent update moved windscribe-cli.",
                    appVersion: version, appPath: bundle.path,
                    cliState: resolved.state
                )
            }
            return ProviderStatus(
                cliPath: nil, installed: false, loggedIn: false,
                detail: resolved.detail ?? "Client not found",
                advisory: resolved.state == .untrustedPathRejected ? resolved.detail : nil,
                cliState: resolved.state
            )
        }

        let text: String
        do {
            text = try await run(["status"], timeout: 15)
        } catch {
            return ProviderStatus(
                cliPath: path, installed: true, loggedIn: false,
                detail: "Installed, but the Windscribe app is not responding.",
                advisory: "Open the Windscribe app and sign in, then press Refresh.",
                appVersion: version, appPath: bundle?.path,
                cliState: resolved.state
            )
        }

        return Self.parseStatusText(text, cliPath: path, appVersion: version, appPath: bundle?.path, cliState: resolved.state)
    }

    static func parseStatusText(
        _ rawText: String,
        cliPath: String?,
        appVersion: String? = nil,
        appPath: String? = nil,
        cliState: CLIResolutionState = .verified
    ) -> ProviderStatus {
        let text = CLIOutput.stripLogLines(rawText).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return ProviderStatus(
                cliPath: cliPath, installed: true, loggedIn: false,
                detail: "Windscribe CLI returned empty status output.",
                advisory: "Open Windscribe and verify it is updated and signed in.",
                appVersion: appVersion, appPath: appPath,
                cliState: .incompatible
            )
        }

        let fields = CLIOutput.keyValuePairs(text)
        let login = fields["login"] ?? fields["login state"] ?? fields["account"] ?? fields["auth"] ?? ""
        let connect = fields["connection"] ?? fields["connect state"] ?? fields["status"] ?? fields["state"] ?? ""
        let internet = fields["internet"] ?? fields["internet connectivity"] ?? fields["network"] ?? ""
        let rawIP = fields["ip"] ?? fields["public ip"] ?? fields["vpn ip"] ?? fields["external ip"]
        let ip = CLIOutput.extractIPv4(rawIP)

        let loweredText = text.lowercased()
        let recognizedSchema = !login.isEmpty || !connect.isEmpty
            || loweredText.contains("logged in") || loweredText.contains("not logged in")
            || loweredText.contains("connected") || loweredText.contains("disconnected")
        guard recognizedSchema else {
            return ProviderStatus(
                cliPath: cliPath, installed: true, loggedIn: false,
                detail: "Unrecognized Windscribe CLI output (client update may have changed output format).",
                advisory: "Windscribe CLI returned an unexpected format. Press Refresh or update Housekeeper.",
                appVersion: appVersion, appPath: appPath,
                cliState: .incompatible
            )
        }

        let effectiveConnect = connect.isEmpty ? "Disconnected" : connect
        let loweredLogin = login.lowercased()
        let isLoggingIn = loweredLogin.contains("logging in")
        let isLoggedIn = !isLoggingIn && (
            loweredLogin.contains("logged in")
            || loweredLogin.contains("signed in")
            || loweredLogin == "true"
            || (loweredText.contains("logged in") && !loweredText.contains("not logged in"))
        )

        var detailParts: [String] = [isLoggingIn ? "Signing in" : effectiveConnect]
        if !internet.isEmpty && internet.lowercased() != "available" {
            detailParts.append("Internet: \(internet)")
        }

        let advisory: String? = isLoggedIn
            ? nil
            : (isLoggingIn
               ? "Windscribe is still signing in. Finish signing in inside the Windscribe app, then press Refresh."
               : "Sign in inside the Windscribe app to test live Windscribe tunnels.")

        return ProviderStatus(
            cliPath: cliPath,
            installed: true,
            loggedIn: isLoggedIn,
            detail: detailParts.joined(separator: " · "),
            tunnel: TunnelState.parse(effectiveConnect),
            publicIP: ip,
            advisory: advisory,
            appVersion: appVersion,
            appPath: appPath,
            cliState: cliState
        )
    }

    func tunnelState() async -> TunnelState {
        guard let text = try? await run(["status"], timeout: 15) else { return .unknown }
        let fields = CLIOutput.keyValuePairs(text)
        let connect = fields["connection"] ?? fields["connect state"] ?? fields["status"] ?? fields["state"] ?? ""
        return TunnelState.parse(connect)
    }

    func publicIP() async -> String? {
        guard let text = try? await run(["status"], timeout: 15) else { return nil }
        let fields = CLIOutput.keyValuePairs(text)
        let rawIP = fields["ip"] ?? fields["public ip"] ?? fields["vpn ip"] ?? fields["external ip"]
        return CLIOutput.extractIPv4(rawIP)
    }

    func protocolOptions() async -> [ProtocolOption] {
        let available = Self.cliPath() != nil
        let help = available ? try? await run(["ports", "--help"], timeout: 8) : nil
        return await Self.discoverProtocols(available: available, help: help) { proto in
            guard let cli = Self.cliPath(),
                  let out = try? await RouteProcess.run(cli, ["ports", proto], timeout: 10),
                  !out.timedOut, !out.cancelled, out.exitCode == 0 else { return nil }
            return out.stdout
        }
    }

    /// The signed client is a transport; each protocol still needs its own evidence.
    static func discoverProtocols(available: Bool, help: String?,
                                  readPorts: (String) async -> String?) async -> [ProtocolOption] {
        var order = Self.protocolOrder
        if let help {
            for raw in help.split(separator: "\n") {
                let line = raw.trimmingCharacters(in: .whitespaces).lowercased()
                guard line.hasPrefix("protocol ") else { continue }
                let tail = String(line.dropFirst("protocol ".count)).trimmingCharacters(in: .whitespaces)
                let tokens = tail.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                // A prose sentence in help output is not a list of protocol names.
                guard !tokens.isEmpty, tokens.allSatisfy({ token in
                    (1...40).contains(token.count) && token.utf8.allSatisfy { byte in
                        (97...122).contains(byte) || (48...57).contains(byte) || byte == 45 || byte == 95
                    } && token.first?.isLetter == true
                }) else { continue }
                for token in tokens where order.count < 32 && !order.contains(token) {
                    order.append(token)
                }
            }
        }

        var options: [ProtocolOption] = []
        for proto in order {
            guard !Task.isCancelled else { break }
            let raw = available ? await readPorts(proto) : nil
            let live = raw.map(CLIOutput.parsePortList) ?? []
            let verified = !live.isEmpty
            guard verified || Self.protocolOrder.contains(proto) else { continue }
            // Reference ports describe known modes only; never use them as live success evidence.
            let ports = verified ? live : (Self.fallbackPorts[proto] ?? [])
            options.append(ProtocolOption(
                id: proto,
                title: Self.prettyName(proto),
                note: verified
                    ? (Self.protocolNotes[proto] ?? "Reported by your installed Windscribe client.")
                    : "Ports not confirmed by the installed client. This protocol will not be tested.",
                ports: ports,
                transport: Self.transport(for: proto),
                availability: verified ? .liveTunnel : .unavailable,
                defaultPort: verified ? ports.first : nil
            ))
        }
        return options
    }

    private static func prettyName(_ proto: String) -> String {
        switch proto {
        case "wireguard": return "WireGuard"
        case "ikev2": return "IKEv2"
        case "udp": return "UDP"
        case "tcp": return "TCP"
        case "stealth": return "Stealth"
        case "wstunnel": return "WStunnel"
        case "amneziawg": return "AmneziaWG"
        default: return proto.capitalized
        }
    }

    func loadLocations() async -> [VPNLocation] {
        await loadCatalog().locations
    }

    func loadCatalog() async -> CatalogLoadResult {
        let metadataSource: [VPNLocation] = {
            if FileManager.default.fileExists(atPath: RoutePaths.cachedLocations.path) {
                let cached = Self.parseLocations(at: RoutePaths.cachedLocations)
                if !cached.isEmpty { return cached }
            }
            if let file = RoutePaths.bundledLocations {
                return Self.parseLocations(at: file)
            }
            return []
        }()

        if let cliLocs = await Self.loadLocationsFromCLI(enrichment: metadataSource), !cliLocs.isEmpty {
            return CatalogLoadResult(locations: cliLocs, metadata: Self.buildMetadata(for: cliLocs, source: .liveCLI))
        }
        let cliAvailable = Self.cliPath() != nil
        let cacheDegraded = cliAvailable
            ? "Live CLI list unavailable — using cached list"
            : "Windscribe CLI unavailable — using cached list"
        if FileManager.default.fileExists(atPath: RoutePaths.cachedLocations.path) {
            let locs = Self.parseLocations(at: RoutePaths.cachedLocations)
            if !locs.isEmpty {
                return CatalogLoadResult(
                    locations: locs,
                    metadata: Self.buildMetadata(for: locs, source: .refreshedCache, note: cacheDegraded, degradedReason: cacheDegraded)
                )
            }
        }
        if let file = RoutePaths.bundledLocations {
            let locs = Self.parseLocations(at: file)
            if !locs.isEmpty {
                return CatalogLoadResult(
                    locations: locs,
                    metadata: Self.buildMetadata(
                        for: locs,
                        source: .bundledSnapshot,
                        note: cliAvailable ? "Live CLI list unavailable — using bundled snapshot" : "Bundled snapshot (Windscribe CLI not found)"
                    )
                )
            }
        }
        return CatalogLoadResult(locations: [], metadata: .empty)
    }

    static func normalizeCountry(_ rawCountry: String, existingCode: String = "") -> (name: String, code: String) {
        let trimmed = rawCountry.trimmingCharacters(in: .whitespacesAndNewlines)
        let upperCode = existingCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if trimmed == "US" || trimmed.hasPrefix("US ") { return ("United States", "US") }
        if trimmed == "Canada" || trimmed.hasPrefix("Canada ") { return ("Canada", "CA") }
        if trimmed == "UK" || trimmed == "United Kingdom" { return ("United Kingdom", "GB") }
        if trimmed == "Czechia" || trimmed == "Czech Republic" { return ("Czech Republic", upperCode.isEmpty ? "CZ" : upperCode) }
        if trimmed == "Türkiye" || trimmed == "Turkey" { return ("Turkey", "TR") }
        if trimmed == "Fake Antarctica" { return ("Fake Antarctica", "") }
        if !upperCode.isEmpty { return (trimmed, upperCode) }
        return (trimmed, Self.isoCode(forCountryName: trimmed) ?? "")
    }

    private static let countryNameToISO: [String: String] = {
        var map: [String: String] = [
            "united states": "US", "usa": "US", "united kingdom": "GB", "uk": "GB",
            "turkey": "TR", "türkiye": "TR", "czech republic": "CZ", "czechia": "CZ",
            "south korea": "KR", "bosnia": "BA", "bosnia and herzegovina": "BA",
            "north macedonia": "MK", "macedonia": "MK", "moldova": "MD", "russia": "RU",
            "vietnam": "VN", "taiwan": "TW", "hong kong": "HK",
            "united arab emirates": "AE", "uae": "AE", "south africa": "ZA", "new zealand": "NZ",
        ]
        let en = Locale(identifier: "en_US")
        for region in Locale.Region.isoRegions {
            let code = region.identifier
            guard code.count == 2, let name = en.localizedString(forRegionCode: code) else { continue }
            map[name.lowercased()] = code
        }
        return map
    }()

    static func isoCode(forCountryName name: String) -> String? {
        countryNameToISO[name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()]
    }

    static func loadLocationsFromCLI(enrichment: [VPNLocation] = []) async -> [VPNLocation]? {
        guard let cli = cliPath(),
              let output = try? await RouteProcess.run(cli, ["locations"], timeout: 12),
              !output.timedOut, !output.cancelled, output.exitCode == 0 else {
            return nil
        }
        let parsed = parseLocationsFromCLIText(output.stdout, enrichment: enrichment)
        return parsed.isEmpty ? nil : parsed
    }

    static func parseLocationsFromCLIText(_ rawText: String, enrichment: [VPNLocation] = []) -> [VPNLocation] {
        var metaByCountry: [String: (code: String, continent: String)] = [:]
        var metaByNode: [String: VPNLocation] = [:]
        for loc in enrichment {
            if metaByCountry[loc.country] == nil {
                metaByCountry[loc.country] = (loc.countryCode, loc.continent)
            }
            metaByNode["\(loc.country.lowercased())|\(loc.city.lowercased())|\(loc.node.lowercased())"] = loc
        }

        let cleaned = CLIOutput.stripLogLines(rawText)
        var rawList: [VPNLocation] = []
        for raw in cleaned.split(separator: "\n") {
            var line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let low = line.lowercased()
            let rejectedPrefixes = [
                "best location", "error", "usage", "warning", "failed",
                "unable", "cannot", "not logged in", "please ", "daemon", "invalid",
            ]
            if rejectedPrefixes.contains(where: { low.hasPrefix($0) }) { continue }
            if let paren = line.range(of: #"\s*\([^)]*\)\s*$"#, options: .regularExpression) {
                line = String(line[..<paren.lowerBound]).trimmingCharacters(in: .whitespaces)
            }
            let parts = line.components(separatedBy: " - ")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard parts.count >= 2 else { continue }
            // Reject timestamped log/error lines such as "2026-12-22 - connection failed"
            guard let firstScalar = parts[0].unicodeScalars.first, CharacterSet.letters.contains(firstScalar),
                  !parts[0].contains(":") else {
                continue
            }

            let norm = normalizeCountry(parts[0])
            let city = parts[1]
            let node = parts.count >= 3 ? parts.dropFirst(2).joined(separator: " - ") : ""
            let enriched = metaByNode["\(norm.name.lowercased())|\(city.lowercased())|\(node.lowercased())"]
            let countryMeta = metaByCountry[norm.name]
            let code = !norm.code.isEmpty ? norm.code : (enriched?.countryCode ?? countryMeta?.code ?? "")
            let continent = enriched?.continent ?? countryMeta?.continent ?? ""
            let isPremium = low.hasSuffix("(pro)") || (enriched?.isPremium ?? false)
            let serverType = norm.name == "Fake Antarctica" ? "virtual" : "standard"
            let id = "\(code.isEmpty ? norm.name : code)|\(city)|\(node)"

            rawList.append(VPNLocation(
                id: id, city: city, node: node, country: norm.name,
                countryCode: code, continent: continent, isPremium: isPremium,
                connectIdentifier: node.isEmpty ? city : node, serverType: serverType
            ))
        }
        return VPNLocation.normalizeCatalog(rawList)
    }

    static func parseLocations(at url: URL) -> [VPNLocation] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return parseLocations(data: data)
    }

    static func parseLocations(data: Data) -> [VPNLocation] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataBlock = root["data"] as? [String: Any],
              let locations = dataBlock["locations"] as? [String: Any]
        else { return [] }

        var rawList: [VPNLocation] = []
        for (_, entry) in locations {
            guard let entry = entry as? [String: Any] else { continue }
            let rawCountry = (entry["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Unknown"
            let continent = (entry["continent"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let rawCode = (entry["country_code"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let norm = normalizeCountry(rawCountry, existingCode: rawCode)

            for pop in (entry["pops"] as? [[String: Any]]) ?? [] {
                if let status = pop["status"] as? Int, status != 1 { continue }
                let raw = (pop["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !raw.isEmpty else { continue }

                let city: String
                let node: String
                if let sep = raw.range(of: " - ") {
                    city = String(raw[raw.startIndex..<sep.lowerBound]).trimmingCharacters(in: .whitespaces)
                    node = String(raw[sep.upperBound...]).trimmingCharacters(in: .whitespaces)
                } else {
                    city = raw
                    node = ""
                }

                let serverType = norm.name == "Fake Antarctica" ? "virtual" : "standard"
                let id = "\(norm.code.isEmpty ? norm.name : norm.code)|\(city)|\(node)"
                rawList.append(VPNLocation(
                    id: id, city: city, node: node, country: norm.name,
                    countryCode: norm.code, continent: continent,
                    isPremium: (pop["is_premium"] as? Int ?? 0) == 1,
                    connectIdentifier: node.isEmpty ? city : node,
                    serverType: serverType
                ))
            }
        }
        return VPNLocation.normalizeCatalog(rawList)
    }

    static func refreshLocations() async throws -> Int {
        guard let curl = RouteProcess.which("/usr/bin/curl") ?? RouteProcess.which("curl") else {
            throw RouteProcessError.launchFailed("curl is unavailable.")
        }
        let output = try await RouteProcess.run(
            curl,
            ["-sS", "--max-time", "30", "--compressed",
             "-A", "Housekeeping/1.0", "https://api.windscribe.com/WebsiteStatus"],
            timeout: 36
        )
        guard !output.timedOut else { throw RouteProcessError.timedOut(30) }

        guard let data = output.stdout.data(using: .utf8) else {
            throw RouteProcessError.launchFailed("Empty response from Windscribe.")
        }
        let parsed = parseLocations(data: data)
        guard !parsed.isEmpty else {
            throw RouteProcessError.launchFailed(
                "The endpoint did not return a server list — the response may have been redirected."
            )
        }

        try data.write(to: RoutePaths.cachedLocations, options: .atomic)
        return parsed.count
    }

    func beginConnect(_ target: RouteTarget) async throws {
        let route = target.port.map { "\(target.proto):\($0)" } ?? target.proto
        var text = try await run(["connect", "-n", target.identifier, route], timeout: 25)
        let lowered = text.lowercased()
        if lowered.contains("unknown flag") || lowered.contains("unrecognized") || lowered.contains("usage:") {
            text = try await run(["connect", target.identifier, route], timeout: 25)
        }
        if let failure = Self.failureMessage(in: text) {
            throw RouteProcessError.launchFailed(failure)
        }
    }

    func disconnect() async {
        _ = try? await run(["disconnect"], timeout: 25)
    }

    static func failureMessage(in text: String) -> String? {
        let lowered = text.lowercased()
        let markers = [
            "unable to connect", "not logged in", "no such", "invalid",
            "does not exist", "failed to connect", "cannot connect",
        ]
        guard markers.contains(where: lowered.contains) else { return nil }
        return text.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && $0.count < 200 }
    }
}

// MARK: - Surfshark

struct SurfsharkProvider: VPNProvider {

    let kind: ProviderKind = .surfshark
    let displayName = "Surfshark"
    let managesSystemTunnel = false

    private static let protocolSpecs: [(
        id: String,
        title: String,
        note: String,
        transport: RouteTransport,
        availability: ProtocolAvailability,
        defaultPort: Int?
    )] = [
        ("dausos", "TCP 443 Endpoint Check (Dausos host)",
         "Direct DNS + TCP 443 handshake + ping to Surfshark server endpoints. Does NOT run a VPN protocol handshake or open a tunnel; your active VPN stays untouched.",
         .tls, .directReachable, 443),
        ("openvpntcp", "TCP 1443/443 Endpoint Check",
         "Direct DNS + TCP 1443 (fallback 443) handshake + ping to Surfshark server endpoints. Does NOT establish an authenticated OpenVPN tunnel.",
         .tcp, .directReachable, 1443),
        ("wireguard", "WireGuard (UDP 51820 · Needs Tunnel)",
         "WireGuard uses UDP 51820 and silently drops unauthenticated packets. Surfshark's Mac app has no CLI switcher, so WireGuard cannot be tested without connecting in Surfshark.",
         .udp, .requiresTunnel, 51820),
        ("openvpnudp", "OpenVPN UDP (1194 · Needs Tunnel)",
         "OpenVPN UDP 1194 drops unauthenticated packets and cannot be verified without an authenticated Surfshark tunnel.",
         .udp, .requiresTunnel, 1194),
    ]

    private static let bundleIDs = [
        "com.surfshark.vpnclient.macos.direct",
        "com.surfshark.vpnclient.macos",
        "com.surfshark.vpnclient",
    ]

    private static let appClustersPath = "/Applications/Surfshark.app/Contents/Resources/clusters.json"

    static func appURL() -> URL? {
        VPNClientLocator.findApp(bundleIDs: bundleIDs, appNames: ["Surfshark"])
    }

    static func appClustersURL() -> URL? {
        VPNClientLocator.findResourceFile(
            in: appURL(),
            preferredRelativePaths: ["Contents/Resources/clusters.json"],
            matchingFileName: "clusters.json"
        )
    }

    static func cliPath() -> String? {
        if let app = appURL() { return app.path }
        if let found = RouteProcess.which("surfshark") { return found }
        return nil
    }

    func probeStatus() async -> ProviderStatus {
        let bundle = Self.appURL()
        let version = VPNClientLocator.appVersion(at: bundle)
        let appInstalled = bundle != nil || Self.cliPath() != nil
        let tunnel = await tunnelState()

        let detail: String
        if !appInstalled {
            detail = "App not found · Direct endpoint check still works"
        } else if tunnel == .connected {
            detail = "Connected · Direct endpoint check (keeps active VPN)"
        } else {
            detail = "Detected · Direct endpoint check (keeps active VPN)"
        }

        return ProviderStatus(
            cliPath: Self.cliPath() ?? Self.appClustersPath,
            installed: true,
            loggedIn: true,
            detail: detail,
            tunnel: tunnel,
            publicIP: nil,
            advisory: nil,
            appVersion: version,
            appPath: bundle?.path,
            cliState: appInstalled ? .verified : .missing
        )
    }

    func tunnelState() async -> TunnelState {
        guard let output = try? await RouteProcess.run("/usr/sbin/scutil", ["--nc", "list"], timeout: 4) else {
            return .disconnected
        }
        for raw in output.stdout.split(separator: "\n") {
            let line = raw.lowercased()
            guard line.contains("surfshark") else { continue }
            if line.contains("(connected)") { return .connected }
            if line.contains("(connecting)") { return .connecting }
            if line.contains("(disconnecting)") { return .disconnecting }
        }
        return .disconnected
    }

    func protocolOptions() async -> [ProtocolOption] {
        Self.protocolSpecs.map {
            ProtocolOption(
                id: $0.id,
                title: $0.title,
                note: $0.note,
                ports: [],
                transport: $0.transport,
                availability: $0.availability,
                defaultPort: $0.defaultPort
            )
        }
    }

    func loadLocations() async -> [VPNLocation] {
        await loadCatalog().locations
    }

    func loadCatalog() async -> CatalogLoadResult {
        let fm = FileManager.default
        let cacheURL = RoutePaths.cachedSurfsharkLocations
        let appURL = Self.appClustersURL()

        let cacheMTime = (try? fm.attributesOfItem(atPath: cacheURL.path)[.modificationDate] as? Date)
        let appMTime = appURL.flatMap { try? fm.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date }

        // Only prefer user-refreshed cache over the installed app when the cache is actually newer
        // AND not an identical stale bundled snapshot.
        let preferCacheOverApp: Bool = {
            guard let cacheMTime else { return false }
            guard let appMTime else { return true }
            if let bundled = RoutePaths.bundledSurfsharkLocations,
               let cacheData = try? Data(contentsOf: cacheURL),
               let bundledData = try? Data(contentsOf: bundled),
               cacheData == bundledData {
                return false
            }
            return cacheMTime > appMTime
        }()

        if preferCacheOverApp, fm.fileExists(atPath: cacheURL.path) {
            let locs = Self.parseClusters(at: cacheURL)
            if !locs.isEmpty {
                return CatalogLoadResult(locations: locs, metadata: Self.buildMetadata(for: locs, source: .refreshedCache))
            }
        }
        if let appURL {
            let locs = Self.parseClusters(at: appURL)
            if !locs.isEmpty {
                return CatalogLoadResult(locations: locs, metadata: Self.buildMetadata(for: locs, source: .installedApp))
            }
        }
        if fm.fileExists(atPath: cacheURL.path) {
            let locs = Self.parseClusters(at: cacheURL)
            if !locs.isEmpty {
                return CatalogLoadResult(locations: locs, metadata: Self.buildMetadata(for: locs, source: .refreshedCache))
            }
        }
        if let file = RoutePaths.bundledSurfsharkLocations {
            let locs = Self.parseClusters(at: file)
            if !locs.isEmpty {
                return CatalogLoadResult(
                    locations: locs,
                    metadata: Self.buildMetadata(for: locs, source: .bundledSnapshot, note: "Bundled snapshot (installed Surfshark app not found)")
                )
            }
        }
        return CatalogLoadResult(locations: [], metadata: .empty)
    }

    static func refreshLocations() async throws -> Int {
        if let curl = RouteProcess.which("/usr/bin/curl") ?? RouteProcess.which("curl") {
            let output = try? await RouteProcess.run(
                curl,
                ["-sS", "--max-time", "12", "--compressed",
                 "-A", "Housekeeping/1.0", "https://api.surfshark.com/v4/server/clusters/all"],
                timeout: 15
            )
            if let out = output, !out.timedOut, !out.cancelled,
               let data = out.stdout.data(using: .utf8) {
                let parsed = parseClusters(data: data)
                if !parsed.isEmpty {
                    try data.write(to: RoutePaths.cachedSurfsharkLocations, options: .atomic)
                    return parsed.count
                }
            }
        }

        if let appURL = appClustersURL(),
           let data = try? Data(contentsOf: appURL) {
            let parsed = parseClusters(data: data)
            if !parsed.isEmpty {
                try data.write(to: RoutePaths.cachedSurfsharkLocations, options: .atomic)
                return parsed.count
            }
        }

        throw RouteProcessError.launchFailed("Could not refresh Surfshark clusters from API or installed Surfshark.app.")
    }

    static func parseClusters(at url: URL) -> [VPNLocation] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return parseClusters(data: data)
    }

    static func parseClusters(data: Data) -> [VPNLocation] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }

        var raw: [VPNLocation] = []
        for cluster in json {
            let country = ((cluster["country"] ?? cluster["countryName"]) as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let countryCode = ((cluster["countryCode"] ?? cluster["code"]) as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
            let location = ((cluster["location"] ?? cluster["city"]) as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let connectionName = ((cluster["connectionName"] ?? cluster["hostname"] ?? cluster["host"] ?? cluster["domain"]) as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let region = (cluster["region"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let rawType = (cluster["type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "generic"
            let serverType = rawType == "static" ? "static" : "standard"

            guard !country.isEmpty, !connectionName.isEmpty else { continue }

            raw.append(VPNLocation(
                id: connectionName,
                city: location.isEmpty ? country : location,
                node: connectionName,
                country: country,
                countryCode: countryCode,
                continent: region,
                isPremium: false,
                connectIdentifier: connectionName,
                serverType: serverType
            ))
        }
        return VPNLocation.normalizeCatalog(raw)
    }

    func probeDirectRoute(
        _ target: RouteTarget,
        options: RouteOptions,
        probeHost: String,
        probeURL: String
    ) async -> RouteResult? {
        var result = RouteResult(target: target, verificationMode: .directReachability)

        if target.proto == "wireguard" || target.proto == "openvpnudp" {
            result.outcome = .skipped
            result.failureReason = "Requires authenticated Surfshark tunnel (UDP cannot be verified directly)"
            return result
        }
        guard target.proto == "dausos" || target.proto == "openvpntcp" else {
            result.outcome = .skipped
            result.failureReason = "Unsupported protocol '\(target.proto)' for Surfshark direct endpoint checks"
            return result
        }

        let hostname = target.location.node.contains(".")
            ? target.location.node
            : target.identifier
        guard hostname.contains(".") else {
            result.outcome = .failed
            result.failureReason = "Missing Surfshark server hostname for \(target.location.city)"
            return result
        }
        if Task.isCancelled {
            result.outcome = .canceled
            result.failureReason = "Cancelled"
            return result
        }

        let probeTimeout = min(max(options.connectTimeout, 2.5), 4.5)

        guard let ip = await Self.resolveIPv4(host: hostname, timeout: min(probeTimeout, 3.5)) else {
            result.outcome = Task.isCancelled ? .canceled : .failed
            result.failureReason = Task.isCancelled ? "Cancelled" : "DNS did not resolve \(hostname)"
            return result
        }
        result.exitIP = ip
        result.exitCountry = target.location.countryCode.isEmpty ? nil : target.location.countryCode
        if Task.isCancelled {
            result.outcome = .canceled
            result.failureReason = "Cancelled"
            return result
        }

        let tcpPorts: [UInt16] = {
            switch target.proto {
            case "dausos": return [443]
            case "openvpntcp": return [1443, 443]
            default: return [443, 1443]
            }
        }()

        var tcpSeconds: Double? = nil
        for port in tcpPorts {
            if Task.isCancelled {
                result.outcome = .canceled
                result.failureReason = "Cancelled"
                return result
            }
            if let elapsed = await Self.tcpConnectSeconds(ip: ip, port: port, timeout: min(probeTimeout, 3.0)) {
                tcpSeconds = elapsed
                break
            }
        }
        if Task.isCancelled {
            result.outcome = .canceled
            result.failureReason = "Cancelled"
            return result
        }

        let pingCount = max(2, min(options.pingCount, 4))
        let ping = await RouteProbes.ping(host: ip, count: pingCount, timeout: min(probeTimeout, 4.0))
        if Task.isCancelled {
            result.outcome = .canceled
            result.failureReason = "Cancelled"
            return result
        }

        if let ping, ping.received > 0 {
            result.pingMs = ping.avgMs
            result.jitterMs = ping.stddevMs
            result.packetLoss = ping.loss
        }

        result.fetchSeconds = nil
        result.fetchSucceeded = false

        if let tcp = tcpSeconds {
            result.connectSeconds = tcp
            result.directReachable = true
            result.outcome = .succeeded
            if result.pingMs == nil {
                result.pingMs = tcp * 1000.0
                result.packetLoss = 0
            }
        } else {
            result.directReachable = false
            result.outcome = .failed
            if target.proto == "dausos" {
                result.failureReason = "TCP port 443 unreachable or filtered on \(hostname)"
            } else {
                result.failureReason = "TCP ports 1443/443 unreachable or filtered on \(hostname)"
            }
        }

        return result
    }

    func beginConnect(_ target: RouteTarget) async throws {}
    func disconnect() async {}

    private final class ResumeOnce: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func tryClaim() -> Bool {
            lock.lock(); defer { lock.unlock() }
            if done { return false }
            done = true
            return true
        }
    }

    private final class CancelFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isCancelled: Bool {
            lock.lock(); defer { lock.unlock() }
            return value
        }
        func cancel() {
            lock.lock(); value = true; lock.unlock()
        }
    }

    private static func resolveIPv4(host: String, timeout: Double) async -> String? {
        if Task.isCancelled { return nil }
        let gate = ResumeOnce()
        let cancelFlag = CancelFlag()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    if cancelFlag.isCancelled {
                        if gate.tryClaim() { continuation.resume(returning: nil) }
                        return
                    }
                    var hints = addrinfo()
                    hints.ai_family = AF_INET
                    hints.ai_socktype = SOCK_STREAM
                    var res: UnsafeMutablePointer<addrinfo>?
                    let status = getaddrinfo(host, nil, &hints, &res)
                    var ipString: String?
                    if status == 0, let first = res {
                        var addr = first.pointee.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                        var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                        if inet_ntop(AF_INET, &addr, &buf, socklen_t(INET_ADDRSTRLEN)) != nil {
                            let bytes = buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                            ipString = String(decoding: bytes, as: UTF8.self)
                        }
                        freeaddrinfo(res)
                    }
                    if gate.tryClaim() {
                        continuation.resume(returning: cancelFlag.isCancelled ? nil : ipString)
                    }
                }

                DispatchQueue.global(qos: .utility).async {
                    let deadline = Date().addingTimeInterval(timeout)
                    while Date() < deadline {
                        if cancelFlag.isCancelled {
                            if gate.tryClaim() { continuation.resume(returning: nil) }
                            return
                        }
                        Thread.sleep(forTimeInterval: 0.04)
                    }
                    if gate.tryClaim() {
                        continuation.resume(returning: nil)
                    }
                }
            }
        } onCancel: {
            cancelFlag.cancel()
        }
    }

    private static func tcpConnectSeconds(ip: String, port: UInt16, timeout: Double) async -> Double? {
        if Task.isCancelled { return nil }
        let cancelFlag = CancelFlag()

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    if cancelFlag.isCancelled {
                        continuation.resume(returning: nil)
                        return
                    }
                    let started = CFAbsoluteTimeGetCurrent()
                    let fd = socket(AF_INET, SOCK_STREAM, 0)
                    guard fd >= 0 else {
                        continuation.resume(returning: nil)
                        return
                    }
                    defer { close(fd) }

                    let flags = fcntl(fd, F_GETFL, 0)
                    _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

                    var addr = sockaddr_in()
                    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                    addr.sin_family = sa_family_t(AF_INET)
                    addr.sin_port = port.bigEndian
                    guard inet_pton(AF_INET, ip, &addr.sin_addr) == 1 else {
                        continuation.resume(returning: nil)
                        return
                    }

                    let rc = withUnsafePointer(to: &addr) { ptr in
                        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sock in
                            connect(fd, sock, socklen_t(MemoryLayout<sockaddr_in>.size))
                        }
                    }

                    if rc == 0 {
                        continuation.resume(returning: max(0.001, CFAbsoluteTimeGetCurrent() - started))
                        return
                    }

                    guard errno == EINPROGRESS else {
                        continuation.resume(returning: nil)
                        return
                    }

                    let deadline = started + max(0.2, min(timeout, 5.0))
                    var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    while !cancelFlag.isCancelled {
                        let remainingMs = Int32((deadline - CFAbsoluteTimeGetCurrent()) * 1000.0)
                        if remainingMs <= 0 {
                            continuation.resume(returning: nil)
                            return
                        }
                        let sliceMs = min(remainingMs, 100)
                        pfd.revents = 0
                        let polled = poll(&pfd, 1, sliceMs)
                        if polled > 0 {
                            guard (pfd.revents & Int16(POLLOUT)) != 0 else {
                                continuation.resume(returning: nil)
                                return
                            }
                            var sockErr: Int32 = 0
                            var errLen = socklen_t(MemoryLayout<Int32>.size)
                            guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &sockErr, &errLen) == 0, sockErr == 0 else {
                                continuation.resume(returning: nil)
                                return
                            }
                            continuation.resume(returning: max(0.001, CFAbsoluteTimeGetCurrent() - started))
                            return
                        } else if polled < 0 && errno != EINTR {
                            continuation.resume(returning: nil)
                            return
                        }
                    }
                    continuation.resume(returning: nil)
                }
            }
        } onCancel: {
            cancelFlag.cancel()
        }
    }
}

// MARK: - ExpressVPN

struct ExpressVPNProvider: VPNProvider {

    let kind: ProviderKind = .expressvpn
    let displayName = "ExpressVPN"

    private static let bundleIDs = [
        "com.express.vpn",
        "com.expressvpn.ExpressVPN",
    ]

    private static let protocolSpecs: [(
        id: String,
        title: String,
        note: String,
        transport: RouteTransport
    )] = [
        ("lightwayudp", "Lightway UDP",
         "ExpressVPN's own protocol over UDP. Fastest default when UDP is open.", .udp),
        ("lightwaytcp", "Lightway TCP",
         "Lightway carried over TCP — slower, but usable where UDP is not.", .tcp),
        ("openvpnudp", "OpenVPN UDP",
         "OpenVPN over UDP. Widely supported.", .udp),
        ("openvpntcp", "OpenVPN TCP",
         "OpenVPN over TCP 443. Fallback when a network only lets HTTPS out.", .tcp),
        ("wireguard", "WireGuard",
         "Lean UDP-based tunnel.", .udp),
    ]

    static func appURL() -> URL? {
        VPNClientLocator.findApp(bundleIDs: bundleIDs, appNames: ["ExpressVPN"])
    }

    static func resolveCLI(
        trustedAppRoots: [String] = VPNClientLocator.defaultTrustedAppRoots,
        useWorkspaceLookup: Bool = true,
        defaults: UserDefaults = .standard,
        trustVerifier: any CodeTrustVerifying = AppleSecurityCodeTrustVerifier()
    ) -> VPNClientLocator.CLIResolutionResult {
        VPNClientLocator.resolveValidatedCLI(
            provider: .expressvpn,
            policy: .expressvpn,
            appNames: ["ExpressVPN"],
            trustedAppRoots: trustedAppRoots,
            useWorkspaceLookup: useWorkspaceLookup,
            defaults: defaults,
            trustVerifier: trustVerifier
        )
    }

    static func cliPath() -> String? {
        resolveCLI().cliPath
    }

    private func requireCLI() throws -> String {
        let resolved = Self.resolveCLI()
        guard let path = resolved.cliPath else {
            throw RouteProcessError.launchFailed(
                resolved.detail ?? "expressvpnctl not found. Install or reopen the ExpressVPN client for macOS."
            )
        }
        return path
    }

    private func run(_ args: [String], timeout: Double = 30) async throws -> String {
        if let endpoint = ExpressVPNMCPSettings.endpoint() {
            let tool: String
            let value: String?
            switch args.first {
            case "status": tool = "expressvpn_status"; value = nil
            case "get":
                guard args.count == 2, ["connectionstate", "protocol", "vpnip", "regions"].contains(args[1]) else {
                    throw MCPError.message("Unsupported ExpressVPN read action.")
                }
                tool = "expressvpn_get_" + args[1]; value = nil
            case "set":
                guard args.count == 3, args[1] == "protocol" else { throw MCPError.message("Unsupported ExpressVPN setting.") }
                tool = "expressvpn_set_protocol"; value = args[2]
            case "connect": tool = "expressvpn_connect"; value = args.count > 1 ? args[1] : nil
            case "disconnect": tool = "expressvpn_disconnect"; value = nil
            default: throw MCPError.message("Unsupported ExpressVPN action.")
            }
            return try await ExpressVPNMCP(endpoint: endpoint).call(tool, value: value)
        }
        let output = try await RouteProcess.run(requireCLI(), args, timeout: timeout)
        if output.timedOut {
            throw RouteProcessError.timedOut(timeout)
        }
        let text = CLIOutput.stripANSI(output.stdout + "\n" + output.stderr)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard output.exitCode == 0 else {
            let firstLine = text.split(separator: "\n").first.map(String.init) ?? ""
            let msg = firstLine.isEmpty
                ? "ExpressVPN could not complete the command. Open its app and check the connection."
                : firstLine
            throw RouteProcessError.launchFailed(msg)
        }
        let lowered = text.lowercased()
        if lowered.contains("gui client must be running")
            || lowered.contains("daemon is inactive")
            || lowered.contains("not running") {
            throw RouteProcessError.launchFailed(Self.daemonAdvisory)
        }
        return text
    }

    static let daemonAdvisory =
        "The ExpressVPN background service is not running. Open the ExpressVPN app, "
        + "or switch on background mode so the tunnel can be driven while the app is closed."

    func probeStatus() async -> ProviderStatus {
        let resolved = Self.resolveCLI()
        let bundle = resolved.bundlePath.map { URL(fileURLWithPath: $0) } ?? Self.appURL()
        let version = resolved.appVersion ?? VPNClientLocator.appVersion(at: bundle)
        let mcpConfigured = ExpressVPNMCPSettings.endpoint() != nil
        let cli = resolved.cliPath ?? (mcpConfigured ? "ExpressVPN MCP" : nil)
        guard let path = cli else {
            if let bundle {
                return ProviderStatus(
                    cliPath: nil, installed: true, loggedIn: false,
                    detail: resolved.detail ?? "ExpressVPN app detected, but expressvpnctl was not found.",
                    advisory: resolved.state == .untrustedPathRejected
                        ? "Saved ExpressVPN CLI path failed trust validation. Reinstall ExpressVPN into /Applications."
                        : "Open ExpressVPN once or update to the latest macOS release.",
                    appVersion: version, appPath: bundle.path,
                    cliState: resolved.state
                )
            }
            return ProviderStatus(
                cliPath: nil, installed: false, loggedIn: false,
                detail: resolved.detail ?? "Client not found",
                advisory: resolved.state == .untrustedPathRejected ? resolved.detail : nil,
                cliState: resolved.state
            )
        }

        let text: String
        do {
            text = try await run(["status"], timeout: 15)
        } catch {
            return ProviderStatus(
                cliPath: path, installed: true, loggedIn: false,
                detail: "Installed, but the background service is not answering.",
                advisory: mcpConfigured
                    ? "MCP is configured but not answering. Check ExpressVPN’s MCP settings or choose Use CLI in Housekeeping."
                    : Self.daemonAdvisory,
                appVersion: version, appPath: bundle?.path,
                cliState: mcpConfigured ? .verified : resolved.state
            )
        }

        let protoFallback = try? await run(["get", "protocol"], timeout: 10)
        let vpnIPRaw = try? await run(["get", "vpnip"], timeout: 8)
        return Self.parseStatusText(
            text,
            cliPath: path,
            protoFallback: protoFallback,
            vpnIPRaw: vpnIPRaw,
            transportTag: mcpConfigured ? "MCP" : nil,
            appVersion: version,
            appPath: bundle?.path,
            cliState: mcpConfigured ? .verified : resolved.state
        )
    }

    static func parseStatusText(
        _ rawText: String,
        cliPath: String?,
        protoFallback: String? = nil,
        vpnIPRaw: String? = nil,
        transportTag: String? = nil,
        appVersion: String? = nil,
        appPath: String? = nil,
        cliState: CLIResolutionState = .verified
    ) -> ProviderStatus {
        let text = CLIOutput.stripANSI(rawText).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return ProviderStatus(
                cliPath: cliPath, installed: true, loggedIn: false,
                detail: "ExpressVPN CLI returned empty status output.",
                advisory: "Open ExpressVPN and verify its background service is active.",
                appVersion: appVersion, appPath: appPath,
                cliState: .incompatible
            )
        }

        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let firstLine = lines.first { !$0.isEmpty } ?? ""
        let fields = CLIOutput.keyValuePairs(text)

        var location = fields["location"] ?? fields["region"]
        if location == nil, firstLine.lowercased().hasPrefix("connected to ") {
            let slug = String(firstLine.dropFirst("connected to ".count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !slug.isEmpty { location = slug }
        }

        let lowered = text.lowercased()
        let notActivated = lowered.contains("not activated") || lowered.contains("not logged in") || lowered.contains("sign in")
        let isNotConnected = firstLine.lowercased().contains("not connected")
        let tunnel: TunnelState = isNotConnected ? .disconnected : TunnelState.parse(firstLine)

        guard tunnel != .unknown || !fields.isEmpty || notActivated else {
            return ProviderStatus(
                cliPath: cliPath, installed: true, loggedIn: false,
                detail: "Unrecognized ExpressVPN CLI output (client update may have changed output format).",
                advisory: "ExpressVPN CLI returned an unexpected format. Press Refresh or update Housekeeper.",
                appVersion: appVersion, appPath: appPath,
                cliState: .incompatible
            )
        }

        let stateLabel: String
        switch tunnel {
        case .connected: stateLabel = "Connected"
        case .disconnected: stateLabel = "Disconnected"
        case .connecting: stateLabel = "Connecting"
        case .disconnecting: stateLabel = "Disconnecting"
        case .unknown: stateLabel = firstLine
        }

        let statusProto = fields["protocol in use"] ?? fields["protocol"]
        let rawProto = (statusProto?.isEmpty == false ? statusProto : protoFallback) ?? ""
        let vpnIP = CLIOutput.extractIPv4(vpnIPRaw)

        let detail = [transportTag, stateLabel, location, rawProto.isEmpty ? nil : rawProto.lowercased()]
            .compactMap { $0 }
            .joined(separator: " · ")

        return ProviderStatus(
            cliPath: cliPath,
            installed: true,
            loggedIn: !notActivated,
            detail: detail,
            tunnel: tunnel,
            publicIP: vpnIP,
            advisory: notActivated ? "Sign in inside the ExpressVPN app, then press Refresh." : nil,
            appVersion: appVersion,
            appPath: appPath,
            cliState: cliState
        )
    }

    func tunnelState() async -> TunnelState {
        if let text = try? await run(["get", "connectionstate"], timeout: 12) {
            return TunnelState.parse(text)
        }
        if let text = try? await run(["status"], timeout: 12),
           let first = text.split(separator: "\n").first {
            return TunnelState.parse(String(first))
        }
        return .unknown
    }

    func publicIP() async -> String? {
        guard let text = try? await run(["get", "vpnip"], timeout: 12) else { return nil }
        return CLIOutput.extractIPv4(text)
    }

    func protocolOptions() async -> [ProtocolOption] {
        let available = Self.cliPath() != nil || ExpressVPNMCPSettings.endpoint() != nil
        let availability: ProtocolAvailability = available ? .liveTunnel : .unavailable
        var list = Self.protocolSpecs.map {
            ProtocolOption(
                id: $0.id, title: $0.title, note: $0.note, ports: [],
                transport: $0.transport, availability: availability
            )
        }
        if ExpressVPNMCPSettings.endpoint() == nil, available,
           let help = try? await run(["--help"], timeout: 8) {
            var captureNext = false
            for raw in help.split(separator: "\n") {
                let line = raw.trimmingCharacters(in: .whitespaces).lowercased()
                if line.hasPrefix("- protocol ") {
                    captureNext = true
                    continue
                }
                if captureNext {
                    captureNext = false
                    if line.hasPrefix("values:") {
                        let vals = line.dropFirst("values:".count)
                            .split(whereSeparator: { $0 == "," || $0.isWhitespace })
                            .map(String.init)
                            .filter { !$0.isEmpty && $0 != "auto" && $0.allSatisfy({ $0.isLetter || $0.isNumber }) }
                        for v in vals where !list.contains(where: { $0.id == v }) {
                            let trans: RouteTransport = v.contains("tcp") ? .tcp : (v.contains("udp") || v.contains("wg") ? .udp : .unknown)
                            list.append(ProtocolOption(
                                id: v,
                                title: v == "amneziawg" ? "AmneziaWG" : v.capitalized,
                                note: "Protocol reported by your installed ExpressVPN client.",
                                ports: [],
                                transport: trans,
                                availability: availability
                            ))
                        }
                    }
                }
            }
        }
        return list
    }

    func loadLocations() async -> [VPNLocation] {
        await loadCatalog().locations
    }

    func loadCatalog() async -> CatalogLoadResult {
        if let live = try? await run(["get", "regions"], timeout: 20), !live.isEmpty {
            let parsed = Self.parseRegions(live)
            if !parsed.isEmpty {
                try? live.write(to: RoutePaths.cachedExpressRegions, atomically: true, encoding: .utf8)
                return CatalogLoadResult(locations: parsed, metadata: Self.buildMetadata(for: parsed, source: .liveCLI))
            }
        }
        if let cached = try? String(contentsOf: RoutePaths.cachedExpressRegions, encoding: .utf8), !cached.isEmpty {
            let parsed = Self.parseRegions(cached)
            if !parsed.isEmpty {
                let staleNote = "Cached from last ExpressVPN CLI sync (live list unavailable)"
                return CatalogLoadResult(
                    locations: parsed,
                    metadata: Self.buildMetadata(for: parsed, source: .refreshedCache, note: staleNote, degradedReason: staleNote)
                )
            }
        }
        return CatalogLoadResult(
            locations: [],
            metadata: CatalogMetadata(
                source: .unavailable,
                loadedAt: Date(),
                totalServers: 0,
                standardServers: 0,
                staticServers: 0,
                cityCount: 0,
                countryCount: 0,
                note: "Open ExpressVPN so expressvpnctl can export its live region list.",
                state: .failed("ExpressVPN catalog unavailable — open ExpressVPN so expressvpnctl can export regions.")
            )
        )
    }

    static func parseRegions(_ rawText: String) -> [VPNLocation] {
        var seen = Set<String>()
        var out: [VPNLocation] = []
        for raw in rawText.split(separator: "\n") {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            // ExpressVPN region lines are single lowercase slug tokens (e.g. "germany-frankfurt-1", "usa-st.-louis", "india-(via-uk)").
            // Reject multi-word error/usage prose lines so daemon errors never become fake servers.
            let tokens = trimmed.split(whereSeparator: { $0.isWhitespace })
            guard tokens.count == 1 else { continue }
            let slug = String(tokens[0])
            let lowered = slug.lowercased()
            guard !slug.isEmpty,
                  lowered != "smart",
                  !slug.contains(":"),
                  let first = lowered.first, first.isLetter && first.isASCII,
                  lowered.allSatisfy({ ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "-" || $0 == "." || $0 == "(" || $0 == ")" }),
                  seen.insert(lowered).inserted else { continue }
            out.append(Self.describe(region: slug))
        }
        return VPNLocation.normalizeCatalog(out)
    }

    static func describe(region: String) -> VPNLocation {
        let original = region.trimmingCharacters(in: .whitespacesAndNewlines)
        var slug = original.lowercased()
        var suffix = ""

        if slug.hasPrefix("gaming-") {
            let label = prettyPlace(slug)
            return VPNLocation(
                id: original, city: label, node: original,
                country: "Special Regions", countryCode: "", continent: "",
                isPremium: false, connectIdentifier: original, serverType: "special"
            )
        }

        if let dash = slug.lastIndex(of: "-") {
            let tail = slug[slug.index(after: dash)...]
            if !tail.isEmpty, tail.allSatisfy({ $0.isNumber }) {
                suffix = String(tail)
                slug = String(slug[slug.startIndex..<dash])
            }
        }

        if let match = longestCountryMatch(in: slug) {
            let rest = String(slug.dropFirst(match.slug.count))
                .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            let isVirtual = rest.contains("(via-") || rest.contains("via-")
            let cityName = rest.isEmpty ? match.name : prettyPlace(rest)
            let nodeLabel = !suffix.isEmpty ? "\(cityName) #\(suffix) (\(original))" : original

            return VPNLocation(
                id: original, city: cityName, node: nodeLabel,
                country: match.name, countryCode: match.code, continent: "",
                isPremium: false, connectIdentifier: original,
                serverType: isVirtual ? "virtual" : "standard"
            )
        }

        let parts = slug.split(separator: "-").map(String.init)
        let country = prettyPlace(parts.first ?? slug)
        let restCity = prettyPlace(parts.dropFirst().joined(separator: " "))
        return VPNLocation(
            id: original, city: restCity.isEmpty ? country : restCity, node: original,
            country: country, countryCode: "", continent: "",
            isPremium: false, connectIdentifier: original, serverType: "standard"
        )
    }

    private struct CountryMatch {
        let slug: String
        let name: String
        let code: String
    }

    private static let countryIndex: [CountryMatch] = {
        var out: [CountryMatch] = []
        var seenSlugs = Set<String>()
        let english = Locale(identifier: "en_US")

        func add(_ slug: String, _ name: String, _ code: String) {
            guard !slug.isEmpty, seenSlugs.insert(slug).inserted else { return }
            out.append(CountryMatch(slug: slug, name: name, code: code))
        }

        let aliases: [(slug: String, name: String, code: String)] = [
            ("usa", "United States", "US"),
            ("united-states", "United States", "US"),
            ("uk", "United Kingdom", "GB"),
            ("united-kingdom", "United Kingdom", "GB"),
            ("turkey", "Turkey", "TR"),
            ("turkiye", "Turkey", "TR"),
            ("czech-republic", "Czech Republic", "CZ"),
            ("czechia", "Czech Republic", "CZ"),
            ("bosnia-and-herzegovina", "Bosnia and Herzegovina", "BA"),
            ("trinidad-and-tobago", "Trinidad and Tobago", "TT"),
            ("saint-lucia", "Saint Lucia", "LC"),
            ("st-lucia", "Saint Lucia", "LC"),
            ("china", "China", "CN"),
            ("macau", "Macau", "MO"),
            ("macao", "Macau", "MO"),
            ("myanmar", "Myanmar", "MM"),
            ("south-korea", "South Korea", "KR"),
            ("north-macedonia", "North Macedonia", "MK"),
            ("isle-of-man", "Isle of Man", "IM"),
            ("hong-kong", "Hong Kong", "HK"),
            ("united-arab-emirates", "United Arab Emirates", "AE"),
            ("russia", "Russia", "RU"),
            ("vietnam", "Vietnam", "VN"),
            ("taiwan", "Taiwan", "TW"),
            ("moldova", "Moldova", "MD"),
            ("bolivia", "Bolivia", "BO"),
            ("venezuela", "Venezuela", "VE"),
            ("tanzania", "Tanzania", "TZ"),
            ("syria", "Syria", "SY"),
            ("iran", "Iran", "IR"),
            ("laos", "Laos", "LA"),
            ("brunei", "Brunei", "BN"),
        ]
        for a in aliases { add(a.slug, a.name, a.code) }

        for region in Locale.Region.isoRegions {
            let code = region.identifier
            guard code.count == 2,
                  let name = english.localizedString(forRegionCode: code),
                  !name.isEmpty
            else { continue }
            let cleanName = name.replacingOccurrences(of: " & ", with: " and ")
            add(slugify(name), cleanName, code)
            add(slugify(cleanName), cleanName, code)
        }

        return out.sorted { $0.slug.count > $1.slug.count }
    }()

    private static func longestCountryMatch(in slug: String) -> CountryMatch? {
        for candidate in countryIndex {
            if slug == candidate.slug { return candidate }
            if slug.hasPrefix(candidate.slug + "-") { return candidate }
        }
        return nil
    }

    private static func slugify(_ name: String) -> String {
        name.lowercased()
            .replacingOccurrences(of: " & ", with: "-and-")
            .replacingOccurrences(of: " ", with: "-")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: ".", with: "")
            .replacingOccurrences(of: "(", with: "")
            .replacingOccurrences(of: ")", with: "")
            .replacingOccurrences(of: ",", with: "")
    }

    private static func prettyPlace(_ slug: String) -> String {
        guard !slug.isEmpty else { return "" }
        let cleaned = slug.replacingOccurrences(of: "-", with: " ")
        return cleaned.split(separator: " ")
            .map { token -> String in
                let s = String(token)
                let low = s.lowercased()
                if low == "uk" || low == "uk)" { return s.uppercased() }
                if low == "dc" || low == "us" { return s.uppercased() }
                if low == "(via" { return "(via" }
                if s.hasPrefix("(") && s.count > 1 {
                    return "(" + s.dropFirst().prefix(1).uppercased() + s.dropFirst(2)
                }
                return s.prefix(1).uppercased() + s.dropFirst()
            }
            .joined(separator: " ")
    }

    func prepare(_ target: RouteTarget) async throws {
        _ = try await run(["set", "protocol", target.proto], timeout: 20)
    }

    func beginConnect(_ target: RouteTarget) async throws {
        let text = try await run(["connect", target.identifier], timeout: 30)
        let lowered = text.lowercased()
        if lowered.contains("error") || lowered.contains("failed") || CLIOutput.isAuthUnavailableError(text) {
            throw RouteProcessError.launchFailed(
                text.split(separator: "\n").first.map(String.init) ?? "Connect was refused."
            )
        }
    }

    func disconnect() async {
        _ = try? await run(["disconnect"], timeout: 25)
    }
}
