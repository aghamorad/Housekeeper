// Housekeeper — AI Workstation Health View
//
// Calm, plain-English Liquid Glass workspace covering:
//   1. Wiring       — MCP config audit + Preview → Apply fixes (Trash backup + syntax check)
//   2. Services     — Running MCP servers grouped by owning app + stuck LaunchAgents
//   3. Permissions  — macOS 26/27 Accessibility / Screen Recording / Full Disk Access split
//   4. Leftovers    — Orphaned uv archives, old emergency DB backups, stale .bak files
//   5. Health       — Skill symlink parity, local AI endpoints, RAM fit, external-drive links

import SwiftUI
import AppKit

struct AIWorkstationView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case wiring = "Wiring"
        case services = "Services"
        case permissions = "Permissions"
        case leftovers = "Leftovers"
        case health = "Health"

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .wiring: return "cable.connector"
            case .services: return "cpu"
            case .permissions: return "lock.shield"
            case .leftovers: return "trash"
            case .health: return "heart.text.square"
            }
        }
    }

    @Environment(\.uiStyle) private var style
    @EnvironmentObject private var appState: AppState
    @StateObject private var store = AIWorkstationStore.shared
    @State private var activeTab: Tab = .wiring
    @State private var previewProposal: AIWiringFixProposal? = nil
    @State private var confirmHermesRestart = false
    @State private var confirmTrashLeftovers = false

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 20) {
                headerBar
                tabBar

                if let msg = store.statusMessage {
                    feedbackBanner(msg, isError: false)
                }
                if let err = store.lastError {
                    feedbackBanner(err, isError: true)
                }

                if store.isScanning && store.snapshot.scannedConfigCount == 0 {
                    TaskProgressCue(
                        title: "Checking AI Workstation…",
                        detail: "Reading agent MCP configs, background services, permission status, caches, and skill links.",
                        symbol: "cable.connector"
                    )
                } else {
                    switch activeTab {
                    case .wiring: wiringSection
                    case .services: servicesSection
                    case .permissions: permissionsSection
                    case .leftovers: leftoversSection
                    case .health: healthSection
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 960, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .background { HousekeepingBackdrop(style: style) }
        .onAppear { store.refreshIfEmpty() }
        .sheet(item: $previewProposal) { proposal in
            fixPreviewSheet(proposal)
                .environment(\.uiStyle, style)
                .housekeepingSurface(style)
        }
        .alert("Restart Hermes Gateway?", isPresented: $confirmHermesRestart) {
            Button("Restart Now") { store.restartHermesGateway() }
            Button("Cancel", role: .cancel) { confirmHermesRestart = false }
        } message: {
            Text("Hermes currently reports no active agents. Restarting reloads updated config files and clears stale MCP connections.")
        }
        .alert("Move Selected Leftovers to Trash?", isPresented: $confirmTrashLeftovers) {
            Button("Move to Trash", role: .destructive) { store.moveSelectedLeftoversToTrash() }
            Button("Cancel", role: .cancel) { confirmTrashLeftovers = false }
        } message: {
            Text("Selected items are moved to macOS Trash — nothing is permanently deleted, so you can restore anything later.")
        }
    }

    // MARK: - Header & Tabs

    private var headerBar: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Image(systemName: "slider.horizontal.below.square.filled.and.square")
                        .zoomSystemFont(size: 24, weight: .semibold)
                        .foregroundStyle(style.accent)
                    Text("AI Workstation")
                        .font(style.titleFont)
                        .foregroundStyle(style.text)
                }
                Text("Check AI agent wiring, background helpers, macOS permissions, disposable leftovers, and local skill health in one place.")
                    .font(style.bodyFont)
                    .foregroundStyle(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            ThemeButton(
                title: store.isScanning ? "Checking…" : "Refresh",
                systemImage: "arrow.clockwise",
                isEnabled: !store.isScanning,
                help: "Re-scan AI agent configs, running MCP helpers, permissions, leftovers, and endpoints"
            ) {
                store.refresh()
            }
        }
    }

    private var tabBar: some View {
        HStack(spacing: 8) {
            ForEach(Tab.allCases) { tab in
                let isActive = activeTab == tab
                let badge = badgeCount(for: tab)
                Button {
                    activeTab = tab
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab.icon)
                            .zoomSystemFont(size: 12, weight: .semibold)
                        Text(tab.rawValue)
                            .zoomSystemFont(size: 13, weight: isActive ? .semibold : .medium)
                        if badge > 0 {
                            Text("\(badge)")
                                .zoomSystemFont(size: 10, weight: .bold)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(isActive ? style.accent.opacity(0.28) : style.caution.opacity(0.22)))
                                .foregroundStyle(isActive ? style.accent : style.caution)
                        }
                    }
                    .foregroundStyle(isActive ? style.text : style.secondaryText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        Capsule()
                            .fill(isActive ? style.accent.opacity(0.16) : style.groupingBackground)
                    )
                    .overlay(
                        Capsule()
                            .stroke(isActive ? style.accent.opacity(0.5) : style.border, lineWidth: 1)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
    }

    private func badgeCount(for tab: Tab) -> Int {
        switch tab {
        case .wiring: return store.snapshot.wiringFindings.count + store.snapshot.logWarnings.count
        case .services: return store.snapshot.stuckAgents.count
        case .permissions: return store.snapshot.permissions.filter { $0.accessibility == .missing || $0.screenRecording == .missing || $0.fullDiskAccess == .missing }.count
        case .leftovers: return store.snapshot.leftovers.count
        case .health: return store.snapshot.danglingSymlinks.count + store.snapshot.skillStores.filter { !$0.isHealthy }.count
        }
    }

    private func feedbackBanner(_ text: String, isError: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? style.caution : style.positive)
            Text(text)
                .font(style.smallFont)
                .foregroundStyle(style.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button {
                if isError { store.lastError = nil } else { store.statusMessage = nil }
            } label: {
                Image(systemName: "xmark")
                    .zoomSystemFont(size: 10, weight: .semibold)
                    .foregroundStyle(style.secondaryText)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss message")
        }
        .padding(14)
        .housekeepingCard(cornerRadius: 14, highlighted: true)
    }

    // MARK: - Tab 1: Wiring

    private var wiringSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Scanned \(store.snapshot.scannedConfigCount) AI agent configuration file\(store.snapshot.scannedConfigCount == 1 ? "" : "s") across Claude, Codex, GapCode, Gemini, Cursor, Hermes, and DSH.")
                .font(style.smallFont)
                .foregroundStyle(style.secondaryText)

            if !store.snapshot.logWarnings.isEmpty {
                ThemePanel(padding: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Recent Popup / Retry Loops", systemImage: "exclamationmark.bubble.fill")
                            .zoomSystemFont(size: 13, weight: .semibold)
                            .foregroundStyle(style.caution)
                        ForEach(store.snapshot.logWarnings, id: \.self) { warning in
                            Text(warning)
                                .font(style.smallFont)
                                .foregroundStyle(style.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if store.snapshot.wiringFindings.isEmpty && store.snapshot.logWarnings.isEmpty {
                cleanStateCard(
                    title: "All agent wiring looks clean",
                    detail: "No legacy macos-mcp entries, retired open-skydive links, flag mismatches, or Accessibility popup loops were found."
                )
            } else {
                ForEach(store.snapshot.wiringFindings) { finding in
                    ThemePanel(padding: 14) {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: finding.severity == .critical ? "exclamationmark.octagon.fill" : (finding.severity == .warning ? "exclamationmark.triangle.fill" : "info.circle.fill"))
                                .zoomSystemFont(size: 18)
                                .foregroundStyle(finding.severity == .info ? style.accent : style.caution)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(finding.title)
                                    .font(style.labelFont)
                                    .foregroundStyle(style.text)
                                Text(finding.displayPath)
                                    .zoomSystemFont(size: 11, design: .monospaced)
                                    .foregroundStyle(style.secondaryText)
                                    .textSelection(.enabled)
                                Text(finding.detail)
                                    .font(style.smallFont)
                                    .foregroundStyle(style.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 12)
                            if let proposal = finding.fixProposal {
                                ThemeButton(
                                    title: "Preview Fix",
                                    systemImage: "eye",
                                    isPrimary: finding.severity == .critical,
                                    help: "Inspect the exact before/after change before editing (original is backed up to Trash)"
                                ) {
                                    previewProposal = proposal
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func fixPreviewSheet(_ proposal: AIWiringFixProposal) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Preview Safe Fix")
                        .font(style.titleFont)
                        .foregroundStyle(style.text)
                    Text(proposal.displayPath)
                        .zoomSystemFont(size: 12, design: .monospaced)
                        .foregroundStyle(style.secondaryText)
                }
                Spacer()
                ThemeButton(title: "Close", systemImage: "xmark") { previewProposal = nil }
            }

            Text(proposal.summary)
                .font(style.bodyFont)
                .foregroundStyle(style.text)

            VStack(alignment: .leading, spacing: 8) {
                Text("Before")
                    .zoomSystemFont(size: 11, weight: .bold)
                    .foregroundStyle(style.caution)
                Text(proposal.beforeSnippet)
                    .zoomSystemFont(size: 11, design: .monospaced)
                    .foregroundStyle(style.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(style.caution.opacity(0.08)))
                Text("After")
                    .zoomSystemFont(size: 11, weight: .bold)
                    .foregroundStyle(style.positive)
                Text(proposal.afterSnippet)
                    .zoomSystemFont(size: 11, design: .monospaced)
                    .foregroundStyle(style.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(style.positive.opacity(0.08)))
            }

            Text("Housekeeper backs up the original file to Trash before writing, verifies syntax afterward, and restores automatically if anything looks wrong.")
                .font(style.smallFont)
                .foregroundStyle(style.secondaryText)

            HStack {
                Spacer()
                ThemeButton(title: "Cancel") { previewProposal = nil }
                ThemeButton(title: "Apply Fix", systemImage: "checkmark.shield", isPrimary: true) {
                    previewProposal = nil
                    store.applyFix(proposal)
                }
            }
        }
        .padding(24)
        .frame(width: 560)
    }

    // MARK: - Tab 2: Services

    private var servicesSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let gwPID = store.snapshot.hermesGatewayPID {
                ThemePanel(padding: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Hermes Gateway (PID \(gwPID))")
                                .font(style.labelFont)
                                .foregroundStyle(style.text)
                            Text(store.snapshot.hermesActiveAgents == 0
                                 ? "Idle (0 active agents). Safe to restart after config changes."
                                 : "\(store.snapshot.hermesActiveAgents) active agent(s) running. Wait until idle before restarting.")
                                .font(style.smallFont)
                                .foregroundStyle(style.secondaryText)
                        }
                        Spacer()
                        ThemeButton(
                            title: "Restart Hermes",
                            systemImage: "arrow.clockwise",
                            isEnabled: store.snapshot.hermesActiveAgents == 0
                        ) {
                            confirmHermesRestart = true
                        }
                    }
                }
            }

            Text("Running MCP Server Groups")
                .font(style.labelFont)
                .foregroundStyle(style.text)

            if store.snapshot.serviceGroups.isEmpty {
                cleanStateCard(title: "No active MCP helper processes", detail: "Nothing is currently running in the background.")
            } else {
                ForEach(store.snapshot.serviceGroups) { group in
                    ThemePanel(padding: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(group.ownerName) (PID \(group.ownerPID))")
                                    .font(style.labelFont)
                                    .foregroundStyle(style.text)
                                Text(group.serverNames.joined(separator: " · "))
                                    .font(style.smallFont)
                                    .foregroundStyle(style.secondaryText)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(ByteCountFormatter.string(fromByteCount: Int64(group.totalMemoryBytes), countStyle: .memory))
                                    .zoomSystemFont(size: 13, weight: .semibold, design: .rounded)
                                    .foregroundStyle(style.text)
                                Text("\(group.processCount) process\(group.processCount == 1 ? "" : "es")")
                                    .zoomSystemFont(size: 11)
                                    .foregroundStyle(style.secondaryText)
                            }
                        }
                    }
                }
            }

            Text("User LaunchAgents with Errors")
                .font(style.labelFont)
                .foregroundStyle(style.text)
                .padding(.top, 4)

            if store.snapshot.stuckAgents.isEmpty {
                cleanStateCard(title: "No failing user LaunchAgents", detail: "Every non-Apple background agent exited cleanly.")
            } else {
                ForEach(store.snapshot.stuckAgents) { agent in
                    ThemePanel(padding: 12) {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(style.caution)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(agent.label)
                                    .zoomSystemFont(size: 12, weight: .semibold, design: .monospaced)
                                    .foregroundStyle(style.text)
                                Text(agent.explanation)
                                    .font(style.smallFont)
                                    .foregroundStyle(style.secondaryText)
                            }
                            Spacer()
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 3: Permissions

    private var permissionsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("On recent macOS versions, Accessibility and Screen Recording live in separate Privacy & Security lists. Use the buttons below to jump straight to the right pane — Housekeeper never grants permissions automatically.")
                .font(style.smallFont)
                .foregroundStyle(style.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                ThemeButton(title: "Accessibility Pane", systemImage: "hand.raised") {
                    openSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
                }
                ThemeButton(title: "Screen Recording Pane", systemImage: "rectangle.dashed.badge.record") {
                    openSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
                }
                ThemeButton(title: "Full Disk Access Pane", systemImage: "lock.shield") {
                    openSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
                }
            }

            ForEach(store.snapshot.permissions) { entry in
                ThemePanel(padding: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(entry.appName)
                                .font(style.labelFont)
                                .foregroundStyle(style.text)
                            Spacer()
                            if let fda = entry.fullDiskAccess {
                                permissionPill("Full Disk Access", fda)
                            } else {
                                permissionPill("Accessibility", entry.accessibility)
                                permissionPill("Screen Recording", entry.screenRecording)
                            }
                        }
                        if let note = entry.note {
                            Text(note)
                                .font(style.smallFont)
                                .foregroundStyle(style.secondaryText)
                        }
                    }
                }
            }
        }
    }

    private func permissionPill(_ title: String, _ status: AIPermissionEntry.PermissionStatus) -> some View {
        let color: Color = status == .granted ? style.positive : (status == .missing ? style.caution : style.secondaryText)
        return Text("\(title): \(status.rawValue)")
            .zoomSystemFont(size: 11, weight: .semibold)
            .foregroundStyle(color)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.14)))
    }

    private func openSettings(_ rawURL: String) {
        if let url = URL(string: rawURL) {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Tab 4: Leftovers

    private var leftoversSection: some View {
        let selectedBytes = store.snapshot.leftovers
            .filter { store.selectedLeftoverIDs.contains($0.id) }
            .reduce(Int64(0)) { $0 + $1.sizeBytes }

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(store.snapshot.leftovers.isEmpty
                     ? "No retired AI archives, old emergency backups, or large npx caches found."
                     : "Selected: \(ByteCountFormatter.string(fromByteCount: selectedBytes, countStyle: .file)) across \(store.selectedLeftoverIDs.count) item(s). Nothing is permanently deleted — everything goes to Trash.")
                    .font(style.smallFont)
                    .foregroundStyle(style.secondaryText)
                Spacer()
                if !store.snapshot.leftovers.isEmpty {
                    ThemeButton(
                        title: "Move Selected to Trash",
                        systemImage: "trash",
                        isPrimary: true,
                        isEnabled: !store.selectedLeftoverIDs.isEmpty
                    ) {
                        confirmTrashLeftovers = true
                    }
                }
            }

            ForEach(store.snapshot.leftovers) { item in
                let isChecked = store.selectedLeftoverIDs.contains(item.id)
                ThemePanel(padding: 12) {
                    HStack(alignment: .top, spacing: 12) {
                        Button {
                            if isChecked {
                                store.selectedLeftoverIDs.remove(item.id)
                            } else {
                                store.selectedLeftoverIDs.insert(item.id)
                            }
                        } label: {
                            Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                                .zoomSystemFont(size: 16)
                                .foregroundStyle(isChecked ? style.accent : style.secondaryText)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isChecked ? "Deselect \(item.displayPath)" : "Select \(item.displayPath)")

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 8) {
                                Text(item.category)
                                    .font(style.labelFont)
                                    .foregroundStyle(style.text)
                                Text(ByteCountFormatter.string(fromByteCount: item.sizeBytes, countStyle: .file))
                                    .zoomSystemFont(size: 12, weight: .semibold, design: .rounded)
                                    .foregroundStyle(style.accent)
                            }
                            Text(item.displayPath)
                                .zoomSystemFont(size: 11, design: .monospaced)
                                .foregroundStyle(style.secondaryText)
                                .textSelection(.enabled)
                            Text(item.reason)
                                .font(style.smallFont)
                                .foregroundStyle(style.secondaryText)
                        }
                        Spacer()
                    }
                }
            }
        }
    }

    // MARK: - Tab 5: Health

    private var healthSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Local AI Endpoints + custom host:port
            ThemePanel(padding: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Local AI Endpoints & Continuity")
                            .font(style.labelFont)
                            .foregroundStyle(style.text)
                        Spacer()
                        Text("Free RAM: \(ByteCountFormatter.string(fromByteCount: Int64(store.snapshot.freeMemoryBytes), countStyle: .memory)) (\(store.snapshot.memoryPressure))")
                            .zoomSystemFont(size: 11, weight: .semibold)
                            .foregroundStyle(style.secondaryText)
                    }

                    HStack(spacing: 8) {
                        ForEach(store.snapshot.endpoints) { ep in
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(ep.isReachable ? style.positive : style.secondaryText.opacity(0.4))
                                    .frame(width: 7, height: 7)
                                Text("\(ep.label) :\(ep.port)")
                                    .zoomSystemFont(size: 11, weight: .semibold, design: .rounded)
                                    .foregroundStyle(style.text)
                                if ep.isCustom {
                                    Button {
                                        store.removeCustomEndpoint(ep.id)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .zoomSystemFont(size: 9, weight: .bold)
                                            .foregroundStyle(style.secondaryText)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Remove \(ep.id)")
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(style.groupingBackground))
                        }
                    }

                    HStack(spacing: 8) {
                        TextField("Add local device (e.g. my-mac.local:8080)", text: $store.customEndpointInput)
                            .textFieldStyle(.roundedBorder)
                        ThemeButton(title: "Add Check", systemImage: "plus", isEnabled: !store.customEndpointInput.trimmingCharacters(in: .whitespaces).isEmpty) {
                            store.addCustomEndpoint()
                        }
                    }

                    HStack(spacing: 16) {
                        Text("Peer-to-peer Wi-Fi (awdl0): \(store.snapshot.awdlPresent ? "Available" : "Not detected")")
                            .font(style.smallFont)
                            .foregroundStyle(style.secondaryText)
                        Text("Universal Control: \(store.snapshot.universalControlRunning ? "Running" : "Idle")")
                            .font(style.smallFont)
                            .foregroundStyle(style.secondaryText)
                    }
                }
            }

            // Skills sync parity
            if store.snapshot.canonicalSkillCount > 0 {
                Text("Universal Skills Sync (\(store.snapshot.canonicalSkillCount) canonical skills)")
                    .font(style.labelFont)
                    .foregroundStyle(style.text)
                ForEach(store.snapshot.skillStores) { s in
                    ThemePanel(padding: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.storeName)
                                    .font(style.labelFont)
                                    .foregroundStyle(style.text)
                                Text(s.displayPath)
                                    .zoomSystemFont(size: 11, design: .monospaced)
                                    .foregroundStyle(style.secondaryText)
                            }
                            Spacer()
                            Text(s.isHealthy ? "\(s.linkedCount)/\(s.canonicalCount) linked" : "\(s.missingCount) missing · \(s.brokenLinks.count) broken")
                                .zoomSystemFont(size: 12, weight: .semibold)
                                .foregroundStyle(s.isHealthy ? style.positive : style.caution)
                        }
                    }
                }
            }

            // External drives & dangling symlinks
            ThemePanel(padding: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("External Drives & Symlinks")
                        .font(style.labelFont)
                        .foregroundStyle(style.text)
                    Text(store.snapshot.mountedExternalVolumes.isEmpty
                         ? "No external drives currently mounted under /Volumes."
                         : "Mounted volumes: \(store.snapshot.mountedExternalVolumes.joined(separator: ", "))")
                        .font(style.smallFont)
                        .foregroundStyle(style.secondaryText)
                    if store.snapshot.danglingSymlinks.isEmpty {
                        Text("No dangling symlinks found in Desktop, Documents, Developer, or Projects.")
                            .font(style.smallFont)
                            .foregroundStyle(style.positive)
                    } else {
                        ForEach(store.snapshot.danglingSymlinks, id: \.self) { link in
                            Text("Dangling link: \(link)")
                                .zoomSystemFont(size: 11, design: .monospaced)
                                .foregroundStyle(style.caution)
                        }
                    }
                }
            }
        }
    }

    private func cleanStateCard(title: String, detail: String) -> some View {
        ThemePanel(padding: 16) {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill")
                    .zoomSystemFont(size: 20)
                    .foregroundStyle(style.positive)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(style.labelFont)
                        .foregroundStyle(style.text)
                    Text(detail)
                        .font(style.smallFont)
                        .foregroundStyle(style.secondaryText)
                }
                Spacer()
            }
        }
    }
}
