// Housekeeper — AI Workstation Health View
//
// Calm, plain-English Liquid Glass workspace covering:
//   1. Wiring       — MCP config audit + Preview → Apply fixes (Trash backup + syntax check)
//   2. Services     — Running MCP servers grouped by owning app + stuck LaunchAgents
//   3. Permissions  — macOS 26/27 Accessibility / Screen Recording / Full Disk Access split
//   4. Leftovers    — Orphaned uv archives, old emergency DB backups, stale .bak files
//   5. Skills       — GitHub sync status, Desktop backup, connected apps, rollback & web tracker
//   6. Health       — Local AI endpoints, RAM fit, external-drive links

import SwiftUI
import AppKit

struct AIWorkstationView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case wiring = "Wiring"
        case services = "Services"
        case permissions = "Permissions"
        case leftovers = "Leftovers"
        case skills = "Skills"
        case health = "Health"

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .wiring: return "cable.connector"
            case .services: return "cpu"
            case .permissions: return "lock.shield"
            case .leftovers: return "trash"
            case .skills: return "books.vertical"
            case .health: return "heart.text.square"
            }
        }
    }

    @Environment(\.uiStyle) private var style
    @EnvironmentObject private var appState: AppState
    @StateObject private var store = AIWorkstationStore.shared
    @ObservedObject private var vitals = SystemVitals.shared
    @State private var copiedBloatPID: pid_t? = nil
    @State private var activeTab: Tab = .wiring
    @State private var previewProposal: AIWiringFixProposal? = nil
    @State private var confirmHermesRestart = false
    @State private var confirmTrashLeftovers = false
    @State private var skillSearchQuery = ""
    @State private var restoreTargetSkill: AISkillCatalogItem? = nil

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
                    case .skills: skillsSection
                    case .health: healthSection
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 960, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .background { HousekeepingBackdrop(style: style) }
        .onAppear {
            if let envTab = ProcessInfo.processInfo.environment["HOUSEKEEPER_AI_TAB"],
               let matched = Tab.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(envTab) == .orderedSame }) {
                activeTab = matched
            }
            store.refreshIfEmpty()
        }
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
        .sheet(item: $restoreTargetSkill) { skill in
            restoreSkillSheet(skill)
                .environment(\.uiStyle, style)
                .housekeepingSurface(style)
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
        FlowWrapLayout(spacing: 8) {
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
                            .lineLimit(1)
                        if badge > 0 {
                            Text("\(badge)")
                                .zoomSystemFont(size: 10, weight: .bold)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(isActive ? style.accent.opacity(0.28) : style.caution.opacity(0.22)))
                                .foregroundStyle(isActive ? style.accent : style.caution)
                        }
                    }
                    .fixedSize(horizontal: true, vertical: false)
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
        }
    }

    private func badgeCount(for tab: Tab) -> Int {
        switch tab {
        case .wiring: return store.snapshot.wiringFindings.count + store.snapshot.logWarnings.count
        case .services:
            let mcpWaste = store.snapshot.serviceGroups.reduce(0) { $0 + $1.wasteFlags.count }
            return store.snapshot.stuckAgents.count + mcpWaste
        case .permissions: return store.snapshot.permissions.filter { $0.accessibility == .missing || $0.screenRecording == .missing || $0.fullDiskAccess == .missing }.count
        case .leftovers: return store.snapshot.leftovers.count
        case .skills: return store.snapshot.skillsSync.needsAttention ? 1 : 0
        case .health: return store.snapshot.danglingSymlinks.count + store.snapshot.skillStores.filter { !$0.isHealthy }.count + vitals.snapshot.gpuBloatAlerts.count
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
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(group.ownerName) (PID \(group.ownerPID))")
                                        .font(style.labelFont)
                                        .foregroundStyle(style.text)
                                    let serverSummary = group.serverNames.map { name in
                                        let count = group.serverCounts[name] ?? 1
                                        return count > 1 ? "\(name) ×\(count)" : name
                                    }.joined(separator: " · ")
                                    Text(serverSummary)
                                        .font(style.smallFont)
                                        .foregroundStyle(style.secondaryText)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(ByteCountFormatter.string(fromByteCount: Int64(group.totalMemoryBytes), countStyle: .memory))
                                        .zoomSystemFont(size: 13, weight: .semibold, design: .rounded)
                                        .monospacedDigit()
                                        .foregroundStyle(style.text)
                                    Text("\(group.processCount) process\(group.processCount == 1 ? "" : "es")")
                                        .zoomSystemFont(size: 11)
                                        .foregroundStyle(style.secondaryText)
                                }
                            }

                            if !group.wasteFlags.isEmpty {
                                Divider().opacity(0.35)
                                ForEach(group.wasteFlags) { flag in
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Image(systemName: flag.kind == .duplicateSpawn ? "doc.on.doc.fill" : "moon.zzz.fill")
                                                .zoomSystemFont(size: 11)
                                                .foregroundStyle(style.caution)
                                            Text(flag.summary)
                                                .font(style.smallFont.weight(.semibold))
                                                .foregroundStyle(style.text)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                        Text("Why this happens: \(flag.whyThisHappens)")
                                            .zoomSystemFont(size: 11)
                                            .foregroundStyle(style.secondaryText)
                                            .fixedSize(horizontal: false, vertical: true)
                                        if !flag.registeredInConfigs.isEmpty {
                                            Text("Registered in: \(flag.registeredInConfigs.joined(separator: ", "))")
                                                .zoomSystemFont(size: 10.5, design: .monospaced)
                                                .foregroundStyle(style.secondaryText)
                                                .textSelection(.enabled)
                                        }
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(style.caution.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                            }
                        }
                    }
                }
            }

            Text("LaunchAgents — Errors & Fast Retry Loops")
                .font(style.labelFont)
                .foregroundStyle(style.text)
                .padding(.top, 4)

            if store.snapshot.stuckAgents.isEmpty {
                cleanStateCard(title: "No failing or fast-looping user LaunchAgents", detail: "Every non-Apple background agent exited cleanly with sensible retry pacing.")
            } else {
                ForEach(store.snapshot.stuckAgents) { agent in
                    ThemePanel(padding: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: agent.isHarmless ? "info.circle.fill" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(agent.isHarmless ? style.secondaryText : style.caution)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 8) {
                                        Text(agent.label)
                                            .zoomSystemFont(size: 12, weight: .semibold, design: .monospaced)
                                            .foregroundStyle(style.text)
                                        Text(agent.isHarmless ? "Harmless" : "Costing CPU / Logs")
                                            .zoomSystemFont(size: 10, weight: .bold, design: .rounded)
                                            .foregroundStyle(agent.isHarmless ? style.secondaryText : style.caution)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .background((agent.isHarmless ? style.secondaryText : style.caution).opacity(0.14), in: Capsule())
                                    }
                                    Text(agent.explanation)
                                        .font(style.smallFont)
                                        .foregroundStyle(style.secondaryText)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Text(agent.costVerdict)
                                        .zoomSystemFont(size: 11, weight: .medium)
                                        .foregroundStyle(agent.isHarmless ? style.secondaryText : style.caution)
                                    if let stderrLine = agent.lastStderrLine {
                                        Text("Last stderr: \(stderrLine)")
                                            .zoomSystemFont(size: 10.5, design: .monospaced)
                                            .foregroundStyle(style.text.opacity(0.85))
                                            .padding(7)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .background(style.groupingBackground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                            .textSelection(.enabled)
                                    }
                                    if let plistPath = agent.plistDisplayPath {
                                        Text(plistPath)
                                            .zoomSystemFont(size: 10, design: .monospaced)
                                            .foregroundStyle(style.secondaryText)
                                    }
                                }
                                Spacer()
                            }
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

    // MARK: - Tab 5: Skills

    private var skillsSection: some View {
        let sync = store.snapshot.skillsSync
        let dotColor: Color = {
            switch sync.syncState {
            case "synced": return style.positive
            case "offline", "behind", "diverged", "dirty", "ahead": return style.caution
            default: return style.secondaryText
            }
        }()
        let filteredSkills = sync.skills.filter { item in
            let q = skillSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if q.isEmpty { return true }
            return item.name.lowercased().contains(q) || item.description.lowercased().contains(q)
        }

        return VStack(alignment: .leading, spacing: 16) {
            // Sync status hero card
            ThemePanel(padding: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 12) {
                        Circle()
                            .fill(dotColor)
                            .frame(width: 11, height: 11)
                            .padding(.top, 5)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(sync.statusLabel)
                                    .font(style.labelFont)
                                    .foregroundStyle(style.text)
                                if !sync.localCommit.isEmpty {
                                    Text(sync.localCommit)
                                        .zoomSystemFont(size: 11, weight: .semibold, design: .monospaced)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(style.groupingBackground))
                                        .foregroundStyle(style.secondaryText)
                                }
                            }
                            Text(sync.statusDetail.isEmpty ? "Local backup stays ready even when offline." : sync.statusDetail)
                                .font(style.smallFont)
                                .foregroundStyle(style.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Text("\(sync.canonicalSkillCount) skills")
                            .zoomSystemFont(size: 12, weight: .semibold, design: .rounded)
                            .foregroundStyle(style.accent)
                    }

                    HStack(spacing: 18) {
                        Text("Last verified: \(AIWorkstationAuditor.formatFriendlyTimestamp(sync.lastSuccessfulCheckAt))")
                            .font(style.smallFont)
                            .foregroundStyle(style.secondaryText)
                        Text("Desktop backup: \(AIWorkstationAuditor.formatFriendlyTimestamp(sync.lastBackupAt))")
                            .font(style.smallFont)
                            .foregroundStyle(style.secondaryText)
                    }

                    if !sync.dirtyFiles.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Uncommitted local files (\(sync.dirtyFiles.count)):")
                                .zoomSystemFont(size: 11, weight: .semibold)
                                .foregroundStyle(style.caution)
                            ForEach(sync.dirtyFiles.prefix(6), id: \.self) { rel in
                                Text(rel)
                                    .zoomSystemFont(size: 11, design: .monospaced)
                                    .foregroundStyle(style.secondaryText)
                            }
                        }
                    }

                    FlowWrapLayout(spacing: 8) {
                        ThemeButton(
                            title: store.isRunningSkillAction ? "Working…" : "Check Now",
                            systemImage: "arrow.triangle.2.circlepath",
                            isEnabled: !store.isRunningSkillAction && sync.hasSyncHelper,
                            help: "Compare local skills against GitHub without overwriting changes"
                        ) {
                            store.checkSkillsOnline()
                        }
                        .fixedSize()
                        ThemeButton(
                            title: "Sync & Backup",
                            systemImage: "arrow.down.circle",
                            isEnabled: !store.isRunningSkillAction && sync.hasSyncHelper,
                            help: "Safely fast-forward if clean and update the Desktop backup folder"
                        ) {
                            store.syncSkillsNow()
                        }
                        .fixedSize()
                        ThemeButton(
                            title: "Save Backup",
                            systemImage: "externaldrive.badge.checkmark",
                            isEnabled: !store.isRunningSkillAction && sync.hasSyncHelper,
                            help: "Refresh the Desktop backup snapshot without touching the network"
                        ) {
                            store.saveSkillsBackup()
                        }
                        .fixedSize()
                        ThemeButton(
                            title: "Open Backup",
                            systemImage: "folder",
                            isEnabled: true,
                            help: "Reveal the backup folder and BACKUP_STATUS.md in Finder"
                        ) {
                            store.openSkillsBackupFolder()
                        }
                        .fixedSize()
                    }
                }
            }

            // Connected local apps (symbolic links)
            if !sync.stores.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Connected Apps (\(sync.stores.filter(\.isHealthy).count)/\(sync.stores.count) healthy)")
                        .font(style.labelFont)
                        .foregroundStyle(style.text)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(sync.stores) { s in
                            ThemePanel(padding: 10) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(s.storeName)
                                            .font(style.labelFont)
                                            .foregroundStyle(style.text)
                                        Text(s.displayPath)
                                            .zoomSystemFont(size: 10, design: .monospaced)
                                            .foregroundStyle(style.secondaryText)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Text(s.isHealthy ? "\(s.linkedCount)/\(s.canonicalCount)" : "\(s.missingCount) missing")
                                        .zoomSystemFont(size: 11, weight: .semibold, design: .rounded)
                                        .foregroundStyle(s.isHealthy ? style.positive : style.caution)
                                }
                            }
                        }
                    }
                }
            }

            // Cloud web app tracker (separate uploaded copies)
            VStack(alignment: .leading, spacing: 8) {
                Text("Web App Copies (Manual Uploads)")
                    .font(style.labelFont)
                    .foregroundStyle(style.text)
                ForEach(["ChatGPT Web", "Claude Web", "Gemini Gems"], id: \.self) { service in
                    let rec = store.cloudUploads[service]
                    let isCurrent = rec != nil && !sync.localCommit.isEmpty && rec?.uploadedCommit == sync.localCommit
                    ThemePanel(padding: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(service)
                                    .font(style.labelFont)
                                    .foregroundStyle(style.text)
                                if let rec {
                                    Text("Last uploaded: \(rec.uploadedCommit) · \(AIWorkstationAuditor.formatFriendlyTimestamp(rec.uploadedAt))")
                                        .font(style.smallFont)
                                        .foregroundStyle(style.secondaryText)
                                } else {
                                    Text("Not recorded yet. Track which revision you uploaded here.")
                                        .font(style.smallFont)
                                        .foregroundStyle(style.secondaryText)
                                }
                            }
                            Spacer()
                            if let _ = rec {
                                Text(isCurrent ? "Up to date" : "Newer copy ready")
                                    .zoomSystemFont(size: 11, weight: .semibold)
                                    .foregroundStyle(isCurrent ? style.positive : style.caution)
                            }
                            ThemeButton(
                                title: "Mark Uploaded",
                                systemImage: "checkmark.circle",
                                isEnabled: true,
                                help: "Record that you uploaded the current revision to \(service)"
                            ) {
                                store.markCloudServiceUploaded(service)
                            }
                        }
                    }
                }
            }

            // Skills list & rollback
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Installed Skills (\(filteredSkills.count))")
                        .font(style.labelFont)
                        .foregroundStyle(style.text)
                    Spacer()
                    TextField("Search skills…", text: $skillSearchQuery)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 260)
                }

                if filteredSkills.isEmpty {
                    cleanStateCard(
                        title: sync.skills.isEmpty ? "No skill list saved yet" : "No matching skills",
                        detail: sync.skills.isEmpty ? "Click Check Now or Save Backup to catalog every skill in ~/Skills." : "Try a different search word."
                    )
                } else {
                    ForEach(filteredSkills) { item in
                        ThemePanel(padding: 12) {
                            HStack(alignment: .top, spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 8) {
                                        Text(item.name)
                                            .font(style.labelFont)
                                            .foregroundStyle(style.text)
                                        if !item.sha256Short.isEmpty {
                                            Text(item.sha256Short)
                                                .zoomSystemFont(size: 10, design: .monospaced)
                                                .foregroundStyle(style.secondaryText)
                                        }
                                    }
                                    if !item.description.isEmpty {
                                        Text(item.description)
                                            .font(style.smallFont)
                                            .foregroundStyle(style.secondaryText)
                                            .lineLimit(2)
                                    }
                                }
                                Spacer()
                                ThemeButton(
                                    title: "Restore…",
                                    systemImage: "clock.arrow.circlepath",
                                    isEnabled: !sync.recentCommits.isEmpty && sync.hasSyncHelper && !store.isRunningSkillAction,
                                    help: "Restore an earlier saved revision of \(item.name) (backs up current copy to Trash first)"
                                ) {
                                    restoreTargetSkill = item
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func restoreSkillSheet(_ skill: AISkillCatalogItem) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Restore \(skill.name)")
                    .font(style.titleFont)
                    .foregroundStyle(style.text)
                Spacer()
                ThemeButton(title: "Close", systemImage: "xmark", isEnabled: true) {
                    restoreTargetSkill = nil
                }
            }
            Text("Pick a saved revision below. Your current copy is safely moved to macOS Trash before replacing it.")
                .font(style.smallFont)
                .foregroundStyle(style.secondaryText)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(store.snapshot.skillsSync.recentCommits) { commit in
                        ThemePanel(padding: 12) {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 8) {
                                        Text(commit.shortSHA)
                                            .zoomSystemFont(size: 12, weight: .semibold, design: .monospaced)
                                            .foregroundStyle(style.accent)
                                        Text(String(commit.date.prefix(10)))
                                            .zoomSystemFont(size: 11)
                                            .foregroundStyle(style.secondaryText)
                                    }
                                    Text(commit.subject)
                                        .font(style.smallFont)
                                        .foregroundStyle(style.text)
                                        .lineLimit(2)
                                }
                                Spacer()
                                ThemeButton(
                                    title: "Restore",
                                    systemImage: "arrow.uturn.backward",
                                    isEnabled: !store.isRunningSkillAction
                                ) {
                                    let name = skill.name
                                    let sha = commit.sha
                                    restoreTargetSkill = nil
                                    store.restoreSkill(name, toCommit: sha)
                                }
                            }
                        }
                    }
                }
            }
            .frame(minHeight: 240, maxHeight: 380)
        }
        .padding(24)
        .frame(width: 580)
    }

    // MARK: - Tab 6: Health

    private var healthSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !vitals.snapshot.gpuBloatAlerts.isEmpty {
                ForEach(vitals.snapshot.gpuBloatAlerts) { alert in
                    ThemePanel(padding: 14) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(style.negative)
                                Text(alert.title)
                                    .font(style.labelFont)
                                    .foregroundStyle(style.text)
                                Spacer()
                                ThemeButton(
                                    title: copiedBloatPID == alert.pid ? "Copied" : "Copy Diagnostic",
                                    systemImage: copiedBloatPID == alert.pid ? "checkmark" : "doc.on.doc"
                                ) {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(alert.diagnosticCopyText, forType: .string)
                                    copiedBloatPID = alert.pid
                                }
                            }
                            Text(alert.detail)
                                .font(style.smallFont)
                                .foregroundStyle(style.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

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
