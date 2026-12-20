import AppKit
import SwiftUI

/// Borderless-feeling floating utility window for Housekeeper Chat.
/// Draggable, resizable, stays open until explicitly closed with ×, and
/// supports an always-on-top Pin toggle plus docking back into the main window.
private final class FloatingChatPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class FloatingChatController: NSObject, NSWindowDelegate, ObservableObject {
    static let shared = FloatingChatController()
    static let pinnedDefaultsKey = "housekeeper.floatingChatPinned"
    private static let frameAutosaveName = "HousekeeperFloatingChat"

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

        let panel = FloatingChatPanel(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 640),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = "Housekeeper Chat"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.minSize = NSSize(width: 360, height: 420)
        panel.level = isPinned ? .floating : .normal
        panel.delegate = self
        panel.contentViewController = controller

        if !panel.setFrameUsingName(Self.frameAutosaveName) {
            if let visible = NSScreen.main?.visibleFrame {
                let x = visible.maxX - 480
                let y = visible.maxY - 660
                panel.setFrameOrigin(NSPoint(x: max(visible.minX + 20, x), y: max(visible.minY + 20, y)))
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
    @AppStorage(TextZoom.defaultsKey) private var textZoomStep = 0

    var body: some View {
        let scale = TextZoom.scale(for: textZoomStep)
        VStack(spacing: 0) {
            // Compact draggable utility bar with Pin on Top & Dock back controls.
            HStack(spacing: 8) {
                // Leave room for macOS native traffic-light close button on the left.
                Spacer().frame(width: 64)

                Text("Housekeeper Chat")
                    .zoomSystemFont(size: 12, weight: .semibold, design: .rounded)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer()

                Button {
                    controller.isPinned.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: controller.isPinned ? "pin.fill" : "pin")
                            .zoomSystemFont(size: 10.5, weight: .semibold)
                        Text(controller.isPinned ? "Pinned" : "Pin")
                            .zoomSystemFont(size: 10.5, weight: .semibold, design: .rounded)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule().fill(
                            controller.isPinned
                                ? HousekeepingInk.redLifted.opacity(0.24)
                                : Color.primary.opacity(0.08)
                        )
                    )
                    .foregroundStyle(controller.isPinned ? HousekeepingInk.redLifted : .secondary)
                }
                .buttonStyle(.plain)
                .help(controller.isPinned ? "Floating above other windows. Click to let it go behind." : "Keep floating above other windows.")

                Button {
                    controller.dockToMainWindow()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                            .zoomSystemFont(size: 10, weight: .semibold)
                        Text("Dock")
                            .zoomSystemFont(size: 10.5, weight: .medium, design: .rounded)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Close floating chat and open it inside the main Housekeeper window.")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)

            Divider().opacity(0.5)

            HousekeeperView()
                .environmentObject(appState)
                .environment(\.uiStyle, UIStyle.resolve(appState.currentTheme, textScale: scale))
                .environment(\.textZoomScale, scale)
        }
        .frame(minWidth: 360, minHeight: 420)
    }
}
