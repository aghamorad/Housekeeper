import Foundation
import Darwin

/// A browser profile discovered on disk for Chromium-family browsers.
/// Stores ONLY the folder name (e.g. "Default", "Profile 4") and the public UI display name
/// from `Local State` — never emails, tokens, or cookie values.
struct BrowserProfile: Identifiable, Equatable, Hashable {
    let directoryName: String
    let displayName: String
    let hasCookiesDatabase: Bool

    var id: String { directoryName }

    var pickerLabel: String {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.caseInsensitiveCompare(directoryName) == .orderedSame {
            return directoryName
        }
        return "\(trimmed) (\(directoryName))"
    }
}

/// Live accessibility state of a browser's cookie storage as seen by THIS running app process.
/// Distinguishes macOS privacy blocks (`EPERM`) from missing browsers or missing profiles.
enum BrowserAccessState: Equatable {
    case ready(browser: BrowserChoice, rootPath: String, profiles: [BrowserProfile])
    case permissionDenied(browser: BrowserChoice, path: String)
    case notInstalled(browser: BrowserChoice, path: String)
    case noProfilesFound(browser: BrowserChoice, path: String)

    var browser: BrowserChoice {
        switch self {
        case .ready(let b, _, _),
             .permissionDenied(let b, _),
             .notInstalled(let b, _),
             .noProfilesFound(let b, _):
            return b
        }
    }

    var profiles: [BrowserProfile] {
        if case .ready(_, _, let profiles) = self { return profiles }
        return []
    }

    var isReadable: Bool {
        if case .ready = self { return true }
        return false
    }

    var shortStatus: String {
        switch self {
        case .ready(let browser, _, let profiles):
            if browser.supportsNamedProfiles {
                return profiles.count == 1 ? "1 profile readable" : "\(profiles.count) profiles readable"
            }
            return "Cookie database readable"
        case .permissionDenied(let browser, _):
            return "macOS blocked \(browser.label) access (Full Disk Access needed)"
        case .notInstalled(let browser, _):
            return "\(browser.label) data folder not found"
        case .noProfilesFound(let browser, _):
            return "No \(browser.label) cookie database found"
        }
    }
}

extension BrowserChoice {
    var supportsNamedProfiles: Bool {
        switch self {
        case .chrome, .brave, .edge, .chromium, .vivaldi:
            return true
        case .safari, .firefox:
            return false
        }
    }

    func dataDirectoryURL(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        let appSupport = homeDirectory.appendingPathComponent("Library/Application Support", isDirectory: true)
        switch self {
        case .chrome:
            return appSupport.appendingPathComponent("Google/Chrome", isDirectory: true)
        case .brave:
            return appSupport.appendingPathComponent("BraveSoftware/Brave-Browser", isDirectory: true)
        case .edge:
            return appSupport.appendingPathComponent("Microsoft Edge", isDirectory: true)
        case .chromium:
            return appSupport.appendingPathComponent("Chromium", isDirectory: true)
        case .vivaldi:
            return appSupport.appendingPathComponent("Vivaldi", isDirectory: true)
        case .safari:
            return homeDirectory.appendingPathComponent("Library/Containers/com.apple.Safari/Data/Library/Cookies", isDirectory: true)
        case .firefox:
            return appSupport.appendingPathComponent("Firefox/Profiles", isDirectory: true)
        }
    }

    /// Formats the `--cookies-from-browser` value passed to `yt-dlp`.
    /// When a Chromium profile is selected, passes `browser:ProfileDir` (e.g. `chrome:Default`).
    func ytDlpCookieArgument(profileDirectory: String?) -> String {
        let trimmed = profileDirectory?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if supportsNamedProfiles && !trimmed.isEmpty {
            return "\(rawValue):\(trimmed)"
        }
        return rawValue
    }
}

/// Read-only browser profile & macOS permission probe.
/// Never reads, copies, decrypts, logs, or exports cookie contents.
enum BrowserCookieProbe {

    static func probe(
        browser: BrowserChoice,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) -> BrowserAccessState {
        let rootURL = browser.dataDirectoryURL(homeDirectory: homeDirectory)

        if browser == .safari {
            return probeSafari(rootURL: rootURL, homeDirectory: homeDirectory, fileManager: fileManager)
        }
        if browser == .firefox {
            return probeFirefox(rootURL: rootURL, fileManager: fileManager)
        }
        return probeChromium(browser: browser, rootURL: rootURL, fileManager: fileManager)
    }

