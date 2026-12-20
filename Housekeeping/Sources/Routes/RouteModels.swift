import Foundation

// MARK: - Providers

enum ProviderKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case windscribe
    case surfshark
    case expressvpn

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .windscribe: return "Windscribe"
        case .surfshark: return "Surfshark"
        case .expressvpn: return "ExpressVPN"
        }
    }

    var supportsPorts: Bool {
        switch self {
        case .windscribe: return true
        case .surfshark: return false
        case .expressvpn: return false
        }
    }
}

// MARK: - Locations

struct VPNLocation: Identifiable, Hashable, Codable, Sendable {
    /// Unique among the provider's locations, but not necessarily what the
    /// CLI wants to be handed — that is `connectID`.
    let id: String
    let city: String
    /// Datacenter / node nickname, when the provider distinguishes one.
    let node: String
    let country: String
    let countryCode: String
    let continent: String
    let isPremium: Bool

    var label: String {
        node.isEmpty ? city : "\(city) — \(node)"
    }

    /// What to pass the provider's CLI to pin *this* machine.
    var connectID: String { node.isEmpty ? city : node }

    /// What to pass to get any machine in this city.
    var cityConnectID: String { city }

    /// Two-letter code for a flag, when the provider supplies one.
    var flag: String? {
        guard countryCode.count == 2 else { return nil }
        let base: UInt32 = 0x1F1E6
        var scalars = String.UnicodeScalarView()
        for ch in countryCode.uppercased().unicodeScalars {
            guard let s = UnicodeScalar(base + ch.value - 65) else { return nil }
            scalars.append(s)
        }
        return String(scalars)
    }

    var region: VPNRegion {
        let c = country.lowercased()
        let cont = continent.lowercased()
        if ["turkey", "united arab emirates", "uae", "armenia", "georgia", "qatar", "bahrain", "kuwait", "oman", "saudi arabia", "israel", "jordan", "egypt", "cyprus"].contains(c) {
            return .middleEast
        }
        if cont.contains("europe") || cont == "eu" { return .europe }
        if cont.contains("america") || cont == "na" || cont == "sa" { return .americas }
        if cont.contains("asia") || cont.contains("oceania") || cont == "as" || cont == "oc" { return .asiaPacific }
        return .other
    }
}

enum VPNRegion: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case middleEast = "Middle East"
    case europe = "Europe"
    case americas = "Americas"
    case asiaPacific = "Asia-Pacific"
    case other = "Other"

    var id: String { rawValue }

    static var filterTabs: [VPNRegion] {
        [.all, .middleEast, .europe, .americas, .asiaPacific]
    }
}

// MARK: - Routes

struct RouteTarget: Identifiable, Hashable, Codable, Sendable {
    let provider: ProviderKind
    let location: VPNLocation
    /// The exact string handed to the provider CLI — a nickname when the
    /// run is pinned per datacenter, a city or region otherwise.
    let identifier: String
    let proto: String
    /// Nil for providers with no port axis (ExpressVPN).
    let port: Int?

    var id: String {
        let portPart = port.map { ":\($0)" } ?? ""
        return "\(provider.rawValue)|\(identifier)|\(proto)\(portPart)"
    }

    var routeLabel: String {
        port.map { "\(proto):\($0)" } ?? proto
    }

    var displayLabel: String {
        "\(location.city)\(location.node.isEmpty ? "" : " (\(location.node))") · \(routeLabel.uppercased())"
    }
}

// MARK: - Protocol descriptions

struct ProtocolOption: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let title: String
    let note: String
    /// Ports the provider itself reports as available for this protocol.
    let ports: [Int]
}

// MARK: - Measurements

enum RouteVerdict: String, Codable, Sendable {
    case excellent
    case good
    case usable
    case poor
    case failed

    var title: String {
        switch self {
        case .excellent: return "Excellent"
        case .good: return "Good"
        case .usable: return "Usable"
        case .poor: return "Poor"
        case .failed: return "Failed"
        }
    }
}

struct RouteResult: Identifiable, Hashable, Codable, Sendable {
    var id: String { target.id }
    let target: RouteTarget
    /// Seconds from issuing connect to the tunnel reporting Connected.
    var connectSeconds: Double?
    /// Round-trip time to the first probe host, milliseconds.
    var pingMs: Double?
    /// Jitter across the ping sample, milliseconds.
    var jitterMs: Double?
    /// Packet loss across the ping sample, 0...1.
    var packetLoss: Double?
    /// Seconds for a real TLS fetch through the tunnel.
    var fetchSeconds: Double?
    /// Whether the fetch actually returned data.
    var fetchSucceeded: Bool = false
    /// Where the traffic actually left from, as the fetch probe saw it. Nil
    /// when the probe never completed.
    var exitIP: String?
    var exitCountry: String?
    /// First line of whatever the provider said on failure.
    var failureReason: String?
    var testedAt: Date = Date()

