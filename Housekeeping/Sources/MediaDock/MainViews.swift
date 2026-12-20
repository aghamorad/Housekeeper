import SwiftUI

struct DownloadView: View {
    @Environment(\.mediaDockSkin) private var skin
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let missingSummary = missingToolsSummary {
                    RetroPanel(title: "Setup Required · \(HardwareProfile.displayLabel)") {
                        HStack(alignment: .center, spacing: 10) {
                            StatusLight(color: skin.amber)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Missing \(missingSummary) for this \(HardwareProfile.kind) Mac.")
                                    .font(skin.font(11, weight: .bold))
                                Text(model.resolvedExecutablePath(for: .homebrew) != nil
                                     ? "Click Install Missing Tools to install what’s needed right inside Media Studio, with full command preview before anything runs."
                                     : "Homebrew is not installed yet. Click Complete Setup in Terminal to install Homebrew and every media tool in one step.")
                                    .font(skin.font(10))
                                    .foregroundStyle(skin.ink.opacity(0.72))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            Button(model.resolvedExecutablePath(for: .homebrew) != nil ? "Install Missing Tools" : "Complete Setup in Terminal") {
                                model.requestInstallMissing(for: model.effectiveSource)
                            }
                            .buttonStyle(MediaDockButtonStyle(prominent: true))
                            .disabled(model.runner.isRunning)
                            Button("Setup") { model.section = .setup }
                                .buttonStyle(MediaDockButtonStyle())
                        }
                    }
                }