    /// Parses Chromium `Local State` JSON for profile folder -> UI display name mappings.
    /// Intentionally reads ONLY `profile.info_cache[dir].name` (never emails, gaia IDs, or cookies).
    static func parseChromiumProfiles(
        localStateData: Data?,
        availableCookieDirectories: [String]
    ) -> [BrowserProfile] {
        var displayNames: [String: String] = [:]
        if let localStateData,
           let root = try? JSONSerialization.jsonObject(with: localStateData) as? [String: Any],
           let profile = root["profile"] as? [String: Any],
           let infoCache = profile["info_cache"] as? [String: Any] {
            for (dirName, rawInfo) in infoCache {
                guard let info = rawInfo as? [String: Any] else { continue }
                let name = (info["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !name.isEmpty {
                    displayNames[dirName] = name
                }
            }
        }

        let sortedDirs = availableCookieDirectories.sorted { lhs, rhs in
            if lhs == "Default" && rhs != "Default" { return true }
            if rhs == "Default" && lhs != "Default" { return false }
            return lhs.localizedStandardCompare(rhs) == .orderedAscending
        }

        return sortedDirs.map { dir in
            BrowserProfile(
                directoryName: dir,
                displayName: displayNames[dir] ?? dir,
                hasCookiesDatabase: true
            )
        }
    }

    /// Parses `pipx list --short` (and fallback `pipx list`) output into lowercase managed package names.
    /// `pipx list --short` emits lines like `spotdl 4.6.0` and `gamdl 5.0` (without a leading `package ` keyword),
    /// while full `pipx list` emits `   package spotdl 4.6.0, installed using ...`.
    static func parsePipxManagedPackages(_ output: String) -> Set<String> {
        var packages: Set<String> = []
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let lower = line.lowercased()
            // Skip pipx diagnostic/warning sentences.
            if lower.hasPrefix("one or more") || lower.hasPrefix("pipx ") || lower.hasPrefix("uninstall ")
                || lower.hasPrefix("venvs ") || lower.hasPrefix("apps ") || lower.hasPrefix("nothing ") {
                continue
            }
            if lower.hasPrefix("package ") {
                let rest = lower.dropFirst("package ".count).trimmingCharacters(in: .whitespaces)
                if let name = rest.split(whereSeparator: { $0 == " " || $0 == "," }).first,
                   !rest.contains("has no internal pipx metadata") {
                    packages.insert(String(name))
                }
                continue
            }
            let tokens = lower.split(whereSeparator: \.isWhitespace)
            if tokens.count >= 2 {
                let candidate = String(tokens[0])
                let versionToken = String(tokens[1])
                let validName = candidate.range(of: #"^[a-z0-9][a-z0-9._-]*$"#, options: .regularExpression) != nil
                let looksLikeVersion = versionToken.first?.isNumber == true
                if validName && looksLikeVersion {
                    packages.insert(candidate)
                }
            }
        }
        return packages
    }

    /// Parses `uv tool list` output (e.g. `spotdl v4.6.0` followed by `- spotdl` executable rows)
    /// into lowercase managed tool package names.
    static func parseUVManagedTools(_ output: String) -> Set<String> {
        var tools: Set<String> = []
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("-") else { continue }
            let tokens = line.lowercased().split(whereSeparator: \.isWhitespace)
            guard tokens.count >= 2 else { continue }
            let candidate = String(tokens[0])
            let versionToken = String(tokens[1])
            let validName = candidate.range(of: #"^[a-z0-9][a-z0-9._-]*$"#, options: .regularExpression) != nil
            let looksLikeVersion = versionToken.hasPrefix("v") || versionToken.first?.isNumber == true
            if validName && looksLikeVersion {
                tools.insert(candidate)
            }
        }
        return tools
    }

    // MARK: - Private directory probes (existence + readability only; zero cookie reads)

    private static func isPermissionError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoPermissionError {
            return true
        }
        if nsError.domain == NSPOSIXErrorDomain && (nsError.code == Int(EPERM) || nsError.code == Int(EACCES)) {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            return isPermissionError(underlying)
        }
        return false
    }

