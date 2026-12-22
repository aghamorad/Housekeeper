// Housekeeping — Modern Application & Package Updater
//
// Shows real macOS app icons for every .app bundle, separates items cleanly by
// exact origin (Homebrew, Apps, App Store Apps, Unknown Origins, Likely Pirated,
// Native Mac Apps), and exposes honest, working update actions per channel.

import SwiftUI
import AppKit

/// Thread-safe cache for macOS application icons so scrolling hundreds of rows
/// never repeatedly reads bundle resources on the main thread.
private final class UpdateIconCache: @unchecked Sendable {
    static let shared = UpdateIconCache()
    private let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 400
    }

    func icon(forPath path: String) -> NSImage? {
        let key = path as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: path)
        image.size = NSSize(width: 64, height: 64)
        cache.setObject(image, forKey: key)
        return image
    }
}

private struct UpdateRowIcon: View {
    let path: String?
    let category: UpdateCategory
    let channel: UpdateChannel

    var body: some View {
        if let path, let nsImage = UpdateIconCache.shared.icon(forPath: path) {
            Image(nsImage: nsImage)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 36, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            Image(systemName: fallbackSymbol)
                .zoomSystemFont(size: 16, weight: .semibold)
                .foregroundStyle(category.tint)
                .frame(width: 36, height: 36)
                .background(category.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private var fallbackSymbol: String {
        switch channel {
        case .homebrewFormula: return "terminal.fill"
        case .homebrewCask: return "shippingbox.fill"
        default: return category.symbol
        }
    }
}

struct UpdateView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.uiStyle) private var style

    @State private var filter: Filter = .needsAttention
    @State private var query: String = ""
    @State private var sortOption: UpdateSortOption = .status

    private enum Filter: String, CaseIterable, Identifiable {
        case needsAttention = "Updates Available"
        case homebrew = "Homebrew"
        case apps = "Apps"
        case appStore = "App Store Apps"
        case unknownOrigins = "Unknown Origins"
        case likelyPirated = "Likely Pirated"
        case nativeMacApps = "Native Mac Apps"
        case ignored = "Ignored"
        case everything = "All Installed"

        var id: String { rawValue }

        var shortTitle: String {
            switch self {
            case .needsAttention: return "Updates"
            case .homebrew: return "Homebrew"
            case .apps: return "Apps"
            case .appStore: return "App Store"
            case .unknownOrigins: return "Unknown Origin"
            case .likelyPirated: return "Likely Pirated"
            case .nativeMacApps: return "Native Mac"
            case .ignored: return "Ignored"
            case .everything: return "All Installed"
            }
        }

        var symbol: String {
            switch self {
            case .needsAttention: return "arrow.down.circle.fill"
            case .homebrew: return UpdateCategory.homebrew.symbol
            case .apps: return UpdateCategory.apps.symbol
            case .appStore: return UpdateCategory.appStore.symbol
            case .unknownOrigins: return UpdateCategory.unknownOrigins.symbol
            case .likelyPirated: return UpdateCategory.likelyPirated.symbol
            case .nativeMacApps: return UpdateCategory.nativeMacApps.symbol
            case .ignored: return "eye.slash"
            case .everything: return "square.grid.2x2"
            }
        }

        var tint: Color {
            switch self {
            case .needsAttention: return .green
            case .homebrew: return UpdateCategory.homebrew.tint
            case .apps: return UpdateCategory.apps.tint
            case .appStore: return UpdateCategory.appStore.tint
            case .unknownOrigins: return UpdateCategory.unknownOrigins.tint
            case .likelyPirated: return UpdateCategory.likelyPirated.tint
            case .nativeMacApps: return UpdateCategory.nativeMacApps.tint
            case .ignored: return .secondary
            case .everything: return .secondary
            }
        }
    }

    private func isNoteworthy(_ row: UpdateRow) -> Bool {
        guard !row.isExcepted else { return false }
        if case .available = row.check { return true }
        return false
    }

    private func matchesSearch(_ row: UpdateRow) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return true }
        return [row.name, row.summary ?? "", row.detail, row.category.title]
            .contains { $0.localizedCaseInsensitiveContains(needle) }
    }

    private func belongs(_ row: UpdateRow, to choice: Filter) -> Bool {
        switch choice {
        case .needsAttention: return isNoteworthy(row)
        case .homebrew: return !row.isExcepted && row.category == .homebrew
        case .apps: return !row.isExcepted && row.category == .apps
        case .appStore: return !row.isExcepted && row.category == .appStore
        case .unknownOrigins: return !row.isExcepted && row.category == .unknownOrigins
        case .likelyPirated: return !row.isExcepted && row.category == .likelyPirated
        case .nativeMacApps: return !row.isExcepted && row.category == .nativeMacApps
        case .ignored: return row.isExcepted
        case .everything: return true
        }
    }

    private func count(for choice: Filter) -> Int {
        appState.updateRows.filter { belongs($0, to: choice) }.count
    }

    private var shownRows: [UpdateRow] {
        let matching = appState.updateRows.filter { row in
            matchesSearch(row) && belongs(row, to: filter)
        }

        return matching.sorted { lhs, rhs in
            switch sortOption {
            case .status:
                if lhs.canSelfUpdate != rhs.canSelfUpdate {
                    return lhs.canSelfUpdate && !rhs.canSelfUpdate
                }
                if isNoteworthy(lhs) != isNoteworthy(rhs) {
                    return isNoteworthy(lhs) && !isNoteworthy(rhs)
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            case .nameAscending:
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            case .nameDescending:
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedDescending
            case .channel:
                if lhs.category.rawValue != rhs.category.rawValue {
                    return lhs.category.rawValue < rhs.category.rawValue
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
        shownRows.filter { $0.isSelected && $0.canSelfUpdate }.count
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                fullDiskAccessBannerIfNeeded
                if !appState.updateIsReading {
                    heroUpdateBanner
                    if !appState.updateNotes.isEmpty {
                        DisclosureGroup("Check details (\(appState.updateNotes.count))") {
                            ForEach(Array(appState.updateNotes.enumerated()), id: \.offset) { entry in
                                Text(entry.element)
                                    .zoomSystemFont(size: 11.5)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
                categoryFilterBar
                searchAndSortBar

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
                Text("Separated by Homebrew, Apps, App Store, Unknown Origins, Likely Pirated, and Native Mac Apps.")
                    .zoomSystemFont(size: 13.5)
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
                    Text("Granting Full Disk Access allows Housekeeper to update protected tools, run privileged casks, and inspect caches smoothly.")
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
                    .zoomSystemFont(size: 13)
                    .foregroundStyle(.secondary)
            } else if totalCount == 0 {
                Text("Check the details below or try checking again.")
                    .zoomSystemFont(size: 13)
                    .foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Category Filter Pills

    private var categoryFilterBar: some View {
        let columns = [GridItem(.adaptive(minimum: 164, maximum: 240), spacing: 8)]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(Filter.allCases) { choice in
                let isSelected = filter == choice
                let itemCount = count(for: choice)
                Button {
                    filter = choice
                } label: {
                    HStack(spacing: 6) {
                        if choice == .likelyPirated {
                            Text("🏴‍☠️")
                                .zoomSystemFont(size: 12.5)
                        } else {
                            Image(systemName: choice.symbol)
                                .zoomSystemFont(size: 11.5, weight: .semibold)
                                .foregroundStyle(isSelected ? .white : choice.tint)
                        }
                        Text(choice.shortTitle)
                            .zoomSystemFont(size: 11.5, weight: isSelected ? .bold : .medium)
                            .foregroundStyle(isSelected ? .white : .primary)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        Text("\(itemCount)")
                            .zoomSystemFont(size: 10.5, weight: .bold)
                            .foregroundStyle(isSelected ? .white.opacity(0.92) : .secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(
                                isSelected ? Color.white.opacity(0.22) : Color.primary.opacity(0.07),
                                in: Capsule()
                            )
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        isSelected ? choice.tint.opacity(0.88) : style.rowBackground,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(isSelected ? choice.tint : style.border, lineWidth: isSelected ? 1.2 : 1)
                    )
                }
                .buttonStyle(.plain)
                .help("Show \(choice.rawValue) (\(itemCount))")
            }
        }
    }

    // MARK: - Search & Sort Bar

    private var searchAndSortBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    if filter == .likelyPirated {
                        Text("🏴‍☠️")
                            .zoomSystemFont(size: 13)
                    } else {
                        Image(systemName: filter.symbol)
                            .zoomSystemFont(size: 12)
                            .foregroundStyle(filter.tint)
                    }
                    Text("\(filter.rawValue) · \(shownRows.count)")
                        .zoomSystemFont(size: 12.5, weight: .semibold)
                        .foregroundStyle(.secondary)
                }

                Spacer()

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
                .menuIndicator(.hidden)
                .fixedSize(horizontal: true, vertical: false)

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search apps or packages…", text: $query)
                        .textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .accessibilityLabel("Clear search")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(style.rowBackground, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(style.border, lineWidth: 1))
                .frame(maxWidth: 230)
            }

            let eligible = shownRows.filter(\.canSelfUpdate).map(\.id)
            if !eligible.isEmpty {
                HStack(spacing: 10) {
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
        LazyVStack(spacing: 10) {
            ForEach(shownRows) { row in
                updateCard(row)
            }
        }
    }

    private func updateCard(_ row: UpdateRow) -> some View {
        HStack(spacing: 14) {
            leadingStatusControl(for: row)

            UpdateRowIcon(path: row.path, category: row.category, channel: row.channel)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(row.name)
                        .zoomSystemFont(size: 14, weight: .bold)
                        .lineLimit(1)
                    Text(originBadgeText(for: row))
                        .zoomSystemFont(size: 10, weight: .bold)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(row.category.tint.opacity(0.14), in: Capsule())
                        .foregroundStyle(row.category.tint)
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

                if let note = secondaryLine(for: row) {
                    Text(note)
                        .zoomSystemFont(size: 11)
                        .foregroundStyle(row.category == .likelyPirated ? Color.red.opacity(0.9) : .secondary)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 8)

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

            trailingActionButton(for: row)
        }
        .padding(14)
        .background(style.rowBackground, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(row.isSelected ? style.accent : (row.category == .likelyPirated ? Color.red.opacity(0.35) : style.border),
                        lineWidth: row.isSelected ? 1.5 : 1)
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

    @ViewBuilder
    private func leadingStatusControl(for row: UpdateRow) -> some View {
        if row.canSelfUpdate {
            Toggle("", isOn: Binding(
                get: { row.isSelected },
                set: { _ in appState.toggleUpdateSelection(id: row.id) }
            ))
            .labelsHidden()
            .accessibilityLabel("Select " + row.name)
            .frame(width: 22)
        } else if row.isExcepted {
            Image(systemName: "eye.slash.fill")
                .zoomSystemFont(size: 14)
                .foregroundStyle(.secondary)
                .frame(width: 22)
                .help("Ignored")
        } else if row.category == .likelyPirated {
            Text("🏴‍☠️")
                .zoomSystemFont(size: 15)
                .frame(width: 22)
                .help("Altered or repackaged copy — not updated automatically")
        } else if row.category == .nativeMacApps {
            Image(systemName: "apple.logo")
                .zoomSystemFont(size: 14)
                .foregroundStyle(.secondary)
                .frame(width: 22)
                .help("Updated by macOS Software Update")
        } else {
            switch row.check {
            case .current:
                Image(systemName: "checkmark.circle.fill")
                    .zoomSystemFont(size: 16)
                    .foregroundStyle(.green)
                    .frame(width: 22)
                    .help("Up to date")
            case .available:
                Image(systemName: "arrow.down.circle.fill")
                    .zoomSystemFont(size: 16)
                    .foregroundStyle(.orange)
                    .frame(width: 22)
                    .help("Update available — manual action needed")
            case .unknown(let reason):
                Image(systemName: "questionmark.circle")
                    .zoomSystemFont(size: 15)
                    .foregroundStyle(.orange.opacity(0.85))
                    .frame(width: 22)
                    .help(reason)
            case .refused(let reason):
                Image(systemName: "hand.raised.fill")
                    .zoomSystemFont(size: 14)
                    .foregroundStyle(.orange)
                    .frame(width: 22)
                    .help(reason)
            case .checking:
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 22)
            }
        }
    }

    @ViewBuilder
    private func trailingActionButton(for row: UpdateRow) -> some View {
        if row.canSelfUpdate {
            ThemeButton(
                title: "Update",
                systemImage: "arrow.down.circle",
                isPrimary: true,
                isEnabled: !appState.updateIsWorking && !appState.updateIsReading
            ) {
                appState.runUpdate(row)
            }
        } else if case .openWebsite(let url) = row.action {
            ThemeButton(
                title: "Open Download",
                systemImage: "arrow.up.forward.app"
            ) {
                NSWorkspace.shared.open(url)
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
        } else if row.category == .nativeMacApps {
            ThemeButton(
                title: "Software Update",
                systemImage: "gear"
            ) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension") {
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

    private func originBadgeText(for row: UpdateRow) -> String {
        switch row.channel {
        case .homebrewCask: return "Homebrew Cask"
        case .homebrewFormula: return "Homebrew Formula"
        case .macAppStore: return "App Store"
        case .githubRelease: return "GitHub App"
        case .sparkleFeed: return "Self-Updating App"
        case .systemSoftware: return "Native Mac App"
        case .unidentified:
            switch row.provenance {
            case .alteredCopy: return "🏴‍☠️ Likely Pirated"
            case .vendorWebsite(_, let label): return label
            case .signedByDeveloper: return "Signed Mac App"
            default: return "Unknown Origin"
            }
        }
    }

    private func secondaryLine(for row: UpdateRow) -> String? {
        switch row.check {
        case .refused(let reason):
            return reason
        case .unknown(let reason):
            if row.category == .unknownOrigins || row.category == .likelyPirated || row.category == .appStore {
                return reason
            }
            return row.summary ?? reason
        case .available(_, let download):
            if download == nil && (row.channel == .githubRelease || row.channel == .sparkleFeed) {
                return "No direct .dmg or .zip found — use Open Download."
            }
            return row.summary
        default:
            return row.summary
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
            currentItem: appState.updateReadDone > 0 ? "Checking item \(appState.updateReadDone) of \(appState.updateReadTotal)" : "Querying package repositories…",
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
                Text("No items in \(filter.rawValue).")
                    .foregroundStyle(.secondary)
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
