// Housekeeping — AppDelegate
// Handles app lifecycle and permissions

import Foundation
import Cocoa

class AppDelegate: NSObject, NSApplicationDelegate {

    private var keyMonitor: Any?

    func applicationWillFinishLaunching(_ notification: Notification) {
        if LaunchBehavior.shouldStartInMenuBarOnly(notification: nil) {
            WindowOpener.shared.beginSilentLaunchSuppression()
        }
    }

    @MainActor
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let owner = RouteEngine.tunnelOwner else { return .terminateNow }
        owner.stop()
        Task { @MainActor in
            await owner.waitForIdle()
            // If cleanup failed, keep the warning visible. A second explicit
            // quit can leave the connection under the VPN client's control.
            if case .disconnectFailed = owner.stopReason {
                sender.reply(toApplicationShouldTerminate: false)
            } else {
                sender.reply(toApplicationShouldTerminate: true)
            }
        }
        return .terminateLater
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // One window, and only one. Left on, macOS adds window tabbing, which
        // puts "Show Tab Bar" and "Show All Tabs" in the View menu as disabled
        // items — a menu of things this app does not do.
        NSWindow.allowsAutomaticWindowTabbing = false

        // Prevent macOS reboot/resume from reopening the main window in full screen
        // and honor silent menu-bar-only startup at login.
        if LaunchBehavior.shouldStartInMenuBarOnly(notification: notification) {
            WindowOpener.shared.beginSilentLaunchSuppression()
        }
        disableMainWindowRestoration()

        // A sheet must not be able to hold the app open.
        allowQuittingThroughSheets()

        // Load rules
        RuleEngine.shared.loadRules()