    private static func canOpenReadOnly(_ path: String) -> (readable: Bool, permissionDenied: Bool, exists: Bool) {
        let fd = Darwin.open(path, O_RDONLY)
        if fd >= 0 {
            Darwin.close(fd)
            return (true, false, true)
        }
        let code = errno
        if code == EPERM || code == EACCES {
            return (false, true, true)
        }
        if code == ENOENT || code == ENOTDIR {
            return (false, false, false)
        }
        return (false, false, FileManager.default.fileExists(atPath: path))
    }

    private static func probeChromium(
        browser: BrowserChoice,
        rootURL: URL,
        fileManager: FileManager
    ) -> BrowserAccessState {
        let rootPath = rootURL.path
        var isDir: ObjCBool = false
        let exists = fileManager.fileExists(atPath: rootPath, isDirectory: &isDir)

        do {
            let entries = try fileManager.contentsOfDirectory(atPath: rootPath)
            var cookieDirs: [String] = []
            var sawPermissionDenied = false

            for entry in entries {
                guard entry != "System Profile" && entry != "Guest Profile" && !entry.hasPrefix(".") else { continue }
                let profileDir = rootURL.appendingPathComponent(entry, isDirectory: true)
                var subIsDir: ObjCBool = false
                guard fileManager.fileExists(atPath: profileDir.path, isDirectory: &subIsDir), subIsDir.boolValue else {
                    continue
                }
                let directCookies = profileDir.appendingPathComponent("Cookies").path
                let networkCookies = profileDir.appendingPathComponent("Network/Cookies").path

                let directCheck = canOpenReadOnly(directCookies)
                if directCheck.readable {
                    cookieDirs.append(entry)
                    continue
                }
                if directCheck.permissionDenied {
                    sawPermissionDenied = true
                    continue
                }
                let networkCheck = canOpenReadOnly(networkCookies)
                if networkCheck.readable {
                    cookieDirs.append(entry)
                } else if networkCheck.permissionDenied {
                    sawPermissionDenied = true
                }
            }

            if cookieDirs.isEmpty {
                if sawPermissionDenied {
                    return .permissionDenied(browser: browser, path: rootPath)
                }
                return .noProfilesFound(browser: browser, path: rootPath)
            }

            let localStateURL = rootURL.appendingPathComponent("Local State")
            let localStateData = try? Data(contentsOf: localStateURL)
            let profiles = parseChromiumProfiles(localStateData: localStateData, availableCookieDirectories: cookieDirs)
            return .ready(browser: browser, rootPath: rootPath, profiles: profiles)
        } catch {
            if isPermissionError(error) {
                return .permissionDenied(browser: browser, path: rootPath)
            }
            if exists && isDir.boolValue {
                return .permissionDenied(browser: browser, path: rootPath)
            }
            return .notInstalled(browser: browser, path: rootPath)
        }
    }

    private static func probeSafari(
        rootURL: URL,
        homeDirectory: URL,
        fileManager: FileManager
    ) -> BrowserAccessState {
        let candidates = [
            rootURL.appendingPathComponent("Cookies.binarycookies").path,
            homeDirectory.appendingPathComponent("Library/Cookies/Cookies.binarycookies").path
        ]
        var sawDenied = false
        for candidate in candidates {
            let check = canOpenReadOnly(candidate)
            if check.readable {
                return .ready(
                    browser: .safari,
                    rootPath: rootURL.path,
                    profiles: [BrowserProfile(directoryName: "Safari", displayName: "Safari", hasCookiesDatabase: true)]
                )
            }
            if check.permissionDenied {
                sawDenied = true
            }
        }
        if sawDenied {
            return .permissionDenied(browser: .safari, path: rootURL.path)
        }
        // On macOS, even stating inside ~/Library/Containers/com.apple.Safari can fail without Full Disk Access.
        do {
            _ = try fileManager.contentsOfDirectory(atPath: rootURL.path)
            return .noProfilesFound(browser: .safari, path: rootURL.path)
        } catch {
            if isPermissionError(error) {
                return .permissionDenied(browser: .safari, path: rootURL.path)
            }
            return .noProfilesFound(browser: .safari, path: rootURL.path)
        }
    }

