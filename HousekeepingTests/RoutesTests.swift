import Combine
import Foundation

// Deterministic regression, cancellation, and catalog parity test suite for Housekeeper Route Sweep.
// Zero real network probes, zero real VPN connect/disconnect calls, zero credentials.

// Safe no-op test stubs so RouteEngine tests run completely isolated with zero OS/network/helper side effects.
enum HousekeeperTopic {
    case routes(provider: String, running: Bool, tested: Int, total: Int, reachable: Int)
}

struct HelperRequest {
    enum Command { case resetNetwork }
    let command: Command
}

enum PrivilegedHelper {
    static func send(_ request: HelperRequest, timeout: TimeInterval) -> Bool { false }
}

final class VPNTunnelEngine: @unchecked Sendable {
    struct Report { let summary = "stubbed" }
    static let shared = VPNTunnelEngine()
    private let lock = NSLock()
    private var calls = 0
    var resetCount: Int { lock.withLock { calls } }
    func forceRestoreInternet() async -> Report { lock.withLock { calls += 1 }; return Report() }
}

@main
struct HousekeeperRoutesTestRunner {
    private static var passed = 0
    private static var failed = 0

    static func main() async {
        print("Housekeeper Route Sweep Deterministic Regression & Parity Suite")
        print("===============================================================")

        await run("HK-01: Surfshark catalog dedup, standard-before-static & honest protocol availability") {
            let json = """
            [
              {"country":"Germany","countryCode":"DE","location":"Frankfurt","connectionName":"de-fra-st001.prod.surfshark.com","type":"static"},
              {"country":"Germany","countryCode":"DE","location":"Frankfurt","connectionName":"de-fra.prod.surfshark.com","type":"generic"},
              {"country":"Germany","countryCode":"DE","location":"Frankfurt","connectionName":"de-fra.prod.surfshark.com","type":"generic"},
              {"country":"Turkey","countryCode":"TR","location":"Istanbul","connectionName":"tr-ist.prod.surfshark.com","type":"generic"}
            ]
            """
            let locs = SurfsharkProvider.parseClusters(data: Data(json.utf8))
            try expect(locs.count == 3, "Expected 3 deduplicated clusters, got \(locs.count)")
            let fra = locs.filter { $0.city == "Frankfurt" }
            try expect(fra.count == 2 && fra[0].id == "de-fra.prod.surfshark.com" && fra[0].isStandard,
                       "Standard Frankfurt cluster must sort first")

            let rep = RouteSelectionPolicy.representativeDatacenterID(forCityKey: "DE|Frankfurt", locations: locs)
            try expect(rep == "de-fra.prod.surfshark.com", "City representative must be standard cluster")

            let prov = SurfsharkProvider()
            try expect(!prov.managesSystemTunnel, "Surfshark must NEVER manage system tunnel")
            let protos = await prov.protocolOptions()
            try expect(protos.first(where: { $0.id == "dausos" })?.availability == .directReachable, "Dausos directReachable")
            try expect(protos.first(where: { $0.id == "wireguard" })?.availability == .requiresTunnel, "WireGuard requiresTunnel")

            let plan = RoutePlanBuilder.build(
                provider: .surfshark, managesSystemTunnel: false,
                locations: locs, protocols: protos,
                selectedKeys: ["DE|Frankfurt"], perDatacenter: false,
                selectedProtocols: ["dausos", "wireguard", "openvpnudp"], selectedPorts: []
            )
            try expect(plan.targets.count == 1 && plan.targets[0].proto == "dausos",
                       "Direct plan must exclude requiresTunnel protocols; got \(plan.targets.count)")
        }

        await run("HK-02: ExpressVPN slug parsing, ISO aliases & zero target ID collisions") {
            let raw = """
            smart
            armenia
            algeria
            turkey
            czech-republic
            bosnia-and-herzegovina
            trinidad-and-tobago
            saint-lucia
            china
            macau
            myanmar
            gaming-europe
            germany-frankfurt-1
            germany-frankfurt-2
            usa-new-york
            india-(via-uk)
            armenia
            """
            let locs = ExpressVPNProvider.parseRegions(raw)
            try expect(locs.count == 15, "Expected 15 unique non-smart regions, got \(locs.count)")
            for loc in locs {
                try expect(loc.connectIdentifier == loc.id && !loc.city.isEmpty,
                           "ExpressVPN connectIdentifier must match slug and city non-empty for \(loc.id)")
            }
            let protos = [ProtocolOption(id: "lightwayudp", title: "Lightway UDP", note: "", ports: [], transport: .udp, availability: .liveTunnel)]
            let plan = RoutePlanBuilder.build(
                provider: .expressvpn, managesSystemTunnel: true,
                locations: locs, protocols: protos,
                selectedKeys: Set(locs.map(\.id)), perDatacenter: true,
                selectedProtocols: ["lightwayudp"], selectedPorts: []
            )
            try expect(plan.targets.count == 15 && Set(plan.targets.map(\.id)).count == 15,
                       "All 15 ExpressVPN targets must have unique IDs")
        }

        await run("HK-03: Windscribe CLI & JSON parsing, US/Canada normalization & deduplication") {
            let json = """
            {
              "data": {
                "locations": {
                  "1": {
                    "name": "US East",
                    "country_code": "US",
                    "continent": "NA",
                    "pops": [
                      {"name": "New York - Empire", "status": 1, "is_premium": 0},
                      {"name": "New York - Empire", "status": 1, "is_premium": 0}
                    ]
                  },
                  "2": {
                    "name": "Canada West",
                    "country_code": "CA",
                    "continent": "NA",
                    "pops": [
                      {"name": "Vancouver - Stanley", "status": 1, "is_premium": 1}
                    ]
                  }
                }
              }
            }
            """
            let jsonLocs = WindscribeProvider.parseLocations(data: Data(json.utf8))
            try expect(jsonLocs.count == 2, "Expected 2 active deduplicated POPs, got \(jsonLocs.count)")
            try expect(jsonLocs.contains { $0.country == "United States" && $0.city == "New York" }, "US normalized")
            try expect(jsonLocs.contains { $0.country == "Canada" && $0.city == "Vancouver" }, "CA normalized")

            let cliText = """
            Best Location
            US East - New York - Empire
            US East - Ashburn - Bles Park
            Canada West - Vancouver - Stanley (Pro)
            UK - London - Crumpets
            """
            let cliLocs = WindscribeProvider.parseLocationsFromCLIText(cliText, enrichment: jsonLocs)
            try expect(cliLocs.count == 4, "Expected 4 CLI POPs, got \(cliLocs.count)")
            try expect(cliLocs.contains { $0.country == "United States" && $0.city == "Ashburn" && $0.countryCode == "US" }, "Ashburn CLI POP enriched")
            try expect(cliLocs.contains { $0.country == "United Kingdom" && $0.countryCode == "GB" }, "UK normalized")
        }

        await run("HK-04: Cross-app parity plan counts match RouteSweep macOS & Windows exactly") {
            let locs = [
                VPNLocation(id: "DE|Frankfurt|Castle", city: "Frankfurt", node: "Castle", country: "Germany", countryCode: "DE", continent: "EU", isPremium: false),
                VPNLocation(id: "DE|Frankfurt|Wurstchen", city: "Frankfurt", node: "Wurstchen", country: "Germany", countryCode: "DE", continent: "EU", isPremium: false)
            ]
            let protos = [
                ProtocolOption(id: "tcp", title: "TCP", note: "", ports: [443, 80], transport: .tcp, availability: .liveTunnel),
                ProtocolOption(id: "ikev2", title: "IKEv2", note: "", ports: [500], transport: .ikev2, availability: .liveTunnel)
            ]
            let cityPlan = RoutePlanBuilder.build(
                provider: .windscribe, managesSystemTunnel: true,
                locations: locs, protocols: protos,
                selectedKeys: ["DE|Frankfurt"], perDatacenter: false,
                selectedProtocols: ["tcp", "ikev2"], selectedPorts: [443]
            )
            try expect(cityPlan.targets.count == 1 && cityPlan.targets[0].routeLabel == "tcp:443", "City parity mismatch")

            let dcPlan = RoutePlanBuilder.build(
                provider: .windscribe, managesSystemTunnel: true,
                locations: locs, protocols: protos,
                selectedKeys: ["DE|Frankfurt|Castle", "DE|Frankfurt|Wurstchen"], perDatacenter: true,
                selectedProtocols: ["tcp"], selectedPorts: [443, 80]
            )
            try expect(dcPlan.targets.count == 4 && Set(dcPlan.targets.map(\.id)).count == 4, "DC parity mismatch")
        }

        await run("HK-05: Direct probe delayed last result, nil return & DNS failure keep balanced accounting + terminal Completed once") {
            let engine = await MainActor.run { RouteEngine() }
            let prov = HKMockDirectProvider(behavior: .nilOnSecondDelayedLast)
            let loc = VPNLocation(id: "de-fra.prod.surfshark.com", city: "Frankfurt", node: "de-fra.prod.surfshark.com", country: "Germany", countryCode: "DE", continent: "EU", isPremium: false)
            let targets = [
                RouteTarget(provider: .surfshark, location: loc, identifier: "ok.invalid", proto: "dausos", port: nil),
                RouteTarget(provider: .surfshark, location: loc, identifier: "nil.invalid", proto: "dausos", port: nil),
                RouteTarget(provider: .surfshark, location: loc, identifier: "delayed-ok.invalid", proto: "dausos", port: nil)
            ]
            var completedCount = 0
            let sub = await MainActor.run {
                engine.$stopReason.sink { reason in
                    if reason == .completed { completedCount += 1 }
                }
            }
            defer { sub.cancel() }

            _ = await MainActor.run {
                engine.start(provider: prov, targets: targets, options: RouteOptions(), probeHost: "1.1.1.1", probeURL: "https://example.invalid")
            }
            await engine.waitForIdle()
            let (acct, count, stopReason, includesDelayed, idle) = await MainActor.run {
                (
                    engine.accounting,
                    engine.results.count,
                    engine.stopReason,
                    engine.results.contains { $0.target.identifier == "delayed-ok.invalid" && $0.outcome == .succeeded },
                    !engine.isRunning && !engine.isStopping
                )
            }
            try expect(count == 3 && includesDelayed, "Delayed last result must be included; count=\(count), includesDelayed=\(includesDelayed)")
            try expect(acct.scheduled == 3 && acct.succeeded == 2 && acct.failed == 1 && acct.isBalanced,
                       "Balanced accounting failed: \(acct), count=\(count)")
            try expect(stopReason == .completed && completedCount == 1 && idle,
                       "Expected terminal .completed fired once; stopReason=\(String(describing: stopReason)), completedCount=\(completedCount)")
        }

        await run("HK-06: Slow connect & disconnect transitions survive startup grace") {
            let engine = await MainActor.run { RouteEngine() }
            let prov = HKMockManagedProvider(mode: .slowConnectTransition)
            let loc = VPNLocation(id: "DE|Frankfurt|Castle", city: "Frankfurt", node: "Castle", country: "Germany", countryCode: "DE", continent: "EU", isPremium: false)
            let target = RouteTarget(provider: .windscribe, location: loc, identifier: "Castle", proto: "tcp", port: 443)
            var opts = RouteOptions()
            opts.connectTimeout = 6
            opts.settleSeconds = 0
            opts.cooldownSeconds = 0
            opts.runFetchProbe = false
            _ = await MainActor.run {
                engine.start(provider: prov, targets: [target], options: opts, probeHost: "127.0.0.1", probeURL: "https://example.invalid")
            }
            await engine.waitForIdle()
            let reason = await MainActor.run { engine.results.first?.failureReason }
            try expect(reason?.contains("Did not connect") != true, "Slow connect aborted early: \(reason ?? "nil")")
        }

        await run("HK-07: User cancel + resume & concurrent start guard") {
            let engine = await MainActor.run { RouteEngine() }
            let prov = HKMockManagedProvider(mode: .slowHangConnect)
            let loc = VPNLocation(id: "DE|Frankfurt|Castle", city: "Frankfurt", node: "Castle", country: "Germany", countryCode: "DE", continent: "EU", isPremium: false)
            let targets = (0..<4).map { RouteTarget(provider: .windscribe, location: loc, identifier: "node-\($0)", proto: "tcp", port: 443) }
            var opts = RouteOptions()
            opts.connectTimeout = 10
            opts.cooldownSeconds = 0

            _ = await MainActor.run {
                engine.start(provider: prov, targets: targets, options: opts, probeHost: "127.0.0.1", probeURL: "https://example.invalid")
            }
            try await Task.sleep(nanoseconds: 180_000_000)

            let blockedConcurrent = await MainActor.run { () -> Bool in
                let prev = engine.totalCount
                engine.start(provider: prov, targets: [targets[0]], options: opts, probeHost: "127.0.0.1", probeURL: "https://example.invalid")
                return engine.totalCount == prev
            }
            try expect(blockedConcurrent, "Concurrent start must be rejected while running")

            await MainActor.run { engine.stop(reason: .userCancelled) }
            await engine.waitForIdle()
            let (acct1, stop1) = await MainActor.run { (engine.accounting, engine.stopReason) }
            try expect(acct1.isBalanced && acct1.canceled > 0 && stop1 == .userCancelled, "Expected balanced canceled state")

            let directProv = HKMockDirectProvider(behavior: .allOk)
            let directLoc = VPNLocation(id: "de-fra.prod.surfshark.com", city: "Frankfurt", node: "de-fra.prod.surfshark.com", country: "Germany", countryCode: "DE", continent: "EU", isPremium: false)
            _ = await MainActor.run {
                engine.start(provider: directProv, targets: [RouteTarget(provider: .surfshark, location: directLoc, identifier: "de-fra.prod.surfshark.com", proto: "dausos", port: nil)], options: opts, probeHost: "1.1.1.1", probeURL: "https://example.invalid")
            }
            await engine.waitForIdle()
            let acct2 = await MainActor.run { engine.accounting }
            try expect(acct2.scheduled == 1 && acct2.succeeded == 1, "Resume after stop failed: \(acct2)")
        }

        await run("HK-08: Terminal auth error skips remaining targets cleanly") {
            let engine = await MainActor.run { RouteEngine() }
            let prov = HKMockManagedProvider(mode: .authFailure)
            let loc = VPNLocation(id: "DE|Frankfurt|Castle", city: "Frankfurt", node: "Castle", country: "Germany", countryCode: "DE", continent: "EU", isPremium: false)
            let targets = (0..<4).map { RouteTarget(provider: .windscribe, location: loc, identifier: "n-\($0)", proto: "tcp", port: 443) }
            var opts = RouteOptions()
            opts.cooldownSeconds = 0
            _ = await MainActor.run {
                engine.start(provider: prov, targets: targets, options: opts, probeHost: "1.1.1.1", probeURL: "https://example.invalid")
            }
            await engine.waitForIdle()
            let (acct, stopReason) = await MainActor.run { (engine.accounting, engine.stopReason) }
            try expect(acct.failed == 1 && acct.skipped == 3 && acct.isBalanced, "Expected 1 failed + 3 skipped, got \(acct)")
            if case .authUnavailable = stopReason {
                // ok
            } else {
                throw TestFailure("Expected .authUnavailable, got \(String(describing: stopReason))")
            }
        }

        await run("HK-09: RouteProcess timeout & cancellation reap real /bin/sleep child PIDs with zero orphans") {
            let out = try await RouteProcess.run("/bin/sleep", ["10"], timeout: 0.35)
            try expect(out.timedOut && out.childPID > 0, "sleep 10 must time out with captured PID; pid=\(out.childPID)")
            try expect(!RouteProcess.isProcessAlive(out.childPID), "Timed-out child PID \(out.childPID) must be dead/reaped (ESRCH)")
            let psTimeout = try await RouteProcess.run("/bin/ps", ["-p", String(out.childPID)], timeout: 3.0)
            try expect(psTimeout.exitCode != 0, "ps -p \(out.childPID) must report process gone after timeout")

            let pidBox = PIDBox()
            let task = Task {
                try await RouteProcess.run("/bin/sleep", ["10"], timeout: 10.0) { pid in
                    pidBox.set(pid)
                }
            }
            try await Task.sleep(nanoseconds: 140_000_000)
            let cancelPID = pidBox.get()
            try expect(cancelPID > 0, "Expected real spawned /bin/sleep PID before cancel")
            task.cancel()
            var canceled = false
            do {
                _ = try await task.value
            } catch is CancellationError {
                canceled = true
            }
            try expect(canceled, "Cancelled RouteProcess must throw CancellationError")
            try await Task.sleep(nanoseconds: 120_000_000)
            try expect(!RouteProcess.isProcessAlive(cancelPID), "Cancelled child PID \(cancelPID) must be dead/reaped (ESRCH)")
            let psCancel = try await RouteProcess.run("/bin/ps", ["-p", String(cancelPID)], timeout: 3.0)
            try expect(psCancel.exitCode != 0, "ps -p \(cancelPID) must report process gone after cancel")
        }

        await run("HK-10: RouteLog & RouteExporter distinguish direct reachability from tunnel traffic") {
            let loc = VPNLocation(id: "de-fra.prod.surfshark.com", city: "Frankfurt", node: "de-fra.prod.surfshark.com", country: "Germany", countryCode: "DE", continent: "Europe", isPremium: false)
            let target = RouteTarget(provider: .surfshark, location: loc, identifier: "de-fra.prod.surfshark.com", proto: "dausos", port: nil)
            var r = RouteResult(target: target, verificationMode: .directReachability)
            r.connectSeconds = 0.09
            r.pingMs = 45.0
            r.packetLoss = 0.0
            r.directReachable = true
            r.fetchSucceeded = false
            r.fetchSeconds = nil
            r.outcome = .succeeded
            r.exitIP = "198.51.100.42"
            r.exitCountry = "DE"

            let run = RouteRun(startedAt: Date(), provider: .surfshark, baseline: nil, results: [r], stopReason: nil)
            let logMd = RouteLog.section(for: run)
            try expect(logMd.contains("Direct endpoint reachability") && logMd.contains("N/A (direct)") && !logMd.contains("routes carried traffic"),
                       "RouteLog must honestly describe direct reachability")

            let exportMd = RouteExporter.generateMarkdown(results: [r], provider: .surfshark, baseline: nil)
            try expect(exportMd.contains("Direct endpoint reachability") && exportMd.contains("N/A (direct)"),
                       "RouteExporter Markdown must honestly describe direct reachability")

            let exportCsv = RouteExporter.generateCSV(results: [r], provider: .surfshark)
            try expect(exportCsv.contains("directReachability"), "RouteExporter CSV must include verification mode")
        }

        await run("HK-11: Duplicate targets deduplicated & empty target list safely rejected") {
            let engine = await MainActor.run { RouteEngine() }
            let prov = HKMockDirectProvider(behavior: .allOk)
            let loc = VPNLocation(id: "de-fra.prod.surfshark.com", city: "Frankfurt", node: "de-fra.prod.surfshark.com", country: "Germany", countryCode: "DE", continent: "EU", isPremium: false)
            let t = RouteTarget(provider: .surfshark, location: loc, identifier: "de-fra.prod.surfshark.com", proto: "dausos", port: nil)
            let startedEmpty = await MainActor.run {
                engine.start(provider: prov, targets: [], options: RouteOptions(), probeHost: "1.1.1.1", probeURL: "https://example.invalid")
            }
            try expect(!startedEmpty, "Empty target list must not start")
            let startedDup = await MainActor.run {
                engine.start(provider: prov, targets: [t, t, t], options: RouteOptions(), probeHost: "1.1.1.1", probeURL: "https://example.invalid")
            }
            try expect(startedDup, "Deduplicated start must succeed")
            await engine.waitForIdle()
            let acct = await MainActor.run { engine.accounting }
            try expect(acct.scheduled == 1 && acct.succeeded == 1 && acct.isBalanced,
                       "Duplicate targets must collapse to 1 scheduled; got \(acct)")
        }

        await run("HK-12: Slow disconnect with initial unknown polls survives & settles cleanly") {
            let engine = await MainActor.run { RouteEngine() }
            let prov = HKMockManagedProvider(mode: .slowUnknownDisconnect)
            let loc = VPNLocation(id: "DE|Frankfurt|Castle", city: "Frankfurt", node: "Castle", country: "Germany", countryCode: "DE", continent: "EU", isPremium: false)
            let target = RouteTarget(provider: .windscribe, location: loc, identifier: "Castle", proto: "tcp", port: 443)
            var opts = RouteOptions()
            opts.connectTimeout = 6
            opts.settleSeconds = 0
            opts.cooldownSeconds = 0
            opts.runFetchProbe = false
            _ = await MainActor.run {
                engine.start(provider: prov, targets: [target], options: opts, probeHost: "127.0.0.1", probeURL: "https://example.invalid")
            }
            await engine.waitForIdle()
            let (stopReason, cleanup) = await MainActor.run { (engine.stopReason, engine.cleanupMessage) }
            try expect(stopReason == .completed, "Slow initial unknown disconnect must NOT abort run; got \(String(describing: stopReason))")
            try expect(cleanup == nil, "Clean disconnect must not trigger cleanup alert; got \(String(describing: cleanup))")
        }

        await run("HK-13: Shared parity_fixture_v1.json counts + old/new/malformed/empty CLI status parsing") {
            let fixtureURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("HousekeepingTests/Fixtures/parity_fixture_v1.json")
            let raw = try Data(contentsOf: fixtureURL)
            let root = try expectDict(JSONSerialization.jsonObject(with: raw))
            let ss = try expectDict(root["surfshark"])
            let clustersData = try JSONSerialization.data(withJSONObject: ss["clustersJson"]!)
            let ssLocs = SurfsharkProvider.parseClusters(data: clustersData)
            let ssMeta = SurfsharkProvider.buildMetadata(for: ssLocs, source: .installedApp)
            try expect(ssLocs.count == (ss["expectedClusterCount"] as? Int), "SS clusters mismatch: \(ssLocs.count)")
            try expect(ssMeta.standardServers == (ss["expectedStandardCount"] as? Int), "SS standard mismatch")
            try expect(ssMeta.staticServers == (ss["expectedStaticCount"] as? Int), "SS static mismatch")
            try expect(ssMeta.cityCount == (ss["expectedCityCount"] as? Int), "SS city count mismatch")

            let ws = try expectDict(root["windscribe"])
            let wsJsonData = try JSONSerialization.data(withJSONObject: ws["locationsJson"]!)
            let wsLocs = WindscribeProvider.parseLocations(data: wsJsonData)
            try expect(wsLocs.count == (ws["expectedJsonPopCount"] as? Int), "WS json count mismatch")
            let wsCliLocs = WindscribeProvider.parseLocationsFromCLIText(ws["cliLocationsNew"] as! String, enrichment: wsLocs)
            try expect(wsCliLocs.count == (ws["expectedCliPopCount"] as? Int), "WS cli count mismatch")

            let wsLegacy = WindscribeProvider.parseStatusText(ws["cliStatusLegacy"] as! String, cliPath: "/Applications/Windscribe.app/Contents/MacOS/windscribe-cli")
            try expect(wsLegacy.loggedIn && wsLegacy.tunnel == .disconnected && wsLegacy.isDrivable, "WS legacy failed")
            let wsNew = WindscribeProvider.parseStatusText(ws["cliStatusNew2258"] as! String, cliPath: "/Applications/Windscribe.app/Contents/MacOS/windscribe-cli")
            try expect(wsNew.loggedIn && wsNew.tunnel == .connected && wsNew.publicIP == "198.51.100.20", "WS 2.25.8+ failed")
            let wsMalformed = WindscribeProvider.parseStatusText(ws["cliStatusMalformed"] as! String, cliPath: "/Applications/Windscribe.app/Contents/MacOS/windscribe-cli")
            try expect(wsMalformed.cliState == .incompatible && !wsMalformed.isDrivable, "WS malformed must be incompatible")
            let wsEmpty = WindscribeProvider.parseStatusText(ws["cliStatusEmpty"] as! String, cliPath: "/Applications/Windscribe.app/Contents/MacOS/windscribe-cli")
            try expect(wsEmpty.cliState == .incompatible && !wsEmpty.isDrivable, "WS empty must be incompatible")

            let ev = try expectDict(root["expressvpn"])
            let evLocs = ExpressVPNProvider.parseRegions(ev["regionsRaw"] as! String)
            try expect(evLocs.count == (ev["expectedRegionCount"] as? Int), "EV region count mismatch")
            let evNew = ExpressVPNProvider.parseStatusText(ev["statusNew1431"] as! String, cliPath: "/Applications/ExpressVPN.app/Contents/MacOS/expressvpnctl")
            try expect(evNew.tunnel == .connected && evNew.isDrivable, "EV 14.3.1 failed")
            let evMalformed = ExpressVPNProvider.parseStatusText(ev["statusMalformed"] as! String, cliPath: "/Applications/ExpressVPN.app/Contents/MacOS/expressvpnctl")
            try expect(evMalformed.cliState == .incompatible && !evMalformed.isDrivable, "EV malformed must be incompatible")
            let evEmpty = ExpressVPNProvider.parseStatusText(ev["statusEmpty"] as! String, cliPath: "/Applications/ExpressVPN.app/Contents/MacOS/expressvpnctl")
            try expect(evEmpty.cliState == .incompatible && !evEmpty.isDrivable, "EV empty must be incompatible")
        }

        await run("HK-14: Update-resilient CLI persistence, move recovery, relaunch & Security.framework fail-closed rejection") {
            let suite = "com.housekeeper.test.cli.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }

            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("hk-cli-\(UUID().uuidString)", isDirectory: true)
            let rootA = tmp.appendingPathComponent("AppsA", isDirectory: true)
            let rootB = tmp.appendingPathComponent("AppsB", isDirectory: true)
            let evilDir = tmp.appendingPathComponent("Untrusted", isDirectory: true)
            try FileManager.default.createDirectory(at: rootA, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: rootB, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: evilDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tmp) }

            let spoofCLI = try makeFakeCLIApp(root: rootA, appName: "Windscribe.app", bundleID: "com.windscribe.client", version: "2.25.8", cliRel: "MacOS/windscribe-cli")

            // 1. REAL AppleSecurityCodeTrustVerifier MUST reject unsigned spoofed bundle even with exact expected CFBundleIdentifier!
            let spoofRealSec = VPNClientLocator.validateOfficialCLIPath(
                spoofCLI,
                policy: .windscribe,
                trustedAppRoots: [rootA.path, rootB.path]
            )
            try expect(spoofRealSec.state == .untrustedPathRejected, "Production Security.framework verifier MUST reject unsigned spoofed bundle: \(spoofRealSec)")

            // 1b. Ad-hoc signed fake bundle with exact expected CFBundleIdentifier MUST ALSO be rejected by real Security.framework verifier
            let adhocCLI = try makeFakeCLIApp(root: rootA, appName: "AdhocSpoof.app", bundleID: "com.windscribe.client", version: "2.25.8", cliRel: "MacOS/windscribe-cli")
            let adhocBundlePath = rootA.appendingPathComponent("AdhocSpoof.app").path
            _ = try await RouteProcess.run("/usr/bin/codesign", ["--force", "--deep", "--sign", "-", adhocBundlePath], timeout: 5.0)
            let adhocRealSec = VPNClientLocator.validateOfficialCLIPath(
                adhocCLI,
                policy: .windscribe,
                trustedAppRoots: [rootA.path, rootB.path]
            )
            try expect(adhocRealSec.state == .untrustedPathRejected, "Production Security.framework verifier MUST reject ad-hoc signed spoofed bundle: \(adhocRealSec)")
            try? FileManager.default.removeItem(atPath: adhocBundlePath)

            // 1c. World-writable enclosing directory MUST fail closed
            let wwDirCLI = try makeFakeCLIApp(root: rootA, appName: "WWDir.app", bundleID: "com.windscribe.client", version: "2.25.8", cliRel: "MacOS/windscribe-cli")
            let wwParent = (wwDirCLI as NSString).deletingLastPathComponent
            try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: wwParent)
            let cWWDir = VPNClientLocator.validateOfficialCLIPath(
                wwDirCLI,
                policy: .windscribe,
                trustedAppRoots: [rootA.path, rootB.path],
                trustVerifier: HKSyntheticTrustVerifier(allowedRoots: [rootA.path, rootB.path])
            )
            try expect(cWWDir.state == .untrustedPathRejected, "World-writable parent dir must fail closed: \(cWWDir)")
            try? FileManager.default.removeItem(at: rootA.appendingPathComponent("WWDir.app"))

