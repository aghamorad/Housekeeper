import AppKit
import SwiftUI
import Vision

private struct FixtureProvider: VPNProvider {
    let kind = ProviderKind.surfshark, displayName = "Fixture", managesSystemTunnel = false
    func probeStatus() async -> ProviderStatus { .unavailable }
    func loadLocations() async -> [VPNLocation] { [] }
    func protocolOptions() async -> [ProtocolOption] { [] }
    func beginConnect(_ target: RouteTarget) async throws { fatalError("no tunnel") }
    func probeDirectRoute(_ target: RouteTarget, options: RouteOptions, probeHost: String, probeURL: String) async -> RouteResult? {
        var row = RouteResult(target: target, verificationMode: .directReachability)
        row.directReachable = true; row.connectSeconds = 0.02; row.pingMs = 10; row.packetLoss = 0
        return row
    }
    func disconnect() async {}
    func tunnelState() async -> TunnelState { .disconnected }
}

@main
struct ResultPresentationTests {
    /// Mount actual SwiftUI panels in an unseen window. Read painted pixels via on-device Vision.
    @MainActor static func painted<V: View>(_ view: V) throws -> String {
        let host = NSHostingView(rootView: view.frame(width: 560, height: 640).background(Color.white).environment(\.colorScheme, .light))
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 640), styleMask: [.borderless], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.contentView = host
        defer { win.contentView = nil; win.close() }
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw Failure() }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let cg = rep.cgImage else { throw Failure() }
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        try VNImageRequestHandler(cgImage: cg).perform([req])
        return (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " | ")
    }
    struct Failure: Error {}
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let suite = "qa.housekeeper.disposable." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let provider = FixtureProvider()
        let state = RoutesModel(defaults: defaults, providerOverrides: [.surfshark: provider], skipSystemVPNProbe: true)
        let targets = ["a","b"].map { id in
            let loc = VPNLocation(id: id, city: "Fixture", node: "Datacenter Cypress", country: "Fixture", countryCode: "XX", continent: "", isPremium: false)
            return RouteTarget(provider: .surfshark, location: loc, identifier: id, proto: "tcp", port: 443)
        }
        guard state.engine.start(provider: provider, targets: targets, options: RouteOptions(), probeHost: "", probeURL: "") else { throw Failure() }
        // Synchronous cancellation before the first result: 2 scheduled, 2 canceled, 0 tested.
        state.engine.stop()
        guard state.engine.accounting.canceled == 2, state.engine.results.isEmpty else { throw Failure() }
        state.uiMode = .simple
        let simple = try painted(RoutesView(model: state).resultsColumn)
        state.uiMode = .advanced
        let advanced = try painted(RoutesView(model: state).resultsColumn)
        print("Simple: \(simple)\nAdvanced: \(advanced)")
        guard [simple, advanced].allSatisfy({ $0.localizedCaseInsensitiveContains("Stopped by user") && $0.localizedCaseInsensitiveContains("2 canceled") && !$0.localizedCaseInsensitiveContains("1-click preset") }) else { exit(1) }
        guard state.engine.start(provider: provider, targets: targets, options: RouteOptions(), probeHost: "", probeURL: "") else { throw Failure() }
        await state.engine.waitForIdle()
        let completed = try painted(RoutesView(model: state).resultsColumn)
        print("Completed narrow pane: \(completed)")
        guard completed.localizedCaseInsensitiveContains("Cypress") else { exit(1) }
        try await checkAppHistory(defaults: defaults)
        print("PASS: canceled-state rendering, narrow headline, and local launch identity.")
    }

    @MainActor static func checkAppHistory(defaults: UserDefaults) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        defaults.set(false, forKey: MostUsedAppsStore.useSpotlightKey)
        let store = MostUsedAppsStore(defaults: defaults, searchRoots: [root])
        let url = root.appendingPathComponent("Alpha.app"), plist = url.appendingPathComponent("Contents/Info.plist")
        try FileManager.default.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        func writeID(_ id: String) throws {
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundleName": "Fixture"], format: .xml, options: 0).write(to: plist, options: .atomic)
        }
        try writeID("test.alpha")
        store.recordUse(bundleID: "test.alpha", name: "Alpha", path: url.path)
        guard let entry = store.apps.first else { throw Failure() }
        await store.openApp(entry, using: { _ in throw Failure() })?.value
        guard store.apps.first?.useCount == 1, store.statusNote?.contains("Couldn’t open") == true else { throw Failure() }
        await store.openApp(entry, using: { _ in })?.value
        guard store.apps.first?.useCount == 2 else { throw Failure() }
        try writeID("test.beta")
        var launched = false
        let rejected = store.openApp(entry, using: { _ in launched = true })
        await rejected?.value
        guard rejected == nil, !launched, store.apps.isEmpty else { throw Failure() }
        try writeID("test.alpha")
        store.recordUse(bundleID: "test.alpha", name: "Alpha", path: url.path)
        let pending = store.openApp(entry, using: { _ in })
        store.clearHistory()
        await pending?.value
        let relaunched = MostUsedAppsStore(defaults: defaults, searchRoots: [root])
        relaunched.refresh()
        guard relaunched.apps.isEmpty else { throw Failure() }
    }
}