    private static func probeFirefox(
        rootURL: URL,
        fileManager: FileManager
    ) -> BrowserAccessState {
        let rootPath = rootURL.path
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: rootPath, isDirectory: &isDir), isDir.boolValue else {
            return .notInstalled(browser: .firefox, path: rootPath)
        }
        do {
            let entries = try fileManager.contentsOfDirectory(atPath: rootPath)
            var found: [BrowserProfile] = []
            var sawDenied = false
            for entry in entries where !entry.hasPrefix(".") {
                let dbPath = rootURL.appendingPathComponent(entry).appendingPathComponent("cookies.sqlite").path
                let check = canOpenReadOnly(dbPath)
                if check.readable {
                    found.append(BrowserProfile(directoryName: entry, displayName: entry, hasCookiesDatabase: true))
                } else if check.permissionDenied {
                    sawDenied = true
                }
            }
            if !found.isEmpty {
                return .ready(browser: .firefox, rootPath: rootPath, profiles: found)
            }
            return sawDenied
                ? .permissionDenied(browser: .firefox, path: rootPath)
                : .noProfilesFound(browser: .firefox, path: rootPath)
        } catch {
            return isPermissionError(error)
                ? .permissionDenied(browser: .firefox, path: rootPath)
                : .noProfilesFound(browser: .firefox, path: rootPath)
        }
    }
}

// MARK: - Structured Error Diagnosis & Recovery Actions

enum MediaDockRecoveryAction: Identifiable, Equatable {
    case installMissingTools
    case openSetup
    case rescanTools
    case openFullDiskAccess
    case revealAppInFinder
    case recheckBrowserAccess
    case openCookies
    case enableBrowserCookies
    case retryWithoutCookies
    case retryDownload
    case updateTools
    case openYouTubeInBrowser
    case openLinkInBrowser

    var id: String {
        switch self {
        case .installMissingTools: return "installMissingTools"
        case .openSetup: return "openSetup"
        case .rescanTools: return "rescanTools"
        case .openFullDiskAccess: return "openFullDiskAccess"
        case .revealAppInFinder: return "revealAppInFinder"
        case .recheckBrowserAccess: return "recheckBrowserAccess"
        case .openCookies: return "openCookies"
        case .enableBrowserCookies: return "enableBrowserCookies"
        case .retryWithoutCookies: return "retryWithoutCookies"
        case .retryDownload: return "retryDownload"
        case .updateTools: return "updateTools"
        case .openYouTubeInBrowser: return "openYouTubeInBrowser"
        case .openLinkInBrowser: return "openLinkInBrowser"
        }
    }

    var label: String {
        switch self {
        case .installMissingTools: return "Install Missing Tools"
        case .openSetup: return "Open Setup"
        case .rescanTools: return "Rescan Tools"
        case .openFullDiskAccess: return "Open Full Disk Access"
        case .revealAppInFinder: return "Show App in Finder"
        case .recheckBrowserAccess: return "Recheck Access"
        case .openCookies: return "Choose Browser / Profile"
        case .enableBrowserCookies: return "Use Browser Sign-In"
        case .retryWithoutCookies: return "Turn Off Cookies"
        case .retryDownload: return "Try Again"
        case .updateTools: return "Update Tools"
        case .openYouTubeInBrowser: return "Open YouTube"
        case .openLinkInBrowser: return "Open Link in Browser"
        }
    }

    var isProminent: Bool {
        switch self {
        case .installMissingTools, .openFullDiskAccess, .enableBrowserCookies, .openCookies, .updateTools, .retryDownload:
            return true
        default:
            return false
        }
    }
}

enum MediaDockFailureCategory: Equatable {
    case missingTool
    case browserPermissionDenied
    case browserProfileMissing
    case browserKeychainOrLock
    case browserCookiesExpired
    case youtubeSignInRequired
    case networkFailure
    case appleMusicAuthFailure
    case serviceDeclined
    case commandFailed

    var badge: String {
        switch self {
        case .missingTool: return "MISSING TOOL"
        case .browserPermissionDenied: return "MACOS PERMISSION"
        case .browserProfileMissing: return "BROWSER PROFILE"
        case .browserKeychainOrLock: return "BROWSER KEYCHAIN"
        case .browserCookiesExpired: return "COOKIES EXPIRED"
        case .youtubeSignInRequired: return "YOUTUBE SIGN-IN"
        case .networkFailure: return "NETWORK ERROR"
        case .appleMusicAuthFailure: return "APPLE MUSIC COOKIES"
        case .serviceDeclined: return "SERVICE DECLINED"
        case .commandFailed: return "NEEDS ATTENTION"
        }
    }
}

struct MediaDockErrorDiagnosis: Equatable {
    let category: MediaDockFailureCategory
    let headline: String
    let explanation: String
    let nextStep: String
    let actions: [MediaDockRecoveryAction]
}

