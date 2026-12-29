import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

@MainActor
final class AppModel: ObservableObject {
    @Published var section: AppSection = .download
    @Published var urlText = ""
    @Published var sourceChoice: SourceChoice {
        didSet { defaults.set(sourceChoice.rawValue, forKey: Keys.sourceChoice) }
    }
    @Published var mediaKind: MediaKind {
        didSet { defaults.set(mediaKind.rawValue, forKey: Keys.mediaKind) }
    }
    @Published var audioFormat: AudioFormat {
        didSet { defaults.set(audioFormat.rawValue, forKey: Keys.audioFormat) }
    }
    @Published var videoContainer: VideoContainer {
        didSet { defaults.set(videoContainer.rawValue, forKey: Keys.videoContainer) }
    }
    @Published var audioQuality: AudioQuality {
        didSet { defaults.set(audioQuality.rawValue, forKey: Keys.audioQuality) }
    }
    @Published var videoQuality: VideoQuality {
        didSet { defaults.set(videoQuality.rawValue, forKey: Keys.videoQuality) }
    }
    @Published var playlistMode: Bool {
        didSet { defaults.set(playlistMode, forKey: Keys.playlistMode) }
    }
    @Published var includeMetadata: Bool {
        didSet { defaults.set(includeMetadata, forKey: Keys.includeMetadata) }
    }
    @Published var includeArtwork: Bool {
        didSet { defaults.set(includeArtwork, forKey: Keys.includeArtwork) }
    }
    @Published var includeSubtitles: Bool {
        didSet { defaults.set(includeSubtitles, forKey: Keys.includeSubtitles) }
    }
    @Published var includeLyrics: Bool {
        didSet { defaults.set(includeLyrics, forKey: Keys.includeLyrics) }
    }
    @Published var useArchive: Bool {
        didSet { defaults.set(useArchive, forKey: Keys.useArchive) }
    }
    @Published var subtitleLanguages: String {
        didSet { defaults.set(subtitleLanguages, forKey: Keys.subtitleLanguages) }
    }
    @Published var useYouTubeCookies: Bool {
        didSet {
            defaults.set(useYouTubeCookies, forKey: Keys.useYouTubeCookies)
            if useYouTubeCookies { refreshBrowserAccess() }
        }
    }
    @Published var browserChoice: BrowserChoice {
        didSet {
            defaults.set(browserChoice.rawValue, forKey: Keys.browserChoice)
            if oldValue != browserChoice {
                browserProfileDirectory = ""
                refreshBrowserAccess()
            }
        }
    }
    @Published var browserProfileDirectory: String {
        didSet { defaults.set(browserProfileDirectory, forKey: Keys.browserProfileDirectory) }
    }
    @Published var appleCookiesPath: String {
        didSet { defaults.set(appleCookiesPath, forKey: Keys.appleCookiesPath) }
    }
    @Published var youtubeFolder: String {
        didSet { defaults.set(youtubeFolder, forKey: Keys.youtubeFolder) }
    }
    @Published var spotifyFolder: String {
        didSet { defaults.set(spotifyFolder, forKey: Keys.spotifyFolder) }
    }
    @Published var appleMusicFolder: String {
        didSet { defaults.set(appleMusicFolder, forKey: Keys.appleMusicFolder) }
    }

    @Published private(set) var dependencies: [DependencyStatus] = []
    @Published private(set) var isScanning = false
    @Published private(set) var browserAccessState: BrowserAccessState?
    @Published var lastDiagnosis: MediaDockErrorDiagnosis?
    @Published var pendingCommands: [CommandSpec] = []
    @Published var reviewTitle = "Review commands"
    @Published var showCommandReview = false
    @Published var alertMessage: String?

    let runner = CommandRunner()
    private let allowMachineProbes: Bool
    private let defaults: UserDefaults
    private var runnerObservation: AnyCancellable?
    private var activeAppObservation: AnyCancellable?
    private var activeRunSource: MediaSource?
    private var activeRunUsedCookies = false

    private enum Keys {
        static let sourceChoice = "sourceChoice"
        static let mediaKind = "mediaKind"
        static let audioFormat = "audioFormat"
        static let videoContainer = "videoContainer"
        static let audioQuality = "audioQuality"
        static let videoQuality = "videoQuality"
        static let playlistMode = "playlistMode"
        static let includeMetadata = "includeMetadata"
        static let includeArtwork = "includeArtwork"
        static let includeSubtitles = "includeSubtitles"
        static let includeLyrics = "includeLyrics"
        static let useArchive = "useArchive"
        static let subtitleLanguages = "subtitleLanguages"
        static let useYouTubeCookies = "useYouTubeCookies"
        static let browserChoice = "browserChoice"
        static let browserProfileDirectory = "browserProfileDirectory"
        static let appleCookiesPath = "appleCookiesPath"
        static let youtubeFolder = "youtubeFolder"
        static let spotifyFolder = "spotifyFolder"
        static let appleMusicFolder = "appleMusicFolder"
    }

