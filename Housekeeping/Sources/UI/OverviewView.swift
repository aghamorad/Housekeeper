import SwiftUI
import AppKit
import CoreServices

/// The flagship Command Deck for Housekeeper.
/// Combines live storage health, instant 1-click hero launch tiles, live tool search,
/// and a balanced 2-column kitchen-sink grid — 100% event-driven (0.0% idle CPU).
struct OverviewView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.uiStyle) private var style
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var vitals = SystemVitals.shared
    @ObservedObject private var helper = PrivilegedHelper.shared
    @State private var mascotHovered = false
    @State private var filterText = ""
    @State private var mergingBackgroundItem = false
    @State private var backgroundMergeMessage: String?
    @State private var tourStep: Int? = nil
    @AppStorage("housekeeper.showAllToolsOnDeck.v2") private var showAllToolsOnDeck = false
    @StateObject private var mostUsedApps = MostUsedAppsStore()

    @AppStorage("housekeeper.guidedHome") private var guidedHome = true
    private static let tourDoneKey = "housekeeping.overviewTourDone.v1"

    private struct ToolEntry: Identifiable {
        let id: String
        let title: String
        let detail: String
        let icon: String
        let keywords: String
        let action: () -> Void
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    if guidedHome {
                        Text("Housekeeper")
                            .zoomCustomFont("Avenir Next", size: 28, weight: .semibold)
                    }
                    Spacer()
                    Picker("Home layout", selection: $guidedHome) {
                        Text("Simple").tag(true)
                        Text("Full").tag(false)
                    }.pickerStyle(.segmented).labelsHidden().controlSize(.large).frame(width: 190)
                }
                if guidedHome {
                    guidedTasks.transition(.opacity)
                } else {
                    fullHome.transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: guidedHome)
            .frame(maxWidth: 960, alignment: .leading)
            .padding(26)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .overlayPreferenceValue(HousekeeperTourKey.self) { anchors in
            HousekeeperGuidedTourOverlay(anchors: anchors, stepIndex: $tourStep, accent: style.accent) {
                UserDefaults.standard.set(true, forKey: Self.tourDoneKey)
            }
        }
    }

    private var guidedTasks: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("What would you like to do?")
                    .zoomCustomFont("Avenir Next", size: 24, weight: .bold)
                Text("Pick a task below. Nothing is deleted or changed until you approve it.")
                    .zoomCustomFont("Avenir Next", size: 14)
                    .foregroundStyle(style.secondaryText)
            }

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 14),
                    GridItem(.flexible(), spacing: 14)
                ],
                spacing: 14
            ) {
                taskRow(
                    "Check my Mac",
                    "Review storage, permissions, and startup apps.",
                    "checkmark.shield.fill",
                    colors: [Color(red: 0.16, green: 0.78, blue: 0.56), Color(red: 0.08, green: 0.52, blue: 0.48)]
                ) {
                    appState.requestedMacCheck = true
                    appState.showHousekeeper = true
                }
                taskRow(
                    "SSD & Drive Health",
                    "Wear, temperature, shutdowns, and USB stability.",
                    "externaldrive.badge.checkmark",
                    colors: [Color(red: 0.24, green: 0.62, blue: 0.98), Color(red: 0.20, green: 0.34, blue: 0.86)]
                ) {
                    appState.showDriveHealth = true
                }
                taskRow(
                    "Free up space",
                    "See what takes room and review before cleanup.",
                    "internaldrive.fill",
                    colors: [Color(red: 0.98, green: 0.66, blue: 0.20), Color(red: 0.90, green: 0.38, blue: 0.20)]
                ) { appState.showClean = true }
                taskRow(
                    "Update my apps",
                    "Check macOS apps and Homebrew for updates.",
                    "arrow.down.circle.fill",
                    colors: [Color(red: 0.64, green: 0.42, blue: 0.98), Color(red: 0.44, green: 0.22, blue: 0.82)]
                ) { appState.showUpdateList = true }
                taskRow(
                    "Terminal & Homebrew",
                    "Find broken links or wrong command copies.",
                    "terminal.fill",
                    colors: [Color(red: 0.96, green: 0.34, blue: 0.48), Color(red: 0.72, green: 0.16, blue: 0.34)]
                ) { appState.showSetupCheck = true }
                if appState.scanResults != nil {
                    taskRow(
                        "Last scan results",
                        "Continue reviewing your most recent scan.",
                        "list.bullet.rectangle.fill",
                        colors: [Color(red: 0.22, green: 0.78, blue: 0.88), Color(red: 0.12, green: 0.48, blue: 0.66)]
                    ) {
                        appState.showOverview = false
                        appState.flowStep = .review
                    }
                }
            }

            OverviewMostUsedAppsSection(store: mostUsedApps)

            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .zoomSystemFont(size: 12, weight: .semibold)
                    .foregroundStyle(style.secondaryText.opacity(0.8))
                Text("Switch to Full anytime for every tool, search, and walkthrough.")
                    .zoomCustomFont("Avenir Next", size: 13.5)
                    .foregroundStyle(style.secondaryText)
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: 780)
        .onAppear {
            mostUsedApps.refreshInBackgroundIfNeeded()
        }
        .onDisappear {
            mostUsedApps.cancelBackgroundRefresh()
        }
    }

    private func taskRow(_ name: String, _ detail: String, _ icon: String, colors: [Color], action: @escaping () -> Void) -> some View {
        OverviewSimpleTaskRow(name: name, detail: detail, icon: icon, colors: colors, action: action)
    }

    @ViewBuilder private var fullHome: some View {
        headerBar
        if helper.needsAssociationRepair {
            duplicateBackgroundItemBanner
        } else if let merged = backgroundMergeMessage {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(style.positive)
                Text(merged)
                    .zoomSystemFont(size: 12.5)
                    .foregroundStyle(style.text)
                Spacer()
                Button {
                    backgroundMergeMessage = nil
                } label: {
                    Image(systemName: "xmark")
                        .zoomSystemFont(size: 10, weight: .semibold)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(12)
            .housekeepingCard(cornerRadius: 12)
        }
        if let zombie = vitals.snapshot.zombieCandidates.first {
            zombieAlertBanner(zombie)
        }
        if let inhibitor = vitals.snapshot.sleepInhibitor {
            sleepInhibitorBanner(inhibitor)
        }
        OverviewStorageCard(scan: { appState.startScan() }, browse: { appState.showDiskBrowser = true })
            .housekeeperTourTarget(.storage)
        OverviewActivity(model: appState.cleaner) { appState.showClean = true }
        if let results = appState.scanResults {
            Button {
                appState.showOverview = false
                appState.flowStep = .review
            } label: {
                HStack {
                    Label("Return to scan results", systemImage: "list.bullet.rectangle")
                    Spacer()
                    Text("\(results.foundItems.count) items · \(results.summary.totalSize.sizeDescription)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .zoomSystemFont(size: 11, weight: .semibold)
                        .foregroundStyle(.tertiary)
                }
                .zoomSystemFont(size: 13)
                .padding(14)
                .contentShape(Rectangle())
            }
            .buttonStyle(HousekeepingPressableStyle(pressedScale: 0.99))
            .housekeepingCard(cornerRadius: 12)
        }
        // 4 tactile everyday launch tiles
        if filterText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            heroQuickDeck
                .housekeeperTourTarget(.heroDeck)
        }
        // Instant filter bar across every tool in the kitchen sink
        searchBar
            .housekeeperTourTarget(.search)
        let query = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if query.isEmpty {
            let toolCount = allToolSections.flatMap(\.items).count
            VStack(alignment: .leading, spacing: 14) {
                Button {
                    HousekeepingFeedback.press()
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        showAllToolsOnDeck.toggle()
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "square.grid.2x2")
                            .zoomSystemFont(size: 13, weight: .semibold)
                            .foregroundStyle(style.accent)
                        Text("All Utilities (\(toolCount))")
                            .zoomSystemFont(size: 13.5, weight: .semibold)
                            .foregroundStyle(style.text)
                        Spacer()
                        Text(showAllToolsOnDeck ? "Hide" : "Show All")
                            .zoomSystemFont(size: 12, weight: .semibold)
                            .foregroundStyle(.secondary)
                        Image(systemName: showAllToolsOnDeck ? "chevron.up" : "chevron.down")
                            .zoomSystemFont(size: 11, weight: .semibold)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .liquidGlassChrome(in: Capsule(), interactive: true)
                if showAllToolsOnDeck {
                    twoColumnKitchenSink
                }
            }
        } else {
            filteredToolList(query: query)
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 14) {
            AnimatedCleaningMascotStage(
                mode: appState.cleaner.phase == .scanning ? .scanningFolders : .maintenance,
                isActive: mascotHovered || appState.cleaner.phase == .scanning,
                size: 56,
                showFolderTrack: false,
                accent: style.accent
            )
            .scaleEffect(mascotHovered && !reduceMotion ? 1.09 : 1.0)
            .onHover { mascotHovered = $0 }
            .onTapGesture {
                HousekeepingFeedback.press()
                appState.showHousekeeper = true
            }
            .contextMenu {
                Button("Talk to Housekeeper…") {
                    appState.showHousekeeper = true
                }
                Button("Scan My Mac") {
                    appState.startScan()
                }
                Button("Open Cloudflare Clean VPN") {
                    appState.showCloudflareVPN = true
                }
                Divider()
                Button("Make Text Bigger (⌘+)") {
                    TextZoom.step(by: 1)
                }
                Button("Make Text Smaller (⌘-)") {
                    TextZoom.step(by: -1)
                }
                Button("Reset Text Size") {
                    TextZoom.reset()
                }
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.65), value: mascotHovered)
            .help("Click or right-click the Housekeeper to talk, scan, or zoom text.")
            .housekeeperTourTarget(.mascot)

            // The window's own top bar already says "Housekeeper / Overview";
            // one quiet line is enough here so the screen does not shout.
            Text("Reads storage, vitals, and network health. Moves nothing until you approve.")
                .font(style.smallFont)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 16)

            Button {
                filterText = ""
                withAnimation(.easeOut(duration: 0.18)) {
                    tourStep = 0
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "safari")
                        .zoomSystemFont(size: 11.5, weight: .semibold)
                    Text("Guide")
                        .zoomSystemFont(size: 11.5, weight: .semibold)
                }
                .foregroundStyle(style.accent)
                .padding(.horizontal, 11)
                .padding(.vertical, 5.5)
                .background(Capsule().fill(style.accent.opacity(0.14)))
                .overlay(Capsule().strokeBorder(style.accent.opacity(0.45), lineWidth: 0.75))
            }
            .buttonStyle(.plain)
            .help("Take the 30-second interactive walkthrough")

            HStack(spacing: 8) {
                Label(Host.current().localizedName ?? "This Mac", systemImage: "desktopcomputer")
                    .zoomSystemFont(size: 11.5, weight: .medium)
                    .foregroundStyle(.secondary)
                Text("·")
                    .foregroundStyle(.tertiary)
                Text(HardwareProfile.kind)
                    .zoomSystemFont(size: 11, weight: .semibold, design: .monospaced)
                    .foregroundStyle(style.accent)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(Color.primary.opacity(0.05)))
            .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 0.75))
        }
    }

    private var duplicateBackgroundItemBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "square.on.square.badge.person.crop")
                    .zoomSystemFont(size: 16, weight: .semibold)
                    .foregroundStyle(style.caution)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Two Housekeeper background items detected")
                        .zoomSystemFont(size: 13, weight: .semibold)
                    Text("Update the helper plist once so macOS Login Items & Extensions groups everything under a single Housekeeper entry.")
                        .zoomSystemFont(size: 12)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 10)
                ThemeButton(
                    title: mergingBackgroundItem ? "Merging…" : "Merge Into One",
                    systemImage: "arrow.triangle.merge",
                    isPrimary: true,
                    isEnabled: !mergingBackgroundItem
                ) {
                    backgroundMergeMessage = nil
                    mergingBackgroundItem = true
                    Task {
                        do {
                            try await helper.install()
                            backgroundMergeMessage = "Merged! macOS now groups Housekeeper's helper under the single Housekeeper entry."
                        } catch {
                            backgroundMergeMessage = error.localizedDescription
                        }
                        mergingBackgroundItem = false
                        helper.refresh()
                    }
                }
            }

            if let err = backgroundMergeMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .zoomSystemFont(size: 11.5)
                        .foregroundStyle(style.caution)
                    Text(err)
                        .zoomSystemFont(size: 11.5)
                        .foregroundStyle(style.caution)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
            }
        }
        .padding(16)
        .housekeepingCard(cornerRadius: 20, highlighted: true)
    }

    // MARK: - Hero Quick Launchpad (4 Everyday Actions)

    private var heroQuickDeck: some View {
        LiquidGlassGroup(spacing: 14) {
            HStack(spacing: 14) {
                OverviewHeroTile(
                    title: "Clean Up",
                    subtitle: "Safe junk & caches",
                    icon: "sparkles"
                ) { appState.showClean = true }

                OverviewHeroTile(
                    title: "Clean VPN",
                    subtitle: "WARP & Clean IPs",
                    icon: "checkmark.shield.fill"
                ) { appState.showCloudflareVPN = true }

                OverviewHeroTile(
                    title: "Speed Test",
                    subtitle: "Ping & throughput",
                    icon: "speedometer"
                ) { appState.showSpeedTest = true }

                OverviewHeroTile(
                    title: "AI Advisor",
                    subtitle: "LLMs, image tools & agents",
                    icon: "cpu"
                ) { appState.showLocalModels = true }
            }
        }
    }

    // MARK: - Live Filter Bar

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .zoomSystemFont(size: 12.5, weight: .medium)
                .foregroundStyle(.secondary)
            TextField("Filter tools… (VPN, DNS, fans, YouTube, audiobook, trash)", text: $filterText)
                .textFieldStyle(.plain)
                .zoomSystemFont(size: 13)
            if !filterText.isEmpty {
                Button {
                    HousekeepingFeedback.press()
                    withAnimation(HousekeepingMotion.hover) { filterText = "" }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .zoomSystemFont(size: 12.5)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            } else {
                Text("⌘/")
                    .zoomSystemFont(size: 10.5, weight: .semibold, design: .monospaced)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .liquidGlassChrome(in: Capsule(), interactive: true)
    }

    // MARK: - 2-Column Kitchen Sink

    private var allToolSections: [(title: String, items: [ToolEntry])] {
        [
            ("System Care", [
                ToolEntry(id: "clean", title: "Clean Up", detail: "Caches, installers, and removable app data.", icon: "sparkles", keywords: "junk cache trash logs") {
                    appState.showClean = true
                },
                ToolEntry(id: "updates", title: "Update Apps", detail: "Mac apps, Homebrew packages, and App Store.", icon: "arrow.triangle.2.circlepath", keywords: "brew cask upgrade") {
                    appState.showUpdateList = true
                },
                ToolEntry(id: "uninstall", title: "Uninstall Apps", detail: "Remove apps along with leftover support files.", icon: "xmark.app", keywords: "delete remove leftovers") {
                    appState.showUninstaller = true
                },
                ToolEntry(id: "downloaded", title: "Open a Downloaded App", detail: "Clear a download flag safely without touching signatures.", icon: "checkmark.shield", keywords: "gatekeeper quarantine xattr") {
                    appState.showAppRepair = true
                }
            ]),
            ("Network & VPN", [
                ToolEntry(id: "cfvpn", title: "Cloudflare Clean VPN", detail: "AmneziaWG WARP configs & Clean Cloudflare IP VLESS scanner.", icon: "checkmark.shield.fill", keywords: "cloudflare warp amnezia bpb vless clean ip fragment") {
                    appState.showCloudflareVPN = true
                },
                ToolEntry(id: "routes", title: "Route Sweep", detail: "Test VPN locations and protocols for reachability.", icon: "network", keywords: "windscribe surfshark expressvpn") {
                    appState.showRoutes = true
                },
                ToolEntry(id: "speed", title: "Speed Test", detail: "Measure download, upload, ping, and jitter.", icon: "speedometer", keywords: "mbps internet ping") {
                    appState.showSpeedTest = true
                },
                ToolEntry(id: "dns", title: "DNS Switcher", detail: "1-click Iranian & privacy DNS presets or reset.", icon: "globe", keywords: "shecan begzar electro 403") {
                    appState.showDNSSwitcher = true
                },
                ToolEntry(id: "tunnels", title: "VPN Tunnels", detail: "Inspect active utun interfaces and VPN services.", icon: "lock.shield", keywords: "utun fix internet") {
                    appState.showVPNTunnels = true
                }
            ]),
            ("Hardware & Vitals", [
                ToolEntry(id: "fans", title: "Cooling & Fans", detail: "Live thermal sensors and fan speed control.", icon: "fan.fill", keywords: "temperature smc heat") {
                    appState.showFanControl = true
                },
                ToolEntry(id: "battery", title: "Battery Health", detail: "Cycle count, battery wear, and sleep drain checks.", icon: "battery.100.bolt", keywords: "power charger cycles") {
                    appState.showBatteryHealth = true
                },
                ToolEntry(id: "drivehealth", title: "Drive Health & SSD Wear", detail: "SMART wear, temperature, unsafe shutdowns, and USB link errors.", icon: "externaldrive.badge.checkmark", keywords: "ssd smart health sandisk usb temperature wear") {
                    appState.showDriveHealth = true
                },
                ToolEntry(id: "space", title: "Space Lens", detail: "Browse folders and search subfolders by real size.", icon: "internaldrive", keywords: "disk storage files") {
                    appState.showDiskBrowser = true
                },
                ToolEntry(id: "activity", title: "Background Activity", detail: "Inspect running processes and login items.", icon: "list.bullet.rectangle", keywords: "cpu ram memory processes") {
                    appState.showBackgroundActivity = true
                }
            ]),
            ("Studios & AI", [
                ToolEntry(id: "mediadock", title: "Media Studio (MediaDock)", detail: "Download YouTube, Spotify & Apple Music (Intel + Silicon).", icon: "play.rectangle.fill", keywords: "youtube spotify apple music yt-dlp ffmpeg") {
                    appState.showMediaDock = true
                },
                ToolEntry(id: "bookbind", title: "Bookbind Studio", detail: "Merge audio tracks into chaptered M4B audiobooks.", icon: "book.closed.fill", keywords: "audiobook m4b mp3 chapters") {
                    appState.showBookbind = true
                },
                ToolEntry(id: "models", title: "AI Advisor & Models", detail: "Best LLMs, image tools, agents, and local RAM advisor.", icon: "cpu", keywords: "llm ollama mlx mflux agents image advisor hermes") {
                    appState.showLocalModels = true
                },
                ToolEntry(id: "spoof", title: "Spoof Location", detail: "USB GPS location helper for iPhone.", icon: "location.slash", keywords: "iphone gps developer mode") {
                    appState.showPhone = true
                }
            ])
        ]
    }

    private var twoColumnKitchenSink: some View {
        let sections = allToolSections
        return LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 16, alignment: .top), GridItem(.flexible(), spacing: 16, alignment: .top)],
            alignment: .leading,
            spacing: 16
        ) {
            ForEach(sections, id: \.title) { section in
                groupedSection(title: section.title) {
                    ForEach(Array(section.items.enumerated()), id: \.element.id) { idx, item in
                        if idx > 0 {
                            Divider().padding(.leading, 48)
                        }
                        OverviewToolRow(title: item.title, detail: item.detail, icon: item.icon, action: item.action)
                    }
                }
            }
        }
    }

    private func filteredToolList(query: String) -> some View {
        let matches = allToolSections.flatMap(\.items).filter {
            $0.title.lowercased().contains(query)
                || $0.detail.lowercased().contains(query)
                || $0.keywords.lowercased().contains(query)
        }
        return groupedSection(title: "Matching Tools (\(matches.count))") {
            if matches.isEmpty {
                Text("No tools match '\(filterText)'.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(Array(matches.enumerated()), id: \.element.id) { idx, item in
                    if idx > 0 { Divider().padding(.leading, 48) }
                    OverviewToolRow(title: item.title, detail: item.detail, icon: item.icon, action: item.action)
                }
            }
        }
    }

    private func groupedSection<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title)
                .zoomSystemFont(size: 13, weight: .semibold)
                .foregroundStyle(.secondary)
                .padding(.leading, 8)
            VStack(spacing: 0) {
                content()
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .housekeepingCard(cornerRadius: 20)
        }
    }

    private func zombieAlertBanner(_ process: ProcessLoad) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .zoomSystemFont(size: 16)
                .foregroundStyle(style.negative)
            VStack(alignment: .leading, spacing: 2) {
                Text("Runaway Task: \(process.name)")
                    .zoomSystemFont(size: 13, weight: .semibold)
                Text("Using \(Int(process.cpu * 100))% CPU continuously.")
                    .zoomSystemFont(size: 12)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            ThemeButton(title: "Stop Task", isPrimary: false) {
                SystemVitals.terminate(pid: process.id, force: true)
            }
        }
        .padding(14)
        .background(style.negative.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(style.negative.opacity(0.25), lineWidth: 0.75))
    }

    private func sleepInhibitorBanner(_ process: ProcessLoad) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "moon.zzz")
                .zoomSystemFont(size: 16)
                .foregroundStyle(style.caution)
            VStack(alignment: .leading, spacing: 2) {
                Text("Mac Sleep Prevented")
                    .zoomSystemFont(size: 13, weight: .semibold)
                Text("'\(process.name)' is currently preventing automatic sleep.")
                    .zoomSystemFont(size: 12)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            ThemeButton(title: "Allow Sleep", isPrimary: false) {
                SystemVitals.terminate(pid: process.id, force: false)
            }
        }
        .padding(14)
        .background(style.caution.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(style.caution.opacity(0.25), lineWidth: 0.75))
    }
}

