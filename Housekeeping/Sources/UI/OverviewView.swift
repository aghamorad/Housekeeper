import SwiftUI
import AppKit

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
    @AppStorage("housekeeper.showAllToolsOnDeck") private var showAllToolsOnDeck = false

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
                            .font(.custom("Avenir Next", size: 28).weight(.semibold))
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
        VStack(alignment: .leading, spacing: 6) {
            Text("What would you like to do?")
                .font(.custom("Avenir Next", size: 23).weight(.semibold))
                .padding(.bottom, 10)
            taskRow("Check my Mac", "Review storage, permissions and startup apps. Nothing changes.", "bubble.left.and.bubble.right") {
                appState.requestedMacCheck = true
                appState.showHousekeeper = true
            }
            taskRow("Check SSD & Drive Health", "See SSD wear, temperature, unsafe shutdowns, and USB stability.", "externaldrive.badge.checkmark") {
                appState.showDriveHealth = true
            }
            taskRow("Free up space", "See what takes up space and review files before cleanup.", "internaldrive") { appState.showClean = true }
            taskRow("Update my apps", "See which apps and Homebrew packages have newer versions.", "arrow.down.circle") { appState.showUpdateList = true }
            taskRow("Check Terminal and Homebrew", "Find broken links or commands that open the wrong copy.", "terminal") { appState.showSetupCheck = true }
            if appState.scanResults != nil {
                taskRow("Return to scan results", "Continue reviewing the last scan.", "list.bullet.rectangle") {
                    appState.showOverview = false
                    appState.flowStep = .review
                }
            }
            Text("Choose Full for all tools, search and the walkthrough.")
                .font(.custom("Avenir Next", size: 15))
                .foregroundStyle(.secondary)
                .padding(.top, 16)
        }.frame(maxWidth: 740)
    }

    private func taskRow(_ name: String, _ detail: String, _ icon: String, action: @escaping () -> Void) -> some View {
        OverviewSimpleTaskRow(name: name, detail: detail, icon: icon, action: action)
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
                    .font(.system(size: 12.5))
                    .foregroundStyle(style.text)
                Spacer()
                Button {
                    backgroundMergeMessage = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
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
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .font(.system(size: 13))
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
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(style.accent)
                        Text("All Utilities (\(toolCount))")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(style.text)
                        Spacer()
                        Text(showAllToolsOnDeck ? "Hide" : "Show All")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Image(systemName: showAllToolsOnDeck ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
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
                    let cur = UserDefaults.standard.integer(forKey: "housekeeping.textZoomStep")
                    UserDefaults.standard.set(min(4, cur + 1), forKey: "housekeeping.textZoomStep")
                }
                Button("Make Text Smaller (⌘-)") {
                    let cur = UserDefaults.standard.integer(forKey: "housekeeping.textZoomStep")
                    UserDefaults.standard.set(max(-2, cur - 1), forKey: "housekeeping.textZoomStep")
                }
                Button("Reset Text Size") {
                    UserDefaults.standard.set(0, forKey: "housekeeping.textZoomStep")
                }
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.65), value: mascotHovered)
            .help("Click or right-click the Housekeeper to talk, scan, or zoom text.")
            .housekeeperTourTarget(.mascot)

            VStack(alignment: .leading, spacing: 3) {
                Text("Housekeeper")
                    .font(style.isRetro ? style.titleFont : .custom("Avenir Next", size: 28).weight(.semibold))
                Text("Reads storage, vitals, and network health. Moves nothing until you approve.")
                    .font(style.bodyFont)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 16)

            Button {
                filterText = ""
                withAnimation(.easeOut(duration: 0.18)) {
                    tourStep = 0
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "safari")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("Guide")
                        .font(.system(size: 11.5, weight: .semibold))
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
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Text("·")
                    .foregroundStyle(.tertiary)
                Text(HardwareProfile.kind)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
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
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(style.caution)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Two Housekeeper background items detected")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Update the helper plist once so macOS Login Items & Extensions groups everything under a single Housekeeper entry.")
                        .font(.system(size: 12))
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
                        .font(.system(size: 11.5))
                        .foregroundStyle(style.caution)
                    Text(err)
                        .font(.system(size: 11.5))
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
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("Filter tools… (VPN, DNS, fans, YouTube, audiobook, trash)", text: $filterText)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
            if !filterText.isEmpty {
                Button {
                    HousekeepingFeedback.press()
                    withAnimation(HousekeepingMotion.hover) { filterText = "" }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            } else {
                Text("⌘/")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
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
                .font(.system(size: 13, weight: .semibold))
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
                .font(.system(size: 16))
                .foregroundStyle(style.negative)
            VStack(alignment: .leading, spacing: 2) {
                Text("Runaway Task: \(process.name)")
                    .font(.system(size: 13, weight: .semibold))
                Text("Using \(Int(process.cpu * 100))% CPU continuously.")
                    .font(.system(size: 12))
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
                .font(.system(size: 16))
                .foregroundStyle(style.caution)
            VStack(alignment: .leading, spacing: 2) {
                Text("Mac Sleep Prevented")
                    .font(.system(size: 13, weight: .semibold))
                Text("'\(process.name)' is currently preventing automatic sleep.")
                    .font(.system(size: 12))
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
    let action: () -> Void

    @Environment(\.uiStyle) private var style
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 18) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(style.accent.opacity(hovering ? 0.24 : 0.13))
                    Image(systemName: icon)
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(style.accent)
                        .scaleEffect(hovering && !reduceMotion ? 1.08 : 1.0)
                }
                .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 4) {
                    Text(name)
                        .font(.custom("Avenir Next", size: 18).weight(.semibold))
                    Text(detail)
                        .font(.custom("Avenir Next", size: 14.5))
                        .foregroundStyle(style.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(hovering ? style.accent : style.secondaryText.opacity(0.6))
                    .offset(x: hovering && !reduceMotion ? 4 : 0)
            }
            .foregroundStyle(style.text)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(hovering ? style.accent.opacity(0.08) : Color.primary.opacity(0.025))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(hovering ? style.accent.opacity(0.28) : style.border.opacity(0.55), lineWidth: 0.85)
            }
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(HousekeepingPressableStyle(pressedScale: 0.985, haptic: true))
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : HousekeepingMotion.hover, value: hovering)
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
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(style.accent)
                        .scaleEffect(hovering && !reduceMotion ? 1.12 : 1.0)
                }
                .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.custom("Avenir Next", size: 14.5).weight(.semibold))
                        .foregroundStyle(style.text)
                    Text(subtitle)
                        .font(.custom("Avenir Next", size: 11.5))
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
                        .font(.system(size: 14, weight: hovering ? .semibold : .medium))
                        .foregroundStyle(style.accent)
                        .scaleEffect(hovering && !reduceMotion ? 1.08 : 1.0)
                }
                .frame(width: 32, height: 32)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(style.text)
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5, weight: .semibold))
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
        var used: Int64 { max(0, total - available) }
        var fraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(reading?.name ?? "Mac Storage")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    if let reading {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(reading.available.humanReadable)
                                .font(.system(size: 28, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                            Text("available of \(reading.total.humanReadable)")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    } else {
                        Text("Reading storage…")
                            .font(.system(size: 20, weight: .semibold))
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
                        Text("\(reading.used.humanReadable) used")
                        Spacer()
                        Text("\(Int((reading.fraction * 100).rounded()))% full")
                    } else {
                        Text("Scanning reads your files without moving anything.")
                    }
                }
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
        }
        .padding(20)
        .housekeepingCard(cornerRadius: 22, prominent: true)
        .task {
            let result = await Task.detached(priority: .utility) {
                let home = FileManager.default.homeDirectoryForCurrentUser
                guard let values = try? home.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeNameKey]),
                      let total = values.volumeTotalCapacity, let available = values.volumeAvailableCapacity else { return nil as VolumeReading? }
                return VolumeReading(name: values.volumeName ?? "Mac Storage", total: Int64(total), available: Int64(available))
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
                            .font(.system(size: 13, weight: .semibold))
                        Text(model.phase == .scanning ? model.progressLine : "\(model.candidates.count) items · \(model.cleanerTotal.sizeDescription)\(model.wasStopped ? " · Partial scan" : "")")
                            .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 11)).foregroundStyle(.secondary)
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
                    .font(.system(size: 14, weight: selected ? .semibold : .medium))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(selected ? style.accent : (hovering ? style.text : .secondary))
                    .scaleEffect(hovering && !selected && !reduceMotion ? 1.07 : 1.0)
                    .frame(width: 18, height: 18, alignment: .center)
                Text(title)
                    .font(.custom("Avenir Next", size: guided ? 15 : 13.5).weight(selected ? .semibold : .medium))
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
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Step \(index + 1) of \(HousekeeperTourStep.all.count)")
                        .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(accent)
                    Text(step.title)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                }
                Spacer(minLength: 0)
            }

            Text(step.body)
                .font(.system(size: 12.5))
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
                .font(.system(size: 11.5, weight: .medium))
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