/// Pure classifier translating raw downloader output + live environment checks into
/// plain-language recovery guidance. Never logs or touches cookie values.
enum MediaDockErrorClassifier {

    static func diagnosePreFlightBrowserIssue(
        browser: BrowserChoice,
        selectedProfile: String?,
        access: BrowserAccessState
    ) -> MediaDockErrorDiagnosis? {
        switch access {
        case .permissionDenied(let b, let path):
            return MediaDockErrorDiagnosis(
                category: .browserPermissionDenied,
                headline: "macOS blocked reading \(b.label)’s profile folder",
                explanation: "This app’s running process cannot read \(path) because macOS privacy protection blocked access. Without permission, yt-dlp reports “could not find \(b.rawValue) cookies database” even when \(b.label) is installed.",
                nextStep: "Grant Full Disk Access to this app in System Settings → Privacy & Security → Full Disk Access, reopen the app, then click Recheck Access — or turn off browser cookies.",
                actions: [.openFullDiskAccess, .revealAppInFinder, .recheckBrowserAccess, .retryWithoutCookies]
            )
        case .notInstalled(let b, let path):
            return MediaDockErrorDiagnosis(
                category: .browserProfileMissing,
                headline: "\(b.label) data folder was not found on this Mac",
                explanation: "No \(b.label) profile folder exists at \(path). MediaDock will not silently switch browsers for you.",
                nextStep: "Choose a browser you actually use and sign into YouTube there, or turn off browser cookies.",
                actions: [.openCookies, .retryWithoutCookies]
            )
        case .noProfilesFound(let b, let path):
            return MediaDockErrorDiagnosis(
                category: .browserProfileMissing,
                headline: "No \(b.label) cookie database was found",
                explanation: "\(b.label)’s folder (\(path)) is readable, but no profile cookie database exists yet.",
                nextStep: "Open \(b.label), sign in to YouTube once, and click Recheck Access — or choose another browser.",
                actions: [.recheckBrowserAccess, .openCookies, .retryWithoutCookies]
            )
        case .ready(let b, _, let profiles):
            let chosen = selectedProfile?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if b.supportsNamedProfiles && !chosen.isEmpty && !profiles.contains(where: { $0.directoryName == chosen }) {
                return MediaDockErrorDiagnosis(
                    category: .browserProfileMissing,
                    headline: "Selected \(b.label) profile “\(chosen)” is no longer available",
                    explanation: "MediaDock found \(profiles.count) readable \(b.label) profile(s), but “\(chosen)” does not exist or has no cookie database. MediaDock never switches profiles silently.",
                    nextStep: "Pick one of the available \(b.label) profiles before retrying.",
                    actions: [.openCookies, .recheckBrowserAccess]
                )
            }
            return nil
        }
    }