private struct OverviewSimpleTaskRow: View {
    let name: String
    let detail: String
    let icon: String
    let colors: [Color]
    let action: () -> Void

    @Environment(\.uiStyle) private var style
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var primaryTint: Color { colors.first ?? style.accent }
    private var secondaryTint: Color { colors.last ?? style.accent }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [primaryTint, secondaryTint],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .shadow(
                            color: primaryTint.opacity(hovering ? 0.52 : 0.24),
                            radius: hovering ? 12 : 6,
                            x: 0,
                            y: hovering ? 4 : 2
                        )
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.55), Color.white.opacity(0.10)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.0
                        )
                    if #available(macOS 14.0, *) {
                        Image(systemName: icon)
                            .zoomSystemFont(size: 20, weight: .semibold)
                            .foregroundStyle(.white)
                            .symbolEffect(.bounce.up, value: hovering && !reduceMotion)
                    } else {
                        Image(systemName: icon)
                            .zoomSystemFont(size: 20, weight: .semibold)
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 48, height: 48)
                .scaleEffect(hovering && !reduceMotion ? 1.07 : 1.0)

                VStack(alignment: .leading, spacing: 3) {
                    Text(name)
                        .zoomCustomFont("Avenir Next", size: 16.5, weight: .semibold)
                        .foregroundStyle(style.text)
                        .lineLimit(1)
                    Text(detail)
                        .zoomCustomFont("Avenir Next", size: 12.5)
                        .foregroundStyle(style.secondaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .zoomSystemFont(size: 11, weight: .bold)
                    .foregroundStyle(hovering ? .white : style.secondaryText.opacity(0.75))
                    .frame(width: 24, height: 24)
                    .background(
                        Circle().fill(hovering ? primaryTint.opacity(0.75) : Color.white.opacity(0.06))
                    )
                    .offset(x: hovering && !reduceMotion ? 2 : 0)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(hovering ? primaryTint.opacity(0.11) : Color.primary.opacity(0.03))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(
                        hovering ? primaryTint.opacity(0.45) : style.border.opacity(0.55),
                        lineWidth: hovering ? 1.1 : 0.8
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(HousekeepingPressableStyle(pressedScale: 0.98, haptic: true))
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.72), value: hovering)
    }
}

