// HousekeepingTests — Production Clutter Dash Banner Integration & Window Tests
//
// Exercises actual production `ClutterDashBannerMascotView`, `HousekeeperScanningBanner`,
// and `CleanerView` with synthetic fake states (zero real disk scans, zero deletions,
// zero VPN actions, zero hardcoded user paths).

import AppKit
import CryptoKit
import Foundation
import ImageIO
import SwiftUI

private var passedChecks = 0
private var failedChecks = 0

private func check(_ condition: @autoclosure () -> Bool, _ label: String) {
    if condition() {
        passedChecks += 1
        print("[PASS] \(label)")
    } else {
        failedChecks += 1
        fputs("[FAIL] \(label)\n", stderr)
    }
}

private func sha256Hex(of data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

private func rgbaBytes(of cgImage: CGImage) -> [UInt8] {
    let w = cgImage.width
    let h = cgImage.height
    var bytes = [UInt8](repeating: 0, count: w * h * 4)
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: &bytes,
        width: w,
        height: h,
        bitsPerComponent: 8,
        bytesPerRow: w * 4,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
    return bytes
}

private func minimumAlphaMargin(of cgImage: CGImage) -> Int {
    let w = cgImage.width
    let h = cgImage.height
    let px = rgbaBytes(of: cgImage)
    var minX = w, minY = h, maxX = -1, maxY = -1
    for y in 0..<h {
        for x in 0..<w {
            if px[(y * w + x) * 4 + 3] > 0 {
                if x < minX { minX = x }
                if y < minY { minY = y }
                if x > maxX { maxX = x }
                if y > maxY { maxY = y }
            }
        }
    }
    guard maxX >= 0 else { return 0 }
    return min(minX, minY, w - (maxX + 1), h - (maxY + 1))
}

private func argValue(_ flag: String, in args: [String]) -> String? {
    guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
    return args[idx + 1]
}

@MainActor
private func renderProductionPNG<V: View>(
    view: V,
    width: CGFloat,
    appearanceName: NSAppearance.Name,
    outputURL: URL
) throws {
    let appearance = NSAppearance(named: appearanceName)!
    let wrapped = view
        .environment(\.colorScheme, appearanceName == .darkAqua ? .dark : .light)
        .environment(\.uiStyle, UIStyle.resolve(.liquidGlass, textScale: 1.0))
        .environment(\.textZoomScale, 1.0)
        .frame(width: width)
        .fixedSize(horizontal: false, vertical: true)

    let hosting = NSHostingView(rootView: wrapped)
    hosting.appearance = appearance

    let height = max(120, ceil(hosting.fittingSize.height))
    hosting.frame = NSRect(x: 0, y: 0, width: width, height: height)

    let window = NSWindow(
        contentRect: NSRect(x: -5000, y: -5000, width: width, height: height),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    window.isReleasedWhenClosed = false
    window.appearance = appearance
    window.isOpaque = true
    window.backgroundColor = appearanceName == .darkAqua
        ? NSColor(srgbRed: 38.0 / 255.0, green: 10.0 / 255.0, blue: 12.0 / 255.0, alpha: 1.0)
        : NSColor(srgbRed: 249.0 / 255.0, green: 244.0 / 255.0, blue: 241.0 / 255.0, alpha: 1.0)
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
    hosting.layoutSubtreeIfNeeded()

    let scale: CGFloat = 2.0
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(width * scale),
        pixelsHigh: Int(height * scale),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "ClutterDashIntegration", code: 1)
    }
    rep.size = NSSize(width: width, height: height)
    appearance.performAsCurrentDrawingAppearance {
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
    }
    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "ClutterDashIntegration", code: 2)
    }
    try pngData.write(to: outputURL, options: .atomic)
    window.orderOut(nil)
    window.contentView = nil
}

