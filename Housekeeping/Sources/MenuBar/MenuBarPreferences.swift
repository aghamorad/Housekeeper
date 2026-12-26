import Combine
import Foundation
import SwiftUI

/// Which boxes appear inside the hovering menu bar panel.
enum MenuBarBox: String, CaseIterable, Identifiable, Codable {
    case vitals
    case networkGraphics
    case topConsumers
    case localModels
    case chat
    case quickActions

    var id: String { rawValue }

    var title: String {
        switch self {
        case .vitals: return "CPU, Memory & Disk"
        case .networkGraphics: return "Network & Graphics"
        case .topConsumers: return "Top Consumers"
        case .localModels: return "Local AI Models"
        case .chat: return "Housekeeper Chat"
        case .quickActions: return "Quick Actions"
        }
    }

    var subtitle: String {
        switch self {
        case .vitals: return "Core gauges for CPU, memory pressure, disk, and battery or cooling."
        case .networkGraphics: return "Network traffic and GPU utilization cards."
        case .topConsumers: return "Apps and processes using the most memory or CPU."
        case .localModels: return "Loaded models across oMLX, Ollama, LM Studio, MLX, and Hermes with quick Unload."
        case .chat: return "Quick question bar and a button to pop out the floating Chat window."
        case .quickActions: return "Open App, Clean RAM, Route Sweep, and Speed Test buttons."
        }
    }

    var icon: String {
        switch self {
        case .vitals: return "gauge.with.dots.needle.33percent"
        case .networkGraphics: return "network"
        case .topConsumers: return "list.bullet.rectangle"
        case .localModels: return "cpu"
        case .chat: return "bubble.left.and.text.bubble.right"
        case .quickActions: return "bolt.fill"
        }
    }

    static let defaultSet: Set<MenuBarBox> = [
        .vitals, .networkGraphics, .topConsumers, .localModels, .chat, .quickActions
    ]
}

enum MenuBarPreset: String, CaseIterable, Identifiable {
    case minimal
    case aiWorkstation
    case full

    var id: String { rawValue }

    var title: String {
        switch self {
        case .minimal: return "Minimal"
        case .aiWorkstation: return "AI Workstation"
        case .full: return "Full"
        }
    }

    var boxes: Set<MenuBarBox> {
        switch self {
        case .minimal: return [.vitals, .chat, .quickActions]
        case .aiWorkstation: return [.vitals, .topConsumers, .localModels, .chat, .quickActions]
        case .full: return Set(MenuBarBox.allCases)
        }
    }
}

/// Shared UserDefaults-backed preferences for which boxes appear in the menu bar panel.
@MainActor
final class MenuBarPreferences: ObservableObject {
    static let shared = MenuBarPreferences()
    static let visibleBoxesKey = "housekeeper.menuBarVisibleBoxes"
    static let cardOpacityKey = "housekeeper.menuBarOpacity"

    @Published private(set) var visibleBoxes: Set<MenuBarBox>
    @Published var cardOpacity: Double {
        didSet {
            let clamped = min(max(cardOpacity, 0.78), 0.96)
            if clamped != cardOpacity {
                cardOpacity = clamped
                return
            }
            UserDefaults.standard.set(clamped, forKey: Self.cardOpacityKey)
        }
    }

    private init() {
        self.visibleBoxes = Self.loadVisibleBoxes(from: .standard)
        if UserDefaults.standard.object(forKey: Self.cardOpacityKey) == nil {
            self.cardOpacity = 0.90
        } else {
            let saved = UserDefaults.standard.double(forKey: Self.cardOpacityKey)
            self.cardOpacity = min(max(saved, 0.78), 0.96)
        }
    }

    static func loadVisibleBoxes(from defaults: UserDefaults) -> Set<MenuBarBox> {
        guard let raw = defaults.stringArray(forKey: visibleBoxesKey) else {
            return MenuBarBox.defaultSet
        }
        let parsed = Set(raw.compactMap(MenuBarBox.init(rawValue:)))
        return parsed.isEmpty ? MenuBarBox.defaultSet : parsed
    }

    func isVisible(_ box: MenuBarBox) -> Bool {
        visibleBoxes.contains(box)
    }

    func setVisible(_ visible: Bool, for box: MenuBarBox) {
        var next = visibleBoxes
        if visible {
            next.insert(box)
        } else {
            // Keep at least one box enabled so the menu bar panel is never blank.
            guard next.count > 1 else { return }
            next.remove(box)
        }
        apply(next)
    }

    func binding(for box: MenuBarBox) -> Binding<Bool> {
        Binding(
            get: { self.isVisible(box) },
            set: { self.setVisible($0, for: box) }
        )
    }

    func applyPreset(_ preset: MenuBarPreset) {
        apply(preset.boxes)
    }

    func resetDefaults() {
        apply(MenuBarBox.defaultSet)
    }

    var activePreset: MenuBarPreset? {
        MenuBarPreset.allCases.first { $0.boxes == visibleBoxes }
    }

    private func apply(_ next: Set<MenuBarBox>) {
        visibleBoxes = next
        let raw = MenuBarBox.allCases.filter(next.contains).map(\.rawValue)
        UserDefaults.standard.set(raw, forKey: Self.visibleBoxesKey)
    }
}