private struct OverviewHeroTile: View {
    let title: String
    let subtitle: String
    let icon: String
    let action: () -> Void

    @Environment(\.uiStyle) private var style
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(style.accent.opacity(hovering ? 0.26 : 0.14))
                    Image(systemName: icon)
                        .zoomSystemFont(size: 17, weight: .semibold)
                        .foregroundStyle(style.accent)
                        .scaleEffect(hovering && !reduceMotion ? 1.12 : 1.0)
                }
                .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .zoomCustomFont("Avenir Next", size: 14.5, weight: .semibold)
                        .foregroundStyle(style.text)
                    Text(subtitle)
                        .zoomCustomFont("Avenir Next", size: 11.5)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlassChrome(
                in: RoundedRectangle(cornerRadius: 20, style: .continuous),
                tint: hovering ? style.accent.opacity(0.20) : nil,
                interactive: true
            )
            .overlay {
                if !reduceMotion {
                    GeometryReader { proxy in
                        LinearGradient(
                            colors: [.clear, Color.white.opacity(0.18), .clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .frame(width: max(48, proxy.size.width * 0.45))
                        .offset(x: hovering ? proxy.size.width * 1.1 : -proxy.size.width * 0.7)
                        .animation(.easeOut(duration: 0.46), value: hovering)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .allowsHitTesting(false)
                }
            }
            .shadow(color: hovering ? style.accent.opacity(0.22) : .clear, radius: 12, y: 5)
            .offset(y: hovering && !reduceMotion ? -3 : 0)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(HousekeepingPressableStyle(pressedScale: 0.97, haptic: true))
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : HousekeepingMotion.hover, value: hovering)
    }
}

