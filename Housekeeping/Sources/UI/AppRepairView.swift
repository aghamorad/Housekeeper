import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// One drop zone and one job: clear the download flag on an app you trust.
struct AppRepairView: View {
    @Environment(\.uiStyle) private var style
    @StateObject private var engine = AppRepairEngine.shared
    @ObservedObject private var watcher = BlockedAppWatcher.shared
    @AppStorage(BlockedAppWatcher.autoPopupKey) private var autoPopupBlockedApps = true

    @State private var isTargetedForDrop = false
    @State private var lastURL: URL?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                menuBarWatcherCard
                dropZone
                if let outcome = engine.latestOutcome {
                    outcomeCard(outcome)
                }
                if !watcher.recentQuarantinedApps.isEmpty {
                    quarantinedAppsList
                }
            }
            .padding(32)
            .frame(maxWidth: 900, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { HousekeepingBackdrop(style: style) }
        .onAppear {
            watcher.refreshQuarantinedList()
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.shield")
                    .zoomSystemFont(size: 24)
                    .foregroundStyle(style.accent)
                Text("Open a Downloaded App")
                    .font(style.titleFont)
            }
            Text("Drop an app here to remove the download flag macOS puts on files that arrive from the internet. That flag is the only reason it asks. Nothing else about the app is touched: its signature, permissions and contents stay exactly as the developer shipped them.")
                .font(style.bodyFont)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var menuBarWatcherCard: some View {
        HStack(spacing: 14) {
            IconChip(systemImage: "bell.badge.fill", tint: style.accent, size: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text("Menu Bar Gatekeeper Helper")
                    .font(style.labelFont)
                Text("When macOS blocks a downloaded app you try to open, Housekeeper badges the menu bar icon and pops up a 1-click Approve & Open button.")
                    .font(style.smallFont)
                    .foregroundStyle(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 10)
            Toggle("Auto-popup", isOn: $autoPopupBlockedApps)
                .toggleStyle(.switch)
                .labelsHidden()
                .help("Automatically pop up the menu bar approval banner when macOS blocks a downloaded app")
        }
        .padding(16)
        .housekeepingCard(cornerRadius: 18, highlighted: autoPopupBlockedApps)
    }

    // MARK: - Drop Zone

    private var dropZone: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(
                    isTargetedForDrop ? style.accent : style.border,
                    style: StrokeStyle(lineWidth: isTargetedForDrop ? 2.5 : 1.5, dash: [8])
                )
                .background(
                    RoundedRectangle(cornerRadius: 16)
                        .fill(isTargetedForDrop ? style.accent.opacity(0.08) : style.rowBackground)
                )

            VStack(spacing: 10) {
                Image(systemName: isTargetedForDrop ? "arrow.down.app.fill" : "square.and.arrow.down")
                    .zoomSystemFont(size: 36)
                    .foregroundStyle(isTargetedForDrop ? style.accent : .secondary)

                Text(isTargetedForDrop ? "Release to clear its download flag" : "Drag an app here")
                    .zoomSystemFont(size: 15, weight: .semibold)

                Text(engine.isWorking ? "Clearing the flag…" : "or choose one from disk")
                    .zoomSystemFont(size: 12)
                    .foregroundStyle(.secondary)

                ThemeButton(
                    title: "Choose App…",
                    systemImage: "folder",
                    isPrimary: true,
                    isEnabled: !engine.isWorking
                ) {
                    chooseApp()
                }
                .padding(.top, 4)
            }
            .padding(32)
        }
        .frame(maxWidth: .infinity, minHeight: 200)
        .onDrop(of: [.fileURL], isTargeted: $isTargetedForDrop) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.pathExtension.lowercased() == "app" else { return }
                Task { @MainActor in
                    lastURL = url
                    await engine.clearDownloadFlag(url: url)
                }
            }
            return true
        }
    }

    // MARK: - Outcome

    private func outcomeCard(_ outcome: AppRepairOutcome) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: outcome.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .zoomSystemFont(size: 22)
                .foregroundStyle(outcome.succeeded ? Color.green : Color.orange)

            VStack(alignment: .leading, spacing: 5) {
                Text(outcome.succeeded ? "\(outcome.appName) is ready to open" : "\(outcome.appName) needs a look")
                    .zoomSystemFont(size: 14, weight: .semibold)
                Text(outcome.message)
                    .zoomSystemFont(size: 12)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                if outcome.succeeded, FileManager.default.fileExists(atPath: outcome.url.path) {
                    ThemeButton(title: "Open App", systemImage: "arrow.up.forward.app", isPrimary: true) {
                        let config = NSWorkspace.OpenConfiguration()
                        config.activates = true
                        NSWorkspace.shared.openApplication(at: outcome.url, configuration: config)
                    }
                }

                ThemeButton(
                    title: "Privacy & Security",
                    systemImage: "gearshape",
                    isPrimary: !outcome.succeeded
                ) {
                    watcher.openPrivacySettings()
                }

                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([outcome.url])
                } label: {
                    Image(systemName: "folder")
                        .frame(minWidth: 28, minHeight: 28)
                }
                .buttonStyle(.plain)
                .help("Show the app in Finder")
                .disabled(!FileManager.default.fileExists(atPath: outcome.url.path))
            }
        }
        .padding(16)
        .housekeepingCard(cornerRadius: 18)
    }

    private var quarantinedAppsList: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Apps With Unapproved Download Flag (\(watcher.recentQuarantinedApps.count))")
                    .font(style.labelFont)
                    .foregroundStyle(style.secondaryText)
                Spacer()
                ThemeButton(title: "Refresh", systemImage: "arrow.clockwise") {
                    watcher.refreshQuarantinedList()
                }
            }

            VStack(spacing: 0) {
                ForEach(Array(watcher.recentQuarantinedApps.enumerated()), id: \.element.id) { idx, candidate in
                    if idx > 0 { Divider().opacity(0.45) }
                    HStack(spacing: 12) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: candidate.path))
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 30, height: 30)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(candidate.name)
                                .font(style.labelFont)
                                .foregroundStyle(style.text)
                            Text(candidate.folderLabel + (candidate.sourceApp.map { " · via \($0)" } ?? ""))
                                .font(style.smallFont)
                                .foregroundStyle(style.secondaryText)
                        }

                        Spacer(minLength: 8)

                        ThemeButton(
                            title: watcher.isApproving ? "Approving…" : "Approve & Open",
                            systemImage: "checkmark.shield.fill",
                            isPrimary: true,
                            isEnabled: !watcher.isApproving
                        ) {
                            watcher.approveAndOpen(candidate)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }
            .housekeepingCard(cornerRadius: 20)
        }
    }

    // MARK: - Picker

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.title = "Choose a downloaded app"
        panel.prompt = "Clear Download Flag"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.applicationBundle]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        lastURL = url
        Task { await engine.clearDownloadFlag(url: url) }
    }
}
