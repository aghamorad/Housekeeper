import AppKit
import Foundation
import Darwin

// MARK: - Update-Resilient Client Discovery

/// Locates installed macOS VPN apps, CLIs, versions, and bundled resources
/// dynamically via LaunchServices, `/Applications`, `~/Applications`, bundle
/// traversal, and `PATH` — so client updates that move a binary between
/// `MacOS/`, `Helpers/`, or `Resources/`, rename an `.app`, or break a
/// `/usr/local/bin` symlink never break Route Sweep.
enum VPNClientLocator {

    static func findApp(bundleIDs: [String], appNames: [String]) -> URL? {
        let fm = FileManager.default

        // 1. LaunchServices bundle ID lookup (survives moves and renames).
        for bundleID in bundleIDs {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
               fm.fileExists(atPath: url.path) {
                return url
            }
        }

        // 2. Standard install roots.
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

        // 3. Case-insensitive scan for renamed/versioned bundles (e.g. "Windscribe 2.app").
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

    /// Searches inside the app bundle first (`MacOS`, `Helpers`, `Resources`,
    /// `SharedSupport`) using exact and fuzzy executable names, then falls back
    /// to `PATH` and standard Homebrew/local bin folders.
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

    /// Finds a data resource inside an app bundle even if an app update moves
    /// it into a nested `.bundle` or subfolder under `Contents/Resources`.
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
}

/// One VPN client, driven through its own CLI or direct server endpoint probe.
///
/// The route engine knows nothing about Windscribe, Surfshark, or ExpressVPN
/// beyond this interface, so a new provider is a conforming type plus one line
/// in `ProviderRegistry.all` — nothing in the engine or the UI changes.
protocol VPNProvider: Sendable {

    var kind: ProviderKind { get }
    var displayName: String { get }

    /// True when testing routes drives a live OS tunnel (Windscribe, ExpressVPN).
    /// False when the provider tests server endpoints directly (Surfshark),
    /// leaving the user's active VPN completely untouched.
    var managesSystemTunnel: Bool { get }

    /// Is the client present, is the account signed in, what is the tunnel doing.
    func probeStatus() async -> ProviderStatus

    /// The server list this provider can be tested against.
    func loadLocations() async -> [VPNLocation]

    /// Protocols the client will actually accept, with whatever ports it
    /// reports for them. Empty `ports` means the provider has no port axis.
    func protocolOptions() async -> [ProtocolOption]

    /// Anything that must be set before a connect lands — ExpressVPN has to
    /// have its protocol chosen, Windscribe takes it inline.
    func prepare(_ target: RouteTarget) async throws

    /// Issue the connect. Must return promptly rather than block until the
    /// tunnel is up, so the engine can time the transition itself.
    func beginConnect(_ target: RouteTarget) async throws

    func disconnect() async
    func tunnelState() async -> TunnelState

    /// Direct non-destructive endpoint probe for providers whose Mac client
    /// does not expose a CLI location/protocol switcher (e.g. Surfshark).
    func probeDirectRoute(
        _ target: RouteTarget,
        options: RouteOptions,
        probeHost: String,
        probeURL: String
    ) async -> RouteResult?

    /// The address the world sees. Differs from the plain address when the
    /// tunnel is really carrying traffic.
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
}

enum ProviderRegistry {
    static let all: [any VPNProvider] = [
        WindscribeProvider(),
        SurfsharkProvider(),
        ExpressVPNProvider(),
    ]

    static func provider(for kind: ProviderKind) -> any VPNProvider {
        all.first { $0.kind == kind } ?? WindscribeProvider()
    }
}

// MARK: - Shared CLI output handling

enum CLIOutput {

    /// Strip ANSI colour/cursor escape codes from CLI output.
    static func stripANSI(_ text: String) -> String {
        text.replacingOccurrences(
            of: #"\u{001B}\[[0-9;]*[A-Za-z]"#,
            with: "",
            options: .regularExpression
        )
    }

    /// Windscribe writes a JSON log record per line ahead of the real payload.
    /// The payload is *also* embedded inside those records, escaped, so the
    /// cleanest way to read it is to drop log-only JSON lines and keep the rest.
    static func stripLogLines(_ text: String) -> String {
        let clean = stripANSI(text)
        let lines = clean.split(separator: "\n", omittingEmptySubsequences: false)
        let nonJSON = lines.filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("{") }
        let joined = nonJSON.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        // If the entire response *was* a single JSON object (e.g. a future CLI
        // that outputs JSON natively), keep it intact for keyValuePairs to read.
        return joined.isEmpty ? clean.trimmingCharacters(in: .whitespacesAndNewlines) : joined
    }

    /// Pull `Key: value` pairs out of either prose status blocks or a flat JSON
    /// object, case-insensitively.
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