private struct OverviewToolRow: View {
    let title: String
    let detail: String
    let icon: String
    let action: () -> Void
    @Environment(\.uiStyle) private var style
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(style.accent.opacity(hovering ? 0.20 : 0.11))
                    Image(systemName: icon)
                        .zoomSystemFont(size: 14, weight: hovering ? .semibold : .medium)
                        .foregroundStyle(style.accent)
                        .scaleEffect(hovering && !reduceMotion ? 1.08 : 1.0)
                }
                .frame(width: 32, height: 32)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .zoomSystemFont(size: 13.5, weight: .medium)
                        .foregroundStyle(style.text)
                    Text(detail)
                        .zoomSystemFont(size: 11.5)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .zoomSystemFont(size: 10.5, weight: .semibold)
                    .foregroundStyle(hovering ? style.accent : Color.secondary.opacity(0.42))
                    .offset(x: hovering && !reduceMotion ? 3 : 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(hovering ? style.accent.opacity(0.08) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(HousekeepingPressableStyle(pressedScale: 0.99, haptic: true))
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : HousekeepingMotion.hover, value: hovering)
        .accessibilityLabel(title)
    }
}

private struct OverviewStorageCard: View {
    let scan: () -> Void
    let browse: () -> Void
    @Environment(\.uiStyle) private var style
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var reading: VolumeReading?

