// Housekeeping — Clutter Dash Active Safe Clean Up Banner Mascot
//
// Pose-by-pose 8-cell sprite atlas renderer scoped exclusively to the 74×74 pt
// active Safe Clean Up banner (`CleanerView` during `.scanning` and `.working`).
// Keeps `HousekeeperMascot`, `OctopusMark`, the 44×44 header mascot, and all
// other mascot surfaces untouched. Loads and caches on demand only when active
// and eligible; falls back cleanly to the static original clutter mascot when
// idle, hidden/offscreen, inactive, Reduce Motion is on, MotionBudget is paused,
// or bundled resources are missing or invalid.

import AppKit
import ImageIO
import SwiftUI

// MARK: - Atlas specification & validation

struct ClutterDashFrameSpec: Codable, Equatable, Sendable {
    let x: Int
    let y: Int
    let width: Int
    let height: Int
    let durationMS: Int

    var durationSeconds: TimeInterval {
        TimeInterval(durationMS) / 1000.0
    }
}

struct ClutterDashAtlasSpec: Codable, Equatable, Sendable {
    let title: String
    let sheet: String
    let tile: Int
    let columns: Int
    let rows: Int
    let frames: [ClutterDashFrameSpec]

    /// Canonical 8-pose, 840 ms Clutter Dash specification (`384×384` cells in a `4×2` grid).
    static let canonical = ClutterDashAtlasSpec(
        title: "Clutter Dash",
        sheet: "clutter_dash.png",
        tile: 384,
        columns: 4,
        rows: 2,
        frames: [
            ClutterDashFrameSpec(x: 0, y: 0, width: 384, height: 384, durationMS: 120),
            ClutterDashFrameSpec(x: 384, y: 0, width: 384, height: 384, durationMS: 80),
            ClutterDashFrameSpec(x: 768, y: 0, width: 384, height: 384, durationMS: 80),
            ClutterDashFrameSpec(x: 1152, y: 0, width: 384, height: 384, durationMS: 120),
            ClutterDashFrameSpec(x: 0, y: 384, width: 384, height: 384, durationMS: 80),
            ClutterDashFrameSpec(x: 384, y: 384, width: 384, height: 384, durationMS: 80),
            ClutterDashFrameSpec(x: 768, y: 384, width: 384, height: 384, durationMS: 120),
            ClutterDashFrameSpec(x: 1152, y: 384, width: 384, height: 384, durationMS: 160)
        ]
    )
}

enum ClutterDashAtlasValidationError: Error, Equatable, Sendable {
    case missingFile(String)
    case unreadableImage(String)
    case timingsInvalid(String)
    case emptyFrames
    case nonPositiveDuration(frameIndex: Int, durationMS: Int)
    case invalidCellDimensions(frameIndex: Int, width: Int, height: Int)
    case frameOutOfBounds(frameIndex: Int, rect: CGRect, atlasWidth: Int, atlasHeight: Int)
    case cropFailed(frameIndex: Int)
}

/// Decoded, bounds-validated, immutable sprite atlas ready for zero-allocation draws.
final class ClutterDashAtlasAsset: @unchecked Sendable {
    let title: String
    let sourceURL: URL
    let atlasPixelSize: CGSize
    let frames: [ClutterDashFrameSpec]
    let images: [CGImage]
    let totalDurationMS: Int
    let estimatedMemoryBytes: Int

    init(
        title: String,
        sourceURL: URL,
        atlasPixelSize: CGSize,
        frames: [ClutterDashFrameSpec],
        images: [CGImage]
    ) {
        self.title = title
        self.sourceURL = sourceURL
        self.atlasPixelSize = atlasPixelSize
        self.frames = frames
        self.images = images
        self.totalDurationMS = frames.reduce(0) { $0 + $1.durationMS }
        self.estimatedMemoryBytes = images.reduce(0) { $0 + ($1.bytesPerRow * $1.height) }
    }

    var totalDurationSeconds: TimeInterval {
        TimeInterval(totalDurationMS) / 1000.0
    }
}