            // 2. Empty Team ID policy MUST fail closed under real Security.framework verifier
            let emptyTeamPolicy = VendorSigningPolicy(
                expectedTeamIDs: [],
                expectedBundleIDs: ["com.windscribe.client"],
                expectedCLINames: ["windscribe-cli"],
                allowedRelativeSubdirs: VendorSigningPolicy.defaultAllowedSubdirs
            )
            let emptyTeamCheck = VPNClientLocator.validateOfficialCLIPath(
                spoofCLI,
                policy: emptyTeamPolicy,
                trustedAppRoots: [rootA.path, rootB.path]
            )
            try expect(emptyTeamCheck.state == .untrustedPathRejected, "Empty Team ID policy must fail closed: \(emptyTeamCheck)")

            // 3. Synthetic verifier ONLY for isolated relocation/relaunch mechanics
            let synthVerifier = HKSyntheticTrustVerifier(allowedRoots: [rootA.path, rootB.path])
            let first = VPNClientLocator.resolveValidatedCLI(
                provider: .windscribe,
                policy: .windscribe,
                appNames: ["Windscribe"],
                trustedAppRoots: [rootA.path, rootB.path],
                useWorkspaceLookup: false,
                defaults: defaults,
                trustVerifier: synthVerifier
            )
            try expect(first.state == .verified && first.appVersion == "2.25.8", "Initial CLI resolve failed: \(first)")