    private struct VolumeReading: Sendable {
        let name: String
        let total: Int64
        let available: Int64
        let purgeable: Int64
        var used: Int64 { max(0, total - available) }
        var fraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(reading?.name ?? "Mac Storage")
                        .zoomSystemFont(size: 12, weight: .semibold)
                        .foregroundStyle(.secondary)
                    if let reading {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(reading.available.diskReadable)
                                .zoomSystemFont(size: 28, weight: .semibold, design: .rounded)
                                .monospacedDigit()
                            Text("available of \(reading.total.diskReadable)")
                                .zoomSystemFont(size: 13)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    } else {
                        Text("Reading storage…")
                            .zoomSystemFont(size: 20, weight: .semibold)
                    }
                }
                Spacer(minLength: 16)
                HStack(spacing: 8) {
                    ThemeButton(title: "Browse Disk", isPrimary: false, action: browse)
                    ThemeButton(title: "Scan My Mac", systemImage: "magnifyingglass", isPrimary: true, action: scan)
                }
            }

            VStack(spacing: 6) {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.08))
                        Capsule()
                            .fill(LinearGradient(colors: [style.accentShaded, style.accent], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(0, geometry.size.width * (reading?.fraction ?? 0)))
                            .overlay(alignment: .top) { Capsule().fill(.white.opacity(0.18)).frame(height: 1) }
                    }
                }
                .frame(height: 7)
                .animation(reduceMotion ? nil : .spring(response: 0.65, dampingFraction: 0.85), value: reading?.fraction ?? 0)

                HStack {
                    if let reading {
                        if reading.purgeable >= 1_000_000_000 {
                            Text("\(reading.used.diskReadable) used · includes \(reading.purgeable.diskReadable) macOS purgeable")
                        } else {
                            Text("\(reading.used.diskReadable) used")
                        }
                        Spacer()
                        Text("\(Int((reading.fraction * 100).rounded()))% full")
                    } else {
                        Text("Scanning reads your files without moving anything.")
                    }
                }
                .zoomSystemFont(size: 11.5)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
        }
        .padding(20)
        .housekeepingCard(cornerRadius: 22, prominent: true)
        .task {
            let result = await Task.detached(priority: .utility) {
                let home = FileManager.default.homeDirectoryForCurrentUser
                guard let values = try? home.resourceValues(forKeys: [
                    .volumeTotalCapacityKey,
                    .volumeAvailableCapacityForImportantUsageKey,
                    .volumeAvailableCapacityKey,
                    .volumeNameKey
                ]),
                      let total = values.volumeTotalCapacity else { return nil as VolumeReading? }
                let strict = values.volumeAvailableCapacity.map(Int64.init)
                let important = values.volumeAvailableCapacityForImportantUsage
                guard let available = important ?? strict else { return nil as VolumeReading? }
                let purgeable = (important != nil && strict != nil) ? max(0, important! - strict!) : 0
                return VolumeReading(
                    name: values.volumeName ?? "Mac Storage",
                    total: Int64(total),
                    available: min(Int64(total), max(0, available)),
                    purgeable: purgeable
                )
            }.value
            withAnimation(reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.86)) {
                reading = result
            }
        }
    }
}

private struct OverviewActivity: View {
    @Environment(\.uiStyle) private var style
    @ObservedObject var model: CleanerModel
    let open: () -> Void

    var body: some View {
        if model.phase != .idle {
            Button(action: open) {
                HStack(spacing: 12) {
                    if model.phase == .scanning { ProgressView().controlSize(.small) }
                    else { Image(systemName: "list.bullet.rectangle").foregroundStyle(.secondary) }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.phase == .scanning ? "Clean Up is scanning" : "Your Clean Up results")
                            .zoomSystemFont(size: 13, weight: .semibold)
                        Text(model.phase == .scanning ? model.progressLine : "\(model.candidates.count) items · \(model.cleanerTotal.sizeDescription)\(model.wasStopped ? " · Partial scan" : "")")
                            .zoomSystemFont(size: 12).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").zoomSystemFont(size: 11).foregroundStyle(.secondary)
                }
                .padding(14)
                .contentShape(Rectangle())
            }
            .buttonStyle(HousekeepingPressableStyle(pressedScale: 0.99))
            .housekeepingCard(cornerRadius: 12)
        }
    }
}