                RetroPanel(title: "Link & source") {
                    RetroTextField(placeholder: "Paste a YouTube, Spotify, or Apple Music URL", text: $model.urlText)
                    HStack(spacing: 10) {
                        Picker("Source", selection: $model.sourceChoice) {
                            ForEach(SourceChoice.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        Text(model.detectedSourceText)
                            .zoomSystemFont(size: 10, weight: .medium, design: .monospaced)
                            .foregroundStyle(detectionColor)
                            .frame(minWidth: 220, alignment: .trailing)
                    }
                }

                if let source = model.effectiveSource {
                    formatPanel(for: source)
                    optionsPanel(for: source)
                    destinationPanel(for: source)
                }

                RetroPanel(title: "Exact command preview") {
                    Text(model.commandPreview)
                        .zoomSystemFont(size: 11, design: .monospaced)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .insetBorder()
                    HStack {
                        Text("The app launches this executable with these arguments; it does not hide a second command.")
                            .font(skin.font(10))
                            .foregroundStyle(skin.ink.opacity(0.7))
                        Spacer()
                        Button("Copy") { model.copy(model.commandPreview) }
                            .buttonStyle(MediaDockButtonStyle())
                    }
                }

                HStack {
                    Text("Use only for media you are permitted to download. Service terms can change independently of this app.")
                        .font(skin.font(10))
                        .foregroundStyle(skin.ink.opacity(0.68))
                    Spacer()
                    Button("Download") { model.startDownload() }
                        .buttonStyle(MediaDockButtonStyle(prominent: true))
                        .disabled(!model.canStartDownload)
                }
            }
            .padding(14)
        }
        .background(skin.desktop)
    }

    @ViewBuilder
    private func formatPanel(for source: MediaSource) -> some View {
        RetroPanel(title: "Format & quality") {
            switch source {
            case .youtube:
                PropertyRow(label: "Media") {
                    Picker("Media", selection: $model.mediaKind) {
                        ForEach(MediaKind.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 220)
                }
                if model.mediaKind == .video {
                    PropertyRow(label: "Container") {
                        Picker("Container", selection: $model.videoContainer) {
                            ForEach(VideoContainer.allCases) { Text($0.label).tag($0) }
                        }.labelsHidden().frame(width: 170)
                    }
                    PropertyRow(label: "Resolution") {
                        Picker("Resolution", selection: $model.videoQuality) {
                            ForEach(VideoQuality.allCases) { Text($0.rawValue).tag($0) }
                        }.labelsHidden().frame(width: 210)
                    }
                } else {
                    audioRows
                }
            case .spotify:
                audioRows
                Text("SpotDL's quality control may transcode a lower-bitrate source; selecting a larger bitrate cannot create missing detail.")
                    .font(skin.font(10))
                    .foregroundStyle(skin.ink.opacity(0.68))
            case .appleMusic:
                PropertyRow(label: "Songs") {
                    Text("AAC Web · up to 256 kbps")
                    Text("No wrapper or local decryption component is configured.")
                        .foregroundStyle(skin.ink.opacity(0.62))
                }
                PropertyRow(label: "Music videos") {
                    Picker("Resolution", selection: $model.videoQuality) {
                        ForEach(VideoQuality.allCases) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().frame(width: 210)
                    Text("MP4")
                }
            }
        }
    }

    private var audioRows: some View {
        Group {
            PropertyRow(label: "Audio format") {
                Picker("Audio format", selection: $model.audioFormat) {
                    ForEach(AudioFormat.allCases) { Text($0.label).tag($0) }
                }.labelsHidden().frame(width: 170)
            }
            PropertyRow(label: "Quality") {
                Picker("Quality", selection: $model.audioQuality) {
                    ForEach(AudioQuality.allCases) { Text($0.rawValue).tag($0) }
                }.labelsHidden().frame(width: 210)
            }
        }
    }

    @ViewBuilder
    private func optionsPanel(for source: MediaSource) -> some View {
        RetroPanel(title: "Handling & extras") {
            Toggle(source == .appleMusic ? "Treat collections and artist links as batches" : "Download playlists / collections", isOn: $model.playlistMode)
                .toggleStyle(.checkbox)
            Toggle(source == .appleMusic ? "Keep a download database" : "Skip items recorded in the archive", isOn: $model.useArchive)
                .toggleStyle(.checkbox)

            ThinRule()

            switch source {
            case .youtube:
                Toggle("Embed metadata", isOn: $model.includeMetadata).toggleStyle(.checkbox)
                Toggle("Embed artwork / thumbnail", isOn: $model.includeArtwork).toggleStyle(.checkbox)
                if model.mediaKind == .video {
                    Toggle("Write and embed subtitles", isOn: $model.includeSubtitles).toggleStyle(.checkbox)
                    if model.includeSubtitles {
                        PropertyRow(label: "Subtitle codes") {
                            RetroTextField(placeholder: "en.*,en", text: $model.subtitleLanguages)
                                .frame(width: 220)
                            Text("yt-dlp language pattern")
                                .foregroundStyle(skin.ink.opacity(0.6))
                        }
                    }
                }
                Toggle("Use browser sign-in cookies", isOn: $model.useYouTubeCookies).toggleStyle(.checkbox)
                if model.useYouTubeCookies {
                    BrowserCookieControls()
                }
            case .spotify:
                Text("SpotDL writes Spotify metadata and cover art as part of its matching workflow.")
                    .font(skin.font(11))
                Toggle("Generate synced LRC lyrics when available", isOn: $model.includeLyrics).toggleStyle(.checkbox)
            case .appleMusic:
                Toggle("Embed metadata tags", isOn: $model.includeMetadata).toggleStyle(.checkbox)
                Toggle("Also save cover artwork as a separate file", isOn: $model.includeArtwork).toggleStyle(.checkbox)
                Toggle("Download synced lyrics as LRC", isOn: $model.includeLyrics).toggleStyle(.checkbox)
                HStack {
                    StatusLight(color: model.appleCookiesPath.isEmpty ? skin.amber : skin.green)
                    Text(model.appleCookiesPath.isEmpty ? "Cookie file not selected" : "Cookie-file path selected")
                        .zoomSystemFont(size: 10, weight: .semibold, design: .monospaced)
                    Button("Cookie help") { model.section = .cookies }
                        .buttonStyle(MediaDockButtonStyle())
                }
            }
        }
    }

    private func destinationPanel(for source: MediaSource) -> some View {
        RetroPanel(title: "Destination") {
            HStack(spacing: 8) {
                Text(model.outputFolder(for: source))
                    .zoomSystemFont(size: 11, design: .monospaced)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .insetBorder()
                Button("Choose…") { model.chooseOutputFolder(for: source) }
                    .buttonStyle(MediaDockButtonStyle())
                Button("Reveal") { model.revealOutputFolder() }
                    .buttonStyle(MediaDockButtonStyle())
            }
            Text("Default: ~/Downloads/\(source.folderName). Existing files are preserved unless the underlying tool documents otherwise.")
                .font(skin.font(10))
                .foregroundStyle(skin.ink.opacity(0.66))
        }
    }

    private var missingToolsSummary: String? {
        guard !model.isScanning else { return nil }
        let missing = model.missingRequiredDependencies(for: model.effectiveSource).map(\.title)
        return missing.isEmpty ? nil : missing.joined(separator: ", ")
    }

    private var detectionColor: Color {
        if model.sourceChoice != .automatic { return skin.ink.opacity(0.72) }
        return MediaSource.detect(from: model.urlText) == nil && !model.urlText.isEmpty ? skin.red : skin.ink.opacity(0.72)
    }
}

/// Shared Browser + Profile selector with live macOS permission feedback.
/// Reads ONLY profile display names from `Local State` — never opens, logs, or exports cookie contents.
struct BrowserCookieControls: View {
    @Environment(\.mediaDockSkin) private var skin
    @EnvironmentObject private var model: AppModel
    var showCookieHelpButton: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PropertyRow(label: "Browser") {
                Picker("Browser", selection: $model.browserChoice) {
                    ForEach(BrowserChoice.allCases) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                .frame(width: 180)

                Button("Recheck") { model.refreshBrowserAccess() }
                    .buttonStyle(MediaDockButtonStyle())

                if showCookieHelpButton {
                    Button("Cookie help") { model.section = .cookies }
                        .buttonStyle(MediaDockButtonStyle())
                }
            }

            if model.browserChoice.supportsNamedProfiles && !model.availableBrowserProfiles.isEmpty {
                PropertyRow(label: "Profile") {
                    Picker("Profile", selection: $model.browserProfileDirectory) {
                        if !model.browserProfileDirectory.isEmpty
                            && !model.availableBrowserProfiles.contains(where: { $0.directoryName == model.browserProfileDirectory }) {
                            Text("Missing: \(model.browserProfileDirectory)").tag(model.browserProfileDirectory)
                        }
                        ForEach(model.availableBrowserProfiles) { profile in
                            Text(profile.pickerLabel).tag(profile.directoryName)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 260)
                }
            }

            if let access = model.browserAccessState {
                HStack(alignment: .center, spacing: 8) {
                    StatusLight(color: statusLightColor(for: access))
                    Text(access.shortStatus)
                        .zoomSystemFont(size: 10, weight: .semibold, design: .monospaced)
                        .foregroundStyle(statusTextColor(for: access))
                    Spacer(minLength: 6)
                    if case .permissionDenied = access {
                        Button("Open Full Disk Access") { model.openFullDiskAccessSettings() }
                            .buttonStyle(MediaDockButtonStyle(prominent: true))
                        Button("Show App in Finder") { model.revealCurrentAppInFinder() }
                            .buttonStyle(MediaDockButtonStyle())
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    private func statusLightColor(for access: BrowserAccessState) -> Color {
        switch access {
        case .ready: return skin.green
        case .permissionDenied: return skin.red
        case .notInstalled, .noProfilesFound: return skin.amber
        }
    }

    private func statusTextColor(for access: BrowserAccessState) -> Color {
        switch access {
        case .ready: return skin.ink.opacity(0.8)
        case .permissionDenied: return skin.red
        case .notInstalled, .noProfilesFound: return skin.amber
        }
    }
}

struct SetupView: View {
    @Environment(\.mediaDockSkin) private var skin
    @EnvironmentObject private var model: AppModel

    private let homebrewInstallCommand = #"/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)""#

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                RetroPanel(title: "Detected Mac · \(HardwareProfile.displayLabel)") {
                    HStack(alignment: .top, spacing: 10) {
                        StatusLight(color: model.missingDependencies.isEmpty && !model.dependencies.isEmpty ? skin.green : skin.amber)
                            .padding(.top, 3)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(HardwareProfile.isIntel
                                 ? "Intel Mac detected automatically. MediaDock searches /usr/local/bin first, skips Apple-Silicon-only binaries, and uses Housekeeper's built-in universal FFmpeg out of the box."
                                 : "Apple Silicon Mac detected automatically. MediaDock searches /opt/homebrew/bin first and falls back to /usr/local/bin and Housekeeper's built-in universal FFmpeg.")
                                .font(skin.font(11))
                                .fixedSize(horizontal: false, vertical: true)
                            Text("Homebrew folder for this Mac: \(HardwareProfile.preferredHomebrewPrefix)/bin")
                                .zoomSystemFont(size: 10, weight: .semibold, design: .monospaced)
                                .foregroundStyle(skin.ink.opacity(0.75))
                        }
                        Spacer()
                    }

                    if HardwareProfile.isIntel || !model.missingDependencies.isEmpty {
                        ThinRule()
                        Text(model.resolvedExecutablePath(for: .homebrew) == nil
                             ? "Complete Setup (Homebrew needs your Mac password in Terminal)"
                             : "Quick One-Click Setup")
                            .font(skin.font(11, weight: .bold))
                        if model.resolvedExecutablePath(for: .homebrew) == nil {
                            StepLine(number: 1, text: "If macOS has never installed command-line tools on this Mac, run: xcode-select --install")
                            StepLine(number: 2, text: "Click Complete Setup in Terminal below. It installs Homebrew (if missing), yt-dlp, Deno, FFmpeg, Gamdl, and SpotDL (no pipx needed).")
                            StepLine(number: 3, text: "When Terminal finishes, switch back here — Media Studio rescans automatically.")
                        }

                        HStack(spacing: 8) {
                            if model.resolvedExecutablePath(for: .homebrew) != nil && !model.missingDependencies.isEmpty {
                                Button("Install All Missing (\(model.missingDependencies.count))") {
                                    model.requestInstallMissing()
                                }
                                .buttonStyle(MediaDockButtonStyle(prominent: true))
                                .disabled(model.isScanning || model.runner.isRunning)
                            }
                            if model.resolvedExecutablePath(for: .homebrew) == nil {
                                Button("Install Homebrew in Terminal") {
                                    model.openCommandInTerminal(homebrewInstallCommand)
                                }
                                .buttonStyle(MediaDockButtonStyle())
                            }
                            Button("Run All-in-One Setup in Terminal") {
                                model.openCommandInTerminal(HardwareProfile.mediaDockQuickSetupCommand)
                            }
                            .buttonStyle(MediaDockButtonStyle(prominent: model.resolvedExecutablePath(for: .homebrew) == nil))
                            Button("Copy Setup Command") {
                                model.copy(HardwareProfile.mediaDockQuickSetupCommand)
                            }
                            .buttonStyle(MediaDockButtonStyle())
                            Spacer()
                        }
                    }
                }

                RetroPanel(title: "Setup controls") {
                    HStack {
                        Text("MediaDock checks \(HardwareProfile.preferredHomebrewPrefix)/bin, its private SpotDL environment, ~/.local/bin, ~/.deno/bin, and bundled universal paths (no pipx required).")
                            .font(skin.font(11))
                        Spacer()
                        Button("Rescan") { model.refreshDependencies() }
                            .buttonStyle(MediaDockButtonStyle())
                            .disabled(model.isScanning || model.runner.isRunning)
                        if !model.missingDependencies.isEmpty && model.resolvedExecutablePath(for: .homebrew) != nil {
                            Button("Install Missing") { model.requestInstallMissing() }
                                .buttonStyle(MediaDockButtonStyle(prominent: true))
                                .disabled(model.isScanning || model.runner.isRunning)
                        }
                        Button("Update All") { model.requestUpdateAll() }
                            .buttonStyle(MediaDockButtonStyle(prominent: model.missingDependencies.isEmpty))
                            .disabled(model.isScanning || model.runner.isRunning)
                    }
                    Text("Update All touches only MediaDock dependencies confirmed as Homebrew-, uv-, App Venv-, or legacy pipx-managed. You review every command first.")
                        .font(skin.font(10))
                        .foregroundStyle(skin.ink.opacity(0.68))
                }

                VStack(spacing: 7) {
                    ForEach(DependencyID.allCases) { dependencyID in
                        DependencyRow(dependencyID: dependencyID)
                    }
                }
            }
            .padding(14)
        }
        .background(skin.desktop)
    }
}

private struct DependencyRow: View {
    @Environment(\.mediaDockSkin) private var skin
    @EnvironmentObject private var model: AppModel
    let dependencyID: DependencyID

    var status: DependencyStatus? { model.dependency(dependencyID) }

    var body: some View {
        HStack(spacing: 12) {
            StatusLight(color: lightColor)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(dependencyID.title)
                        .font(skin.font(13, weight: .bold))
                    if let status, status.isInstalled {
                        Text(status.manager.rawValue.uppercased())
                            .zoomSystemFont(size: 8, weight: .bold, design: .monospaced)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .overlay(Rectangle().stroke(skin.midEdge, lineWidth: 1))
                    }
                }
                Text(dependencyID.purpose)
                    .font(skin.font(10))
                    .foregroundStyle(skin.ink.opacity(0.67))
            }
            .frame(width: 330, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(statusText)
                    .zoomSystemFont(size: 10, weight: .semibold, design: .monospaced)
                    .lineLimit(1)
                Text(status?.path ?? "Not on the MediaDock search path")
                    .zoomSystemFont(size: 9, design: .monospaced)
                    .foregroundStyle(skin.ink.opacity(0.58))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            if status?.isInstalled != true {
                Button("Install…") { model.requestInstall(dependencyID) }
                    .buttonStyle(MediaDockButtonStyle())
                    .disabled(model.runner.isRunning || model.isScanning || installBlocked)
            } else if status?.manager == .bundled {
                Text("BUNDLED")
                    .zoomSystemFont(size: 9, weight: .bold, design: .monospaced)
                    .foregroundStyle(skin.green)
            } else if status?.manager == .external {
                Text("UPDATE MANUALLY")
                    .zoomSystemFont(size: 9, weight: .bold, design: .monospaced)
                    .foregroundStyle(skin.amber)
            } else {
                Text("MANAGED")
                    .zoomSystemFont(size: 9, weight: .bold, design: .monospaced)
                    .foregroundStyle(skin.green)
            }
        }
        .padding(12)
        .raisedBorder()
    }

    private var statusText: String {
        guard let status else { return model.isScanning ? "Checking…" : "Not scanned" }
        return status.version ?? (status.isInstalled ? "Installed" : "Missing")
    }

    private var lightColor: Color {
        guard let status else { return skin.amber }
        return status.isInstalled ? skin.green : skin.red
    }

    private var installBlocked: Bool {
        if dependencyID == .homebrew { return false }
        if dependencyID.installsViaPythonEnv {
            return RuntimeEnvironment.locate("uv") == nil
                && RuntimeEnvironment.locate("python3") == nil
                && model.resolvedExecutablePath(for: .homebrew) == nil
        }
        return model.resolvedExecutablePath(for: .homebrew) == nil
    }
}

struct CookiesView: View {
    @Environment(\.mediaDockSkin) private var skin
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                RetroPanel(title: "YouTube · browser sign-in & profile") {
                    Text("yt-dlp reads cookies directly from your selected browser and profile at run time. MediaDock never copies, logs, or exports your cookie contents, and never silently switches profiles.")
                        .font(skin.font(11))
                        .fixedSize(horizontal: false, vertical: true)
                    Toggle("Use browser cookies for YouTube downloads", isOn: $model.useYouTubeCookies)
                        .toggleStyle(.checkbox)

                    BrowserCookieControls(showCookieHelpButton: false)

                    Text("If macOS reports “blocked” for Chrome or Safari, grant Full Disk Access to this app in System Settings → Privacy & Security → Full Disk Access and reopen the app. macOS may also ask once for Keychain access to “Chrome Safe Storage”.")
                        .font(skin.font(10))
                        .foregroundStyle(skin.ink.opacity(0.68))
                        .fixedSize(horizontal: false, vertical: true)
                }

                RetroPanel(title: "Apple Music · cookies.txt") {
                    StepLine(number: 1, text: "Open music.apple.com in a browser and sign in to the Apple Music subscription you intend to use.")
                    StepLine(number: 2, text: "Export only after you are signed in. Gamdl requires Netscape/Mozilla cookie-file format; use the export method linked in Gamdl's own instructions.")
                    StepLine(number: 3, text: "Choose the resulting cookies.txt here. MediaDock remembers the path but never reads, copies, previews, uploads, or logs its contents.")

                    HStack {
                        Button("Open Apple Music") { model.openWebPage("https://music.apple.com") }
                            .buttonStyle(MediaDockButtonStyle())
                        Button("Open Gamdl instructions") { model.openWebPage("https://github.com/glomatico/gamdl#-prerequisites") }
                            .buttonStyle(MediaDockButtonStyle())
                        Spacer()
                    }

                    HStack(spacing: 8) {
                        StatusLight(color: model.appleCookiesPath.isEmpty ? skin.amber : skin.green)
                        Text(model.appleCookiesPath.isEmpty ? "No file selected" : model.appleCookiesPath)
                            .zoomSystemFont(size: 10, design: .monospaced)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .insetBorder()
                        Button("Choose…") { model.chooseAppleCookies() }
                            .buttonStyle(MediaDockButtonStyle(prominent: true))
                        Button("Forget path") { model.appleCookiesPath = "" }
                            .buttonStyle(MediaDockButtonStyle())
                            .disabled(model.appleCookiesPath.isEmpty)
                    }

                    Text("Treat cookies.txt like a password. Store it privately, never paste it into a chat or log, and delete it when no longer needed. Signing out of Apple Music invalidates the session but may also require a fresh export later.")
                        .font(skin.font(10))
                        .foregroundStyle(skin.red)
                        .fixedSize(horizontal: false, vertical: true)
                }

                RetroPanel(title: "What the app stores") {
                    PrivacyRow(item: "Stored", detail: "Cookie-file path, selected browser and profile folder name, output folders, and download-option preferences.")
                    PrivacyRow(item: "Not stored", detail: "Cookie contents, Apple or Google passwords, emails, tokens copied from logs, or a private command history file.")
                    PrivacyRow(item: "Visible", detail: "The exact command line, which shows the browser/profile name or cookie-file path but never the cookie contents.")
                }
            }
            .padding(14)
        }
        .background(skin.desktop)
    }
}