/// Decodes and validates the bundled Clutter Dash atlas once on demand and caches
/// both successes and failures (by file path, size, and modification time) so
/// missing/corrupt resources never re-attempt I/O on redraws and idle states never decode.
final class ClutterDashAtlasLoader: @unchecked Sendable {
    static let shared = ClutterDashAtlasLoader()

    private struct CacheKey: Hashable {
        let sheetPath: String
        let timingsPath: String
        let fileSize: Int64
        let modifiedTime: TimeInterval
        let targetPixelDimension: Int
    }

    private enum CacheEntry {
        case loaded(ClutterDashAtlasAsset)
        case failed(ClutterDashAtlasValidationError)
    }

    private let lock = NSLock()
    private var cache: [CacheKey: CacheEntry] = [:]
    private(set) var decodeCount: Int = 0

    /// Current decoded pixel bytes held in cache (`0` while idle or after purge).
    var cachedMemoryBytes: Int {
        lock.lock()
        defer { lock.unlock() }
        var total = 0
        for entry in cache.values {
            if case .loaded(let asset) = entry {
                total += asset.estimatedMemoryBytes
            }
        }
        return total
    }

    func clearCache() {
        lock.lock()
        cache.removeAll()
        decodeCount = 0
        lock.unlock()
    }

    /// Releases all decoded sprite bitmaps back to `0` bytes while preserving failure entries.
    func purgeDecodedImages() {
        lock.lock()
        cache = cache.filter { _, entry in
            if case .failed = entry { return true }
            return false
        }
        lock.unlock()
    }

    /// Resolves bundled `MascotMotion/clutter_dash.png` and `clutter_dash_timings.json`
    /// from the given app bundle (no hardcoded developer filesystem paths).
    func bundledResourceURLs(in bundle: Bundle = .main) -> (sheet: URL?, timings: URL?) {
        let mascotDir = bundle.bundleURL.appendingPathComponent("Contents/Resources/MascotMotion", isDirectory: true)
        let directSheet = mascotDir.appendingPathComponent("clutter_dash.png")
        let directTimings = mascotDir.appendingPathComponent("clutter_dash_timings.json")

        let sheet = FileManager.default.fileExists(atPath: directSheet.path)
            ? directSheet
            : (bundle.url(forResource: "clutter_dash", withExtension: "png", subdirectory: "MascotMotion")
                ?? bundle.url(forResource: "clutter_dash", withExtension: "png"))

        let timings = FileManager.default.fileExists(atPath: directTimings.path)
            ? directTimings
            : (bundle.url(forResource: "clutter_dash_timings", withExtension: "json", subdirectory: "MascotMotion")
                ?? bundle.url(forResource: "clutter_dash_timings", withExtension: "json"))

        return (sheet, timings)
    }

    /// Loads and caches the bundled Clutter Dash atlas on demand, downsampled to
    /// exact `@2x` Retina pixels (`targetPixelDimension`) for minimal RAM (~684 KB).
    /// Returns `nil` when resources are absent or fail validation so the caller
    /// retains the static fallback.
    func loadBundled(
        in bundle: Bundle = .main,
        targetPixelDimension: Int = 148
    ) -> ClutterDashAtlasAsset? {
        let urls = bundledResourceURLs(in: bundle)
        guard let sheetURL = urls.sheet else { return nil }
        return try? load(
            sheetURL: sheetURL,
            timingsURL: urls.timings,
            targetPixelDimension: targetPixelDimension
        )
    }

    func load(
        sheetURL: URL,
        timingsURL: URL? = nil,
        specOverride: ClutterDashAtlasSpec? = nil,
        targetPixelDimension: Int? = nil
    ) throws -> ClutterDashAtlasAsset {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sheetURL.path) else {
            throw ClutterDashAtlasValidationError.missingFile(sheetURL.path)
        }