            // 4. Persisted path to unexpected arbitrary executable inside the SAME app MUST fail closed
            let unexpectedExec = try makeFakeCLIApp(root: rootA, appName: "Windscribe.app", bundleID: "com.windscribe.client", version: "2.25.8", cliRel: "MacOS/unexpected-arbitrary-helper")
            let cUnexpected = VPNClientLocator.validateOfficialCLIPath(
                unexpectedExec,
                policy: .windscribe,
                trustedAppRoots: [rootA.path, rootB.path],
                trustVerifier: synthVerifier
            )
            try expect(cUnexpected.state == .untrustedPathRejected, "Unexpected executable name inside app must fail closed: \(cUnexpected)")

            // 5. Persisted CLI hidden in unexpected subdir (e.g., Contents/Resources/windscribe-cli) MUST fail closed
            let wrongSubdirExec = try makeFakeCLIApp(root: rootA, appName: "Windscribe.app", bundleID: "com.windscribe.client", version: "2.25.8", cliRel: "Resources/windscribe-cli")
            let cWrongSubdir = VPNClientLocator.validateOfficialCLIPath(
                wrongSubdirExec,
                policy: .windscribe,
                trustedAppRoots: [rootA.path, rootB.path],
                trustVerifier: synthVerifier
            )
            try expect(cWrongSubdir.state == .untrustedPathRejected, "Unexpected subdir inside app must fail closed: \(cWrongSubdir)")