private struct StepLine: View {
    @Environment(\.mediaDockSkin) private var skin
    let number: Int
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .zoomSystemFont(size: 10, weight: .bold, design: .monospaced)
                .frame(width: 20, height: 20)
                .overlay(Rectangle().stroke(skin.darkEdge, lineWidth: 1))
            Text(text).font(skin.font(11)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct PrivacyRow: View {
    @Environment(\.mediaDockSkin) private var skin
    let item: String
    let detail: String
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(item.uppercased())
                .zoomSystemFont(size: 9, weight: .bold, design: .monospaced)
                .frame(width: 78, alignment: .trailing)
            Text(detail).font(skin.font(11)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct TroubleshootingView: View {
    @Environment(\.mediaDockSkin) private var skin
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                TroubleCard(
                    title: "1 · Chrome / Safari cookies blocked by macOS",
                    symptom: "yt-dlp reports “could not find chrome cookies database” or “Operation not permitted” even when Chrome is installed.",
                    recovery: "macOS protects Chrome’s and Safari’s cookie folders from apps without Full Disk Access. Add this app in Privacy & Security → Full Disk Access, reopen the app, then choose the exact Chrome profile where you are signed into YouTube."
                ) {
                    VStack(alignment: .trailing, spacing: 6) {
                        Button("Open Full Disk Access") { model.openFullDiskAccessSettings() }
                            .buttonStyle(MediaDockButtonStyle(prominent: true))
                        Button("Show App in Finder") { model.revealCurrentAppInFinder() }
                            .buttonStyle(MediaDockButtonStyle())
                    }
                }

                TroubleCard(
                    title: "2 · YouTube asks for sign-in",
                    symptom: "“Sign in to confirm you're not a bot,” age restriction, or members-only rejection.",
                    recovery: "YouTube challenges unsigned downloads on VPNs and shared networks. Enable browser cookies, pick the exact Chrome (or other browser) profile signed into YouTube, and try once. If Safari cookies expired, refresh youtube.com in Safari or use Chrome."
                ) {
                    Button("Cookie settings") { model.section = .cookies }
                        .buttonStyle(MediaDockButtonStyle())
                }

                TroubleCard(
                    title: "3 · Update or install missing tools",
                    symptom: "Extraction failures, HTTP 403, missing yt-dlp/Deno/FFmpeg, or behavior that changed suddenly.",
                    recovery: "Open Setup, rescan, and run Install Missing or Update All. yt-dlp, Deno, SpotDL, and Gamdl change often."
                ) {
                    Button("Open Setup") { model.section = .setup }
                        .buttonStyle(MediaDockButtonStyle())
                }

                TroubleCard(
                    title: "4 · Apple Music cookie or token rejected",
                    symptom: "Gamdl reports missing media-user-token, unauthorized, subscription, storefront, or cookie errors.",
                    recovery: "Sign in again at music.apple.com, create a fresh Netscape-format cookie export, choose the new file, then retry. Never paste cookie contents into the activity log."
                ) {
                    Button("Cookie settings") { model.section = .cookies }
                        .buttonStyle(MediaDockButtonStyle())
                }

                TroubleCard(
                    title: "5 · Read timeout or network failures",
                    symptom: "ReadTimeout, TLS/DNS failures, repeated fragment retries, or progress that stays at zero.",
                    recovery: "Stop cleanly, confirm the link opens in your browser, switch VPN route if needed, and retry once. Partial files are left for inspection rather than silently removed."
                )

                RetroPanel(title: "Diagnostic summary") {
                    Text("This report contains tool versions, executable paths, and browser access status—never cookie contents or pasted URLs.")
                        .font(skin.font(11))
                    Text(model.diagnosticSummary())
                        .zoomSystemFont(size: 10, design: .monospaced)
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .insetBorder()
                    HStack {
                        Button("Rescan") { model.refreshDependencies() }
                            .buttonStyle(MediaDockButtonStyle())
                        Button("Copy summary") { model.copy(model.diagnosticSummary()) }
                            .buttonStyle(MediaDockButtonStyle(prominent: true))
                        Spacer()
                    }
                }
            }
            .padding(14)
        }
        .background(skin.desktop)
    }
}

private struct TroubleCard<Action: View>: View {
    @Environment(\.mediaDockSkin) private var skin
    let title: String
    let symptom: String
    let recovery: String
    @ViewBuilder var action: () -> Action

    init(title: String, symptom: String, recovery: String, @ViewBuilder action: @escaping () -> Action = { EmptyView() }) {
        self.title = title
        self.symptom = symptom
        self.recovery = recovery
        self.action = action
    }

    var body: some View {
        RetroPanel(title: title) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(symptom)
                        .font(skin.font(11, weight: .semibold))
                    Text(recovery)
                        .font(skin.font(11))
                        .foregroundStyle(skin.ink.opacity(0.72))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                action()
            }
        }
    }
}