    var verdict: RouteVerdict {
        if failureReason != nil || !fetchSucceeded { return .failed }
        guard let ping = pingMs else { return .failed }
        let loss = packetLoss ?? 0
        if loss > 0.5 { return .failed }
        if loss > 0 && ping > 400 { return .poor }
        if ping < 80 && loss == 0 { return .excellent }
        if ping < 180 && loss == 0 { return .good }
        if ping < 400 { return .usable }
        return .poor
    }

    /// Lower is better. Failed routes sort to the bottom.
    var score: Double {
        guard verdict != .failed else { return .greatestFiniteMagnitude }
        let connect = connectSeconds ?? 30
        let ping = pingMs ?? 900
        let loss = packetLoss ?? 1
        let fetch = fetchSeconds ?? 9
        return connect * 1.0 + ping * 0.5 + loss * 400 + fetch * 30
    }

    // MARK: - Ordering

    // Non-optional shadows, so a column can be ordered without every value
    // being unwrapped. A missing measurement sinks to the bottom rather than
    // sorting as if it were zero.

    var connectSort: Double { connectSeconds ?? .greatestFiniteMagnitude }
    var pingSort: Double { pingMs ?? .greatestFiniteMagnitude }
    var lossSort: Double { packetLoss ?? .greatestFiniteMagnitude }
    var fetchSort: Double { fetchSeconds ?? .greatestFiniteMagnitude }
    var locationSort: String {
        "\(target.location.country)|\(target.location.city)|\(target.location.node)"
    }

    var verdictRank: Int {
        switch verdict {
        case .excellent: return 0
        case .good: return 1
        case .usable: return 2
        case .poor: return 3
        case .failed: return 4
        }
    }
}

// MARK: - Provider runtime status

/// Provider CLIs each name their states differently; everything inside this
/// module speaks this one vocabulary.
enum TunnelState: String, Sendable {
    case disconnected
    case connecting
    case connected
    case disconnecting
    case unknown

    var isSettled: Bool { self == .connected || self == .disconnected }

    static func parse(_ raw: String) -> TunnelState {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.isEmpty { return .unknown }
        if s.contains("disconnecting") { return .disconnecting }
        if s.contains("disconnect") { return .disconnected }
        if s.contains("reconnect") || s.contains("connecting") || s == "interrupted" {
            return .connecting
        }
        if s.contains("connected") { return .connected }
        return .unknown
    }
}

struct ProviderStatus: Sendable {
    var cliPath: String?
    var installed: Bool
    var loggedIn: Bool
    /// Everything else worth showing in the UI.
    var detail: String
    var tunnel: TunnelState = .unknown
    var publicIP: String?
    /// Provider-specific warnings the user has to act on (e.g. ExpressVPN's
    /// daemon not running). Shown prominently, never auto-fixed.
    var advisory: String?
    /// Detected client app version (e.g. "2.25.8", "4.31.0", "14.3.1").
    var appVersion: String? = nil
    /// Resolved `.app` bundle path when installed on macOS.
    var appPath: String? = nil

    var isDrivable: Bool { installed && loggedIn }

    static let unavailable = ProviderStatus(
        cliPath: nil, installed: false, loggedIn: false,
        detail: "Client not found"
    )
}

// MARK: - Run configuration

struct RouteOptions: Codable, Sendable {
    var connectTimeout: Double = 45
    var pingCount: Int = 4
    var runFetchProbe: Bool = true
    var settleSeconds: Double = 1.0
    /// Sleep between routes, so a provider's daemon can fully let go of the
    /// previous tunnel before the next connect lands.
    var cooldownSeconds: Double = 0.75
    var randomizeOrder: Bool = false
}

enum RoutePhase: Equatable, Sendable {
    case idle
    case connecting
    case measuring
    case disconnecting
    case cooling

    var title: String {
        switch self {
        case .idle: return "Idle"
        case .connecting: return "Connecting"
        case .measuring: return "Measuring"
        case .disconnecting: return "Disconnecting"
        case .cooling: return "Cooldown"
        }
    }
}

// MARK: - A completed pass

/// A measurement taken with no tunnel up, for comparison against the routes.
struct BaselineSample: Codable, Sendable {
    var pingMs: Double?
    var jitterMs: Double?
    var packetLoss: Double?
    var fetchSeconds: Double?
    var fetchSucceeded: Bool = false
    var testedAt: Date = Date()
}