struct SidebarNavigationRow: View {
    @AppStorage("housekeeper.guidedHome") private var guided = true
    @Environment(\.uiStyle) private var style
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    let icon: String
    let selected: Bool
    var enabled = true
    var selectionNamespace: Namespace.ID? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .zoomSystemFont(size: 14, weight: selected ? .semibold : .medium)
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(selected ? style.accent : (hovering ? style.text : .secondary))
                    .scaleEffect(hovering && !selected && !reduceMotion ? 1.07 : 1.0)
                    .frame(width: 18, height: 18, alignment: .center)
                Text(title)
                    .zoomCustomFont("Avenir Next", size: guided ? 15 : 13.5, weight: selected ? .semibold : .medium)
                    .foregroundStyle(selected ? style.text : (hovering ? style.text : style.secondaryText))
                    .lineLimit(guided ? 2 : 1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .frame(maxWidth: .infinity, minHeight: guided ? 44 : 30, alignment: .leading)
            .background {
                if selected {
                    activePill
                } else if hovering {
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(0.065))
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(HousekeepingPressableStyle(pressedScale: 0.975, haptic: true))
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : HousekeepingMotion.hover, value: hovering)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var activePill: some View {
        let pill = Capsule(style: .continuous)
            .fill(Color.clear)
            .liquidGlassChrome(in: Capsule(style: .continuous), tint: style.accent.opacity(0.28), interactive: true)
        if let selectionNamespace, !reduceMotion {
            pill.matchedGeometryEffect(id: "sidebarActivePill", in: selectionNamespace)
        } else {
            pill
        }
    }
}

// MARK: - Interactive Spotlight & Curved-Arrow Guided Tutorial

private enum HousekeeperTourTargetID: String, CaseIterable, Hashable {
    case storage
    case heroDeck
    case search
    case mascot
}

private struct HousekeeperTourKey: PreferenceKey {
    static let defaultValue: [HousekeeperTourTargetID: Anchor<CGRect>] = [:]
    static func reduce(value: inout [HousekeeperTourTargetID: Anchor<CGRect>], nextValue: () -> [HousekeeperTourTargetID: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private extension View {
    func housekeeperTourTarget(_ id: HousekeeperTourTargetID) -> some View {
        anchorPreference(key: HousekeeperTourKey.self, value: .bounds) { [id: $0] }
    }
}

private struct HousekeeperTourStep {
    let target: HousekeeperTourTargetID
    let title: String
    let body: String

    static let all: [HousekeeperTourStep] = [
        HousekeeperTourStep(
            target: .storage,
            title: "1. Live Mac storage & safe scan",
            body: "See real free space at a glance. Click Scan Mac or Browse Drive anytime — nothing is ever moved or deleted until you approve."
        ),
        HousekeeperTourStep(
            target: .heroDeck,
            title: "2. Four everyday launch tiles",
            body: "Jump straight into Clean Up (including AI Junk & Purgeable Space), Space Lens, Cloudflare Clean VPN, or Route Sweep with one click."
        ),
        HousekeeperTourStep(
            target: .search,
            title: "3. Find any tool in seconds",
            body: "Type a word like \"vpn\", \"fan\", \"bookbind\", or \"dns\" right here — or press ⌘/ anywhere in the app for Quick Jump."
        ),
        HousekeeperTourStep(
            target: .mascot,
            title: "4. Talk to Housekeeper or zoom text",
            body: "Click the mascot to ask questions about your Mac, or right-click it anytime to scan or scale text larger (⌘+ / ⌘-)."
        ),
    ]
}

private struct HousekeeperGuidedTourOverlay: View {
    let anchors: [HousekeeperTourTargetID: Anchor<CGRect>]
    @Binding var stepIndex: Int?
    let accent: Color
    let onFinish: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let idx = stepIndex, HousekeeperTourStep.all.indices.contains(idx) {
            let step = HousekeeperTourStep.all[idx]
            GeometryReader { geo in
                let rawRect: CGRect = anchors[step.target].map { geo[$0] } ?? CGRect(x: 40, y: 120, width: 320, height: 90)
                let spot = rawRect.insetBy(dx: -8, dy: -8)
                let p = place(spot: spot, in: geo.size)

                ZStack(alignment: .topLeading) {
                    HousekeeperSpotlightMask(cutout: spot, radius: 18)
                        .fill(Color.black.opacity(0.62), style: FillStyle(eoFill: true))
                        .onTapGesture { advance(from: idx) }

                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(accent, lineWidth: 2.5)
                        .shadow(color: accent.opacity(0.55), radius: 14)
                        .frame(width: spot.width, height: spot.height)
                        .position(x: spot.midX, y: spot.midY)
                        .allowsHitTesting(false)

                    HousekeeperCurvedArrow(start: p.arrowStart, control: p.arrowControl, end: p.arrowEnd, color: accent)
                        .allowsHitTesting(false)

                    bubble(step: step, index: idx)
                        .frame(width: p.size.width)
                        .position(x: p.origin.x + p.size.width / 2, y: p.origin.y + p.size.height / 2)
                }
            }
            .transition(.opacity)
        }
    }

    private func bubble(step: HousekeeperTourStep, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(LinearGradient(colors: [accent, accent.opacity(0.75)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 34, height: 34)
                    .overlay {
                        Image(systemName: "sparkles")
                            .zoomSystemFont(size: 15, weight: .bold)
                            .foregroundStyle(.white)
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Step \(index + 1) of \(HousekeeperTourStep.all.count)")
                        .zoomSystemFont(size: 11, weight: .bold, design: .rounded).monospacedDigit()
                        .foregroundStyle(accent)
                    Text(step.title)
                        .zoomSystemFont(size: 14, weight: .bold, design: .rounded)
                        .foregroundStyle(.primary)
                }
                Spacer(minLength: 0)
            }

            Text(step.body)
                .zoomSystemFont(size: 12.5)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(2)

            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(0..<HousekeeperTourStep.all.count, id: \.self) { i in
                        Capsule()
                            .fill(i == index ? accent : Color.primary.opacity(0.18))
                            .frame(width: i == index ? 16 : 6, height: 6)
                    }
                }
                Spacer(minLength: 4)
                Button("Skip") {
                    stepIndex = nil
                    onFinish()
                }
                .buttonStyle(.plain)
                .zoomSystemFont(size: 11.5, weight: .medium)
                .foregroundStyle(.secondary)

                if index > 0 {
                    Button("Back") {
                        withAnimation(.easeOut(duration: 0.18)) { stepIndex = index - 1 }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Button(index == HousekeeperTourStep.all.count - 1 ? "Got it!" : "Next") {
                    advance(from: index)
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                .controlSize(.small)
            }
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(colorScheme == .dark
                      ? Color(red: 0.15, green: 0.06, blue: 0.08).opacity(0.96)
                      : Color.white.opacity(0.97))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(accent.opacity(0.65), lineWidth: 1.4)
        )
        .shadow(color: Color.black.opacity(0.40), radius: 26, y: 10)
    }

    private func advance(from idx: Int) {
        if idx + 1 >= HousekeeperTourStep.all.count {
            withAnimation(.easeOut(duration: 0.18)) { stepIndex = nil }
            onFinish()
        } else {
            withAnimation(.easeOut(duration: 0.18)) { stepIndex = idx + 1 }
        }
    }

    private struct Placement {
        let origin: CGPoint
        let size: CGSize
        let arrowStart: CGPoint
        let arrowControl: CGPoint
        let arrowEnd: CGPoint
    }

    private func place(spot: CGRect, in size: CGSize) -> Placement {
        let bw: CGFloat = 340
        let bh: CGFloat = 190
        let gap: CGFloat = 42

        if spot.maxY + gap + bh < size.height - 16 {
            let bx = max(18, min(size.width - bw - 18, spot.midX - bw / 2))
            let by = spot.maxY + gap
            let s = CGPoint(x: bx + bw * 0.5, y: by - 4)
            let e = CGPoint(x: spot.midX, y: spot.maxY + 6)
            return Placement(origin: CGPoint(x: bx, y: by), size: CGSize(width: bw, height: bh),
                             arrowStart: s, arrowControl: CGPoint(x: s.x + 22, y: (s.y + e.y) / 2), arrowEnd: e)
        } else {
            let bx = max(18, min(size.width - bw - 18, spot.midX - bw / 2))
            let by = max(18, spot.minY - bh - gap)
            let s = CGPoint(x: bx + bw * 0.5, y: by + bh + 4)
            let e = CGPoint(x: spot.midX, y: spot.minY - 6)
            return Placement(origin: CGPoint(x: bx, y: by), size: CGSize(width: bw, height: bh),
                             arrowStart: s, arrowControl: CGPoint(x: s.x - 22, y: (s.y + e.y) / 2), arrowEnd: e)
        }
    }
}

private struct HousekeeperSpotlightMask: Shape {
    let cutout: CGRect
    let radius: CGFloat
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.addRect(rect)
        p.addRoundedRect(in: cutout, cornerSize: CGSize(width: radius, height: radius))
        return p
    }
}

private struct HousekeeperCurvedArrow: View {
    let start: CGPoint
    let control: CGPoint
    let end: CGPoint
    let color: Color

    var body: some View {
        Canvas { ctx, _ in
            var line = Path()
            line.move(to: start)
            line.addQuadCurve(to: end, control: control)
            ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2.8, lineCap: .round, dash: [7, 5]))

            let angle = atan2(end.y - control.y, end.x - control.x)
            let len: CGFloat = 11
            let spread: CGFloat = 0.48
            var head = Path()
            head.move(to: end)
            head.addLine(to: CGPoint(x: end.x - len * cos(angle - spread), y: end.y - len * sin(angle - spread)))
            head.addLine(to: CGPoint(x: end.x - len * cos(angle + spread), y: end.y - len * sin(angle + spread)))
            head.closeSubpath()
            ctx.fill(head, with: .color(color))
        }
    }
}

// MARK: - Simple Homepage: Most-Used Apps (Local-Only, Zero Polling)

struct MostUsedAppEntry: Identifiable, Codable, Equatable {
    let bundleID: String
    let name: String
    let path: String
    let useCount: Int
    let lastUsed: Date?
    let fromLocalRecord: Bool

    var id: String { bundleID }
}

private struct StoredAppUseRecord: Codable, Equatable {
    let bundleID: String
    var name: String
    var path: String
    var localLaunches: Int
    var lastLaunched: Date
}

@MainActor
final class MostUsedAppsStore: ObservableObject {
    static let recordsKey = "housekeeper.simple.mostUsedApps.records.v1"
    static let useSpotlightKey = "housekeeper.simple.mostUsedApps.useMacHistory.v1"

    /// Optional overrides used strictly by isolated acceptance runs so live user defaults are untouched.
    static var activeDefaultsOverride: UserDefaults? = nil
    static var activeSearchRootsOverride: [URL]? = nil

    @Published private(set) var apps: [MostUsedAppEntry] = []
    @Published private(set) var usesMacHistory: Bool
    @Published var statusNote: String? = nil

    let defaults: UserDefaults
    let searchRoots: [URL]
    let maxDisplayCount: Int
    private var historyEpoch = UUID()
    private var lastBackgroundRefreshAt = Date.distantPast
    private var isBackgroundRefreshInFlight = false
    private var backgroundRefreshTask: Task<Void, Never>?

