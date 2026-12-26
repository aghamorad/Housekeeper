// Housekeeping — Testing routes
//
// The one screen here that changes the machine while it is open. A VPN client
// holds one tunnel at a time, so a route can only be tried alone: connect,
// measure, disconnect, next. That is why the connection drops and comes back
// for the length of a run, and why the screen says so before the reader presses
// the button rather than after.
//
// It is built once and shows two interfaces. Simple picks the settings and
// explains the result; Advanced exposes every control. Both drive the same
// engine through `RoutesModel`, so there is one behaviour with two ways in.

import SwiftUI

struct RoutesView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.uiStyle) private var style
    @ObservedObject var model: RoutesModel

    @State private var mcpAddress = ""
    @State private var mcpNotice: String?
    @State private var checkingMCP = false
    @State private var sort: ResultSort = .best
    @State private var selectedResultID: String?
    @State private var advancedTab: AdvancedTab = .locations
    @State private var expandedCountries: Set<String> = []
    @State private var showSelectedOnly = false
    @State private var simpleCountryFilter = ""
    @State private var showAllSimpleCountries = false
    @State private var showPlainGuide = false
    /// Narrow windows show the settings and the results one at a time, so a
    /// 940pt window never crushes the server list to zero height or clips the
    /// results column.
    @State private var compactPane: RoutePane = .setup

    private var consentAlertPresented: Binding<Bool> {
        Binding(
            get: { model.pendingConsentAction != nil },
            set: { if !$0 { model.pendingConsentAction = nil } }
        )
    }

    var body: some View {
        GeometryReader { proxy in
            let isCompact = proxy.size.width < 860
            let toolbarCompact = proxy.size.width < 1140
            VStack(spacing: 0) {
                header(isCompact: isCompact, toolbarCompact: toolbarCompact)
                Divider()

                if let banner = model.banner {
                    bannerBar(banner, tint: style.accent)
                    Divider()
                }
                if let error = model.engine.errorMessage {
                    bannerBar(error, tint: style.negative)
                    Divider()
                }
                if let cleanup = model.engine.cleanupMessage {
                    cleanupBar(cleanup)
                    Divider()
                }

                if isCompact {
                    compactPaneBar
                    Divider()
                    if compactPane == .setup {
                        settingsColumn(compact: true)
                    } else {
                        resultsColumn
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    Divider()
                    stickyRunBar(compact: true)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                } else {
                    HStack(spacing: 0) {
                        VStack(spacing: 0) {
                            settingsColumn(compact: false)
                            Divider()
                            stickyRunBar(compact: false)
                                .padding(14)
                        }
                            .frame(width: min(420, max(350, proxy.size.width * 0.40)))
                        Divider()
                        resultsColumn
                            .frame(maxWidth: .infinity)
                    }
                }

                Divider()
                footer
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(style.isRetro ? style.windowBackground : Color.clear)
        .preferredColorScheme(style.isRetro ? .light : nil)
        // A run that is allowed to disappear closes nothing: the engine finishes
        // in the background and leaves the VPN disconnected, so nothing is left
        // hanging. What would be lost is the result — and the ability to stop it —
        // on the one screen where a keypress away from the window is easy to make
        // by accident. Escape closes the sheet once the run is over.
        .interactiveDismissDisabled(model.engine.isRunning || model.engine.isStopping)
        .alert(
            model.activeVPNDisplayName != nil
                ? "Live tunnel sweep will switch your active VPN"
                : "Allow live tunnel switching?",
            isPresented: consentAlertPresented
        ) {
            Button("Cancel", role: .cancel) {
                model.pendingConsentAction = nil
            }
            if model.providerKind != .surfshark {
                Button("Use Surfshark Direct Check") {
                    let wasLazy = model.pendingConsentAction == .lazySweep
                    model.pendingConsentAction = nil
                    model.providerKind = .surfshark
                    Task {
                        await model.refreshAll()
                        if wasLazy {
                            model.startLazySweep()
                        }
                    }
                }
            }
            Button(model.pendingConsentAction == .lazySweep ? "Allow Live Tunnel Lazy 10m" : "Allow Live Tunnel Sweep", role: .destructive) {
                model.confirmPendingConsent()
            }
        } message: {
            let count = model.targets.count
            let activePrefix = model.activeVPNDisplayName.map {
                "\($0) is connected right now and will be disconnected while testing. "
            } ?? ""
            Text("\(activePrefix)\(model.providerKind.displayName) tests \(count) live tunnel \(count == 1 ? "route" : "routes") by connecting and disconnecting one server at a time. Surfshark Direct Check checks servers without touching your VPN.")
        }
        .onChange(of: model.uiMode) { _ in expandSelectedCountries() }
        .onChange(of: model.granularity) { _ in expandSelectedCountries() }
        .onChange(of: model.engine.isRunning) { running in
            if running { compactPane = .results }
        }
        .task { await model.loadIfNeeded() }
    }

    // MARK: - Narrow-window pane switch

    private var compactPaneBar: some View {
        HStack(spacing: 10) {
            Picker("", selection: $compactPane) {
                ForEach(RoutePane.allCases) { pane in
                    Text(pane.title).tag(pane)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 280)
            .accessibilityLabel("Route Sweep panel")

            Spacer(minLength: 6)

            if model.engine.isRunning { runningChip }

            if compactPane == .setup, !model.engine.results.isEmpty {
                Text("\(model.engine.testedCount) tested")
                    .font(style.smallFont)
                    .foregroundColor(style.secondaryText)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    /// Opens the countries that hold the current picks so a user who just
    /// switched to datacenter view sees the machines they are choosing.
    private func expandSelectedCountries() {
        guard model.uiMode == .advanced else { return }
        let selected = model.rows.filter { model.selectedKeys.contains($0.id) }.map(\.country)
        guard !selected.isEmpty else { return }
        expandedCountries.formUnion(selected)
    }

    // MARK: - Cleanup banner

    /// "The test finished" is not the same claim as "your internet is back".
    /// When a tunnel had to be forced down, this is the only place that says so
    /// and the only button that can put the Mac back on a plain connection.
    private func cleanupBar(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(style.negative)
            Text(message)
                .font(style.smallFont)
                .foregroundColor(style.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("Fix My Internet Now") {
                Task {
                    _ = await VPNTunnelEngine.shared.forceRestoreInternet()
                    model.engine.clearCleanupMessage()
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            Button {
                model.engine.clearCleanupMessage()
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(style.negative.opacity(0.08))
    }

    // MARK: - Header

    private func header(isCompact: Bool, toolbarCompact: Bool) -> some View {
        VStack(alignment: .leading, spacing: isCompact ? 10 : 0) {
            if isCompact {
                // Housekeeper's own top bar already says "Route Sweep"; in a
                // narrow window keep the live VPN status and controls, and
                // give the reclaimed height to the location list.
                statusRow
                toolbar(compact: true)
            } else {
                HStack(alignment: .center, spacing: 12) {
                    titleBlock
                    Spacer(minLength: 8)
                    toolbar(compact: toolbarCompact)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Route Sweep")
                .font(style.titleFont)
                .foregroundColor(style.text)
                .lineLimit(1)
            statusRow
        }
        .frame(minWidth: 200, alignment: .leading)
    }

    private var statusRow: some View {
        let isSafeDirect = !model.providerManagesSystemTunnel
        let liveSummary: String = {
            switch model.status.cliState {
            case .untrustedPathRejected:
                return "CLI blocked · reinstall official app"
            case .incompatible:
                return "CLI incompatible · press Refresh or update"
            case .stale:
                return "CLI moved or missing · reopen app"
            case .missing:
                return model.status.installed ? "CLI missing · open app or update" : "not installed"
            case .verified, .recoveredAfterMove:
                if model.status.tunnel == .connected {
                    return "tunnel up\(model.status.publicIP.map { " · exit \($0)" } ?? "")"
                }
                return model.status.loggedIn ? "live tunnel ready · asks before switching" : model.status.detail
            }
        }()
        return HStack(spacing: 6) {
            Circle()
                .fill(isSafeDirect ? style.positive : (model.status.tunnel == .connected ? style.positive : (model.status.cliState == .untrustedPathRejected || model.status.cliState == .incompatible ? style.caution : style.secondaryText.opacity(0.5))))
                .frame(width: 7, height: 7)
            Text("\(model.providerKind.displayName) · " + (isSafeDirect
                 ? "direct endpoint check · VPN stays on"
                 : liveSummary))
                .font(style.smallFont)
                .foregroundColor(style.secondaryText)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    /// The header toolbar. In narrower windows secondary actions collapse to
    /// icon-only capsules with tooltips and accessibility labels so button
    /// titles never wrap into vertical letter stacks.
    private func toolbar(compact: Bool) -> some View {
        let busy = model.engine.isRunning || model.engine.isStopping
        return HStack(spacing: 7) {
            if busy { runningChip }

            Button {
                model.requestStartLazySweep()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "wand.and.stars")
                        .zoomSystemFont(size: 11, weight: .semibold)
                    Text(compact ? "10m" : "Lazy 10m")
                        .zoomSystemFont(size: 11, weight: .semibold)
                        .lineLimit(1)
                }
                .foregroundColor(style.caution)
                .padding(.horizontal, compact ? 8 : 10)
                .frame(minHeight: 28)
                .background(Capsule().fill(style.caution.opacity(0.15)))
                .overlay(Capsule().strokeBorder(style.caution.opacity(0.42), lineWidth: 0.7))
            }
            .buttonStyle(.plain)
            .fixedSize()
            .disabled(busy || !model.status.isDrivable || model.locations.isEmpty)
            .opacity((busy || !model.status.isDrivable || model.locations.isEmpty) ? 0.45 : 1.0)
            .help("10-Minute Lazy Mode: automatically picks smart routes worldwide (excluding Israel) and finishes within 10 minutes.")
            .accessibilityLabel("Start 10-minute Lazy Mode sweep")

            Picker("", selection: $model.uiMode) {
                ForEach(UIMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: compact ? 148 : 168)
            .disabled(busy)
            .accessibilityLabel("Sweep mode")
            .help("Simple picks the settings and explains the result. Advanced exposes every control.")

            ThemeButton(
                title: "Refresh",
                systemImage: "arrow.clockwise",
                isEnabled: !busy && !model.isRefreshing,
                help: "Re-read the client's status and server list.",
                iconOnly: compact
            ) {
                Task { await model.refreshAll() }
            }
            .fixedSize()

            ThemeButton(
                title: "Update List",
                systemImage: "arrow.triangle.2.circlepath",
                isEnabled: !busy && !model.isRefreshing,
                help: "Fetch or reload the server list from the client.",
                iconOnly: compact
            ) {
                model.refreshLocations()
            }
            .fixedSize()

            ThemeButton(
                title: "Clear",
                systemImage: "trash",
                isEnabled: model.engine.accounting.scheduled > 0 && !busy,
                help: "Throw the measured results away. They can be taken again at any time.",
                iconOnly: compact
            ) {
                model.engine.clearResults()
                selectedResultID = nil
            }
            .fixedSize()

            if !model.engine.results.isEmpty {
                Menu {
                    Button {
                        let text = RouteExporter.generateMarkdown(results: model.engine.results, provider: model.providerKind, baseline: model.engine.baseline)
                        RouteExporter.saveFile(content: text, defaultName: "RouteSweep_\(model.providerKind.displayName.lowercased())_\(RouteExporter.dateStamp()).md", extensionType: "md")
                    } label: {
                        Label("Save as Markdown (.md)", systemImage: "doc.text")
                    }

                    Button {
                        let text = RouteExporter.generateCSV(results: model.engine.results, provider: model.providerKind)
                        RouteExporter.saveFile(content: text, defaultName: "RouteSweep_\(model.providerKind.displayName.lowercased())_\(RouteExporter.dateStamp()).csv", extensionType: "csv")
                    } label: {
                        Label("Save as CSV (.csv)", systemImage: "tablecells")
                    }

                    Button {
                        let text = RouteExporter.generateText(results: model.engine.results, provider: model.providerKind)
                        RouteExporter.saveFile(content: text, defaultName: "RouteSweep_\(model.providerKind.displayName.lowercased())_\(RouteExporter.dateStamp()).txt", extensionType: "txt")
                    } label: {
                        Label("Save as Text (.txt)", systemImage: "doc.plaintext")
                    }

                    Divider()

                    Button {
                        let text = RouteExporter.generateMarkdown(results: model.engine.results, provider: model.providerKind, baseline: model.engine.baseline)
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                    } label: {
                        Label("Copy Markdown to Clipboard", systemImage: "doc.on.doc")
                    }

                    Button {
                        let text = RouteExporter.generateText(results: model.engine.results, provider: model.providerKind)
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                    } label: {
                        Label("Copy Text to Clipboard", systemImage: "doc.on.clipboard")
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "square.and.arrow.down")
                        if !compact { Text("Save As…") }
                    }
                    .zoomSystemFont(size: 11, weight: .semibold)
                    .padding(.horizontal, compact ? 10 : 9)
                    .padding(.vertical, 4)
                    .frame(minHeight: compact ? 30 : 26)
                    .background(style.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                    .foregroundStyle(style.accent)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Save checked routes to Markdown, CSV, or Text file, or copy to clipboard.")
                .accessibilityLabel("Save results as a file")
            }
        }
    }

    private var runningChip: some View {
        let tint = model.engine.isStopping ? style.caution : style.accent
        return HStack(spacing: 5) {
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.55)
                .frame(width: 11, height: 11)
            Text(model.engine.isStopping
                 ? "Stopping…"
                 : "\(model.engine.completedCount)/\(model.engine.totalCount)")
                .font(style.smallFont)
                .foregroundColor(tint)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(tint.opacity(0.14)))
        .overlay(Capsule().strokeBorder(tint.opacity(0.30), lineWidth: 0.5))
        .fixedSize()
    }

    private func bannerBar(_ text: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .zoomSystemFont(size: 11)
                .foregroundColor(tint)
            Text(text)
                .font(style.smallFont)
                .foregroundColor(style.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button {
                model.banner = nil
                model.engine.errorMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .zoomSystemFont(size: 9, weight: .semibold)
                    .foregroundColor(style.secondaryText)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.10))
    }

    // MARK: - The settings column

    private func settingsColumn(compact: Bool) -> some View {
        VStack(spacing: 0) {
            if model.uiMode == .simple {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        simpleSettings
                        if model.providerKind == .expressvpn { expressMCPSettings }
                        routePlainGuideCard
                    }
                    .padding(compact ? 12 : 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                advancedSettings(compact: compact)
            }
        }
    }

    private var routePlainGuideCard: some View {
        DisclosureGroup(isExpanded: $showPlainGuide) {
            VStack(alignment: .leading, spacing: 8) {
                if model.providerKind == .surfshark {
                    Text("Direct reachability check: Surfshark's Mac app does not provide a CLI switcher, so Housekeeper checks DNS, TCP port 443/1443 handshake, and ping directly (~2 seconds per server). This checks endpoint reachability only — it does not run a VPN protocol handshake or load web pages through a tunnel.")
                        .zoomSystemFont(size: 12)
                        .foregroundStyle(style.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Your active VPN stays connected: direct checks never disconnect or alter your current tunnel and stop immediately.")
                        .zoomSystemFont(size: 12)
                        .foregroundStyle(style.positive)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("How to use: Pick a depth and countries, press Find Best Direct Route, then connect to the fastest green city inside the Surfshark app to verify full tunnel traffic.")
                        .zoomSystemFont(size: 12)
                        .foregroundStyle(style.text)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("What Route Sweep does: it connects to each selected VPN server and protocol (WireGuard, OpenVPN, etc.) one by one and checks whether real internet traffic actually gets through.")
                        .zoomSystemFont(size: 12)
                        .foregroundStyle(style.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("What is going to happen: your internet will disconnect and reconnect several times while it runs. That is normal. When it finishes — or if you press Stop — Housekeeper closes the test tunnel cleanly so you are never stuck offline.")
                        .zoomSystemFont(size: 12)
                        .foregroundStyle(style.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("How to start: 1) Make sure Windscribe or ExpressVPN is signed in. 2) Pick Super Quick or Quick and 2–3 countries. 3) Press Start, then connect to the fastest green route in your VPN app.")
                        .zoomSystemFont(size: 12)
                        .foregroundStyle(style.text)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 8) {
                    ThemeButton(title: "Try Free Cloudflare Clean VPN") {
                        HousekeepingFeedback.press()
                        appState.showCloudflareVPN = true
                    }
                    Spacer()
                }
                .padding(.top, 2)
            }
            .padding(.top, 6)
        } label: {
            Label("How Route Sweep Works (Plain Guide)", systemImage: "questionmark.circle.fill")
                .zoomSystemFont(size: 12.5, weight: .semibold)
                .foregroundStyle(style.accent)
        }
        .padding(14)
        .housekeepingCard(cornerRadius: 18)
    }

    private var expressMCPSettings: some View {
        GroupBox("ExpressVPN connection") {
            VStack(alignment: .leading, spacing: 10) {
                Text(ExpressVPNMCPSettings.endpoint() == nil ? "Using ExpressVPN’s CLI" : "Using ExpressVPN’s local MCP")
                    .zoomSystemFont(size: 15, weight: .semibold)
                Text("Copy the MCP address from ExpressVPN’s Add-ons or Settings, then paste it here. It is saved privately in macOS Keychain.")
                    .zoomSystemFont(size: 14).foregroundStyle(.secondary)
                SecureField("Local MCP address", text: $mcpAddress)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Button("Paste") { mcpAddress = NSPasteboard.general.string(forType: .string) ?? "" }
                    Button("Save") {
                        do {
                            try ExpressVPNMCPSettings.save(mcpAddress)
                            mcpAddress = ""
                            mcpNotice = "Saved. RouteSweep will use MCP."
                            Task { await model.refreshAll() }
                        } catch { mcpNotice = error.localizedDescription }
                    }.disabled(mcpAddress.isEmpty)
                }.buttonStyle(.bordered).controlSize(.large)
                HStack {
                    Button(checkingMCP ? "Checking…" : "Check connection") {
                        guard let url = ExpressVPNMCPSettings.endpoint() else { mcpNotice = "Save the address first."; return }
                        checkingMCP = true
                        Task {
                            do {
                                let reply = try await ExpressVPNMCP(endpoint: url).call("expressvpn_ping")
                                mcpNotice = reply.lowercased().contains("pong") ? "Connected. Your VPN was left as it was." : "ExpressVPN answered, but did not confirm readiness."
                            } catch { mcpNotice = error.localizedDescription }
                            checkingMCP = false
                        }
                    }.disabled(checkingMCP)
                    Button("Use CLI") {
                        do {
                            try ExpressVPNMCPSettings.clear()
                            mcpNotice = "Using the ExpressVPN CLI."
                            Task { await model.refreshAll() }
                        } catch { mcpNotice = error.localizedDescription }
                    }
                }.buttonStyle(.bordered).controlSize(.large)
                if let mcpNotice { Text(mcpNotice).zoomSystemFont(size: 14).textSelection(.enabled) }
                Text("Checking only reads readiness. Starting a route test will switch VPN connections, as explained before each run.")
                    .zoomSystemFont(size: 13).foregroundStyle(.secondary)
            }.padding(6)
        }.disabled(model.engine.isRunning || checkingMCP)
    }

    // MARK: Simple settings

    @ViewBuilder
    private var simpleSettings: some View {
        simpleClientSection
        simpleStepOne
        simpleStepTwo
    }

    private var simpleClientSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                StepBadge(number: 1, title: "Which VPN client?")
                Spacer()
                if model.detectedClientsCount > 0 {
                    Text("\(model.detectedClientsCount) detected")
                        .font(style.smallFont)
                        .foregroundColor(style.positive)
                }
            }
            detectedClientGrid
            activeVPNSafetyNote
        }
    }

    private var detectedClientGrid: some View {
        HStack(spacing: 3) {
            ForEach(ProviderKind.allCases) { kind in
                let st = model.providerStatuses[kind]
                let isSelected = model.providerKind == kind
                let isSafeDirect = kind == .surfshark
                let modeColor: Color = isSafeDirect ? style.positive : style.caution
                let dotColor: Color = {
                    guard let st else { return style.secondaryText.opacity(0.4) }
                    if !st.installed { return style.secondaryText.opacity(0.35) }
                    return modeColor
                }()

                Button {
                    guard !model.engine.isRunning else { return }
                    model.providerKind = kind
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(dotColor)
                            .frame(width: 6, height: 6)
                        Text(kind.displayName)
                            .zoomSystemFont(size: 11.5, weight: isSelected ? .semibold : .medium)
                            .foregroundColor(isSelected ? style.text : style.secondaryText)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isSelected ? style.rowSelection : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.engine.isRunning)
                .help(st?.detail ?? kind.displayName)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(style.groupingBackground.opacity(0.75))
        )
    }

    @ViewBuilder
    private var activeVPNSafetyNote: some View {
        if let activeName = model.activeVPNDisplayName {
            if !model.providerManagesSystemTunnel {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.shield.fill")
                        .zoomSystemFont(size: 11)
                        .foregroundColor(style.positive)
                    Text("\(activeName) is connected — Surfshark direct check leaves it untouched.")
                        .zoomSystemFont(size: 10.5)
                        .foregroundColor(style.positive)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .zoomSystemFont(size: 11)
                        .foregroundColor(style.caution)
                    Text("\(activeName) is connected. Live tunnel sweeps on \(model.providerKind.displayName) ask before switching your VPN.")
                        .zoomSystemFont(size: 10.5)
                        .foregroundColor(style.caution)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else if let advisory = model.status.advisory {
            Text(advisory)
                .zoomSystemFont(size: 10.5)
                .foregroundColor(style.caution)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var simpleStepOne: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                StepBadge(number: 2, title: "Where should your traffic come out?")
                Spacer()
                Text(model.simpleCountries.isEmpty ? "none picked" : "\(model.simpleCountries.count) picked")
                    .font(style.smallFont)
                    .foregroundColor(model.simpleCountries.isEmpty ? style.caution : style.accent)
            }

            HStack(spacing: 6) {
                routePresetChip("Nearby", icon: "location.fill", tint: style.positive, help: "Fast starting set: Turkey, UAE, Germany, Armenia, Georgia.") {
                    pick(simpleNearby)
                }
                routePresetChip("Europe & US", icon: "globe.europe.africa.fill", tint: routeBlue, help: "Major European and North American hubs.") {
                    pick(simplePopular)
                }
                routePresetChip("Clear", icon: "xmark", tint: style.negative, enabled: !model.simpleCountries.isEmpty, help: "Clear picked countries.") {
                    model.simpleCountries.removeAll()
                }
            }

            if !model.simpleCountries.isEmpty {
                FlowRow(spacing: 5, lineSpacing: 5) {
                    ForEach(model.simpleCountries.sorted(), id: \.self) { name in
                        let flag = countryChipItems.first(where: { $0.name == name })?.flag
                        Button {
                            toggleSimpleCountry(name)
                        } label: {
                            HStack(spacing: 4) {
                                if let flag { Text(flag).zoomSystemFont(size: 11) }
                                Text(name)
                                    .zoomSystemFont(size: 11, weight: .semibold)
                                Image(systemName: "xmark")
                                    .zoomSystemFont(size: 8.5, weight: .bold)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(style.accent.opacity(0.14), in: Capsule())
                            .overlay(Capsule().stroke(style.accent.opacity(0.35), lineWidth: 0.75))
                            .foregroundStyle(style.text)
                        }
                        .buttonStyle(.plain)
                        .help("Remove \(name)")
                    }
                }
            }

            if countryChipItems.isEmpty {
                Text("No server list loaded yet.")
                    .font(style.smallFont)
                    .foregroundColor(style.secondaryText)
            } else {
                simpleCountrySearchField

                if showAllSimpleCountries || !simpleCountryFilter.trimmingCharacters(in: .whitespaces).isEmpty {
                    FlowRow(spacing: 6, lineSpacing: 6) {
                        ForEach(filteredSimpleCountryChips) { item in
                            CountryChip(name: item.name, flag: item.flag, isSelected: model.simpleCountries.contains(item.name)) {
                                toggleSimpleCountry(item.name)
                            }
                        }
                    }
                }

                Button {
                    showAllSimpleCountries.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: showAllSimpleCountries ? "chevron.up" : "chevron.down")
                            .zoomSystemFont(size: 10, weight: .semibold)
                        Text(showAllSimpleCountries ? "Hide full country list" : "Browse all \(countryChipItems.count) countries…")
                            .font(style.smallFont)
                    }
                    .foregroundColor(style.accent)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var simpleStepTwo: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                StepBadge(number: 3, title: "How thorough?")
                Spacer()
                Text(model.simpleDepth.shortHint)
                    .zoomSystemFont(size: 10.5, weight: .medium)
                    .foregroundColor(style.accent)
            }
            FlowRow(spacing: 6, lineSpacing: 6) {
                ForEach(RouteDepth.allCases) { depth in
                    let isSelected = model.simpleDepth == depth
                    Button {
                        model.simpleDepth = depth
                    } label: {
                        Text(depth.title)
                            .zoomSystemFont(size: 11.5, weight: isSelected ? .semibold : .medium)
                            .foregroundColor(isSelected ? .white : style.text)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(
                                Capsule().fill(isSelected ? style.accent : style.groupingBackground.opacity(0.8))
                            )
                            .overlay(
                                Capsule().strokeBorder(isSelected ? style.accent : style.border, lineWidth: isSelected ? 1 : 0.6)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(model.engine.isRunning || model.engine.isStopping)
                    .help(depth.blurb)
                }
            }
            Text(model.simpleDepth.blurb)
                .font(style.smallFont)
                .foregroundColor(style.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                model.uiMode = .advanced
            } label: {
                Text("Want ports, individual servers, or custom timeouts? Switch to Advanced.")
                    .zoomSystemFont(size: 11, weight: .medium)
                    .foregroundColor(style.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .buttonStyle(.plain)
            .disabled(model.engine.isRunning || model.engine.isStopping)
            .accessibilityLabel("Switch to Advanced mode for ports, individual servers, and custom timeouts")
        }
    }

    private func stickyRunBar(compact: Bool) -> some View {
        let runTint: Color = model.providerManagesSystemTunnel ? style.caution : style.positive
        let modeTag = model.providerManagesSystemTunnel ? "Live Tunnel" : "Direct Check"
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(model.uiMode == .simple ? targetCountWording : routeBreakdownWording)
                    .font(style.labelFont)
                    .foregroundColor(style.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(modeTag)
                    .zoomSystemFont(size: 9.5, weight: .semibold)
                    .foregroundColor(runTint)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(runTint.opacity(0.14)))
                    .fixedSize()
                Spacer(minLength: 4)
                if !model.targets.isEmpty {
                    Text(estimate(model.estimatedSeconds))
                        .font(style.smallFont)
                        .foregroundColor(model.estimatedSeconds > 1200 ? style.caution : style.secondaryText)
                        .fixedSize()
                }
            }
            if model.estimatedSeconds > 1200 && !model.targets.isEmpty {
                Text("Long sweep (\(estimate(model.estimatedSeconds))). Switch to Super Quick / Quick or pick fewer locations for faster results.")
                    .zoomSystemFont(size: 11)
                    .foregroundColor(style.caution)
                    .fixedSize(horizontal: false, vertical: true)
            }
            keepLogQuestion(compact: compact)
            if model.engine.isStopping {
                Label("Stopping…", systemImage: "hourglass")
                    .zoomSystemFont(size: 13, weight: .semibold)
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .background(Capsule().fill(style.caution.opacity(0.78)))
                    .accessibilityLabel("Stopping sweep")
            } else if model.engine.isRunning {
                Button {
                    model.stopTest()
                } label: {
                    Label("Stop Sweep", systemImage: "stop.fill")
                        .zoomSystemFont(size: 13, weight: .semibold)
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(Capsule().fill(style.negative))
                }
                .buttonStyle(.plain)
                .help("Stop the test and keep what has been tried so far.")
            } else {
                Button {
                    model.requestStartSweep()
                } label: {
                    Label(
                        model.uiMode == .simple
                            ? (model.providerManagesSystemTunnel ? "Find My Best Route" : "Find Best Direct Route")
                            : (model.providerManagesSystemTunnel ? "Start Live Tunnel Sweep" : "Start Direct Check"),
                        systemImage: model.providerManagesSystemTunnel ? "bolt.fill" : "checkmark.shield.fill"
                    )
                    .zoomSystemFont(size: 13, weight: .semibold)
                    .foregroundColor(canRun ? .white : style.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .background(Capsule().fill(canRun ? runTint : style.groupingBackground))
                    .overlay(Capsule().strokeBorder(canRun ? runTint.opacity(0.8) : style.border, lineWidth: 0.7))
                }
                .buttonStyle(.plain)
                .disabled(!canRun)
                .help(runHelp)
            }
        }
    }

    // Semantic colors & protocol visuals aligned with standalone RouteSweep.
    private var routeTeal: Color { Color(red: 0.12, green: 0.72, blue: 0.64) }
    private var routeBlue: Color { Color(red: 0.24, green: 0.66, blue: 0.94) }
    private var routeViolet: Color { Color(red: 0.56, green: 0.49, blue: 0.98) }
    private var routeOrange: Color { Color(red: 0.95, green: 0.52, blue: 0.20) }

    private func routeProtocolVisual(id: String, title: String) -> (icon: String, tint: Color, shortLabel: String) {
        let key = id.lowercased()
        let lowerTitle = title.lowercased()
        if key == "dausos" || lowerTitle.contains("dausos") {
            return ("sparkles", routeTeal, "Dausos")
        }
        if key.contains("wireguard") || lowerTitle.contains("wireguard") || key.contains("lightway") {
            return ("bolt.fill", routeBlue, lowerTitle.contains("lightway") ? "Lightway" : "WireGuard")
        }
        if key.contains("tcp") || key.contains("stealth") || key.contains("wstunnel") || lowerTitle.contains("tcp") {
            let label = key == "openvpntcp" ? "TCP" : (title.components(separatedBy: " (").first ?? title)
            return ("lock.shield.fill", routeViolet, label)
        }
        if key.contains("udp") || key.contains("ike") || lowerTitle.contains("udp") {
            let label = key == "openvpnudp" ? "UDP" : (title.components(separatedBy: " (").first ?? title)
            return ("wind", routeOrange, label)
        }
        return ("network", routeBlue, title.components(separatedBy: " (").first ?? title)
    }

    private func routeIconBadge(_ systemImage: String, tint: Color, size: CGFloat = 30) -> some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(tint.opacity(0.16))
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .strokeBorder(tint.opacity(0.28), lineWidth: 0.6)
            )
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: systemImage)
                    .zoomSystemFont(size: size * 0.46, weight: .semibold)
                    .foregroundColor(tint)
            )
    }

    private func routePresetChip(
        _ title: String,
        icon: String? = nil,
        tint: Color,
        enabled: Bool = true,
        active: Bool = false,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon {
                    Image(systemName: icon)
                        .zoomSystemFont(size: 10, weight: .semibold)
                }
                Text(title)
                    .zoomSystemFont(size: 11, weight: .semibold)
                    .lineLimit(1)
            }
            .foregroundColor(!enabled ? style.secondaryText.opacity(0.5) : (active ? .white : tint))
            .frame(maxWidth: .infinity, minHeight: 30)
            .background(
                Capsule().fill(
                    active ? tint : tint.opacity(enabled ? 0.12 : 0.05)
                )
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
    }

    private var routeBreakdownWording: String {
        model.routeCountBreakdownText
    }

    // MARK: Advanced settings

    private func advancedSettings(compact: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Picker("", selection: $advancedTab) {
                    ForEach(AdvancedTab.allCases) { tab in
                        Text(tab.title).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                switch advancedTab {
                case .locations:
                    serversSection
                case .protocols:
                    protocolsSection
                case .settings:
                    providerSection
                    if model.providerKind == .expressvpn { expressMCPSettings }
                    optionsSection
                    routePlainGuideCard
                }
            }
            .padding(compact ? 12 : 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var providerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionTitle("Detected VPN Clients")
                Spacer()
                if model.detectedClientsCount > 0 {
                    Text("\(model.detectedClientsCount) installed")
                        .font(style.smallFont)
                        .foregroundColor(style.positive)
                }
            }
            detectedClientGrid
            activeVPNSafetyNote
        }
    }

    private var serversSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !model.protocols.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        Image(systemName: "shield.lefthalf.filled")
                            .zoomSystemFont(size: 10.5, weight: .semibold)
                            .foregroundColor(routeTeal)
                        Text("Protocol")
                            .zoomSystemFont(size: 11, weight: .semibold)
                            .foregroundColor(style.secondaryText)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(model.protocols) { option in
                                let testable = option.availability.isTestable
                                let on = testable && model.selectedProtocols.contains(option.id)
                                let vis = routeProtocolVisual(id: option.id, title: option.title)
                                Button {
                                    guard testable else { return }
                                    toggleProtocol(option.id)
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: testable ? vis.icon : "slash.circle")
                                            .zoomSystemFont(size: 10, weight: .semibold)
                                            .foregroundColor(!testable ? style.secondaryText.opacity(0.78) : (on ? .white : vis.tint))
                                        Text(vis.shortLabel)
                                            .zoomSystemFont(size: 11, weight: on ? .semibold : .medium)
                                            .foregroundColor(!testable ? style.secondaryText.opacity(0.86) : (on ? .white : style.text))
                                    }
                                    .padding(.horizontal, 9)
                                    .frame(height: 27)
                                    .background(Capsule().fill(!testable ? style.groupingBackground : (on ? vis.tint : vis.tint.opacity(0.12))))
                                }
                                .buttonStyle(.plain)
                                .disabled(!testable || model.engine.isRunning)
                                .help("\(option.title) (\(option.availability.badgeLabel)) — \(option.note)")
                            }
                        }
                    }
                }
            }

            if model.catalogMetadata.totalServers > 0 || model.catalogMetadata.state != .loaded {
                Text(model.catalogMetadata.summaryLine)
                    .zoomSystemFont(size: 10.5)
                    .foregroundColor(model.catalogMetadata.state.isFailure ? style.negative : (model.catalogMetadata.state == .loaded ? style.secondaryText : style.caution))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 8) {
                Picker("", selection: $model.granularity) {
                    ForEach(Granularity.allCases) { g in
                        Text(g.title).tag(g)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(model.engine.isRunning)
                .help(model.granularity == .city
                      ? "Shows one server per city. Switch to Every datacenter to pick each machine separately."
                      : "Shows every server separately, so you can pick the machines inside a city.")

                Text(model.granularity == .city
                     ? "One server per city. Tap Every datacenter to choose the individual servers inside a city."
                     : "Every server is listed separately. Open a country and a city, then tick the machines to test.")
                    .font(style.smallFont)
                    .foregroundColor(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                FlowRow(spacing: 5, lineSpacing: 5) {
                    ForEach(VPNRegion.filterTabs) { region in
                        let active = model.selectedRegion == region
                        Button {
                            model.selectedRegion = region
                        } label: {
                            Text(region.rawValue)
                                .zoomSystemFont(size: 11, weight: active ? .semibold : .medium)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(active ? style.accent.opacity(0.16) : style.groupingBackground, in: Capsule())
                                .overlay(Capsule().strokeBorder(active ? style.accent.opacity(0.45) : style.border, lineWidth: 0.5))
                                .foregroundColor(active ? style.accent : style.secondaryText)
                        }
                        .buttonStyle(.plain)
                    }
                }

                searchField

                // Single calm row of color-coded selection pills with icons.
                HStack(spacing: 6) {
                    routePresetChip("All", icon: "checkmark.circle", tint: routeTeal, enabled: !model.rows.isEmpty,
                                    help: "Tick every location currently shown in the list.") {
                        model.selectAllVisible()
                    }
                    routePresetChip("1 / Country", icon: "flag", tint: routeBlue, enabled: !model.rows.isEmpty,
                                    help: "Tick one representative server for each visible country.") {
                        model.selectOnePerVisibleCountry()
                    }
                    routePresetChip("Picked", icon: "line.3.horizontal.decrease.circle", tint: routeViolet,
                                    enabled: !model.selectedKeys.isEmpty || showSelectedOnly,
                                    active: showSelectedOnly,
                                    help: "Show only the locations you have ticked.") {
                        showSelectedOnly.toggle()
                    }
                    routePresetChip("Clear", icon: "xmark", tint: style.negative, enabled: !model.selectedKeys.isEmpty,
                                    help: "Untick every selected location.") {
                        model.clearSelection()
                        showSelectedOnly = false
                    }
                }

                HStack(spacing: 8) {
                    Button(expandedCountries.isEmpty ? "Expand all countries" : "Collapse all countries") {
                        if expandedCountries.isEmpty {
                            expandedCountries = Set(groupedLocationSections.map(\.country))
                        } else {
                            expandedCountries.removeAll()
                        }
                    }
                    .buttonStyle(.plain)
                    .zoomSystemFont(size: 11, weight: .medium)
                    .foregroundColor(style.accent)

                    Spacer()

                    Text(model.selectedKeys.count == 1 ? "1 picked" : "\(model.selectedKeys.count) picked")
                        .zoomSystemFont(size: 11, weight: .medium)
                        .foregroundColor(style.secondaryText)
                }
            }

            // The list is NOT in its own small scroll view any more. It lives
            // inside the settings column's single scroll view so a short
            // window (or enlarged text) can never crush it to zero height.
            LazyVStack(alignment: .leading, spacing: 4) {
                let sections = groupedLocationSections
                if sections.isEmpty {
                    Text(showSelectedOnly ? "No locations selected yet." : "No matching countries or cities.")
                        .font(style.smallFont)
                        .foregroundColor(style.secondaryText)
                        .padding(.vertical, 16)
                        .frame(maxWidth: .infinity, alignment: .center)
                } else {
                    ForEach(sections) { section in
                        countryGroupRow(section)
                    }
                }
            }
            .padding(.top, 2)
        }
    }

    private func countryGroupRow(_ section: CountryLocationGroup) -> some View {
        let selectedInCountry = section.rows.filter { model.selectedKeys.contains($0.id) }.count
        let allSelected = selectedInCountry == section.rows.count && !section.rows.isEmpty
        let isSearching = !model.searchText.trimmingCharacters(in: .whitespaces).isEmpty
        let isExpanded = isSearching || showSelectedOnly || expandedCountries.contains(section.country)

        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Button {
                    toggleCountrySelection(section)
                } label: {
                    Image(systemName: allSelected ? "checkmark.square.fill" : (selectedInCountry > 0 ? "minus.square.fill" : "square"))
                        .zoomSystemFont(size: 13)
                        .foregroundColor(selectedInCountry > 0 ? style.accent : style.secondaryText)
                }
                .buttonStyle(.plain)
                .help(allSelected ? "Deselect all of \(section.country)" : "Select all of \(section.country)")

                Button {
                    if expandedCountries.contains(section.country) {
                        expandedCountries.remove(section.country)
                    } else {
                        expandedCountries.insert(section.country)
                    }
                } label: {
                    HStack(spacing: 6) {
                        if let flag = section.flag {
                            Text(flag).zoomSystemFont(size: 13)
                        }
                        Text(section.country)
                            .font(style.labelFont)
                            .foregroundColor(style.text)
                            .lineLimit(1)
                        Spacer()
                        Text(selectedInCountry > 0 ? "\(selectedInCountry)/\(section.rows.count)" : "\(section.rows.count)")
                            .font(style.smallFont)
                            .foregroundColor(selectedInCountry > 0 ? style.accent : style.secondaryText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill((selectedInCountry > 0 ? style.accent : style.secondaryText).opacity(0.12)))
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .zoomSystemFont(size: 10, weight: .semibold)
                            .foregroundColor(style.secondaryText)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(style.groupingBackground))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(selectedInCountry > 0 ? style.accent.opacity(0.35) : style.border, lineWidth: 0.5))

            if isExpanded {
                if model.granularity == .datacenter {
                    let cityGroups = groupedCities(in: section.rows)
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(cityGroups) { cityGroup in
                            citySubgroupRow(cityGroup)
                        }
                    }
                    .padding(.leading, 16)
                    .padding(.top, 2)
                    .padding(.bottom, 4)
                } else {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(section.rows) { row in
                            LocationRowView(
                                row: row,
                                isSelected: model.selectedKeys.contains(row.id),
                                granularity: model.granularity
                            ) {
                                toggleKey(row.id)
                            }
                        }
                    }
                    .padding(.leading, 18)
                    .padding(.top, 2)
                    .padding(.bottom, 4)
                }
            }
        }
    }

    private func citySubgroupRow(_ cityGroup: CityLocationGroup) -> some View {
        let ids = Set(cityGroup.rows.map(\.id))
        let selectedInCity = ids.intersection(model.selectedKeys).count
        let allSelected = !ids.isEmpty && selectedInCity == ids.count

        return VStack(alignment: .leading, spacing: 1) {
            if cityGroup.rows.count > 1 {
                HStack(spacing: 6) {
                    Button {
                        if allSelected {
                            model.selectedKeys.subtract(ids)
                        } else {
                            model.selectedKeys.formUnion(ids)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: allSelected ? "checkmark.square.fill" : (selectedInCity > 0 ? "minus.square.fill" : "square"))
                                .zoomSystemFont(size: 11.5)
                                .foregroundColor(selectedInCity > 0 ? style.accent : style.secondaryText)
                            Text(cityGroup.city)
                                .zoomSystemFont(size: 11.5, weight: .semibold)
                                .foregroundColor(style.text)
                            Spacer()
                            Text("\(cityGroup.rows.count) datacenters")
                                .zoomSystemFont(size: 10)
                                .foregroundColor(style.secondaryText)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 3)
                .padding(.horizontal, 6)
            }

            VStack(alignment: .leading, spacing: 1) {
                ForEach(cityGroup.rows) { row in
                    LocationRowView(
                        row: row,
                        isSelected: model.selectedKeys.contains(row.id),
                        granularity: model.granularity
                    ) {
                        toggleKey(row.id)
                    }
                }
            }
            .padding(.leading, cityGroup.rows.count > 1 ? 14 : 0)
        }
    }

    private func groupedCities(in rows: [LocationRow]) -> [CityLocationGroup] {
        var byCity: [String: [LocationRow]] = [:]
        for row in rows {
            let cityName = row.representative.city.isEmpty ? row.country : row.representative.city
            byCity[cityName, default: []].append(row)
        }
        return byCity.keys.sorted().map { city in
            CityLocationGroup(city: city, rows: byCity[city] ?? [])
        }
    }

    private var protocolsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Protocols")
            Text("Most clients choose a protocol for you and never say which. These are the ones this client accepts.")
                .font(style.smallFont)
                .foregroundColor(style.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 5) {
                ForEach(model.protocols) { option in
                    ProtocolCard(
                        option: option,
                        isSelected: model.selectedProtocols.contains(option.id)
                    ) {
                        toggleProtocol(option.id)
                    }
                }
            }

            HStack(spacing: 6) {
                ThemeButton(title: "Common Ports", isEnabled: !model.commonPorts.isEmpty, help: "The ports most protocols share.") {
                    model.selectedPorts = Set(model.commonPorts)
                }
                ThemeButton(title: "All Ports", isEnabled: !model.availablePorts.isEmpty) {
                    model.selectedPorts = Set(model.availablePorts)
                }
                ThemeButton(title: "No Ports", isEnabled: !model.selectedPorts.isEmpty) {
                    model.selectedPorts.removeAll()
                }
            }

            if !model.availablePorts.isEmpty {
                Text("Ports")
                    .font(style.labelFont)
                    .foregroundColor(style.text)
                FlowRow(spacing: 6, lineSpacing: 6) {
                    ForEach(model.availablePorts, id: \.self) { port in
                        PortChip(
                            port: port,
                            isSelected: model.selectedPorts.contains(port),
                            isCommon: model.commonPorts.contains(port)
                        ) {
                            togglePort(port)
                        }
                    }
                }
            }
        }
    }

    private var optionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Test Settings")

            checkboxRow(
                isChecked: model.options.runFetchProbe,
                title: "Load a real page after each connect",
                help: "After the tunnel is up, fetch a web page through it. This is what catches a route that connects but carries nothing."
            ) { model.options.runFetchProbe.toggle() }

            checkboxRow(
                isChecked: model.options.randomizeOrder,
                title: "Try the routes in a shuffled order",
                help: "Useful for a second pass, so a client that remembers the last server does not bias the result."
            ) { model.options.randomizeOrder.toggle() }

            stepperRow("Connect timeout", value: $model.options.connectTimeout, range: 10...120, step: 5) {
                "\(Int(model.options.connectTimeout))s"
            }
            stepperRow("Ping attempts", value: pingCountBinding, range: 1...20, step: 1) {
                "\(model.options.pingCount)"
            }
            stepperRow("Settle time", value: $model.options.settleSeconds, range: 0...5, step: 0.5) {
                String(format: "%.1fs", model.options.settleSeconds)
            }
            stepperRow("Cooldown", value: $model.options.cooldownSeconds, range: 0...5, step: 0.25) {
                String(format: "%.2fs", model.options.cooldownSeconds)
            }

            TextField("Ping host", text: $model.probeHost)
                .textFieldStyle(.roundedBorder)
                .font(style.smallFont)
                .disabled(model.engine.isRunning)
                .help("The host each route pings once it is up.")
            TextField("Test page URL", text: $model.probeURL)
                .textFieldStyle(.roundedBorder)
                .font(style.smallFont)
                .disabled(model.engine.isRunning)
                .help("The page fetched through each tunnel when the fetch probe is on.")

            ThemeButton(
                title: "Measure With No Tunnel",
                isEnabled: !model.engine.isRunning,
                help: "Take a reference reading of this connection with the tunnel down, to compare the routes against."
            ) {
                model.measureBaseline()
            }

            if let baseline = model.engine.baseline, let ping = baseline.pingMs {
                Text("This connection, tunnel down: \(Int(ping.rounded())) ms ping.")
                    .font(style.smallFont)
                    .foregroundColor(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - The results column

    @ViewBuilder
    var resultsColumn: some View {
        if model.uiMode == .simple {
            simpleResults
        } else {
            advancedResults
        }
    }

    private var simpleResults: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if model.engine.isRunning {
                    inProgressCard
                } else if hasUntestedRun {
                    untestedRunCard
                } else if model.engine.results.isEmpty {
                    nothingYetCard
                } else if let best = bestResult {
                    winnerCard(best)
                } else {
                    allFailedCard
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var inProgressCard: some View {
        ThemePanel(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text(model.engine.isStopping ? "Stopping…" : (model.engine.totalCount == 0 ? "Measuring this connection" : "\(model.engine.testedCount) of \(model.engine.totalCount) tested"))
                    .font(style.labelFont)
                    .foregroundColor(style.text)
                Text(model.providerManagesSystemTunnel
                     ? "Leave the app open while it switches and tests tunnels."
                     : "Checking endpoints directly. Your active VPN stays connected.")
                    .font(style.smallFont)
                    .foregroundColor(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                ProgressView(value: Double(model.engine.completedCount), total: Double(max(model.engine.totalCount, 1)))
                Text(model.engine.activity)
                    .font(style.smallFont)
                    .foregroundColor(style.secondaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var hasUntestedRun: Bool {
        !model.engine.isRunning && !model.engine.isStopping && model.engine.totalCount > 0 && model.engine.testedCount == 0
    }

    private var untestedRunCard: some View {
        let counts = model.engine.accounting
        return ThemePanel(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Label(model.engine.stopReason?.title ?? "No routes tested", systemImage: "info.circle")
                    .font(style.labelFont)
                Text("No routes were tested.")
                Text("\(counts.scheduled) scheduled · \(counts.skipped) skipped · \(counts.canceled) canceled")
                    .foregroundColor(style.secondaryText)
                if let reason = model.engine.stopReason, reason != .completed {
                    Text(reason.detail).font(style.smallFont)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }

    private var nothingYetCard: some View {
        quickStartStageCard
    }

    private var quickStartStageCard: some View {
        let isSafeDirect = !model.providerManagesSystemTunnel
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                routeIconBadge(
                    isSafeDirect ? "checkmark.shield.fill" : "bolt.horizontal.fill",
                    tint: isSafeDirect ? style.positive : style.caution,
                    size: 36
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ready to find your fastest route")
                        .zoomSystemFont(size: 15, weight: .bold)
                        .foregroundColor(style.text)
                    Text(isSafeDirect
                         ? "Launch a 1-click check below or pick servers on the left — your active VPN stays on."
                         : "Pick a quick preset below or choose servers on the left, then press Start.")
                        .font(style.smallFont)
                        .foregroundColor(style.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(spacing: 8) {
                quickStartRow(
                    title: "Lazy Mode (10 Min Auto)",
                    subtitle: "Worldwide auto-sweep · 10 min · excludes Israel",
                    icon: "wand.and.stars",
                    tint: style.caution,
                    badge: isSafeDirect ? "10m Auto" : "Confirm 10m"
                ) {
                    model.requestStartLazySweep()
                }

                quickStartRow(
                    title: "Sweep Nearby Countries",
                    subtitle: "Turkey, UAE, Armenia, Georgia, Qatar",
                    icon: "location.fill",
                    tint: style.positive,
                    badge: isSafeDirect ? "1-Click" : "Confirm"
                ) {
                    model.applyQuickStart(countries: ["Turkey", "United Arab Emirates", "Armenia", "Georgia", "Qatar"])
                    model.requestStartSweep()
                }

                quickStartRow(
                    title: "Sweep Major Europe Hubs",
                    subtitle: "Germany, Netherlands, France, UK, Sweden",
                    icon: "globe.europe.africa.fill",
                    tint: routeBlue,
                    badge: isSafeDirect ? "1-Click" : "Confirm"
                ) {
                    model.applyQuickStart(countries: ["Germany", "Netherlands", "France", "United Kingdom", "Sweden"])
                    model.requestStartSweep()
                }

                if model.providerKind == .surfshark {
                    quickStartRow(
                        title: "Quick TCP 443 Endpoint Check",
                        subtitle: "TCP 443 handshake + ping · Turkey, Germany, Netherlands",
                        icon: "sparkles",
                        tint: routeTeal,
                        badge: "~6s"
                    ) {
                        model.applyQuickStart(
                            countries: ["Turkey", "Germany", "Netherlands"],
                            preferProtocolIDs: ["dausos"]
                        )
                        model.requestStartSweep()
                    }
                } else {
                    quickStartRow(
                        title: "Quick 3-Country Test",
                        subtitle: "Fast starter check on Turkey, Germany & Netherlands",
                        icon: "bolt.fill",
                        tint: routeViolet,
                        badge: "Confirm"
                    ) {
                        model.applyQuickStart(countries: ["Turkey", "Germany", "Netherlands"])
                        model.requestStartSweep()
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: 540, alignment: .leading)
    }

    private func quickStartRow(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        badge: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                routeIconBadge(icon, tint: tint, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .zoomSystemFont(size: 12.5, weight: .semibold)
                        .foregroundColor(style.text)
                    Text(subtitle)
                        .zoomSystemFont(size: 11)
                        .foregroundColor(style.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(badge)
                    .zoomSystemFont(size: 10.5, weight: .semibold)
                    .foregroundColor(tint)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(tint.opacity(0.14)))
                Image(systemName: "play.fill")
                    .zoomSystemFont(size: 10, weight: .bold)
                    .foregroundColor(tint)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(style.groupingBackground.opacity(0.75))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(tint.opacity(0.24), lineWidth: 0.7)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func winnerCard(_ best: RouteResult) -> some View {
        let isDirect = best.verificationMode == .directReachability
        let acct = model.engine.accounting
        return ThemePanel(padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                if let reason = model.engine.stopReason, reason != .completed {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle.fill")
                            .foregroundColor(style.caution)
                        Text("\(reason.title): \(reason.detail)")
                            .font(style.smallFont)
                            .foregroundColor(style.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                HStack(spacing: 6) {
                    Image(systemName: "star.fill")
                        .foregroundColor(style.positive)
                    Text(isDirect ? "Best reachable endpoint" : "Best verified tunnel route")
                        .font(style.labelFont)
                        .foregroundColor(style.text)
                    Spacer()
                    Text("\(acct.succeeded) of \(acct.processed) \(isDirect ? "reachable" : "worked")")
                        .font(style.smallFont)
                        .foregroundColor(style.secondaryText)
                }

                HStack(spacing: 8) {
                    if let flag = best.target.location.flag {
                        Text(flag).zoomSystemFont(size: 18)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(routeHeadline(best))
                            .font(style.bodyFont)
                            .foregroundColor(style.text)
                        Text("\(plainProtocolName(for: best.target)) · \(best.verificationMode.label)")
                            .font(style.pathFont)
                            .foregroundColor(style.secondaryText)
                    }
                    Spacer()
                    VerdictPill(verdict: best.verdict, colour: verdictColour(best.verdict, style))
                }

                HStack(spacing: 18) {
                    if isDirect {
                        StatTile(label: "Handshake", value: seconds(best.connectSeconds))
                        StatTile(label: "Ping", value: milliseconds(best.pingMs), caption: baselineCaption)
                        StatTile(label: "Loss", value: percent(best.packetLoss))
                    } else {
                        StatTile(label: "Connect", value: seconds(best.connectSeconds))
                        StatTile(label: "Ping", value: milliseconds(best.pingMs), caption: baselineCaption)
                        StatTile(label: "Page", value: seconds(best.fetchSeconds))
                    }
                }

                Text(useLine(best))
                    .font(style.smallFont)
                    .foregroundColor(style.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var allFailedCard: some View {
        let isDirect = model.engine.results.allSatisfy { $0.verificationMode == .directReachability }
        return ThemePanel(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                if let reason = model.engine.stopReason, reason != .completed {
                    Text("\(reason.title): \(reason.detail)")
                        .font(style.smallFont)
                        .foregroundColor(style.caution)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(isDirect ? "No endpoints responded directly" : "Not one route carried traffic")
                    .font(style.labelFont)
                    .foregroundColor(style.text)
                Text(isDirect
                     ? "None of the \(model.engine.results.count) checked endpoints answered direct TCP/TLS probes from this network."
                     : "All \(model.engine.results.count) routes were tried and none carried traffic. Try another depth, protocol, or country.")
                    .font(style.smallFont)
                    .foregroundColor(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var advancedResults: some View {
        if hasUntestedRun {
            untestedRunCard
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if model.engine.results.isEmpty && !model.engine.isRunning {
            VStack {
                Spacer()
                quickStartStageCard
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                summaryStrip
                if model.engine.isRunning {
                    Divider()
                    runningBar
                }
                Divider()
                sortBar
                Divider()
                resultsTable
                if let selected = selectedResult {
                    Divider()
                    detailBar(selected)
                }
            }
        }
    }

    private var summaryStrip: some View {
        let headline = bestResult.map(routeHeadline) ?? "—"
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 14) {
                StatTile(label: "Tested", value: "\(model.engine.testedCount)/\(model.engine.totalCount)")
                StatTile(label: "Reachable", value: "\(model.reachableCount)", caption: model.engine.testedCount > 0
                    ? "\(Int((reachableFraction * 100).rounded()))% of tested" : nil)
                StatTile(label: "Best ping", value: fastestPing.map { "\(Int($0.rounded())) ms" } ?? "—", caption: baselineCaption)
            }
            // A datacenter name or hostname needs more than one fourth of a narrow pane.
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Best route").font(style.smallFont).foregroundColor(style.secondaryText)
                Text(headline).font(style.bodyFont).foregroundColor(style.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if model.engine.accounting.canceled + model.engine.accounting.skipped > 0 {
                Text("\(model.engine.accounting.skipped) skipped · \(model.engine.accounting.canceled) canceled")
                    .font(style.smallFont).foregroundColor(style.secondaryText)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var runningBar: some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.6)
                .frame(width: 12, height: 12)
            Text(model.engine.phase.title)
                .font(style.smallFont)
                .foregroundColor(style.text)
            if let target = model.engine.currentTarget {
                Text(target.displayLabel)
                    .font(style.smallFont)
                    .foregroundColor(style.secondaryText)
                    .lineLimit(1)
            }
            Spacer()
            Text(model.engine.activity)
                .font(style.smallFont)
                .foregroundColor(style.secondaryText)
            ProgressView(value: Double(model.engine.completedCount), total: Double(max(model.engine.totalCount, 1)))
                .frame(width: 140)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(style.accent.opacity(0.08))
    }

    private var sortBar: some View {
        HStack(spacing: 8) {
            Text(model.engine.results.count == 1 ? "1 route" : "\(model.engine.results.count) routes")
                .font(style.smallFont)
                .foregroundColor(style.secondaryText)
            Spacer()
            Image(systemName: "arrow.left.and.right")
                .foregroundColor(style.secondaryText)
                .help("Scroll sideways in the table for more columns.")
                .accessibilityLabel("Scroll sideways for more columns")
            Text("Order")
                .font(style.smallFont)
                .foregroundColor(style.secondaryText)
            Picker("", selection: $sort) {
                ForEach(ResultSort.allCases) { s in
                    Text(s.title).tag(s)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .accessibilityLabel("Result order")
            .frame(width: 150)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var resultsTable: some View {
        Table(sortedResults, selection: $selectedResultID) {
            TableColumn("Location") { (r: RouteResult) in
                HStack(spacing: 6) {
                    if let flag = r.target.location.flag { Text(flag) }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(r.target.location.city.isEmpty ? r.target.location.country : r.target.location.city)
                            .font(style.smallFont)
                            .foregroundColor(style.text)
                            .lineLimit(1)
                        Text(r.target.location.country)
                            .font(style.smallFont)
                            .foregroundColor(style.secondaryText)
                            .lineLimit(1)
                    }
                }
            }
            .width(min: 150, ideal: 190)

            TableColumn("Route") { (r: RouteResult) in
                Text(r.target.routeLabel.lowercased())
                    .font(style.pathFont)
                    .foregroundColor(style.secondaryText)
            }
            .width(min: 64, ideal: 84)

            TableColumn("Connect") { (r: RouteResult) in metric(seconds(r.connectSeconds)) }
                .width(min: 60, ideal: 74)
            TableColumn("Ping") { (r: RouteResult) in metric(milliseconds(r.pingMs)) }
                .width(min: 52, ideal: 64)
            TableColumn("Loss") { (r: RouteResult) in metric(percent(r.packetLoss)) }
                .width(min: 46, ideal: 58)
            TableColumn("Page") { (r: RouteResult) in
                if r.verificationMode == .directReachability {
                    Text("Direct")
                        .font(style.smallFont)
                        .foregroundColor(style.secondaryText)
                } else {
                    metric(seconds(r.fetchSeconds))
                }
            }
            .width(min: 50, ideal: 64)

            TableColumn("Verdict") { (r: RouteResult) in
                if r.outcome == .skipped || r.outcome == .canceled {
                    Text(r.outcome == .canceled ? "Canceled" : "Skipped")
                        .zoomSystemFont(size: 10, weight: .semibold)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(style.groupingBackground))
                        .foregroundColor(style.secondaryText)
                } else {
                    VerdictPill(verdict: r.verdict, colour: verdictColour(r.verdict, style))
                }
            }
            .width(min: 72, ideal: 86)

            TableColumn("Note") { (r: RouteResult) in
                Text(r.failureReason ?? "")
                    .font(style.smallFont)
                    .foregroundColor(style.secondaryText)
                    .lineLimit(1)
            }
        }
    }

    private func metric(_ value: String) -> some View {
        Text(value.isEmpty ? "—" : value)
            .font(style.smallFont)
            .foregroundColor(style.text)
    }

    private func detailBar(_ r: RouteResult) -> some View {
        let isDirect = r.verificationMode == .directReachability
        return HStack(alignment: .top, spacing: 18) {
            detail(isDirect ? "Handshake" : "Connect", seconds(r.connectSeconds))
            detail("Ping", milliseconds(r.pingMs))
            detail("Jitter", milliseconds(r.jitterMs))
            detail("Loss", percent(r.packetLoss))
            detail("Page", isDirect ? "N/A (direct)" : seconds(r.fetchSeconds))
            detail(isDirect ? "Resolved IP" : "Exit", exitText(r))
            Spacer()
            if let reason = r.failureReason {
                Text(reason)
                    .font(style.smallFont)
                    .foregroundColor(style.negative)
                    .lineLimit(2)
                    .frame(maxWidth: 240, alignment: .trailing)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(style.groupingBackground)
    }

    private func detail(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(style.smallFont)
                .foregroundColor(style.secondaryText)
            Text(value.isEmpty ? "—" : value)
                .font(style.smallFont)
                .foregroundColor(style.text)
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(model.status.isDrivable ? style.positive : style.secondaryText.opacity(0.5))
                .frame(width: 7, height: 7)
            Text(footerStatus)
                .font(style.smallFont)
                .foregroundColor(style.secondaryText)
            Spacer()
            if !model.engine.results.isEmpty {
                Menu {
                    Button("Save as Markdown (.md)") {
                        let text = RouteExporter.generateMarkdown(results: model.engine.results, provider: model.providerKind, baseline: model.engine.baseline)
                        RouteExporter.saveFile(content: text, defaultName: "RouteSweep_\(model.providerKind.displayName.lowercased())_\(RouteExporter.dateStamp()).md", extensionType: "md")
                    }
                    Button("Save as CSV (.csv)") {
                        let text = RouteExporter.generateCSV(results: model.engine.results, provider: model.providerKind)
                        RouteExporter.saveFile(content: text, defaultName: "RouteSweep_\(model.providerKind.displayName.lowercased())_\(RouteExporter.dateStamp()).csv", extensionType: "csv")
                    }
                    Button("Save as Text (.txt)") {
                        let text = RouteExporter.generateText(results: model.engine.results, provider: model.providerKind)
                        RouteExporter.saveFile(content: text, defaultName: "RouteSweep_\(model.providerKind.displayName.lowercased())_\(RouteExporter.dateStamp()).txt", extensionType: "txt")
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "square.and.arrow.down")
                        Text("Export Results")
                    }
                    .font(style.smallFont)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(style.rowBackground)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(style.border, lineWidth: 1))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            AskHousekeeperButton(topic: model.housekeeperTopic, closing: { appState.showRoutes = false })
            ThemeButton(title: "Done", isPrimary: true, help: "Close this screen.") {
                appState.showRoutes = false
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - Pieces

    private func keepLogQuestion(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                ThemeCheckbox(isChecked: model.keepLog, help: "Append this run to a markdown file.") {
                    model.keepLog.toggle()
                }
                Text("Keep a written log of this run")
                    .font(style.smallFont)
                    .foregroundColor(style.text)
                Spacer(minLength: 4)
                if model.keepLog && compact {
                    ThemeButton(title: "Log folder", systemImage: "folder",
                                help: "Open Finder at the folder the log lives in.",
                                iconOnly: true) {
                        model.openLogFolder()
                    }
                }
            }
            if model.keepLog && !compact {
                HStack(spacing: 6) {
                    Text(RoutePaths.logDirectoryDisplayPath + "/route-log.md")
                        .font(style.smallFont)
                        .foregroundColor(style.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    ThemeButton(title: "Show Folder", help: "Open Finder at the folder the log lives in.") {
                        model.openLogFolder()
                    }
                }
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .zoomSystemFont(size: 11)
                .foregroundColor(style.secondaryText)
            TextField("Search cities and countries", text: $model.searchText)
                .textFieldStyle(.plain)
                .font(style.smallFont)
            if !model.searchText.isEmpty {
                Button {
                    model.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .zoomSystemFont(size: 11)
                        .foregroundColor(style.secondaryText)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(style.groupingBackground))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(style.border, lineWidth: 0.5))
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(style.labelFont)
            .foregroundColor(style.text)
    }

    private func checkboxRow(isChecked: Bool, title: String, help: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 7) {
            ThemeCheckbox(isChecked: isChecked, help: help) { action() }
            Text(title)
                .font(style.smallFont)
                .foregroundColor(style.text)
            Spacer()
        }
        .help(help)
    }

    private func stepperRow(
        _ label: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        display: @escaping () -> String
    ) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(style.smallFont)
                .foregroundColor(style.secondaryText)
            Spacer()
            Text(display())
                .font(style.smallFont)
                .foregroundColor(style.text)
            Stepper(value: value, in: range, step: step) { EmptyView() }
                .labelsHidden()
                .disabled(model.engine.isRunning)
        }
    }

    // MARK: - Small helpers

    private var pingCountBinding: Binding<Double> {
        Binding(
            get: { Double(model.options.pingCount) },
            set: { model.options.pingCount = Int($0.rounded()) }
        )
    }

    private var simpleCountrySearchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .zoomSystemFont(size: 11)
                .foregroundColor(style.secondaryText)
            TextField("Filter countries…", text: $simpleCountryFilter)
                .textFieldStyle(.plain)
                .font(style.smallFont)
            if !simpleCountryFilter.isEmpty {
                Button {
                    simpleCountryFilter = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .zoomSystemFont(size: 11)
                        .foregroundColor(style.secondaryText)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(style.groupingBackground))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(style.border, lineWidth: 0.5))
    }

    private var filteredSimpleCountryChips: [CountryChoice] {
        let q = simpleCountryFilter.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return countryChipItems }
        return countryChipItems.filter { $0.name.lowercased().contains(q) }
    }

    private var groupedLocationSections: [CountryLocationGroup] {
        let baseRows = showSelectedOnly
            ? model.rows.filter { model.selectedKeys.contains($0.id) }
            : model.rows
        var byCountry: [String: [LocationRow]] = [:]
        for row in baseRows {
            byCountry[row.country, default: []].append(row)
        }
        return byCountry.keys.sorted().map { country in
            let rows = byCountry[country] ?? []
            return CountryLocationGroup(
                country: country,
                flag: rows.first?.representative.flag,
                rows: rows
            )
        }
    }

    private func toggleCountrySelection(_ section: CountryLocationGroup) {
        let ids = Set(section.rows.map(\.id))
        let allSelected = !ids.isEmpty && ids.isSubset(of: model.selectedKeys)
        if allSelected {
            model.selectedKeys.subtract(ids)
        } else {
            model.selectedKeys.formUnion(ids)
        }
    }

    private var countryChipItems: [CountryChoice] {
        model.countryChoices.map { CountryChoice(name: $0.name, flag: $0.flag) }
    }

    private var sortedResults: [RouteResult] { sort.apply(model.engine.results) }

    private var bestResult: RouteResult? {
        model.engine.results.filter { $0.verdict != .failed }.min { $0.score < $1.score }
    }

    private var fastestPing: Double? {
        model.engine.results.compactMap(\.pingMs).min()
    }

    private var reachableFraction: Double {
        guard model.engine.testedCount > 0 else { return 0 }
        return Double(model.reachableCount) / Double(model.engine.testedCount)
    }

    private var baselineCaption: String? {
        guard let ping = model.engine.baseline?.pingMs else { return nil }
        return "no tunnel \(Int(ping.rounded())) ms"
    }

    private var selectedResult: RouteResult? {
        guard let id = selectedResultID else { return nil }
        return model.engine.results.first { $0.id == id }
    }

    private var canRun: Bool { model.status.isDrivable && !model.targets.isEmpty }

    private var runHelp: String {
        if !model.status.isDrivable {
            switch model.status.cliState {
            case .untrustedPathRejected:
                return "\(model.providerKind.displayName) CLI failed trust verification. Reinstall the official app into /Applications."
            case .incompatible:
                return "\(model.providerKind.displayName) CLI returned an incompatible format. Press Refresh or update Housekeeper."
            case .stale:
                return "\(model.providerKind.displayName) moved or was updated. Open it once, then press Refresh."
            case .missing:
                return model.status.installed
                    ? "\(model.providerKind.displayName) CLI is missing. Open the app once or update it."
                    : "Install the \(model.providerKind.displayName) client first."
            case .verified, .recoveredAfterMove:
                return model.status.installed
                    ? "Sign in to \(model.providerKind.displayName) first."
                    : "Install the \(model.providerKind.displayName) client first."
            }
        }
        if model.targets.isEmpty { return "Pick at least one location, protocol and port first." }
        return "Start the test. The connection will drop and come back for each route."
    }

    private var targetCountWording: String {
        model.targets.isEmpty
            ? "Nothing to try yet."
            : "\(model.targets.count) route\(model.targets.count == 1 ? "" : "s") to try"
    }

    private var providerStateTag: String {
        if !model.providerManagesSystemTunnel { return "direct check" }
        switch model.status.cliState {
        case .untrustedPathRejected: return "CLI blocked"
        case .incompatible: return "CLI incompatible"
        case .stale: return "CLI moved/missing"
        case .missing: return model.status.installed ? "CLI missing" : "not installed"
        case .verified, .recoveredAfterMove:
            if !model.status.installed { return "not installed" }
            return model.status.loggedIn ? "ready" : "signed out"
        }
    }

    private var statusWording: String {
        let name = model.providerKind.displayName
        if model.status.cliState == .untrustedPathRejected || model.status.cliState == .incompatible || model.status.cliState == .stale {
            return "\(name) — \(providerStateTag)"
        }
        if !model.status.installed { return "\(name) — not installed" }
        if !model.status.loggedIn { return "\(name) — signed out" }
        return model.status.detail.isEmpty ? "\(name) — ready" : "\(name) — \(model.status.detail)"
    }

    private var footerStatus: String {
        let name = model.providerKind.displayName
        let state = providerStateTag
        if model.engine.results.isEmpty {
            if model.catalogMetadata.totalServers > 0 || model.catalogMetadata.state != .loaded {
                return "\(name): \(state) · \(model.catalogMetadata.summaryLine)"
            }
            return "\(name): \(state)"
        }
        let isDirect = model.engine.results.allSatisfy { $0.verificationMode == .directReachability }
        return "\(name): \(state) · \(model.reachableCount) of \(model.engine.results.count) \(isDirect ? "endpoints reachable" : "routes carried traffic")"
    }

    private func plainProtocolName(for target: RouteTarget) -> String {
        switch target.proto.lowercased() {
        case "dausos": return "TCP 443 endpoint check (Dausos)"
        case "openvpntcp": return "OpenVPN TCP"
        case "openvpnudp": return "OpenVPN UDP"
        case "wireguard": return "WireGuard"
        case "lightwayudp": return "Lightway UDP"
        case "lightwaytcp": return "Lightway TCP"
        default: return target.routeLabel.uppercased()
        }
    }

    private func routeHeadline(_ r: RouteResult) -> String {
        var parts = [r.target.location.city, r.target.location.country].filter { !$0.isEmpty }
        if !r.target.location.node.isEmpty { parts.append(r.target.location.node) }
        return parts.joined(separator: ", ")
    }

    private func useLine(_ r: RouteResult) -> String {
        let proto = plainProtocolName(for: r.target)
        if r.verificationMode == .directReachability {
            return "Direct reachability only: open \(model.providerKind.displayName), connect to \(r.target.location.city) using \(proto), and verify full tunnel traffic."
        }
        return "To use it, open \(model.providerKind.displayName) and connect to \(r.target.identifier) over \(proto)."
    }

    private func exitText(_ r: RouteResult) -> String {
        [r.exitIP, r.exitCountry].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func pick(_ names: [String]) {
        let known = Set(model.countries)
        model.simpleCountries.formUnion(names.filter(known.contains))
    }

    private func toggleSimpleCountry(_ name: String) {
        if model.simpleCountries.contains(name) {
            model.simpleCountries.remove(name)
        } else {
            model.simpleCountries.insert(name)
        }
    }

    private func toggleKey(_ id: String) {
        if model.selectedKeys.contains(id) {
            model.selectedKeys.remove(id)
        } else {
            model.selectedKeys.insert(id)
        }
    }

    private func toggleProtocol(_ id: String) {
        guard let option = model.protocols.first(where: { $0.id == id }),
              option.availability.isTestable else { return }
        if model.selectedProtocols.contains(id) {
            model.selectedProtocols.remove(id)
        } else {
            model.selectedProtocols.insert(id)
            if !option.ports.isEmpty,
               model.selectedPorts.isDisjoint(with: Set(option.ports)) {
                model.selectedPorts.insert(option.ports[0])
            }
        }
    }

    private func togglePort(_ port: Int) {
        if model.selectedPorts.contains(port) {
            model.selectedPorts.remove(port)
        } else {
            model.selectedPorts.insert(port)
        }
    }

    private let simpleNearby = ["Turkey", "United Arab Emirates", "Armenia", "Georgia", "Qatar"]
    private let simplePopular = ["Germany", "Netherlands", "France", "United Kingdom", "United States", "Canada"]
}

// MARK: - Result ordering

private enum ResultSort: String, CaseIterable, Identifiable {
    case best
    case connect
    case ping
    case loss
    case fetch
    case location

    var id: String { rawValue }

    var title: String {
        switch self {
        case .best: return "Best"
        case .connect: return "Connect"
        case .ping: return "Ping"
        case .loss: return "Loss"
        case .fetch: return "Page"
        case .location: return "Location"
        }
    }

    func apply(_ results: [RouteResult]) -> [RouteResult] {
        switch self {
        case .best: return results.sorted { $0.score < $1.score }
        case .connect: return results.sorted { $0.connectSort < $1.connectSort }
        case .ping: return results.sorted { $0.pingSort < $1.pingSort }
        case .loss: return results.sorted { $0.lossSort < $1.lossSort }
        case .fetch: return results.sorted { $0.fetchSort < $1.fetchSort }
        case .location: return results.sorted { $0.locationSort < $1.locationSort }
        }
    }
}

private enum AdvancedTab: String, CaseIterable, Identifiable {
    case locations
    case protocols
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .locations: return "Locations"
        case .protocols: return "Protocols"
        case .settings: return "Client & Options"
        }
    }
}

/// Which pane a narrow Route Sweep window is showing.
private enum RoutePane: String, CaseIterable, Identifiable {
    case setup
    case results

    var id: String { rawValue }

    var title: String {
        switch self {
        case .setup: return "Setup"
        case .results: return "Results"
        }
    }
}

private struct CountryLocationGroup: Identifiable {
    let country: String
    let flag: String?
    let rows: [LocationRow]
    var id: String { country }
}

private struct CityLocationGroup: Identifiable {
    let city: String
    let rows: [LocationRow]
    var id: String { city }
}

/// A country as the simple view offers it — a name and, when the client gives a
/// code, a flag. Identifiable by name so `ForEach` can key on it.
private struct CountryChoice: Identifiable {
    let name: String
    let flag: String?
    var id: String { name }
}

// MARK: - Flow layout

/// Lays subviews out left to right, wrapping to a new line when the next one
/// would not fit. Hand-rolled because the native flow layout arrived after the
/// deployment target this app builds for.
struct FlowRow: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var widest: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            x += size.width + spacing
            widest = max(widest, x - spacing)
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: maxWidth == .infinity ? widest : maxWidth, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

// MARK: - Small components

private struct StepBadge: View {
    @Environment(\.uiStyle) private var style
    let number: Int
    let title: String

    var body: some View {
        HStack(spacing: 7) {
            Text("\(number)")
                .zoomSystemFont(size: 10, weight: .bold)
                .frame(width: 16, height: 16)
                .background(Circle().fill(style.accent.opacity(0.16)))
                .foregroundColor(style.accent)
            Text(title)
                .font(style.labelFont)
                .foregroundColor(style.text)
        }
    }
}

private struct CountryChip: View {
    @Environment(\.uiStyle) private var style
    let name: String
    let flag: String?
    let isSelected: Bool
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 5) {
                if let flag { Text(flag) }
                Text(name)
                    .font(style.smallFont)
                    .foregroundColor(style.text)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? style.rowSelection : style.groupingBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(isSelected ? style.accent : style.border, lineWidth: isSelected ? 1 : 0.5)
            )
        }
        .buttonStyle(.plain)
        .help(isSelected ? "Chosen. Press to remove \(name)." : "Add \(name).")
    }
}

private struct PortChip: View {
    @Environment(\.uiStyle) private var style
    let port: Int
    let isSelected: Bool
    let isCommon: Bool
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 4) {
                Text("\(port)")
                    .font(style.pathFont)
                    .foregroundColor(style.text)
                if isCommon {
                    Circle()
                        .fill(style.accent.opacity(isSelected ? 1 : 0.5))
                        .frame(width: 4, height: 4)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? style.rowSelection : style.groupingBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(isSelected ? style.accent : style.border, lineWidth: isSelected ? 1 : 0.5)
            )
        }
        .buttonStyle(.plain)
        .help(isCommon ? "Port \(port) — shared by most protocols." : "Port \(port).")
    }
}

private struct ProtocolCard: View {
    @Environment(\.uiStyle) private var style
    let option: ProtocolOption
    let isSelected: Bool
    let onToggle: () -> Void

    private var isTestable: Bool { option.availability.isTestable }

    private var badgeColor: Color {
        switch option.availability {
        case .directReachable: return style.positive
        case .liveTunnel: return style.caution
        case .requiresTunnel, .unavailable: return style.secondaryText
        }
    }

    var body: some View {
        Button {
            guard isTestable else { return }
            onToggle()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: !isTestable ? "slash.circle" : (isSelected ? "checkmark.circle.fill" : "circle"))
                        .foregroundColor(!isTestable ? style.secondaryText.opacity(0.78) : (isSelected ? style.accent : style.secondaryText))
                    Text(option.title)
                        .font(style.labelFont)
                        .foregroundColor(isTestable ? style.text : style.secondaryText)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(option.availability.badgeLabel)
                        .zoomSystemFont(size: 9.5, weight: .semibold)
                        .foregroundColor(badgeColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(badgeColor.opacity(0.14)))
                        .fixedSize()
                }
                if !option.note.isEmpty {
                    Text(option.note)
                        .font(style.smallFont)
                        .foregroundColor(style.secondaryText)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isTestable && isSelected ? style.rowSelection : style.groupingBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(isTestable && isSelected ? style.accent : style.border, lineWidth: isTestable && isSelected ? 1 : 0.5)
            )
            .opacity(isTestable ? 1.0 : 0.80)
        }
        .buttonStyle(.plain)
        .disabled(!isTestable)
    }
}

private struct LocationRowView: View {
    @Environment(\.uiStyle) private var style
    let row: LocationRow
    let isSelected: Bool
    let granularity: Granularity
    let onToggle: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 8) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .zoomSystemFont(size: 14, weight: .medium)
                    .foregroundColor(isSelected ? style.accent : style.secondaryText)
                if let flag = row.flag { Text(flag) }
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(row.representative.city.isEmpty ? row.representative.country : row.representative.city)
                            .zoomSystemFont(size: 12.5, weight: isSelected ? .semibold : .regular)
                            .foregroundColor(style.text)
                            .lineLimit(1)
                        if granularity == .datacenter && row.representative.isStatic {
                            Text("Static IP")
                                .zoomSystemFont(size: 9, weight: .semibold)
                                .foregroundColor(style.accent)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(style.accent.opacity(0.14)))
                                .fixedSize()
                        }
                    }
                    Text(subtitle)
                        .font(style.smallFont)
                        .foregroundColor(style.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 8)
            .frame(minHeight: 36)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? style.rowSelection
                          : (hovering ? style.groupingBackground : Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(granularity == .datacenter && !row.representative.node.isEmpty
              ? "\(row.representative.city) — \(row.representative.node)"
              : "\(row.representative.city), \(row.representative.country)")
        .accessibilityLabel(isSelected ? "Selected: \(row.representative.label)" : row.representative.label)
    }

    private var subtitle: String {
        var parts = [row.representative.country]
        if granularity == .city {
            if row.isMultiNode { parts.append("\(row.nodeCount) servers") }
        } else if !row.representative.node.isEmpty {
            parts.append(row.representative.node)
        }
        return parts.joined(separator: " · ")
    }
}

private struct VerdictPill: View {
    let verdict: RouteVerdict
    let colour: Color

    var body: some View {
        Text(verdict.title)
            .zoomSystemFont(size: 10, weight: .semibold)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(colour.opacity(0.16)))
            .overlay(Capsule().strokeBorder(colour.opacity(0.35), lineWidth: 0.5))
            .foregroundColor(colour)
    }
}

private struct StatTile: View {
    @Environment(\.uiStyle) private var style
    let label: String
    let value: String
    var caption: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(style.smallFont)
                .foregroundColor(style.secondaryText)
            Text(value)
                .font(style.bodyFont)
                .foregroundColor(style.text)
                .lineLimit(1)
            if let caption {
                Text(caption)
                    .font(style.smallFont)
                    .foregroundColor(style.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ExplainRow: View {
    @Environment(\.uiStyle) private var style
    let icon: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .zoomSystemFont(size: 12)
                .foregroundColor(style.accent)
                .frame(width: 16)
            Text(text)
                .font(style.smallFont)
                .foregroundColor(style.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Formatting

private func verdictColour(_ verdict: RouteVerdict, _ style: UIStyle) -> Color {
    switch verdict {
    case .excellent, .good: return style.positive
    case .usable: return style.accent
    case .poor: return style.caution
    case .failed: return style.negative
    }
}

private func seconds(_ value: Double?) -> String {
    value.map { String(format: "%.2f s", $0) } ?? ""
}

private func milliseconds(_ value: Double?) -> String {
    value.map { "\(Int($0.rounded())) ms" } ?? ""
}

private func percent(_ value: Double?) -> String {
    value.map { String(format: "%.0f%%", $0 * 100) } ?? ""
}

private func estimate(_ total: Double) -> String {
    if total < 60 { return "≈ \(Int(total.rounded()))s" }
    return "≈ \(Int((total / 60).rounded())) min"
}