    static func diagnose(
        runLines: [String],
        exitCode: Int32?,
        source: MediaSource?,
        useCookies: Bool,
        browser: BrowserChoice,
        selectedProfile: String?,
        browserAccess: BrowserAccessState?,
        missingDependencies: [DependencyID]
    ) -> MediaDockErrorDiagnosis {
        let joined = runLines.joined(separator: "\n")
        let lower = joined.lowercased()

        // 1. Missing executable / runtime tools
        if lower.contains("not installed or is not on the app's search path")
            || lower.contains("no such file or directory") && (lower.contains("yt-dlp") || lower.contains("ffmpeg") || lower.contains("deno") || lower.contains("spotdl") || lower.contains("gamdl"))
            || lower.contains("ffmpeg not found")
            || lower.contains("ffprobe and ffmpeg not found")
            || lower.contains("could not launch command")
            || lower.contains("command not found") {
            let missingNames = missingDependencies.map(\.title).joined(separator: ", ")
            let detail = missingNames.isEmpty
                ? "A required media tool (yt-dlp, FFmpeg, Deno, SpotDL, or Gamdl) was not reachable from this app’s search path."
                : "Missing or unreachable tool(s): \(missingNames)."
            return MediaDockErrorDiagnosis(
                category: .missingTool,
                headline: "A required downloader tool is missing",
                explanation: detail,
                nextStep: "Click Install Missing Tools to install what’s missing, or Rescan Tools if you just installed it in Terminal.",
                actions: [.installMissingTools, .rescanTools, .openSetup]
            )
        }

        // 2. Chrome / Browser cookie database errors — separate macOS permission denial from genuinely missing profile
        if lower.contains("could not find") && lower.contains("cookies database")
            || lower.contains("operation not permitted") && lower.contains("cookies")
            || lower.contains("permissionerror") && lower.contains("cookies") {
            if let browserAccess, case .permissionDenied(let b, let path) = browserAccess {
                return MediaDockErrorDiagnosis(
                    category: .browserPermissionDenied,
                    headline: "macOS blocked \(b.label) cookie access",
                    explanation: "yt-dlp reported it could not find \(b.label)’s cookies database because macOS blocked this app from reading \(path).",
                    nextStep: "Add this app in System Settings → Privacy & Security → Full Disk Access, reopen the app, then retry — or switch browsers.",
                    actions: [.openFullDiskAccess, .revealAppInFinder, .recheckBrowserAccess, .openCookies]
                )
            }
            if lower.contains("operation not permitted") || lower.contains("permissionerror") {
                return MediaDockErrorDiagnosis(
                    category: .browserPermissionDenied,
                    headline: "macOS blocked reading \(browser.label)’s cookie database",
                    explanation: "macOS privacy controls prevented yt-dlp (running inside this app) from opening \(browser.label)’s cookie database.",
                    nextStep: "Grant Full Disk Access to this app in System Settings → Privacy & Security, reopen the app, then click Recheck Access.",
                    actions: [.openFullDiskAccess, .revealAppInFinder, .recheckBrowserAccess]
                )
            }
            let profileNote = (selectedProfile?.isEmpty == false) ? " (profile “\(selectedProfile!)”)" : ""
            return MediaDockErrorDiagnosis(
                category: .browserProfileMissing,
                headline: "\(browser.label) profile\(profileNote) has no accessible cookie database",
                explanation: "yt-dlp could not locate a readable \(browser.label) cookies database. If \(browser.label) is installed, macOS may also be hiding its folder from apps without Full Disk Access.",
                nextStep: "Open Choose Browser / Profile to pick a real profile or check Full Disk Access, or turn off browser cookies.",
                actions: [.openCookies, .openFullDiskAccess, .recheckBrowserAccess, .retryWithoutCookies]
            )
        }

        // 3. Keychain / locked browser database
        if lower.contains("find-generic-password")
            || lower.contains("safe storage")
            || lower.contains("user interaction is not allowed")
            || lower.contains("could not decrypt")
            || lower.contains("database is locked")
            || lower.contains("could not copy chrome cookie database") {
            return MediaDockErrorDiagnosis(
                category: .browserKeychainOrLock,
                headline: "\(browser.label) cookies were locked or Keychain access was denied",
                explanation: "macOS Keychain refused the request for \(browser.label)’s cookie encryption key, or \(browser.label) locked its database while open.",
                nextStep: "Allow the macOS Keychain prompt for “\(browser.label) Safe Storage” (or quit \(browser.label) briefly) and try once more.",
                actions: [.retryDownload, .openCookies, .retryWithoutCookies]
            )
        }

        // 4. Expired / rotated browser cookies (e.g. Safari rotated YouTube session)
        if lower.contains("cookies are no longer valid") || lower.contains("likely been rotated") {
            return MediaDockErrorDiagnosis(
                category: .browserCookiesExpired,
                headline: "\(browser.label)’s YouTube cookies expired",
                explanation: "YouTube rejected the session cookies from \(browser.label) because they were rotated or signed out.",
                nextStep: "Open YouTube in \(browser.label) to refresh your sign-in, or pick a different signed-in browser profile.",
                actions: [.openYouTubeInBrowser, .openCookies]
            )
        }

        // 5. YouTube sign-in / anti-bot gate
        if lower.contains("sign in to confirm you")
            || lower.contains("confirm you're not a bot")
            || lower.contains("confirm you’re not a bot")
            || lower.contains("sign in to confirm your age")
            || lower.contains("members-only content")
            || lower.contains("use --cookies-from-browser or --cookies") {
            if !useCookies {
                return MediaDockErrorDiagnosis(
                    category: .youtubeSignInRequired,
                    headline: "YouTube requires sign-in for this request",
                    explanation: "YouTube declined the unsigned request (“Sign in to confirm you’re not a bot”). This is enforced on YouTube’s side—especially over VPNs or shared IPs—and cannot be fixed by reinstalling yt-dlp.",
                    nextStep: "Click Use Browser Sign-In, pick the Chrome (or other browser) profile where you are signed into YouTube, and retry.",
                    actions: [.enableBrowserCookies, .openCookies]
                )
            }
            let profileLabel = (selectedProfile?.isEmpty == false) ? " profile “\(selectedProfile!)”" : ""
            return MediaDockErrorDiagnosis(
                category: .youtubeSignInRequired,
                headline: "YouTube still asked for sign-in with \(browser.label)\(profileLabel)",
                explanation: "The selected browser session did not satisfy YouTube’s sign-in check—that profile may not be signed into YouTube, or YouTube declined the session on its side.",
                nextStep: "Pick the Chrome profile where you are actually signed into YouTube (or sign into youtube.com in that profile) and try again.",
                actions: [.openCookies, .openYouTubeInBrowser]
            )
        }

        // 6. Apple Music auth / cookies.txt errors
        if source == .appleMusic
            || lower.contains("media-user-token")
            || lower.contains("cookies.txt") && (lower.contains("invalid") || lower.contains("expired") || lower.contains("unauthorized")) {
            return MediaDockErrorDiagnosis(
                category: .appleMusicAuthFailure,
                headline: "Apple Music rejected the cookie file",
                explanation: "Gamdl reported a missing or rejected Apple Music session token.",
                nextStep: "Sign in at music.apple.com, export a fresh Netscape cookies.txt file, and select it on the Cookies screen.",
                actions: [.openCookies]
            )
        }

        // 7. Network / DNS / TLS / Timeout errors
        if lower.contains("readtimeout")
            || lower.contains("timed out")
            || lower.contains("connectionerror")
            || lower.contains("nameresolutionerror")
            || lower.contains("temporary failure in name resolution")
            || lower.contains("nodename nor servname provided")
            || lower.contains("failed to resolve")
            || lower.contains("ssl:")
            || lower.contains("tls")
            || lower.contains("unable to download webpage")
            || lower.contains("network is unreachable")
            || lower.contains("connection reset by peer") {
            return MediaDockErrorDiagnosis(
                category: .networkFailure,
                headline: "Network or connection failure",
                explanation: "The downloader could not reach the media server reliably (DNS, TLS, VPN/proxy drop, or timeout).",
                nextStep: "Check that the link opens in your browser or switch VPN route, then click Try Again once.",
                actions: [.retryDownload, .openLinkInBrowser]
            )
        }

        // 8. Service declined / unavailable / HTTP 403 / format unavailable
        if lower.contains("video unavailable")
            || lower.contains("private video")
            || lower.contains("this video is not available")
            || lower.contains("http error 403")
            || lower.contains("requested format is not available")
            || lower.contains("unsupported url") {
            let suggestUpdate = lower.contains("http error 403") || lower.contains("requested format is not available") || lower.contains("unsupported url")
            let lastErrorLine = lastMeaningfulErrorLine(in: runLines)
            return MediaDockErrorDiagnosis(
                category: .serviceDeclined,
                headline: "The media service declined this link",
                explanation: lastErrorLine ?? "The remote site reported that this item is unavailable, restricted, or incompatible with the current extractor.",
                nextStep: suggestUpdate
                    ? "Try updating yt-dlp/tools first, or open the link in your browser to confirm it plays there."
                    : "Open the link in your browser to confirm whether it is still publicly available in your region.",
                actions: suggestUpdate ? [.updateTools, .openLinkInBrowser] : [.openLinkInBrowser]
            )
        }

        // 9. Generic fallback with real error line
        let detail = lastMeaningfulErrorLine(in: runLines)
            ?? "The command stopped with exit status \(exitCode ?? -1)."
        return MediaDockErrorDiagnosis(
            category: .commandFailed,
            headline: "Download or setup command did not finish",
            explanation: detail,
            nextStep: "Check Setup to make sure tools are current, or export the log if you want to inspect the full output.",
            actions: [.updateTools, .openSetup]
        )
    }

    private static func lastMeaningfulErrorLine(in lines: [String]) -> String? {
        for line in lines.reversed() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = trimmed.lowercased()
            if lower.hasPrefix("error:") || lower.contains("error:") || lower.contains("failed") || lower.contains("exception") {
                if !lower.contains("work ended before completion") && !lower.contains("command exited with status") {
                    return String(trimmed.prefix(240))
                }
            }
        }
        return nil
    }
}
