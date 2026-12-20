import AppKit
import Combine
import Foundation
import SwiftUI

/// The state behind the Routes screen.
///
/// Routes tries every server, protocol and port a VPN client offers, one at a
/// time, and measures how well each one carries traffic. This holds everything
/// that screen needs: which client, which places, which protocols and ports,
/// the settings a run uses, and the two interfaces that drive it. The run
/// itself lives in `RouteEngine`; this only decides what to hand it.
///
/// Nothing here touches disk except the written log, and that only when the
/// reader asks for it.
@MainActor
final class RoutesModel: ObservableObject {

    // MARK: - Provider

    @Published var providerKind: ProviderKind = .surfshark {
        didSet {
            guard providerKind != oldValue else { return }
            resetForProviderChange()
        }
    }
    @Published private(set) var status: ProviderStatus = .unavailable
    @Published private(set) var providerStatuses: [ProviderKind: ProviderStatus] = [:]
    @Published private(set) var isRefreshing = false

    var providerManagesSystemTunnel: Bool { provider.managesSystemTunnel }

    /// The first detected VPN client currently holding an active tunnel, if any
    /// (e.g. ExpressVPN connected to `usa-washington-dc`). Used to protect the
    /// user's live connection before running a tunnel-switching sweep.
    var activeConnectedVPN: (kind: ProviderKind, status: ProviderStatus)? {
        for kind in ProviderKind.allCases {
            if let st = providerStatuses[kind], st.tunnel == .connected {
                return (kind, st)
            }
        }
        return nil
    }

    var detectedClientsCount: Int {
        ProviderKind.allCases.filter { providerStatuses[$0]?.installed == true }.count
    }

    // MARK: - Where the traffic can come out

    @Published private(set) var locations: [VPNLocation] = []
    @Published var selectedKeys: Set<String> = []
    @Published var searchText: String = ""
    @Published var selectedRegion: VPNRegion = .all
    @Published var granularity: Granularity = .city {
        didSet {
            guard granularity != oldValue, !suppressGranularityTranslation else { return }
            translateSelection(from: oldValue, to: granularity)
        }
    }
    private var suppressGranularityTranslation = false

    // MARK: - Protocols and ports

    @Published private(set) var protocols: [ProtocolOption] = []
    @Published var selectedProtocols: Set<String> = ["tcp"]
    @Published var selectedPorts: Set<Int> = [443]

    // MARK: - How the test is run

    @Published var options = RouteOptions()
    @Published var probeHost: String = "1.1.1.1"
    @Published var probeURL: String = "https://www.cloudflare.com/cdn-cgi/trace"

    // MARK: - Messaging

    @Published var banner: String?

    // MARK: - Which interface is on screen

    /// Simple chooses the settings for the reader; Advanced exposes every
    /// control. Held for the length of the screen only — it is not remembered
    /// between visits, so the screen always opens on the plain one.
    @Published var uiMode: UIMode = .simple {
        didSet {
            guard uiMode != oldValue else { return }
            if uiMode == .advanced {
                // Advanced is where individual datacenters are chosen. Opening
                // it while still grouped by city left the reader staring at
                // one row per city and no obvious way to reach the machines
                // inside it. Switch to the full datacenter list and carry the
                // exact same route picks across (one representative per city).
                enterAdvancedMode()
            } else {
                // Switching back to Simple prepares its own presets.
                prepareSimpleMode()
            }
        }
    }

    /// Leaves the current picks untouched, but shows every datacenter so the
    /// Advanced list can actually be used to choose between them.
    private func enterAdvancedMode() {
        guard granularity == .city, !selectedKeys.isEmpty else {
            if granularity == .city {
                suppressGranularityTranslation = true
                granularity = .datacenter
                suppressGranularityTranslation = false
            }
            return
        }
        let mapped = RouteSelectionPolicy.representativeDatacenterIDs(
            forCityKeys: selectedKeys, locations: locations)
        suppressGranularityTranslation = true
        granularity = .datacenter
        suppressGranularityTranslation = false
        selectedKeys = mapped
    }