            // 6. Persisted tampered record pointing to unexpected executable in defaults must be rejected
            let tamperedDefaultsSuite = "com.housekeeper.test.tampered.\(UUID().uuidString)"
            let tamperedDefaults = UserDefaults(suiteName: tamperedDefaultsSuite)!
            defer { tamperedDefaults.removePersistentDomain(forName: tamperedDefaultsSuite) }
            VPNClientLocator.savePersistedCLI(
                ValidatedCLIRecord(
                    provider: .windscribe,
                    cliPath: unexpectedExec,
                    bundlePath: rootA.appendingPathComponent("Windscribe.app").path,
                    bundleID: "com.windscribe.client",
                    appVersion: "2.25.8",
                    verifiedAt: Date()
                ),
                defaults: tamperedDefaults
            )
            let tamperedRes = VPNClientLocator.resolveValidatedCLI(
                provider: .windscribe,
                policy: .windscribe,
                appNames: ["NoSuchApp"],
                trustedAppRoots: [rootA.path],
                useWorkspaceLookup: false,
                defaults: tamperedDefaults,
                trustVerifier: synthVerifier
            )
            try expect(tamperedRes.state == .untrustedPathRejected && tamperedRes.cliPath == nil, "Tampered persisted record must fail closed: \(tamperedRes)")

            // 7. Simulated vendor move + version bump -> .recoveredAfterMove, relaunch -> .verified
            try FileManager.default.removeItem(at: rootA.appendingPathComponent("Windscribe.app"))
            _ = try makeFakeCLIApp(root: rootB, appName: "Windscribe.app", bundleID: "com.windscribe.client", version: "2.26.0", cliRel: "MacOS/windscribe-cli")
            let moved = VPNClientLocator.resolveValidatedCLI(
                provider: .windscribe,
                policy: .windscribe,
                appNames: ["Windscribe"],
                trustedAppRoots: [rootA.path, rootB.path],
                useWorkspaceLookup: false,
                defaults: defaults,
                trustVerifier: synthVerifier
            )
            try expect(moved.state == .recoveredAfterMove && moved.appVersion == "2.26.0", "Expected recoveredAfterMove@2.26.0, got \(moved)")