        let attrs = (try? fm.attributesOfItem(atPath: sheetURL.path)) ?? [:]
        let fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? -1
        let modified = (attrs[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0
        let resolvedTargetPx = targetPixelDimension ?? 0
        let key = CacheKey(
            sheetPath: sheetURL.standardizedFileURL.path,
            timingsPath: timingsURL?.standardizedFileURL.path ?? "<canonical>",
            fileSize: fileSize,
            modifiedTime: modified,
            targetPixelDimension: resolvedTargetPx
        )

        if specOverride == nil {
            lock.lock()
            let existing = cache[key]
            lock.unlock()
            if let existing {
                switch existing {
                case .loaded(let asset): return asset
                case .failed(let error): throw error
                }
            }
        }

        do {
            let asset: ClutterDashAtlasAsset = try autoreleasepool {
                let spec: ClutterDashAtlasSpec
                if let specOverride {
                    spec = specOverride
                } else if let timingsURL {
                    spec = try loadSpec(from: timingsURL)
                } else {
                    spec = .canonical
                }

                guard let source = CGImageSourceCreateWithURL(sheetURL as CFURL, nil),
                      let fullImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                    throw ClutterDashAtlasValidationError.unreadableImage(sheetURL.path)
                }

                return try decodeAndValidate(
                    fullImage: fullImage,
                    sourceURL: sheetURL,
                    spec: spec,
                    targetPixelDimension: targetPixelDimension
                )
            }

            lock.lock()
            decodeCount += 1
            if specOverride == nil {
                cache[key] = .loaded(asset)
            }
            lock.unlock()

            return asset
        } catch let validationError as ClutterDashAtlasValidationError {
            if specOverride == nil {
                lock.lock()
                cache[key] = .failed(validationError)
                lock.unlock()
            }
            throw validationError
        }
    }

    func loadSpec(from timingsURL: URL) throws -> ClutterDashAtlasSpec {
        guard FileManager.default.fileExists(atPath: timingsURL.path) else {
            throw ClutterDashAtlasValidationError.timingsInvalid(timingsURL.path)
        }
        let data: Data
        do {
            data = try Data(contentsOf: timingsURL)
        } catch {
            throw ClutterDashAtlasValidationError.timingsInvalid(timingsURL.path)
        }
        if let single = try? JSONDecoder().decode(ClutterDashAtlasSpec.self, from: data) {
            return single
        }
        if let list = try? JSONDecoder().decode([ClutterDashAtlasSpec].self, from: data),
           let matched = list.first(where: { $0.title == "Clutter Dash" }) {
            return matched
        }
        throw ClutterDashAtlasValidationError.timingsInvalid(timingsURL.path)
    }

    private func decodeAndValidate(
        fullImage: CGImage,
        sourceURL: URL,
        spec: ClutterDashAtlasSpec,
        targetPixelDimension: Int?
    ) throws -> ClutterDashAtlasAsset {
        guard !spec.frames.isEmpty else {
            throw ClutterDashAtlasValidationError.emptyFrames
        }

        let atlasW = fullImage.width
        let atlasH = fullImage.height
        var cropped: [CGImage] = []
        cropped.reserveCapacity(spec.frames.count)

        for (index, frame) in spec.frames.enumerated() {
            guard frame.durationMS > 0 else {
                throw ClutterDashAtlasValidationError.nonPositiveDuration(
                    frameIndex: index,
                    durationMS: frame.durationMS
                )
            }
            guard frame.width > 0, frame.height > 0, frame.width == frame.height else {
                throw ClutterDashAtlasValidationError.invalidCellDimensions(
                    frameIndex: index,
                    width: frame.width,
                    height: frame.height
                )
            }
            let rect = CGRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height)
            guard frame.x >= 0,
                  frame.y >= 0,
                  frame.x + frame.width <= atlasW,
                  frame.y + frame.height <= atlasH else {
                throw ClutterDashAtlasValidationError.frameOutOfBounds(
                    frameIndex: index,
                    rect: rect,
                    atlasWidth: atlasW,
                    atlasHeight: atlasH
                )
            }
            guard let cell = fullImage.cropping(to: rect),
                  cell.width == frame.width,
                  cell.height == frame.height else {
                throw ClutterDashAtlasValidationError.cropFailed(frameIndex: index)
            }
            if let targetPx = targetPixelDimension, targetPx > 0, targetPx < frame.width {
                cropped.append(Self.downsampleSquare(cell, to: targetPx) ?? cell)
            } else {
                cropped.append(cell)
            }
        }

