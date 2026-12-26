import AppKit
import Combine
import Foundation
import SwiftUI

enum RoutePendingConsentAction: Equatable {
    case sweep
    case lazySweep
}

/// The state behind Housekeeper's Route Sweep screen.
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
    @Published private(set) var activeSystemVPNName: String? = nil
    @Published private(set) var catalogMetadata: CatalogMetadata = .empty
    @Published private(set) var isRefreshing = false

    var providerManagesSystemTunnel: Bool { provider.managesSystemTunnel }

    var activeConnectedVPN: (kind: ProviderKind, status: ProviderStatus)? {
        for kind in ProviderKind.allCases {
            if let st = providerStatuses[kind], st.tunnel == .connected {
                return (kind, st)
            }
        }
        return nil
    }

    var activeVPNDisplayName: String? {
        if let active = activeConnectedVPN { return active.kind.displayName }
        return activeSystemVPNName
    }

    var detectedClientsCount: Int {
        ProviderKind.allCases.filter { providerStatuses[$0]?.isClientInstalled == true }.count
    }

    // MARK: - Where the traffic can come out

    @Published private(set) var locations: [VPNLocation] = []
    @Published var selectedKeys: Set<String> = [] {
        didSet {
            guard selectedKeys != oldValue else { return }
            savePersistedSelection()
        }
    }
    @Published var searchText: String = ""
    @Published var selectedRegion: VPNRegion = .all
    @Published var granularity: Granularity = .city {
        didSet {
            guard granularity != oldValue, !suppressGranularityTranslation else { return }
            translateSelection(from: oldValue, to: granularity)
            savePersistedSelection()
        }
    }
    private var suppressGranularityTranslation = false
    private var suppressSimpleSync = false

    private struct AdvancedSelectionSnapshot {
        let provider: ProviderKind
        let granularity: Granularity
        let selectedKeys: Set<String>
        let selectedProtocols: Set<String>
        let selectedPorts: Set<Int>
    }
    private var savedAdvancedSelection: AdvancedSelectionSnapshot?
    private var simpleSelectionDirty = false

    // MARK: - Protocols and ports

    @Published private(set) var protocols: [ProtocolOption] = []
    @Published var selectedProtocols: Set<String> = ["dausos"] {
        didSet {
            guard selectedProtocols != oldValue else { return }
            savePersistedSelection()
        }
    }
    @Published var selectedPorts: Set<Int> = [443] {
        didSet {
            guard selectedPorts != oldValue else { return }
            savePersistedSelection()
        }
    }

    // MARK: - How the test is run

    @Published var options = RouteOptions()
    @Published var probeHost: String = "1.1.1.1"
    @Published var probeURL: String = "https://www.cloudflare.com/cdn-cgi/trace"

    // MARK: - Messaging & Consent

    @Published var banner: String?
    @Published var pendingConsentAction: RoutePendingConsentAction? = nil

    // MARK: - Interface mode

    @Published var uiMode: UIMode = .simple {
        didSet {
            guard uiMode != oldValue else { return }
            if uiMode == .advanced {
                enterAdvancedMode()
            } else {
                enterSimpleModePreservingSelection()
            }
        }
    }

    private func enterAdvancedMode() {
        if let saved = savedAdvancedSelection,
           saved.provider == providerKind,
           !simpleSelectionDirty {
            suppressGranularityTranslation = true
            granularity = saved.granularity
            suppressGranularityTranslation = false
            selectedKeys = saved.selectedKeys
            selectedProtocols = saved.selectedProtocols
            selectedPorts = saved.selectedPorts
            pruneSelectionKeys()
            return
        }
        guard granularity == .city, !selectedKeys.isEmpty else {
            if granularity == .city {
                suppressGranularityTranslation = true
                granularity = .datacenter
                suppressGranularityTranslation = false
            }
            pruneSelectionKeys()
            return
        }
        let mapped = RouteSelectionPolicy.representativeDatacenterIDs(
            forCityKeys: selectedKeys, locations: locations)
        suppressGranularityTranslation = true
        granularity = .datacenter
        suppressGranularityTranslation = false
        selectedKeys = mapped
        pruneSelectionKeys()
    }

    private func enterSimpleModePreservingSelection() {
        savedAdvancedSelection = AdvancedSelectionSnapshot(
            provider: providerKind,
            granularity: granularity,
            selectedKeys: selectedKeys,
            selectedProtocols: selectedProtocols,
            selectedPorts: selectedPorts
        )
        simpleSelectionDirty = false

        let pickedCountries = Set(selectedRows.map(\.country))
        if !pickedCountries.isEmpty {
            suppressSimpleSync = true
            simpleCountries = pickedCountries
            suppressSimpleSync = false
        }
        prepareSimpleMode()
    }

    @Published var simpleCountries: Set<String> = [] {
        didSet {
            guard simpleCountries != oldValue else { return }
            if !suppressSimpleSync {
                simpleSelectionDirty = true
                applySimpleCountries()
            }
            savePersistedSelection()
        }
    }

    @Published var simpleDepth: RouteDepth = .superQuick {
        didSet {
            guard simpleDepth != oldValue else { return }
            simpleSelectionDirty = true
            applySimplePreset()
        }
    }

    // MARK: - The written log

    static let keepLogDefaultsKey = "housekeeping.routes.keepLog"

    @Published var keepLog: Bool = false {
        didSet {
            guard keepLog != oldValue else { return }
            if !suppressSelectionPersistence {
                defaults.set(keepLog, forKey: Self.keepLogDefaultsKey)
            }
        }
    }

    static let starterCountries = [
        "Turkey", "United Arab Emirates", "Germany"
    ]

    let engine = RouteEngine()

    let defaults: UserDefaults
    var providerOverrides: [ProviderKind: any VPNProvider] = [:]
    var skipSystemVPNProbe: Bool = false

    private func resolvedProvider(for kind: ProviderKind) -> any VPNProvider {
        providerOverrides[kind] ?? ProviderRegistry.provider(for: kind)
    }

    private var allProviders: [any VPNProvider] {
        ProviderKind.allCases.map { resolvedProvider(for: $0) }
    }

    private var provider: any VPNProvider { resolvedProvider(for: providerKind) }
    private var hasLoaded = false
    private var lazyDeadlineTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var refreshGeneration: Int = 0
    private var hasAutoSelectedProvider = false
    private var engineSink: AnyCancellable?
    private var suppressSelectionPersistence = false

    init(
        defaults: UserDefaults = .standard,
        providerOverrides: [ProviderKind: any VPNProvider] = [:],
        skipSystemVPNProbe: Bool = false
    ) {
        self.defaults = defaults
        self.providerOverrides = providerOverrides
        self.skipSystemVPNProbe = skipSystemVPNProbe
        self.suppressSelectionPersistence = true
        self.keepLog = defaults.bool(forKey: Self.keepLogDefaultsKey)
        self.suppressSelectionPersistence = false
        engineSink = engine.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        restorePersistedSelection(for: providerKind)
    }

    private func selectionKey(for provider: ProviderKind) -> String {
        "housekeeper.routes.selection.\(provider.rawValue)"
    }

    func savePersistedSelection() {
        guard !suppressSelectionPersistence else { return }
        let snap = PersistedProviderSelection(
            provider: providerKind,
            granularityRaw: granularity.rawValue,
            selectedKeys: Array(selectedKeys).sorted(),
            selectedProtocols: Array(selectedProtocols).sorted(),
            selectedPorts: Array(selectedPorts).sorted(),
            simpleCountries: Array(simpleCountries).sorted()
        )
        if let data = try? JSONEncoder().encode(snap) {
            defaults.set(data, forKey: selectionKey(for: providerKind))
        }
    }

    func restorePersistedSelection(for provider: ProviderKind) {
        guard let data = defaults.data(forKey: selectionKey(for: provider)),
              let snap = try? JSONDecoder().decode(PersistedProviderSelection.self, from: data) else {
            return
        }
        suppressSelectionPersistence = true
        suppressGranularityTranslation = true
        suppressSimpleSync = true
        if let g = Granularity(rawValue: snap.granularityRaw) {
            granularity = g
        }
        selectedKeys = Set(snap.selectedKeys)
        if !snap.selectedProtocols.isEmpty {
            selectedProtocols = Set(snap.selectedProtocols)
        }
        selectedPorts = Set(snap.selectedPorts)
        simpleCountries = Set(snap.simpleCountries)
        suppressSimpleSync = false
        suppressGranularityTranslation = false
        suppressSelectionPersistence = false
    }

    // MARK: - Lifecycle

    func loadIfNeeded() async {
        guard !hasLoaded else { return }
        hasLoaded = true
        await refreshAll()
        if Task.isCancelled && locations.isEmpty {
            hasLoaded = false
        }
    }

    private func probeAllProviders(generation: Int) async {
        let list = allProviders
        let probed: [(ProviderKind, ProviderStatus)] = await withTaskGroup(
            of: (ProviderKind, ProviderStatus).self
        ) { group in
            for p in list {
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
        let sysVPN: String? = skipSystemVPNProbe ? nil : await VPNClientLocator.activeSystemVPNServiceName()
        guard !Task.isCancelled, refreshGeneration == generation else { return }
        var map = providerStatuses
        for (k, st) in probed {
            map[k] = st
        }
        providerStatuses = map
        activeSystemVPNName = sysVPN
    }

    func refreshAll() async {
        refreshGeneration += 1
        let gen = refreshGeneration
        isRefreshing = true
        defer {
            if refreshGeneration == gen {
                isRefreshing = false
            }
        }

        await probeAllProviders(generation: gen)
        guard !Task.isCancelled, refreshGeneration == gen else { return }

        if !hasAutoSelectedProvider {
            hasAutoSelectedProvider = true
            if activeVPNDisplayName != nil {
                if providerKind != .surfshark {
                    providerKind = .surfshark
                    return
                }
            } else if providerStatuses[providerKind]?.isDrivable != true {
                if let best = ProviderKind.allCases.first(where: { providerStatuses[$0]?.isDrivable == true }),
                   providerKind != best {
                    providerKind = best
                    return
                }
            }
        }

        let targetKind = providerKind
        let active = resolvedProvider(for: targetKind)
        let activeStatus: ProviderStatus
        if let cached = providerStatuses[active.kind] {
            activeStatus = cached
        } else {
            activeStatus = await active.probeStatus()
        }
        let catalog = await active.loadCatalog()
        let protoList = await active.protocolOptions()

        guard !Task.isCancelled, refreshGeneration == gen, providerKind == targetKind else { return }

        status = activeStatus
        catalogMetadata = catalog.metadata
        protocols = protoList

        if catalog.metadata.state.isFailure {
            locations = catalog.locations
            banner = catalog.metadata.state.failureReason
                ?? catalog.metadata.note
                ?? "Failed to load server list for \(active.displayName)."
            return
        }

        let testableIDs = Set(protocols.filter {
            active.managesSystemTunnel ? $0.availability == .liveTunnel : $0.availability == .directReachable
        }.map(\.id))
        if testableIDs.isEmpty {
            // A transient CLI failure is not an edit to the saved user selection.
            locations = catalog.locations
            banner = "No protocols are confirmed by the client. Your route choices are saved; refresh to try again."
            return
        }
        selectedProtocols.formIntersection(testableIDs)
        if selectedProtocols.isEmpty, let first = protocols.first(where: { testableIDs.contains($0.id) }) {
            selectedProtocols = [first.id]
        }
        selectedPorts.formIntersection(Set(availablePorts))
        if selectedPorts.isEmpty, !availablePorts.isEmpty {
            selectedPorts = availablePorts.contains(443) ? [443] : [availablePorts[0]]
        }

        locations = catalog.locations
        pruneSelectionKeys()

        if activeStatus.cliState == .incompatible || activeStatus.cliState == .untrustedPathRejected {
            banner = activeStatus.advisory ?? activeStatus.detail
        } else if locations.isEmpty, status.installed {
            banner = catalogMetadata.note ?? "No server list came back from \(active.displayName)."
        } else if !status.installed {
            banner = status.detail
        } else {
            banner = nil
        }

        if uiMode == .simple {
            prepareSimpleMode()
        }
        savePersistedSelection()
    }

    private func pruneSelectionKeys() {
        guard !locations.isEmpty else { return }
        let valid = Set(rowsForSelection.map(\.id))
        let pruned = selectedKeys.intersection(valid)
        if pruned != selectedKeys {
            selectedKeys = pruned
        }
    }

    // MARK: - The simple interface

    func prepareSimpleMode() {
        guard uiMode == .simple else { return }

        let known = Set(countries)
        let filteredSimple = simpleCountries.intersection(known)
        if filteredSimple != simpleCountries {
            suppressSimpleSync = true
            simpleCountries = filteredSimple
            suppressSimpleSync = false
        }

        if simpleCountries.isEmpty {
            var defaults = Set(Self.starterCountries.filter(known.contains))
            if defaults.isEmpty { defaults = Set(countries.prefix(4)) }
            suppressSimpleSync = true
            simpleCountries = defaults
            suppressSimpleSync = false
        }

        applySimplePreset()
    }

    func applySimplePreset() {
        let depth = simpleDepth
        let targetGranularity: Granularity = (depth == .superQuick || depth == .quick) ? .city : .datacenter
        if granularity != targetGranularity {
            suppressGranularityTranslation = true
            granularity = targetGranularity
            suppressGranularityTranslation = false
        }

        let testable = protocols.filter {
            providerManagesSystemTunnel ? $0.availability == .liveTunnel : $0.availability == .directReachable
        }
        let supported = Set(testable.map(\.id))
        var wanted: Set<String>
        switch depth {
        case .superQuick:
            if !providerManagesSystemTunnel {
                wanted = supported.contains("dausos") ? ["dausos"] : (supported.contains("openvpntcp") ? ["openvpntcp"] : supported)
            } else {
                wanted = supported.contains("wireguard") ? ["wireguard"] : (supported.contains("lightwayudp") ? ["lightwayudp"] : (supported.contains("tcp") ? ["tcp"] : supported))
            }
        case .quick:
            if !providerManagesSystemTunnel {
                wanted = supported.contains("dausos") ? ["dausos"] : supported
            } else {
                wanted = ["wireguard", "lightwayudp", "tcp"]
            }
        case .standard:
            wanted = !providerManagesSystemTunnel ? supported : ["wireguard", "lightwayudp", "lightwaytcp", "tcp", "udp"]
        case .thorough:
            wanted = !providerManagesSystemTunnel ? supported : ["wireguard", "lightwayudp", "lightwaytcp", "tcp", "udp", "stealth", "openvpntcp"]
        case .careful:
            wanted = supported
        }
        wanted.formIntersection(supported)
        if wanted.isEmpty, let first = testable.first {
            wanted = [first.id]
        }
        selectedProtocols = wanted

        if availablePorts.isEmpty {
            selectedPorts = []
        } else {
            let preferred: Set<Int>
            switch depth {
            case .superQuick, .quick: preferred = [443]
            case .standard: preferred = [443, 80]
            case .thorough: preferred = [443, 80, 1194]
            case .careful: preferred = Set(commonPorts.isEmpty ? availablePorts : commonPorts)
            }
            let pinned = preferred.intersection(Set(availablePorts))
            selectedPorts = pinned.isEmpty ? Set(availablePorts.prefix(1)) : pinned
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

    func applySimpleCountries() {
        searchText = ""
        selectedRegion = .all
        selectedKeys.removeAll()
        let known = Set(countries)
        let sortedCountries = simpleCountries.sorted().filter(known.contains)
        let allRows = rowsForSelection
        if simpleDepth == .superQuick && granularity == .city {
            for country in sortedCountries {
                if let firstCity = allRows.first(where: { $0.country == country }) {
                    selectedKeys.insert(firstCity.id)
                }
            }
        } else {
            for country in sortedCountries {
                let keys = allRows.filter { $0.country == country }.map(\.id)
                selectedKeys.formUnion(keys)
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

    var countryChoices: [(name: String, flag: String?)] {
        var flags: [String: String] = [:]
        for loc in locations {
            if flags[loc.country] == nil, let flag = loc.flag { flags[loc.country] = flag }
        }
        return countries.map { (name: $0, flag: flags[$0]) }
    }

    private func resetForProviderChange() {
        refreshGeneration += 1
        refreshTask?.cancel()
        pendingConsentAction = nil
        savedAdvancedSelection = nil
        simpleSelectionDirty = false
        suppressSelectionPersistence = true
        selectedKeys.removeAll()
        selectedProtocols = []
        selectedPorts = []
        simpleCountries = []
        suppressSelectionPersistence = false
        restorePersistedSelection(for: providerKind)
        locations = []
        catalogMetadata = .empty
        protocols = []
        status = .unavailable
        banner = nil
        engine.clearResults()
        refreshTask = Task { [weak self] in
            await self?.refreshAll()
        }
    }

    // MARK: - Locations

    var rows: [LocationRow] { groupedRows(matching: searchText, region: selectedRegion) }

    private func groupedRows(matching query: String, region: VPNRegion = .all) -> [LocationRow] {
        let regionFiltered = region == .all ? locations : locations.filter { $0.region == region }
        let grouped: [LocationRow]

        switch granularity {
        case .city:
            var byCity: [String: [VPNLocation]] = [:]
            for loc in regionFiltered {
                byCity[RouteSelectionPolicy.cityKey(loc), default: []].append(loc)
            }
            grouped = byCity.map { key, members in
                let sortedMembers = members.sorted(by: VPNLocation.canonicalSort)
                return LocationRow(id: key, representative: sortedMembers[0], members: sortedMembers)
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
            VPNLocation.canonicalSort($0.representative, $1.representative)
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
            let testable = Set(protocols.filter {
                providerManagesSystemTunnel ? $0.availability == .liveTunnel : $0.availability == .directReachable
            }.map(\.id))
            let valid = Set(prefer.filter { testable.contains($0) })
            if !valid.isEmpty {
                selectedProtocols = valid
            }
        }
    }

    func clearSelection() { selectedKeys.removeAll() }

    var selectedRows: [LocationRow] {
        let index = Dictionary(rowsForSelection.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return selectedKeys.compactMap { index[$0] }.sorted {
            VPNLocation.canonicalSort($0.representative, $1.representative)
        }
    }

    private var rowsForSelection: [LocationRow] { groupedRows(matching: "", region: .all) }

    // MARK: - Ports

    var availablePorts: [Int] {
        let ports = protocols
            .filter { selectedProtocols.contains($0.id) && $0.availability.isTestable }
            .flatMap(\.ports)
        return Array(Set(ports)).sorted()
    }

    var commonPorts: [Int] {
        let counts = protocols
            .filter { selectedProtocols.contains($0.id) && $0.availability.isTestable }
            .flatMap(\.ports)
            .reduce(into: [Int: Int]()) { $0[$1, default: 0] += 1 }
        return counts.filter { $0.value >= 3 }.keys.sorted()
    }

    // MARK: - The list of routes to try (single source of truth)

    var planSummary: RoutePlanSummary {
        RoutePlanBuilder.build(
            provider: providerKind,
            managesSystemTunnel: providerManagesSystemTunnel,
            locations: locations,
            protocols: protocols,
            selectedKeys: selectedKeys,
            perDatacenter: granularity == .datacenter,
            selectedProtocols: selectedProtocols,
            selectedPorts: selectedPorts
        )
    }

    var targets: [RouteTarget] { planSummary.targets }

    var routeCountBreakdownText: String {
        let plan = planSummary
        let total = plan.targets.count
        let warning = plan.ambiguousLocationCount > 0
            ? " · skipped " + String(plan.ambiguousLocationCount) + (plan.ambiguousLocationCount == 1 ? " location" : " locations") + " with a shared CLI name" : ""
        if total == 0 { return "0 routes" + warning }
        let locWord = granularity == .city ? "city" : "server"
        let locPlural = granularity == .city ? "cities" : "servers"
        let locPart = "\(plan.locationCount) \(plan.locationCount == 1 ? locWord : locPlural)"
        let protoPart = "\(plan.testableProtocolCount) proto"
        if plan.activePortCount > 0 {
            let portPart = "\(plan.activePortCount) \(plan.activePortCount == 1 ? "port" : "ports")"
            return "\(total) \(total == 1 ? "route" : "routes") (\(locPart) · \(protoPart) · \(portPart))" + warning
        }
        return "\(total) \(total == 1 ? "route" : "routes") (\(locPart) × \(protoPart))" + warning
    }

    var estimatedSeconds: Double {
        if !provider.managesSystemTunnel {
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

    var reachableCount: Int {
        engine.results.filter { $0.verdict != .failed }.count
    }

    // MARK: - Running & Explicit Live-Tunnel Consent

    func requestStartSweep() {
        guard !engine.isRunning, !engine.isStopping else { return }
        guard status.isDrivable else {
            banner = status.advisory ?? "\(providerKind.displayName) is not ready yet."
            return
        }
        guard !targets.isEmpty else {
            banner = "Pick at least one location, testable protocol, and port first."
            return
        }
        if providerManagesSystemTunnel {
            pendingConsentAction = .sweep
        } else {
            startTest()
        }
    }

    func requestStartLazySweep() {
        guard !engine.isRunning, !engine.isStopping else { return }
        guard status.isDrivable, !locations.isEmpty else {
            banner = "No eligible servers loaded yet for Lazy Mode."
            return
        }
        if providerManagesSystemTunnel {
            applyLazyMode()
            pendingConsentAction = .lazySweep
        } else {
            startLazySweep()
        }
    }

    func confirmPendingConsent() {
        guard let action = pendingConsentAction else { return }
        pendingConsentAction = nil
        switch action {
        case .sweep:
            startTest()
        case .lazySweep:
            startLazySweep()
        }
    }

    @discardableResult
    func applyLazyMode() -> LazySweepPlan {
        let plan = LazySweepPlanner.plan(
            locations: locations,
            protocols: protocols,
            managesSystemTunnel: providerManagesSystemTunnel
        )
        guard !plan.datacenterIDs.isEmpty else { return plan }

        if uiMode == .simple {
            suppressSimpleSync = true
            simpleCountries = plan.countryNames
            suppressSimpleSync = false
        }
        selectedKeys = granularity == .city ? plan.cityKeys : plan.datacenterIDs
        if !plan.protocolIDs.isEmpty {
            selectedProtocols = plan.protocolIDs
        }
        if !plan.ports.isEmpty {
            selectedPorts = plan.ports
        }
        pruneSelectionKeys()
        return plan
    }

    func startLazySweep() {
        let plan = applyLazyMode()
        guard !plan.datacenterIDs.isEmpty, !targets.isEmpty else {
            banner = "No eligible servers loaded yet for Lazy Mode."
            return
        }
        banner = "Lazy Mode (10 min): testing \(plan.countryNames.count) countries worldwide (Israel excluded)."
        startTest()
        lazyDeadlineTask?.cancel()
        lazyDeadlineTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(LazySweepPlanner.budgetSeconds) * 1_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.engine.isRunning else { return }
                self.stopTest(reason: .budgetReached)
                self.banner = RouteStopReason.budgetReached.detail
            }
        }
    }

    func startTest() {
        lazyDeadlineTask?.cancel()
        lazyDeadlineTask = nil
        let list = targets
        guard !list.isEmpty else {
            banner = "Pick at least one location, testable protocol, and port first."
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

    private func testDidFinish(completed: Bool) {
        lazyDeadlineTask?.cancel()
        lazyDeadlineTask = nil
        if let reason = engine.stopReason, reason != .completed {
            banner = "\(reason.title): \(reason.detail)"
        }
        guard keepLog else { return }
        let run = currentRun()
        guard !run.results.isEmpty else { return }
        do {
            let url = try RouteLog.append(run)
            let logMsg = completed
                ? "Run logged to \(RoutePaths.logDirectoryDisplayPath)/\(url.lastPathComponent)"
                : "Logged \(run.results.count) partial results to \(url.lastPathComponent)."
            if let existing = banner, !existing.isEmpty {
                banner = "\(existing) · \(logMsg)"
            } else {
                banner = logMsg
            }
        } catch {
            banner = "The run finished, but its log could not be written: \(error.localizedDescription)"
        }
    }

    func openLogFolder() {
        try? FileManager.default.createDirectory(
            at: RoutePaths.logDirectory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(RoutePaths.logDirectory)
    }

    func stopTest(reason: RouteStopReason = .userCancelled) {
        lazyDeadlineTask?.cancel()
        lazyDeadlineTask = nil
        engine.stop(reason: reason)
    }

    func measureBaseline() {
        engine.measureBaseline(probeHost: probeHost, probeURL: probeURL, options: options)
    }

    // MARK: - Refreshing the server list

    func refreshLocations() {
        guard !engine.isRunning, !engine.isStopping else { return }
        switch providerKind {
        case .windscribe:
            refreshWindscribeLocations()
        case .surfshark:
            refreshSurfsharkLocations()
        case .expressvpn:
            refreshTask?.cancel()
            refreshTask = Task { [weak self] in await self?.refreshAll() }
        }
    }

    func refreshWindscribeLocations() {
        guard providerKind == .windscribe else { return }
        refreshGeneration += 1
        let gen = refreshGeneration
        isRefreshing = true
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            guard let self else { return }
            defer { if self.refreshGeneration == gen { self.isRefreshing = false } }
            do {
                let count = try await WindscribeProvider.refreshLocations()
                guard !Task.isCancelled, self.refreshGeneration == gen, self.providerKind == .windscribe else { return }
                let catalog = await WindscribeProvider().loadCatalog()
                guard !Task.isCancelled, self.refreshGeneration == gen, self.providerKind == .windscribe else { return }
                self.locations = catalog.locations
                self.catalogMetadata = catalog.metadata
                self.pruneSelectionKeys()
                self.banner = "Windscribe server list refreshed (\(count) remote; \(catalog.locations.count) loaded)."
                if self.uiMode == .simple { self.prepareSimpleMode() }
            } catch is CancellationError {
                return
            } catch {
                guard self.refreshGeneration == gen, self.providerKind == .windscribe else { return }
                self.banner = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            }
        }
    }

    func refreshSurfsharkLocations() {
        guard providerKind == .surfshark else { return }
        refreshGeneration += 1
        let gen = refreshGeneration
        isRefreshing = true
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            guard let self else { return }
            defer { if self.refreshGeneration == gen { self.isRefreshing = false } }
            do {
                let count = try await SurfsharkProvider.refreshLocations()
                guard !Task.isCancelled, self.refreshGeneration == gen, self.providerKind == .surfshark else { return }
                let catalog = await SurfsharkProvider().loadCatalog()
                guard !Task.isCancelled, self.refreshGeneration == gen, self.providerKind == .surfshark else { return }
                self.locations = catalog.locations
                self.catalogMetadata = catalog.metadata
                self.pruneSelectionKeys()
                self.banner = "Surfshark server list refreshed: \(count) clusters (\(catalog.metadata.standardServers) standard, \(catalog.metadata.staticServers) static IP)."
                if self.uiMode == .simple { self.prepareSimpleMode() }
            } catch is CancellationError {
                return
            } catch {
                guard self.refreshGeneration == gen, self.providerKind == .surfshark else { return }
                let catalog = await SurfsharkProvider().loadCatalog()
                guard !Task.isCancelled, self.refreshGeneration == gen, self.providerKind == .surfshark else { return }
                self.locations = catalog.locations
                self.catalogMetadata = catalog.metadata
                self.pruneSelectionKeys()
                self.banner = "Loaded \(catalog.locations.count) Surfshark servers (\(catalog.metadata.source.label))."
                if self.uiMode == .simple { self.prepareSimpleMode() }
            }
        }
    }

    // MARK: - The run so far

    func currentRun() -> RouteRun {
        let stopText: String? = {
            guard let reason = engine.stopReason, reason != .completed else { return nil }
            return "\(reason.title): \(reason.detail)"
        }()
        return RouteRun(
            startedAt: engine.startedAt ?? Date(),
            provider: providerKind,
            baseline: engine.baseline,
            results: engine.results,
            stopReason: stopText
        )
    }

    // MARK: - What the housekeeper is asked about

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