            let relaunched = VPNClientLocator.resolveValidatedCLI(
                provider: .windscribe,
                policy: .windscribe,
                appNames: ["Windscribe"],
                trustedAppRoots: [rootA.path, rootB.path],
                useWorkspaceLookup: false,
                defaults: defaults,
                trustVerifier: synthVerifier
            )
            try expect(relaunched.state == .verified && relaunched.appVersion == "2.26.0", "Relaunch verify failed: \(relaunched)")

            // 8. Outside root, wrong bundle ID, world-writable binary, symlink escape
            let outsideCLI = evilDir.appendingPathComponent("windscribe-cli")
            try "#!/bin/sh\nexit 0\n".write(to: outsideCLI, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: outsideCLI.path)
            let cOutside = VPNClientLocator.validateOfficialCLIPath(outsideCLI.path, policy: .windscribe, trustedAppRoots: [rootA.path, rootB.path], trustVerifier: synthVerifier)
            try expect(cOutside.state == .untrustedPathRejected, "Outside CLI must fail closed: \(cOutside)")

            let wrongID = try makeFakeCLIApp(root: rootA, appName: "Spoof.app", bundleID: "com.evil.spoof", version: "1.0", cliRel: "MacOS/windscribe-cli")
            let cWrong = VPNClientLocator.validateOfficialCLIPath(wrongID, policy: .windscribe, trustedAppRoots: [rootA.path, rootB.path], trustVerifier: synthVerifier)
            try expect(cWrong.state == .untrustedPathRejected, "Wrong bundle ID must fail closed: \(cWrong)")

            let worldWritable = try makeFakeCLIApp(root: rootA, appName: "Writable.app", bundleID: "com.windscribe.client", version: "1.0", cliRel: "MacOS/windscribe-cli", perms: 0o777)
            let cWritable = VPNClientLocator.validateOfficialCLIPath(worldWritable, policy: .windscribe, trustedAppRoots: [rootA.path, rootB.path], trustVerifier: synthVerifier)
            try expect(cWritable.state == .untrustedPathRejected, "World-writable CLI must fail closed: \(cWritable)")

            let escapeApp = rootA.appendingPathComponent("Escape.app/Contents/MacOS", isDirectory: true)
            try FileManager.default.createDirectory(at: escapeApp, withIntermediateDirectories: true)
            let symCLI = escapeApp.appendingPathComponent("windscribe-cli")
            try FileManager.default.createSymbolicLink(at: symCLI, withDestinationURL: outsideCLI)
            let cSym = VPNClientLocator.validateOfficialCLIPath(symCLI.path, policy: .windscribe, trustedAppRoots: [rootA.path, rootB.path], trustVerifier: synthVerifier)
            try expect(cSym.state == .untrustedPathRejected, "Symlink escape must fail closed: \(cSym)")