    /// The countries the simple interface is pointed at, by display name.
    @Published var simpleCountries: Set<String> = [] {
        didSet {
            guard simpleCountries != oldValue else { return }
            applySimpleCountries()
        }
    }

    @Published var simpleDepth: RouteDepth = .superQuick {
        didSet {
            guard simpleDepth != oldValue else { return }
            applySimplePreset()
        }
    }

    // MARK: - The written log

    static let keepLogDefaultsKey = "housekeeping.routes.keepLog"

    /// Whether a run should leave a markdown record of itself behind. Off by
    /// default: it writes a file outside the app, so it is the reader's call.
    @Published var keepLog: Bool =
        UserDefaults.standard.bool(forKey: keepLogDefaultsKey) {
        didSet {
            guard keepLog != oldValue else { return }
            UserDefaults.standard.set(keepLog, forKey: Self.keepLogDefaultsKey)
        }
    }

    /// Three fast, well-connected starter countries so Simple mode starts with
    /// a ~1-minute sweep rather than a 90-minute marathon.
    static let starterCountries = [
        "Turkey", "United Arab Emirates", "Germany"
    ]

    let engine = RouteEngine()

    private var provider: any VPNProvider { ProviderRegistry.provider(for: providerKind) }
    private var hasLoaded = false
    private var lazyDeadlineTask: Task<Void, Never>?
    private var hasAutoSelectedProvider = false

    /// The engine is a second object, and the screen reads its progress on every
    /// frame. Nothing forwards an engine change to this model by default, so a
    /// run would advance without the screen redrawing. Re-emitting here is what
    /// keeps `engine.isRunning`, the counts and the results live.
    private var engineSink: AnyCancellable?

