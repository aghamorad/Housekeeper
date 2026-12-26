// Housekeeping — the octopus in the menu bar
//
// The mark is rendered once into a small set of template images and then played back
// on a timer, rather than being redrawn from SwiftUI on every tick. `ImageRenderer`
// builds a fresh rendering context each call, and the menu bar draws on the same
// thread that draws the windows — twelve of those a second, forever, is a cost that
// buys nothing when the animation is a two-second loop.
//
// The frames are template images, so macOS tints them for the current menu bar and
// the mark works in both appearances without knowing which one is on.

import AppKit
import Combine
import SwiftUI

extension Notification.Name {
    /// Asks the main window to open the housekeeper. Posted rather than called, so the
    /// menu bar does not need a reference to any window or to `AppState`.
    static let housekeepingOpenHousekeeper = Notification.Name("HousekeepingOpenHousekeeper")
    static let housekeepingScanNow = Notification.Name("HousekeepingScanNow")
    static let housekeepingOpenPhone = Notification.Name("HousekeepingOpenPhone")
    static let housekeepingOpenMediaDock = Notification.Name("HousekeepingOpenMediaDock")
    static let housekeepingOpenBookbind = Notification.Name("HousekeepingOpenBookbind")
    static let housekeepingOpenVPNTunnels = Notification.Name("HousekeepingOpenVPNTunnels")
    static let housekeepingOpenDNSSwitcher = Notification.Name("HousekeepingOpenDNSSwitcher")
    static let housekeepingOpenSpeedTest = Notification.Name("HousekeepingOpenSpeedTest")
    static let housekeepingOpenRouteSweep = Notification.Name("HousekeepingOpenRouteSweep")
    static let housekeepingOpenCloudflareVPN = Notification.Name("HousekeepingOpenCloudflareVPN")
    static let housekeepingOpenCleanUp = Notification.Name("HousekeepingOpenCleanUp")
    static let housekeepingOpenLocalModels = Notification.Name("HousekeepingOpenLocalModels")
    static let housekeepingOpenBackgroundActivity = Notification.Name("HousekeepingOpenBackgroundActivity")
    static let housekeepingOpenQuickJump = Notification.Name("HousekeepingOpenQuickJump")
    static let housekeepingSelectAll = Notification.Name("HousekeepingSelectAll")
    static let housekeepingDeselectAll = Notification.Name("HousekeepingDeselectAll")
    /// Opens the housekeeper already holding a topic. The topic itself travels as
    /// the notification's object, because a reading is the reason it was opened.
    static let housekeepingAskAbout = Notification.Name("HousekeepingAskAbout")
    static let housekeepingOpenDisk = Notification.Name("HousekeepingOpenDisk")
    static let housekeepingOpenDriveHealth = Notification.Name("HousekeepingOpenDriveHealth")
    static let housekeepingOpenFanControl = Notification.Name("HousekeepingOpenFanControl")
    static let housekeepingOpenBatteryHealth = Notification.Name("HousekeepingOpenBatteryHealth")
    static let housekeepingOpenUninstaller = Notification.Name("HousekeepingOpenUninstaller")
    static let housekeepingOpenUpdates = Notification.Name("HousekeepingOpenUpdates")
    static let housekeepingOpenPermissionsSetup = Notification.Name("HousekeepingOpenPermissionsSetup")
    /// The panel was dismissed, so the next opening starts at the overview rather
    /// than on whichever page was left behind.
    static let housekeepingPanelClosed = Notification.Name("HousekeepingPanelClosed")
}

/// The menu bar's way back into the main window.
///
/// SwiftUI owns that window, and it will only build another one when it is asked
/// from inside the scene — but the octopus is AppKit and deliberately outlives the
/// window, so the two ends never meet on their own. This is where they do: the
/// window leaves its own `openWindow` action here as it appears, and the menu bar
/// calls it later, long after the view that registered it has gone.
///
/// Work that was asked for while there was no window waits here as well. A
/// notification posted at a scene that does not exist is simply dropped, so the
/// octopus cannot open a window and then shout into it; it hands over the job
/// instead, and the incoming window runs it on the way up.
@MainActor
final class WindowOpener {
    static let shared = WindowOpener()