        return ClutterDashAtlasAsset(
            title: spec.title,
            sourceURL: sourceURL,
            atlasPixelSize: CGSize(width: atlasW, height: atlasH),
            frames: spec.frames,
            images: cropped
        )
    }

    /// Downsamples a validated square cell uniformly (`1:1`, no warp/stretch) so
    /// the active 74×74 pt banner holds ~684 KB instead of ~4.7 MB of decoded pixels.
    private static func downsampleSquare(_ image: CGImage, to pixels: Int) -> CGImage? {
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: pixels,
            height: pixels,
            bitsPerComponent: 8,
            bytesPerRow: pixels * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        return ctx.makeImage()
    }
}

// MARK: - Exact non-uniform frame timing & discrete TimelineSchedule

enum ClutterDashTimelineMath {
    static func frameIndex(
        forElapsedSeconds elapsedSeconds: TimeInterval,
        frames: [ClutterDashFrameSpec]
    ) -> Int {
        guard !frames.isEmpty else { return 0 }
        let totalMS = frames.reduce(0) { $0 + max(0, $1.durationMS) }
        guard totalMS > 0 else { return 0 }

        let safeElapsed = max(0, elapsedSeconds)
        let elapsedMS = Int(floor(safeElapsed * 1000.0 + 1e-6)) % totalMS

        var cursor = 0
        for (index, frame) in frames.enumerated() {
            let next = cursor + frame.durationMS
            if elapsedMS < next {
                return index
            }
            cursor = next
        }
        return max(0, frames.count - 1)
    }

    static func cumulativeStartTimesMS(for frames: [ClutterDashFrameSpec]) -> [Int] {
        var starts: [Int] = []
        starts.reserveCapacity(frames.count)
        var acc = 0
        for frame in frames {
            starts.append(acc)
            acc += frame.durationMS
        }
        return starts
    }
}

/// Discrete SwiftUI `TimelineSchedule` advancing strictly at exact pose boundaries
/// (`120 / 80 / 80 / 120 / 80 / 80 / 120 / 160 ms`), never polling at 60Hz/120Hz.
struct ClutterDashFrameSchedule: TimelineSchedule {
    let frames: [ClutterDashFrameSpec]
    let anchor: Date

    func entries(from startDate: Date, mode: Mode) -> Entries {
        Entries(frames: frames, anchor: anchor, startDate: startDate)
    }

    struct Entries: Sequence, IteratorProtocol {
        private let frames: [ClutterDashFrameSpec]
        private let anchor: Date
        private var currentDate: Date
        private var nextBoundaryDate: Date?
        private var frameIndex: Int
        private var emittedFirst = false

        init(frames: [ClutterDashFrameSpec], anchor: Date, startDate: Date) {
            self.frames = frames
            self.anchor = anchor

            guard !frames.isEmpty else {
                self.currentDate = startDate
                self.nextBoundaryDate = nil
                self.frameIndex = 0
                return
            }

            let totalMS = frames.reduce(0) { $0 + $1.durationMS }
            let elapsed = Swift.max(0, startDate.timeIntervalSince(anchor))
            let totalSeconds = TimeInterval(totalMS) / 1000.0
            let completedCycles = floor(elapsed / totalSeconds)
            let cycleStart = anchor.addingTimeInterval(completedCycles * totalSeconds)
            let idx = ClutterDashTimelineMath.frameIndex(forElapsedSeconds: elapsed, frames: frames)
            let starts = ClutterDashTimelineMath.cumulativeStartTimesMS(for: frames)

            self.frameIndex = idx
            self.currentDate = startDate
            self.nextBoundaryDate = cycleStart.addingTimeInterval(
                TimeInterval(starts[idx] + frames[idx].durationMS) / 1000.0
            )
        }

        mutating func next() -> Date? {
            guard !frames.isEmpty else { return nil }
            if !emittedFirst {
                emittedFirst = true
                return currentDate
            }
            if let boundary = nextBoundaryDate {
                nextBoundaryDate = nil
                currentDate = boundary
                frameIndex = (frameIndex + 1) % frames.count
                return currentDate
            }
            let step = frames[frameIndex].durationSeconds
            currentDate = currentDate.addingTimeInterval(step)
            frameIndex = (frameIndex + 1) % frames.count
            return currentDate
        }
    }
}

// MARK: - Motion eligibility gate (pure & deterministic)

