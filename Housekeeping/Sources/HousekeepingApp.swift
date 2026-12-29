// Housekeeping - App Entry Point
//
// Not `@main`. The program starts in `main.swift`, which decides between the
// window and the command line before either has begun — a decision that has to
// be made before AppKit is up, and so cannot be made from inside the app itself.
// `main.swift` calls `HousekeepingApp.main()` when there was nothing to do but
// show a window, which is every launch but one.

import SwiftUI
import AppKit
import Darwin

struct HousekeepingApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var appState = AppState()
    @AppStorage(TextZoom.defaultsKey) private var textZoomStep = 0

    var body: some Scene {
        // Named, because a `WindowGroup` can only be opened again from the code
        // side when it has an id — and "again" is the whole point: see
        // `WindowOpener`.
        WindowGroup(id: "main") {
            ContentView()
                .environmentObject(appState)
                .onAppear {
                    FloatingChatController.shared.configure(appState: appState)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.automatic)
        .defaultSize(width: 1080, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {}

            // Replace stock Show/Customize Toolbar items (since the floating-sheet
            // window uses an invisible unified toolbar purely for traffic-light inset)
            // while keeping macOS's native View -> Enter Full Screen command intact.
            CommandGroup(replacing: .toolbar) {
                Button("Back") {
                    appState.goBackWorkspace()
                }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!appState.canGoBackWorkspace)

                Button("Forward") {
                    appState.goForwardWorkspace()
                }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(!appState.canGoForwardWorkspace)

                Button("Dashboard") {
                    appState.goHomeWorkspace()
                }
                .keyboardShortcut("0", modifiers: .command)

                Button("Quick Jump…") {
                    NotificationCenter.default.post(name: .housekeepingOpenQuickJump, object: nil)
                }
                .keyboardShortcut("/", modifiers: .command)

                Button("Close This Screen") {
                    appState.screen = nil
                }
                .keyboardShortcut(.escape, modifiers: [])
                .disabled(appState.screen == nil)

                Divider()

                Button("Show/Hide Sidebar") {
                    let key = "housekeeper.sidebarHidden"
                    UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: key), forKey: key)
                }
                .keyboardShortcut("s", modifiers: [.command, .option])

                Divider()

                Button("Make Text Bigger") {
                    TextZoom.step(by: 1)
                }
                .keyboardShortcut("+", modifiers: .command)

                Button("Make Text Smaller") {
                    TextZoom.step(by: -1)
                }
                .keyboardShortcut("-", modifiers: .command)

                Button("Reset Text Size") {
                    TextZoom.reset()
                }
                .keyboardShortcut("0", modifiers: [.command, .option])
            }

            CommandGroup(after: .pasteboard) {
                Divider()

                Button("Select All Items") {
                    NotificationCenter.default.post(name: .housekeepingSelectAll, object: nil)
                }
                .keyboardShortcut("a", modifiers: [.command, .option])

                Button("Deselect All Items") {
                    NotificationCenter.default.post(name: .housekeepingDeselectAll, object: nil)
                }
                .keyboardShortcut("d", modifiers: [.command, .option])
            }

            // "Housekeeping Help" is the stock item, and with no help book behind
            // it it is a menu entry that does nothing. These three do something.
            CommandGroup(replacing: .help) {
                Button("How Housekeeper Works") {
                    if let url = URL(string: "https://github.com/aghamorad/Housekeeper#readme") {
                        NSWorkspace.shared.open(url)
                    }
                }

                Button("Report a Problem or Ask a Question") {
                    if let url = URL(string: "https://github.com/aghamorad/Housekeeper/issues/new") {
                        NSWorkspace.shared.open(url)
                    }
                }

                Divider()

                Button("Show the Quarantine Folder in Finder") {
                    CleanupEngine().revealQuarantine()
                }
            }

            // Named "Jobs", not "Housekeeping": SwiftUI puts the app's own menu
            // first under the app name, so a command menu of the same name puts
            // "Housekeeping" in the menu bar twice and neither reading tells you
            // which one is which. Everything in here is a job you go and ask for,
            // which is what the name says.
            CommandMenu("Jobs") {
                Button("Scan My Mac") {
                    appState.startScan()
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("Cancel Scan") {
                    appState.cancelScan()
                }
                .keyboardShortcut(".", modifiers: .command)

                Divider()

                // The read-only rehearsal sits above the acting menu item on
                // purpose: the cheapest way to be sure about Housekeeping is to
                // watch it decide first, and that has to be reachable without
                // pressing anything that moves a file.
                Button("What Would Happen… (Rehearsal)") {
                    if appState.recommendedCleanupItems.isEmpty {
                        appState.lastErrorMessage = "Housekeeping has no recommendations to rehearse yet. Scan first."
                    } else {
                        appState.showCleanupPreview = true
                    }
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])

                Button("Review Selected for Quarantine") {
                    if appState.activeCleanupItems.isEmpty {
                        appState.lastErrorMessage = "Select at least one reviewable item first."
                    } else {
                        appState.showCleanupConfirmation = true
                    }
                }
                .keyboardShortcut(.return, modifiers: [.command])

                // The one-at-a-time walk. It is not on a screen any more — the
                // three-step pass replaced it as the main road — but it is still
                // the right tool for someone who would rather decide item by item
                // than answer a single question about the whole set.
                Button("Walk Me Through Them, One at a Time") {
                    if appState.recommendedCleanupItems.isEmpty {
                        appState.lastErrorMessage = "Housekeeping has nothing it would walk you through yet. Scan first."
                    } else {
                        appState.beginGuidedCleanup()
                    }
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])

                // Always opens, empty or not. Refusing to open a window and
                // printing "the quarantine is empty" made the one screen that
                // explains where your files go the one screen you could not look
                // at — and it is the screen that says where the folder even is.
                Button("Manage Quarantine") {
                    appState.showQuarantineManagement = true
                }

                Button("Undo Last Quarantine") {
                    Task { await appState.undoLastQuarantine() }
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])

                Button("Show Quarantine Folder in Finder") {
                    CleanupEngine().revealQuarantine()
                }

                // Same rule as Manage Quarantine: always openable, even when the
                // list is empty. The empty list is the one that most needs saying
                // out loud, because the screen is where the whole idea of leaving
                // something alone is explained.
                Button("Left Alone") {
                    appState.showProtectionList = true
                }
                .keyboardShortcut("a", modifiers: [.command, .shift])

                // Reading the disk, which is not the same job as cleaning it. The
                // scan above decides what Housekeeping would offer to remove; this
                // only measures, and it is here rather than on a screen because
                // "where did it all go" is a question that arrives on its own.
                Button("Browse the Disk…") {
                    appState.showDiskBrowser = true
                }
                .keyboardShortcut("b", modifiers: [.command, .shift])

                // The question a backup raises and a disk measurement cannot
                // answer: are these two folders actually the same? It belongs
                // beside browsing because it is the same kind of thing — a
                // reading you go and ask for — with one difference, that it can
                // copy a missing file across once you have said so.
                Button("Compare Two Folders…") {
                    appState.showReconcile = true
                }
                .keyboardShortcut("y", modifiers: [.command, .shift])

                Button("Fans & Thermals…") {
                    appState.showFanControl = true
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])

                Button("App Uninstaller…") {
                    appState.showUninstaller = true
                }

                Button("Open a Downloaded App…") {
                    appState.showAppRepair = true
                }

                Button("Battery Health…") {
                    appState.showBatteryHealth = true
                }

                Button("VPN Tunnels & Interfaces…") {
                    appState.showVPNTunnels = true
                }
                .keyboardShortcut("v", modifiers: [.command, .shift])

                Button("DNS Easy Switcher…") {
                    appState.showDNSSwitcher = true
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])

                Button("Speed Test…") {
                    appState.showSpeedTest = true
                }

                Button("Cloudflare Clean VPN…") {
                    appState.showCloudflareVPN = true
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])

                // The one screen about the models themselves rather than the disk
                // they sit on: what is installed, what is in memory, and the way
                // out of it when the machine has none left.
                Button("Local Models…") {
                    appState.showLocalModels = true
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])

                // The other half of looking after a Mac: what is installed and
                // whether any of it is out of date. Kept off the cleanup screens
                // because it changes things rather than removing them.
                Button("Update Apps…") {
                    appState.showUpdateList = true
                }
                .keyboardShortcut("u", modifiers: [.command, .shift])

                // The other half of the same question. Updating asks whether what
                // is installed is current; this asks whether what is installed is
                // the thing that runs when you type its name — which is a
                // different bug with the same symptom, and the one that made a
                // stale yt-dlp run for months without anything announcing it.
                Button("Terminal Health…") {
                    appState.showSetupCheck = true
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])

                // The one job here that is about the network rather than the
                // disk. It belongs in this menu because it is the same kind of
                // thing as the rest — something you go and ask for — and because
                // it has nowhere else to be: the VPN client's own window shows
                // the servers but not which of their protocols this line will
                // actually carry. It is set slightly apart from the readings
                // above it, since it is the only one that changes the state of
                // the machine while it works.
                Button("Test Routes…") {
                    appState.showRoutes = true
                }
                .keyboardShortcut("t", modifiers: [.command, .shift])

                // The one job that acts on something other than this Mac. It
                // belongs in the same menu because it is the same kind of thing —
                // a job you go and ask for — and because it changes a device, so
                // it lives beside the route test rather than among the readings.
                Button("Spoof Location…") {
                    appState.showPhone = true
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])

                // MediaDock 9 and Bookbind. Not jobs this app performs, so they
                // are set apart from the readings and the two that touch a
                // device — what they have in common with the rest is only where
                // they are found.
                Button("MediaDock 9…") {
                    appState.showMediaDock = true
                }
                .keyboardShortcut("j", modifiers: [.command, .shift])

                Button("Bookbind…") {
                    appState.showBookbind = true
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])

                // The menu bar panel, reachable without a mouse. The octopus was
                // the only door to it, so a menu bar short of room could hide the
                // octopus and take every reading behind it out of reach with it.
                Button("Menu Bar Panel") {
                    StatusItemController.shared.presentPanel()
                }
                .keyboardShortcut("m", modifiers: [.command, .shift])

                Divider()

                // Opens on whatever is picked out in the list, and introduces
                // itself when nothing is. It is deliberately not gated on a scan
                // having run: "what is this app" is a fair question at any moment.
                Button("Talk to the Housekeeper") {
                    appState.showHousekeeper = true
                }
                .keyboardShortcut("k", modifiers: .command)

                Divider()

                Picker("Theme", selection: Binding(
                    get: { appState.currentTheme },
                    set: { appState.setTheme($0) }
                )) {
                    ForEach(AppState.Theme.allCases) { theme in
                        Text(theme.displayName).tag(theme)
                    }
                }
            }
        }

        Settings {
            // Settings is a window of its own, opened by the system, so it is given
            // the same two things every other window here is given by hand: the
            // appearance, and the surface it is painted on.
            let style = UIStyle.resolve(appState.currentTheme, textScale: TextZoom.scale(for: textZoomStep))
            SettingsView()
                .environmentObject(appState)
                .environment(\.uiStyle, style)
                .housekeepingSurface(style)
        }
    }
}