    private var open: (@MainActor @Sendable () -> Void)?
    private var waiting: (@MainActor @Sendable () -> Void)?
    private(set) var isSuppressingInitialWindow = false
    private var suppressionObservers: [NSObjectProtocol] = []
    private var suppressionToken = UUID()

    private init() {}

    private static func isSettingsWindow(_ window: NSWindow) -> Bool {
        window.identifier?.rawValue.localizedCaseInsensitiveContains("settings") == true
            || window.title == "Settings"
    }

    static func isMainAppWindow(_ window: NSWindow) -> Bool {
        window.level == .normal && window.styleMask.contains(.titled) && !isSettingsWindow(window)
    }

    var hasVisibleMainWindow: Bool {
        NSApp.windows.contains { Self.isMainAppWindow($0) && $0.isVisible && $0.alphaValue > 0.01 }
    }

    /// Suppresses SwiftUI's automatic main window when launched at login or with
    /// `--background`, keeping Housekeeper quietly in the menu bar until asked.
    func beginSilentLaunchSuppression() {
        guard !isSuppressingInitialWindow else { return }
        isSuppressingInitialWindow = true
        let token = UUID()
        suppressionToken = token
        suppressVisibleMainWindows(restoreAlphaAfterOrderOut: false)

        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            NSWindow.didBecomeKeyNotification,
            NSWindow.didBecomeMainNotification,
            NSWindow.didExposeNotification,
            NSWindow.didUpdateNotification,
            NSWindow.didChangeOcclusionStateNotification
        ]
        suppressionObservers = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self, self.isSuppressingInitialWindow,
                          let window = note.object as? NSWindow,
                          Self.isMainAppWindow(window) else { return }
                    window.isRestorable = false
                    window.alphaValue = 0
                    if window.isVisible {
                        window.orderOut(nil)
                    }
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8.0) { [weak self] in
            guard let self, self.isSuppressingInitialWindow, self.suppressionToken == token else { return }
            self.endSilentLaunchSuppression(revealExisting: false)
        }
    }

    func endSilentLaunchSuppression(revealExisting: Bool = false) {
        suppressionToken = UUID()
        isSuppressingInitialWindow = false
        for observer in suppressionObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        suppressionObservers.removeAll()
        if revealExisting {
            for window in NSApp.windows where Self.isMainAppWindow(window) {
                window.alphaValue = 1
            }
        } else {
            suppressVisibleMainWindows(restoreAlphaAfterOrderOut: true)
        }
    }

    func suppressVisibleMainWindows(restoreAlphaAfterOrderOut: Bool = false) {
        for window in NSApp.windows where Self.isMainAppWindow(window) {
            window.isRestorable = false
            window.alphaValue = 0
            window.orderOut(nil)
            if restoreAlphaAfterOrderOut {
                window.alphaValue = 1
            }
        }
    }

    /// Called by the main window as it appears. Kept rather than used, because its
    /// value is entirely in still being here once the window has closed.
    func register(_ open: @escaping @MainActor @Sendable () -> Void) {
        self.open = open
        if isSuppressingInitialWindow {
            suppressVisibleMainWindows(restoreAlphaAfterOrderOut: false)
        } else {
            deliver()
        }
    }

    /// Brings the window back, running `then` once it is there — immediately if it
    /// was only closed or hidden, or when it comes up if it has to be built again.
    func withWindow(_ then: @escaping @MainActor @Sendable () -> Void) {
        endSilentLaunchSuppression(revealExisting: true)
        bringForward()

        if let window = liveWindow() {
            window.alphaValue = 1
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            // An accessory app can be refused the activation it just asked for, and
            // a window ordered front by an app that is not active stays exactly
            // where it was. This is the one case where the window is put in front
            // regardless of who is active, and it is a person's click that asks.
            if !NSApp.isActive { window.orderFrontRegardless() }
            // It is already in the hierarchy, so the view can be told on the next
            // turn of the run loop rather than whenever a new one is built.
            DispatchQueue.main.async(execute: then)
            return
        }

        // Nothing is left to bring back. SwiftUI is the only thing that can build
        // a window, and only when it is asked from inside the scene. The job is
        // kept even when there is no scene to ask yet, so a window that arrives
        // later — from the menu, from the Dock, from a launch — still runs it.
        //
        // A closed SwiftUI window is usually still in `NSApp.windows`, only
        // invisible. Ordering that one front is the reliable way back: it does
        // not depend on the `openWindow` action still being valid after its view
        // was torn down.
        if let dormant = dormantWindow() {
            dormant.alphaValue = 1
            if dormant.isMiniaturized { dormant.deminiaturize(nil) }
            dormant.makeKeyAndOrderFront(nil)
            if !NSApp.isActive { dormant.orderFrontRegardless() }
            DispatchQueue.main.async(execute: then)
            return
        }
        waiting = then
        open?()
    }

    /// A window the app has closed but not released. SwiftUI keeps these around,
    /// and unlike a live window they are not in `liveWindow()`.
    private func dormantWindow() -> NSWindow? {
        NSApp.windows.first { Self.isMainAppWindow($0) }
    }

    /// The window that can actually be shown, which is not the same thing as the
    /// window that can become main.
    ///
    /// A window SwiftUI has finished with stays in `NSApp.windows` with its style
    /// mask intact, so it still answers `canBecomeMain` — it is only no longer
    /// visible. Ordering that one front is why every door in the panel did nothing:
    /// the app activated, a window that draws nothing was brought forward over the
    /// desktop, and the reader was left looking at the screen they started on. The
    /// live window was there the whole time, one entry further down the list — and
    /// when it had been minimized there was no live window to find at all, because
    /// a miniaturized window is not allowed to become main either.
    private func liveWindow() -> NSWindow? {
        let ordinary = NSApp.windows.filter {
            $0.level == .normal && $0.styleMask.contains(.titled)
        }
        if let key = NSApp.keyWindow, ordinary.contains(key), key.isVisible {
            return key
        }
        // A window waiting in the Dock is still the reader's window, and bringing
        // it back is a restore rather than a second window beside it.
        if let asleep = ordinary.first(where: { $0.isMiniaturized }) { return asleep }
        return ordinary.first { $0.isVisible }
    }

    /// A panel click is a person asking for the app, so the activation is allowed
    /// — but `NSApp.activate` alone is not enough for an accessory app on current
    /// macOS, where an unbundled activation request can be ignored silently.
    private func bringForward() {
        NSApp.activate(ignoringOtherApps: true)
        NSRunningApplication.current.activate(options: [.activateIgnoringOtherApps])
    }

    /// Called by the window as it appears, after it has registered.
    private func deliver() {
        guard let waiting else { return }
        self.waiting = nil
        // A turn later, so the window is finished being a window before a sheet is
        // asked of it. Presenting from inside `onAppear` asks too early.
        DispatchQueue.main.async(execute: waiting)
    }
}