        // Do NOT assign `NSApp.applicationIconImage` at runtime: on macOS 26/27
        // setting a dynamic NSImage bypasses the Liquid Glass bundle icon pipeline
        // and puts the Dock icon inside a white squircle-jail box.
        StatusItemController.shared.install()
        DockVisibility.applySavedPreference()
        installKeyboardShortcuts()
        // SwiftUI may finish building its WindowGroup scene after this
        // delegate callback; re-assert the saved policy once the scene is up
        // so a menu-bar-only app never lingers as a regular Dock app.
        DispatchQueue.main.async { DockVisibility.applySavedPreference() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            DockVisibility.applySavedPreference()
        }
    }

    /// ⌘= / ⌘+ / ⌘- / ⌘0 for app-wide text zoom, and ⌥⌘S to hide or show
    /// the sidebar. A local event monitor works even when Housekeeper is
    /// menu-bar-only and has no active menu-bar shortcuts.
    private func installKeyboardShortcuts() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard flags.contains(.command), !flags.contains(.control) else { return event }

            if flags.contains(.option) {
                // ⌥⌘S — hide / show the sidebar.
                if event.keyCode == 1, !flags.contains(.shift) {
                    let key = "housekeeper.sidebarHidden"
                    let defaults = UserDefaults.standard
                    defaults.set(!defaults.bool(forKey: key), forKey: key)
                    return nil
                }
                // ⌥⌘0 — reset text size (⌘0 stays Dashboard).
                if event.keyCode == 29 || event.keyCode == 82 {
                    TextZoom.reset()
                    return nil
                }
                return event
            }

            switch event.keyCode {
            case 24, 69:            // = / +, keypad +
                TextZoom.step(by: 1)
                return nil
            case 27, 78:            // - / keypad -
                TextZoom.step(by: -1)
                return nil
            default:
                return event
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        SpeedTestEngine.shared.cancel()

        // The housekeeper's runtime is a child process holding most of a gigabyte
        // while it is up, and it is nobody else's to shut down. Left alone it outlives
        // the app that started it, still resident and still listening, with nothing
        // left running that knows it is there.
        // Bounded, and short. A quit that sits on a child process for seconds
        // reads as a hang; the child is killed at the end of the wait either way.
        Housekeeper.shared.server.stopAndWait(timeout: 1.2)

        // The fake-location session is the same shape of thing: a child process
        // holding a phone somewhere it is not. It ends with the app.
        PhoneTool.endSession()

        // Bookbind's engine, too. It watches this process and would quit on its
        // own, but saying so here is quicker and does not depend on it noticing.
        BookbindEngine.current?.stop()
    }

    @MainActor
    private func disableMainWindowRestoration() {
        for window in NSApp.windows where window.level == .normal {
            Self.configureMainWindow(window)
        }
        for name in [
            NSWindow.didBecomeMainNotification,
            NSWindow.willEnterFullScreenNotification,
            NSWindow.didExitFullScreenNotification
        ] {
            NotificationCenter.default.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { notification in
                MainActor.assumeIsolated {
                    guard let window = notification.object as? NSWindow else { return }
                    Self.configureMainWindow(window)
                }
            }
        }
    }

    private static let floatingHeaderToolbarIdentifier = NSToolbar.Identifier("HousekeeperFloatingHeader")

    @MainActor
    static func configureMainWindow(_ window: NSWindow, isRetro: Bool? = nil) {
        window.isRestorable = false
        guard window.styleMask.contains(.titled), window.level == .normal else { return }
        // Settings windows stay compact; the primary workspace window supports full native macOS Full Screen.
        let isSettings = window.identifier?.rawValue.localizedCaseInsensitiveContains("settings") == true
            || window.title == "Settings"
        guard !isSettings else { return }
        if WindowOpener.shared.isSuppressingInitialWindow {
            window.alphaValue = 0
            window.orderOut(nil)
            return
        }
        let retro = false
        let inFullScreen = window.styleMask.contains(.fullScreen)

        window.styleMask.insert([.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView])
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.titleVisibility = .hidden
        // Keep dragging anchored to the unified titlebar strip rather than the full
        // SwiftUI content tree: enabling `isMovableByWindowBackground` forces AppKit's
        // `_resetDragMargins` to rebuild RenderBox opaque-descendant regions across
        // the entire window on every display cycle (~50% CPU when animating).
        window.isMovableByWindowBackground = false
        window.isOpaque = inFullScreen
        window.backgroundColor = inFullScreen
            ? NSColor(srgbRed: 38/255, green: 10/255, blue: 12/255, alpha: 1)
            : .clear
        window.hasShadow = false
        window.collectionBehavior.remove(.fullScreenAuxiliary)
        window.collectionBehavior.remove(.fullScreenNone)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.standardWindowButton(.zoomButton)?.isEnabled = true
        window.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)

        // In Liquid Glass mode, the sidebar is a floating 28pt continuous-corner sheet
        // inset by 6pt. Without a unified NSToolbar, AppKit anchors the traffic lights
        // at (10, 7) from the window edge — leaving the red close button poking outside
        // the rounded corner. An empty unified NSToolbar places the traffic lights at
        // native macOS unified inset (19, 19), cleanly centered inside the corner.
        if retro || inFullScreen {
            if window.toolbar != nil {
                window.toolbar = nil
            }
        } else {
            if window.toolbar?.identifier != floatingHeaderToolbarIdentifier {
                let toolbar = NSToolbar(identifier: floatingHeaderToolbarIdentifier)
                toolbar.allowsUserCustomization = false
                toolbar.autosavesConfiguration = false
                window.toolbar = toolbar
            }
            if window.toolbarStyle != .unified {
                window.toolbarStyle = .unified
            }
        }
        Self.clearTitlebarChrome(in: window)
    }

    static func clearTitlebarChrome(in window: NSWindow) {
        guard let themeFrame = window.contentView?.superview else { return }
        for subview in themeFrame.subviews {
            let className = NSStringFromClass(type(of: subview))
            if className.contains("TitlebarContainer") {
                subview.wantsLayer = true
                subview.layer?.backgroundColor = NSColor.clear.cgColor
                for child in subview.subviews {
                    let childClass = NSStringFromClass(type(of: child))
                    if child is NSVisualEffectView
                        || childClass.contains("Backdrop")
                        || childClass.contains("Background")
                        || childClass.contains("Decoration")
                        || childClass.contains("ToolbarView") {
                        child.isHidden = true
                    } else if childClass.contains("TitlebarView") {
                        child.wantsLayer = true
                        child.layer?.backgroundColor = NSColor.clear.cgColor
                        for grand in child.subviews {
                            let grandClass = NSStringFromClass(type(of: grand))
                            if grand is NSVisualEffectView || grandClass.contains("ToolbarView") {
                                grand.isHidden = true
                            }
                        }
                    }
                }
            }
        }
    }

    /// Lets the app be quit while one of its own sheets is open.
    ///
    /// A sheet is a modal window, and a modal window refuses application
    /// termination unless it is told otherwise — `NSWindow`'s
    /// `preventsApplicationTerminationWhenModal` is `true` by default. That default
    /// is there to protect a dialog that would throw away a half-finished answer.
    /// Nothing here is that: every sheet in this app is a place the reader can
    /// simply leave, so leaving is what quitting should mean. Without this, ⌘Q and
    /// Quit in both menus do nothing whatsoever until the sheet is dismissed, and
    /// the app looks hung at exactly the moment someone is trying to shut it down.
    private func allowQuittingThroughSheets() {
        NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { notification in
            (notification.object as? NSWindow)?.preventsApplicationTerminationWhenModal = false
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Three states, and the old two-line version only covered two of them.
        // Minimised and hidden windows come back with `deminiaturize` and
        // `makeKeyAndOrderFront`; a window that was closed outright is gone, and
        // there is nothing left to order front — clicking the Dock tile did
        // nothing, which reads as the app being broken. `WindowOpener` knows how
        // to ask SwiftUI for a new one, so the reopen goes through it either way.
        WindowOpener.shared.withWindow {}
        sender.activate(ignoringOtherApps: true)
        return true
    }

}