struct RouteRun: Codable, Identifiable, Sendable {
    var id: UUID = UUID()
    var startedAt: Date = Date()
    var provider: ProviderKind
    var baseline: BaselineSample?
    var results: [RouteResult]

    var best: RouteResult? {
        results.filter { $0.verdict != .failed }.min { $0.score < $1.score }
    }
}

// MARK: - Interface choices

/// How finely the server list is broken up. A city usually has several
/// datacenters behind it, and they do not fail together — testing each one
/// separately is often what finds the route that works best.
enum Granularity: String, CaseIterable, Identifiable {
    case city
    case datacenter

    var id: String { rawValue }

    var title: String {
        switch self {
        case .city: return "One per city"
        case .datacenter: return "Every datacenter"
        }
    }
}

/// Which of the two interfaces is on screen. Simple is for someone who has
/// never had a reason to think about protocols or ports; it drives the same
/// engine, on settings chosen for them.
enum UIMode: String, CaseIterable, Identifiable {
    case simple
    case advanced

    var id: String { rawValue }

    var title: String {
        switch self {
        case .simple: return "Simple"
        case .advanced: return "Advanced"
        }
    }
}

/// How much work the simple interface is allowed to do on the user's behalf.
/// Each one is a real preset over location breadth, protocols, ports and probes.
enum RouteDepth: String, CaseIterable, Identifiable {
    case superQuick
    case quick
    case standard
    case thorough
    case careful

    var id: String { rawValue }

    var title: String {
        switch self {
        case .superQuick: return "Super Quick"
        case .quick: return "Quick"
        case .standard: return "Standard"
        case .thorough: return "Thorough"
        case .careful: return "Deep"
        }
    }

    var shortHint: String {
        switch self {
        case .superQuick: return "~1 min · 1 server/country"
        case .quick: return "~2–5 min · 1/city"
        case .standard: return "Every datacenter · TCP/UDP"
        case .thorough: return "Every datacenter · All protocols"
        case .careful: return "Full matrix + page check"
        }
    }

    var blurb: String {
        switch self {
        case .superQuick:
            return "Fastest check (~1–2 min): tries just one server per picked country over your client's primary protocol on port 443."
        case .quick:
            return "One server per city over fast protocols on port 443. Usually finishes in a few minutes."
        case .standard:
            return "Every datacenter in your picked countries over WireGuard, TCP, and UDP (ports 443 & 80) with a real page load check."
        case .thorough:
            return "Every datacenter across all fast & stealth protocols and common ports, with real page verification."
        case .careful:
            return "Exhaustive matrix: every datacenter, every supported protocol, and every common port with full ping & page checks."
        }
    }
}

/// One selectable line in the server list. In city mode this stands for every
/// datacenter in that city; in datacenter mode for a single machine.
struct LocationRow: Identifiable, Hashable {
    let id: String
    let representative: VPNLocation
    let members: [VPNLocation]

    var nodeCount: Int { members.count }
    var isMultiNode: Bool { members.count > 1 }
    var country: String { representative.country }
    var flag: String? { representative.flag }
}

/// How location picks survive a change of granularity or interface mode.
///
/// Kept pure and outside the model so the rule that "switching to Advanced
/// must not silently hide the datacenters" can be locked in a unit test.
enum RouteSelectionPolicy {
    /// The key a city row uses: `countryCode|city`.
    static func cityKey(_ location: VPNLocation) -> String {
        "\(location.countryCode)|\(location.city)"
    }

    /// The one datacenter a city row tests in city mode. Matches the city
    /// row's representative (sorted by country, city, node) so switching to
    /// Advanced keeps the exact route the user already chose.
    static func representativeDatacenterID(forCityKey key: String,
                                            locations: [VPNLocation]) -> String? {
        locations
            .filter { cityKey($0) == key }
            .sorted { ($0.country, $0.city, $0.node) < ($1.country, $1.city, $1.node) }
            .first?.id
    }

    /// City keys → the single datacenter each city row stood for.
    static func representativeDatacenterIDs(forCityKeys keys: Set<String>,
                                             locations: [VPNLocation]) -> Set<String> {
        Set(keys.compactMap { representativeDatacenterID(forCityKey: $0, locations: locations) })
    }

    /// City keys → every datacenter inside those cities.
    static func allDatacenterIDs(forCityKeys keys: Set<String>,
                                 locations: [VPNLocation]) -> Set<String> {
        Set(locations.filter { keys.contains(cityKey($0)) }.map(\.id))
    }

    /// Datacenter ids → the cities that contain them.
    static func cityKeys(forDatacenterIDs ids: Set<String>,
                         locations: [VPNLocation]) -> Set<String> {
        Set(locations.filter { ids.contains($0.id) }.map(cityKey))
    }
}