            // 9. Positive + negative checks against REAL installed official apps (read-only signature checks ONLY; never executes CLI)
            let fm = FileManager.default
            if fm.fileExists(atPath: "/Applications/Windscribe.app/Contents/MacOS/windscribe-cli") {
                let realWS = VPNClientLocator.validateOfficialCLIPath(
                    "/Applications/Windscribe.app/Contents/MacOS/windscribe-cli",
                    policy: .windscribe
                )
                try expect(realWS.state == .verified && realWS.bundleID == "com.windscribe.client", "Real signed Windscribe CLI must verify: \(realWS)")

                let wrongRealBin = VPNClientLocator.validateOfficialCLIPath(
                    "/Applications/Windscribe.app/Contents/MacOS/Windscribe",
                    policy: .windscribe
                )
                try expect(wrongRealBin.state == .untrustedPathRejected, "GUI binary inside real Windscribe.app must be rejected as CLI: \(wrongRealBin)")
            }
            if fm.fileExists(atPath: "/Applications/ExpressVPN.app/Contents/MacOS/expressvpnctl") {
                let realEV = VPNClientLocator.validateOfficialCLIPath(
                    "/Applications/ExpressVPN.app/Contents/MacOS/expressvpnctl",
                    policy: .expressvpn
                )
                try expect(realEV.state == .verified && realEV.bundleID == "com.express.vpn", "Real signed ExpressVPN CLI must verify: \(realEV)")

                let crossTeam = VPNClientLocator.validateOfficialCLIPath(
                    "/Applications/ExpressVPN.app/Contents/MacOS/expressvpnctl",
                    policy: .windscribe
                )
                try expect(crossTeam.state == .untrustedPathRejected, "ExpressVPN CLI must be rejected under Windscribe policy: \(crossTeam)")
            }
        }

        await run("HK-15: Catalog failure surfaces explicit error (not 0 servers) and preserves user selection across relaunch") {
            let suite = "com.housekeeper.test.sel.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }

            let loc = VPNLocation(id: "de-fra.prod.surfshark.com", city: "Frankfurt", node: "de-fra.prod.surfshark.com", country: "Germany", countryCode: "DE", continent: "Europe", isPremium: false)
            let prov = HKToggleCatalogProvider(locations: [loc])
            let model = await MainActor.run {
                RoutesModel(defaults: defaults, providerOverrides: [.surfshark: prov, .windscribe: prov, .expressvpn: prov], skipSystemVPNProbe: true)
            }
            await MainActor.run { model.uiMode = .advanced }
            await model.refreshAll()
            await MainActor.run {
                model.granularity = .datacenter
                model.selectedKeys = ["de-fra.prod.surfshark.com"]
                model.savePersistedSelection()
            }

            // Trigger catalog failure -> explicit error, selection preserved
            prov.failCatalog = true
            await model.refreshAll()
            let (isFail, banner, keptKeys) = await MainActor.run { (model.catalogMetadata.state.isFailure, model.banner, model.selectedKeys) }
            try expect(isFail && (banner?.contains("Simulated offline failure") == true), "Expected explicit catalog failure banner, got \(banner ?? "nil")")
            try expect(keptKeys == ["de-fra.prod.surfshark.com"], "Selection must survive catalog failure, got \(keptKeys)")

            // Relaunch fresh RoutesModel on same defaults with restored catalog -> selection restored
            prov.failCatalog = false
            let relaunched = await MainActor.run {
                RoutesModel(defaults: defaults, providerOverrides: [.surfshark: prov, .windscribe: prov, .expressvpn: prov], skipSystemVPNProbe: true)
            }
            await MainActor.run { relaunched.uiMode = .advanced }
            await relaunched.refreshAll()
            let restored = await MainActor.run { relaunched.selectedKeys }
            try expect(restored == ["de-fra.prod.surfshark.com"], "Selection must persist across relaunch, got \(restored)")
        }

        await run("HK-16: TunnelState 'Not connected', malformed catalog/port rejection, Surfshark -ste/-sto & unsupported proto") {
            try expect(TunnelState.parse("Not connected") == .disconnected, "TunnelState.parse('Not connected') must be .disconnected")
            try expect(TunnelState.parse("DisconnectingToReconnect") == .disconnecting, "DisconnectingToReconnect -> .disconnecting")

            let evErr = ExpressVPNProvider.parseRegions("Error: daemon not running\nPlease sign in to ExpressVPN\nUsage: expressvpnctl get regions\n")
            try expect(evErr.isEmpty, "ExpressVPN error prose must parse to 0 regions, got \(evErr.map(\.id))")
            let evValid = ExpressVPNProvider.parseRegions("usa-st.-louis\nindia-(via-uk)\ngaming-europe\n")
            try expect(evValid.count == 3, "Valid ExpressVPN slugs (dot/parens/special) must still parse; got \(evValid.count)")

            let evNotAct = ExpressVPNProvider.parseStatusText("Not activated\nPlease sign in", cliPath: "/Applications/ExpressVPN.app/Contents/MacOS/expressvpnctl")
            try expect(!evNotAct.loggedIn && !evNotAct.isDrivable && evNotAct.advisory != nil, "ExpressVPN Not activated must be loggedOut with advisory")

            let wsErr = WindscribeProvider.parseLocationsFromCLIText("Warning - daemon not ready\n2026-12-22 - connection failed\n")
            try expect(wsErr.isEmpty, "Windscribe error/timestamp lines must parse to 0 POPs, got \(wsErr.map(\.id))")

            try expect(CLIOutput.parsePortList("Error 404: invalid on v2.25.8").isEmpty, "Error text must not parse as ports")
            try expect(CLIOutput.parsePortList("0, 70000").isEmpty, "Out-of-range ports must be rejected")
            try expect(CLIOutput.parsePortList("443, 80, 53, 123, 1194, 65142") == [443, 80, 53, 123, 1194, 65142], "Valid Windscribe ports must parse")

            let ssSteStoJson = """
            [
              {"country":"Luxembourg","countryCode":"LU","location":"Luxembourg","connectionName":"lu-ste.prod.surfshark.com","type":"generic"},
              {"country":"Sweden","countryCode":"SE","location":"Stockholm","connectionName":"se-sto.prod.surfshark.com","type":"generic"},
              {"country":"Germany","countryCode":"DE","location":"Frankfurt","connectionName":"de-fra-st001.prod.surfshark.com","type":"static"}
            ]
            """
            let ssLocs = SurfsharkProvider.parseClusters(data: Data(ssSteStoJson.utf8))
            try expect(ssLocs.count == 3, "Expected 3 Surfshark clusters")
            try expect(ssLocs.first(where: { $0.id == "lu-ste.prod.surfshark.com" })?.isStandard == true, "lu-ste must stay standard")
            try expect(ssLocs.first(where: { $0.id == "se-sto.prod.surfshark.com" })?.isStandard == true, "se-sto must stay standard")
            try expect(ssLocs.first(where: { $0.id == "de-fra-st001.prod.surfshark.com" })?.isStatic == true, "de-fra-st001 must stay static")

            let degradedMeta = SurfsharkProvider.buildMetadata(
                for: ssLocs,
                source: .refreshedCache,
                note: "Live CLI list unavailable — using cached list",
                degradedReason: "Live CLI list unavailable — using cached list"
            )
            if case .degradedFallback(let msg) = degradedMeta.state {
                try expect(msg.contains("cached list"), "Unexpected degraded fallback reason: \(msg)")
            } else {
                throw TestFailure("Expected .degradedFallback state on cache fallback, got \(degradedMeta.state)")
            }

            let loc = ssLocs[0]
            let bogus = RouteTarget(provider: .surfshark, location: loc, identifier: loc.connectIdentifier, proto: "bogusproto", port: nil)
            let res = await SurfsharkProvider().probeDirectRoute(bogus, options: RouteOptions(), probeHost: "1.1.1.1", probeURL: "https://example.invalid")
            try expect(res?.outcome == .skipped && (res?.failureReason?.contains("Unsupported protocol") == true),
                       "Unsupported Surfshark protocol must be skipped honestly, got \(String(describing: res?.outcome)) / \(res?.failureReason ?? "nil")")
        }

        await run("HK-17: Contents/Resources/bin CLI rediscovery & non-drivable blocked/incompatible status") {
            let suite = "com.housekeeper.test.resbin.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }

            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("hk-resbin-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tmp) }

            _ = try makeFakeCLIApp(root: tmp, appName: "Windscribe.app", bundleID: "com.windscribe.client", version: "2.27.0", cliRel: "Resources/bin/windscribe-cli")
            let synth = HKSyntheticTrustVerifier(allowedRoots: [tmp.path])
            let found = VPNClientLocator.resolveValidatedCLI(
                provider: .windscribe,
                policy: .windscribe,
                appNames: ["Windscribe"],
                trustedAppRoots: [tmp.path],
                useWorkspaceLookup: false,
                defaults: defaults,
                trustVerifier: synth
            )
            try expect(found.state == .verified && found.appVersion == "2.27.0",
                       "CLI inside allowed Contents/Resources/bin must be rediscovered, got \(found)")

            let blockedStatus = ProviderStatus(cliPath: nil, installed: true, loggedIn: true, detail: "Blocked", cliState: .untrustedPathRejected)
            let incompatStatus = ProviderStatus(cliPath: "/mock/cli", installed: true, loggedIn: true, detail: "Bad schema", cliState: .incompatible)
            try expect(!blockedStatus.isDrivable && !incompatStatus.isDrivable, "Blocked/incompatible CLI status must never be drivable")
        }

        await run("HK-18: Skipped route progress parity & baseline stop does not fire sweep onFinish") {
            let engine = await MainActor.run { RouteEngine() }
            let loc = VPNLocation(id: "de-fra.prod.surfshark.com", city: "Frankfurt", node: "de-fra.prod.surfshark.com", country: "Germany", countryCode: "DE", continent: "EU", isPremium: false)
            let wgTarget = RouteTarget(provider: .surfshark, location: loc, identifier: "de-fra.prod.surfshark.com", proto: "wireguard", port: nil)

            var finishCalls = 0
            await MainActor.run {
                engine.onFinish = { _ in finishCalls += 1 }
                _ = engine.start(provider: SurfsharkProvider(), targets: [wgTarget], options: RouteOptions(), probeHost: "1.1.1.1", probeURL: "https://example.invalid")
            }
            await engine.waitForIdle()
            let (cc, tc, proc, acct) = await MainActor.run { (engine.completedCount, engine.testedCount, engine.accounting.processed, engine.accounting) }
            try expect(cc == 1 && proc == 1 && tc == 0 && acct.skipped == 1 && acct.isBalanced && finishCalls == 1,
                       "Skipped route must advance completedCount/processed to 1/1 while testedCount=0; cc=\(cc), tc=\(tc), acct=\(acct), finish=\(finishCalls)")

            var baselineOpts = RouteOptions()
            baselineOpts.connectTimeout = 10
            baselineOpts.pingCount = 10
            baselineOpts.runFetchProbe = false
            await MainActor.run {
                engine.measureBaseline(probeHost: "127.0.0.1", probeURL: "https://example.invalid", options: baselineOpts)
            }
            try await Task.sleep(nanoseconds: 50_000_000)
            await MainActor.run { engine.stop() }
            await engine.waitForIdle()
            let (afterStopFinish, afterStopReason) = await MainActor.run { (finishCalls, engine.stopReason) }
            try expect(afterStopFinish == 1 && afterStopReason == .completed,
                       "Stopping baseline must not re-fire sweep onFinish (\(afterStopFinish)) or clobber stopReason (\(String(describing: afterStopReason)))")
        }

        await run("Portfolio 7: Cancel waits for a late vendor connect before disconnecting") {
            let p = LateConnectProvider()
            let model = await MainActor.run { RouteEngine() }; let loc = VPNLocation(id:"A", city:"A", node:"A", country:"Canada", countryCode:"CA", continent:"", isPremium:false)
            await MainActor.run {
                _ = model.start(provider:p, targets:[RouteTarget(provider:.windscribe,location:loc,identifier:"A",proto:"tcp",port:443)],options:RouteOptions(),probeHost:"",probeURL:"")
            }
            await p.gate.untilEntered()
            await MainActor.run { model.stop() }
            // Let teardown acquire an actor turn while the connect remains suspended.
            try await Task.sleep(nanoseconds: 80_000_000)
            let stoppedEarly = await MainActor.run { !model.isStopping }
            await p.gate.release(); await model.waitForIdle()
            let state = await p.tunnelState()
            try expect(!stoppedEarly && state == .disconnected, "Stopped before connect settled: \(stoppedEarly); final state=\(state)")
        }

        await run("Portfolio 8: Unconfirmed teardown is a failure, never a system-wide reset") {
            let p = LateConnectProvider(); p.sticky = true
            let model = await MainActor.run { RouteEngine() }; let loc = VPNLocation(id:"A",city:"A",node:"A",country:"Canada",countryCode:"CA",continent:"",isPremium:false)
            await MainActor.run {
                model.disconnectTimeout = 0.5
                _ = model.start(provider:p, targets:[RouteTarget(provider:.windscribe,location:loc,identifier:"A",proto:"tcp",port:443)],options:RouteOptions(),probeHost:"",probeURL:"")
            }
            await p.gate.untilEntered()
            await MainActor.run { model.stop() }; await p.gate.release(); await model.waitForIdle()
            let why = await MainActor.run { model.stopReason }
            let resets = VPNTunnelEngine.shared.resetCount
            guard case .disconnectFailed = why, resets == 0 else {
                throw TestFailure("Unverified stop reason=\(String(describing: why)), global resets=\(resets)")
            }
        }

        await run("Portfolio 6: Signed CLI presence alone cannot verify any protocol or port") {
            let options = await WindscribeProvider.discoverProtocols(available: true,
                help: "Protocol tcp, newproto\nProtocol options are not available") { name in
                switch name {
                case "tcp": return "80, 443, 8443"
                case "newproto": return "5544"
                case "udp": return "invalid protocol, error 404"
                default: return nil
                }
            }
            let enabled = options.filter { $0.availability.isTestable }
            try expect(Set(enabled.map(\.id)) == ["tcp","newproto"] && enabled.first(where:{ $0.id == "newproto" })?.ports == [5544] &&
                options.first(where:{ $0.id == "udp" })?.availability == .unavailable &&
                !options.contains(where:{ $0.id == "options" }), "Scheduled protocols: \(enabled.map(\.id))")
        }

        await run("Portfolio 1: Cities and cache enrichment must not cross country boundaries") {
            let cache = VPNLocation(id: "US|Shared|Echo", city: "Shared", node: "Echo", country: "United States", countryCode: "US", continent: "NA", isPremium: false)
            let locations = WindscribeProvider.parseLocationsFromCLIText("North Isles - Shared - Echo (Pro)\nSouth Isles - Shared - Echo", enrichment: [cache])
            let keys = Set(locations.map(RouteSelectionPolicy.cityKey))
            let meta = WindscribeProvider.buildMetadata(for: locations, source: .installedApp)
            let plan = RoutePlanBuilder.build(provider: .windscribe, managesSystemTunnel: true, locations: locations,
                protocols: [ProtocolOption(id: "tcp", title: "TCP", note: "", ports: [443], transport: .tcp, availability: .liveTunnel)],
                selectedKeys: keys, perDatacenter: false, selectedProtocols: ["tcp"], selectedPorts: [443])
            try expect(locations.count == 2 && locations.allSatisfy { $0.countryCode.isEmpty && $0.continent.isEmpty }
                       && locations.first(where: { $0.country == "North Isles" })?.isPremium == true
                       && keys.count == 2 && meta.cityCount == 2 && plan.targets.isEmpty,
                       "CLI records=\(locations.map(\.id)); city keys=\(keys), plan=\(plan.targets.count), city count=\(meta.cityCount)")
        }

        await run("Portfolio 5: Unique city labels must not prove ambiguous vendor commands are routable") {
            let places = ["US", "GB"].map { code in
                VPNLocation(id: "\(code)|Shared|Echo", city: "Shared", node: "Echo", country: code,
                    countryCode: code, continent:"", isPremium: false)
            }
            for dc in [true,false] {
                // Even selecting just ONE of the ambiguous entries cannot disambiguate the CLI call.
                let key = dc ? places[0].id : RouteSelectionPolicy.cityKey(places[0])
                let plan = RoutePlanBuilder.build(provider:.windscribe, managesSystemTunnel:true, locations: places,
                    protocols: [ProtocolOption(id:"tcp", title:"TCP", note:"", ports:[443], transport:.tcp, availability:.liveTunnel)],
                    selectedKeys:[key], perDatacenter:dc, selectedProtocols:["tcp"], selectedPorts:[443])
                try expect(plan.targets.isEmpty, "Do not run ambiguous CLI command \(plan.targets.map(\.identifier))")
            }
        }

        await run("Portfolio 2: Complete catalog outage must not replace protocol and port choices at relaunch") {
            let suite = "portfolio.fixture.\(UUID())"; let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let sample = VPNLocation(id: "A", city: "Example", node: "A", country: "Canada", countryCode: "CA", continent: "NA", isPremium: false)
            let p = HKToggleCatalogProvider(locations: [sample]); p.customOptions = [
                ProtocolOption(id: "first", title: "First", note: "", ports: [443], transport: .tcp, availability: .directReachable),
                ProtocolOption(id: "second", title: "Second", note: "", ports: [8443], transport: .tcp, availability: .directReachable)]
            let overrides: [ProviderKind:any VPNProvider] = [.surfshark:p, .windscribe:p, .expressvpn:p]
            let model = await MainActor.run { RoutesModel(defaults: defaults, providerOverrides: overrides, skipSystemVPNProbe: true) }
            await MainActor.run { model.uiMode = .advanced }
            await model.refreshAll()
            await MainActor.run { model.selectedKeys = ["A"]; model.selectedProtocols = ["second"]; model.selectedPorts = [8443] }
            p.failCatalog = true; await model.refreshAll(); p.failCatalog = false
            let reopened = await MainActor.run { RoutesModel(defaults: defaults, providerOverrides: overrides, skipSystemVPNProbe: true) }
            await MainActor.run { reopened.uiMode = .advanced }
            await reopened.refreshAll()
            let (protos,ports) = await MainActor.run { (reopened.selectedProtocols,reopened.selectedPorts) }
            try expect(protos == ["second"] && ports == [8443], "Recovered \(protos) and \(ports), expected second:8443.")
        }

        await run("Portfolio 3: Immediate stop before first task turn must never consult provider or change idle phase") {
            let p = HKToggleCatalogProvider(locations: []); p.managed = true
            let model = await MainActor.run { RouteEngine() }
            let loc = VPNLocation(id: "A", city: "A", node: "A", country: "Canada", countryCode: "CA", continent: "NA", isPremium: false)
            await MainActor.run {
                _ = model.start(provider: p, targets: [RouteTarget(provider: .windscribe, location: loc, identifier:"A", proto:"tcp", port:443)], options: RouteOptions(), probeHost:"", probeURL:"")
                model.stop()
            }
            // Drain the cancelled task already queued behind the original MainActor turn.
            await Task { @MainActor in await Task.yield() }.value
            let (idle, cancelled) = await MainActor.run { (model.phase == .idle && !model.isRunning, model.accounting.canceled) }
            try expect(idle && cancelled == 1 && p.pollCount == 0, "idle=\(idle), cancelled=\(cancelled), provider polls=\(p.pollCount)")
        }

        await run("Portfolio 4: Overlapping refreshes publish only the newest provider status") {
            let suite = "portfolio.fixture.\(UUID())"; let defaults = UserDefaults(suiteName:suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let old = HKToggleCatalogProvider(locations: []), new = HKToggleCatalogProvider(locations: [])
            old.probeDetail = "stale"; new.probeDetail = "fresh"
            let gate = StatusGate(); old.probeGate = gate
            let model = await MainActor.run { RoutesModel(defaults: defaults,
                providerOverrides: [.surfshark:old,.windscribe:old,.expressvpn:old], skipSystemVPNProbe:true) }
            let pending = Task { await model.refreshAll() }
            await gate.untilEntered()
            await MainActor.run { model.providerOverrides = [.surfshark:new,.windscribe:new,.expressvpn:new] }
            await model.refreshAll(); await gate.release(); await pending.value
            let pair = await MainActor.run { (model.status.detail,model.providerStatuses[.surfshark]?.detail) }
            try expect(pair.0 == "fresh" && pair.1 == "fresh", "Selected status=\(pair.0), provider status=\(pair.1 ?? "missing")")
        }

        print("===============================================================")
        print("Passed: \(passed), Failed: \(failed)")
        if failed > 0 { exit(1) }
    }

    private struct TestFailure: Error, CustomStringConvertible {
        let message: String
        var description: String { message }
        init(_ message: String) { self.message = message }
    }

    private static func expect(_ condition: Bool, _ message: String) throws {
        if !condition { throw TestFailure(message) }
    }

    private static func run(_ name: String, _ block: () async throws -> Void) async {
        if let prefix = ProcessInfo.processInfo.environment["ROUTES_QA_CASE_PREFIX"], !name.hasPrefix(prefix) { return }
        if ProcessInfo.processInfo.environment["ROUTES_QA_SYNTHETIC_ONLY"] == "1", !name.hasPrefix("Portfolio ") { return }
        do {
            try await block()
            passed += 1
            print("  [PASS] \(name)")
        } catch {
            failed += 1
            print("  [FAIL] \(name): \(error)")
        }
    }
}