    init(defaults: UserDefaults = .standard, allowMachineProbes: Bool = true) {
        self.allowMachineProbes = allowMachineProbes
        self.defaults = defaults
        let downloads = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads").path
        sourceChoice = SourceChoice(rawValue: defaults.string(forKey: Keys.sourceChoice) ?? "") ?? .automatic
        mediaKind = MediaKind(rawValue: defaults.string(forKey: Keys.mediaKind) ?? "") ?? .video
        audioFormat = AudioFormat(rawValue: defaults.string(forKey: Keys.audioFormat) ?? "") ?? .mp3
        videoContainer = VideoContainer(rawValue: defaults.string(forKey: Keys.videoContainer) ?? "") ?? .mp4
        audioQuality = AudioQuality(rawValue: defaults.string(forKey: Keys.audioQuality) ?? "") ?? .source
        videoQuality = VideoQuality(rawValue: defaults.string(forKey: Keys.videoQuality) ?? "") ?? .best
        playlistMode = defaults.object(forKey: Keys.playlistMode) as? Bool ?? true
        includeMetadata = defaults.object(forKey: Keys.includeMetadata) as? Bool ?? true
        includeArtwork = defaults.object(forKey: Keys.includeArtwork) as? Bool ?? true
        includeSubtitles = defaults.object(forKey: Keys.includeSubtitles) as? Bool ?? false
        includeLyrics = defaults.object(forKey: Keys.includeLyrics) as? Bool ?? true
        useArchive = defaults.object(forKey: Keys.useArchive) as? Bool ?? true
        subtitleLanguages = defaults.string(forKey: Keys.subtitleLanguages) ?? "en.*,en"
        useYouTubeCookies = defaults.object(forKey: Keys.useYouTubeCookies) as? Bool ?? false
        browserChoice = BrowserChoice(rawValue: defaults.string(forKey: Keys.browserChoice) ?? "") ?? .safari
        browserProfileDirectory = defaults.string(forKey: Keys.browserProfileDirectory) ?? ""
        appleCookiesPath = defaults.string(forKey: Keys.appleCookiesPath) ?? ""
        youtubeFolder = defaults.string(forKey: Keys.youtubeFolder) ?? "\(downloads)/YouTube"
        spotifyFolder = defaults.string(forKey: Keys.spotifyFolder) ?? "\(downloads)/Spotify"
        appleMusicFolder = defaults.string(forKey: Keys.appleMusicFolder) ?? "\(downloads)/AppleMusic"

        // CommandRunner owns the live process state. Forward its changes so every
        // view observing AppModel redraws while commands and log output arrive.
        runnerObservation = runner.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        runner.onBatchFinished = { [weak self] success in
            guard let self else { return }
            self.handleBatchFinished(success: success)
        }

        // Automatically re-detect tools and browser permissions when returning from
        // Terminal setup or System Settings → Full Disk Access.
        activeAppObservation = NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                guard let self, !self.runner.isRunning else { return }
                self.refreshDependencies()
            }
    }

    var effectiveSource: MediaSource? {
        sourceChoice.explicitSource ?? MediaSource.detect(from: urlText)
    }

    var detectedSourceText: String {
        if sourceChoice != .automatic { return "Manual source: \(sourceChoice.rawValue)" }
        if let source = MediaSource.detect(from: urlText) { return "Detected: \(source.rawValue)" }
        return urlText.isEmpty ? "Waiting for a link" : "Source not recognized — choose it manually"
    }

    var commandPreview: String {
        guard !urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "Paste a link to see the exact command."
        }
        do {
            return try makeDownloadCommand(requireInstalledTool: false).displayCommand
        } catch {
            return error.localizedDescription
        }
    }

    var canStartDownload: Bool {
        !runner.isRunning && effectiveSource != nil && !urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var missingDependencies: [DependencyID] {
        guard !dependencies.isEmpty else { return [] }
        return DependencyID.allCases.filter { dependency($0)?.isInstalled != true }
    }

    func requiredDependencies(for source: MediaSource?) -> [DependencyID] {
        switch source {
        case .spotify:
            return [.spotdl, .ffmpeg, .ytDlp]
        case .appleMusic:
            return [.gamdl, .ffmpeg]
        case .youtube, .none:
            return [.ytDlp, .ffmpeg, .deno]
        }
    }

    func missingRequiredDependencies(for source: MediaSource?) -> [DependencyID] {
        guard !dependencies.isEmpty else { return [] }
        return requiredDependencies(for: source).filter { dependency($0)?.isInstalled != true }
    }

    var availableBrowserProfiles: [BrowserProfile] {
        browserAccessState?.profiles ?? []
    }

    func dependency(_ id: DependencyID) -> DependencyStatus? {
        dependencies.first(where: { $0.id == id })
    }

    func resolvedExecutablePath(for id: DependencyID) -> String? {
        guard allowMachineProbes else { return nil }
        if let cached = dependency(id)?.path, FileManager.default.isExecutableFile(atPath: cached) {
            return cached
        }
        return RuntimeEnvironment.locate(id.commandName)
    }

    func outputFolder(for source: MediaSource) -> String {
        switch source {
        case .youtube: return youtubeFolder
        case .spotify: return spotifyFolder
        case .appleMusic: return appleMusicFolder
        }
    }

    func refreshDependencies() {
        guard allowMachineProbes else { return }
        refreshBrowserAccess()
        guard !isScanning else { return }
        isScanning = true
        Task {
            dependencies = await DependencyScanner.scan()
            isScanning = false
        }
    }

    func refreshBrowserAccess() {
        guard allowMachineProbes else { return }
        let choice = browserChoice
        Task.detached(priority: .utility) {
            let state = BrowserCookieProbe.probe(browser: choice)
            await MainActor.run { [weak self] in
                guard let self, self.browserChoice == choice else { return }
                self.browserAccessState = state
                // Auto-populate initial profile ONLY when no profile has been chosen yet.
                // Never silently switch away from an explicit user choice if that profile disappears.
                if case .ready(let b, _, let profiles) = state, b.supportsNamedProfiles {
                    let current = self.browserProfileDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
                    if current.isEmpty, let initial = profiles.first(where: { $0.directoryName == "Default" }) ?? profiles.first {
                        self.browserProfileDirectory = initial.directoryName
                    }
                }
            }
        }
    }

    func startDownload() {
        lastDiagnosis = nil
        do {
            guard let source = effectiveSource else {
                throw AppIssue.message("MediaDock 9 cannot identify this link. Choose YouTube, Spotify, or Apple Music explicitly.")
            }

            guard allowMachineProbes else { throw AppIssue.message("Live commands are disabled in this isolated session.") }

            if source == .youtube && useYouTubeCookies {
                let liveAccess = BrowserCookieProbe.probe(browser: browserChoice)
                browserAccessState = liveAccess
                if case .ready(let b, _, let profiles) = liveAccess, b.supportsNamedProfiles {
                    let current = browserProfileDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
                    if current.isEmpty, let initial = profiles.first(where: { $0.directoryName == "Default" }) ?? profiles.first {
                        browserProfileDirectory = initial.directoryName
                    }
                }
                if let preflightIssue = MediaDockErrorClassifier.diagnosePreFlightBrowserIssue(
                    browser: browserChoice,
                    selectedProfile: browserChoice.supportsNamedProfiles ? browserProfileDirectory : nil,
                    access: liveAccess
                ) {
                    lastDiagnosis = preflightIssue
                    return
                }
            }

            let command = try makeDownloadCommand(requireInstalledTool: true)
            _ = try DownloadDirectory.prepare(at: URL(fileURLWithPath: outputFolder(for: source), isDirectory: true))
            activeRunSource = source
            activeRunUsedCookies = (source == .youtube && useYouTubeCookies)
            runner.run([command])
        } catch {
            let message = error.localizedDescription
            if message.localizedCaseInsensitiveContains("not installed or is not on the app's search path") {
                lastDiagnosis = MediaDockErrorClassifier.diagnose(
                    runLines: [message],
                    exitCode: -1,
                    source: effectiveSource,
                    useCookies: useYouTubeCookies,
                    browser: browserChoice,
                    selectedProfile: browserChoice.supportsNamedProfiles ? browserProfileDirectory : nil,
                    browserAccess: browserAccessState,
                    missingDependencies: missingRequiredDependencies(for: effectiveSource)
                )
            } else {
                alertMessage = message
            }
        }
    }

    func requestInstall(_ dependencyID: DependencyID) {
        do {
            pendingCommands = try installCommands(for: dependencyID)
            reviewTitle = "Install \(dependencyID.title)"
            showCommandReview = true
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    func requestInstallMissing(for source: MediaSource? = nil) {
        let candidates = source.map { requiredDependencies(for: $0) } ?? DependencyID.allCases
        let missing = candidates.filter { resolvedExecutablePath(for: $0) == nil }
        guard !missing.isEmpty else {
            refreshDependencies()
            lastDiagnosis = nil
            alertMessage = "All required MediaDock tools are already installed and detected."
            return
        }

        let needsHomebrew = missing.contains(where: { $0 == .homebrew || $0.brewFormula != nil })
        let brewPath = resolvedExecutablePath(for: .homebrew)
        if needsHomebrew && brewPath == nil {
            openCommandInTerminal(HardwareProfile.mediaDockQuickSetupCommand)
            return
        }

        var commands: [CommandSpec] = []
        if let brewPath {
            let brewDir = (brewPath as NSString).deletingLastPathComponent
            for id in [DependencyID.ffmpeg, .deno, .ytDlp, .gamdl] where missing.contains(id) {
                guard let formula = id.brewFormula else { continue }
                commands.append(CommandSpec(
                    name: "Install \(id.title)",
                    executable: brewPath,
                    arguments: ["install", formula],
                    explanation: "Homebrew downloads \(id.title), verifies its package, and links it into \(brewDir)."
                ))
            }
        }

        if missing.contains(.spotdl) {
            do {
                commands += try spotdlInstallCommands(brewPath: brewPath)
            } catch {
                alertMessage = error.localizedDescription
                return
            }
        }

        guard !commands.isEmpty else {
            refreshDependencies()
            return
        }
        pendingCommands = commands
        reviewTitle = source == nil ? "Install all missing MediaDock tools" : "Install missing tools for \(source!.rawValue)"
        showCommandReview = true
    }

    func requestUpdateAll() {
        do {
            let commands = try updateCommands()
            guard !commands.isEmpty else {
                throw AppIssue.message("No Homebrew-, uv-, App Venv-, or pipx-managed MediaDock tools are currently available to update.")
            }
            pendingCommands = commands
            reviewTitle = "Update managed tools"
            showCommandReview = true
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    func runReviewedCommands() {
        let commands = pendingCommands
        pendingCommands = []
        showCommandReview = false
        lastDiagnosis = nil
        activeRunSource = nil
        activeRunUsedCookies = false
        runner.run(commands)
    }

    func performRecoveryAction(_ action: MediaDockRecoveryAction) {
        switch action {
        case .installMissingTools:
            requestInstallMissing(for: effectiveSource)
        case .openSetup:
            section = .setup
        case .rescanTools:
            lastDiagnosis = nil
            refreshDependencies()
        case .openFullDiskAccess:
            openFullDiskAccessSettings()
        case .revealAppInFinder:
            revealCurrentAppInFinder()
        case .recheckBrowserAccess:
            let fresh = BrowserCookieProbe.probe(browser: browserChoice)
            browserAccessState = fresh
            if case .ready(let b, _, let profiles) = fresh, b.supportsNamedProfiles {
                let current = browserProfileDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
                if current.isEmpty, let initial = profiles.first(where: { $0.directoryName == "Default" }) ?? profiles.first {
                    browserProfileDirectory = initial.directoryName
                }
            }
            if let remaining = MediaDockErrorClassifier.diagnosePreFlightBrowserIssue(
                browser: browserChoice,
                selectedProfile: browserChoice.supportsNamedProfiles ? browserProfileDirectory : nil,
                access: fresh
            ) {
                lastDiagnosis = remaining
            } else {
                lastDiagnosis = nil
            }
        case .openCookies:
            section = .cookies
            refreshBrowserAccess()
        case .enableBrowserCookies:
            useYouTubeCookies = true
            // Prefer Chrome if Safari has not been explicitly chosen and Chrome is installed,
            // otherwise keep the user's current browser selection without silently changing it.
            let fresh = BrowserCookieProbe.probe(browser: browserChoice)
            browserAccessState = fresh
            if let preflight = MediaDockErrorClassifier.diagnosePreFlightBrowserIssue(
                browser: browserChoice,
                selectedProfile: browserChoice.supportsNamedProfiles ? browserProfileDirectory : nil,
                access: fresh
            ) {
                lastDiagnosis = preflight
            } else {
                lastDiagnosis = nil
            }
            section = .cookies
        case .retryWithoutCookies:
            useYouTubeCookies = false
            lastDiagnosis = nil
        case .retryDownload:
            startDownload()
        case .updateTools:
            requestUpdateAll()
        case .openYouTubeInBrowser:
            openWebPage("https://www.youtube.com")
        case .openLinkInBrowser:
            let cleaned = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { openWebPage(cleaned) }
        }
    }

    func openFullDiskAccessSettings() {
        let urls = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles",
            "x-apple.systempreferences:com.apple.preference.security?Privacy"
        ]
        for raw in urls {
            if let url = URL(string: raw), NSWorkspace.shared.open(url) { return }
        }
    }

    func revealCurrentAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    func chooseOutputFolder(for source: MediaSource) {
        let panel = NSOpenPanel()
        panel.title = "Choose \(source.rawValue) download folder"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: outputFolder(for: source))
        guard panel.runModal() == .OK, let path = panel.url?.path else { return }
        switch source {
        case .youtube: youtubeFolder = path
        case .spotify: spotifyFolder = path
        case .appleMusic: appleMusicFolder = path
        }
    }

    func chooseAppleCookies() {
        let panel = NSOpenPanel()
        panel.title = "Choose Apple Music cookies.txt"
        panel.message = "MediaDock 9 remembers only the path. It never opens or displays the cookie contents."
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let path = panel.url?.path else { return }
        appleCookiesPath = path
    }

    func revealOutputFolder() {
        guard let source = effectiveSource else { return }
        let path = outputFolder(for: source)
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
        } else {
            alertMessage = "That folder does not exist yet. The selected downloader will create it when a download begins."
        }
    }

    func openWebPage(_ address: String) {
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func openCommandInTerminal(_ command: String) {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        tell application "Terminal"
            activate
            do script "\(escaped)"
        end tell
        """
        if let appleScript = NSAppleScript(source: script) {
            var errorInfo: NSDictionary?
            appleScript.executeAndReturnError(&errorInfo)
            if let errorInfo {
                copy(command)
                alertMessage = "Could not open Terminal automatically (\(errorInfo[NSAppleScript.errorBriefMessage] ?? "permission denied")). The command was copied to your clipboard — open Terminal and paste it."
            }
        }
    }

    func exportLog() {
        let panel = NSSavePanel()
        panel.title = "Export MediaDock 9 log"
        panel.nameFieldStringValue = "MediaDock9-log.txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try runner.plainTextLog.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            alertMessage = "The log could not be saved: \(error.localizedDescription)"
        }
    }

    func diagnosticSummary() -> String {
        var lines = [
            "MediaDock 9 diagnostic summary",
            "Architecture: \(HardwareProfile.displayLabel)",
            "Preferred Homebrew: \(HardwareProfile.preferredHomebrewPrefix)",
            "macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "App version: \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development")"
        ]
        for id in DependencyID.allCases {
            if let status = dependency(id) {
                let version = status.version.flatMap { value in
                    value.range(of: #"\b\d{1,4}(?:\.\d{1,4}){1,3}\b"#, options: .regularExpression).map { String(value[$0]) }
                }
                lines.append("\(id.title): \(version ?? (status.isInstalled ? "installed" : "missing")) | \(status.manager.rawValue)")
            } else {
                lines.append("\(id.title): not scanned")
            }
        }
        let browserStatus = browserAccessState?.shortStatus ?? "not checked"
        let profileNote = browserChoice.supportsNamedProfiles && !browserProfileDirectory.isEmpty ? " (profile selected)" : ""
        lines.append("YouTube cookies: \(useYouTubeCookies ? "enabled (\(browserChoice.label)\(profileNote)) — \(browserStatus)" : "disabled")")
        lines.append("Apple cookies: \(appleCookiesPath.isEmpty ? "not selected" : "path selected; contents not inspected")")
        return lines.joined(separator: "\n")
    }

    func makeDownloadCommand(requireInstalledTool: Bool) throws -> CommandSpec {
        let cleanURL = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = URL(string: cleanURL), parsed.scheme == "https" || parsed.scheme == "http" else {
            throw AppIssue.message("Enter a complete http:// or https:// link.")
        }
        guard let source = effectiveSource else {
            throw AppIssue.message("MediaDock 9 cannot identify this link. Choose YouTube, Spotify, or Apple Music explicitly.")
        }
        if parsed.scheme?.lowercased() != "https" && (source == .appleMusic || (source == .youtube && useYouTubeCookies)) {
            throw AppIssue.message("Use an https:// link when account cookies are involved.")
        }

        // Check both the cached scan result and a live PATH lookup so freshly
        // installed tools are never falsely reported missing while a scan catches up.
        let executable: String
        if !requireInstalledTool {
            // Rendering a command preview must never trigger permission or dependency probes.
            executable = dependency(source.toolID)?.path ?? source.toolID.commandName
        } else if let path = resolvedExecutablePath(for: source.toolID) {
            executable = path
            if dependency(source.toolID)?.path == nil {
                refreshDependencies()
            }
        } else if requireInstalledTool {
            throw AppIssue.message("\(source.toolID.title) is not installed or is not on the app's search path. Open Setup to install or rescan it.")
        } else {
            executable = source.toolID.commandName
        }

        switch source {
        case .youtube:
            return youtubeCommand(executable: executable, url: cleanURL)
        case .spotify:
            return spotifyCommand(executable: executable, url: cleanURL)
        case .appleMusic:
            return try appleMusicCommand(executable: executable, url: cleanURL, requireCookieFile: requireInstalledTool)
        }
    }

    private func handleBatchFinished(success: Bool) {
        let runLines = runner.lastRunLines
        let exitCode = runner.lastExitCode
        let wasCancelled = runner.lastWasCancelled
        let runSource = activeRunSource
        let runUsedCookies = activeRunUsedCookies
        activeRunSource = nil
        activeRunUsedCookies = false

        let freshAccess = BrowserCookieProbe.probe(browser: browserChoice)
        browserAccessState = freshAccess

        if success {
            lastDiagnosis = nil
        } else if !wasCancelled {
            let liveMissing = requiredDependencies(for: runSource).filter { resolvedExecutablePath(for: $0) == nil }
            lastDiagnosis = MediaDockErrorClassifier.diagnose(
                runLines: runLines,
                exitCode: exitCode,
                source: runSource,
                useCookies: runUsedCookies,
                browser: browserChoice,
                selectedProfile: browserChoice.supportsNamedProfiles ? browserProfileDirectory : nil,
                browserAccess: freshAccess,
                missingDependencies: liveMissing
            )
        }

        // Force a fresh dependency scan right after any setup/update/download batch finishes.
        isScanning = false
        refreshDependencies()
    }

    private func youtubeCommand(executable: String, url: String) -> CommandSpec {
        var arguments = ["--newline", "--no-overwrites", "-P", youtubeFolder]
        if playlistMode {
            arguments += ["--yes-playlist", "-o", "%(playlist_title)s/%(playlist_index)03d - %(title)s.%(ext)s"]
        } else {
            arguments += ["--no-playlist", "-o", "%(title)s.%(ext)s"]
        }

        if mediaKind == .audio {
            arguments += ["-x", "--audio-format", audioFormat.rawValue, "--audio-quality", audioQuality.ytDlpValue]
        } else {
            let selector: String
            if let height = videoQuality.height {
                selector = "bv*[height<=\(height)]+ba/b[height<=\(height)]"
            } else {
                selector = "bv*+ba/b"
            }
            arguments += ["-f", selector, "--merge-output-format", videoContainer.rawValue]
        }

        if includeMetadata { arguments.append("--embed-metadata") }
        if includeArtwork { arguments.append("--embed-thumbnail") }
        if includeSubtitles && mediaKind == .video {
            arguments += ["--write-subs", "--write-auto-subs", "--sub-langs", subtitleLanguages, "--embed-subs"]
        }
        if useArchive {
            arguments += ["--download-archive", (youtubeFolder as NSString).appendingPathComponent("archive.txt")]
        }
        if useYouTubeCookies {
            let browserArg = browserChoice.ytDlpCookieArgument(profileDirectory: browserProfileDirectory)
            arguments += ["--cookies-from-browser", browserArg]
        }
        arguments.append(url)

        return CommandSpec(
            name: "YouTube download",
            executable: executable,
            arguments: arguments,
            explanation: "yt-dlp fetches the selected media. FFmpeg merges or converts streams when needed; existing files are not overwritten."
        )
    }

    private func spotifyCommand(executable: String, url: String) -> CommandSpec {
        let outputTemplate = (spotifyFolder as NSString).appendingPathComponent("{artists} - {title}.{output-ext}")
        var arguments = [
            "download", url,
            "--format", audioFormat.rawValue,
            "--bitrate", audioQuality.spotDLValue(format: audioFormat),
            "--output", outputTemplate,
            "--overwrite", "skip",
            "--print-errors"
        ]
        if playlistMode { arguments.append("--playlist-retain-track-cover") }
        if includeLyrics { arguments += ["--lyrics", "synced", "--generate-lrc"] }
        if useArchive {
            arguments += ["--archive", (spotifyFolder as NSString).appendingPathComponent("archive.spotdl.txt")]
        }

        return CommandSpec(
            name: "Spotify-matched audio download",
            executable: executable,
            arguments: arguments,
            explanation: "SpotDL reads Spotify metadata, finds a matching recording through its audio providers, downloads it, and tags it. It does not copy Spotify's audio stream."
        )
    }

    private func appleMusicCommand(executable: String, url: String, requireCookieFile: Bool) throws -> CommandSpec {
        if requireCookieFile {
            guard !appleCookiesPath.isEmpty else {
                throw AppIssue.message("Apple Music requires a cookies.txt file. Use the Cookies screen to choose it first.")
            }
            guard FileManager.default.fileExists(atPath: appleCookiesPath) else {
                throw AppIssue.message("The selected Apple Music cookie file no longer exists. Choose it again on the Cookies screen.")
            }
        }

        let cookiePath = appleCookiesPath.isEmpty ? "/path/to/cookies.txt" : appleCookiesPath
        var arguments = try GamdlTempDirectory.arguments(preparingDirectory: requireCookieFile) + [
            "--cookies-path", cookiePath,
            "--output-path", appleMusicFolder,
            "--log-level", "INFO",
            "--song-codec-priority", "aac-web"
        ]

        let requestedHeight = videoQuality.height ?? 1080
        let supportedHeight = [240, 360, 480, 540, 720, 1080, 1440, 2160].min(by: { abs($0 - requestedHeight) < abs($1 - requestedHeight) }) ?? 1080
        arguments += ["--music-video-resolution", "\(supportedHeight)p", "--music-video-remux-format", "mp4"]
        if supportedHeight > 1080 {
            arguments += ["--music-video-codec-priority", "h265"]
        }

        if includeLyrics {
            arguments += ["--synced-lyrics-format", "lrc"]
        } else {
            arguments.append("--no-synced-lyrics")
        }
        if !includeMetadata { arguments += ["--exclude-tags", "all"] }
        if includeArtwork { arguments.append("--save-cover") }
        if playlistMode {
            arguments += ["--save-playlist", "--artist-auto-select", "all-albums"]
        }
        if useArchive {
            arguments += ["--database-path", (appleMusicFolder as NSString).appendingPathComponent("MediaDock9-downloads.sqlite")]
        }
        arguments.append(url)

        return CommandSpec(
            name: "Apple Music download",
            executable: executable,
            arguments: arguments,
            explanation: "Gamdl handles the Apple Music session and media workflow. MediaDock 9 only passes visible options and your selected cookie-file path; it contains no DRM or decryption implementation."
        )
    }

    private func spotdlInstallCommands(brewPath: String?) throws -> [CommandSpec] {
        // Prefer uv when available (fastest isolated Python tool runner; zero pipx needed).
        if let uvPath = RuntimeEnvironment.locate("uv") {
            return [CommandSpec(
                name: "Install SpotDL via uv",
                executable: uvPath,
                arguments: ["tool", "install", "spotdl"],
                explanation: "uv installs SpotDL into its own isolated Python environment and links it into ~/.local/bin (no pipx needed)."
            )]
        }

        // Otherwise create MediaDock's own private virtual environment (zero extra managers).
        let venvRoot = MediaDockManagedVenv.spotdlRootURL
        try FileManager.default.createDirectory(at: venvRoot.deletingLastPathComponent(), withIntermediateDirectories: true)

        var commands: [CommandSpec] = []
        let pythonExecutable: String
        if let existingPython = RuntimeEnvironment.locate("python3") {
            pythonExecutable = existingPython
        } else if let brewPath {
            let brewDir = (brewPath as NSString).deletingLastPathComponent
            commands.append(CommandSpec(
                name: "Install Python 3",
                executable: brewPath,
                arguments: ["install", "python"],
                explanation: "Homebrew installs Python 3 so MediaDock can create an isolated SpotDL environment."
            ))
            pythonExecutable = (brewDir as NSString).appendingPathComponent("python3")
        } else {
            throw AppIssue.message("Install Homebrew or Python 3 first so MediaDock can create an isolated SpotDL environment.")
        }

        commands.append(CommandSpec(
            name: "Create private SpotDL environment",
            executable: pythonExecutable,
            arguments: ["-m", "venv", venvRoot.path],
            explanation: "Creates an isolated Python folder inside Application Support/MediaDock9 so SpotDL never conflicts with other Python packages."
        ))
        commands.append(CommandSpec(
            name: "Install SpotDL",
            executable: MediaDockManagedVenv.spotdlPipPath,
            arguments: ["install", "--upgrade", "spotdl"],
            explanation: "Installs SpotDL inside MediaDock’s private environment (no pipx required)."
        ))
        return commands
    }

    private func installCommands(for dependencyID: DependencyID) throws -> [CommandSpec] {
        if resolvedExecutablePath(for: dependencyID) != nil {
            refreshDependencies()
            throw AppIssue.message("\(dependencyID.title) is already installed. Use Update All for managed tools.")
        }

        if dependencyID == .homebrew {
            let script = #"/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)""#
            return [CommandSpec(
                name: "Install Homebrew",
                executable: "/bin/bash",
                arguments: ["-c", #"$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"#],
                explanation: "Downloads and runs Homebrew's official installer. The installer may require an administrator password; if this GUI session cannot provide it, copy the shown command into Terminal.",
                displayOverride: script
            )]
        }

        if dependencyID.installsViaPythonEnv {
            return try spotdlInstallCommands(brewPath: resolvedExecutablePath(for: .homebrew))
        }

        guard let brewPath = resolvedExecutablePath(for: .homebrew) else {
            throw AppIssue.message("Install Homebrew first; it is the manager used for this dependency.")
        }

        if let formula = dependencyID.brewFormula {
            return [CommandSpec(
                name: "Install \(dependencyID.title)",
                executable: brewPath,
                arguments: ["install", formula],
                explanation: "Homebrew downloads \(dependencyID.title), verifies its package, and links its executable into Homebrew's bin folder."
            )]
        }

        throw AppIssue.message("No supported installer is configured for \(dependencyID.title).")
    }

    private func updateCommands() throws -> [CommandSpec] {
        var commands: [CommandSpec] = []
        let brewPath = resolvedExecutablePath(for: .homebrew)
        let uvPath = RuntimeEnvironment.locate("uv")
        let pipxPath = RuntimeEnvironment.locate("pipx")
        let managedBrewTools = dependencies.filter { $0.manager == .homebrew && $0.id.brewFormula != nil }
        let managedAppVenvTools = dependencies.filter { $0.manager == .appVenv && $0.id.pythonPackage != nil }
        let managedUVTools = dependencies.filter { $0.manager == .uv && $0.id.pythonPackage != nil }
        let managedPipxTools = dependencies.filter { $0.manager == .pipx && $0.id.pythonPackage != nil }

        if let brewPath, !managedBrewTools.isEmpty {
            commands.append(CommandSpec(
                name: "Refresh Homebrew package information",
                executable: brewPath,
                arguments: ["update"],
                explanation: "Downloads Homebrew's current package index. It does not upgrade packages by itself."
            ))
            for status in managedBrewTools {
                guard let formula = status.id.brewFormula else { continue }
                commands.append(CommandSpec(
                    name: "Update \(status.id.title)",
                    executable: brewPath,
                    arguments: ["upgrade", formula],
                    explanation: "Upgrades only the installed \(formula) formula. Homebrew leaves it unchanged if it is already current."
                ))
            }
        }

        for status in managedAppVenvTools {
            guard let package = status.id.pythonPackage else { continue }
            commands.append(CommandSpec(
                name: "Update \(status.id.title)",
                executable: MediaDockManagedVenv.spotdlPipPath,
                arguments: ["install", "--upgrade", package],
                explanation: "Upgrades \(package) inside MediaDock’s private Python environment."
            ))
        }

        if let uvPath {
            for status in managedUVTools {
                guard let package = status.id.pythonPackage else { continue }
                commands.append(CommandSpec(
                    name: "Update \(status.id.title)",
                    executable: uvPath,
                    arguments: ["tool", "upgrade", package],
                    explanation: "Upgrades the isolated \(package) tool managed by uv."
                ))
            }
        }

        if let pipxPath {
            for status in managedPipxTools {
                guard let package = status.id.pythonPackage else { continue }
                commands.append(CommandSpec(
                    name: "Update \(status.id.title)",
                    executable: pipxPath,
                    arguments: ["upgrade", package],
                    explanation: "Upgrades only the isolated \(package) pipx environment and its dependencies."
                ))
            }
        }
        return commands
    }
}