/// Detects login-item / reboot-resume launches so Housekeeper stays quietly in
/// the menu bar instead of popping open its main window when the Mac restarts.
@MainActor
enum LaunchBehavior {
    static let startInMenuBarAtLoginKey = "housekeeping.startInMenuBarAtLogin"
    private static var cachedParentASNChecked = false
    private static var cachedParentASN: String?
    private static var latchedSilentLaunch = false

    static var startInMenuBarAtLogin: Bool {
        let defaults = UserDefaults.standard
        return defaults.object(forKey: startInMenuBarAtLoginKey) == nil
            || defaults.bool(forKey: startInMenuBarAtLoginKey)
    }

    static func shouldStartInMenuBarOnly(notification: Notification?) -> Bool {
        if latchedSilentLaunch {
            return true
        }
        let args = ProcessInfo.processInfo.arguments
        let appleEventProp: UInt32? = {
            guard let event = NSAppleEventManager.shared().currentAppleEvent,
                  event.eventID == AEEventID(kAEOpenApplication),
                  let prop = event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue else {
                return nil
            }
            return UInt32(prop)
        }()
        let launchIsDefault = notification?.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool
        let parentASN = currentParentASN()

        let silent = LaunchBehaviorPolicy.shouldStartInMenuBarOnly(
            arguments: args,
            startInMenuBarAtLogin: startInMenuBarAtLogin,
            appleEventProp: appleEventProp,
            launchIsDefault: launchIsDefault,
            parentASN: parentASN
        )
        if silent {
            latchedSilentLaunch = true
        }
        return silent
    }

    private static func currentParentASN() -> String? {
        if cachedParentASNChecked {
            return cachedParentASN
        }
        cachedParentASNChecked = true
        let lsappinfo = "/usr/bin/lsappinfo"
        guard FileManager.default.isExecutableFile(atPath: lsappinfo) else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: lsappinfo)
        process.arguments = ["info", "-only", "ParentASN", "pid:\(getpid())"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do {
            try process.run()
        } catch {
            return nil
        }
        if done.wait(timeout: .now() + .milliseconds(400)) == .timedOut {
            process.terminate()
            _ = done.wait(timeout: .now() + .milliseconds(100))
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let output = String(data: data, encoding: .utf8) ?? ""
        cachedParentASN = LaunchBehaviorPolicy.parseParentASN(fromLsappinfoOutput: output)
        return cachedParentASN
    }
}

/// The menu-bar item is installed before the Dock can be hidden. Accessory mode
/// keeps windows usable while removing the Dock and Command-Tab entry.
@MainActor
enum DockVisibility {
    static let defaultsKey = "housekeeping.showInDock"

    static func applySavedPreference() {
        let defaults = UserDefaults.standard
        let show = defaults.object(forKey: defaultsKey) == nil || defaults.bool(forKey: defaultsKey)
        apply(showInDock: show)
    }

    static func apply(showInDock: Bool) {
        let policy: NSApplication.ActivationPolicy = showInDock ? .regular : .accessory
        if !showInDock { DockRecentApps.removeHousekeeper() }
        guard NSApp.activationPolicy() != policy else { return }
        let suppressing = WindowOpener.shared.isSuppressingInitialWindow
        let windows = suppressing ? [] : NSApp.windows.filter { $0.isVisible && $0.level == .normal }
        let keyWindow = suppressing ? nil : NSApp.keyWindow
        NSApp.setActivationPolicy(policy)
        // Changing activation policy can reorder windows. Preserve the current
        // workspace and Settings window without opening a closed or suppressed window.
        DispatchQueue.main.async {
            guard !WindowOpener.shared.isSuppressingInitialWindow else { return }
            for window in windows { window.orderFront(nil) }
            if let keyWindow, windows.contains(keyWindow) {
                keyWindow.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

}

/// A menu-bar-only app must not leave a stale icon in the Dock's Recent
/// Applications list. macOS records every launched app there, independently of
/// the activation policy, so the entry is removed from the Dock's own
/// preferences and the Dock is asked to reload (only when something changed).
@MainActor
enum DockRecentApps {
    private static let domain = "com.apple.dock" as CFString
    private static let key = "recent-apps" as CFString

    static func removeHousekeeper() {
        guard let current = CFPreferencesCopyAppValue(key, domain) as? [[String: Any]],
              !current.isEmpty else { return }
        let filtered = DockRecentsPolicy.filteredRecentApps(
            current,
            bundleIdentifier: Bundle.main.bundleIdentifier ?? "com.housekeeping.app",
            appPath: Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL.path
        )
        guard filtered.count != current.count else { return }
        CFPreferencesSetAppValue(key, filtered as NSArray, domain)
        CFPreferencesAppSynchronize(domain)
        guard let dock = NSRunningApplication.runningApplications(
            withBundleIdentifier: "com.apple.dock").first else { return }
        // Dock relaunches itself automatically; this is the only way macOS
        // re-reads its recent-applications list after a preference edit.
        dock.terminate()
    }
}