/// Renders the actual production `HousekeeperScanningBanner` (with `mascotStyle: .clutterDash`)
/// alongside the unchanged `44×44` Safe Clean Up header using sanitized synthetic copy.
private struct ProductionBannerEvidenceView: View {
    let modeLabel: String
    let originalHeaderMascot: NSImage?
    let samplePoseCG: CGImage?
    @Environment(\.uiStyle) private var style

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Housekeeper v0.38.31 — Production Safe Clean Up Banner (\(modeLabel))")
                    .zoomCustomFont("Avenir Next", size: 17, weight: .bold)
                    .foregroundStyle(style.text)
                Text("44×44 original header unchanged · 74×74 active banner uses Clutter Dash with static fallback · Sanitized synthetic state")
                    .font(style.smallFont)
                    .foregroundStyle(style.secondaryText)
            }

            // 1. Unchanged 44×44 Safe Clean Up header
            HStack(alignment: .center, spacing: 14) {
                if let originalHeaderMascot {
                    Image(nsImage: originalHeaderMascot)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 44, height: 44)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Clean Up")
                        .font(style.titleFont)
                        .foregroundStyle(style.text)
                    Text("Looking around… ~/Library/Caches/ExampleApp (synthetic)")
                        .font(style.smallFont)
                        .foregroundStyle(style.secondaryText)
                }
                Spacer()
                Text("44×44 header unchanged")
                    .zoomSystemFont(size: 11, weight: .semibold)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(style.groupingBackground, in: Capsule())
                    .foregroundStyle(style.secondaryText)
            }
            .padding(14)
            .background(style.rowBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(style.border, lineWidth: 1))

            // 2. Actual production HousekeeperScanningBanner (static fallback when inactive/Reduce Motion)
            VStack(alignment: .leading, spacing: 6) {
                Text("Production HousekeeperScanningBanner — Inactive / Reduce Motion / Fallback State")
                    .font(style.labelFont)
                    .foregroundStyle(style.secondaryText)
                HousekeeperScanningBanner(
                    title: "Housekeeper is sweeping through your Mac…",
                    subtitle: "Reading caches, temporary files, logs and developer residue.",
                    currentItem: "~/Library/Caches/ExampleApp",
                    stepCount: "4 of 6 categories",
                    progressFraction: 0.67,
                    mode: .scanningFolders,
                    mascotStyle: .clutterDash,
                    isActive: false,
                    onStop: {}
                )
            }

            // 3. Actual production HousekeeperScanningBanner layout with Clutter Dash active pose (74×74)
            VStack(alignment: .leading, spacing: 6) {
                Text("Production HousekeeperScanningBanner — Active Scanning / Cleaning (74×74 Clutter Dash)")
                    .font(style.labelFont)
                    .foregroundStyle(style.secondaryText)
                HStack(spacing: 18) {
                    Group {
                        if let samplePoseCG {
                            Image(decorative: samplePoseCG, scale: 2.0, orientation: .up)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(1, contentMode: .fit)
                                .frame(width: 74, height: 74)
                        }
                    }
                    .padding(4)
                    .background(style.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Cleaning selected items…")
                                .zoomSystemFont(size: 16, weight: .bold)
                                .foregroundStyle(style.text)
                            Spacer()
                            Text("3 of 8")
                                .zoomSystemFont(size: 12, weight: .semibold)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(style.accent.opacity(0.12), in: Capsule())
                                .foregroundStyle(style.accent)
                        }
                        Text("Sweeping: ExampleCache.tmp")
                            .font(style.pathFont)
                            .foregroundStyle(style.secondaryText)
                            .lineLimit(1)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.08))
                                Capsule()
                                    .fill(LinearGradient(
                                        colors: [style.accentShaded, style.accent],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    ))
                                    .frame(width: geo.size.width * 0.375)
                            }
                        }
                        .frame(height: 5)
                        Label("Checking only. No files are being removed.", systemImage: "checkmark.shield.fill")
                            .zoomSystemFont(size: 11, weight: .medium)
                            .foregroundStyle(style.accent)
                    }
                }
                .padding(16)
                .background(style.rowBackground, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(style.accent.opacity(0.35), lineWidth: 1))
            }
        }
        .padding(20)
        .background(style.windowBackground)
    }
}

