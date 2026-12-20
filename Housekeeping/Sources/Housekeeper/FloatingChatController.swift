import AppKit
import SwiftUI

/// Borderless translucent Liquid Glass utility window for Housekeeper Chat.
/// Matches Housekeeper's maroon Liquid Glass aesthetic, is draggable & resizable,
/// stays open until explicitly closed with ×, and supports Pin on Top + Dock.
private final class FloatingChatPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class FloatingChatController: NSObject, NSWindowDelegate, ObservableObject {
    static let shared = FloatingChatController()
    static let pinnedDefaultsKey = "housekeeper.floatingChatPinned"
    private static let frameAutosaveName = "HousekeeperFloatingChat.v2"

    @Published var isPinned: Bool {
        didSet {
            UserDefaults.standard.set(isPinned, forKey: Self.pinnedDefaultsKey)
            panel?.level = isPinned ? .floating : .normal
        }
    }
    @Published private(set) var isOpen = false

    private weak var appState: AppState?
    private var panel: FloatingChatPanel?

    private override init() {
        if UserDefaults.standard.object(forKey: Self.pinnedDefaultsKey) == nil {
            self.isPinned = true
        } else {
            self.isPinned = UserDefaults.standard.bool(forKey: Self.pinnedDefaultsKey)
        }
        super.init()
    }

    func configure(appState: AppState) {
        self.appState = appState
    }

    func open(prompt: String? = nil) {
        let panel = ensurePanel()
        panel.level = isPinned ? .floating : .normal
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        isOpen = true

        if let trimmed = prompt?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                Housekeeper.shared.ask(trimmed)
            }
        }
    }

    func close() {
        panel?.orderOut(nil)
        isOpen = false
    }

    func toggle() {
        if panel?.isVisible == true {
            close()
        } else {
            open()
        }
    }

    func dockToMainWindow() {
        close()
        WindowOpener.shared.withWindow { [weak self] in
            self?.appState?.showHousekeeper = true
        }
    }

    func windowWillClose(_ notification: Notification) {
        isOpen = false
    }

    private func ensurePanel() -> FloatingChatPanel {
        if let panel { return panel }

        let fallbackAppState = AppState()
        let activeAppState = appState ?? fallbackAppState

        let root = FloatingChatShellView(
            controller: self,
            appState: activeAppState
        )

        let controller = NSHostingController(rootView: root)
        controller.view.wantsLayer = true
        controller.view.layer?.backgroundColor = NSColor.clear.cgColor

        let defaultSize = NSSize(width: 480, height: 660)
        let panel = FloatingChatPanel(
            contentRect: NSRect(origin: .zero, size: defaultSize),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = "Housekeeper Chat"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.minSize = NSSize(width: 390, height: 480)
        panel.level = isPinned ? .floating : .normal
        panel.delegate = self
        panel.contentViewController = controller

        if !panel.setFrameUsingName(Self.frameAutosaveName) {
            if let visible = NSScreen.main?.visibleFrame {
                let width = min(defaultSize.width, max(390, visible.width - 40))
                let height = min(defaultSize.height, max(480, visible.height - 60))
                let x = visible.maxX - width - 24
                let y = visible.maxY - height - 24
                panel.setFrame(NSRect(x: max(visible.minX + 20, x), y: max(visible.minY + 20, y), width: width, height: height), display: true)
            } else {
                panel.center()
            }
        }
        panel.setFrameAutosaveName(Self.frameAutosaveName)

        self.panel = panel
        return panel
    }
}

private struct FloatingChatShellView: View {
    @ObservedObject var controller: FloatingChatController
    @ObservedObject var appState: AppState
    @ObservedObject private var menuBarPrefs = MenuBarPreferences.shared
    @AppStorage(TextZoom.defaultsKey) private var textZoomStep = 0

    var body: some View {
        let scale = TextZoom.scale(for: textZoomStep)
        let shellShape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        let surfaceOpacity = min(0.96, max(0.58, menuBarPrefs.cardOpacity + 0.24))

        VStack(spacing: 0) {
            // Matching maroon Liquid Glass draggable header with crisp inset controls.
            HStack(spacing: 10) {
                Button {
                    controller.close()
                } label: {
                    Image(systemName: "xmark")
                        .zoomSystemFont(size: 10, weight: .bold)
                        .foregroundStyle(HousekeepingInk.text.opacity(0.9))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.white.opacity(0.10)))
                }
                .buttonStyle(.plain)
                .help("Close floating chat")

                if let mascot = HousekeeperMascot.loadMacCleaning() ?? HousekeeperMascot.loadOriginalMascot() {
                    Image(nsImage: mascot)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 28, height: 28)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("Housekeeper")
                        .zoomSystemFont(size: 13.5, weight: .bold, design: .rounded)
                        .foregroundStyle(HousekeepingInk.text)
                        .lineLimit(1)
                    Text("Floating Chat")
                        .zoomSystemFont(size: 10, weight: .medium, design: .rounded)
                        .foregroundStyle(HousekeepingInk.secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                Button {
                    controller.isPinned.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: controller.isPinned ? "pin.fill" : "pin")
                            .zoomSystemFont(size: 10, weight: .semibold)
                        Text(controller.isPinned ? "Pinned" : "Pin")
                            .zoomSystemFont(size: 10.5, weight: .semibold, design: .rounded)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        Capsule().fill(
                            controller.isPinned
                                ? HousekeepingInk.redLifted.opacity(0.28)
                                : Color.white.opacity(0.08)
                        )
                    )
                    .foregroundStyle(controller.isPinned ? HousekeepingInk.redLifted : HousekeepingInk.text.opacity(0.82))
                    .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(.plain)
                .help(controller.isPinned ? "Floating above other windows. Click to let it go behind." : "Keep floating above other windows.")

                Button {
                    controller.dockToMainWindow()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                            .zoomSystemFont(size: 9.5, weight: .semibold)
                        Text("Dock")
                            .zoomSystemFont(size: 10.5, weight: .medium, design: .rounded)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
                    .foregroundStyle(HousekeepingInk.text.opacity(0.82))
                    .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(.plain)
                .help("Close floating chat and open it inside the main Housekeeper window.")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Color.black.opacity(0.14))

            Rectangle()
                .fill(Color.white.opacity(0.10))
                .frame(height: 0.75)

            HousekeeperView(isFloating: true)
                .environmentObject(appState)
                .environment(\.uiStyle, UIStyle.resolve(appState.currentTheme, textScale: scale))
                .environment(\.textZoomScale, scale)
        }
        .frame(minWidth: 390, minHeight: 480)
        .background(
            shellShape
                .fill(HousekeepingInk.surface.opacity(surfaceOpacity))
        )
        .clipShape(shellShape)
        .liquidGlassChrome(
            in: shellShape,
            tint: HousekeepingInk.red.opacity(0.45)
        )
        .overlay(
            shellShape
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.30), HousekeepingInk.redLifted.opacity(0.20), Color.white.opacity(0.07)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.9
                )
        )
        .environment(\.colorScheme, .dark)
    }
}