    init(
        defaults: UserDefaults? = nil,
        searchRoots: [URL]? = nil,
        maxDisplayCount: Int = 6
    ) {
        let resolvedDefaults = defaults ?? Self.activeDefaultsOverride ?? .standard
        self.defaults = resolvedDefaults
        if let roots = searchRoots ?? Self.activeSearchRootsOverride {
            self.searchRoots = roots
        } else {
            let homeApps = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
            self.searchRoots = [
                URL(fileURLWithPath: "/Applications", isDirectory: true),
                homeApps,
                URL(fileURLWithPath: "/System/Applications", isDirectory: true)
            ]
        }
        self.maxDisplayCount = maxDisplayCount
        if resolvedDefaults.object(forKey: Self.useSpotlightKey) == nil {
            self.usesMacHistory = true
        } else {
            self.usesMacHistory = resolvedDefaults.bool(forKey: Self.useSpotlightKey)
        }
    }

    func cancelBackgroundRefresh() {
        backgroundRefreshTask?.cancel()
        backgroundRefreshTask = nil
        isBackgroundRefreshInFlight = false
    }

    /// Non-blocking refresh for Dashboard `.onAppear` so Spotlight + `/Applications`
    /// bundle enumeration never hitches the main UI thread on launch or tab switch.
    func refreshInBackgroundIfNeeded(minInterval: TimeInterval = 60) {
        let now = Date()
        guard !isBackgroundRefreshInFlight else { return }
        if !apps.isEmpty && now.timeIntervalSince(lastBackgroundRefreshAt) < minInterval {
            return
        }
        isBackgroundRefreshInFlight = true
        let epoch = historyEpoch
        let stored = loadStoredRecords()
        let includeMacHistory = usesMacHistory
        let roots = searchRoots
        let maxCount = maxDisplayCount
        let ownBundleID = Bundle.main.bundleIdentifier?.lowercased()

        backgroundRefreshTask?.cancel()
        backgroundRefreshTask = Task.detached(priority: .utility) {
            guard !Task.isCancelled else { return }
            var pruned = false
            let validStored = stored.filter { rec in
                let ok = Self.matchesBundleStatic(rec.bundleID, at: rec.path)
                if !ok { pruned = true }
                return ok
            }
            guard !Task.isCancelled else { return }
            let spotlightEntries = includeMacHistory
                ? Self.scanInstalledAppsStatic(searchRoots: roots, ownBundleID: ownBundleID)
                : []
            guard !Task.isCancelled else { return }
            let sorted = Self.mergeAndSort(spotlight: spotlightEntries, stored: validStored, maxDisplayCount: maxCount)
            let didPrune = pruned
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isBackgroundRefreshInFlight = false
                self.backgroundRefreshTask = nil
                guard !Task.isCancelled, epoch == self.historyEpoch else { return }
                if didPrune {
                    self.saveStoredRecords(validStored)
                }
                self.lastBackgroundRefreshAt = Date()
                if self.apps != sorted {
                    self.apps = sorted
                }
            }
        }
    }

    func refresh() {
        var stored = loadStoredRecords()
        var prunedAny = false
        stored = stored.filter { rec in
            let exists = Self.matchesBundleStatic(rec.bundleID, at: rec.path)
            if !exists { prunedAny = true }
            return exists
        }
        if prunedAny {
            saveStoredRecords(stored)
        }
        let spotlightEntries = usesMacHistory
            ? Self.scanInstalledAppsStatic(searchRoots: searchRoots, ownBundleID: Bundle.main.bundleIdentifier?.lowercased())
            : []
        lastBackgroundRefreshAt = Date()
        apps = Self.mergeAndSort(spotlight: spotlightEntries, stored: stored, maxDisplayCount: maxDisplayCount)
    }

    nonisolated private static func mergeAndSort(
        spotlight: [MostUsedAppEntry],
        stored: [StoredAppUseRecord],
        maxDisplayCount: Int
    ) -> [MostUsedAppEntry] {
        var mergedByBundleID: [String: MostUsedAppEntry] = [:]

        // 1. Existing local macOS Spotlight metadata (only if user hasn't cleared/paused Mac history)
        for candidate in spotlight {
            let key = candidate.bundleID.lowercased()
            if let existing = mergedByBundleID[key] {
                let betterPath = prefersPathStatic(candidate.path, over: existing.path)
                let chosenPath = betterPath ? candidate.path : existing.path
                let chosenName = betterPath ? candidate.name : existing.name
                let mergedCount = max(existing.useCount, candidate.useCount)
                let mergedDate = latestDateStatic(existing.lastUsed, candidate.lastUsed)
                mergedByBundleID[key] = MostUsedAppEntry(
                    bundleID: existing.bundleID,
                    name: chosenName,
                    path: chosenPath,
                    useCount: mergedCount,
                    lastUsed: mergedDate,
                    fromLocalRecord: existing.fromLocalRecord
                )
            } else {
                mergedByBundleID[key] = candidate
            }
        }

        // 2. Local opt-in records (launches recorded by Housekeeper)
        for rec in stored {
            let key = rec.bundleID.lowercased()
            if let existing = mergedByBundleID[key] {
                mergedByBundleID[key] = MostUsedAppEntry(
                    bundleID: existing.bundleID,
                    name: existing.name,
                    path: existing.path,
                    useCount: existing.useCount + rec.localLaunches,
                    lastUsed: latestDateStatic(existing.lastUsed, rec.lastLaunched),
                    fromLocalRecord: true
                )
            } else {
                mergedByBundleID[key] = MostUsedAppEntry(
                    bundleID: rec.bundleID,
                    name: rec.name,
                    path: rec.path,
                    useCount: rec.localLaunches,
                    lastUsed: rec.lastLaunched,
                    fromLocalRecord: true
                )
            }
        }

        let sorted = mergedByBundleID.values
            .filter { $0.useCount > 0 || $0.fromLocalRecord }
            .sorted { a, b in
                if a.useCount != b.useCount { return a.useCount > b.useCount }
                let da = a.lastUsed ?? .distantPast
                let db = b.lastUsed ?? .distantPast
                if da != db { return da > db }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }

        return Array(sorted.prefix(maxDisplayCount))
    }

    func recordUse(bundleID: String, name: String, path: String, now: Date = Date()) {
        guard matchesBundle(bundleID, at: path) else { return }
        var stored = loadStoredRecords()
        let key = bundleID.lowercased()
        if let idx = stored.firstIndex(where: { $0.bundleID.lowercased() == key }) {
            stored[idx].name = name
            stored[idx].path = path
            stored[idx].localLaunches += 1
            stored[idx].lastLaunched = now
        } else {
            stored.append(StoredAppUseRecord(
                bundleID: bundleID,
                name: name,
                path: path,
                localLaunches: 1,
                lastLaunched: now
            ))
        }
        saveStoredRecords(stored)
        statusNote = nil
        refresh()
    }

    /// Re-read the on-disk identity: Bundle(url:) can cache a previous installation.
    private func matchesBundle(_ identifier: String, at path: String) -> Bool {
        Self.matchesBundleStatic(identifier, at: path)
    }

    nonisolated private static func matchesBundleStatic(_ identifier: String, at path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        guard !identifier.isEmpty, url.pathExtension.lowercased() == "app",
              let data = try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let actual = plist["CFBundleIdentifier"] as? String else { return false }
        return actual.caseInsensitiveCompare(identifier) == .orderedSame
    }