    /// Extract the first valid IPv4 literal (e.g. `"213.195.12.13 (public)"` → `"213.195.12.13"`).
    static func extractIPv4(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        guard let range = text.range(
            of: #"\b(?:(?:25[0-5]|2[0-4]\d|[01]?\d\d?)\.){3}(?:25[0-5]|2[0-4]\d|[01]?\d\d?)\b"#,
            options: .regularExpression
        ) else { return nil }
        return String(text[range])
    }

    /// `"443, 587, 21"` → `[443, 587, 21]`
    static func parseIntList(_ text: String) -> [Int] {
        text.split(whereSeparator: { !$0.isNumber })
            .compactMap { Int($0) }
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

    /// Ports to offer if the client cannot be asked. Mirrors what
    /// `windscribe-cli ports <protocol>` returns on v2.24–2.25.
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
        "wireguard": "Fastest, and the least overhead of the protocols offered.",
        "ikev2": "Fixed on port 500, so the port cannot be changed.",
        "udp": "OpenVPN over UDP. Quick and light, but UDP is not always carried.",
        "tcp": "OpenVPN over TCP. Slower, but more widely carried than UDP.",
        "stealth": "A TCP-based protocol with extra encapsulation.",
        "wstunnel": "The tunnel carried inside a WebSocket, over port 443.",
    ]

    // MARK: - Locating the client

    static func appURL() -> URL? {
        VPNClientLocator.findApp(bundleIDs: bundleIDs, appNames: ["Windscribe"])
    }

    static func cliPath() -> String? {
        VPNClientLocator.findCLI(
            in: appURL(),
            exactNames: ["windscribe-cli"],
            fuzzySubstrings: ["windscribe", "cli"]
        )
    }