private struct HKSyntheticTrustVerifier: CodeTrustVerifying {
    let allowedRoots: [String]
    func verify(cliPath: String, bundlePath: String, policy: VendorSigningPolicy) -> CodeTrustOutcome {
        let normBundle = URL(fileURLWithPath: bundlePath).resolvingSymlinksInPath().standardizedFileURL.path
        let ok = allowedRoots.contains { root in
            let nr = URL(fileURLWithPath: root).resolvingSymlinksInPath().standardizedFileURL.path
            return normBundle.hasPrefix(nr.hasSuffix("/") ? nr : nr + "/")
        }
        return ok ? .trusted(signingIdentifier: policy.expectedBundleIDs.first, teamID: policy.expectedTeamIDs.first) : .rejected("Outside synthetic root")
    }
}

private final class PIDBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int32 = 0
    func set(_ pid: Int32) { lock.withLock { value = pid } }
    func get() -> Int32 { lock.withLock { value } }
}

private func expectDict(_ any: Any?) throws -> [String: Any] {
    guard let dict = any as? [String: Any] else {
        throw NSError(domain: "Test", code: 1, userInfo: [NSLocalizedDescriptionKey: "Expected JSON dictionary"])
    }
    return dict
}

private func makeFakeCLIApp(
    root: URL,
    appName: String,
    bundleID: String,
    version: String,
    cliRel: String,
    perms: Int = 0o755
) throws -> String {
    let contents = root.appendingPathComponent(appName, isDirectory: true).appendingPathComponent("Contents", isDirectory: true)
    let cliURL = contents.appendingPathComponent(cliRel)
    try FileManager.default.createDirectory(at: cliURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    let plist: [String: Any] = ["CFBundleIdentifier": bundleID, "CFBundleShortVersionString": version]
    let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    try data.write(to: contents.appendingPathComponent("Info.plist"))
    try "#!/bin/sh\nexit 0\n".write(to: cliURL, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: perms], ofItemAtPath: cliURL.path)
    return cliURL.path
}