/// Transparent borderless panel used for Control-Center-style hovering Liquid Glass
/// modules under the menu bar icon (zero opaque popover frame or arrow box).
private final class FloatingGlassPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class StatusItemController: NSObject {
    static let shared = StatusItemController()

    /// Twenty-four frames at twelve a second is a two-second loop. The mark's breath
    /// and the arms' drift do not divide evenly into two seconds, so the loop has a
    /// seam — it is under half a point at this size, which is below what a menu bar can
    /// show, and the alternative is a frame count in the thousands.
    private static let frameCount = 24
    private static let frameInterval = 1.0 / 12
    private static let markSize: CGFloat = 18
    private static var currentPanelWidth: CGFloat {
        let raw = UserDefaults.standard.string(forKey: MenuBarPanel.menuBarSizeDefaultsKey) ?? ""
        return (MenuBarPanel.MenuBarSize(rawValue: raw) ?? .standard).width
    }

    private var item: NSStatusItem?
    private var timer: Timer?
    private var budgetObserver: AnyCancellable?
    private var healthObserver: AnyCancellable?
    private var blockedAppObserver: AnyCancellable?
    private var pendingResize: DispatchWorkItem?
    private var frames: [NSImage] = []
    private var tick = 0
    private var glassPanel: FloatingGlassPanel?
    private var hostingController: NSHostingController<MenuBarPanel>?
    private var outsideClickMonitor: Any?
    private var escapeKeyMonitor: Any?
    private var lastClose = Date.distantPast
    private var autoPopupGraceUntil = Date.distantPast