    private func requireCLI() throws -> String {
        guard let path = Self.cliPath() else {
            throw RouteProcessError.launchFailed(
                "windscribe-cli not found. Install or reopen the Windscribe client for macOS."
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

    // MARK: - Status

    func probeStatus() async -> ProviderStatus {
        let bundle = Self.appURL()
        let version = VPNClientLocator.appVersion(at: bundle)
        guard let path = Self.cliPath() else {
            if let bundle {
                return ProviderStatus(
                    cliPath: nil, installed: true, loggedIn: false,
                    detail: "Windscribe app detected, but CLI helper was not found inside it.",
                    advisory: "Open Windscribe once or reinstall it if a recent update moved windscribe-cli.",
                    appVersion: version, appPath: bundle.path
                )
            }
            return .unavailable
        }

        let text: String
        do {
            text = try await run(["status"], timeout: 15)
        } catch {
            return ProviderStatus(
                cliPath: path, installed: true, loggedIn: false,
                detail: "Installed, but the Windscribe app is not responding.",
                advisory: "Open the Windscribe app and sign in, then press Refresh.",
                appVersion: version, appPath: bundle?.path
            )
        }

        let fields = CLIOutput.keyValuePairs(text)
        let login = fields["login"] ?? fields["login state"] ?? fields["account"] ?? fields["auth"] ?? ""
        let connect = fields["connection"] ?? fields["connect state"] ?? fields["status"] ?? fields["state"] ?? "Disconnected"
        let internet = fields["internet"] ?? fields["internet connectivity"] ?? fields["network"] ?? ""
        let rawIP = fields["ip"] ?? fields["public ip"] ?? fields["vpn ip"] ?? fields["external ip"]
        let ip = CLIOutput.extractIPv4(rawIP)

        let loweredLogin = login.lowercased()
        let loweredText = text.lowercased()
        let isLoggingIn = loweredLogin.contains("logging in")
        let isLoggedIn = !isLoggingIn && (
            loweredLogin.contains("logged in")
            || loweredLogin.contains("signed in")
            || loweredLogin == "true"
            || (loweredText.contains("logged in") && !loweredText.contains("not logged in"))
        )

        var detailParts: [String] = []
        if isLoggingIn {
            detailParts.append("Signing in")
        } else {
            detailParts.append(connect)
        }
        if !internet.isEmpty && internet.lowercased() != "available" {
            detailParts.append("Internet: \(internet)")
        }

        let advisory: String? = isLoggedIn
            ? nil
            : (isLoggingIn
               ? "Windscribe is still signing in. Finish signing in inside the Windscribe app, then press Refresh."
               : "Sign in inside the Windscribe app to test live Windscribe tunnels.")

        return ProviderStatus(
            cliPath: path,
            installed: true,
            loggedIn: isLoggedIn,
            detail: detailParts.joined(separator: " · "),
            tunnel: TunnelState.parse(connect),
            publicIP: ip,
            advisory: advisory,
            appVersion: version,
            appPath: bundle?.path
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

    // MARK: - Protocols

    func protocolOptions() async -> [ProtocolOption] {
        let available = Self.cliPath() != nil

        // Discover any newly added CLI protocols from `windscribe-cli ports --help`
        // so Windscribe updates that introduce protocols keep working automatically.
        var order = Self.protocolOrder
        if available, let help = try? await run(["ports", "--help"], timeout: 8) {
            for raw in help.split(separator: "\n") {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.lowercased().hasPrefix("protocol ") {
                    let rest = line.dropFirst("protocol".count)
                    let tokens = rest
                        .lowercased()
                        .split(whereSeparator: { $0 == "," || $0.isWhitespace })
                        .map(String.init)
                        .filter { !$0.isEmpty && $0.allSatisfy({ $0.isLetter || $0.isNumber }) }
                    for token in tokens where !order.contains(token) {
                        order.append(token)
                    }
                }
            }
        }

        var options: [ProtocolOption] = []
        for proto in order {
            var ports = Self.fallbackPorts[proto] ?? []
            if available, let text = try? await run(["ports", proto], timeout: 10) {
                let live = CLIOutput.parseIntList(text)
                if !live.isEmpty { ports = live }
            }
            options.append(ProtocolOption(
                id: proto,
                title: Self.prettyName(proto),
                note: Self.protocolNotes[proto] ?? "Protocol reported directly by your installed Windscribe client.",
                ports: ports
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

    // MARK: - Locations

    /// Prefers the rich `WebsiteStatus` JSON (carries exact ISO country codes
    /// and continents), then falls back to Windscribe's live `windscribe-cli
    /// locations` command (added/restored in Windscribe 2.25+) so an API
    /// schema change never leaves the picker empty.
    func loadLocations() async -> [VPNLocation] {
        if FileManager.default.fileExists(atPath: RoutePaths.cachedLocations.path) {
            let locs = Self.parseLocations(at: RoutePaths.cachedLocations)
            if !locs.isEmpty { return locs }
        }
        if let file = RoutePaths.bundledLocations {
            let locs = Self.parseLocations(at: file)
            if !locs.isEmpty {
                try? FileManager.default.copyItem(at: file, to: RoutePaths.cachedLocations)
                return locs
            }
        }
        if let cliLocs = await Self.loadLocationsFromCLI(), !cliLocs.isEmpty {
            return cliLocs
        }
        if let count = try? await Self.refreshLocations(), count > 0 {
            return Self.parseLocations(at: RoutePaths.cachedLocations)
        }
        return []
    }

    /// Parses live `windscribe-cli locations` output (v2.25+), e.g.:
    /// `US Central - Atlanta - Magic City (10 Gbps)`
    /// `Germany - Frankfurt - Castle (10 Gbps)`
    static func loadLocationsFromCLI() async -> [VPNLocation]? {
        guard let cli = cliPath(),
              let output = try? await RouteProcess.run(cli, ["locations"], timeout: 12),
              !output.timedOut else {
            return nil
        }
        let cleaned = CLIOutput.stripLogLines(output.stdout)
        var out: [VPNLocation] = []
        for raw in cleaned.split(separator: "\n") {
            var line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let low = line.lowercased()
            if low.hasPrefix("best location") || low.hasPrefix("error") || low.hasPrefix("usage") {
                continue
            }
            // Strip trailing bandwidth tag like `(10 Gbps)`
            if let paren = line.range(of: #"\s*\([^)]*\)\s*$"#, options: .regularExpression) {
                line = String(line[..<paren.lowerBound]).trimmingCharacters(in: .whitespaces)
            }
            let parts = line.components(separatedBy: " - ")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard parts.count >= 2 else { continue }

            let rawCountry = parts[0]
            let country: String
            let code: String
            if rawCountry.hasPrefix("US ") || rawCountry == "US" {
                country = "United States"; code = "US"
            } else if rawCountry.hasPrefix("Canada") {
                country = "Canada"; code = "CA"
            } else if rawCountry == "UK" || rawCountry == "United Kingdom" {
                country = "United Kingdom"; code = "GB"
            } else {
                country = rawCountry
                code = ""
            }
            let city = parts[1]
            let node = parts.count >= 3 ? parts.dropFirst(2).joined(separator: " - ") : ""
            out.append(VPNLocation(
                id: "cli|\(country)|\(city)|\(node)",
                city: city,
                node: node,
                country: country,
                countryCode: code,
                continent: "",
                isPremium: false
            ))
        }
        return out.isEmpty ? nil : out.sorted { ($0.country, $0.city, $0.node) < ($1.country, $1.city, $1.node) }
    }

    static func parseLocations(at url: URL) -> [VPNLocation] {
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataBlock = root["data"] as? [String: Any],
              let locations = dataBlock["locations"] as? [String: Any]
        else { return [] }

        var out: [VPNLocation] = []
        for (_, entry) in locations {
            guard let entry = entry as? [String: Any] else { continue }
            let country = (entry["name"] as? String)?.trimmingCharacters(in: .whitespaces) ?? "Unknown"
            let continent = (entry["continent"] as? String) ?? ""
            let code = (entry["country_code"] as? String) ?? ""

            for pop in (entry["pops"] as? [[String: Any]]) ?? [] {
                // Status 1 is the only value the app itself treats as usable.
                if let status = pop["status"] as? Int, status != 1 { continue }
                let raw = (pop["name"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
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

                out.append(VPNLocation(
                    id: "\(code)|\(city)|\(node)",
                    city: city,
                    node: node,
                    country: country,
                    countryCode: code,
                    continent: continent,
                    isPremium: (pop["is_premium"] as? Int ?? 0) == 1
                ))
            }
        }

        return out.sorted {
            ($0.country, $0.city, $0.node) < ($1.country, $1.city, $1.node)
        }
    }

    /// Pull a fresh server list from Windscribe's public status endpoint.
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

        // Validate before overwriting: a captive portal or a poisoned DNS
        // answer returns 200 with something that is not a location list.
        guard let data = output.stdout.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let block = root["data"] as? [String: Any],
              block["locations"] is [String: Any]
        else {
            throw RouteProcessError.launchFailed(
                "The endpoint did not return a server list — the response may have been redirected."
            )
        }

        try data.write(to: RoutePaths.cachedLocations, options: .atomic)
        return parseLocations(at: RoutePaths.cachedLocations).count
    }

    // MARK: - Connecting

    func beginConnect(_ target: RouteTarget) async throws {
        let route = target.port.map { "\(target.proto):\($0)" } ?? target.proto
        // -n returns as soon as the request is accepted, so the engine owns
        // the deadline and can time the transition itself. If a future
        // Windscribe CLI update removes `-n`, fall back cleanly without `-n`.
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

    /// Windscribe answers a rejected connect in prose rather than an exit
    /// code, so the text has to be inspected.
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

/// Surfshark's macOS client does not expose a CLI or AppleScript interface to
/// switch server locations or protocols, and calling `scutil --nc start` on its
/// PacketTunnel system extension ignores target locations and hangs indefinitely.
///
/// Instead, `SurfsharkProvider` performs fast, non-destructive direct endpoint
/// reachability and latency probes (DNS resolution, non-blocking POSIX TCP port
/// handshake timing, and ICMP RTT/jitter/loss) against Surfshark's real cluster
/// hostnames (`clusters.json`). It never hijacks or disconnects the user's
/// active VPN, cancels instantaneously, and ranks the fastest reachable servers
/// to select inside the Surfshark app.
struct SurfsharkProvider: VPNProvider {

    let kind: ProviderKind = .surfshark
    let displayName = "Surfshark"
    let managesSystemTunnel = false

    private static let protocols: [(id: String, title: String, note: String)] = [
        ("dausos", "Dausos (TLS 443 · Post-Quantum)",
         "Surfshark's post-quantum protocol. Probes TCP port 443 (Dausos TLS 1.3 control channel) plus live ping/jitter without touching your current VPN."),
        ("wireguard", "WireGuard",
         "Tests Surfshark server reachability, port 443/51820 readiness, and live ping/jitter without touching your current VPN."),
        ("openvpntcp", "OpenVPN TCP (1443/443)",
         "Tests direct TCP handshake reachability on Surfshark's OpenVPN TCP port 1443 (with 443 fallback) — ideal for restricted networks."),
        ("openvpnudp", "OpenVPN UDP (1194)",
         "Tests DNS resolution, ICMP latency/packet loss, and UDP reachability to each Surfshark server."),
    ]

    private static let bundleIDs = [
        "com.surfshark.vpnclient.macos.direct",
        "com.surfshark.vpnclient.macos",
        "com.surfshark.vpnclient",
    ]

    private static let appClustersPath = "/Applications/Surfshark.app/Contents/Resources/clusters.json"

    // MARK: - Locating the client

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

    // MARK: - Status

    func probeStatus() async -> ProviderStatus {
        let bundle = Self.appURL()
        let version = VPNClientLocator.appVersion(at: bundle)
        let appInstalled = bundle != nil || Self.cliPath() != nil
        let tunnel = await tunnelState()

        let detail: String
        if !appInstalled {
            detail = "App not found · Direct server check still works"
        } else if tunnel == .connected {
            detail = "Connected · Direct check (keeps active VPN)"
        } else {
            detail = "Detected · Direct check (keeps active VPN)"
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
            appPath: bundle?.path
        )
    }

    func tunnelState() async -> TunnelState {
        // Read-only inspection of all configured Surfshark macOS VPN services
        // (covers WireGuard, Dausos, OpenVPN, IKEv2 without hardcoding one name).
        guard let output = try? await RouteProcess.run("/usr/sbin/scutil", ["--nc", "list"], timeout: 4) else {
            return .disconnected
        }
        var sawSurfshark = false
        for raw in output.stdout.split(separator: "\n") {
            let line = raw.lowercased()
            guard line.contains("surfshark") else { continue }
            sawSurfshark = true
            if line.contains("(connected)") { return .connected }
            if line.contains("(connecting)") { return .connecting }
            if line.contains("(disconnecting)") { return .disconnecting }
        }
        return sawSurfshark ? .disconnected : .disconnected
    }

    // MARK: - Protocols

    func protocolOptions() async -> [ProtocolOption] {
        Self.protocols.map {
            ProtocolOption(id: $0.id, title: $0.title, note: $0.note, ports: [])
        }
    }

    // MARK: - Locations

    func loadLocations() async -> [VPNLocation] {
        // 1. Prefer user-refreshed cache when present and non-empty.
        if FileManager.default.fileExists(atPath: RoutePaths.cachedSurfsharkLocations.path) {
            let locs = Self.parseClusters(at: RoutePaths.cachedSurfsharkLocations)
            if !locs.isEmpty { return locs }
        }
        // 2. Prefer live clusters.json from the installed Surfshark.app bundle
        //    (located dynamically even if an update moves it).
        if let appClustersURL = Self.appClustersURL() {
            let locs = Self.parseClusters(at: appClustersURL)
            if !locs.isEmpty { return locs }
        }
        // 3. Fall back to Housekeeper's bundled Surfshark cluster snapshot.
        if let file = RoutePaths.bundledSurfsharkLocations {
            let locs = Self.parseClusters(at: file)
            if !locs.isEmpty {
                try? FileManager.default.copyItem(at: file, to: RoutePaths.cachedSurfsharkLocations)
                return locs
            }
        }
        return []
    }

    static func refreshLocations() async throws -> Int {
        if let curl = RouteProcess.which("/usr/bin/curl") ?? RouteProcess.which("curl") {
            let output = try? await RouteProcess.run(
                curl,
                ["-sS", "--max-time", "12", "--compressed",
                 "-A", "Housekeeping/1.0", "https://api.surfshark.com/v4/server/clusters/all"],
                timeout: 15
            )
            if let out = output, !out.timedOut,
               let data = out.stdout.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
               !json.isEmpty {
                try data.write(to: RoutePaths.cachedSurfsharkLocations, options: .atomic)
                return parseClusters(at: RoutePaths.cachedSurfsharkLocations).count
            }
        }

        // Offline / blocked fallback: re-sync from installed Surfshark.app bundle.
        if let appURL = appClustersURL(),
           let data = try? Data(contentsOf: appURL),
           !parseClusters(at: appURL).isEmpty {
            try? data.write(to: RoutePaths.cachedSurfsharkLocations, options: .atomic)
            return parseClusters(at: appURL).count
        }

        let bundled = await SurfsharkProvider().loadLocations()
        return bundled.count
    }

    static func parseClusters(at url: URL) -> [VPNLocation] {
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }

        var out: [VPNLocation] = []
        for cluster in json {
            let country = ((cluster["country"] ?? cluster["countryName"]) as? String)?
                .trimmingCharacters(in: .whitespaces) ?? "Unknown"
            let countryCode = ((cluster["countryCode"] ?? cluster["code"]) as? String)?
                .trimmingCharacters(in: .whitespaces) ?? ""
            let location = ((cluster["location"] ?? cluster["city"]) as? String)?
                .trimmingCharacters(in: .whitespaces) ?? ""
            let connectionName = ((cluster["connectionName"] ?? cluster["hostname"] ?? cluster["host"] ?? cluster["domain"]) as? String)?
                .trimmingCharacters(in: .whitespaces) ?? ""
            let region = (cluster["region"] as? String) ?? ""

            guard !country.isEmpty, !connectionName.isEmpty else { continue }

            out.append(VPNLocation(
                id: connectionName,
                city: location.isEmpty ? connectionName : location,
                node: connectionName,
                country: country,
                countryCode: countryCode,
                continent: region,
                isPremium: false
            ))
        }

        return out.sorted {
            ($0.country, $0.city, $0.node) < ($1.country, $1.city, $1.node)
        }
    }

    // MARK: - Direct Non-Destructive Route Probing

    func probeDirectRoute(
        _ target: RouteTarget,
        options: RouteOptions,
        probeHost: String,
        probeURL: String
    ) async -> RouteResult? {
        var result = RouteResult(target: target)
        let hostname = target.location.node.contains(".")
            ? target.location.node
            : target.identifier
        guard hostname.contains(".") else {
            result.failureReason = "Missing Surfshark server hostname for \(target.location.city)"
            return result
        }
        if Task.isCancelled {
            result.failureReason = "Cancelled"
            return result
        }

        let probeTimeout = min(max(options.connectTimeout, 2.5), 4.5)

        // 1. Resolve cluster hostname to IPv4 with a hard deadline so DNS never stalls.
        guard let ip = await Self.resolveIPv4(host: hostname, timeout: min(probeTimeout, 3.5)) else {
            result.failureReason = Task.isCancelled ? "Cancelled" : "DNS did not resolve \(hostname)"
            return result
        }
        result.exitIP = ip
        result.exitCountry = target.location.countryCode.isEmpty ? nil : target.location.countryCode
        if Task.isCancelled {
            result.failureReason = "Cancelled"
            return result
        }

        // 2. Protocol-specific non-blocking TCP port handshake check.
        let tcpPorts: [UInt16]
        switch target.proto {
        case "dausos":
            tcpPorts = [443]
        case "openvpntcp":
            tcpPorts = [1443, 443]
        case "wireguard":
            tcpPorts = [443, 1443]
        default:
            tcpPorts = [443, 1443]
        }

        var tcpSeconds: Double? = nil
        for port in tcpPorts {
            if Task.isCancelled {
                result.failureReason = "Cancelled"
                return result
            }
            if let elapsed = await Self.tcpConnectSeconds(ip: ip, port: port, timeout: min(probeTimeout, 3.0)) {
                tcpSeconds = elapsed
                break
            }
        }
        if Task.isCancelled {
            result.failureReason = "Cancelled"
            return result
        }

        // 3. Fast ICMP ping for RTT, jitter, and packet loss.
        let pingCount = max(2, min(options.pingCount, 4))
        let ping = await RouteProbes.ping(host: ip, count: pingCount, timeout: min(probeTimeout, 4.0))
        if Task.isCancelled {
            result.failureReason = "Cancelled"
            return result
        }

        if let ping, ping.received > 0 {
            result.pingMs = ping.avgMs
            result.jitterMs = ping.stddevMs
            result.packetLoss = ping.loss
        }

        switch target.proto {
        case "dausos":
            if let tcp = tcpSeconds {
                result.connectSeconds = tcp
                result.fetchSeconds = tcp
                result.fetchSucceeded = true
                if result.pingMs == nil {
                    result.pingMs = tcp * 1000.0
                    result.packetLoss = 0
                }
            } else {
                result.failureReason = "TCP port 443 (Dausos control channel) unreachable or filtered on \(hostname)"
            }

        case "openvpntcp":
            if let tcp = tcpSeconds {
                result.connectSeconds = tcp
                result.fetchSeconds = tcp
                result.fetchSucceeded = true
                if result.pingMs == nil {
                    result.pingMs = tcp * 1000.0
                    result.packetLoss = 0
                }
            } else {
                result.failureReason = "TCP ports 1443/443 unreachable or filtered on \(hostname)"
            }

        case "wireguard":
            if let tcp = tcpSeconds {
                result.connectSeconds = tcp
                result.fetchSeconds = tcp
                result.fetchSucceeded = true
                if result.pingMs == nil {
                    result.pingMs = tcp * 1000.0
                    result.packetLoss = 0
                }
            } else if let ping, ping.received > 0 {
                result.connectSeconds = ping.avgMs / 1000.0
                result.fetchSeconds = ping.avgMs / 1000.0
                result.fetchSucceeded = true
            } else {
                result.failureReason = "Server unreachable (TCP & ping timed out on \(hostname))"
            }

        default: // openvpnudp
            if let ping, ping.received > 0 {
                result.connectSeconds = tcpSeconds ?? (ping.avgMs / 1000.0)
                result.fetchSeconds = tcpSeconds ?? (ping.avgMs / 1000.0)
                result.fetchSucceeded = true
            } else if let tcp = tcpSeconds {
                result.connectSeconds = tcp
                result.fetchSeconds = tcp
                result.pingMs = tcp * 1000.0
                result.packetLoss = 0
                result.fetchSucceeded = true
            } else {
                result.failureReason = "100% packet loss — \(hostname) unreachable"
            }
        }

        return result
    }

    /// Unused for Surfshark because `managesSystemTunnel` is `false`. Kept as
    /// strict no-ops so nothing can ever invoke `scutil --nc start/stop` and
    /// hang or disconnect the user's active VPN.
    func beginConnect(_ target: RouteTarget) async throws {}
    func disconnect() async {}

    // MARK: - Non-blocking POSIX network helpers

    private static func resolveIPv4(host: String, timeout: Double) async -> String? {
        final class ResumeOnce: @unchecked Sendable {
            private let lock = NSLock()
            private var done = false
            func tryClaim() -> Bool {
                lock.lock(); defer { lock.unlock() }
                if done { return false }
                done = true
                return true
            }
        }

        return await withCheckedContinuation { continuation in
            let gate = ResumeOnce()

            DispatchQueue.global(qos: .userInitiated).async {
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
                    continuation.resume(returning: ipString)
                }
            }

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
                if gate.tryClaim() {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    /// Non-blocking POSIX TCP handshake with hard `poll()` timeout so a
    /// blackholed IP can never hang past `timeout` seconds.
    private static func tcpConnectSeconds(ip: String, port: UInt16, timeout: Double) async -> Double? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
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

                var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                let timeoutMs = Int32(max(200, min(timeout * 1000.0, 5000.0)))
                let polled = poll(&pfd, 1, timeoutMs)
                guard polled > 0, (pfd.revents & Int16(POLLOUT)) != 0 else {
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
            }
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

    /// `auto` is deliberately absent. It picks a protocol per network, which
    /// makes the protocol column meaningless in a run.
    private static let protocols: [(id: String, title: String, note: String)] = [
        ("lightwayudp", "Lightway UDP",
         "ExpressVPN's own protocol. Fastest of the five, and the one it uses by default."),
        ("lightwaytcp", "Lightway TCP",
         "Same protocol carried over TCP — slower, but usable where UDP is not."),
        ("openvpnudp", "OpenVPN UDP", "The long-standing standard. Quick, and widely recognised."),
        ("openvpntcp", "OpenVPN TCP",
         "Port 443 TCP. Often the most widely carried of the five."),
        ("wireguard", "WireGuard", "Lean and fast."),
    ]

    // MARK: - Locating the client

    static func appURL() -> URL? {
        VPNClientLocator.findApp(bundleIDs: bundleIDs, appNames: ["ExpressVPN"])
    }

    static func cliPath() -> String? {
        VPNClientLocator.findCLI(
            in: appURL(),
            exactNames: ["expressvpnctl", "expressvpn"],
            fuzzySubstrings: ["expressvpn", "ctl"]
        )
    }

    private func requireCLI() throws -> String {
        guard let path = Self.cliPath() else {
            throw RouteProcessError.launchFailed(
                "expressvpnctl not found. Install or reopen the ExpressVPN client for macOS."
            )
        }
        return path
    }

    /// The CLI refuses to do anything unless the GUI client is running or
    /// background mode has been switched on, so it gets a longer leash.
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
            // Once MCP is selected, a rejected mutation must never be repeated
            // through another transport: it may already have reached the daemon.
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

    // MARK: - Status

    func probeStatus() async -> ProviderStatus {
        let bundle = Self.appURL()
        let version = VPNClientLocator.appVersion(at: bundle)
        let cli = Self.cliPath() ?? (ExpressVPNMCPSettings.endpoint() != nil ? "ExpressVPN MCP" : nil)
        guard let path = cli else {
            if let bundle {
                return ProviderStatus(
                    cliPath: nil, installed: true, loggedIn: false,
                    detail: "ExpressVPN app detected, but expressvpnctl was not found.",
                    advisory: "Open ExpressVPN once or update to the latest macOS release.",
                    appVersion: version, appPath: bundle.path
                )
            }
            return .unavailable
        }

        let text: String
        do {
            text = try await run(["status"], timeout: 15)
        } catch {
            return ProviderStatus(
                cliPath: path, installed: true, loggedIn: false,
                detail: "Installed, but the background service is not answering.",
                advisory: ExpressVPNMCPSettings.endpoint() != nil
                    ? "MCP is configured but not answering. Check ExpressVPN’s MCP settings or choose Use CLI in Housekeeping."
                    : Self.daemonAdvisory,
                appVersion: version, appPath: bundle?.path
            )
        }

        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let firstLine = lines.first { !$0.isEmpty } ?? "Unknown"
        let fields = CLIOutput.keyValuePairs(text)

        // ExpressVPN 14.x prints `Connected to usa-washington-dc` on line 1
        // and `Protocol in use: LightwayUdp` rather than `Location:`.
        var location = fields["location"] ?? fields["region"]
        if location == nil, firstLine.lowercased().hasPrefix("connected to ") {
            let slug = String(firstLine.dropFirst("connected to ".count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !slug.isEmpty { location = slug }
        }

        let stateLabel: String
        let tunnel = TunnelState.parse(firstLine)
        switch tunnel {
        case .connected: stateLabel = "Connected"
        case .disconnected: stateLabel = "Disconnected"
        case .connecting: stateLabel = "Connecting"
        case .disconnecting: stateLabel = "Disconnecting"
        case .unknown: stateLabel = firstLine
        }

        let statusProto = fields["protocol in use"] ?? fields["protocol"]
        let rawProto: String
        if let statusProto, !statusProto.isEmpty {
            rawProto = statusProto
        } else {
            rawProto = (try? await run(["get", "protocol"], timeout: 10)) ?? ""
        }

        let vpnIPRaw = try? await run(["get", "vpnip"], timeout: 8)
        let vpnIP = CLIOutput.extractIPv4(vpnIPRaw)

        let transport = ExpressVPNMCPSettings.endpoint() != nil ? "MCP" : nil
        let detail = [transport, stateLabel, location, rawProto.isEmpty ? nil : rawProto.lowercased()]
            .compactMap { $0 }
            .joined(separator: " · ")

        return ProviderStatus(
            cliPath: path,
            installed: true,
            // `status` does not report login, but a daemon that answers is a
            // daemon with an activated account behind it.
            loggedIn: true,
            detail: detail,
            tunnel: tunnel,
            publicIP: vpnIP,
            advisory: nil,
            appVersion: version,
            appPath: bundle?.path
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

    // MARK: - Protocols

    func protocolOptions() async -> [ProtocolOption] {
        var list = Self.protocols.map {
            ProtocolOption(id: $0.id, title: $0.title, note: $0.note, ports: [])
        }
        // Dynamically inspect `expressvpnctl --help` so any new protocol added
        // by a future ExpressVPN update (e.g. `amneziawg`) appears automatically.
        if ExpressVPNMCPSettings.endpoint() == nil,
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
                            list.append(ProtocolOption(
                                id: v,
                                title: v == "amneziawg" ? "AmneziaWG" : v.capitalized,
                                note: "Protocol reported by your installed ExpressVPN client.",
                                ports: []
                            ))
                        }
                    }
                }
            }
        }
        return list
    }

    // MARK: - Locations

    func loadLocations() async -> [VPNLocation] {
        let rawText: String
        if let live = try? await run(["get", "regions"], timeout: 20), !live.isEmpty {
            try? live.write(to: RoutePaths.cachedExpressRegions, atomically: true, encoding: .utf8)
            rawText = live
        } else if let cached = try? String(contentsOf: RoutePaths.cachedExpressRegions, encoding: .utf8), !cached.isEmpty {
            rawText = cached
        } else {
            return []
        }

        var seen = Set<String>()
        var out: [VPNLocation] = []
        for raw in rawText.split(separator: "\n") {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            // Tolerate future CLI versions that print extra columns after the slug.
            let slug = trimmed.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? trimmed
            guard !slug.isEmpty, slug.lowercased() != "smart", seen.insert(slug).inserted else { continue }
            out.append(Self.describe(region: slug))
        }
        return out.sorted { ($0.country, $0.city, $0.node) < ($1.country, $1.city, $1.node) }
    }

    /// ExpressVPN names regions as slugs — `germany-frankfurt-1`, `uk-london`,
    /// `isle-of-man`. Splitting on the first hyphen would make the country of
    /// `isle-of-man` come out as "Isle", so the country is resolved by longest
    /// match against the ISO region names Foundation already knows.
    static func describe(region: String) -> VPNLocation {
        var slug = region.lowercased()
        var suffix = ""

        // A trailing number distinguishes two nodes in the same city.
        if let dash = slug.lastIndex(of: "-") {
            let tail = slug[slug.index(after: dash)...]
            if !tail.isEmpty, tail.allSatisfy({ $0.isNumber }) {
                suffix = String(tail)
                slug = String(slug[slug.startIndex..<dash])
            }
        }

        if let match = longestCountryMatch(in: slug) {
            let rest = slug.dropFirst(match.slug.count)
                .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            let city = prettyPlace(rest)
            return VPNLocation(
                id: region,
                city: city.isEmpty ? (suffix.isEmpty ? "" : "Node #\(suffix)")
                                   : (suffix.isEmpty ? city : "\(city) #\(suffix)"),
                node: "",
                country: match.name,
                countryCode: match.code,
                continent: "",
                isPremium: false
            )
        }

        // Unknown slug: fall back to reading it as country-then-city.
        let parts = slug.split(separator: "-").map(String.init)
        let country = prettyPlace(parts.first ?? slug)
        let city = prettyPlace(parts.dropFirst().joined(separator: " "))
        return VPNLocation(
            id: region, city: city, node: "",
            country: country, countryCode: "", continent: "", isPremium: false
        )
    }

    private struct CountryMatch {
        let slug: String
        let name: String
        let code: String
    }

    /// Built once from Foundation's own region table, so it covers countries
    /// ExpressVPN has not added yet and never needs maintaining by hand.
    private static let countryIndex: [CountryMatch] = {
        var out: [CountryMatch] = []
        let english = Locale(identifier: "en_US")

        // ExpressVPN's own spellings that Foundation disagrees with.
        let aliases: [String: String] = [
            "usa": "US",
            "uk": "GB",
            "south-korea": "KR",
            "russia": "RU",
            "vietnam": "VN",
            "taiwan": "TW",
            "moldova": "MD",
            "bolivia": "BO",
            "venezuela": "VE",
            "tanzania": "TZ",
            "syria": "SY",
            "laos": "LA",
            "brunei": "BN",
        ]

        for region in Locale.Region.isoRegions {
            let code = region.identifier
            guard code.count == 2,
                  let name = english.localizedString(forRegionCode: code),
                  !name.isEmpty
            else { continue }
            out.append(CountryMatch(slug: slugify(name), name: name, code: code))
        }
        for (slug, code) in aliases {
            let name = english.localizedString(forRegionCode: code) ?? slug
            // The alias keeps the provider's own word, so the list reads the
            // way ExpressVPN writes it.
            let display = slug == "usa" ? "United States"
                        : slug == "uk" ? "United Kingdom"
                        : name
            out.append(CountryMatch(slug: slug, name: display, code: code))
        }

        // Longest slug first, so `south-korea` wins over a `south` prefix.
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
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }

    // MARK: - Connecting

    func prepare(_ target: RouteTarget) async throws {
        _ = try await run(["set", "protocol", target.proto], timeout: 20)
    }

    func beginConnect(_ target: RouteTarget) async throws {
        let text = try await run(["connect", target.identifier], timeout: 30)
        let lowered = text.lowercased()
        if lowered.contains("error") || lowered.contains("failed") {
            throw RouteProcessError.launchFailed(
                text.split(separator: "\n").first.map(String.init) ?? "Connect was refused."
            )
        }
    }

    func disconnect() async {
        _ = try? await run(["disconnect"], timeout: 25)
    }
}