    func openApp(_ entry: MostUsedAppEntry) {
        openApp(entry) { url in
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    @discardableResult
    func openApp(_ entry: MostUsedAppEntry, using launch: @escaping @MainActor (URL) async throws -> Void) -> Task<Void, Never>? {
        guard matchesBundle(entry.bundleID, at: entry.path) else {
            statusNote = "\(entry.name) moved or was replaced. The list has been refreshed."
            refresh()
            return nil
        }
        let epoch = historyEpoch
        return Task { @MainActor in
            do {
                try await launch(URL(fileURLWithPath: entry.path))
                guard epoch == historyEpoch else { return }
                recordUse(bundleID: entry.bundleID, name: entry.name, path: entry.path)
            } catch {
                guard epoch == historyEpoch else { return }
                statusNote = "Couldn’t open \(entry.name): \(error.localizedDescription)"
            }
        }
    }

    func clearHistory() {
        historyEpoch = UUID()
        defaults.removeObject(forKey: Self.recordsKey)
        usesMacHistory = false
        defaults.set(false, forKey: Self.useSpotlightKey)
        apps = []
        statusNote = "Most-used app history cleared."
    }

    func restoreMacHistory() {
        usesMacHistory = true
        defaults.set(true, forKey: Self.useSpotlightKey)
        statusNote = nil
        refresh()
    }

    private func loadStoredRecords() -> [StoredAppUseRecord] {
        guard let data = defaults.data(forKey: Self.recordsKey),
              let decoded = try? JSONDecoder().decode([StoredAppUseRecord].self, from: data) else {
            return []
        }
        // Deduplicate stored records defensively by normalized bundle ID.
        var byKey: [String: StoredAppUseRecord] = [:]
        for item in decoded {
            let key = item.bundleID.lowercased()
            if var prev = byKey[key] {
                prev.localLaunches += item.localLaunches
                if item.lastLaunched > prev.lastLaunched { prev.lastLaunched = item.lastLaunched }
                byKey[key] = prev
            } else {
                byKey[key] = item
            }
        }
        return Array(byKey.values)
    }

    private func saveStoredRecords(_ records: [StoredAppUseRecord]) {
        if let data = try? JSONEncoder().encode(records) {
            defaults.set(data, forKey: Self.recordsKey)
        }
    }

    nonisolated private static func scanInstalledAppsStatic(searchRoots: [URL], ownBundleID: String?) -> [MostUsedAppEntry] {
        let fm = FileManager.default
        var found: [MostUsedAppEntry] = []

        for root in searchRoots {
            guard let children = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for url in children where url.pathExtension.lowercased() == "app" {
                guard let bundle = Bundle(url: url),
                      let bundleID = bundle.bundleIdentifier,
                      !bundleID.isEmpty else { continue }
                if let ownBundleID, bundleID.lowercased() == ownBundleID { continue }

                let displayName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                    ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                    ?? url.deletingPathExtension().lastPathComponent

                let meta = spotlightMetadataStatic(for: url)
                guard meta.useCount > 0 else { continue }
                found.append(MostUsedAppEntry(
                    bundleID: bundleID,
                    name: displayName,
                    path: url.path,
                    useCount: meta.useCount,
                    lastUsed: meta.lastUsed,
                    fromLocalRecord: false
                ))
            }
        }
        return found
    }

    nonisolated private static func spotlightMetadataStatic(for url: URL) -> (useCount: Int, lastUsed: Date?) {
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) else {
            return (0, nil)
        }
        let countNum = MDItemCopyAttribute(item, "kMDItemUseCount" as CFString) as? NSNumber
        let lastDate = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
        return (countNum?.intValue ?? 0, lastDate)
    }

    nonisolated private static func prefersPathStatic(_ a: String, over b: String) -> Bool {
        if a.hasPrefix("/Applications/") && !b.hasPrefix("/Applications/") { return true }
        return false
    }

    nonisolated private static func latestDateStatic(_ a: Date?, _ b: Date?) -> Date? {
        switch (a, b) {
        case let (d1?, d2?): return max(d1, d2)
        case let (d1?, nil): return d1
        case let (nil, d2?): return d2
        case (nil, nil): return nil
        }
    }
}

private struct OverviewMostUsedAppsSection: View {
    @ObservedObject var store: MostUsedAppsStore
    @Environment(\.uiStyle) private var style

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label("Most-Used Apps", systemImage: "app.badge.checkmark")
                    .zoomCustomFont("Avenir Next", size: 15, weight: .semibold)
                    .foregroundStyle(.primary)
                Text("Local Mac history only")
                    .zoomSystemFont(size: 11)
                    .foregroundStyle(style.secondaryText)
                Spacer()
                if !store.apps.isEmpty {
                    Button("Clear") {
                        HousekeepingFeedback.press()
                        store.clearHistory()
                    }
                    .buttonStyle(.plain)
                    .zoomSystemFont(size: 11.5, weight: .medium)
                    .foregroundStyle(style.secondaryText)
                    .accessibilityLabel("Clear most-used apps list")
                    .accessibilityHint("Clears local app usage records and hides Mac app history.")
                }
            }

            if let note = store.statusNote {
                Text(note)
                    .zoomSystemFont(size: 11.5)
                    .foregroundStyle(style.secondaryText)
            }

            if store.apps.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "app.dashed")
                        .zoomSystemFont(size: 18)
                        .foregroundStyle(style.secondaryText)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.usesMacHistory ? "No app usage recorded yet" : "Most-used app history is cleared")
                            .zoomSystemFont(size: 13, weight: .semibold)
                        Text(store.usesMacHistory
                             ? "Apps you open on this Mac will appear here automatically. Nothing leaves your Mac."
                             : "You can turn local Mac app history back on anytime, or keep this section empty.")
                            .zoomSystemFont(size: 12)
                            .foregroundStyle(style.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    if !store.usesMacHistory {
                        Button("Turn Back On") {
                            HousekeepingFeedback.press()
                            store.restoreMacHistory()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .housekeepingCard(cornerRadius: 16)
            } else {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 10),
                        GridItem(.flexible(), spacing: 10),
                        GridItem(.flexible(), spacing: 10)
                    ],
                    spacing: 10
                ) {
                    ForEach(store.apps) { app in
                        OverviewMostUsedAppTile(app: app) {
                            HousekeepingFeedback.press()
                            store.openApp(app)
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Most-Used Apps")
    }
}

private struct OverviewMostUsedAppTile: View {
    let app: MostUsedAppEntry
    let action: () -> Void

    @Environment(\.uiStyle) private var style
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(app.name)
                        .zoomSystemFont(size: 12.5, weight: .semibold)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(app.useCount == 1 ? "Opened 1 time" : "Opened \(app.useCount) times")
                        .zoomSystemFont(size: 10.5)
                        .foregroundStyle(style.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .housekeepingCard(cornerRadius: 14)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(hovering ? style.accent.opacity(0.45) : Color.clear, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("Open \(app.name)")
        .accessibilityHint("Opened \(app.useCount) times on this Mac.")
    }
}