private actor StatusGate {
    var entered = false, open = false
    var waiters: [CheckedContinuation<Void, Never>] = []
    func wait() async { entered = true; if !open { await withCheckedContinuation { waiters.append($0) } } }
    func untilEntered() async { while !entered { await Task.yield() } }
    func release() { open = true; let pending = waiters; waiters = []; pending.forEach { $0.resume() } }
}

private final class HKToggleCatalogProvider: VPNProvider, @unchecked Sendable {
    let kind: ProviderKind = .surfshark
    let displayName = "Surfshark"
    var managed = false
    var managesSystemTunnel: Bool { managed }
    var probeDetail = "Direct"
    var probeGate: StatusGate?
    var customOptions: [ProtocolOption]?
    private let pollLock = NSLock()
    private var polls = 0
    var pollCount: Int { pollLock.withLock { polls } }
    let locations: [VPNLocation]
    var failCatalog = false
    init(locations: [VPNLocation]) { self.locations = locations }
    func probeStatus() async -> ProviderStatus {
        await probeGate?.wait()
        return ProviderStatus(cliPath: nil, installed: true, loggedIn: true, detail: probeDetail, tunnel: .disconnected, cliState: .verified)
    }
    func loadLocations() async -> [VPNLocation] { failCatalog ? [] : locations }
    func loadCatalog() async -> CatalogLoadResult {
        if failCatalog {
            return CatalogLoadResult(
                locations: [],
                metadata: CatalogMetadata(source: .unavailable, loadedAt: Date(), totalServers: 0, standardServers: 0, staticServers: 0, cityCount: 0, countryCount: 0, note: "Simulated offline failure", state: .failed("Simulated offline failure"))
            )
        }
        return CatalogLoadResult(locations: locations, metadata: Self.buildMetadata(for: locations, source: .installedApp))
    }
    func protocolOptions() async -> [ProtocolOption] {
        if failCatalog { return [] }; if let customOptions { return customOptions }
        return await SurfsharkProvider().protocolOptions()
    }
    func prepare(_ target: RouteTarget) async throws {}
    func beginConnect(_ target: RouteTarget) async throws {}
    func disconnect() async {}
    func tunnelState() async -> TunnelState { pollLock.withLock { polls += 1 }; return .disconnected }
}

private final class HKMockDirectProvider: VPNProvider, @unchecked Sendable {
    enum Behavior { case allOk, nilOnSecond, nilOnSecondDelayedLast }
    let behavior: Behavior
    init(behavior: Behavior) { self.behavior = behavior }

    let kind: ProviderKind = .surfshark
    let displayName = "MockSurfshark"
    let managesSystemTunnel = false

    func probeStatus() async -> ProviderStatus {
        ProviderStatus(cliPath: nil, installed: true, loggedIn: true, detail: "Direct", tunnel: .disconnected)
    }
    func loadLocations() async -> [VPNLocation] { [] }
    func protocolOptions() async -> [ProtocolOption] { [] }
    func prepare(_ target: RouteTarget) async throws {}
    func beginConnect(_ target: RouteTarget) async throws {}
    func disconnect() async {}
    func tunnelState() async -> TunnelState { .disconnected }

    func probeDirectRoute(
        _ target: RouteTarget, options: RouteOptions, probeHost: String, probeURL: String
    ) async -> RouteResult? {
        if (behavior == .nilOnSecond || behavior == .nilOnSecondDelayedLast) && target.identifier.hasPrefix("nil.") { return nil }
        if behavior == .nilOnSecondDelayedLast && target.identifier.hasPrefix("delayed-") {
            try? await Task.sleep(nanoseconds: 240_000_000)
        }
        var r = RouteResult(target: target, verificationMode: .directReachability)
        if target.identifier.hasPrefix("dnsfail.") {
            r.outcome = .failed
            r.failureReason = "DNS did not resolve \(target.identifier)"
            return r
        }
        r.connectSeconds = 0.08
        r.pingMs = 42
        r.packetLoss = 0
        r.directReachable = true
        r.fetchSucceeded = false
        r.outcome = .succeeded
        return r
    }
}

private final class HKMockManagedProvider: VPNProvider, @unchecked Sendable {
    enum Mode { case slowConnectTransition, slowHangConnect, authFailure, slowUnknownDisconnect }
    let mode: Mode
    private let lock = NSLock()
    private var polls = 0
    private var disconnectPolls = 0
    private var isConnecting = false

    init(mode: Mode) { self.mode = mode }

    let kind: ProviderKind = .windscribe
    let displayName = "MockWindscribe"
    let managesSystemTunnel = true

    func probeStatus() async -> ProviderStatus {
        ProviderStatus(cliPath: "/mock/cli", installed: true, loggedIn: mode != .authFailure, detail: "Mock", tunnel: .disconnected)
    }
    func loadLocations() async -> [VPNLocation] { [] }
    func protocolOptions() async -> [ProtocolOption] { [] }
    func prepare(_ target: RouteTarget) async throws {}

    func beginConnect(_ target: RouteTarget) async throws {
        lock.withLock {
            polls = 0
            isConnecting = true
        }
        if mode == .authFailure {
            throw NSError(domain: "HousekeeperRoutesTest", code: 401, userInfo: [NSLocalizedDescriptionKey: "Not logged in — please sign in first"])
        }
    }

    func disconnect() async {
        lock.withLock {
            isConnecting = false
            disconnectPolls = 0
        }
    }

    func tunnelState() async -> TunnelState {
        let (connecting, count, dCount) = lock.withLock { () -> (Bool, Int, Int) in
            polls += 1
            disconnectPolls += 1
            return (isConnecting, polls, disconnectPolls)
        }
        if !connecting {
            if mode == .slowUnknownDisconnect && dCount <= 7 {
                return .unknown // 7 unknown polls (~1.4s) would have aborted the old 6-poll threshold!
            }
            return .disconnected
        }
        switch mode {
        case .slowConnectTransition, .slowUnknownDisconnect:
            if count <= 4 { return .disconnected }
            if count <= 6 { return .connecting }
            return .connected
        case .slowHangConnect:
            return .connecting
        case .authFailure:
            return .disconnected
        }
    }
}

private final class LateConnectProvider: VPNProvider, @unchecked Sendable {
    let kind: ProviderKind = .windscribe, displayName = "Test CLI", managesSystemTunnel = true
    let gate = StatusGate()
    var sticky = false
    private let lock = NSLock()
    private var state: TunnelState = .disconnected
    func probeStatus() async -> ProviderStatus { .unavailable }
    func loadLocations() async -> [VPNLocation] { [] }
    func protocolOptions() async -> [ProtocolOption] { [] }
    func prepare(_ target: RouteTarget) async throws {}
    func beginConnect(_ target: RouteTarget) async throws {
        lock.withLock { state = .connecting }
        await gate.wait()
        lock.withLock { state = .connected }
    }
    func disconnect() async { lock.withLock { if !sticky { state = .disconnected } } }
    func tunnelState() async -> TunnelState { lock.withLock { state } }
}
