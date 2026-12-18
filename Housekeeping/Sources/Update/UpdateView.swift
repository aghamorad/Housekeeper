// Housekeeping — Modern Application & Package Updater
//
// CleanMyMac-inspired updater. Spacious, fast, and intuitive.
// Handles Homebrew formulae & casks (with automated sudo escalation when needed),
// Mac App Store packages, and direct downloads. Includes Full Disk Access verification.

import SwiftUI
import AppKit

struct UpdateView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.uiStyle) private var style

    @State private var filter: Filter = .needsAttention
    @State private var query: String = ""
    @State private var sortOption: UpdateSortOption = .status

    private enum Filter: String, CaseIterable, Identifiable {
        case needsAttention = "Updates Available"
        case macApps = "Mac Apps"
        case homebrew = "Homebrew Tools"
        case unknownOrigins = "Unknown Origins"
        case ignored = "Ignored"
        case everything = "All Installed"

        var id: String { rawValue }
    }

    private func isNoteworthy(_ row: UpdateRow) -> Bool {
        guard !row.isExcepted else { return false }
        if case .available = row.check { return true }
        return false
    }

    private func matches(_ row: UpdateRow) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return true }
        return [row.name, row.summary ?? "", row.detail]
            .contains { $0.localizedCaseInsensitiveContains(needle) }
    }

    private var shownRows: [UpdateRow] {
        let matching = appState.updateRows.filter { row in
            guard matches(row) else { return false }
            switch filter {
            case .needsAttention:
                return isNoteworthy(row)
            case .macApps:
                return !row.isExcepted && (row.channel == .macAppStore || row.channel == .sparkleFeed || row.channel == .githubRelease)
            case .homebrew:
                return !row.isExcepted && (row.channel == .homebrewFormula || row.channel == .homebrewCask)
            case .unknownOrigins:
                return !row.isExcepted && (row.channel == .unidentified || row.channel == .systemSoftware)
            case .ignored:
                return row.isExcepted
            case .everything:
                return true
            }
        }

        return matching.sorted { lhs, rhs in
            switch sortOption {
            case .status:
                if lhs.canUpdate != rhs.canUpdate { return lhs.canUpdate && !rhs.canUpdate }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            case .nameAscending:
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            case .nameDescending:
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedDescending
            case .channel:
                if lhs.channel.rawValue != rhs.channel.rawValue {
                    return lhs.channel.rawValue < rhs.channel.rawValue
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }
    }

    private var noteworthyCount: Int {
        appState.updateRows.filter { isNoteworthy($0) }.count
    }

    private var totalCount: Int {
        appState.updateRows.count
    }

    private var selectedCount: Int {
        shownRows.filter { $0.isSelected && $0.canUpdate && $0.channel.canInstall }.count
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                fullDiskAccessBannerIfNeeded
                if !appState.updateIsReading {
                    heroUpdateBanner
                    if !appState.updateNotes.isEmpty {
                        DisclosureGroup("Check details (\(appState.updateNotes.count))") {
                            ForEach(Array(appState.updateNotes.enumerated()), id: \.offset) { entry in
                                Text(entry.element).textSelection(.enabled)
                            }
                        }
                    }
                }
                filterAndSearchBar

                if appState.updateIsWorking {
                    runProgressBar
                }

                if appState.updateIsReading {
                    readingState
                } else if shownRows.isEmpty {
                    emptyState
                } else {
                    cardsList
                }

                if !appState.updateOutcomes.isEmpty {
                    outcomesPanel
                }

                footer
            }
            .padding(32)
            .frame(maxWidth: 1080, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { HousekeepingBackdrop(style: style) }
        .task {
            if appState.updateRows.isEmpty && !appState.updateIsReading && !appState.updateIsWorking {
                appState.startUpdateInventory()
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .zoomSystemFont(size: 24)
                        .foregroundStyle(style.accent)
                    Text("App & Package Updates")
                        .font(style.isRetro ? style.titleFont : TextZoom.systemFont(size: 28, weight: .bold))
                }
                Text("Check Mac apps, App Store purchases and Homebrew packages.")
                    .zoomSystemFont(size: 14)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            ThemeButton(
                title: "Recheck Updates",
                systemImage: "arrow.clockwise",
                isEnabled: !appState.updateIsReading && !appState.updateIsWorking,
                help: "Re-query Homebrew and remote release feeds"
            ) {
                appState.startUpdateInventory()
            }
        }
    }

    // MARK: - Full Disk Access Banner

    @ViewBuilder
    private var fullDiskAccessBannerIfNeeded: some View {
        if !AppUpdateEngine.hasFullDiskAccess {
            HStack(spacing: 14) {
                Image(systemName: "lock.shield.fill")
                    .zoomSystemFont(size: 22)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Full Disk Access Recommended")
                        .zoomSystemFont(size: 13, weight: .bold)
                    Text("Granting Full Disk Access allows Housekeeping to update protected tools, run privileged casks, and inspect caches smoothly.")
                        .zoomSystemFont(size: 11)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                ThemeButton(
                    title: "Open Privacy Settings",
                    systemImage: "arrow.up.forward.app"
                ) {
                    AppUpdateEngine.openPrivacySettings()
                }
            }
            .padding(14)
            .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.orange.opacity(0.25), lineWidth: 1))
        }
    }

    // MARK: - Hero Update Banner

    private var heroUpdateBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(noteworthyCount > 0 ? "Updates available (\(noteworthyCount))" :
                (totalCount == 0 ? "No update results yet" : "No available updates found in the checked items"))
                .zoomSystemFont(size: 20, weight: .semibold)
            if noteworthyCount > 0 {
                Text("Choose Update beside one app, or select several and use Update Selected below.")
            } else if totalCount == 0 {
                Text("Check the details below or try checking again.")
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Filter and Search Bar

    private var filterAndSearchBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Picker("Show", selection: $filter) {
                    ForEach(Filter.allCases) { choice in
                        Text(choice.rawValue).tag(choice)
                    }
                }.pickerStyle(.menu).controlSize(.large).frame(maxWidth: 270)

                Spacer()

                // Sort & Organize Menu
                Menu {
                    Picker("Organize by", selection: $sortOption) {
                        ForEach(UpdateSortOption.allCases) { opt in
                            Label(opt.rawValue, systemImage: opt.systemImage)
                                .tag(opt)
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: sortOption.systemImage)
                            .foregroundStyle(style.accent)
                        Text(sortOption.rawValue)
                            .zoomSystemFont(size: 12, weight: .medium)
                        Image(systemName: "chevron.up.chevron.down")
                            .zoomSystemFont(size: 9)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(style.rowBackground, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(style.border, lineWidth: 1))
                }
                .menuStyle(.borderlessButton)

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search apps or packages…", text: $query)
                        .textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill").accessibilityLabel("Clear search")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(style.rowBackground, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(style.border, lineWidth: 1))
                .frame(maxWidth: 220)
            }

            let eligible = shownRows.filter { $0.canUpdate && $0.channel.canInstall }.map(\.id)
            if !eligible.isEmpty {
                HStack {
                    ThemeButton(title: "Select all shown", isEnabled: selectedCount < eligible.count) {
                        appState.setUpdateSelection(ids: eligible, selected: true)
                    }
                    ThemeButton(title: "Clear shown", isEnabled: selectedCount > 0) {
                        appState.setUpdateSelection(ids: eligible, selected: false)
                    }
                    Spacer()
                    Text("Only visible selections will update.").font(style.smallFont)
                }.disabled(appState.updateIsWorking || appState.updateIsReading)
            }
        }
    }

    // MARK: - Cards List

    private var cardsList: some View {
        VStack(spacing: 10) {
            ForEach(shownRows) { row in
                updateCard(row)
            }
        }
    }

    private func updateCard(_ row: UpdateRow) -> some View {
        HStack(spacing: 14) {
            if row.canUpdate && row.channel.canInstall {
                Toggle("", isOn: Binding(
                    get: { row.isSelected },
                    set: { _ in appState.toggleUpdateSelection(id: row.id) }
                ))
                .labelsHidden()
                .accessibilityLabel("Select " + row.name)
            } else {
                Image(systemName: "checkmark.circle.fill")
                    .zoomSystemFont(size: 16)
                    .foregroundStyle(.green)
                    .frame(width: 20)
            }

            Image(systemName: channelIcon(row.channel))
                .zoomSystemFont(size: 18)
                .foregroundStyle(style.accent)
                .frame(width: 32, height: 32)
                .background(style.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(row.name)
                        .zoomSystemFont(size: 14, weight: .bold)
                    Text(row.channel.title)
                        .zoomSystemFont(size: 10, weight: .bold)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(channelBadgeColor(row.channel).opacity(0.12), in: Capsule())
                        .foregroundStyle(channelBadgeColor(row.channel))
                }

                HStack(spacing: 8) {
                    if !row.installedVersion.isEmpty {
                        Text("Current: v\(row.installedVersion)")
                            .zoomSystemFont(size: 11)
                            .foregroundStyle(.secondary)
                    }
                    if case .available(let newVer, _) = row.check {
                        Image(systemName: "arrow.right")
                            .zoomSystemFont(size: 10)
                            .foregroundStyle(style.accent)
                        Text("New: v\(newVer)")
                            .zoomSystemFont(size: 11, weight: .bold)
                            .foregroundStyle(.green)
                    }
                }
            }

            Spacer()

            if let site = row.websiteURL, row.channel != .macAppStore {
                Button {
                    NSWorkspace.shared.open(site)
                } label: {
                    Image(systemName: "safari")
                        .zoomSystemFont(size: 14)
                        .foregroundStyle(style.accent)
                        .padding(6)
                        .background(style.accent.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Visit official project website")
            }

            if row.canUpdate && row.channel.canInstall {
                ThemeButton(
                    title: "Update",
                    systemImage: "arrow.down.circle",
                    isPrimary: true,
                    isEnabled: !appState.updateIsWorking && !appState.updateIsReading
                ) {
                    appState.runUpdate(row)
                }
            } else if row.channel == .macAppStore {
                ThemeButton(
                    title: "Open App Store",
                    systemImage: "apple.logo"
                ) {
                    if let url = URL(string: "macappstore://showUpdatesPage") {
                        NSWorkspace.shared.open(url)
                    }
                }
            } else if let site = row.websiteURL {
                ThemeButton(
                    title: "Visit Website",
                    systemImage: "arrow.up.forward.app"
                ) {
                    NSWorkspace.shared.open(site)
                }
            }
        }
        .padding(14)
        .background(style.rowBackground, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(row.isSelected ? style.accent : style.border, lineWidth: row.isSelected ? 1.5 : 1)
        )
        .contextMenu {
            if let path = row.path {
                Button {
                    let url = URL(fileURLWithPath: path)
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } label: {
                    Label("Reveal in Finder", systemImage: "folder")
                }
                if path.hasSuffix(".app") {
                    Button {
                        Task {
                            await AppRepairEngine.shared.clearDownloadFlag(url: URL(fileURLWithPath: path))
                        }
                    } label: {
                        Label("Clear Download Flag", systemImage: "checkmark.shield")
                    }
                }
            }
            if let site = row.websiteURL {
                Button {
                    NSWorkspace.shared.open(site)
                } label: {
                    Label("Visit Official Website", systemImage: "safari")
                }
            }
            Divider()
            Button {
                if row.isExcepted {
                    appState.offerUpdateAgain(row)
                } else {
                    appState.ignoreUpdate(row)
                }
            } label: {
                if row.isExcepted {
                    Label("Stop Ignoring Updates", systemImage: "eye")
                } else {
                    Label("Ignore Updates for this App", systemImage: "eye.slash")
                }
            }
        }
    }

    private func channelIcon(_ channel: UpdateChannel) -> String {
        switch channel {
        case .homebrewFormula, .homebrewCask: return "shippingbox.fill"
        case .macAppStore: return "apple.logo"
        case .githubRelease: return "chevron.left.forwardslash.chevron.right"
        case .sparkleFeed: return "sparkle"
        default: return "app.fill"
        }
    }

    private func channelBadgeColor(_ channel: UpdateChannel) -> Color {
        switch channel {
        case .homebrewFormula, .homebrewCask: return .orange
        case .macAppStore: return .blue
        case .githubRelease: return .purple
        case .sparkleFeed: return .pink
        default: return .secondary
        }
    }

    // MARK: - Progress & Outcomes

    private var runProgressBar: some View {
        HousekeeperScanningBanner(
            title: "Housekeeper is installing updates…",
            subtitle: "Applying updates safely. Privileged operations prompt via standard macOS authorization.",
            currentItem: appState.updateRunCurrent.map { "Installing \($0)…" } ?? "Applying package updates…",
            stepCount: "\(appState.updateRunDone) of \(appState.updateRunTotal)",
            progressFraction: Double(appState.updateRunDone) / Double(max(appState.updateRunTotal, 1)),
            mode: .updatingApps,
            onStop: { appState.cancelUpdateWork() }
        )
        .padding(.vertical, 4)
    }

    private var readingState: some View {
        HousekeeperScanningBanner(
            title: "Housekeeper is checking for app & package updates…",
            subtitle: "Querying Homebrew bottles, Mac App Store apps, and release feeds safely.",
            currentItem: appState.updateReadDone > 0 ? "Checking package \(appState.updateReadDone) of \(appState.updateReadTotal)" : "Querying package repositories…",
            stepCount: appState.updateReadTotal > 0 ? "\(appState.updateReadDone)/\(appState.updateReadTotal)" : nil,
            progressFraction: appState.updateReadTotal > 0 ? Double(appState.updateReadDone) / Double(appState.updateReadTotal) : nil,
            mode: .checkingUpdates,
            onStop: { appState.cancelUpdateWork() }
        )
        .padding(.vertical, 4)
    }

    private var outcomesPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Update Results")
                    .zoomSystemFont(size: 13, weight: .bold)
                Spacer()
                if let summary = appState.updateSummaryLine {
                    Text(summary)
                        .zoomSystemFont(size: 12, weight: .semibold)
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(appState.updateOutcomes) { outcome in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: outcome.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(outcome.succeeded ? .green : .orange)
                        .padding(.top, 1)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(outcome.name)
                            .zoomSystemFont(size: 12.5, weight: .bold)
                        Text(outcome.message)
                            .zoomSystemFont(size: 12)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 2)
            }
        }
        .padding(16)
        .background(style.rowBackground, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(style.border, lineWidth: 1))
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            if !query.isEmpty {
                Text("No matches in this view.")
                ThemeButton(title: "Clear search and filters") {
                    query = ""
                    filter = .everything
                }
            } else if filter != .needsAttention {
                Text("No items in this category.")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(40)
    }

    // MARK: - Footer

    private var footer: some View {
        HStack {
            if selectedCount > 0 {
                Text("\(selectedCount) item\(selectedCount == 1 ? "" : "s") selected")
                    .zoomSystemFont(size: 13, weight: .medium)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if selectedCount > 0 {
                ThemeButton(
                    title: "Update Selected (\(selectedCount))",
                    systemImage: "arrow.down.circle",
                    isPrimary: true,
                    isEnabled: !appState.updateIsWorking && !appState.updateIsReading
                ) {
                    appState.runSelectedUpdates(visibleIDs: Set(shownRows.map(\.id)))
                }
            }
            ThemeButton(title: "Done") {
                appState.showUpdateList = false
            }
        }
        .padding(.top, 8)
    }
}
