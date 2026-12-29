import AppKit
import SwiftUI

struct RootView: View {
    /// The way out. MediaDock 9 is a sheet inside Housekeeping, and a screen that
    /// fills the window must still carry its own way back — there is no sheet
    /// chrome above it to offer one.
    let onBack: () -> Void

    @Environment(\.mediaDockSkin) private var skin
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Group {
            if skin.isRetro {
                retroLayout
            } else {
                modernLayout
            }
        }
        .background(skin.desktop)
        .foregroundStyle(skin.ink)
        .sheet(isPresented: $model.showCommandReview) {
            CommandReviewSheet()
                .environmentObject(model)
        }
        .alert("Media Studio", isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } }
        )) {
            Button("OK") { model.alertMessage = nil }
        } message: {
            Text(model.alertMessage ?? "")
        }
        .task { model.refreshDependencies() }
    }

    private var retroLayout: some View {
        HStack(spacing: 0) {
            Sidebar()
                .frame(width: 178)
            Rectangle().fill(skin.darkEdge).frame(width: 1)
            VStack(spacing: 0) {
                TitleBar(onBack: onBack)
                Rectangle().fill(skin.darkEdge).frame(height: 1)
                sectionContent
                if let diagnosis = model.lastDiagnosis {
                    Rectangle().fill(skin.darkEdge).frame(height: 1)
                    RecoveryBanner(diagnosis: diagnosis)
                }
                Rectangle().fill(skin.darkEdge).frame(height: 1)
                ActivityConsole()
                    .frame(height: 224)
            }
        }
    }

    private var modernLayout: some View {
        VStack(spacing: 0) {
            modernHeader
            Divider()
            sectionContent
            if let diagnosis = model.lastDiagnosis {
                Divider()
                RecoveryBanner(diagnosis: diagnosis)
            }
            Divider()
            ActivityConsole()
                .frame(height: 200)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var sectionContent: some View {
        Group {
            switch model.section {
            case .download: DownloadView()
            case .setup: SetupView()
            case .cookies: CookiesView()
            case .troubleshooting: TroubleshootingView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var modernHeader: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: "play.rectangle.fill")
                .zoomSystemFont(size: 20, weight: .semibold)
                .foregroundStyle(HousekeepingInk.redLifted)
                .frame(width: 38, height: 38)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(HousekeepingInk.red.opacity(0.18))
                )

            VStack(alignment: .leading, spacing: 2) {
                Text("Media Studio")
                    .zoomSystemFont(size: 18, weight: .bold)
                Text("Download videos, music, and streams with inspectable commands.")
                    .zoomSystemFont(size: 11)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Picker("", selection: $model.section) {
                ForEach(AppSection.allCases) { sec in
                    Text(sec.rawValue).tag(sec)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 360)

            HStack(spacing: 6) {
                StatusLight(color: model.runner.isRunning ? skin.cyan : skin.green)
                Text(model.runner.isRunning ? "WORKING" : "READY")
                    .zoomSystemFont(size: 10, weight: .bold, design: .monospaced)
                    .foregroundStyle(model.runner.isRunning ? skin.cyan : skin.green)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

struct RecoveryBanner: View {
    let diagnosis: MediaDockErrorDiagnosis
    @Environment(\.mediaDockSkin) private var skin
    @EnvironmentObject private var model: AppModel
    @State private var showsFullDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                StatusLight(color: accentColor)
                Text(diagnosis.category.badge)
                    .zoomSystemFont(size: 9, weight: .bold, design: .monospaced)
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .overlay(Rectangle().stroke(accentColor.opacity(0.65), lineWidth: 1))
                Text(diagnosis.headline)
                    .font(skin.font(12, weight: .bold))
                    .lineLimit(2)
                Spacer()
                Button("Full details") { showsFullDetails = true }
                    .buttonStyle(MediaDockButtonStyle())
                Button("Dismiss") { model.lastDiagnosis = nil }
                    .buttonStyle(MediaDockButtonStyle())
            }

            // External diagnostics can be arbitrarily long. Show an honest
            // bounded preview and make the complete text available on demand.
            VStack(alignment: .leading, spacing: 8) {
                Text(diagnosis.explanation)
                    .font(skin.font(11))
                    .foregroundStyle(skin.ink.opacity(0.86))
                    .lineLimit(4)
                Text("Next step: \(diagnosis.nextStep)")
                    .font(skin.font(10.5, weight: .medium))
                    .foregroundStyle(skin.ink.opacity(0.74))
                    .lineLimit(3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)

            if !diagnosis.actions.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { recoveryActions }
                    VStack(alignment: .leading, spacing: 6) { recoveryActions }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(skin.paper)
        .sheet(isPresented: $showsFullDetails) {
            VStack(alignment: .leading, spacing: 12) {
                Text(diagnosis.headline).font(skin.font(14, weight: .bold))
                ScrollView {
                    details
                }
                HStack {
                    Spacer()
                    Button("Done") { showsFullDetails = false }
                        .buttonStyle(MediaDockButtonStyle())
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .frame(width: 580, height: 380)
            .foregroundStyle(skin.ink)
            .background(skin.desktop)
            .environment(\.mediaDockSkin, skin)
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(diagnosis.explanation)
                .font(skin.font(11))
                .foregroundStyle(skin.ink.opacity(0.86))
                .fixedSize(horizontal: false, vertical: true)
            Text("Next step: \(diagnosis.nextStep)")
                .font(skin.font(10.5, weight: .medium))
                .foregroundStyle(skin.ink.opacity(0.74))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    private var recoveryActions: some View {
        ForEach(diagnosis.actions) { action in
            Button(action.label) {
                model.performRecoveryAction(action)
            }
            .buttonStyle(MediaDockButtonStyle(prominent: action.isProminent))
            .disabled(model.runner.isRunning)
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private var accentColor: Color {
        switch diagnosis.category {
        case .missingTool, .youtubeSignInRequired, .browserCookiesExpired:
            return skin.amber
        case .browserPermissionDenied, .browserProfileMissing, .browserKeychainOrLock, .networkFailure, .appleMusicAuthFailure, .serviceDeclined, .commandFailed:
            return skin.red
        }
    }
}

private struct Sidebar: View {
    @Environment(\.mediaDockSkin) private var skin
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                // A glyph rather than `applicationIconImage`: this screen runs
                // inside Housekeeping now, and that call would draw the house's
                // icon over a dock that is not it.
                Group {
                    if skin.isRetro {
                        Image(systemName: "play.rectangle.fill")
                            .zoomSystemFont(size: 32, weight: .bold)
                            .foregroundStyle(skin.ink)
                            .frame(width: 64, height: 64)
                            .background(skin.paper)
                            .overlay(Rectangle().stroke(skin.darkEdge, lineWidth: 1))
                    } else {
                        Image(systemName: "play.rectangle.fill")
                            .zoomSystemFont(size: 26, weight: .semibold)
                            .foregroundStyle(HousekeepingInk.redLifted)
                            .frame(width: 56, height: 56)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(HousekeepingInk.red.opacity(0.20))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(skin.darkEdge, lineWidth: 1)
                            )
                    }
                }
                Text("MEDIADOCK 9")
                    .font(skin.font(13, weight: .black))
                    .tracking(0.8)
            }
            .padding(.top, 18)
            .padding(.bottom, 20)

            ForEach(AppSection.allCases) { section in
                Button {
                    model.section = section
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: section.symbol)
                            .frame(width: 15)
                        Text(section.rawValue)
                        Spacer()
                        if model.section == section {
                            Rectangle().fill(skin.ink).frame(width: 5, height: 5)
                        }
                    }
                    .font(skin.font(12, weight: model.section == section ? .bold : .regular))
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .contentShape(Rectangle())
                    .background(model.section == section ? skin.selection : Color.clear)
                }
                .buttonStyle(.plain)
                .foregroundStyle(skin.ink)
                Rectangle().fill(skin.midEdge.opacity(0.55)).frame(height: 1)
            }
            Spacer()
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    StatusLight(color: model.runner.isRunning ? skin.cyan : skin.green)
                    Text(model.runner.isRunning ? "WORKING" : "READY")
                        .zoomSystemFont(size: 9, weight: .bold, design: .monospaced)
                }
                Text("Commands stay visible.\nNothing installs silently.")
                    .font(skin.font(10))
                    .foregroundStyle(skin.ink.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(skin.chrome)
    }
}

private struct TitleBar: View {
    let onBack: () -> Void

    @Environment(\.mediaDockSkin) private var skin
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onBack) {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left")
                        .zoomSystemFont(size: 10, weight: .bold)
                    Text("Housekeeping")
                        .font(skin.font(11, weight: .semibold))
                }
                .padding(.horizontal, 9)
                .frame(height: 25)
                .background(skin.chrome)
                .overlay(
                    Rectangle().stroke(skin.midEdge, lineWidth: 1)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(skin.ink)
            .help("Close MediaDock 9 and go back to Housekeeping.")
            .accessibilityLabel("Back to Housekeeping")

            VStack(alignment: .leading, spacing: 2) {
                Text(model.section.rawValue)
                    .font(skin.font(16, weight: .bold))
                Text(subtitle)
                    .font(skin.font(10))
                    .foregroundStyle(skin.ink.opacity(0.66))
            }
            Spacer()
            if model.isScanning {
                ProgressView().controlSize(.small)
                Text("CHECKING TOOLS")
                    .zoomSystemFont(size: 9, weight: .bold, design: .monospaced)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
        .background(skin.paper)
    }

    private var subtitle: String {
        switch model.section {
        case .download: return "One link in; a visible command out."
        case .setup: return "Detect, install, and update the tools MediaDock orchestrates."
        case .cookies: return "Account access stays in your browser or in a file you choose."
        case .troubleshooting: return "Start with versions, then isolate permissions, account, and network failures."
        }
    }
}

private struct ActivityConsole: View {
    @Environment(\.mediaDockSkin) private var skin
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                StatusLight(color: lightColor)
                Text(model.runner.currentItem)
                    .zoomSystemFont(size: 10, weight: .semibold, design: .monospaced)
                    .lineLimit(1)
                Spacer()
                if model.runner.isRunning {
                    Button("Stop") { model.runner.stop() }
                        .buttonStyle(MediaDockButtonStyle())
                }
                Button("Copy command") { model.copy(model.runner.activeCommand) }
                    .buttonStyle(MediaDockButtonStyle())
                Button("Export log") { model.exportLog() }
                    .buttonStyle(MediaDockButtonStyle())
                Button("Clear") {
                    model.runner.clear()
                    model.lastDiagnosis = nil
                }
                .buttonStyle(MediaDockButtonStyle())
                .disabled(model.runner.isRunning)
            }
            .padding(.horizontal, 10)
            .frame(height: 38)
            .background(skin.chrome)

            if let progress = model.runner.progress {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(skin.field)
                        Rectangle().fill(skin.cyan).frame(width: geometry.size.width * progress)
                    }
                }
                .frame(height: 4)
            } else {
                Rectangle().fill(skin.midEdge).frame(height: 1)
            }

            LogScroller(entries: model.runner.entries)
        }
        .background(skin.console)
    }

    private var lightColor: Color {
        if model.runner.isRunning { return skin.cyan }
        if let code = model.runner.lastExitCode, code != 0 { return skin.red }
        return skin.green
    }
}

private struct LogScroller: View {
    @Environment(\.mediaDockSkin) private var skin
    let entries: [LogEntry]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    if entries.isEmpty {
                        Text("Activity log is empty. Commands and tool output will appear here.")
                            .foregroundStyle(skin.ink.opacity(0.5))
                    }
                    ForEach(entries) { entry in
                        Text(entry.text)
                            .foregroundStyle(color(for: entry.kind))
                            .textSelection(.enabled)
                            .id(entry.id)
                    }
                }
                .zoomSystemFont(size: 10.5, design: .monospaced)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
            .onChange(of: entries.count) { _ in
                if let last = entries.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
    }

    private func color(for kind: LogKind) -> Color {
        switch kind {
        case .command: return skin.cyan
        case .success: return skin.green
        case .error: return skin.red
        case .info: return skin.amber
        case .output: return skin.ink.opacity(0.86)
        }
    }
}

private struct CommandReviewSheet: View {
    @Environment(\.mediaDockSkin) private var skin
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(model.reviewTitle)
                .font(skin.font(18, weight: .bold))
            Text("These commands can install or update software. Nothing runs until you confirm below.")
                .font(skin.font(12))

            ScrollView {
                VStack(spacing: 10) {
                    ForEach(model.pendingCommands) { command in
                        RetroPanel(title: command.name) {
                            Text(command.displayCommand)
                                .zoomSystemFont(size: 11, design: .monospaced)
                                .textSelection(.enabled)
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .insetBorder()
                            Text(command.explanation)
                                .font(skin.font(11))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            HStack {
                Button("Cancel") {
                    model.pendingCommands = []
                    model.showCommandReview = false
                }
                .buttonStyle(MediaDockButtonStyle())
                Spacer()
                Button("Run shown commands") { model.runReviewedCommands() }
                    .buttonStyle(MediaDockButtonStyle(prominent: true))
            }
        }
        .padding(18)
        .frame(width: 680, height: 520)
        .background(skin.paper)
    }
}
