import Foundation
import SwiftUI

/// App-wide text zoom.
///
/// SwiftUI's `dynamicTypeSize` only scales text that uses relative text
/// styles; Housekeeper draws most of its interface with explicit point sizes
/// (`.font(.system(size: 11))`, Avenir Next at 15pt, ...), which ignored the
/// zoom steps and made ⌘+ / ⌘- look broken. Every view now reads
/// `\.textZoomScale` through `zoomSystemFont` / `zoomCustomFont`, so the
/// shortcut visibly resizes the whole app without changing the design.
enum TextZoom {
    static let defaultsKey = "housekeeping.textZoomStep"
    static let minimumStep = -2
    static let maximumStep = 4

    static func scale(for step: Int) -> CGFloat {
        switch step {
        case ...(-2): return 0.86
        case -1: return 0.93
        case 0: return 1.0
        case 1: return 1.12
        case 2: return 1.24
        case 3: return 1.38
        default: return 1.55
        }
    }

    static func currentScale(_ defaults: UserDefaults = .standard) -> CGFloat {
        scale(for: defaults.integer(forKey: defaultsKey))
    }

    /// For conditional font expressions such as
    /// `style.isRetro ? style.titleFont : ...`, which cannot use the view
    /// modifier directly.
    static func systemFont(
        size: CGFloat,
        weight: Font.Weight = .regular,
        design: Font.Design = .default
    ) -> Font {
        .system(size: max(6, size * currentScale()), weight: weight, design: design)
    }

    static func customFont(
        _ name: String = "Avenir Next",
        size: CGFloat,
        weight: Font.Weight? = nil
    ) -> Font {
        let base = Font.custom(name, size: max(6, size * currentScale()))
        return weight.map { base.weight($0) } ?? base
    }

    /// The single place the keyboard, menu items and Settings buttons adjust
    /// the zoom. Returns the new step.
    @discardableResult
    static func step(by delta: Int, defaults: UserDefaults = .standard) -> Int {
        let current = defaults.integer(forKey: defaultsKey)
        let next = min(maximumStep, max(minimumStep, current + delta))
        defaults.set(next, forKey: defaultsKey)
        return next
    }

    static func reset(defaults: UserDefaults = .standard) {
        defaults.set(0, forKey: defaultsKey)
    }
}

private struct TextZoomScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

extension EnvironmentValues {
    var textZoomScale: CGFloat {
        get { self[TextZoomScaleKey.self] }
        set { self[TextZoomScaleKey.self] = newValue }
    }
}

private struct ZoomSystemFontModifier: ViewModifier {
    @Environment(\.textZoomScale) private var scale
    let size: CGFloat
    let weight: Font.Weight
    let design: Font.Design

    func body(content: Content) -> some View {
        content.font(.system(size: max(6, size * scale), weight: weight, design: design))
    }
}

private struct ZoomCustomFontModifier: ViewModifier {
    @Environment(\.textZoomScale) private var scale
    let name: String
    let size: CGFloat
    let weight: Font.Weight?

    func body(content: Content) -> some View {
        let base = Font.custom(name, size: max(6, size * scale))
        content.font(weight.map { base.weight($0) } ?? base)
    }
}

extension View {
    /// A `.font(.system(size: ...))` that follows the app's text zoom.
    func zoomSystemFont(
        size: CGFloat,
        weight: Font.Weight = .regular,
        design: Font.Design = .default
    ) -> some View {
        modifier(ZoomSystemFontModifier(size: size, weight: weight, design: design))
    }

    /// A `.font(.custom("Avenir Next", size: ...))` that follows the app's text zoom.
    func zoomCustomFont(
        _ name: String = "Avenir Next",
        size: CGFloat,
        weight: Font.Weight? = nil
    ) -> some View {
        modifier(ZoomCustomFontModifier(name: name, size: size, weight: weight))
    }
}