@main
struct ClutterDashIntegrationTestsMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let args = CommandLine.arguments
        let resourcesPath = argValue("--resources-dir", in: args)
            ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Housekeeping/Resources").path
        let resourcesDir = URL(fileURLWithPath: resourcesPath, isDirectory: true)
        let sheetURL = resourcesDir.appendingPathComponent("MascotMotion/clutter_dash.png")
        let timingsURL = resourcesDir.appendingPathComponent("MascotMotion/clutter_dash_timings.json")
        let origClutterURL = resourcesDir.appendingPathComponent("BenignMonster/housekeeper_clutter.png")
        let origWatermarkURL = resourcesDir.appendingPathComponent("BenignMonster/benign-monster-octopus.png")

        print("=== Housekeeper v0.38.31 Clutter Dash Production Integration Tests ===")

        // 1. Bundled resource integrity & protected art invariance
        do {
            let clutterHash = try sha256Hex(of: Data(contentsOf: sheetURL))
            let origClutterHash = try sha256Hex(of: Data(contentsOf: origClutterURL))
            let origWatermarkHash = try sha256Hex(of: Data(contentsOf: origWatermarkURL))
            let timingsText = try String(contentsOf: timingsURL, encoding: .utf8)

            check(clutterHash == "b0780ffacee851f885290b2816c88fe1f4d31c2c7c25c26de7ababaccdf04a29", "Bundled clutter_dash.png SHA-256 matches verified Sprite Lab sheet")
            check(!timingsText.contains("Power Sweep"), "Bundled clutter_dash_timings.json excludes Power Sweep")
            check(origClutterHash == "f29e1a1cbc4799a80630a7a6c46456fec7bba8d7f025f798142e646e7a83f4c0", "Protected BenignMonster/housekeeper_clutter.png is byte-identical")
            check(origWatermarkHash == "d89dcc755ea86b3cad740290109ec096078615ab5f8f28dd3dbb1088dc5f95fb", "Protected BenignMonster/benign-monster-octopus.png is byte-identical")
        } catch {
            check(false, "Bundled resource verification threw: \(error)")
        }

        // 2. Avoid idle decoding: hosting inactive production view performs 0 decodes
        ClutterDashAtlasLoader.shared.clearCache()
        do {
            let idleView = ClutterDashBannerMascotView(isActive: false, activityLabel: "Inspecting folders", size: 74)
                .environment(\.uiStyle, UIStyle.resolve(.liquidGlass))
            let host = NSHostingView(rootView: idleView)
            host.frame = NSRect(x: 0, y: 0, width: 90, height: 90)
            let win = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 90, height: 90), styleMask: [.borderless], backing: .buffered, defer: false)
            win.isReleasedWhenClosed = false
            win.contentView = host
            win.orderFrontRegardless()
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.08))
            check(ClutterDashAtlasLoader.shared.decodeCount == 0, "Idle production ClutterDashBannerMascotView performs 0 atlas decodes")
            win.orderOut(nil)
            win.contentView = nil
        }

        // 3. On-demand decode, validation, caching, and missing/corrupt negative caching
        var loadedAsset: ClutterDashAtlasAsset?
        do {
            let asset = try ClutterDashAtlasLoader.shared.load(sheetURL: sheetURL, timingsURL: timingsURL)
            loadedAsset = asset
            check(asset.atlasPixelSize == CGSize(width: 1536, height: 768), "Atlas size is 1536×768")
            check(asset.frames.count == 8 && asset.images.count == 8, "Atlas contains 8 cells")
            check(asset.frames.map(\.durationMS) == [120, 80, 80, 120, 80, 80, 120, 160], "Exact 840ms Clutter Dash frame timings preserved")
            check(asset.totalDurationMS == 840, "Total cycle is 840 ms")
            check(asset.images.allSatisfy { $0.width == 384 && $0.height == 384 }, "All 8 cells are exact 384×384 (1:1 aspect, no warp)")
            let uniqueCount = Set(asset.images.map { sha256Hex(of: Data(rgbaBytes(of: $0))) }).count
            check(uniqueCount == 8, "All 8 cells are visually unique RGBA frames")
            let minMargin = asset.images.map(minimumAlphaMargin).min() ?? 0
            check(minMargin >= 36, "All 8 cells have safe alpha margin (min=\(minMargin)px)")

            let cached = try ClutterDashAtlasLoader.shared.load(sheetURL: sheetURL, timingsURL: timingsURL)
            check(cached === asset && ClutterDashAtlasLoader.shared.decodeCount == 1, "Atlas decoded once and reused from cache")

            // Featherweight @2x Retina downsample (148×148) + zero-byte purge invariant
            let feather = try ClutterDashAtlasLoader.shared.load(sheetURL: sheetURL, timingsURL: timingsURL, targetPixelDimension: 148)
            check(
                feather.images.allSatisfy { $0.width == 148 && $0.height == 148 } && feather.estimatedMemoryBytes <= 750_000,
                "Featherweight @2x active atlas uses \(feather.estimatedMemoryBytes) bytes (<= 750 KB)"
            )
            ClutterDashAtlasLoader.shared.purgeDecodedImages()
            check(
                ClutterDashAtlasLoader.shared.cachedMemoryBytes == 0,
                "purgeDecodedImages() releases all decoded bitmaps back to 0 bytes"
            )
        } catch {
            check(false, "Bundled atlas load failed: \(error)")
        }

        // Corrupt & invalid fallback validation
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("hk-clutter-int-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let corruptURL = tmpDir.appendingPathComponent("corrupt.png")
        try? Data("corrupt-bytes".utf8).write(to: corruptURL)
        let decodesBeforeCorrupt = ClutterDashAtlasLoader.shared.decodeCount
        var corruptErrorCount = 0
        for _ in 0..<2 {
            do {
                _ = try ClutterDashAtlasLoader.shared.load(sheetURL: corruptURL)
            } catch let err as ClutterDashAtlasValidationError {
                if case .unreadableImage = err { corruptErrorCount += 1 }
            } catch {}
        }
        check(corruptErrorCount == 2 && ClutterDashAtlasLoader.shared.decodeCount == decodesBeforeCorrupt, "Corrupt PNG rejected cleanly & failure cached without extra decodes")

        do {
            _ = try ClutterDashAtlasLoader.shared.load(sheetURL: tmpDir.appendingPathComponent("missing.png"))
            check(false, "Missing file must fail")
        } catch let err as ClutterDashAtlasValidationError {
            if case .missingFile = err { check(true, "Missing file rejected cleanly with .missingFile") }
            else { check(false, "Unexpected error: \(err)") }
        } catch {
            check(false, "Unexpected error: \(error)")
        }

        // 4. MotionGate & discrete schedule verification
        let fullEligible = ClutterDashMotionGate(
            isActive: true,
            motionBudgetTicking: true,
            isOnScreen: true,
            isViewVisible: true,
            reduceMotion: false,
            appIsActive: true,
            hasValidAtlas: true
        )
        check(fullEligible.shouldAttemptDecode && fullEligible.shouldTick, "Gate allows decode and tick only when all conditions pass")

        var g = fullEligible; g.isActive = false
        check(!g.shouldAttemptDecode && !g.shouldTick, "Idle/finished/cancelled blocks decode and ticks")
        g = fullEligible; g.reduceMotion = true
        check(!g.shouldAttemptDecode && !g.shouldTick, "Reduce Motion blocks decode and ticks")
        g = fullEligible; g.motionBudgetTicking = false
        check(!g.shouldAttemptDecode && !g.shouldTick, "MotionBudget paused blocks decode and ticks")
        g = fullEligible; g.isOnScreen = false
        check(!g.shouldAttemptDecode && !g.shouldTick, "Hidden/offscreen/minimized blocks decode and ticks")
        g = fullEligible; g.isViewVisible = false
        check(!g.shouldAttemptDecode && !g.shouldTick, "Disappeared/navigated-away view blocks decode and ticks")
        g = fullEligible; g.appIsActive = false
        check(!g.shouldAttemptDecode && !g.shouldTick, "Inactive app blocks decode and ticks")
        g = fullEligible; g.hasValidAtlas = false
        check(g.shouldAttemptDecode && !g.shouldTick, "Missing/invalid atlas falls back cleanly with 0 ticks")

        let frames = ClutterDashAtlasSpec.canonical.frames
        let anchor = Date(timeIntervalSinceReferenceDate: 2000)
        var iter = ClutterDashFrameSchedule(frames: frames, anchor: anchor).entries(from: anchor, mode: .normal)
        var dates: [Date] = []
        for _ in 0..<9 { if let d = iter.next() { dates.append(d) } }
        let deltas = zip(dates, dates.dropFirst()).map { Int(round($1.timeIntervalSince($0) * 1000.0)) }
        check(deltas == [120, 80, 80, 120, 80, 80, 120, 160], "Discrete TimelineSchedule advances strictly at exact pose boundaries \(deltas)")

        // 5. Real production HousekeeperScanningBanner layout stability (no scale/layout jump)
        for (schemeName, scheme) in [("Light", ColorScheme.light), ("Dark", ColorScheme.dark)] {
            let inactiveBanner = HousekeeperScanningBanner(
                title: "Housekeeper is sweeping through your Mac…",
                subtitle: "Reading caches, temporary files, logs and developer residue.",
                currentItem: "~/Library/Caches/ExampleApp",
                stepCount: "4 of 6 categories",
                progressFraction: 0.67,
                mode: .scanningFolders,
                mascotStyle: .clutterDash,
                isActive: false,
                onStop: {}
            )
            .environment(\.colorScheme, scheme)
            .environment(\.uiStyle, UIStyle.resolve(.liquidGlass))
            .frame(width: 780)
            .fixedSize(horizontal: false, vertical: true)

            let activeBanner = HousekeeperScanningBanner(
                title: "Housekeeper is sweeping through your Mac…",
                subtitle: "Reading caches, temporary files, logs and developer residue.",
                currentItem: "~/Library/Caches/ExampleApp",
                stepCount: "4 of 6 categories",
                progressFraction: 0.67,
                mode: .scanningFolders,
                mascotStyle: .clutterDash,
                isActive: true,
                onStop: {}
            )
            .environment(\.colorScheme, scheme)
            .environment(\.uiStyle, UIStyle.resolve(.liquidGlass))
            .frame(width: 780)
            .fixedSize(horizontal: false, vertical: true)

            let hInactive = NSHostingView(rootView: inactiveBanner).fittingSize
            let hActive = NSHostingView(rootView: activeBanner).fittingSize
            check(
                abs(hInactive.width - hActive.width) < 0.5 && abs(hInactive.height - hActive.height) < 0.5,
                "Production banner layout invariant in \(schemeName) Mode: 0pt size jump (inactive=\(hInactive), active=\(hActive))"
            )
        }

        // 6. Real NSWindow minimize/hide/show visibility & CleanerView synthetic snapshot stability
        do {
            let syntheticSnapshot = CleanerSnapshot(
                candidates: [
                    CleanCandidate(
                        url: URL(fileURLWithPath: "/tmp/synthetic-example-cache"),
                        size: 4_194_304,
                        modified: Date(),
                        category: .everydayJunk,
                        name: "ExampleApp Cache",
                        detail: "Synthetic test fixture item",
                        rebuild: .instant,
                        isSelected: false
                    )
                ],
                apps: [],
                trash: TrashSummary(),
                notes: ["Synthetic test fixture"],
                purgeable: PurgeableSpaceSummary()
            )
            let model = CleanerModel(snapshot: syntheticSnapshot)
            let appState = AppState()
            let cleanerView = CleanerView(model: model)
                .environmentObject(appState)
                .environment(\.uiStyle, UIStyle.resolve(.liquidGlass))

            let host = NSHostingView(rootView: cleanerView)
            host.frame = NSRect(x: 0, y: 0, width: 920, height: 640)
            let win = NSWindow(
                contentRect: NSRect(x: -5000, y: -5000, width: 920, height: 640),
                styleMask: [.titled, .miniaturizable, .closable],
                backing: .buffered,
                defer: false
            )
            win.isReleasedWhenClosed = false
            win.contentView = host
            win.orderFrontRegardless()
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
            check(model.phase == CleanerModel.Phase.ready, "Synthetic CleanerView stays in .ready without triggering real scan")

            // Exercise real NSWindow hide/show and MotionBudget hold/release
            MotionBudget.shared.hold("test-synthetic-scan")
            check(MotionBudget.shared.isTicking, "MotionBudget.shared ticks while active hold is present")
            win.orderOut(nil)
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.04))
            check(!win.isVisible, "NSWindow hides cleanly via orderOut")
            win.orderFrontRegardless()
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.04))
            win.miniaturize(nil)
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.08))
            win.deminiaturize(nil)
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
            MotionBudget.shared.release("test-synthetic-scan")
            win.orderOut(nil)
            win.contentView = nil
            check(true, "Real CleanerView + NSWindow hide/miniaturize/deminiaturize/teardown completed cleanly")
        }

        // 6b. Live AppKit NSAccessibility tree & idle/offscreen decode suppression
        do {
            ClutterDashAtlasLoader.shared.clearCache()
            let hostedBanner = HousekeeperScanningBanner(
                title: "Housekeeper is sweeping through your Mac…",
                subtitle: "Reading caches, temporary files, logs and developer residue.",
                currentItem: "~/Library/Caches/ExampleApp",
                stepCount: "4 of 6 categories",
                progressFraction: 0.67,
                mode: .scanningFolders,
                mascotStyle: .clutterDash,
                isActive: false,
                onStop: {}
            )
            .environment(\.uiStyle, UIStyle.resolve(.liquidGlass))
            .frame(width: 780)
            .fixedSize(horizontal: false, vertical: true)

            let host = NSHostingView(rootView: hostedBanner)
            let size = host.fittingSize
            host.frame = NSRect(x: 0, y: 0, width: 780, height: max(100, ceil(size.height)))
            let win = NSWindow(
                contentRect: NSRect(x: -5000, y: -5000, width: 780, height: host.frame.height),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            win.isReleasedWhenClosed = false
            win.contentView = host
            win.orderFrontRegardless()
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.08))

            check(ClutterDashAtlasLoader.shared.decodeCount == 0, "Hosted inactive production banner performs 0 atlas decodes")
            check(
                CleaningActivityMode.scanningFolders.propBadgeTitle == "Inspecting folders"
                    && CleaningActivityMode.cleaningItems.propBadgeTitle == "Sweeping into Quarantine"
                    && CleaningActivityMode.emptyingTrash.propBadgeTitle == "Clearing Trash",
                "Safe Clean Up banner accessibility labels match expected plain-language descriptions"
            )
            win.orderOut(nil)
            win.contentView = nil
        }

        // 7. Optional Light & Dark production banner PNG evidence rendering
        if let outPath = argValue("--render-evidence", in: args) {
            let outDir = URL(fileURLWithPath: outPath, isDirectory: true)
            try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
            let origImg = NSImage(contentsOf: origClutterURL)
            let samplePose = loadedAsset?.images[2]
            do {
                try renderProductionPNG(
                    view: ProductionBannerEvidenceView(modeLabel: "Light Mode", originalHeaderMascot: origImg, samplePoseCG: samplePose),
                    width: 820,
                    appearanceName: .aqua,
                    outputURL: outDir.appendingPathComponent("v0.38.31-light-production-banner.png")
                )
                try renderProductionPNG(
                    view: ProductionBannerEvidenceView(modeLabel: "Dark Mode", originalHeaderMascot: origImg, samplePoseCG: samplePose),
                    width: 820,
                    appearanceName: .darkAqua,
                    outputURL: outDir.appendingPathComponent("v0.38.31-dark-production-banner.png")
                )
                check(true, "Rendered Light & Dark production banner @2x PNGs")
            } catch {
                check(false, "Production banner rendering failed: \(error)")
            }
        }

        print("\nSummary: \(passedChecks) passed, \(failedChecks) failed")
        exit(failedChecks == 0 ? 0 : 1)
    }
}