    init() {
        engineSink = engine.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    // MARK: - Lifecycle

    func loadIfNeeded() async {
        guard !hasLoaded else { return }
        hasLoaded = true
        await refreshAll()
    }

    /// Probes every supported VPN client concurrently (read-only; never touches
    /// or disconnects any active tunnel) so the UI displays live detection
    /// badges for Windscribe, Surfshark, and ExpressVPN simultaneously.
    func probeAllProviders() async {
        let probed: [(ProviderKind, ProviderStatus)] = await withTaskGroup(
            of: (ProviderKind, ProviderStatus).self
        ) { group in
            for p in ProviderRegistry.all {
                group.addTask {
                    let st = await p.probeStatus()
                    return (p.kind, st)
                }
            }
            var pairs: [(ProviderKind, ProviderStatus)] = []
            for await pair in group {
                pairs.append(pair)
            }
            return pairs
        }
        var map = providerStatuses
        for (k, st) in probed {
            map[k] = st
        }
        providerStatuses = map
    }

    func refreshAll() async {
        isRefreshing = true
        defer { isRefreshing = false }

        await probeAllProviders()

        // On first open, pick the safest ready client automatically:
        // if any VPN is actively connected, keep Surfshark (direct check, zero
        // disconnects) selected; otherwise prefer the first installed ready client.
        if !hasAutoSelectedProvider {
            hasAutoSelectedProvider = true
            if activeConnectedVPN != nil {
                if providerKind != .surfshark {
                    providerKind = .surfshark
                    return
                }
            } else if providerStatuses[providerKind]?.isDrivable != true {
                if let best = ProviderKind.allCases.first(where: { providerStatuses[$0]?.isDrivable == true }) {
                    if providerKind != best {
                        providerKind = best
                        return
                    }
                }
            }
        }

        let active = provider
        if let cachedStatus = providerStatuses[active.kind] {
            status = cachedStatus
        } else {
            status = await active.probeStatus()
        }
        locations = await active.loadLocations()
        protocols = await active.protocolOptions()

        // Drop selections that this client does not offer.
        let validProtocols = Set(protocols.map(\.id))
        selectedProtocols.formIntersection(validProtocols)
        if selectedProtocols.isEmpty, let first = protocols.first {
            selectedProtocols = [first.id]
        }
        selectedPorts.formIntersection(Set(availablePorts))

        if locations.isEmpty, status.installed {
            banner = "No server list came back from \(active.displayName)."
        } else if !status.installed {
            banner = status.detail
        } else {
            banner = nil
        }

        // A simple-mode preset applied before the protocol list arrived would
        // have pinned ports nothing offers, so it is re-derived here.
        prepareSimpleMode()
    }

    // MARK: - The simple interface

    /// Everything the simple interface needs in place: somewhere to look, and
    /// settings that match the depth it is set to.
    func prepareSimpleMode() {
        guard uiMode == .simple else { return }

        if simpleCountries.isEmpty {
            let known = Set(countries)
            simpleCountries.formUnion(Self.starterCountries.filter(known.contains))
            // Nothing off the starter list is on offer; take a few rather than
            // leaving the reader facing a dead button.
            if simpleCountries.isEmpty { simpleCountries.formUnion(countries.prefix(4)) }
        }

        applySimplePreset()
    }

    /// Turns the simple choices into the engine's real settings.
    func applySimplePreset() {
        let depth = simpleDepth
        let targetGranularity: Granularity = (depth == .superQuick || depth == .quick) ? .city : .datacenter
        if granularity != targetGranularity {
            suppressGranularityTranslation = true
            granularity = targetGranularity
            suppressGranularityTranslation = false
        }

        let supported = Set(protocols.map(\.id))
        var wanted: Set<String>
        switch depth {
        case .superQuick:
            wanted = supported.contains("wireguard") ? ["wireguard"] : (supported.contains("tcp") ? ["tcp"] : supported)
        case .quick:
            wanted = ["wireguard", "tcp"]
        case .standard:
            wanted = ["wireguard", "tcp", "udp"]
        case .thorough:
            wanted = ["wireguard", "tcp", "udp", "stealth"]
        case .careful:
            wanted = supported
        }
        wanted.formIntersection(supported)
        if wanted.isEmpty, let first = protocols.first {
            wanted = [first.id]
        }
        selectedProtocols = wanted.isEmpty ? supported : wanted

        // Derived from the protocol choice above, so it is read after it.
        if availablePorts.isEmpty {
            // Client with no port axis: one route per protocol.
            selectedPorts = []
        } else {
            let preferred: Set<Int>
            switch depth {
            case .superQuick, .quick: preferred = [443]
            case .standard: preferred = [443, 80]
            case .thorough: preferred = [443, 80, 1194]
            case .careful: preferred = Set(commonPorts)
            }
            let pinned = preferred.intersection(Set(availablePorts))
            selectedPorts = pinned.isEmpty ? Set(availablePorts) : pinned
        }

        switch depth {
        case .superQuick:
            options.connectTimeout = 12
            options.runFetchProbe = false
            options.pingCount = 2
            options.settleSeconds = 0
            options.cooldownSeconds = 0.25
        case .quick:
            options.connectTimeout = 16
            options.runFetchProbe = false
            options.pingCount = 3
            options.settleSeconds = 0
            options.cooldownSeconds = 0.35
        case .standard:
            options.connectTimeout = 25
            options.runFetchProbe = true
            options.pingCount = 4
            options.settleSeconds = 0.5
            options.cooldownSeconds = 0.5
        case .thorough:
            options.connectTimeout = 35
            options.runFetchProbe = true
            options.pingCount = 5
            options.settleSeconds = 0.75
            options.cooldownSeconds = 0.75
        case .careful:
            options.connectTimeout = 45
            options.runFetchProbe = true
            options.pingCount = 8
            options.settleSeconds = 1.5
            options.cooldownSeconds = 0.75
        }
        options.randomizeOrder = false

        applySimpleCountries()
    }

    /// Re-applies the simple picks. In Super Quick mode, selects just 1 primary
    /// city per picked country so even 10 countries finish in ~2 minutes.
    func applySimpleCountries() {
        searchText = ""
        selectedRegion = .all
        selectedKeys.removeAll()
        let known = Set(countries)
        let sortedCountries = simpleCountries.sorted().filter(known.contains)
        if simpleDepth == .superQuick && granularity == .city {
            for country in sortedCountries {
                if let firstCity = rowsForSelection.first(where: { $0.country == country }) {
                    selectedKeys.insert(firstCity.id)
                }
            }
        } else {
            for country in sortedCountries {
                select(country: country)
            }
        }
    }

    private func translateSelection(from oldGranularity: Granularity, to newGranularity: Granularity) {
        let oldKeys = selectedKeys
        guard !oldKeys.isEmpty else { return }

        if oldGranularity == .city && newGranularity == .datacenter {
            selectedKeys = RouteSelectionPolicy.allDatacenterIDs(
                forCityKeys: oldKeys, locations: locations)
        } else if oldGranularity == .datacenter && newGranularity == .city {
            selectedKeys = RouteSelectionPolicy.cityKeys(
                forDatacenterIDs: oldKeys, locations: locations)
        }
    }

    /// Countries the client offers, each with a flag where it has a code.
    var countryChoices: [(name: String, flag: String?)] {
        var flags: [String: String] = [:]
        for loc in locations {
            if flags[loc.country] == nil, let flag = loc.flag { flags[loc.country] = flag }
        }
        return countries.map { (name: $0, flag: flags[$0]) }
    }

    private func resetForProviderChange() {
        selectedKeys.removeAll()
        selectedProtocols = []
        selectedPorts = []
        locations = []
        protocols = []
        status = .unavailable
        banner = nil
        engine.clearResults()
        Task { await refreshAll() }
    }

    // MARK: - Locations

    /// Every location the client can be tried against, grouped and filtered.
    var rows: [LocationRow] { groupedRows(matching: searchText, region: selectedRegion) }

    /// Pure, so it can be called from a view body without touching published
    /// state. A getter that wrote to `searchText` to see the unfiltered list
    /// would re-invalidate the view on every read and never settle.
    private func groupedRows(matching query: String, region: VPNRegion = .all) -> [LocationRow] {
        let regionFiltered = region == .all ? locations : locations.filter { $0.region == region }
        let grouped: [LocationRow]

        switch granularity {
        case .city:
            var byCity: [String: [VPNLocation]] = [:]
            for loc in regionFiltered {
                byCity["\(loc.countryCode)|\(loc.city)", default: []].append(loc)
            }
            grouped = byCity.map { key, members in
                LocationRow(id: key, representative: members[0], members: members)
            }
        case .datacenter:
            grouped = regionFiltered.map {
                LocationRow(id: $0.id, representative: $0, members: [$0])
            }
        }

        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        let filtered = needle.isEmpty ? grouped : grouped.filter {
            $0.representative.city.lowercased().contains(needle)
                || $0.representative.country.lowercased().contains(needle)
                || $0.representative.node.lowercased().contains(needle)
                || $0.members.contains { $0.node.lowercased().contains(needle) }
        }

        return filtered.sorted {
            ($0.representative.country, $0.representative.city, $0.representative.node)
                < ($1.representative.country, $1.representative.city, $1.representative.node)
        }
    }

    var countries: [String] {
        Array(Set(locations.map(\.country))).sorted()
    }

    func selectAllVisible() {
        selectedKeys.formUnion(rows.map(\.id))
    }

    func selectOnePerVisibleCountry() {
        var seenCountries = Set<String>()
        for row in rows {
            if seenCountries.insert(row.country).inserted {
                selectedKeys.insert(row.id)
            }
        }
    }

    func select(country: String) {
        let keys = rowsForSelection.filter { $0.country == country }.map(\.id)
        selectedKeys.formUnion(keys)
    }

    func applyQuickStart(countries names: [String], preferProtocolIDs: [String]? = nil) {
        let known = Set(countries)
        let matched = names.filter { known.contains($0) }
        guard !matched.isEmpty else { return }

        if uiMode == .simple {
            simpleCountries = Set(matched)
        } else {
            let allRows = rowsForSelection
            var picked = Set<String>()
            var seenCountries = Set<String>()
            for row in allRows where matched.contains(row.country) {
                if seenCountries.insert(row.country).inserted {
                    picked.insert(row.id)
                }
            }
            selectedKeys = picked
        }

        if let prefer = preferProtocolIDs {
            let available = Set(protocols.map(\.id))
            let valid = Set(prefer.filter { available.contains($0) })
            if !valid.isEmpty {
                selectedProtocols = valid
            }
        }
    }

    func clearSelection() { selectedKeys.removeAll() }

    var selectedRows: [LocationRow] {
        let index = Dictionary(uniqueKeysWithValues: rowsForSelection.map { ($0.id, $0) })
        return selectedKeys.compactMap { index[$0] }
    }

    /// Built from the unfiltered list so that narrowing the search box does
    /// not silently drop locations that are already selected.
    private var rowsForSelection: [LocationRow] { groupedRows(matching: "", region: .all) }

    // MARK: - Ports

    /// Ports offered by at least one selected protocol.
    var availablePorts: [Int] {
        let ports = protocols
            .filter { selectedProtocols.contains($0.id) }
            .flatMap(\.ports)
        return Array(Set(ports)).sorted()
    }

    /// Ports that appear in most protocols — the ones worth trying first.
    var commonPorts: [Int] {
        let counts = protocols
            .filter { selectedProtocols.contains($0.id) }
            .flatMap(\.ports)
            .reduce(into: [Int: Int]()) { $0[$1, default: 0] += 1 }
        return counts.filter { $0.value >= 3 }.keys.sorted()
    }

    // MARK: - The list of routes to try

    var targets: [RouteTarget] {
        let rows = selectedRows
        guard !rows.isEmpty, !selectedProtocols.isEmpty else { return [] }
        let active = provider
        var out: [RouteTarget] = []
        var seen = Set<String>()

        for row in rows {
            let pins: [(VPNLocation, String)] = granularity == .city
                ? [(row.representative, active.kind == .surfshark ? row.representative.connectID : row.representative.cityConnectID)]
                : row.members.map { ($0, $0.connectID) }

            for (location, identifier) in pins {
                for proto in protocols where selectedProtocols.contains(proto.id) {
                    if proto.ports.isEmpty {
                        // Client with no port axis.
                        append(&out, &seen, RouteTarget(
                            provider: active.kind, location: location,
                            identifier: identifier, proto: proto.id, port: nil
                        ))
                    } else {
                        for port in proto.ports where selectedPorts.contains(port) {
                            append(&out, &seen, RouteTarget(
                                provider: active.kind, location: location,
                                identifier: identifier, proto: proto.id, port: port
                            ))
                        }
                    }
                }
            }
        }
        return out
    }

    private func append(_ out: inout [RouteTarget], _ seen: inout Set<String>, _ target: RouteTarget) {
        guard !seen.contains(target.id) else { return }
        seen.insert(target.id)
        out.append(target)
    }

    /// Rough wall-clock estimate: connect plus probes plus teardown per route.
    var estimatedSeconds: Double {
        if providerKind == .surfshark {
            return Double(targets.count) * 2.2
        }
        let perRoute = min(options.connectTimeout, 12) * 0.75
            + options.settleSeconds
            + Double(options.pingCount) * 0.45
            + (options.runFetchProbe ? 2.0 : 0)
            + options.cooldownSeconds
            + 1.0
        return Double(targets.count) * perRoute
    }

    /// How many of the tested routes carried traffic.
    var reachableCount: Int {
        engine.results.filter { $0.verdict != .failed }.count
    }

    // MARK: - Running

    /// Populates a smart 10-minute worldwide sweep excluding Israel (`IL`).
    @discardableResult
    func applyLazyMode() -> LazySweepPlan {
        let plan = LazySweepPlanner.plan(
            locations: locations,
            protocols: protocols,
            managesSystemTunnel: providerManagesSystemTunnel
        )
        guard !plan.datacenterIDs.isEmpty else { return plan }

        if uiMode == .simple {
            simpleCountries = plan.countryNames
        }
        selectedKeys = granularity == .city ? plan.cityKeys : plan.datacenterIDs
        if !plan.protocolIDs.isEmpty {
            selectedProtocols = plan.protocolIDs
        }
        if !plan.ports.isEmpty {
            selectedPorts = plan.ports
        }
        return plan
    }

    /// Runs a 10-minute Lazy Mode sweep with an automatic 600-second wall-clock cap.
    func startLazySweep() {
        let plan = applyLazyMode()
        guard !plan.datacenterIDs.isEmpty, !targets.isEmpty else {
            banner = "No eligible servers loaded yet for Lazy Mode."
            return
        }
        banner = "Lazy Mode (10 min): automatically testing \(plan.countryNames.count) countries worldwide (Israel excluded)."
        startTest()
        lazyDeadlineTask?.cancel()
        lazyDeadlineTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(LazySweepPlanner.budgetSeconds) * 1_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.engine.isRunning else { return }
                self.stopTest()
                self.banner = "Lazy Mode reached its 10-minute limit — showing the best routes found so far."
            }
        }
    }

    func startTest() {
        lazyDeadlineTask?.cancel()
        lazyDeadlineTask = nil
        let list = targets
        guard !list.isEmpty else {
            banner = "Pick at least one location, protocol and port first."
            return
        }
        banner = nil
        engine.onFinish = { [weak self] completed in
            self?.testDidFinish(completed: completed)
        }
        engine.start(
            provider: provider, targets: list, options: options,
            probeHost: probeHost, probeURL: probeURL
        )
    }

    /// Everything the log needs is already in the engine; this only decides
    /// whether to write it.
    private func testDidFinish(completed: Bool) {
        guard keepLog else { return }
        let run = currentRun()
        guard !run.results.isEmpty else { return }
        do {
            let url = try RouteLog.append(run)
            banner = completed
                ? "Run logged to \(RoutePaths.logDirectoryDisplayPath)/\(url.lastPathComponent)"
                : "Logged the \(run.results.count) routes tested before you stopped."
        } catch {
            banner = "The run finished, but its log could not be written: \(error.localizedDescription)"
        }
    }

    func openLogFolder() {
        try? FileManager.default.createDirectory(
            at: RoutePaths.logDirectory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(RoutePaths.logDirectory)
    }

    func stopTest() {
        lazyDeadlineTask?.cancel()
        lazyDeadlineTask = nil
        engine.stop()
    }

    func measureBaseline() {
        engine.measureBaseline(probeHost: probeHost, probeURL: probeURL, options: options)
    }

    // MARK: - Refreshing the server list

    func refreshLocations() {
        switch providerKind {
        case .windscribe:
            refreshWindscribeLocations()
        case .surfshark:
            refreshSurfsharkLocations()
        case .expressvpn:
            Task { await refreshAll() }
        }
    }

    func refreshWindscribeLocations() {
        guard providerKind == .windscribe else { return }
        isRefreshing = true
        Task {
            defer { isRefreshing = false }
            do {
                let count = try await WindscribeProvider.refreshLocations()
                locations = await WindscribeProvider().loadLocations()
                banner = "Server list refreshed: \(count) datacenters."
                prepareSimpleMode()
            } catch {
                banner = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            }
        }
    }

    func refreshSurfsharkLocations() {
        guard providerKind == .surfshark else { return }
        isRefreshing = true
        Task {
            defer { isRefreshing = false }
            do {
                let count = try await SurfsharkProvider.refreshLocations()
                locations = await SurfsharkProvider().loadLocations()
                banner = "Surfshark server list refreshed: \(count) servers."
                prepareSimpleMode()
            } catch {
                locations = await SurfsharkProvider().loadLocations()
                banner = "Loaded \(locations.count) Surfshark servers from local list."
                prepareSimpleMode()
            }
        }
    }

    // MARK: - The run so far

    func currentRun() -> RouteRun {
        RouteRun(
            startedAt: engine.startedAt ?? Date(),
            provider: providerKind,
            baseline: engine.baseline,
            results: engine.results
        )
    }

    // MARK: - What the housekeeper is asked about

    /// The subject this screen hands the housekeeper, built from the run on
    /// screen so the facts follow what the reader is looking at.
    var housekeeperTopic: HousekeeperTopic {
        HousekeeperTopic.routes(
            provider: providerKind.displayName,
            running: engine.isRunning,
            tested: engine.completedCount,
            total: engine.totalCount,
            reachable: reachableCount
        )
    }
}