// MARK: - Isolated Packaged-App Acceptance Harness (Zero Real VPN / Zero Network / Isolated Defaults)

import Combine

@MainActor
enum HousekeeperAcceptanceRunner {
    private final class RunnerDelegate: NSObject, NSApplicationDelegate {
        let arguments: [String]
        init(arguments: [String]) { self.arguments = arguments }
        func applicationDidFinishLaunching(_ notification: Notification) {
            Task { @MainActor in
                let code = await HousekeeperAcceptanceRunner.run(arguments: arguments)
                exit(code)
            }
        }
    }

    private static var strongDelegate: RunnerDelegate?

    static func bootstrapAndRun(arguments: [String]) -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = RunnerDelegate(arguments: arguments)
        strongDelegate = delegate
        app.delegate = delegate
        app.run()
        exit(0)
    }

    private struct CheckRecord: Codable {
        let id: String
        let passed: Bool
        let detail: String
    }

    private struct AcceptanceReport: Codable {
        let app: String
        let phase: String
        let fixturePath: String
        let defaultsSuite: String
        let passed: Bool
        let checks: [CheckRecord]
        let screenshots: [String]
    }

    private final class FixtureDirectProvider: VPNProvider, @unchecked Sendable {
        let kind: ProviderKind = .surfshark
        let displayName = "Surfshark"
        let managesSystemTunnel = false

        var catalogToReturn: CatalogLoadResult
        var probeDelayLastNs: UInt64 = 0
        var lastTargetID: String?
        var perTargetDelayNs: UInt64 = 0
        var failTargetID: String?

        init(catalog: CatalogLoadResult) { self.catalogToReturn = catalog }

        func probeStatus() async -> ProviderStatus {
            ProviderStatus(
                cliPath: nil,
                installed: true,
                loggedIn: true,
                detail: "Direct check (isolated acceptance fixture)",
                tunnel: .disconnected,
                publicIP: nil,
                advisory: nil,
                appVersion: "fixture-1.0",
                appPath: nil,
                cliState: .verified
            )
        }

        func loadLocations() async -> [VPNLocation] { catalogToReturn.locations }
        func loadCatalog() async -> CatalogLoadResult { catalogToReturn }

        func protocolOptions() async -> [ProtocolOption] {
            await SurfsharkProvider().protocolOptions()
        }

        func prepare(_ target: RouteTarget) async throws {}
        func beginConnect(_ target: RouteTarget) async throws {}
        func disconnect() async {}
        func tunnelState() async -> TunnelState { .disconnected }

        func probeDirectRoute(
            _ target: RouteTarget,
            options: RouteOptions,
            probeHost: String,
            probeURL: String
        ) async -> RouteResult? {
            if perTargetDelayNs > 0 {
                try? await Task.sleep(nanoseconds: perTargetDelayNs)
            }
            if let lastID = lastTargetID, target.id == lastID, probeDelayLastNs > 0 {
                try? await Task.sleep(nanoseconds: probeDelayLastNs)
            }
            if Task.isCancelled { return nil }
            if let failID = failTargetID, target.id == failID {
                var r = RouteResult(target: target, verificationMode: .directReachability)
                r.outcome = .failed
                r.failureReason = "Simulated probe timeout"
                return r
            }
            var r = RouteResult(target: target, verificationMode: .directReachability)
            r.connectSeconds = 0.09
            r.pingMs = 42.0
            r.jitterMs = 1.5
            r.packetLoss = 0.0
            r.directReachable = true
            r.outcome = .succeeded
            r.exitIP = "198.51.100.10"
            r.exitCountry = target.location.countryCode
            return r
        }
    }

    private final class StubUnavailableProvider: VPNProvider, @unchecked Sendable {
        let kind: ProviderKind
        var displayName: String { kind.displayName }
        let managesSystemTunnel = true
        init(kind: ProviderKind) { self.kind = kind }
        func probeStatus() async -> ProviderStatus { .unavailable }
        func loadLocations() async -> [VPNLocation] { [] }
        func loadCatalog() async -> CatalogLoadResult {
            CatalogLoadResult(
                locations: [],
                metadata: CatalogMetadata(
                    source: .unavailable,
                    loadedAt: Date(),
                    totalServers: 0,
                    standardServers: 0,
                    staticServers: 0,
                    cityCount: 0,
                    countryCount: 0,
                    note: "Stub",
                    state: .failed("Stub")
                )
            )
        }
        func protocolOptions() async -> [ProtocolOption] { [] }
        func prepare(_ target: RouteTarget) async throws {}
        func beginConnect(_ target: RouteTarget) async throws {}
        func disconnect() async {}
        func tunnelState() async -> TunnelState { .disconnected }
    }

    private struct SyntheticFixtureTrustVerifier: CodeTrustVerifying {
        let allowedRoots: [String]
        func verify(cliPath: String, bundlePath: String, policy: VendorSigningPolicy) -> CodeTrustOutcome {
            let normBundle = URL(fileURLWithPath: bundlePath).resolvingSymlinksInPath().standardizedFileURL.path
            let okRoot = allowedRoots.contains { root in
                let nr = URL(fileURLWithPath: root).resolvingSymlinksInPath().standardizedFileURL.path
                return normBundle.hasPrefix(nr.hasSuffix("/") ? nr : nr + "/")
            }
            guard okRoot else { return .rejected("Synthetic verifier rejected root outside fixture") }
            return .trusted(signingIdentifier: policy.expectedBundleIDs.first, teamID: policy.expectedTeamIDs.first)
        }
    }

    private static let fixtureWindscribePolicy = VendorSigningPolicy(
        expectedTeamIDs: VendorSigningPolicy.windscribe.expectedTeamIDs,
        expectedBundleIDs: VendorSigningPolicy.windscribe.expectedBundleIDs,
        expectedCLINames: VendorSigningPolicy.windscribe.expectedCLINames,
        allowedRelativeSubdirs: VendorSigningPolicy.defaultAllowedSubdirs
    )

    private static func argValue(_ flag: String, in args: [String]) -> String? {
        guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
        return args[idx + 1]
    }

    private static func createMockAppBundle(
        in rootDir: URL,
        appName: String,
        bundleID: String,
        version: String,
        cliRelativePath: String? = nil
    ) throws -> String {
        let appURL = rootDir.appendingPathComponent(appName, isDirectory: true)
        let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleDisplayName": appName.replacingOccurrences(of: ".app", with: ""),
            "CFBundleName": appName.replacingOccurrences(of: ".app", with: ""),
            "CFBundleShortVersionString": version
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: contents.appendingPathComponent("Info.plist"))
        if let cliRelativePath {
            let cliURL = contents.appendingPathComponent(cliRelativePath)
            try FileManager.default.createDirectory(at: cliURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "#!/bin/sh\nexit 0\n".write(to: cliURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cliURL.path)
            return cliURL.path
        }
        return appURL.path
    }

    private static func captureWindow(_ win: NSWindow, to url: URL) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        proc.arguments = ["-x", "-o", "-l", String(win.windowNumber), url.path]
        try? proc.run()
        proc.waitUntilExit()
        return proc.terminationStatus == 0 && FileManager.default.fileExists(atPath: url.path)
    }

    private static func waitUntilIdle(_ engine: RouteEngine, maxSeconds: Double = 6.0) async -> Bool {
        let deadline = Date().addingTimeInterval(maxSeconds)
        while engine.isRunning || engine.isStopping {
            if Date() >= deadline { return false }
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        return true
    }

    static func run(arguments: [String]) async -> Int32 {
        guard let fixturePath = argValue("--acceptance-fixture", in: arguments),
              let suiteName = argValue("--defaults-suite", in: arguments),
              let outPath = argValue("--acceptance-out", in: arguments) else {
            fputs("Missing required flags: --acceptance-fixture, --defaults-suite, --acceptance-out\n", stderr)
            return 2
        }
        let phase = argValue("--phase", in: arguments) ?? "primary"
        let workDirPath = argValue("--work-dir", in: arguments)
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("hk-acc-\(ProcessInfo.processInfo.processIdentifier)").path
        let shotsDirPath = argValue("--screenshots-dir", in: arguments)

        // Acceptance is a disposable test harness, not a way to delete or
        // overwrite arbitrary directories, preferences or previous reports.
        let outputURL = URL(fileURLWithPath: outPath)
        let fm = FileManager.default
        guard (phase == "primary" || phase == "relaunch"),
              (suiteName.hasPrefix("com.housekeeper.acceptance.") || suiteName.hasPrefix("com.dot.adversarial.")),
              !fm.fileExists(atPath: outputURL.path),
              (try? outputURL.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else {
            fputs("Refusing non-isolated acceptance preferences, phase or existing report.\n", stderr)
            return 2
        }
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            fputs("Could not create isolated UserDefaults suite\n", stderr)
            return 2
        }

        var checks: [CheckRecord] = []
        var screenshots: [String] = []
        func record(_ id: String, _ ok: Bool, _ detail: String) {
            checks.append(CheckRecord(id: id, passed: ok, detail: detail))
        }

        guard let rawFixture = try? Data(contentsOf: URL(fileURLWithPath: fixturePath)),
              let rootObj = try? JSONSerialization.jsonObject(with: rawFixture) as? [String: Any],
              let ssObj = rootObj["surfshark"] as? [String: Any],
              let clustersObj = ssObj["clustersJson"],
              let clustersData = try? JSONSerialization.data(withJSONObject: clustersObj) else {
            record("fixture_load", false, "Failed to read parity fixture at \(fixturePath)")
            writeReport(outPath: outPath, phase: phase, fixturePath: fixturePath, suiteName: suiteName, checks: checks, screenshots: screenshots)
            return 1
        }

        let ssLocs = SurfsharkProvider.parseClusters(data: clustersData)
        let ssMeta = SurfsharkProvider.buildMetadata(for: ssLocs, source: .installedApp, note: "Parity fixture")
        let ssCatalog = CatalogLoadResult(locations: ssLocs, metadata: ssMeta)

        let expectedClusters = (ssObj["expectedClusterCount"] as? Int) ?? -1
        let expectedStd = (ssObj["expectedStandardCount"] as? Int) ?? -1
        let expectedStatic = (ssObj["expectedStaticCount"] as? Int) ?? -1
        let expectedCities = (ssObj["expectedCityCount"] as? Int) ?? -1
        record(
            "fixture_surfshark_counts",
            ssLocs.count == expectedClusters && ssMeta.standardServers == expectedStd && ssMeta.staticServers == expectedStatic && ssMeta.cityCount == expectedCities,
            "clusters=\(ssLocs.count)/\(expectedClusters), std=\(ssMeta.standardServers)/\(expectedStd), static=\(ssMeta.staticServers)/\(expectedStatic), cities=\(ssMeta.cityCount)/\(expectedCities)"
        )

        let requestedWork = URL(fileURLWithPath: workDirPath, isDirectory: true)
        let temporaryRoots = [
            fm.temporaryDirectory,
            URL(fileURLWithPath: "/private/tmp", isDirectory: true)
        ].compactMap { canonicalAcceptanceDirectory($0, rejectLeafSymlink: false)?.path }
        guard let workURL = canonicalAcceptanceDirectory(requestedWork, rejectLeafSymlink: true),
              temporaryRoots.contains(where: { workURL.path.hasPrefix($0 + "/") }) else {
            record("isolated_work_dir", false, "Refusing a nonempty, non-temporary or unowned test directory; nothing was cleared.")
            writeReport(outPath: outPath, phase: phase, fixturePath: fixturePath, suiteName: suiteName, checks: checks, screenshots: screenshots)
            return 2
        }
        let marker = workURL.appendingPathComponent(".dot-acceptance-owner")
        do {
            if phase == "primary" {
                try fm.createDirectory(at: workURL, withIntermediateDirectories: true)
                guard try fm.contentsOfDirectory(atPath: workURL.path).isEmpty else {
                    throw CocoaError(.fileWriteFileExists)
                }
                try Data(suiteName.utf8).write(to: marker, options: .withoutOverwriting)
            } else {
                guard try Data(contentsOf: marker) == Data(suiteName.utf8),
                      try containsNoSymlinks(workURL) else {
                    throw CocoaError(.fileReadNoPermission)
                }
            }
        } catch {
            record("isolated_work_dir", false, "Refusing a nonempty, non-temporary or unowned test directory; nothing was cleared.")
            writeReport(outPath: outPath, phase: phase, fixturePath: fixturePath, suiteName: suiteName, checks: checks, screenshots: screenshots)
            return 2
        }
        let appsA = workURL.appendingPathComponent("AppsA", isDirectory: true)
        let appsB = workURL.appendingPathComponent("AppsB", isDirectory: true)
        let untrustedDir = workURL.appendingPathComponent("Untrusted", isDirectory: true)
        let homeAppsA = workURL.appendingPathComponent("HomeAppsA", isDirectory: true)
        let homeAppsB = workURL.appendingPathComponent("HomeAppsB", isDirectory: true)

        if phase == "relaunch" {
            // A4 relaunch: persisted moved CLI + persisted selection
            let synthVerifier = SyntheticFixtureTrustVerifier(allowedRoots: [appsA.path, appsB.path])
            let res = VPNClientLocator.resolveValidatedCLI(
                provider: .windscribe,
                policy: fixtureWindscribePolicy,
                appNames: ["Windscribe"],
                trustedAppRoots: [appsA.path, appsB.path],
                useWorkspaceLookup: false,
                defaults: defaults,
                trustVerifier: synthVerifier
            )
            let movedExpected = appsB.appendingPathComponent("Windscribe.app").resolvingSymlinksInPath().path
            record(
                "A4_relaunch_cli_persisted",
                res.state == .verified && res.appVersion == "2.26.0" && (res.bundlePath?.hasPrefix(movedExpected) == true),
                "state=\(res.state.rawValue), version=\(res.appVersion ?? "nil"), bundle=\(res.bundlePath ?? "nil")"
            )

            let fakeSurf = FixtureDirectProvider(catalog: ssCatalog)
            let model = RoutesModel(
                defaults: defaults,
                providerOverrides: [
                    .surfshark: fakeSurf,
                    .windscribe: StubUnavailableProvider(kind: .windscribe),
                    .expressvpn: StubUnavailableProvider(kind: .expressvpn)
                ],
                skipSystemVPNProbe: true
            )
            model.uiMode = .advanced
            await model.refreshAll()
            record(
                "A4_relaunch_selection_persisted",
                model.selectedKeys == Set(["de-fra.prod.surfshark.com"]),
                "selectedKeys=\(Array(model.selectedKeys).sorted())"
            )

            // A5 relaunch: Most-Used Apps persists across actual process relaunch, prunes uninstalled app, clears cleanly
            let store = MostUsedAppsStore(defaults: defaults, searchRoots: [homeAppsA, homeAppsB])
            store.refresh()
            let persistedOK = store.apps.count == 2 && store.apps.first?.bundleID == "com.test.alpha" && store.apps.first?.useCount == 3

            // Simulate uninstalling BetaNotes.app
            try? FileManager.default.removeItem(at: homeAppsA.appendingPathComponent("BetaNotes.app"))
            store.refresh()
            let uninstallPrunedOK = store.apps.count == 1 && store.apps.first?.bundleID == "com.test.alpha"

            // Clear/Reset & verify cleared state persists in a fresh store instance
            store.clearHistory()
            let clearedOK = store.apps.isEmpty && !store.usesMacHistory
            let storeAfterClear = MostUsedAppsStore(defaults: defaults, searchRoots: [homeAppsA, homeAppsB])
            storeAfterClear.refresh()
            let clearedPersistedOK = storeAfterClear.apps.isEmpty && !storeAfterClear.usesMacHistory

            record(
                "A5_relaunch_most_used_apps_uninstall_and_clear",
                persistedOK && uninstallPrunedOK && clearedOK && clearedPersistedOK,
                "persisted=\(persistedOK), uninstallPruned=\(uninstallPrunedOK), cleared=\(clearedOK), clearedPersisted=\(clearedPersistedOK)"
            )

            let wroteReport = writeReport(outPath: outPath, phase: phase, fixturePath: fixturePath, suiteName: suiteName, checks: checks, screenshots: screenshots)
            return wroteReport && checks.allSatisfy(\.passed) ? 0 : 1
        }

        // Primary phase
        do {
            try FileManager.default.createDirectory(at: appsA, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: appsB, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: untrustedDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: homeAppsA, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: homeAppsB, withIntermediateDirectories: true)

            // Prepare Most-Used Apps fixtures (including duplicate bundle ID across roots)
            let alphaPath = try createMockAppBundle(in: homeAppsA, appName: "AlphaEditor.app", bundleID: "com.test.alpha", version: "1.0")
            _ = try createMockAppBundle(in: homeAppsB, appName: "AlphaEditorCopy.app", bundleID: "com.test.alpha", version: "1.0")
            let betaPath = try createMockAppBundle(in: homeAppsA, appName: "BetaNotes.app", bundleID: "com.test.beta", version: "2.0")

            MostUsedAppsStore.activeDefaultsOverride = defaults
            MostUsedAppsStore.activeSearchRootsOverride = [homeAppsA, homeAppsB]

            let seedStore = MostUsedAppsStore(defaults: defaults, searchRoots: [homeAppsA, homeAppsB])
            seedStore.recordUse(bundleID: "com.test.alpha", name: "AlphaEditor", path: alphaPath)
            seedStore.recordUse(bundleID: "com.test.alpha", name: "AlphaEditor", path: alphaPath)
            seedStore.recordUse(bundleID: "com.test.alpha", name: "AlphaEditor", path: alphaPath)
            seedStore.recordUse(bundleID: "com.test.beta", name: "BetaNotes", path: betaPath)
            // Duplicate bundleID attempt should fold into existing record, not duplicate row
            seedStore.refresh()
            record(
                "A5_primary_most_used_apps_dedup",
                seedStore.apps.count == 2 && seedStore.apps[0].bundleID == "com.test.alpha" && seedStore.apps[0].useCount == 3 && seedStore.apps[1].bundleID == "com.test.beta",
                "count=\(seedStore.apps.count), top=\(seedStore.apps.first?.bundleID ?? "nil")(\(seedStore.apps.first?.useCount ?? 0))"
            )
        } catch {
            record("A5_primary_most_used_apps_dedup", false, "Setup exception: \(error)")
        }

        // Mount real OverviewView (Simple homepage with Most-Used Apps) for visual inspection
        // Strictly bound to isolated defaults via .defaultAppStorage(defaults) — never touches UserDefaults.standard.
        let appState = AppState()
        let baseStyle = UIStyle.resolve(.liquidGlass, textScale: 1.0)
        defaults.set(true, forKey: "housekeeper.guidedHome")

        let homeWin = NSWindow(
            contentRect: NSRect(x: 60, y: 60, width: 1080, height: 760),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        homeWin.isReleasedWhenClosed = false
        homeWin.title = "Housekeeper Simple Home Acceptance"
        homeWin.contentView = NSHostingView(
            rootView: OverviewView()
                .environmentObject(appState)
                .environment(\.uiStyle, baseStyle)
                .preferredColorScheme(.light)
                .defaultAppStorage(defaults)
                .housekeepingSurface(baseStyle)
        )
        homeWin.appearance = NSAppearance(named: .aqua)
        homeWin.orderFrontRegardless()
        homeWin.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        homeWin.displayIfNeeded()
        try? await Task.sleep(nanoseconds: 450_000_000)

        if let shotsDirPath {
            let shotsURL = URL(fileURLWithPath: shotsDirPath, isDirectory: true)
            try? FileManager.default.createDirectory(at: shotsURL, withIntermediateDirectories: true)
            let p1 = shotsURL.appendingPathComponent("hk_pass5_simple_home_light_1080x760.png")
            if captureWindow(homeWin, to: p1) { screenshots.append(p1.path) }

            homeWin.contentView = NSHostingView(
                rootView: OverviewView()
                    .environmentObject(appState)
                    .environment(\.uiStyle, baseStyle)
                    .preferredColorScheme(.dark)
                    .defaultAppStorage(defaults)
                    .housekeepingSurface(baseStyle)
            )
            homeWin.appearance = NSAppearance(named: .darkAqua)
            homeWin.orderFrontRegardless()
            homeWin.displayIfNeeded()
            try? await Task.sleep(nanoseconds: 350_000_000)
            let p2 = shotsURL.appendingPathComponent("hk_pass5_simple_home_dark_1080x760.png")
            if captureWindow(homeWin, to: p2) { screenshots.append(p2.path) }
        }
        homeWin.orderOut(nil)
        homeWin.contentView = nil
        homeWin.close()

        // Mount real RoutesView with isolated fixture model
        let fakeSurf = FixtureDirectProvider(catalog: ssCatalog)
        let model = RoutesModel(
            defaults: defaults,
            providerOverrides: [
                .surfshark: fakeSurf,
                .windscribe: StubUnavailableProvider(kind: .windscribe),
                .expressvpn: StubUnavailableProvider(kind: .expressvpn)
            ],
            skipSystemVPNProbe: true
        )
        model.uiMode = .simple
        await model.refreshAll()

        let routesWin = NSWindow(
            contentRect: NSRect(x: 90, y: 90, width: 1200, height: 780),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        routesWin.isReleasedWhenClosed = false
        routesWin.title = "Housekeeper Route Sweep Acceptance"
        routesWin.contentView = NSHostingView(
            rootView: RoutesView(model: model)
                .environmentObject(appState)
                .environment(\.uiStyle, baseStyle)
                .preferredColorScheme(.light)
                .housekeepingSurface(baseStyle)
        )
        routesWin.appearance = NSAppearance(named: .aqua)
        routesWin.makeKeyAndOrderFront(nil)
        try? await Task.sleep(nanoseconds: 300_000_000)

        let directTitles = model.protocols.filter { $0.availability == .directReachable }.map { $0.title.lowercased() }
        let noMisleadingProtocolClaim = !directTitles.contains { $0.contains("protocol test") }
        record("UI_direct_honest_labels", noMisleadingProtocolClaim, "directTitles=\(directTitles)")

        // A1: Delayed last result, NO Stop -> Completed observed ONCE and includes delayed last result
        model.uiMode = .advanced
        model.granularity = .city
        model.selectedKeys = Set(["DE|Frankfurt", "TR|Istanbul", "NL|Amsterdam"])
        model.selectedProtocols = ["dausos"]
        let plannedA1 = model.targets
        fakeSurf.perTargetDelayNs = 30_000_000
        fakeSurf.lastTargetID = plannedA1.last?.id
        fakeSurf.probeDelayLastNs = 350_000_000

        var completedTransitions = 0
        var cancellables = Set<AnyCancellable>()
        model.engine.$stopReason.sink { reason in
            if reason == .completed { completedTransitions += 1 }
        }.store(in: &cancellables)

        model.startTest()
        let idleA1 = await waitUntilIdle(model.engine, maxSeconds: 6.0)
        try? await Task.sleep(nanoseconds: 100_000_000)
        let acctA1 = model.engine.accounting
        let includesDelayedLast = plannedA1.last.map { last in model.engine.results.contains { $0.target.id == last.id } } ?? false
        record(
            "A1_delayed_last_normal_completion",
            idleA1 && model.engine.stopReason == .completed && completedTransitions == 1 && model.engine.results.count == 3 && includesDelayedLast && acctA1.scheduled == 3 && acctA1.succeeded == 3 && acctA1.isBalanced && !model.engine.isRunning && !model.engine.isStopping,
            "idle=\(idleA1), stopReason=\(String(describing: model.engine.stopReason)), completedTransitions=\(completedTransitions), results=\(model.engine.results.count), includesDelayedLast=\(includesDelayedLast), acct=\(acctA1)"
        )

        if let shotsDirPath {
            let shotsURL = URL(fileURLWithPath: shotsDirPath, isDirectory: true)
            let presets: [(String, UIMode, ColorScheme, NSAppearance.Name, NSSize)] = [
                ("hk_pass5_routes_simple_light_1200x780.png", .simple, .light, .aqua, NSSize(width: 1200, height: 780)),
                ("hk_pass5_routes_simple_dark_1200x780.png", .simple, .dark, .darkAqua, NSSize(width: 1200, height: 780)),
                ("hk_pass5_routes_advanced_dark_1200x780.png", .advanced, .dark, .darkAqua, NSSize(width: 1200, height: 780)),
                ("hk_pass5_routes_advanced_light_960x700.png", .advanced, .light, .aqua, NSSize(width: 960, height: 700)),
            ]
            for (name, mode, scheme, appName, size) in presets {
                model.uiMode = mode
                routesWin.contentView = NSHostingView(
                    rootView: RoutesView(model: model)
                        .environmentObject(appState)
                        .environment(\.uiStyle, baseStyle)
                        .preferredColorScheme(scheme)
                        .housekeepingSurface(baseStyle)
                )
                routesWin.appearance = NSAppearance(named: appName)
                routesWin.setContentSize(size)
                routesWin.orderFrontRegardless()
                routesWin.displayIfNeeded()
                try? await Task.sleep(nanoseconds: 350_000_000)
                let dst = shotsURL.appendingPathComponent(name)
                if captureWindow(routesWin, to: dst) {
                    screenshots.append(dst.path)
                }
            }
        }

        // A2: Explicit Stop -> Cancelled ONCE, zero late callbacks, zero retained locks, immediate new run succeeds
        model.uiMode = .advanced
        model.granularity = .datacenter
        model.selectedKeys = Set(ssLocs.map(\.id))
        model.selectedProtocols = ["dausos"]
        fakeSurf.lastTargetID = nil
        fakeSurf.probeDelayLastNs = 0
        fakeSurf.perTargetDelayNs = 1_200_000_000

        var cancelledTransitions = 0
        cancellables.removeAll()
        model.engine.$stopReason.sink { reason in
            if reason == .userCancelled { cancelledTransitions += 1 }
        }.store(in: &cancellables)

        model.startTest()
        try? await Task.sleep(nanoseconds: 140_000_000)
        model.stopTest()
        let idleA2 = await waitUntilIdle(model.engine, maxSeconds: 4.0)
        let countAtStop = model.engine.results.count
        let acctAtStop = model.engine.accounting
        try? await Task.sleep(nanoseconds: 300_000_000)
        let noLateCallbacks = model.engine.results.count == countAtStop
        let noLocks = !model.engine.isRunning && !model.engine.isStopping

        fakeSurf.perTargetDelayNs = 20_000_000
        model.granularity = .city
        model.selectedKeys = Set(["DE|Frankfurt", "TR|Istanbul"])
        model.startTest()
        let idleResume = await waitUntilIdle(model.engine, maxSeconds: 4.0)
        let resumedOK = idleResume && model.engine.stopReason == .completed && model.engine.results.count == 2 && model.engine.accounting.succeeded == 2
        record(
            "A2_explicit_stop_zero_late_and_resume",
            idleA2 && cancelledTransitions == 1 && noLateCallbacks && noLocks && acctAtStop.canceled > 0 && acctAtStop.isBalanced && resumedOK,
            "idleStop=\(idleA2), cancelTransitions=\(cancelledTransitions), countAtStop=\(countAtStop), noLate=\(noLateCallbacks), noLocks=\(noLocks), acctAtStop=\(acctAtStop), resumedOK=\(resumedOK)"
        )

        // A3: Timeout/partial results + failed catalog (explicit error, NOT '0 servers') + selection preserved
        let partialTargets = model.targets
        fakeSurf.failTargetID = partialTargets.last?.id
        model.startTest()
        let idleA3 = await waitUntilIdle(model.engine, maxSeconds: 4.0)
        let acctA3 = model.engine.accounting
        fakeSurf.failTargetID = nil

        model.granularity = .datacenter
        model.selectedKeys = Set(["de-fra.prod.surfshark.com"])
        model.savePersistedSelection()
        fakeSurf.catalogToReturn = CatalogLoadResult(
            locations: [],
            metadata: CatalogMetadata(
                source: .unavailable,
                loadedAt: Date(),
                totalServers: 0,
                standardServers: 0,
                staticServers: 0,
                cityCount: 0,
                countryCount: 0,
                note: "Simulated offline catalog failure",
                state: .failed("Simulated offline catalog failure")
            )
        )
        await model.refreshAll()
        let failedCatalogExplicit = model.catalogMetadata.state.isFailure && (model.banner?.contains("Simulated offline catalog failure") == true)
        let selectionPreservedOnFail = model.selectedKeys == Set(["de-fra.prod.surfshark.com"])
        record(
            "A3_timeout_partial_and_failed_catalog",
            idleA3 && acctA3.scheduled == 2 && acctA3.succeeded == 1 && acctA3.failed == 1 && acctA3.isBalanced && failedCatalogExplicit && selectionPreservedOnFail,
            "acctPartial=\(acctA3), failedCatalogExplicit=\(failedCatalogExplicit), banner=\(model.banner ?? "nil"), preservedKeys=\(Array(model.selectedKeys))"
        )

        // A4: Real Security.framework fail-closed checks + synthetic CLI relocation
        do {
            let spoofCLI = try createMockAppBundle(
                in: appsA,
                appName: "Windscribe.app",
                bundleID: "com.windscribe.client",
                version: "2.25.8",
                cliRelativePath: "MacOS/windscribe-cli"
            )
            let unexpectedExec = appsA.appendingPathComponent("Windscribe.app/Contents/MacOS/unexpected-helper")
            try "#!/bin/sh\nexit 0\n".write(to: unexpectedExec, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: unexpectedExec.path)

            let evilCLI = untrustedDir.appendingPathComponent("windscribe-cli")
            try "#!/bin/sh\nexit 0\n".write(to: evilCLI, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: evilCLI.path)

            let realSecSpoofCheck = VPNClientLocator.validateOfficialCLIPath(
                spoofCLI,
                policy: .windscribe,
                trustedAppRoots: [appsA.path, appsB.path]
            )
            let synthVerifier = SyntheticFixtureTrustVerifier(allowedRoots: [appsA.path, appsB.path])
            let unexpectedCheck = VPNClientLocator.validateOfficialCLIPath(
                unexpectedExec.path,
                policy: fixtureWindscribePolicy,
                trustedAppRoots: [appsA.path, appsB.path],
                trustVerifier: synthVerifier
            )
            let evilCheck = VPNClientLocator.validateOfficialCLIPath(
                evilCLI.path,
                policy: fixtureWindscribePolicy,
                trustedAppRoots: [appsA.path, appsB.path],
                trustVerifier: synthVerifier
            )
            let initialRes = VPNClientLocator.resolveValidatedCLI(
                provider: .windscribe,
                policy: fixtureWindscribePolicy,
                appNames: ["Windscribe"],
                trustedAppRoots: [appsA.path, appsB.path],
                useWorkspaceLookup: false,
                defaults: defaults,
                trustVerifier: synthVerifier
            )
            try FileManager.default.removeItem(at: appsA.appendingPathComponent("Windscribe.app"))
            _ = try createMockAppBundle(
                in: appsB,
                appName: "Windscribe.app",
                bundleID: "com.windscribe.client",
                version: "2.26.0",
                cliRelativePath: "MacOS/windscribe-cli"
            )
            let movedRes = VPNClientLocator.resolveValidatedCLI(
                provider: .windscribe,
                policy: fixtureWindscribePolicy,
                appNames: ["Windscribe"],
                trustedAppRoots: [appsA.path, appsB.path],
                useWorkspaceLookup: false,
                defaults: defaults,
                trustVerifier: synthVerifier
            )
            record(
                "A4_cli_relocation_and_fail_closed",
                realSecSpoofCheck.state == .untrustedPathRejected
                    && unexpectedCheck.state == .untrustedPathRejected
                    && evilCheck.state == .untrustedPathRejected
                    && initialRes.state == .verified && initialRes.appVersion == "2.25.8"
                    && movedRes.state == .recoveredAfterMove && movedRes.appVersion == "2.26.0",
                "realSecSpoof=\(realSecSpoofCheck.state.rawValue), unexpected=\(unexpectedCheck.state.rawValue), evil=\(evilCheck.state.rawValue), initial=\(initialRes.state.rawValue)@\(initialRes.appVersion ?? "nil"), moved=\(movedRes.state.rawValue)@\(movedRes.appVersion ?? "nil")"
            )
        } catch {
            record("A4_cli_relocation_and_fail_closed", false, "Exception: \(error)")
        }

        // A6: Integrated Route Sweep parity checks matching standalone RouteSweep A5
        let notConnState = TunnelState.parse("Not connected")
        let evErrLocs = ExpressVPNProvider.parseRegions("Error: daemon not running\nPlease sign in to ExpressVPN\nUsage: expressvpnctl get regions\n")
        let evValidLocs = ExpressVPNProvider.parseRegions("usa-st.-louis\nindia-(via-uk)\ngaming-europe\n")
        let wsErrLocs = WindscribeProvider.parseLocationsFromCLIText("Warning - daemon not ready\n2026-12-22 - connection failed\n")
        let badPorts = CLIOutput.parsePortList("Error 404: invalid protocol on v2.25.8")
        let goodPorts = CLIOutput.parsePortList("443, 80, 53, 123, 1194, 65142")
        let bogusTarget = RouteTarget(
            provider: .surfshark,
            location: ssLocs[0],
            identifier: ssLocs[0].connectIdentifier,
            proto: "bogusproto",
            port: nil
        )
        let bogusRes = await SurfsharkProvider().probeDirectRoute(
            bogusTarget,
            options: RouteOptions(),
            probeHost: "1.1.1.1",
            probeURL: "https://example.invalid"
        )
        record(
            "A6_parser_honesty_and_unsupported_proto",
            notConnState == .disconnected
                && evErrLocs.isEmpty
                && evValidLocs.count == 3
                && wsErrLocs.isEmpty
                && badPorts.isEmpty
                && goodPorts == [443, 80, 53, 123, 1194, 65142]
                && bogusRes?.outcome == .skipped,
            "notConn=\(notConnState.rawValue), evErr=\(evErrLocs.count), evValid=\(evValidLocs.count), wsErr=\(wsErrLocs.count), badPorts=\(badPorts.count), goodPorts=\(goodPorts.count), bogusOutcome=\(String(describing: bogusRes?.outcome))"
        )

        // A real TrashService call in a synthetic home in this runner's
        // private work directory. Never touch the logged-in user's Trash.
        do {
            let fixtureHome = workURL.appendingPathComponent("SyntheticTrashHome")
            let service = TrashService(home: fixtureHome)
            try fm.createDirectory(at: service.trashURL, withIntermediateDirectories: true)
            let first = service.trashURL.appendingPathComponent("reviewed.txt")
            let late = service.trashURL.appendingPathComponent("late.txt")
            try Data("reviewed".utf8).write(to: first, options: .withoutOverwriting)
            let snapshot = service.read()
            try Data("late".utf8).write(to: late, options: .withoutOverwriting)
            let refusal = service.empty(reviewed: snapshot)
            let preserved = refusal.removedCount == 0 && !refusal.failures.isEmpty &&
                fm.fileExists(atPath: first.path) && fm.fileExists(atPath: late.path)
            let fresh = service.empty(reviewed: service.read())
            record("A7_reviewed_trash_identity", snapshot.count == 1 && preserved &&
                fresh.removedCount == 2 && fresh.failures.isEmpty && service.read().count == 0,
                "Late entry preserved on stale review: \(preserved); fresh review removed \(fresh.removedCount) fixture entries.")
        } catch {
            record("A7_reviewed_trash_identity", false, "Synthetic Trash fixture failed: \(error)")
        }

        routesWin.orderOut(nil)
        routesWin.contentView = nil
        routesWin.close()
        defaults.synchronize()
        let wroteReport = writeReport(outPath: outPath, phase: phase, fixturePath: fixturePath, suiteName: suiteName, checks: checks, screenshots: screenshots)
        return wroteReport && checks.allSatisfy(\.passed) ? 0 : 1
    }

    /// Canonical roots and previously nonexistent descendants must use the
    /// same physical path spelling. Foundation can otherwise produce "/tmp"
    /// for the existing root and "/private/tmp/new" for a nonexistent leaf.
    /// Walk only missing components back to their nearest real ancestor;
    /// never interpret a dangling symlink as a new directory.
    private static func canonicalAcceptanceDirectory(
        _ requested: URL, rejectLeafSymlink: Bool
    ) -> URL? {
        var existing = requested.standardizedFileURL
        var missing: [String] = []
        if rejectLeafSymlink,
           (try? existing.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
            return nil
        }
        while true {
            if let resolved = realpath(existing.path, nil) {
                defer { free(resolved) }
                var canonical = URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
                for component in missing.reversed() {
                    canonical.appendPathComponent(component, isDirectory: true)
                }
                return canonical
            }
            var item = stat()
            guard lstat(existing.path, &item) != 0, errno == ENOENT,
                  existing.path != "/" else { return nil }
            missing.append(existing.lastPathComponent)
            existing.deleteLastPathComponent()
        }
    }

    private static func containsNoSymlinks(_ root: URL) throws -> Bool {
        guard let children = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isSymbolicLinkKey]
        ) else { return false }
        for case let child as URL in children {
            guard try child.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else { return false }
        }
        return true
    }

    @discardableResult
    private static func writeReport(
        outPath: String,
        phase: String,
        fixturePath: String,
        suiteName: String,
        checks: [CheckRecord],
        screenshots: [String]
    ) -> Bool {
        let report = AcceptanceReport(
            app: "Housekeeper",
            phase: phase,
            fixturePath: fixturePath,
            defaultsSuite: suiteName,
            passed: checks.allSatisfy(\.passed),
            checks: checks,
            screenshots: screenshots
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data = try encoder.encode(report)
            try data.write(to: URL(fileURLWithPath: outPath), options: .withoutOverwriting)
            return true
        } catch {
            fputs("Could not write a new acceptance report.\n", stderr)
            return false
        }
    }
}