struct ClutterDashMotionGate: Equatable, Sendable {
    var isActive: Bool = false
    var motionBudgetTicking: Bool = false
    var isOnScreen: Bool = false
    var isViewVisible: Bool = false
    var reduceMotion: Bool = false
    var appIsActive: Bool = false
    var hasValidAtlas: Bool = false

    /// True when the view is eligible to demand-decode the atlas (never decodes while
    /// idle, hidden, offscreen, inactive, or under Reduce Motion).
    var shouldAttemptDecode: Bool {
        isActive
            && !reduceMotion
            && motionBudgetTicking
            && isOnScreen
            && isViewVisible
            && appIsActive
    }

    /// True only when eligible AND a validated atlas is ready; otherwise mounts zero
    /// `TimelineView` and renders the unchanged static clutter mascot fallback.
    var shouldTick: Bool {
        shouldAttemptDecode && hasValidAtlas
    }
}

// MARK: - Production 74×74 Active Safe Clean Up Banner View

/// Renders the pose-by-pose Clutter Dash loop inside the `74×74` pt Safe Clean Up
/// active banner (`CleanerView` during `.scanning` and `.working`).
/// Retains the exact `74×74` frame and falls back to `HousekeeperMascot.loadClutterCleaning()`
/// whenever idle, hidden/offscreen, inactive, Reduce Motion is on, `MotionBudget` is paused,
/// or bundled resources are missing or invalid.
struct ClutterDashBannerMascotView: View {
    let isActive: Bool
    let activityLabel: String
    var size: CGFloat = 74

    @ObservedObject private var budget = MotionBudget.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var onScreen = false
    @State private var isViewVisible = false
    @State private var appActive = NSApp.isActive
    @State private var playbackAnchor = Date()
    @State private var loadedAsset: ClutterDashAtlasAsset? = nil

    private var gate: ClutterDashMotionGate {
        ClutterDashMotionGate(
            isActive: isActive,
            motionBudgetTicking: budget.isTicking,
            isOnScreen: onScreen,
            isViewVisible: isViewVisible,
            reduceMotion: reduceMotion,
            appIsActive: appActive,
            hasValidAtlas: loadedAsset != nil
        )
    }

    var body: some View {
        Group {
            if gate.shouldTick, let asset = loadedAsset {
                TimelineView(ClutterDashFrameSchedule(frames: asset.frames, anchor: playbackAnchor)) { context in
                    let elapsed = context.date.timeIntervalSince(playbackAnchor)
                    let idx = ClutterDashTimelineMath.frameIndex(forElapsedSeconds: elapsed, frames: asset.frames)
                    Image(decorative: asset.images[idx], scale: 2.0, orientation: .up)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(1, contentMode: .fit)
                        .frame(width: size, height: size)
                }
            } else {
                staticFallback
            }
        }
        .frame(width: size, height: size)
        .tracksOnScreen($onScreen)
        .onAppear {
            isViewVisible = true
            playbackAnchor = Date()
            loadAtlasOnDemandIfEligible()
        }
        .onDisappear {
            isViewVisible = false
            loadedAsset = nil
            ClutterDashAtlasLoader.shared.purgeDecodedImages()
        }
        .onChange(of: isActive) { active in
            if !active {
                loadedAsset = nil
                ClutterDashAtlasLoader.shared.purgeDecodedImages()
            }
        }
        .onChange(of: gate.shouldAttemptDecode) { eligible in
            if eligible {
                playbackAnchor = Date()
                loadAtlasOnDemandIfEligible()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            appActive = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            appActive = false
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(activityLabel)
    }

    private func loadAtlasOnDemandIfEligible() {
        guard loadedAsset == nil, gate.shouldAttemptDecode else { return }
        let targetPx = max(64, Int(ceil(size * 2.0)))
        loadedAsset = ClutterDashAtlasLoader.shared.loadBundled(targetPixelDimension: targetPx)
    }

    @ViewBuilder
    private var staticFallback: some View {
        if let fallback = HousekeeperMascot.loadClutterCleaning() {
            Image(nsImage: fallback)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
        } else {
            Image(systemName: "sparkles")
                .zoomSystemFont(size: size * 0.42, weight: .medium)
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
        }
    }
}