    private override init() { super.init() }

    func install() {
        guard item == nil else { return }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.imagePosition = .imageOnly
        item.button?.toolTip = "Housekeeping"
        // The octopus opens a panel now, not a menu. The old menu is still there,
        // one right-click away, for anyone who knows where things live.
        item.button?.target = self
        item.button?.action = #selector(handleClick)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        self.item = item

        frames = buildFrames()
        item.button?.image = frames.first

        // An accessible alert appears only when the lightweight health watcher
        // detects sustained pressure or a downloaded app was just blocked. At rest the item stays icon-only.
        healthObserver = SystemVitals.shared.$healthAlert
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateStatusItemIndicator() }
        blockedAppObserver = BlockedAppWatcher.shared.$pendingApp
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateStatusItemIndicator() }
        BlockedAppWatcher.shared.onBlockedAppDetected = { [weak self] _ in
            guard let self else { return }
            self.autoPopupGraceUntil = Date().addingTimeInterval(1.8)
            if !self.isPanelVisible {
                DispatchQueue.main.async { [weak self] in self?.showPanel(autoPopup: true) }
            }
        }
        BlockedAppWatcher.shared.start()
        SystemVitals.shared.startHealthWatch()

        // The animation follows the motion budget, not the clock. Before 0.20.1 this
        // timer was installed at launch and never stopped: twelve status-bar image
        // swaps a second from login to logout, each one a menu bar redraw, for a
        // reader who was not there. On an otherwise idle Mac that was the single
        // biggest reason Housekeeping sat at a quarter of a core all day. Now the
        // budget says when she moves — while the app is active, while the panel is
        // open, for a moment at launch — and she stands still the rest of the time.
        budgetObserver = MotionBudget.shared.$isTicking
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] ticking in self?.setAnimating(ticking) }
    }

    /// Starts or stops the two-second loop. Stopping parks the mark on its rest
    /// frame rather than leaving whatever frame it happened to be on, so the
    /// still image is always the same still image.
    private func setAnimating(_ animating: Bool) {
        if animating && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            guard timer == nil, frames.count > 1 else { return }
            let timer = Timer(
                timeInterval: Self.frameInterval,
                target: self,
                selector: #selector(advance),
                userInfo: nil,
                repeats: true
            )
            // Common mode, so the octopus keeps moving while a menu is open or the
            // window is being dragged — the two moments a reader is most likely to
            // be looking at her.
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else {
            timer?.invalidate()
            timer = nil
            tick = 0
            item?.button?.image = frames.first
        }
    }

    // MARK: - Drawing

    private func buildFrames() -> [NSImage] {
        // Loads the approved monochrome maid octopus menu bar icon from the new collection.
        // Rendered as a native macOS AppKit template image with isTemplate = true, so macOS
        // dynamically tints it for light and dark menu bars, selection states, and system accents.
        if let template = HousekeeperMascot.loadMenuBarTemplate() {
            template.size = NSSize(width: Self.markSize, height: Self.markSize)
            template.isTemplate = true
            return [template]
        }
        return []
    }

    @objc private func advance() {
        guard frames.count > 1 else { return }
        tick = (tick + 1) % frames.count
        item?.button?.image = frames[tick]
    }

    // MARK: - Visible health & blocked-app signal

    private func updateStatusItemIndicator() {
        guard let item, let button = item.button else { return }
        let blocked = BlockedAppWatcher.shared.pendingApp
        let alert = SystemVitals.shared.healthAlert

        if let blocked {
            button.imagePosition = .imageLeft
            button.attributedTitle = NSAttributedString(
                string: " 1",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11, weight: .bold),
                    .foregroundColor: NSColor.systemOrange
                ]
            )
            button.toolTip = "Housekeeping: \(blocked.name) was blocked by macOS download flag — click to Approve & Open"
            button.setAccessibilityLabel("Housekeeping: 1 downloaded app waiting for approval: \(blocked.name)")
            item.length = NSStatusItem.variableLength
        } else if let alert {
            button.imagePosition = .imageLeft
            button.attributedTitle = NSAttributedString(
                string: " !",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: .bold),
                    .foregroundColor: alert.isCritical ? NSColor.systemRed : NSColor.systemOrange
                ]
            )
            button.toolTip = "Housekeeping: " + alert.title + ". " + alert.explanation
            button.setAccessibilityLabel("Housekeeping health warning: " + alert.title)
            item.length = NSStatusItem.variableLength
        } else {
            button.attributedTitle = NSAttributedString(string: "")
            button.imagePosition = .imageOnly
            button.toolTip = "Housekeeping — no sustained CPU or thermal warning"
            button.setAccessibilityLabel("Housekeeping menu bar item: no sustained CPU or thermal warning")
            item.length = NSStatusItem.squareLength
        }
    }

    // MARK: - The hovering Control-Center Liquid Glass panel

    private var isPanelVisible: Bool {
        glassPanel?.isVisible == true
    }

    @objc private func handleClick() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showMenu()
            return
        }

        if isPanelVisible {
            closePanel()
            return
        }

        guard Date().timeIntervalSince(lastClose) > 0.18 else { return }
        DispatchQueue.main.async { [weak self] in self?.showPanel() }
    }

    func presentPanel() {
        if isPanelVisible {
            closePanel()
            return
        }
        DispatchQueue.main.async { [weak self] in self?.showPanel() }
    }

    private func showPanel(autoPopup: Bool = false) {
        guard let button = item?.button, !isPanelVisible else { return }

        LoginItem.shared.refresh()
        if !autoPopup {
            BlockedAppWatcher.shared.refreshPendingIfNeeded()
        }
        let panel = ensureGlassPanel()

        hostingController?.view.layoutSubtreeIfNeeded()
        let targetWidth = clampedPanelWidth(for: button)
        let fitting = hostingController?.view.fittingSize ?? NSSize(width: targetWidth, height: 640)
        let width = targetWidth
        let height = max(240, min(fitting.height, maxAllowedPanelHeight(for: button)))

        position(panel, relativeTo: button, size: NSSize(width: width, height: height))

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        if !NSApp.isActive || autoPopup {
            panel.orderFrontRegardless()
        }
        button.highlight(true)
        installDismissMonitors()

        DispatchQueue.main.async { [weak self] in
            SystemVitals.shared.start()
            guard let self, let panel = self.glassPanel, panel.isVisible else { return }
            self.hostingController?.view.layoutSubtreeIfNeeded()
            let updated = self.hostingController?.view.fittingSize ?? .zero
            if updated.height > 0 {
                self.resize(to: updated.height)
            }
        }
    }

    private func closePanel() {
        removeDismissMonitors()
        pendingResize?.cancel()
        pendingResize = nil
        glassPanel?.orderOut(nil)
        lastClose = Date()
        item?.button?.highlight(false)
        SystemVitals.shared.stop()
        NotificationCenter.default.post(name: .housekeepingPanelClosed, object: nil)
    }

    private func installDismissMonitors() {
        removeDismissMonitors()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self, Date() >= self.autoPopupGraceUntil else { return }
                self.closePanel()
            }
        }
        escapeKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
            guard let self, let panel = self.glassPanel, panel.isVisible else { return event }
            if event.type == .keyDown, event.keyCode == 53 {
                self.closePanel()
                return nil
            }
            if event.type == .leftMouseDown, event.window !== panel, event.window !== self.item?.button?.window {
                self.closePanel()
            }
            return event
        }
    }

    private func removeDismissMonitors() {
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
        if let monitor = escapeKeyMonitor {
            NSEvent.removeMonitor(monitor)
            escapeKeyMonitor = nil
        }
    }

    private func maxAllowedPanelHeight(for button: NSStatusBarButton) -> CGFloat {
        let screen = button.window?.screen ?? NSScreen.main
        let visibleHeight = screen?.visibleFrame.height ?? 860
        // Cap at 80% of the visible screen height so the panel never eats the display.
        return max(360, min(floor(visibleHeight * 0.80), visibleHeight - 40))
    }

    private func clampedPanelWidth(for button: NSStatusBarButton) -> CGFloat {
        let screen = button.window?.screen ?? NSScreen.main
        let visibleWidth = screen?.visibleFrame.width ?? 1440
        let maxWidth = max(280, min(floor(visibleWidth * 0.46), visibleWidth - 24))
        return min(Self.currentPanelWidth, maxWidth)
    }

    private func position(_ panel: NSPanel, relativeTo button: NSStatusBarButton, size: NSSize) {
        let screen = button.window?.screen ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let buttonRect: NSRect
        if let win = button.window {
            let candidate = win.convertToScreen(button.convert(button.bounds, to: nil))
            // If the status item is currently hidden behind a crowded MacBook notch,
            // anchor neatly near the top-right visible edge so ⇧⌘M always appears on-screen.
            if candidate.width > 0 && candidate.maxX > visible.minX && candidate.minX < visible.maxX {
                buttonRect = candidate
            } else {
                buttonRect = NSRect(x: visible.maxX - 48, y: visible.maxY, width: 28, height: 22)
            }
        } else {
            buttonRect = NSRect(x: visible.maxX - 48, y: visible.maxY, width: 28, height: 22)
        }

        let idealX = buttonRect.midX - size.width / 2
        let clampedX = min(max(idealX, visible.minX + 10), visible.maxX - size.width - 10)
        let topY = min(buttonRect.minY - 6, visible.maxY - 6)
        let originY = max(visible.minY + 10, topY - size.height)
        panel.setFrame(NSRect(x: round(clampedX), y: round(originY), width: ceil(size.width), height: ceil(size.height)), display: true)
    }

    private func ensureGlassPanel() -> FloatingGlassPanel {
        if let glassPanel { return glassPanel }

        let root = MenuBarPanel(
            vitals: SystemVitals.shared,
            loginItem: LoginItem.shared,
            onOpen: { [weak self] in self?.openMainWindow() },
            onScan: { [weak self] in self?.scanNow() },
            onFans: { [weak self] in self?.openFans() },
            onUpdates: { [weak self] in self?.openUpdates() },
            onAsk: { [weak self] in self?.askTheHousekeeper() },
            onMediaDock: { [weak self] in self?.openMediaDock() },
            onBookbind: { [weak self] in self?.openBookbind() },
            onQuit: { NSApp.terminate(nil) },
            onClose: { [weak self] in self?.closePanel() },
            onDisk: { [weak self] in self?.openDisk() },
            onDriveHealth: { [weak self] in self?.openDriveHealth() },
            onBatteryHealth: { [weak self] in self?.openBatteryHealth() },
            onSpeedTest: { [weak self] in self?.openSpeedTest() },
            onRouteSweep: { [weak self] in self?.openRouteSweep() },
            onCloudflareVPN: { [weak self] in self?.openCloudflareVPN() },
            onCleanUp: { [weak self] in self?.openCleanUp() },
            onDNS: { [weak self] in self?.openDNSSwitcher() },
            onVPNTunnels: { [weak self] in self?.openVPNTunnels() },
            onUninstaller: { [weak self] in self?.openUninstaller() },
            onLocalModels: { [weak self] in self?.openLocalModels() },
            onSpoofLocation: { [weak self] in self?.spoofLocation() },
            onBackgroundActivity: { [weak self] in self?.openBackgroundActivity() },
            onExplain: { [weak self] topic in self?.explain(topic) },
            onResize: { [weak self] height in self?.resize(to: height) }
        )

        let controller = NSHostingController(rootView: root)
        controller.view.wantsLayer = true
        controller.view.layer?.backgroundColor = NSColor.clear.cgColor

        let panel = FloatingGlassPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.currentPanelWidth, height: 640),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .popUpMenu
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.contentViewController = controller

        self.hostingController = controller
        self.glassPanel = panel
        return panel
    }

    private func resize(to height: CGFloat) {
        guard let panel = glassPanel, panel.isVisible else { return }
        let targetWidth = item?.button.map { clampedPanelWidth(for: $0) } ?? Self.currentPanelWidth
        let maxHeight = item?.button.map { maxAllowedPanelHeight(for: $0) } ?? 720
        let targetHeight = height > 0 ? min(ceil(height), maxHeight) : min(panel.frame.height, maxHeight)
        guard abs(panel.frame.height - targetHeight) > 1 || abs(panel.frame.width - targetWidth) > 1 else { return }

        pendingResize?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let panel = self.glassPanel, panel.isVisible else { return }
            let screen = self.item?.button?.window?.screen ?? NSScreen.main
            let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let width = self.item?.button.map { self.clampedPanelWidth(for: $0) } ?? Self.currentPanelWidth
            let clampedHeight = min(targetHeight, self.item?.button.map { self.maxAllowedPanelHeight(for: $0) } ?? maxHeight)
            guard abs(panel.frame.height - clampedHeight) > 1 || abs(panel.frame.width - width) > 1 else { return }
            var frame = panel.frame
            let topEdge = min(frame.maxY, visible.maxY - 6)
            let rightEdge = min(frame.maxX, visible.maxX - 12)
            frame.size.width = width
            frame.size.height = clampedHeight
            frame.origin.x = min(max(visible.minX + 12, rightEdge - width), visible.maxX - width - 12)
            frame.origin.y = max(visible.minY + 12, topEdge - clampedHeight)
            panel.setFrame(frame, display: true, animate: false)
        }
        pendingResize = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    private func explain(_ topic: HousekeeperTopic) {
        // The sheet belongs to the window, so the window has to be there first —
        // and the topic has to survive that wait, which is why it rides along.
        WindowOpener.shared.withWindow {
            NotificationCenter.default.post(name: .housekeepingAskAbout, object: topic)
        }
    }

    private func openDisk() {
        WindowOpener.shared.withWindow {
            NotificationCenter.default.post(name: .housekeepingOpenDisk, object: nil)
        }
    }

    private func openDriveHealth() {
        WindowOpener.shared.withWindow {
            NotificationCenter.default.post(name: .housekeepingOpenDriveHealth, object: nil)
        }
    }

    private func openFans() {
        WindowOpener.shared.withWindow {
            NotificationCenter.default.post(name: .housekeepingOpenFanControl, object: nil)
        }
    }

    private func openBatteryHealth() {
        WindowOpener.shared.withWindow {
            NotificationCenter.default.post(name: .housekeepingOpenBatteryHealth, object: nil)
        }
    }

    private func openUpdates() {
        WindowOpener.shared.withWindow {
            NotificationCenter.default.post(name: .housekeepingOpenUpdates, object: nil)
        }
    }

    /// Right-click keeps the old menu. `popUp` draws it at the button without
    /// leaving it attached to the status item, which would take the left click back.
    private func showMenu() {
        guard let button = item?.button else { return }
        closePanel()
        let menu = buildMenu()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    // MARK: - The menu

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()

        let current = SystemVitals.shared.healthAlert
        let status = NSMenuItem(
            title: current?.title ?? "No sustained CPU or thermal warning",
            action: nil, keyEquivalent: ""
        )
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(entry("Refresh Health Status", #selector(refreshHealthMenu)))
        menu.addItem(.separator())
        menu.addItem(entry("Open Housekeeper", #selector(openMainWindow)))
        menu.addItem(entry("Talk to the Housekeeper", #selector(askTheHousekeeper)))
        menu.addItem(.separator())
        menu.addItem(entry("Clean Up…", #selector(openCleanUp)))
        menu.addItem(entry("Scan My Mac", #selector(scanNow)))
        menu.addItem(entry("Space Lens…", #selector(openDiskMenu)))
        menu.addItem(entry("App Uninstaller…", #selector(openUninstaller)))
        menu.addItem(entry("Update Apps…", #selector(openUpdatesMenu)))
        menu.addItem(.separator())
        menu.addItem(entry("Cooling & Fans…", #selector(openFansMenu)))
        menu.addItem(entry("Battery Health…", #selector(openBatteryHealthMenu)))
        menu.addItem(entry("Background Activity…", #selector(openBackgroundActivity)))
        menu.addItem(entry("Local AI Models…", #selector(openLocalModels)))
        menu.addItem(.separator())
        menu.addItem(entry("Cloudflare Clean VPN…", #selector(openCloudflareVPN)))
        menu.addItem(entry("Route Sweep…", #selector(openRouteSweep)))
        menu.addItem(entry("Speed Test…", #selector(openSpeedTest)))
        menu.addItem(entry("VPN Tunnels…", #selector(openVPNTunnels)))
        menu.addItem(entry("DNS Easy Switcher…", #selector(openDNSSwitcher)))
        menu.addItem(entry("Spoof Location…", #selector(spoofLocation)))
        menu.addItem(.separator())
        menu.addItem(entry("MediaDock 9…", #selector(openMediaDock)))
        menu.addItem(entry("Bookbind…", #selector(openBookbind)))
        menu.addItem(.separator())
        menu.addItem(entry("Quit Housekeeper", #selector(quit)))

        return menu
    }

    private func entry(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func refreshHealthMenu() {
        SystemVitals.shared.refreshHealthWatch()
    }

    @objc private func openMainWindow() {
        WindowOpener.shared.withWindow {}
    }

    @objc private func askTheHousekeeper() {
        // The sheet belongs to the window, so the window has to be there first.
        // The notification is posted once it is — which may be a launch away if the
        // last window was closed, and posting it any earlier would be posting it
        // into nothing.
        WindowOpener.shared.withWindow {
            NotificationCenter.default.post(name: .housekeepingOpenHousekeeper, object: nil)
        }
    }

    @objc private func scanNow() {
        WindowOpener.shared.withWindow {
            NotificationCenter.default.post(name: .housekeepingScanNow, object: nil)
        }
    }

    @objc private func openUninstaller() {
        WindowOpener.shared.withWindow {
            NotificationCenter.default.post(name: .housekeepingOpenUninstaller, object: nil)
        }
    }

    @objc private func openBatteryHealthMenu() {
        openBatteryHealth()
    }

    @objc private func spoofLocation() {
        WindowOpener.shared.withWindow {
            NotificationCenter.default.post(name: .housekeepingOpenPhone, object: nil)
        }
    }

    @objc private func openMediaDock() {
        WindowOpener.shared.withWindow {
            NotificationCenter.default.post(name: .housekeepingOpenMediaDock, object: nil)
        }
    }

    @objc private func openBookbind() {
        WindowOpener.shared.withWindow {
            NotificationCenter.default.post(name: .housekeepingOpenBookbind, object: nil)
        }
    }

    @objc private func openVPNTunnels() {
        WindowOpener.shared.withWindow {
            NotificationCenter.default.post(name: .housekeepingOpenVPNTunnels, object: nil)
        }
    }

    @objc private func openDNSSwitcher() {
        WindowOpener.shared.withWindow {
            NotificationCenter.default.post(name: .housekeepingOpenDNSSwitcher, object: nil)
        }
    }

    @objc private func openSpeedTest() {
        WindowOpener.shared.withWindow {
            NotificationCenter.default.post(name: .housekeepingOpenSpeedTest, object: nil)
        }
    }

    @objc private func openRouteSweep() {
        WindowOpener.shared.withWindow {
            NotificationCenter.default.post(name: .housekeepingOpenRouteSweep, object: nil)
        }
    }

    @objc private func openCloudflareVPN() {
        WindowOpener.shared.withWindow {
            NotificationCenter.default.post(name: .housekeepingOpenCloudflareVPN, object: nil)
        }
    }

    @objc private func openCleanUp() {
        WindowOpener.shared.withWindow {
            NotificationCenter.default.post(name: .housekeepingOpenCleanUp, object: nil)
        }
    }

    @objc private func openLocalModels() {
        WindowOpener.shared.withWindow {
            NotificationCenter.default.post(name: .housekeepingOpenLocalModels, object: nil)
        }
    }

    @objc private func openBackgroundActivity() {
        WindowOpener.shared.withWindow {
            NotificationCenter.default.post(name: .housekeepingOpenBackgroundActivity, object: nil)
        }
    }

    @objc private func openDiskMenu() {
        openDisk()
    }

    @objc private func openFansMenu() {
        openFans()
    }

    @objc private func openUpdatesMenu() {
        openUpdates()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