// MARK: - 10-Minute Lazy Mode Planner

/// Automatically picks a broad, smart worldwide set of routes that fits inside
/// a 10-minute budget (600s) and strictly excludes Israel (`IL`).
struct LazySweepPlan: Sendable {
    let datacenterIDs: Set<String>
    let cityKeys: Set<String>
    let countryNames: Set<String>
    let protocolIDs: Set<String>
    let ports: Set<Int>
    let estimatedSeconds: Double
}

enum LazySweepPlanner {
    static let budgetSeconds: Double = 600

    static func isExcluded(_ location: VPNLocation) -> Bool {
        let code = location.countryCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let country = location.country.lowercased()
        let city = location.city.lowercased()
        return code == "IL"
            || country.contains("israel")
            || city.contains("tel aviv")
            || city.contains("jerusalem")
    }

    private static let priorityCountries: [String] = [
        "Turkey", "United Arab Emirates", "Armenia", "Georgia", "Qatar", "Cyprus", "Oman",
        "Germany", "Netherlands", "France", "United Kingdom", "Sweden", "Switzerland",
        "Austria", "Italy", "Spain", "Finland", "Norway", "Poland", "Ireland", "Belgium",
        "United States", "Canada", "Singapore", "Japan", "Australia", "South Korea"
    ]

    static func plan(
        locations: [VPNLocation],
        protocols: [ProtocolOption],
        managesSystemTunnel: Bool,
        budgetSeconds: Double = LazySweepPlanner.budgetSeconds
    ) -> LazySweepPlan {
        let allowed = locations.filter { !isExcluded($0) }
        guard !allowed.isEmpty else {
            return LazySweepPlan(datacenterIDs: [], cityKeys: [], countryNames: [], protocolIDs: [], ports: [], estimatedSeconds: 0)
        }

        let chosenProtocols: [ProtocolOption]
        if !managesSystemTunnel {
            let preferred = ["dausos", "wireguard", "openvpntcp"]
            let matched = preferred.compactMap { id in protocols.first { $0.id.lowercased() == id } }
            chosenProtocols = matched.isEmpty ? Array(protocols.prefix(2)) : matched
        } else {
            let preferredOrder = ["wireguard", "lightway", "stealth", "tcp", "wstunnel", "udp"]
            var picked: [ProtocolOption] = []
            for token in preferredOrder {
                if let found = protocols.first(where: { $0.id.lowercased().contains(token) && !picked.contains($0) }) {
                    picked.append(found)
                }
                if picked.count >= 2 { break }
            }
            chosenProtocols = picked.isEmpty ? Array(protocols.prefix(2)) : picked
        }

        let protoIDs = Set(chosenProtocols.map(\.id))
        let allOfferedPorts = Set(chosenProtocols.flatMap(\.ports))
        let chosenPorts: Set<Int>
        if allOfferedPorts.contains(443) {
            chosenPorts = [443]
        } else if let firstPort = allOfferedPorts.sorted().first {
            chosenPorts = [firstPort]
        } else {
            chosenPorts = []
        }

        let routesPerLocation = max(1, chosenProtocols.reduce(0) { sum, opt in
            if opt.ports.isEmpty { return sum + 1 }
            let count = opt.ports.filter { chosenPorts.contains($0) }.count
            return sum + max(1, count)
        })

        let secondsPerRoute: Double = managesSystemTunnel ? 20.0 : 2.5
        let maxLocations = max(3, Int((budgetSeconds / secondsPerRoute).rounded(.down)) / routesPerLocation)

        var byCountry: [String: VPNLocation] = [:]
        for loc in allowed.sorted(by: { ($0.country, $0.city, $0.node) < ($1.country, $1.city, $1.node) }) {
            if byCountry[loc.country] == nil {
                byCountry[loc.country] = loc
            }
        }

        var ordered: [VPNLocation] = []
        var used = Set<String>()
        for name in priorityCountries {
            if let loc = byCountry[name], used.insert(name).inserted {
                ordered.append(loc)
            }
        }
        for name in byCountry.keys.sorted() where used.insert(name).inserted {
            if let loc = byCountry[name] {
                ordered.append(loc)
            }
        }

        let selected = Array(ordered.prefix(maxLocations))
        let totalRoutes = selected.count * routesPerLocation
        return LazySweepPlan(
            datacenterIDs: Set(selected.map(\.id)),
            cityKeys: Set(selected.map(RouteSelectionPolicy.cityKey)),
            countryNames: Set(selected.map(\.country)),
            protocolIDs: protoIDs,
            ports: chosenPorts,
            estimatedSeconds: min(budgetSeconds, Double(totalRoutes) * secondsPerRoute)
        )
    }
}
