// Housekeeping — the panel behind the octopus
//
// This is the app's own answer to a live menu bar panel, so the words are the
// app's: rooms rather than devices, hands rather than processes, a door rather than
// a menu. The house reads Tidy, Busy or Crowded, and the octopus in the corner
// works harder as the processor does, so her body is a reading too.
//
// Everything is redrawn from one published snapshot. Nothing here starts work of
// its own except the twelve-frames-a-second clock that makes her breathe.
//
// The panel is also the smallest screen the app has, and a number that fits in it
// cannot also explain itself. So every room and every hand opens a page here:
// the reading, what it means, what is behind it, and a way to ask the housekeeper
// for more. A process page can stop the process, because the reader who has
// opened a row by name is the one entitled to act on it.

import Darwin
import SwiftUI

private enum Room: String, Identifiable {
    case processor
    case memory
    case disk
    case network
    case graphics
    case battery

    var id: String { rawValue }

    var title: String {
        switch self {
        case .processor: return "The processor"
        case .memory: return "Memory"
        case .disk: return "The disk"
        case .network: return "The network"
        case .graphics: return "Graphics"
        case .battery: return "The battery"
        }
    }
}

private enum StopKind {
    case quit
    case force
}

struct MenuBarPanel: View {
    @ObservedObject var vitals: SystemVitals
    @ObservedObject var loginItem: LoginItem

    let onOpen: () -> Void
    let onScan: () -> Void
    let onFans: () -> Void
    let onUpdates: () -> Void
    let onAsk: () -> Void
    let onMediaDock: () -> Void
    let onBookbind: () -> Void
    let onQuit: () -> Void
    let onClose: () -> Void
    let onDisk: () -> Void
    var onDriveHealth: (() -> Void)? = nil
    var onBatteryHealth: (() -> Void)? = nil
    var onSpeedTest: (() -> Void)? = nil
    var onRouteSweep: (() -> Void)? = nil
    var onCloudflareVPN: (() -> Void)? = nil
    var onCleanUp: (() -> Void)? = nil
    var onDNS: (() -> Void)? = nil
    var onVPNTunnels: (() -> Void)? = nil
    var onUninstaller: (() -> Void)? = nil
    var onLocalModels: (() -> Void)? = nil
    var onSpoofLocation: (() -> Void)? = nil
    var onBackgroundActivity: (() -> Void)? = nil
    let onExplain: (HousekeeperTopic) -> Void
    let onResize: (CGFloat) -> Void

    enum MenuBarSize: String, CaseIterable, Identifiable {
        case compact
        case standard
        case large

        var id: String { rawValue }
        var shortLabel: String {
            switch self {
            case .compact: return "S"
            case .standard: return "M"
            case .large: return "L"
            }
        }
        var width: CGFloat {
            switch self {
            case .compact: return 340
            case .standard: return 432
            case .large: return 580
            }
        }
        var title: String {
            switch self {
            case .compact: return "Small (340 pt)"
            case .standard: return "Medium (432 pt)"
            case .large: return "Large (580 pt)"
            }
        }
        var sectionSpacing: CGFloat {
            switch self {
            case .compact: return 6
            case .standard: return 9
            case .large: return 12
            }
        }
        var outerPadding: CGFloat {
            switch self {
            case .compact: return 6
            case .standard: return 9
            case .large: return 13
            }
        }
        var cardPadding: CGFloat {
            switch self {
            case .compact: return 10
            case .standard: return 14
            case .large: return 16
            }
        }
        var minCardHeight: CGFloat {
            switch self {
            case .compact: return 74
            case .standard: return 94
            case .large: return 108
            }
        }
        var readingFontSize: CGFloat {
            switch self {
            case .compact: return 18
            case .standard: return 22
            case .large: return 26
            }
        }
        var consumerListHeight: CGFloat {
            switch self {
            case .compact: return 116
            case .standard: return 174
            case .large: return 232
            }
        }
    }

    static let menuBarSizeDefaultsKey = "housekeeper.menuBarSize"

    private enum ConsumerTab: String, CaseIterable {
        case ram = "Memory"
        case cpu = "CPU"
    }

    @AppStorage(Self.menuBarSizeDefaultsKey) private var menuBarSizeRaw: String = MenuBarSize.standard.rawValue
    private var menuBarSize: MenuBarSize {
        MenuBarSize(rawValue: menuBarSizeRaw) ?? .standard
    }

    @State private var openRoom: Room?
    @State private var openProcess: ProcessLoad?
    @State private var showRAMCleaner: Bool = false
    @State private var copiedBloatPID: pid_t? = nil
    @State private var pendingStop: StopKind?
    @State private var stopNote: String?
    @State private var stopNoteIsProblem = false
    @State private var selectedConsumerTab: ConsumerTab = .ram
    @State private var isTopConsumersExpanded: Bool = false
    @State private var isMemoryExpanded: Bool = false
    @State private var isProcessorExpanded: Bool = false
    @State private var showAdvancedSensors: Bool = false
    @ObservedObject private var blockedWatcher = BlockedAppWatcher.shared
    @ObservedObject private var menuBarPrefs = MenuBarPreferences.shared
    @ObservedObject private var localModels = LocalModelInventory.shared
    @State private var quickChatDraft = ""

    private var snapshot: VitalsSnapshot { vitals.snapshot }

    /// Crisp frosted surface opacity so desktop windows behind the popover never
    /// bleed into TOP MEMORY rows or fight with card text.
    private var panelSurfaceOpacity: Double {
        max(menuBarPrefs.cardOpacity, 0.88)
    }

    /// The header's octopus, drawn the same way whether it is moving or still.
    private func panelMark(at time: Double) -> some View {
        OctopusMark(
            time: time,
            color: HousekeepingInk.redLifted,
            effort: effort,
            rendering: .fullColour
        )
        .frame(width: 46, height: 46)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: menuBarSize.sectionSpacing) {
                // Floating Hero Maroon Liquid Glass Capsule Card
                VStack(alignment: .leading, spacing: 0) {
                    header
                    deviceSummary
                }
                .background(
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .fill(HousekeepingInk.surface.opacity(panelSurfaceOpacity))
                )
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .liquidGlassChrome(
                    in: RoundedRectangle(cornerRadius: 26, style: .continuous),
                    tint: HousekeepingInk.red.opacity(0.45)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.28), HousekeepingInk.redLifted.opacity(0.18), Color.white.opacity(0.06)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.8
                        )
                )
                .zIndex(2)

                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: menuBarSize.sectionSpacing) {
                        if let blocked = blockedWatcher.pendingApp {
                            blockedAppBanner(blocked)
                        }

                        if showRAMCleaner {
                            ramCleanupPage
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                                        .fill(HousekeepingInk.surface.opacity(panelSurfaceOpacity))
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                                .liquidGlassChrome(
                                    in: RoundedRectangle(cornerRadius: 24, style: .continuous),
                                    tint: HousekeepingInk.red.opacity(0.42)
                                )
                        } else if let process = openProcess {
                            processDetail(process)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                                        .fill(HousekeepingInk.surface.opacity(panelSurfaceOpacity))
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                                .liquidGlassChrome(
                                    in: RoundedRectangle(cornerRadius: 24, style: .continuous),
                                    tint: HousekeepingInk.red.opacity(0.42)
                                )
                        } else if let room = openRoom {
                            roomDetail(room)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                                        .fill(HousekeepingInk.surface.opacity(panelSurfaceOpacity))
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                                .liquidGlassChrome(
                                    in: RoundedRectangle(cornerRadius: 24, style: .continuous),
                                    tint: HousekeepingInk.red.opacity(0.42)
                                )
                        } else {
                            if menuBarPrefs.isVisible(.vitals) || menuBarPrefs.isVisible(.networkGraphics) {
                                rooms
                            }
                            if !snapshot.gpuBloatAlerts.isEmpty {
                                ForEach(snapshot.gpuBloatAlerts) { alert in
                                    gpuBloatBanner(alert)
                                }
                            }
                            if menuBarPrefs.isVisible(.topConsumers) {
                                topResourceConsumers
                            }
                            if menuBarPrefs.isVisible(.localModels) {
                                localModelsBox
                            }
                            if menuBarPrefs.isVisible(.chat) {
                                quickChatBox
                            }
                            if let blocker = snapshot.sleepBlocker {
                                sleepBlockerBanner(blocker)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .frame(maxWidth: .infinity)
                .layoutPriority(0)
                .zIndex(0)

                door
                    .zIndex(2)
        }
        .padding(menuBarSize.outerPadding)
        .frame(width: menuBarSize.width)
        .task {
            if menuBarPrefs.isVisible(.localModels) {
                await localModels.readIfNeeded()
            }
        }
        .background(Color.clear)
        // The panel is sized dynamically from the SwiftUI content height.
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: PanelHeightKey.self, value: proxy.size.height)
            }
        )
        .onPreferenceChange(PanelHeightKey.self) { height in
            onResize(height)
        }
        .onReceive(NotificationCenter.default.publisher(for: .housekeepingPanelClosed)) { _ in
            pendingStop = nil
            stopNote = nil
            openProcess = nil
            openRoom = nil
            showRAMCleaner = false
        }
    }

    // MARK: - Who is on duty

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            // Still, on purpose. Every animated frame inside a popover makes AppKit
            // re-solve the whole panel's Auto Layout, and measured on this Mac that
            // is about 1.4% of a core per frame: twelve frames a second of a
            // forty-six point drawing cost a fifth of a core, more than the rest of
            // the app put together. The mark in the menu bar still breathes, and so
            // does the one in the window; this one is the price the panel is not
            // going to pay.
            if let mascot = HousekeeperMascot.loadMacCleaning() ?? HousekeeperMascot.loadMascot() {
                Image(nsImage: mascot)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 44, height: 44)
            } else {
                panelMark(at: 0)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("HOUSEKEEPER")
                    .zoomSystemFont(size: 10.5, weight: .bold)
                    .tracking(1.1)
                    .foregroundStyle(HousekeepingInk.secondaryText)

                if snapshot.isMeasuring {
                    Text("Measuring the house…")
                        .zoomSystemFont(size: 14, weight: .semibold)
                        .foregroundStyle(HousekeepingInk.text)
                } else {
                    Text(verdictTitle)
                        .zoomSystemFont(size: 15, weight: .bold)
                        .foregroundStyle(scoreColor)

                    Text(verdictSubtitle)
                        .zoomSystemFont(size: 11)
                        .foregroundStyle(HousekeepingInk.secondaryText)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)
            scoreRing
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    /// The octopus works harder when the machine does: at rest she is barely
    /// breathing, at full load she is visibly pushing.
    private var effort: Double {
        min(1, max(0, (snapshot.cpu - 0.15) / 0.55))
    }

    private var verdictTitle: String {
        if let alert = vitals.healthAlert {
            switch alert {
            case .sustainedCPU: return "Sustained High CPU"
            case .seriousThermal: return "High Thermal Pressure"
            case .criticalThermal: return "Critical Thermal Pressure"
            case .gpuMemoryBloat: return "AI Memory Bloat"
            }
        }
        switch snapshot.healthScore {
        case 80...: return "Mac is Healthy"
        case 60..<80: return "Mac is Busy"
        default: return "Needs Attention"
        }
    }

    private var verdictSubtitle: String {
        if let alert = vitals.healthAlert {
            switch alert {
            case .sustainedCPU: return "CPU above 90% repeatedly. Check processes."
            case .seriousThermal: return "macOS reports serious thermal pressure."
            case .criticalThermal: return "Reduce heavy work and check cooling."
            case .gpuMemoryBloat(let name, let gb):
                return String(format: "%@ is holding %.1f GB.", name, gb)
            }
        }
        switch snapshot.healthScore {
        case 80...: return "Everything is running smoothly"
        case 60..<80: return "A few apps are working hard"
        default: return "Memory or disk is getting crowded"
        }
    }

    private var scoreColor: Color {
        if let alert = vitals.healthAlert {
            return alert.isCritical ? HousekeepingInk.negative : HousekeepingInk.caution
        }
        switch snapshot.healthScore {
        case 80...: return HousekeepingInk.positive
        case 60..<80: return HousekeepingInk.caution
        default: return HousekeepingInk.negative
        }
    }

    private var scoreRing: some View {
        ZStack {
            Circle()
                .stroke(HousekeepingInk.hairline, lineWidth: 3)
            Circle()
                .trim(from: 0, to: vitals.healthAlert == nil ? CGFloat(snapshot.healthScore) / 100 : 1)
                .stroke(scoreColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if vitals.healthAlert != nil {
                Image(systemName: "exclamationmark.triangle.fill")
                    .zoomSystemFont(size: 15, weight: .bold)
                    .foregroundStyle(scoreColor)
            } else {
                Text("\(snapshot.healthScore)")
                    .zoomSystemFont(size: 13, weight: .bold, design: .monospaced)
                    .foregroundStyle(HousekeepingInk.text)
                    .monospacedDigit()
            }
        }
        .frame(width: 40, height: 40)
        .help(vitals.healthAlert?.explanation ?? "One reading of the whole house: processor, memory and disk together.")
    }

    // MARK: - The machine, in a line

    private var deviceSummary: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "laptopcomputer")
                    .zoomSystemFont(size: 11)
                    .foregroundStyle(HousekeepingInk.secondaryText)

                Text(specsText)
                    .zoomSystemFont(size: 11, weight: .medium)
                    .foregroundStyle(HousekeepingInk.secondaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if let temp = snapshot.cpuTemperature {
                let thermalSuffix: String? = switch snapshot.thermalState {
                case .fair: "Warm"
                case .serious, .critical: "Hot"
                default: nil
                }
                let pillColor: Color = switch snapshot.thermalState {
                case .serious, .critical: HousekeepingInk.negative
                case .fair: HousekeepingInk.caution
                default: temp > 75 ? HousekeepingInk.negative : HousekeepingInk.secondaryText
                }
                HStack(spacing: 4) {
                    Image(systemName: "thermometer.medium")
                        .zoomSystemFont(size: 10)
                    Text(thermalSuffix.map { "\(Int(temp.rounded()))°C · \($0)" } ?? "\(Int(temp.rounded()))°C")
                        .zoomSystemFont(size: 11, weight: .semibold, design: .rounded)
                        .monospacedDigit()
                }
                .foregroundStyle(pillColor)
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .background(HousekeepingInk.surfaceRaised, in: Capsule())
                .overlay(Capsule().strokeBorder(HousekeepingInk.hairline, lineWidth: 0.6))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    private var specsText: String {
        var parts: [String] = []
        if !vitals.machineName.isEmpty {
            parts.append(vitals.machineName)
        }
        parts.append(VitalsFormat.gigabytes(ProcessInfo.processInfo.physicalMemory) + " RAM")
        if menuBarSize != .compact, !vitals.osVersion.isEmpty {
            parts.append(vitals.osVersion)
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - The rooms

    private var rooms: some View {
        VStack(alignment: .leading, spacing: menuBarSize.sectionSpacing - 2) {
            if menuBarPrefs.isVisible(.vitals) {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 10),
                        GridItem(.flexible(), spacing: 10)
                    ],
                    spacing: 10
                ) {
                    roomButton(.processor, help: "What the processor is doing, what the number means, and who is using it.") {
                        cpuCard
                    }
                    roomButton(.memory, help: "What the memory reading counts, and what is holding it.") {
                        memoryCard
                    }
                    roomButton(.disk, help: "How full the startup volume is, what that means, and how to measure what is taking the room.") {
                        diskCard
                    }
                    if let battery = snapshot.battery {
                        roomButton(.battery, help: "What the battery reading means right now.") {
                            batteryCard(battery)
                        }
                    } else {
                        roomButton(.processor, help: "Thermal state and cooling.") {
                            coolingCard
                        }
                    }
                }
            }

            if menuBarPrefs.isVisible(.networkGraphics) {
                // Advanced Sensors Disclosure (Network & GPU)
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showAdvancedSensors.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(showAdvancedSensors ? "Hide Network & Graphics" : "Network & Graphics")
                            .zoomSystemFont(size: 10.5, weight: .semibold, design: .rounded)
                        Image(systemName: showAdvancedSensors ? "chevron.up" : "chevron.down")
                            .zoomSystemFont(size: 8.5, weight: .bold)
                    }
                    .foregroundStyle(HousekeepingInk.text.opacity(0.86))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(HousekeepingInk.surface.opacity(0.35), in: Capsule())
                    .liquidGlassChrome(in: Capsule(), tint: HousekeepingInk.red.opacity(0.36), interactive: true)
                }
                .buttonStyle(.plain)
                .focusable(false)
                .frame(maxWidth: .infinity, alignment: .center)

                if showAdvancedSensors {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 10),
                            GridItem(.flexible(), spacing: 10)
                        ],
                        spacing: 10
                    ) {
                        roomButton(.network, help: "What the two traffic figures include.") {
                            networkCard
                        }
                        if let gpu = snapshot.gpu {
                            roomButton(.graphics, help: "How busy the graphics processor is.") {
                                gpuCard(gpu)
                            }
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    private func roomButton<Card: View>(
        _ room: Room,
        help: String,
        @ViewBuilder card: () -> Card
    ) -> some View {
        Button {
            show(room)
        } label: {
            card()
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "chevron.right")
                        .zoomSystemFont(size: 8.5, weight: .bold)
                        .foregroundStyle(HousekeepingInk.secondaryText.opacity(0.55))
                        .padding(8)
                }
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        // A plain button still takes keyboard focus, and the panel opens already
        // key — the first button would arrive wearing a blue ring nobody put there.
        .focusable(false)
        .help(help)
        .contextMenu {
            Button {
                onClose()
                onExplain(topic(for: room))
            } label: {
                Label("Ask the Housekeeper About \(room.title)", systemImage: "sparkles")
            }
            Button {
                show(room)
            } label: {
                Label("Open \(room.title) Room", systemImage: "macwindow")
            }
        }
    }

    private var cpuCard: some View {
        VitalsCard(title: "CPU", padding: menuBarSize.cardPadding, minHeight: menuBarSize.minCardHeight) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                reading(VitalsFormat.percent(snapshot.cpu))
                Spacer(minLength: 2)
                Text("\(snapshot.coreCount) cores")
                    .zoomSystemFont(size: 10, design: .monospaced)
                    .foregroundStyle(HousekeepingInk.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            MeterBar(
                fraction: min(1.0, max(0.0, snapshot.cpu)),
                color: snapshot.cpu < 0.6 ? HousekeepingInk.positive : (snapshot.cpu < 0.85 ? HousekeepingInk.caution : HousekeepingInk.redLifted)
            )
            Spacer(minLength: 0)
        }
    }

    private var memoryCard: some View {
        VitalsCard(
            title: "MEMORY",
            padding: menuBarSize.cardPadding,
            minHeight: menuBarSize.minCardHeight,
            headerTrailing: AnyView(
                Button {
                    openRAMCleaner()
                } label: {
                    Text("Clean")
                        .zoomSystemFont(size: 9.5, weight: .bold, design: .monospaced)
                        .foregroundStyle(HousekeepingInk.positive)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(HousekeepingInk.positive.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
                .help("Review idle AI models and workers you can safely unload to free RAM")
            )
        ) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                reading(VitalsFormat.gigabytesNumber(snapshot.memoryUsed))
                Text("/ \(VitalsFormat.gigabytes(snapshot.memoryTotal))")
                    .zoomSystemFont(size: 10, design: .monospaced)
                    .foregroundStyle(HousekeepingInk.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 0)
            }
            MeterBar(
                fraction: Double(snapshot.memoryUsed) / Double(max(snapshot.memoryTotal, 1)),
                color: memoryColor
            )
            Spacer(minLength: 0)
        }
    }

    private var memoryColor: Color {
        switch snapshot.memoryBreakdown.pressure {
        case .critical: return HousekeepingInk.negative
        case .warn: return HousekeepingInk.caution
        case .normal:
            let fraction = Double(snapshot.memoryUsed) / Double(max(snapshot.memoryTotal, 1))
            switch fraction {
            case ..<0.80: return HousekeepingInk.positive
            case ..<0.92: return HousekeepingInk.caution
            default: return HousekeepingInk.negative
            }
        }
    }

    private func pressureColor(_ level: MemoryPressureLevel) -> Color {
        switch level {
        case .normal: return HousekeepingInk.positive
        case .warn: return HousekeepingInk.caution
        case .critical: return HousekeepingInk.negative
        }
    }

    private var coolingCard: some View {
        VitalsCard(title: "COOLING", padding: menuBarSize.cardPadding, minHeight: menuBarSize.minCardHeight) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if let temp = snapshot.cpuTemperature {
                    reading("\(Int(temp.rounded()))°C")
                } else {
                    reading("Normal")
                }
                Spacer(minLength: 2)
                if let fan = snapshot.fanRPM, fan > 0 {
                    Text("\(Int(fan.rounded())) RPM")
                        .zoomSystemFont(size: 10.5, design: .monospaced)
                        .foregroundStyle(HousekeepingInk.secondaryText)
                }
            }
            MeterBar(
                fraction: Double(snapshot.cpuTemperature ?? 40) / 100.0,
                color: (snapshot.cpuTemperature ?? 40) > 75 ? HousekeepingInk.negative : HousekeepingInk.positive
            )
            Spacer(minLength: 0)
        }
    }

    private var diskCard: some View {
        VitalsCard(title: "DISK", padding: menuBarSize.cardPadding, minHeight: menuBarSize.minCardHeight) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                reading(VitalsFormat.percent(snapshot.diskFraction))
                Spacer(minLength: 2)
                Text("\(VitalsFormat.diskGigabytes(snapshot.diskFree)) free")
                    .zoomSystemFont(size: 10, design: .monospaced)
                    .foregroundStyle(HousekeepingInk.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            MeterBar(fraction: snapshot.diskFraction, color: diskColor)
            Spacer(minLength: 0)
        }
    }

    private var diskColor: Color {
        switch snapshot.diskFraction {
        case ..<0.8: return HousekeepingInk.positive
        case ..<0.92: return HousekeepingInk.caution
        default: return HousekeepingInk.negative
        }
    }

    private var networkCard: some View {
        VitalsCard(title: "NETWORK", padding: menuBarSize.cardPadding, minHeight: menuBarSize.minCardHeight) {
            HStack(spacing: 8) {
                Label(VitalsFormat.rate(snapshot.downPerSecond), systemImage: "arrow.down")
                Label(VitalsFormat.rate(snapshot.upPerSecond), systemImage: "arrow.up")
                Spacer(minLength: 0)
            }
            .zoomSystemFont(size: 10, weight: .medium, design: .monospaced)
            .foregroundStyle(HousekeepingInk.text)
            .lineLimit(1)

            Sparkline(values: snapshot.networkHistory, color: HousekeepingInk.positive)
                .frame(height: 24)
        }
    }

    private func gpuCard(_ value: Double) -> some View {
        VitalsCard(title: "GRAPHICS", padding: menuBarSize.cardPadding, minHeight: menuBarSize.minCardHeight) {
            HStack(alignment: .firstTextBaseline) {
                reading(VitalsFormat.percent(value))
                Spacer(minLength: 2)
            }
            MeterBar(fraction: value, color: HousekeepingInk.redLifted)
            Spacer(minLength: 0)
        }
    }

    private func batteryCard(_ battery: BatteryState) -> some View {
        VitalsCard(title: "BATTERY", padding: menuBarSize.cardPadding, minHeight: menuBarSize.minCardHeight) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                reading("\(battery.percent)%")
                Spacer(minLength: 2)
                Text(batteryNote(battery))
                    .zoomSystemFont(size: 10.5, design: .monospaced)
                    .foregroundStyle(HousekeepingInk.secondaryText)
                    .lineLimit(1)
            }
            MeterBar(
                fraction: Double(battery.percent) / 100,
                color: battery.charging ? HousekeepingInk.positive : HousekeepingInk.caution
            )
            Spacer(minLength: 0)
        }
    }

    private func batteryNote(_ battery: BatteryState) -> String {
        if battery.charging { return "charging" }
        if battery.onAC { return "on power" }
        if let left = VitalsFormat.minutes(battery.minutesLeft) { return "\(left) left" }
        return "on battery"
    }

    // MARK: - Top Resource Consumers

    private var topResourceConsumers: some View {
        let processes = selectedConsumerTab == .cpu ? snapshot.processes : snapshot.memoryHogs

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                sectionLabel(selectedConsumerTab == .cpu ? "TOP CPU" : "TOP MEMORY")
                Spacer()

                if !processes.isEmpty {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            isTopConsumersExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text(isTopConsumersExpanded ? "Less" : "All (\(processes.count))")
                                .zoomSystemFont(size: 10, weight: .semibold, design: .rounded)
                            Image(systemName: isTopConsumersExpanded ? "chevron.up" : "chevron.down")
                                .zoomSystemFont(size: 8, weight: .bold)
                        }
                        .foregroundStyle(HousekeepingInk.redLifted)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(HousekeepingInk.redLifted.opacity(0.14), in: Capsule())
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(.plain)
                    .focusable(false)
                    .help(isTopConsumersExpanded ? "Show compact list" : "Expand to view all active processes")
                }

                HStack(spacing: 2) {
                    ForEach(ConsumerTab.allCases, id: \.self) { tab in
                        let tabLabel = (menuBarSize == .compact && tab == .ram) ? "RAM" : tab.rawValue
                        Button {
                            selectedConsumerTab = tab
                        } label: {
                            Text(tabLabel)
                                .zoomSystemFont(size: 10.5, weight: selectedConsumerTab == tab ? .semibold : .medium, design: .rounded)
                                .foregroundStyle(selectedConsumerTab == tab ? HousekeepingInk.text : HousekeepingInk.secondaryText.opacity(0.8))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, menuBarSize == .compact ? 7 : 9)
                                .padding(.vertical, 3.5)
                                .background(
                                    selectedConsumerTab == tab
                                        ? Capsule().fill(HousekeepingInk.surfaceRaised)
                                        : Capsule().fill(Color.clear)
                                )
                        }
                        .buttonStyle(.plain)
                        .focusable(false)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
                .padding(2)
                .background(Color.white.opacity(0.04), in: Capsule())
            }

            if processes.isEmpty {
                Text("watching…")
                    .zoomSystemFont(size: 11, design: .monospaced)
                    .foregroundStyle(HousekeepingInk.secondaryText.opacity(0.6))
                    .padding(.vertical, 8)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 6) {
                        ForEach(processes) { process in
                            consumerRow(
                                process,
                                value: selectedConsumerTab == .cpu
                                    ? VitalsFormat.share(process.cpu)
                                    : VitalsFormat.megabytes(process.memory),
                                isCPU: selectedConsumerTab == .cpu
                            )
                        }
                    }
                    .padding(.trailing, 2)
                }
                .frame(height: isTopConsumersExpanded ? 260 : menuBarSize.consumerListHeight)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(HousekeepingInk.surface.opacity(panelSurfaceOpacity))
        )
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.24), HousekeepingInk.redLifted.opacity(0.18), Color.white.opacity(0.06)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.75
                )
        )
    }

    private var localModelsBox: some View {
        let loaded = localModels.groups.flatMap { group in
            group.models.filter(\.loaded).map { (group.runtime, group.runtime.title, $0) }
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "cpu")
                    .zoomSystemFont(size: 11, weight: .semibold)
                    .foregroundStyle(HousekeepingInk.redLifted)
                Text("LOCAL AI MODELS")
                    .zoomSystemFont(size: 10.5, weight: .bold)
                    .tracking(1.0)
                    .foregroundStyle(HousekeepingInk.secondaryText)
                Spacer()
                if localModels.isReading {
                    ProgressView().controlSize(.mini)
                } else {
                    Button {
                        Task { await localModels.read() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .zoomSystemFont(size: 10, weight: .semibold)
                            .foregroundStyle(HousekeepingInk.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .focusable(false)
                    .help("Refresh loaded local AI models")
                }
                if let onLocalModels {
                    Button("Manage") {
                        leaving(onLocalModels)()
                    }
                    .buttonStyle(.plain)
                    .zoomSystemFont(size: 10.5, weight: .semibold, design: .rounded)
                    .foregroundStyle(HousekeepingInk.redLifted)
                    .focusable(false)
                }
            }

            if loaded.isEmpty {
                let anyServerWaiting = localModels.groups.contains { $0.isServerLive }
                HStack(spacing: 6) {
                    Text(localModels.hasRead ? (anyServerWaiting ? "Local AI server running — no model loaded." : "No local models loaded in memory.") : "Checking local model runtimes…")
                        .zoomSystemFont(size: 11, design: .rounded)
                        .foregroundStyle(HousekeepingInk.secondaryText)
                    if localModels.hasRead && anyServerWaiting {
                        Spacer(minLength: 4)
                        workerStateBadge(.waitingUnloaded)
                    }
                }
            } else {
                ForEach(loaded.prefix(3), id: \.2.id) { runtime, runtimeTitle, model in
                    let liveState = localModelActivityState(runtime: runtime, model: model)
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(model.name)
                                    .zoomSystemFont(size: 11.5, weight: .semibold, design: .rounded)
                                    .foregroundStyle(HousekeepingInk.text)
                                    .lineLimit(1)
                                workerStateBadge(liveState)
                            }
                            let memText = model.residentBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .memory) } ?? "loaded"
                            Text("\(runtimeTitle) · \(memText)")
                                .zoomSystemFont(size: 10, design: .rounded)
                                .foregroundStyle(HousekeepingInk.secondaryText)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Button {
                            Task { await localModels.unload(model) }
                        } label: {
                            Text(localModels.busy == model.id ? "…" : "Unload")
                                .zoomSystemFont(size: 10, weight: .semibold, design: .rounded)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(HousekeepingInk.redLifted.opacity(0.18)))
                                .foregroundStyle(HousekeepingInk.redLifted)
                        }
                        .buttonStyle(.plain)
                        .disabled(localModels.busy != nil || liveState == .active)
                        .focusable(false)
                        .help(liveState == .active ? "Active inference in progress — wait until idle before unloading" : "Unload \(model.name) to free RAM")
                    }
                }
                if loaded.count > 3 {
                    Text("+ \(loaded.count - 3) more loaded")
                        .zoomSystemFont(size: 10, design: .rounded)
                        .foregroundStyle(HousekeepingInk.secondaryText)
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(HousekeepingInk.surface.opacity(panelSurfaceOpacity))
        )
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.24), HousekeepingInk.redLifted.opacity(0.18), Color.white.opacity(0.06)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.75
                )
        )
    }

    private var quickChatBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "bubble.left.and.text.bubble.right")
                    .zoomSystemFont(size: 11, weight: .semibold)
                    .foregroundStyle(HousekeepingInk.redLifted)
                Text("HOUSEKEEPER CHAT")
                    .zoomSystemFont(size: 10.5, weight: .bold)
                    .tracking(1.0)
                    .foregroundStyle(HousekeepingInk.secondaryText)
                Spacer()
                Button {
                    onClose()
                    FloatingChatController.shared.open()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .zoomSystemFont(size: 9.5, weight: .semibold)
                        Text("Pop Out")
                            .zoomSystemFont(size: 10.5, weight: .semibold, design: .rounded)
                    }
                    .foregroundStyle(HousekeepingInk.redLifted)
                }
                .buttonStyle(.plain)
                .focusable(false)
                .help("Open a floating, draggable chat window that stays open until you close it.")
            }

            HStack(spacing: 6) {
                TextField("Ask Housekeeper…", text: $quickChatDraft)
                    .textFieldStyle(.plain)
                    .zoomSystemFont(size: 11.5, design: .rounded)
                    .foregroundStyle(HousekeepingInk.text)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.white.opacity(0.07))
                    )
                    .onSubmit(sendQuickChat)

                Button(action: sendQuickChat) {
                    Image(systemName: "arrow.up.circle.fill")
                        .zoomSystemFont(size: 20)
                        .foregroundStyle(HousekeepingInk.redLifted)
                }
                .buttonStyle(.plain)
                .focusable(false)
                .help("Send in floating chat window")
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(HousekeepingInk.surface.opacity(panelSurfaceOpacity))
        )
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.24), HousekeepingInk.redLifted.opacity(0.18), Color.white.opacity(0.06)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.75
                )
        )
    }

    private func localModelActivityState(runtime: ModelRuntime, model: LocalModel) -> AIWorkerActivityState {
        if model.isLoading { return .active }
        if !model.loaded { return .waitingUnloaded }
        let matchingKind: AIWorkerKind? = {
            switch runtime {
            case .omlx: return .omlx
            case .museInference: return .museInference
            case .ollama: return .ollama
            case .mlx, .hermes: return .mlxLocalAI
            case .housekeeper: return .llamaServer
            default: return nil
            }
        }()
        if let kind = matchingKind,
           snapshot.memoryHogs.contains(where: { $0.workerKind == kind && $0.workerState == .active }) {
            return .active
        }
        return .idleModelInRAM
    }

    private func workerStateBadge(_ state: AIWorkerActivityState) -> some View {
        let color: Color = {
            switch state {
            case .active: return HousekeepingInk.positive
            case .idleModelInRAM: return HousekeepingInk.caution
            case .waitingUnloaded: return HousekeepingInk.secondaryText
            }
        }()
        return HStack(spacing: 3) {
            Circle()
                .fill(color)
                .frame(width: 5, height: 5)
            Text(state.badgeText)
                .zoomSystemFont(size: 8.5, weight: .semibold, design: .rounded)
                .lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 6)
        .padding(.vertical, 1.5)
        .background(color.opacity(0.14), in: Capsule())
        .fixedSize(horizontal: true, vertical: false)
    }

    private func gpuBloatBanner(_ alert: GPUMemoryBloatAlert) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .zoomSystemFont(size: 12)
                    .foregroundStyle(HousekeepingInk.negative)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(alert.title)
                        .zoomSystemFont(size: 11, weight: .bold, design: .rounded)
                        .foregroundStyle(HousekeepingInk.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(alert.detail)
                        .zoomSystemFont(size: 10, design: .rounded)
                        .foregroundStyle(HousekeepingInk.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(alert.diagnosticCopyText, forType: .string)
                    copiedBloatPID = alert.pid
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: copiedBloatPID == alert.pid ? "checkmark" : "doc.on.doc")
                            .zoomSystemFont(size: 9.5, weight: .semibold)
                        Text(copiedBloatPID == alert.pid ? "Copied Diagnostic" : "Copy Diagnostic")
                            .zoomSystemFont(size: 10, weight: .semibold, design: .rounded)
                    }
                    .foregroundStyle(HousekeepingInk.text)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(HousekeepingInk.surfaceRaised, in: Capsule())
                }
                .buttonStyle(.plain)
                .focusable(false)
                Spacer()
                Text("Not auto-killed")
                    .zoomSystemFont(size: 9.5, design: .rounded)
                    .foregroundStyle(HousekeepingInk.secondaryText)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(HousekeepingInk.surface.opacity(panelSurfaceOpacity))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(HousekeepingInk.negative.opacity(0.45), lineWidth: 0.9)
        )
    }

    private func openRAMCleaner() {
        stopNote = nil
        pendingStop = nil
        openProcess = nil
        openRoom = nil
        showRAMCleaner = true
        Task { await vitals.scanCleanableRAM() }
    }

    private var ramCleanupPage: some View {
        let selectedBytes = RAMCleanupPlanner.selectedBytes(in: vitals.ramCleanupItems)
        let hasSelected = vitals.ramCleanupItems.contains { $0.isSelected && !$0.isProtectedActive }

        return VStack(alignment: .leading, spacing: 10) {
            detailHeader("Clean Up RAM")

            Text("Only genuinely idle models and helpers are listed below. Active renders and live inference are protected so nothing is interrupted by accident.")
                .zoomSystemFont(size: 11)
                .foregroundStyle(HousekeepingInk.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)

            if let summary = vitals.ramCleanupSummary {
                HStack(spacing: 7) {
                    Image(systemName: "checkmark.circle.fill")
                        .zoomSystemFont(size: 12)
                        .foregroundStyle(HousekeepingInk.positive)
                    Text(summary)
                        .zoomSystemFont(size: 11, weight: .semibold, design: .rounded)
                        .foregroundStyle(HousekeepingInk.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(HousekeepingInk.positive.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 16)
            }

            if vitals.isScanningRAMCleanup {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Checking idle AI models and background workers…")
                        .zoomSystemFont(size: 11, design: .rounded)
                        .foregroundStyle(HousekeepingInk.secondaryText)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            } else if vitals.ramCleanupItems.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.shield.fill")
                            .zoomSystemFont(size: 13)
                            .foregroundStyle(HousekeepingInk.positive)
                        Text("Nothing idle to unload right now")
                            .zoomSystemFont(size: 12, weight: .semibold, design: .rounded)
                            .foregroundStyle(HousekeepingInk.text)
                    }
                    Text("No idle local AI models or speech workers are holding extra RAM. macOS manages its own disk caches automatically without placebo purge tools.")
                        .zoomSystemFont(size: 10.5)
                        .foregroundStyle(HousekeepingInk.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(HousekeepingInk.surfaceRaised.opacity(0.85), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .padding(.horizontal, 16)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 7) {
                        ForEach(Array(vitals.ramCleanupItems.enumerated()), id: \.element.id) { idx, item in
                            ramCleanupRow(index: idx, item: item)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 2)
                }
                .frame(maxHeight: 260)

                HStack(spacing: 6) {
                    Text(hasSelected
                         ? "Selected: frees ~\(VitalsFormat.megabytes(selectedBytes))"
                         : "Nothing selected")
                        .zoomSystemFont(size: 11.5, weight: .semibold, design: .rounded)
                        .foregroundStyle(hasSelected ? HousekeepingInk.positive : HousekeepingInk.secondaryText)
                        .monospacedDigit()
                    Spacer()
                    Button {
                        Task { await vitals.scanCleanableRAM() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .zoomSystemFont(size: 10.5, weight: .semibold)
                            .foregroundStyle(HousekeepingInk.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .focusable(false)
                    .help("Re-scan idle memory holders")
                }
                .padding(.horizontal, 16)
            }

            HStack(spacing: 8) {
                detailButton("Cancel", icon: "xmark") {
                    leaveDetail()
                }
                if !vitals.ramCleanupItems.isEmpty {
                    detailButton(
                        vitals.isCleaningRAM ? "Unloading…" : "Free Selected Memory",
                        icon: "memorychip",
                        primary: true
                    ) {
                        let snapshotItems = vitals.ramCleanupItems
                        Task { _ = await vitals.executeRAMCleanup(items: snapshotItems) }
                    }
                    .disabled(!hasSelected || vitals.isCleaningRAM)
                    .opacity((!hasSelected || vitals.isCleaningRAM) ? 0.45 : 1.0)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
    }

    private func ramCleanupRow(index: Int, item: RAMCleanupItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Button {
                guard !item.isProtectedActive, index < vitals.ramCleanupItems.count else { return }
                vitals.ramCleanupItems[index].isSelected.toggle()
            } label: {
                Image(systemName: item.isProtectedActive
                      ? "lock.shield.fill"
                      : (item.isSelected ? "checkmark.square.fill" : "square"))
                    .zoomSystemFont(size: 15, weight: .semibold)
                    .foregroundStyle(item.isProtectedActive
                                     ? HousekeepingInk.caution
                                     : (item.isSelected ? HousekeepingInk.positive : HousekeepingInk.secondaryText))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .disabled(item.isProtectedActive)
            .focusable(false)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.title)
                        .zoomSystemFont(size: 12, weight: .semibold, design: .rounded)
                        .foregroundStyle(HousekeepingInk.text)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(VitalsFormat.megabytes(item.bytesHeld))
                        .zoomSystemFont(size: 11.5, weight: .bold, design: .rounded)
                        .foregroundStyle(HousekeepingInk.text)
                        .monospacedDigit()
                }

                HStack(spacing: 6) {
                    Text(item.owner)
                        .zoomSystemFont(size: 10, design: .rounded)
                        .foregroundStyle(HousekeepingInk.secondaryText)
                        .lineLimit(1)
                    workerStateBadge(item.state)
                }

                Text(item.plainEffect)
                    .zoomSystemFont(size: 10)
                    .foregroundStyle(item.isProtectedActive ? HousekeepingInk.caution : HousekeepingInk.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(HousekeepingInk.surfaceRaised.opacity(0.90))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    item.isProtectedActive ? HousekeepingInk.caution.opacity(0.45) : HousekeepingInk.hairline.opacity(0.7),
                    lineWidth: 0.7
                )
        )
    }

    private func sendQuickChat() {
        let prompt = quickChatDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        quickChatDraft = ""
        onClose()
        FloatingChatController.shared.open(prompt: prompt.isEmpty ? nil : prompt)
    }

    private func consumerRow(_ process: ProcessLoad, value: String, isCPU: Bool) -> some View {
        let displayName = process.resolvedDisplayName ?? process.name
        let category = process.resolvedCategory ?? "Background Process"
        let subtitle = process.memberCount > 1 ? "\(category) · \(process.memberCount) processes" : category

        return HStack(spacing: 10) {
            ProcessIconView(
                pid: process.id,
                name: process.name,
                ownerApp: process.resolvedParentApp,
                fallbackSymbol: process.resolvedIconName,
                isCPU: isCPU,
                size: 24
            )

            Button {
                show(process)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(displayName)
                            .zoomSystemFont(size: 12.5, weight: .semibold)
                            .foregroundStyle(HousekeepingInk.text)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if process.bloatAlert != nil {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .zoomSystemFont(size: 10)
                                .foregroundStyle(HousekeepingInk.negative)
                        }
                    }

                    HStack(spacing: 5) {
                        Text(subtitle)
                            .zoomSystemFont(size: 10)
                            .foregroundStyle(HousekeepingInk.secondaryText.opacity(0.85))
                            .lineLimit(1)
                        if let state = process.workerState {
                            workerStateBadge(state)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable(false)
            .help(process.workerState?.plainExplanation(memoryBytes: process.memory) ?? "View details for \(displayName)")

            Spacer(minLength: 4)

            Text(value)
                .zoomSystemFont(size: 12, weight: .semibold, design: .rounded)
                .foregroundStyle(HousekeepingInk.secondaryText)
                .monospacedDigit()

            // 1-Click Quit button
            Button {
                performStop(.quit, process)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .zoomSystemFont(size: 14)
                    .foregroundStyle(HousekeepingInk.negative.opacity(0.75))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .focusable(false)
            .help("Quit \(displayName)")

            Button {
                show(process)
            } label: {
                Image(systemName: "chevron.right")
                    .zoomSystemFont(size: 9, weight: .bold)
                    .foregroundStyle(HousekeepingInk.secondaryText.opacity(0.4))
            }
            .buttonStyle(.plain)
            .focusable(false)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(HousekeepingInk.surfaceRaised.opacity(0.85))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(HousekeepingInk.hairline.opacity(0.65), lineWidth: 0.6)
        )
        .contextMenu {
            Button {
                let knowledge = ProcessKnowledge.resolve(pid: process.id, name: process.name)
                onClose()
                onExplain(.process(process, totalMemory: snapshot.memoryTotal, knowledge: knowledge))
            } label: {
                Label("Ask the Housekeeper", systemImage: "sparkles")
            }

            Divider()

            Button {
                show(process)
            } label: {
                Label("Inspect Details", systemImage: "info.circle")
            }

            if isRunning(process) {
                Divider()
                Button {
                    performStop(.quit, process)
                } label: {
                    Label("Quit \(displayName)", systemImage: "xmark.circle")
                }
                Button {
                    performStop(.force, process)
                } label: {
                    Label("Force Quit", systemImage: "bolt.circle")
                }
            }
        }
    }

    // MARK: - Opening and closing a page

    private func show(_ room: Room) {
        stopNote = nil
        pendingStop = nil
        openProcess = nil
        showRAMCleaner = false
        openRoom = room
    }

    private func show(_ process: ProcessLoad) {
        stopNote = nil
        pendingStop = nil
        openRoom = nil
        showRAMCleaner = false
        openProcess = process
    }

    private func leaveDetail() {
        pendingStop = nil
        stopNote = nil
        openProcess = nil
        openRoom = nil
        showRAMCleaner = false
        isMemoryExpanded = false
        isProcessorExpanded = false
    }

    private func detailHeader(_ title: String) -> some View {
        HStack(spacing: 6) {
            Button(action: leaveDetail) {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left")
                        .zoomSystemFont(size: 10, weight: .bold)
                    Text("Back")
                        .zoomSystemFont(size: 11.5, weight: .semibold, design: .monospaced)
                }
                .foregroundStyle(HousekeepingInk.redLifted)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable(false)

            Spacer(minLength: 6)

            Text(title.uppercased())
                .zoomSystemFont(size: 10.5, weight: .bold, design: .monospaced)
                .tracking(1.2)
                .foregroundStyle(HousekeepingInk.secondaryText)
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private func bodyText(_ text: String) -> some View {
        Text(text)
            .zoomSystemFont(size: 11.5)
            .foregroundStyle(HousekeepingInk.secondaryText)
            .lineSpacing(2.5)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
    }

    // MARK: - A room's page

    private func roomDetail(_ room: Room) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            detailHeader(room.title)
            roomReading(room)
            bodyText(roomExplanation(room))
            roomList(room)
            askButton(topic(for: room))
        }
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private func roomReading(_ room: Room) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            switch room {
            case .processor:
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    reading(VitalsFormat.percent(snapshot.cpu))
                    Spacer(minLength: 2)
                    Text("\(snapshot.coreCount) cores · \(VitalsFormat.share(snapshot.cpu * Double(snapshot.coreCount))) of chip")
                        .zoomSystemFont(size: 10.5, design: .monospaced)
                        .foregroundStyle(HousekeepingInk.secondaryText)
                }
                Sparkline(values: snapshot.cpuHistory, color: HousekeepingInk.redLifted)
                    .frame(height: 32)

            case .memory:
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    reading(VitalsFormat.gigabytesNumber(snapshot.memoryUsed))
                    Text("of \(VitalsFormat.gigabytes(snapshot.memoryTotal)) in use")
                        .zoomSystemFont(size: 10.5, design: .monospaced)
                        .foregroundStyle(HousekeepingInk.secondaryText)
                    Spacer(minLength: 2)
                    Text(snapshot.memoryBreakdown.pressure.label)
                        .zoomSystemFont(size: 9.5, weight: .bold, design: .rounded)
                        .foregroundStyle(pressureColor(snapshot.memoryBreakdown.pressure))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(pressureColor(snapshot.memoryBreakdown.pressure).opacity(0.16), in: Capsule())
                }
                Sparkline(values: snapshot.memoryHistory, color: memoryColor)
                    .frame(height: 32)
                memoryBreakdownPanel(snapshot.memoryBreakdown)

            case .disk:
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    reading(VitalsFormat.percent(snapshot.diskFraction))
                    Text("\(VitalsFormat.diskGigabytes(snapshot.diskFree)) free of \(VitalsFormat.diskGigabytes(snapshot.diskTotal))")
                        .zoomSystemFont(size: 10.5, design: .monospaced)
                        .foregroundStyle(HousekeepingInk.secondaryText)
                    Spacer(minLength: 2)
                }
                MeterBar(fraction: snapshot.diskFraction, color: diskColor)
                if snapshot.diskPurgeable >= 1_000_000_000 {
                    Text("Includes \(VitalsFormat.diskGigabytes(snapshot.diskPurgeable)) macOS purgeable space (freed automatically)")
                        .zoomSystemFont(size: 10)
                        .foregroundStyle(HousekeepingInk.secondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }

            case .network:
                HStack(spacing: 12) {
                    Label(VitalsFormat.rate(snapshot.downPerSecond), systemImage: "arrow.down")
                    Label(VitalsFormat.rate(snapshot.upPerSecond), systemImage: "arrow.up")
                    Spacer(minLength: 0)
                }
                .zoomSystemFont(size: 12, weight: .semibold, design: .monospaced)
                .foregroundStyle(HousekeepingInk.text)
                Sparkline(values: snapshot.networkHistory, color: HousekeepingInk.positive)
                    .frame(height: 32)

            case .graphics:
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if let gpu = snapshot.gpu {
                        reading(VitalsFormat.percent(gpu))
                        Spacer(minLength: 2)
                    } else {
                        Text("Not reported")
                            .zoomSystemFont(size: 12, weight: .semibold, design: .monospaced)
                            .foregroundStyle(HousekeepingInk.secondaryText)
                        Spacer(minLength: 2)
                    }
                }
                MeterBar(fraction: snapshot.gpu ?? 0, color: HousekeepingInk.redLifted)

            case .battery:
                if let battery = snapshot.battery {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        reading("\(battery.percent)%")
                        Text(batteryNote(battery))
                            .zoomSystemFont(size: 10.5, design: .monospaced)
                            .foregroundStyle(HousekeepingInk.secondaryText)
                        Spacer(minLength: 2)
                    }
                    MeterBar(
                        fraction: Double(battery.percent) / 100,
                        color: battery.charging ? HousekeepingInk.positive : HousekeepingInk.caution
                    )
                } else {
                    Text("This Mac did not report a battery.")
                        .zoomSystemFont(size: 10.5, design: .monospaced)
                        .foregroundStyle(HousekeepingInk.secondaryText)
                }
            }
        }
        .padding(.horizontal, 16)
    }

    private func sleepBlockerBanner(_ blocker: SleepBlocker) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "moon.zzz")
                .zoomSystemFont(size: 10)
                .foregroundStyle(HousekeepingInk.secondaryText.opacity(0.85))
            Text("Keeping Mac awake: \(blocker.processName)")
                .zoomSystemFont(size: 10.5, weight: .medium, design: .rounded)
                .foregroundStyle(HousekeepingInk.secondaryText)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(HousekeepingInk.surface.opacity(panelSurfaceOpacity), in: Capsule())
        .overlay(Capsule().strokeBorder(HousekeepingInk.hairline.opacity(0.65), lineWidth: 0.6))
        .help(blocker.reason)
    }

    private func memoryBreakdownPanel(_ breakdown: MemoryBreakdown) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            memoryBreakdownRow("Apps", note: "active app memory", bytes: breakdown.appBytes, color: HousekeepingInk.positive)
            memoryBreakdownRow("Wired & GPU", note: "AI models & kernel", bytes: breakdown.wiredBytes, color: HousekeepingInk.caution)
            memoryBreakdownRow("Compressed", note: "squeezed pages", bytes: breakdown.compressedBytes, color: HousekeepingInk.redLifted)
            Divider().opacity(0.25)
            memoryBreakdownRow("Cached Files", note: "auto-freed, not in use", bytes: breakdown.cachedFilesBytes, color: HousekeepingInk.secondaryText)
            if breakdown.swapUsedBytes > 0 {
                memoryBreakdownRow("Swap Used", note: "disk spillover", bytes: breakdown.swapUsedBytes, color: HousekeepingInk.negative)
            }
        }
        .padding(.top, 4)
    }

    private func memoryBreakdownRow(_ title: String, note: String, bytes: UInt64, color: Color) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(title)
                .zoomSystemFont(size: 10.5, weight: .semibold)
                .foregroundStyle(HousekeepingInk.text)
            Text(note)
                .zoomSystemFont(size: 9.5)
                .foregroundStyle(HousekeepingInk.secondaryText)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(VitalsFormat.gigabytes(bytes))
                .zoomSystemFont(size: 10.5, weight: .semibold, design: .monospaced)
                .monospacedDigit()
                .foregroundStyle(HousekeepingInk.text)
        }
    }

    private func roomExplanation(_ room: Room) -> String {
        switch room {
        case .processor:
            return "This is the share of the whole processor that was busy in the last second, added up across every core. Short spikes are ordinary. A figure that stays high while nothing visible is running is the case worth looking at — open a hand below to see what it is doing."
        case .memory:
            return "Matches Activity Monitor: App Memory + Wired & GPU (macOS kernel and Apple Silicon AI models) + Compressed. Cached Files are disk files macOS keeps handy and frees instantly when needed — they are shown separately and not counted as in use."
        case .disk:
            return "The volume macOS started from. macOS wants roughly a tenth free; below about 5%, caches, updates and the sleep image start failing. The panel can say how full it is, but not what is taking the room — measuring folders is the disk browser's job."
        case .network:
            return "Every app's traffic added together, measured between two readings a second apart. It says how much is moving, not who is moving it. While a VPN tunnel is up, the same bytes can be counted twice: once on the tunnel, once on the interface carrying it."
        case .graphics:
            return "How busy your Apple Silicon graphics processor is right now. Loading or running local AI models (like Qwen in oMLX), video editing, and 3D games normally push it to 85–95% while active, then drop back down when finished."
        case .battery:
            return "The charge left, and what macOS estimates for the time remaining at the current draw. Percent is charge, not health — a worn battery can read 100% and still empty quickly."
        }
    }

    @ViewBuilder
    private func roomList(_ room: Room) -> some View {
        switch room {
        case .processor:
            VStack(alignment: .leading, spacing: 10) {
                Text("CPU = your Mac’s main processor cores (100% = 1 full core). Apple Silicon GPU / Metal AI models are counted in Memory → Wired & GPU.")
                    .zoomSystemFont(size: 10.5, weight: .medium)
                    .foregroundStyle(HousekeepingInk.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if !snapshot.processes.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            sectionLabel("BUSIEST HANDS (\(snapshot.processes.count))")
                            Spacer()
                            if snapshot.processes.count > 4 {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        isProcessorExpanded.toggle()
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(isProcessorExpanded ? "Compact" : "Expand All (\(snapshot.processes.count))")
                                            .zoomSystemFont(size: 10, weight: .bold, design: .monospaced)
                                        Image(systemName: isProcessorExpanded ? "chevron.up" : "chevron.down")
                                            .zoomSystemFont(size: 8.5, weight: .bold)
                                    }
                                    .foregroundStyle(HousekeepingInk.redLifted)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .fill(HousekeepingInk.redLifted.opacity(0.12))
                                    )
                                }
                                .buttonStyle(.plain)
                                .focusable(false)
                            }
                        }

                        let procHeight: CGFloat = isProcessorExpanded ? 280 : min(CGFloat(max(snapshot.processes.count, 1)) * 44, 140)
                        ScrollView(.vertical, showsIndicators: true) {
                            LazyVStack(spacing: 5) {
                                ForEach(snapshot.processes) { process in
                                    detailHand(process, value: VitalsFormat.share(process.cpu))
                                }
                            }
                            .padding(.trailing, 2)
                            .padding(.vertical, 2)
                        }
                        .frame(height: procHeight)
                    }
                }
                detailButton("Cooling & Fan Controls", icon: "fan.fill") {
                    onClose()
                    onFans()
                }
            }
            .padding(.horizontal, 16)

        case .memory:
            VStack(alignment: .leading, spacing: 10) {
                detailButton("Clean Up RAM…", icon: "memorychip", primary: true) {
                    openRAMCleaner()
                }

                if snapshot.memoryTotal > 0 {
                    Text("Your apps: \(VitalsFormat.gigabytes(snapshot.measuredAppsMemoryTotal)) · macOS, kernel & root GPU: \(VitalsFormat.gigabytes(snapshot.otherSystemMemory))")
                        .zoomSystemFont(size: 10, design: .monospaced)
                        .foregroundStyle(HousekeepingInk.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !snapshot.memoryHogs.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            sectionLabel("BIGGEST HOLDERS (\(snapshot.memoryHogs.count))")
                            Spacer()
                            if snapshot.memoryHogs.count > 4 {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        isMemoryExpanded.toggle()
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(isMemoryExpanded ? "Compact" : "Expand All (\(snapshot.memoryHogs.count))")
                                            .zoomSystemFont(size: 10, weight: .bold, design: .monospaced)
                                        Image(systemName: isMemoryExpanded ? "chevron.up" : "chevron.down")
                                            .zoomSystemFont(size: 8.5, weight: .bold)
                                    }
                                    .foregroundStyle(HousekeepingInk.redLifted)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .fill(HousekeepingInk.redLifted.opacity(0.12))
                                    )
                                }
                                .buttonStyle(.plain)
                                .focusable(false)
                            }
                        }

                        let memHeight: CGFloat = isMemoryExpanded ? 300 : min(CGFloat(max(snapshot.memoryHogs.count, 1)) * 44, 150)
                        ScrollView(.vertical, showsIndicators: true) {
                            LazyVStack(spacing: 5) {
                                ForEach(snapshot.memoryHogs) { process in
                                    detailHand(process, value: VitalsFormat.megabytes(process.memory))
                                }
                            }
                            .padding(.trailing, 2)
                            .padding(.vertical, 2)
                        }
                        .frame(height: memHeight)
                    }
                }
            }
            .padding(.horizontal, 16)

        case .battery:
            VStack(alignment: .leading, spacing: 10) {
                if let onBatteryHealth {
                    detailButton("Battery Health Management", icon: "battery.100.bolt", primary: true) {
                        onClose()
                        onBatteryHealth()
                    }
                }
                if !snapshot.processes.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        sectionLabel("ENERGY CONSUMERS (\(snapshot.processes.count))")
                        ScrollView(.vertical, showsIndicators: true) {
                            LazyVStack(spacing: 5) {
                                ForEach(snapshot.processes) { process in
                                    detailHand(process, value: VitalsFormat.share(process.cpu))
                                }
                            }
                            .padding(.trailing, 2)
                            .padding(.vertical, 2)
                        }
                        .frame(maxHeight: 180)
                    }
                }
            }
            .padding(.horizontal, 16)

        case .network, .graphics:
            EmptyView()

        case .disk:
            VStack(alignment: .leading, spacing: 10) {
                if let ejectNote = vitals.ejectMessage {
                    Text(ejectNote)
                        .zoomSystemFont(size: 10.5, weight: .medium, design: .rounded)
                        .foregroundStyle(HousekeepingInk.text)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(HousekeepingInk.surfaceRaised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                if !snapshot.externalVolumes.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        sectionLabel("EXTERNAL DRIVES (\(snapshot.externalVolumes.count))")
                        ForEach(snapshot.externalVolumes) { volume in
                            HStack(spacing: 8) {
                                Image(systemName: "externaldrive.fill")
                                    .zoomSystemFont(size: 12)
                                    .foregroundStyle(HousekeepingInk.secondaryText)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(volume.name)
                                        .zoomSystemFont(size: 12, weight: .semibold)
                                        .foregroundStyle(HousekeepingInk.text)
                                        .lineLimit(1)
                                    Text("\(VitalsFormat.diskGigabytes(volume.freeBytes)) free of \(VitalsFormat.diskGigabytes(volume.totalBytes))")
                                        .zoomSystemFont(size: 10, design: .monospaced)
                                        .foregroundStyle(HousekeepingInk.secondaryText)
                                }
                                Spacer(minLength: 4)
                                Button {
                                    vitals.ejectVolume(volume)
                                } label: {
                                    HStack(spacing: 3) {
                                        Image(systemName: "eject.fill")
                                            .zoomSystemFont(size: 8.5)
                                        Text("Eject")
                                            .zoomSystemFont(size: 10, weight: .semibold, design: .rounded)
                                    }
                                    .foregroundStyle(HousekeepingInk.text)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(HousekeepingInk.surfaceRaised, in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .focusable(false)
                                .help("Safely eject \(volume.name)")
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                MenuBarDiskDriveHealthSection()

                if let onDriveHealth {
                    detailButton("Drive Health & SSD Wear", icon: "externaldrive.badge.checkmark", primary: true) {
                        onClose()
                        onDriveHealth()
                    }
                }
                detailButton("Explore with Space Lens", icon: "internaldrive", primary: onDriveHealth == nil) {
                    onClose()
                    onDisk()
                }
                detailButton("Scan for Clutter", icon: "sparkles") {
                    onClose()
                    onScan()
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func detailHand(_ process: ProcessLoad, value: String) -> some View {
        let displayName = process.resolvedDisplayName ?? process.name
        let category = process.resolvedCategory ?? "Background Process"

        return HStack(spacing: 10) {
            ProcessIconView(
                pid: process.id,
                name: process.name,
                ownerApp: process.resolvedParentApp,
                fallbackSymbol: process.resolvedIconName,
                size: 22
            )

            Button {
                show(process)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(displayName)
                        .zoomSystemFont(size: 12, weight: .semibold)
                        .foregroundStyle(HousekeepingInk.text)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    HStack(spacing: 5) {
                        Text(process.memberCount > 1 ? "\(category) · \(process.memberCount) processes" : category)
                            .zoomSystemFont(size: 9.5)
                            .foregroundStyle(HousekeepingInk.secondaryText.opacity(0.85))
                            .lineLimit(1)
                        if let state = process.workerState {
                            workerStateBadge(state)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable(false)

            Spacer(minLength: 4)

            Text(value)
                .zoomSystemFont(size: 11.5, weight: .bold, design: .monospaced)
                .foregroundStyle(HousekeepingInk.secondaryText)
                .monospacedDigit()

            Button {
                performStop(.quit, process)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .zoomSystemFont(size: 13.5)
                    .foregroundStyle(HousekeepingInk.negative.opacity(0.8))
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .focusable(false)
            .help("Quit \(displayName)")

            Button {
                show(process)
            } label: {
                Image(systemName: "chevron.right")
                    .zoomSystemFont(size: 8.5, weight: .bold)
                    .foregroundStyle(HousekeepingInk.secondaryText.opacity(0.45))
            }
            .buttonStyle(.plain)
            .focusable(false)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(HousekeepingInk.surfaceRaised.opacity(0.65))
        )
        .contextMenu {
            Button {
                let knowledge = ProcessKnowledge.resolve(pid: process.id, name: process.name)
                onClose()
                onExplain(.process(process, totalMemory: snapshot.memoryTotal, knowledge: knowledge))
            } label: {
                Label("Ask the Housekeeper", systemImage: "sparkles")
            }

            Divider()

            Button {
                show(process)
            } label: {
                Label("Inspect Details", systemImage: "info.circle")
            }

            if isRunning(process) {
                Divider()
                Button {
                    performStop(.quit, process)
                } label: {
                    Label("Quit \(displayName)", systemImage: "xmark.circle")
                }
                Button {
                    performStop(.force, process)
                } label: {
                    Label("Force Quit", systemImage: "bolt.circle")
                }
            }
        }
    }

    private func topic(for room: Room) -> HousekeeperTopic {
        switch room {
        case .processor: return .processor(snapshot)
        case .memory: return .memory(snapshot)
        case .disk: return .disk(snapshot)
        case .network: return .network(snapshot)
        case .graphics: return .graphics(snapshot)
        case .battery:
            guard let battery = snapshot.battery else { return .battery(BatteryState(percent: 0, charging: false, onAC: false, minutesLeft: nil)) }
            return .battery(battery)
        }
    }

    // MARK: - A process's page

    private func processDetail(_ stored: ProcessLoad) -> some View {
        // The stored row is the one that was pressed; the snapshot may have a
        // fresher figure for the same process.
        let process = snapshot.processes.first { $0.id == stored.id }
            ?? snapshot.memoryHogs.first { $0.id == stored.id }
            ?? stored
        let running = isRunning(process)
        let knowledge = ProcessKnowledge.resolve(pid: process.id, name: process.name)

        return VStack(alignment: .leading, spacing: 9) {
            detailHeader("process \(process.id)")

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    ProcessIconView(
                        pid: process.id,
                        name: process.name,
                        ownerApp: knowledge.parentApp ?? process.resolvedParentApp,
                        fallbackSymbol: knowledge.icon,
                        size: 22
                    )
                    Text(knowledge.displayName)
                        .zoomSystemFont(size: 15, weight: .semibold)
                        .foregroundStyle(HousekeepingInk.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    Text(knowledge.category)
                        .zoomSystemFont(size: 9.5, weight: .medium, design: .monospaced)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule().fill(HousekeepingInk.surfaceRaised)
                        )
                        .foregroundStyle(HousekeepingInk.secondaryText)
                }

                if knowledge.displayName != process.name {
                    Text(process.name)
                        .zoomSystemFont(size: 10.5, design: .monospaced)
                        .foregroundStyle(HousekeepingInk.secondaryText)
                }

                HStack(spacing: 12) {
                    reading(VitalsFormat.share(process.cpu))
                    Text("of one core")
                        .zoomSystemFont(size: 10.5, design: .monospaced)
                        .foregroundStyle(HousekeepingInk.secondaryText)
                    Spacer(minLength: 2)
                    Text(VitalsFormat.megabytes(process.memory))
                        .zoomSystemFont(size: 13, weight: .semibold, design: .monospaced)
                        .foregroundStyle(HousekeepingInk.text)
                        .monospacedDigit()
                    Text("held")
                        .zoomSystemFont(size: 10.5, design: .monospaced)
                        .foregroundStyle(HousekeepingInk.secondaryText)
                }
            }
            .padding(.horizontal, 16)

            // Housekeeping Knowledge Card
            VStack(alignment: .leading, spacing: 6) {
                if let parent = knowledge.parentApp {
                    HStack(spacing: 5) {
                        Image(systemName: "link")
                            .zoomSystemFont(size: 9.5, weight: .bold)
                            .foregroundStyle(HousekeepingInk.redLifted)
                        Text("Connected to:")
                            .zoomSystemFont(size: 9.5, weight: .medium)
                            .foregroundStyle(HousekeepingInk.secondaryText)
                        Text(parent)
                            .zoomSystemFont(size: 9.5, weight: .semibold)
                            .foregroundStyle(HousekeepingInk.text)
                        if let ppid = knowledge.parentPid {
                            Text("(PID \(ppid))")
                                .zoomSystemFont(size: 8.5, design: .monospaced)
                                .foregroundStyle(HousekeepingInk.secondaryText.opacity(0.8))
                        }
                    }
                }

                if let state = process.workerState {
                    HStack(spacing: 6) {
                        workerStateBadge(state)
                        Text(state.plainExplanation(memoryBytes: process.memory))
                            .zoomSystemFont(size: 9.5)
                            .foregroundStyle(HousekeepingInk.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if let bloat = process.bloatAlert {
                    gpuBloatBanner(bloat)
                }

                if let work = knowledge.workingOn {
                    HStack(spacing: 5) {
                        Image(systemName: "hammer.fill")
                            .zoomSystemFont(size: 9)
                            .foregroundStyle(HousekeepingInk.redLifted)
                        Text("Active workload:")
                            .zoomSystemFont(size: 9.5, weight: .medium)
                            .foregroundStyle(HousekeepingInk.secondaryText)
                        Text(work)
                            .zoomSystemFont(size: 9, weight: .semibold, design: .monospaced)
                            .foregroundStyle(HousekeepingInk.text)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                Text(knowledge.summary)
                    .zoomSystemFont(size: 9.5)
                    .foregroundStyle(HousekeepingInk.text.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)

                HStack(alignment: .top, spacing: 5) {
                    Circle()
                        .fill(safetyColor(knowledge.safetyLevel))
                        .frame(width: 6, height: 6)
                        .padding(.top, 4)
                    Text(knowledge.safetyAdvice)
                        .zoomSystemFont(size: 9)
                        .foregroundStyle(HousekeepingInk.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(HousekeepingInk.surfaceRaised)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(HousekeepingInk.hairline, lineWidth: 1)
            )
            .padding(.horizontal, 16)

            bodyText(running
                ? "A quit is a request: it can save, close and exit on its own terms. A force quit takes the memory away where it stands, and anything unsaved in it is lost."
                : "This process is no longer running. It is kept here until you go back so the row does not vanish under your hand.")

            if let stopNote {
                Text(stopNote)
                    .zoomSystemFont(size: 10, design: .monospaced)
                    .foregroundStyle(stopNoteIsProblem ? HousekeepingInk.negative : HousekeepingInk.positive)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
            }

            if running {
                if let pendingStop {
                    confirmation(pendingStop, process)
                } else {
                    HStack(spacing: 8) {
                        if knowledge.safetyLevel == .systemProtected {
                            Text("System Protected Process")
                                .zoomSystemFont(size: 10.5, weight: .semibold, design: .monospaced)
                                .foregroundStyle(HousekeepingInk.caution)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        } else {
                            detailButton("Quit", icon: "xmark.circle", primary: true) {
                                stopNote = nil
                                pendingStop = .quit
                            }
                            detailButton("Force Quit", icon: "bolt.circle") {
                                stopNote = nil
                                pendingStop = .force
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }

            askButton(.process(process, totalMemory: snapshot.memoryTotal, knowledge: knowledge))
        }
        .padding(.bottom, 12)
    }

    private func safetyColor(_ level: ProcessSafetyLevel) -> Color {
        switch level {
        case .safeToQuit: return HousekeepingInk.positive
        case .caution: return HousekeepingInk.caution
        case .systemProtected: return HousekeepingInk.negative
        }
    }

    private func confirmation(_ kind: StopKind, _ process: ProcessLoad) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(kind == .quit
                 ? "Ask \(process.name) to quit?"
                 : "Force \(process.name) to quit?")
                .zoomSystemFont(size: 10, weight: .semibold, design: .monospaced)
                .foregroundStyle(HousekeepingInk.text)
                .lineLimit(2)

            Text(kind == .quit
                 ? "It will be asked to save and close. A process that cannot close on its own may stay open."
                 : "It will not be asked to save. Anything unsaved in it is lost.")
                .zoomSystemFont(size: 9.5)
                .foregroundStyle(HousekeepingInk.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                detailButton("Cancel", icon: "arrow.uturn.backward") {
                    pendingStop = nil
                }
                detailButton(kind == .quit ? "Quit" : "Force Quit",
                             icon: kind == .quit ? "xmark.circle" : "bolt.circle",
                             primary: true) {
                    performStop(kind, process)
                }
            }
        }
        .padding(.horizontal, 16)
    }

    private func performStop(_ kind: StopKind, _ process: ProcessLoad) {
        if let error = vitals.stop(process, force: kind == .force) {
            stopNote = error
            stopNoteIsProblem = true
        } else {
            stopNote = kind == .force
                ? "Force quit sent to \(process.name)."
                : "Quit sent to \(process.name)."
            stopNoteIsProblem = false
        }
        pendingStop = nil
    }

    private func isRunning(_ process: ProcessLoad) -> Bool {
        process.id > 0 && kill(process.id, 0) == 0
    }

    // MARK: - Buttons inside a page

    private func blockedAppBanner(_ candidate: BlockedAppCandidate) -> some View {
        let appIcon = NSWorkspace.shared.icon(forFile: candidate.path)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(nsImage: appIcon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 34, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("\(candidate.name) was blocked by macOS")
                            .zoomCustomFont("Avenir Next", size: 13, weight: .semibold)
                            .foregroundStyle(HousekeepingInk.text)
                            .lineLimit(1)
                    }
                    Text("macOS holds newly downloaded apps in \(candidate.folderLabel). Click Approve & Open to clear only its download flag and launch it—your Gatekeeper settings stay protected.")
                        .zoomSystemFont(size: 11)
                        .foregroundStyle(HousekeepingInk.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                Button {
                    blockedWatcher.dismissPending()
                } label: {
                    Image(systemName: "xmark")
                        .zoomSystemFont(size: 10, weight: .bold)
                        .foregroundStyle(HousekeepingInk.secondaryText)
                        .padding(5)
                }
                .buttonStyle(.plain)
                .focusable(false)
                .help("Dismiss")
            }

            if let msg = blockedWatcher.actionMessage {
                Text(msg)
                    .zoomSystemFont(size: 10.5)
                    .foregroundStyle(HousekeepingInk.caution)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                detailButton(
                    blockedWatcher.isApproving ? "Approving…" : "Approve & Open",
                    icon: "checkmark.shield.fill",
                    primary: !blockedWatcher.showPrivacyFallback
                ) {
                    blockedWatcher.approveAndOpen(candidate)
                }
                .disabled(blockedWatcher.isApproving)

                detailButton(
                    "Privacy & Security",
                    icon: "gearshape.fill",
                    primary: blockedWatcher.showPrivacyFallback
                ) {
                    blockedWatcher.openPrivacySettings()
                }

                if blockedWatcher.showPrivacyFallback {
                    detailButton("Finder", icon: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([candidate.url])
                    }
                } else {
                    detailButton("Dismiss", icon: "xmark.circle") {
                        blockedWatcher.dismissPending()
                    }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(HousekeepingInk.surface.opacity(0.62))
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .liquidGlassChrome(
            in: RoundedRectangle(cornerRadius: 22, style: .continuous),
            tint: HousekeepingInk.caution.opacity(0.32),
            interactive: true
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(HousekeepingInk.caution.opacity(0.45), lineWidth: 0.9)
        )
    }

    private func detailButton(
        _ title: String,
        icon: String,
        primary: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            HousekeepingFeedback.press()
            action()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .zoomSystemFont(size: 11.5, weight: .semibold)
                Text(title)
                    .zoomCustomFont("Avenir Next", size: 12, weight: .semibold)
                    .lineLimit(1)
            }
            .foregroundStyle(primary ? Color.white : HousekeepingInk.text)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(
                Capsule(style: .continuous)
                    .fill(primary ? HousekeepingInk.red : HousekeepingInk.surfaceRaised)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(primary ? 0.34 : 0.22),
                                primary ? HousekeepingInk.redLifted.opacity(0.45) : HousekeepingInk.hairline
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.9
                    )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(DoorPressableStyle())
        .focusable(false)
    }

    private func askButton(_ topic: HousekeeperTopic) -> some View {
        detailButton("Ask the Housekeeper", icon: "bubble.left.and.text.bubble.right") {
            onClose()
            onExplain(topic)
        }
        .padding(.horizontal, 16)
        .help("Opens the housekeeper on this reading. It explains; Housekeeping decides.")
    }

    // MARK: - The door

    private var door: some View {
        VStack(spacing: 8) {
            if let note = vitals.ramPurgeMessage {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .zoomSystemFont(size: 11)
                        .foregroundStyle(HousekeepingInk.positive)
                    Text(note)
                        .zoomSystemFont(size: 10, weight: .bold, design: .monospaced)
                        .foregroundStyle(HousekeepingInk.text)
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(HousekeepingInk.positive.opacity(0.12))
                )
            }

            if menuBarPrefs.isVisible(.quickActions) {
                LiquidGlassGroup(spacing: 6) {
                    HStack(spacing: 6) {
                        DoorButton(title: "Open App", icon: "macwindow", action: leaving(onOpen))
                        DoorButton(title: "Clean RAM", icon: "memorychip", action: { openRAMCleaner() })
                        if let onRouteSweep {
                            DoorButton(title: "Route Sweep", icon: "network", action: leaving(onRouteSweep))
                        }
                        if let onSpeedTest {
                            DoorButton(title: "Speed Test", icon: "speedometer", action: leaving(onSpeedTest))
                        }
                    }
                }
            }

            HStack(spacing: menuBarSize == .compact ? 5 : 8) {
                Toggle(menuBarSize == .compact ? "Login" : "Open at login", isOn: Binding(
                    get: { loginItem.enabled },
                    set: { loginItem.setEnabled($0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .zoomSystemFont(size: 11, weight: .medium, design: .rounded)
                .foregroundStyle(HousekeepingInk.text.opacity(0.85))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .focusable(false)

                HStack(spacing: 2) {
                    ForEach(MenuBarSize.allCases) { size in
                        let selected = menuBarSize == size
                        Button {
                            menuBarSizeRaw = size.rawValue
                            onResize(0)
                        } label: {
                            Text(size.shortLabel)
                                .zoomSystemFont(size: 9.5, weight: .bold, design: .rounded)
                                .foregroundStyle(selected ? .white : HousekeepingInk.secondaryText)
                                .frame(width: 18, height: 16)
                                .background(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(selected ? HousekeepingInk.redLifted.opacity(0.85) : Color.clear)
                                )
                        }
                        .buttonStyle(.plain)
                        .focusable(false)
                        .help("Menu bar size: \(size.title)")
                    }
                }
                .padding(2)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(HousekeepingInk.text.opacity(0.08))
                )
                .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 2)

                Button {
                    leaving(onUpdates)()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .zoomSystemFont(size: 9.5)
                        if menuBarSize != .compact {
                            Text("Updates")
                                .zoomSystemFont(size: 11, weight: .medium, design: .rounded)
                                .lineLimit(1)
                        }
                    }
                    .foregroundStyle(HousekeepingInk.text.opacity(0.88))
                    .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(.plain)
                .focusable(false)
                .help("Check for Housekeeping updates")

                Text("·")
                    .foregroundStyle(HousekeepingInk.secondaryText.opacity(0.5))

                Button("Quit") { onQuit() }
                    .buttonStyle(.plain)
                    .zoomSystemFont(size: 11, weight: .semibold, design: .rounded)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(HousekeepingInk.redLifted)
                    .focusable(false)
                    .help("Quit Housekeeping. The octopus leaves the menu bar.")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(HousekeepingInk.surface.opacity(panelSurfaceOpacity), in: Capsule())
            .liquidGlassChrome(in: Capsule(), tint: HousekeepingInk.red.opacity(0.40))
            .overlay(
                Capsule()
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.26), Color.white.opacity(0.06)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.7
                    )
            )

            if loginItem.needsApproval {
                HStack(spacing: 4) {
                    Text("macOS is waiting for you to allow it.")
                        .zoomSystemFont(size: 10.5, design: .rounded)
                        .foregroundStyle(HousekeepingInk.caution)
                    Button("Allow…") { loginItem.openSystemSettings() }
                        .buttonStyle(.plain)
                        .zoomSystemFont(size: 10.5, weight: .semibold, design: .rounded)
                        .foregroundStyle(HousekeepingInk.redLifted)
                        .focusable(false)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(HousekeepingInk.surface.opacity(0.45), in: Capsule())
                .liquidGlassChrome(in: Capsule(), tint: HousekeepingInk.caution.opacity(0.3))
            }

            if let problem = loginItem.problem {
                Text(problem)
                    .zoomSystemFont(size: 10.5, design: .rounded)
                    .foregroundStyle(HousekeepingInk.negative)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(HousekeepingInk.surface.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }

    /// The popover closes before the window opens, so the click does not leave a
    /// panel hanging over whatever was just brought forward.
    private func leaving(_ action: @escaping () -> Void) -> () -> Void {
        return {
            onClose()
            action()
        }
    }

    // MARK: - Small parts

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .zoomSystemFont(size: 11, weight: .semibold, design: .rounded)
            .tracking(0.6)
            .foregroundStyle(HousekeepingInk.secondaryText.opacity(0.9))
    }

    private func reading(_ text: String) -> some View {
        Text(text)
            .zoomSystemFont(size: menuBarSize.readingFontSize, weight: .bold, design: .rounded)
            .foregroundStyle(HousekeepingInk.text)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .layoutPriority(2)
    }

    private var hairline: some View {
        Rectangle()
            .fill(HousekeepingInk.hairline.opacity(0.75))
            .frame(height: 0.75)
    }
}

// MARK: - Height reporting

private struct PanelHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

// MARK: - Cards

struct VitalsCard<Content: View>: View {
    @ObservedObject private var menuBarPrefs = MenuBarPreferences.shared
    let title: String
    let padding: CGFloat
    let minHeight: CGFloat
    let headerTrailing: AnyView?
    let content: Content

    init(
        title: String,
        padding: CGFloat = 14,
        minHeight: CGFloat = 94,
        headerTrailing: AnyView? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.padding = padding
        self.minHeight = minHeight
        self.headerTrailing = headerTrailing
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(title)
                    .zoomSystemFont(size: 10.5, weight: .semibold, design: .rounded)
                    .tracking(0.6)
                    .foregroundStyle(HousekeepingInk.secondaryText)
                    .lineLimit(1)
                Spacer(minLength: 2)
                if let headerTrailing {
                    headerTrailing
                        .padding(.trailing, 14)
                }
            }
            content
        }
        .padding(padding)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(HousekeepingInk.surface.opacity(max(menuBarPrefs.cardOpacity, 0.88)))
        )
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.24), HousekeepingInk.redLifted.opacity(0.18), Color.white.opacity(0.06)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.75
                )
        )
    }
}

/// Scoped observer so DriveHealthEngine publishes only redraw the Disk room detail page,
/// never the entire MenuBarPanel on every tick.
private struct MenuBarDiskDriveHealthSection: View {
    @ObservedObject private var driveHealth = DriveHealthEngine.shared

    var body: some View {
        Group {
            if !driveHealth.drives.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("DRIVE SMART HEALTH")
                        .zoomSystemFont(size: 10, weight: .bold, design: .rounded)
                        .tracking(0.8)
                        .foregroundStyle(HousekeepingInk.secondaryText)
                    ForEach(driveHealth.drives) { drive in
                        HStack(spacing: 8) {
                            Image(systemName: drive.isInternal ? "internaldrive.fill" : "externaldrive.fill")
                                .zoomSystemFont(size: 11.5)
                                .foregroundStyle(drive.overallStatus == .verified ? HousekeepingInk.positive : HousekeepingInk.caution)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(drive.displayName)
                                    .zoomSystemFont(size: 11.5, weight: .semibold)
                                    .foregroundStyle(HousekeepingInk.text)
                                    .lineLimit(1)
                                Text(drive.plainSummary)
                                    .zoomSystemFont(size: 10)
                                    .foregroundStyle(HousekeepingInk.secondaryText)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 4)
                            if let temp = drive.smart?.temperatureCelsius {
                                Text("\(temp)°C")
                                    .zoomSystemFont(size: 10.5, weight: .semibold, design: .rounded)
                                    .monospacedDigit()
                                    .foregroundStyle(HousekeepingInk.text)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2.5)
                                    .background(HousekeepingInk.surfaceRaised, in: Capsule())
                            }
                        }
                    }
                }
            }
        }
        .onAppear {
            if driveHealth.drives.isEmpty && !driveHealth.isScanning {
                driveHealth.refresh()
            }
        }
    }
}

struct DoorButton: View {
    @ObservedObject private var menuBarPrefs = MenuBarPreferences.shared
    let title: String
    let icon: String
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            HousekeepingFeedback.press()
            action()
        } label: {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .zoomSystemFont(size: 15, weight: .semibold)
                    .symbolRenderingMode(.monochrome)
                    .frame(width: 22, height: 18, alignment: .center)
                    .foregroundStyle(isHovered ? HousekeepingInk.redLifted : HousekeepingInk.text)
                    .scaleEffect(isHovered && !reduceMotion ? 1.10 : 1.0)
                Text(title)
                    .zoomSystemFont(size: 10.5, weight: .medium, design: .rounded)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .foregroundStyle(HousekeepingInk.text)
            }
            .frame(maxWidth: .infinity, minHeight: 54)
            .padding(.horizontal, 4)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(isHovered ? HousekeepingInk.red.opacity(0.62) : HousekeepingInk.surface.opacity(max(menuBarPrefs.cardOpacity, 0.88)))
            )
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .liquidGlassChrome(
                in: RoundedRectangle(cornerRadius: 20, style: .continuous),
                tint: isHovered ? HousekeepingInk.redLifted.opacity(0.50) : HousekeepingInk.red.opacity(0.38),
                interactive: true
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isHovered ? 0.38 : 0.24),
                                HousekeepingInk.redLifted.opacity(isHovered ? 0.45 : 0.14),
                                Color.white.opacity(0.06)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.75
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .animation(HousekeepingMotion.hover, value: isHovered)
        }
        .buttonStyle(DoorPressableStyle())
        .onHover { isHovered = $0 }
        .focusable(false)
    }
}

private struct DoorPressableStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(HousekeepingMotion.press, value: configuration.isPressed)
    }
}

// MARK: - Drawings

struct Sparkline: View {
    let values: [Double]
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            let points = points(in: proxy.size)
            ZStack {
                if points.count > 1 {
                    Path { path in
                        path.move(to: CGPoint(x: points[0].x, y: proxy.size.height))
                        for point in points { path.addLine(to: point) }
                        path.addLine(to: CGPoint(x: points[points.count - 1].x, y: proxy.size.height))
                        path.closeSubpath()
                    }
                    .fill(
                        LinearGradient(
                            colors: [color.opacity(0.16), color.opacity(0.01)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    Path { path in
                        path.move(to: points[0])
                        for point in points.dropFirst() { path.addLine(to: point) }
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                } else {
                    Rectangle()
                        .fill(color.opacity(0.14))
                        .frame(height: 1)
                        .frame(maxHeight: .infinity, alignment: .center)
                }
            }
        }
    }

    private func points(in size: CGSize) -> [CGPoint] {
        guard !values.isEmpty, size.width > 0, size.height > 0 else { return [] }
        let slots = max(values.count, 2)
        let step = size.width / CGFloat(slots - 1)
        let usable = max(size.height - 3, 1)
        return values.enumerated().map { index, value in
            let level = min(1, max(0, value))
            return CGPoint(
                x: CGFloat(index) * step,
                y: 1.5 + usable * (1 - CGFloat(level))
            )
        }
    }
}

struct MeterBar: View {
    let fraction: Double
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(HousekeepingInk.redShaded.opacity(0.9))
                Capsule()
                    .fill(color)
                    .frame(width: max(3, proxy.size.width * CGFloat(min(1, max(0, fraction)))))
            }
        }
        .frame(height: 6)
    }
}

// MARK: - Process Icon Resolution

public final class ProcessIconProvider {
    private final class CachedIconEntry {
        let image: NSImage?
        init(_ image: NSImage?) { self.image = image }
    }

    public static let shared = ProcessIconProvider()
    private let cache = NSCache<NSString, CachedIconEntry>()

    private init() {
        cache.countLimit = 400
    }

    public func clearCache() {
        cache.removeAllObjects()
    }

    public func icon(for pid: pid_t, name: String, ownerApp: String? = nil) -> NSImage? {
        let ownerKey = ownerApp ?? ""
        let key = "\(pid):\(name):\(ownerKey)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached.image
        }

        let resolved = resolveIconUncached(for: pid, name: name, ownerApp: ownerApp)
        // Cache both hits and nil misses so iconless background daemons never re-scan
        // runningApplications, /Applications, and LaunchServices on every SwiftUI tick.
        cache.setObject(CachedIconEntry(resolved), forKey: key)
        return resolved
    }

    private func resolveIconUncached(for pid: pid_t, name: String, ownerApp: String?) -> NSImage? {
        // 0. Use pre-resolved owning app when available (or cached ProcessKnowledge on fallback).
        let effectiveOwner: String? = {
            if let ownerApp, !ownerApp.isEmpty { return ownerApp }
            return ProcessKnowledge.resolve(pid: pid, name: name).parentApp
        }()
        if let owner = effectiveOwner, !owner.isEmpty {
            if let icon = appIcon(named: owner) {
                return icon
            }
        }
        if name == "Finder" {
            return NSWorkspace.shared.icon(forFile: "/System/Library/CoreServices/Finder.app")
        }
        if name.hasPrefix("Safari") {
            if let safariURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari") {
                return NSWorkspace.shared.icon(forFile: safariURL.path)
            }
        }
        // Do not return Safari's icon for unattributed WebKit helpers when Safari isn't the owner.
        if name.contains("WebKit") || name.contains("WebContent") {
            return nil
        }

        // 1. NSRunningApplication lookup by PID
        if pid > 0, let runningApp = NSRunningApplication(processIdentifier: pid), let icon = runningApp.icon {
            return icon
        }

        // 2. Binary path inspection via proc_pidpath
        let execPath = ProcessKnowledge.path(for: pid)
        if !execPath.isEmpty {
            if let appRange = execPath.range(of: ".app") {
                let bundlePath = String(execPath[..<appRange.upperBound])
                return NSWorkspace.shared.icon(forFile: bundlePath)
            }
        }

        // 3. Match against running applications localizedName or bundleIdentifier
        let runningApps = NSWorkspace.shared.runningApplications
        if let app = runningApps.first(where: {
            guard let loc = $0.localizedName else { return false }
            return loc.localizedCaseInsensitiveCompare(name) == .orderedSame ||
                   name.localizedCaseInsensitiveContains(loc) ||
                   loc.localizedCaseInsensitiveContains(name)
        }), let icon = app.icon {
            return icon
        }

        // 4. Clean name for Electron/Chromium helpers or secondary processes
        var cleanName = name
        for suffix in [" (Renderer)", " (GPU)", " (Plugin)", " Helper", " Web Content", " Networking"] {
            cleanName = cleanName.replacingOccurrences(of: suffix, with: "")
        }

        if let app = runningApps.first(where: {
            guard let loc = $0.localizedName else { return false }
            return loc.localizedCaseInsensitiveCompare(cleanName) == .orderedSame
        }), let icon = app.icon {
            return icon
        }

        // 5. Look for an app on disk in common application folders
        for baseDir in ["/Applications", "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities", "/System/Library/CoreServices"] {
            let candidate = "\(baseDir)/\(cleanName).app"
            if FileManager.default.fileExists(atPath: candidate) {
                return NSWorkspace.shared.icon(forFile: candidate)
            }
        }

        // 6. Check if NSWorkspace knows an app URL for this name or bundle identifier
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: cleanName) {
            return NSWorkspace.shared.icon(forFile: appURL.path)
        }

        return nil
    }

    private func appIcon(named appName: String) -> NSImage? {
        let runningApps = NSWorkspace.shared.runningApplications
        if let app = runningApps.first(where: {
            guard let loc = $0.localizedName else { return false }
            return loc.localizedCaseInsensitiveCompare(appName) == .orderedSame
        }), let icon = app.icon {
            return icon
        }
        for baseDir in ["/Applications", "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities", "/System/Library/CoreServices"] {
            let candidate = "\(baseDir)/\(appName).app"
            if FileManager.default.fileExists(atPath: candidate) {
                return NSWorkspace.shared.icon(forFile: candidate)
            }
        }
        return nil
    }
}

struct ProcessIconView: View {
    let pid: pid_t
    let name: String
    var ownerApp: String? = nil
    var fallbackSymbol: String? = nil
    var isCPU: Bool = false
    var size: CGFloat = 18

    var body: some View {
        if let image = ProcessIconProvider.shared.icon(for: pid, name: name, ownerApp: ownerApp) {
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        } else {
            let symbol = (fallbackSymbol?.isEmpty == false ? fallbackSymbol! : (isCPU ? "cpu" : "memorychip"))
            ZStack {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(HousekeepingInk.surfaceRaised)
                Image(systemName: symbol)
                    .zoomSystemFont(size: size * 0.58, weight: .semibold)
                    .foregroundStyle(HousekeepingInk.secondaryText.opacity(0.85))
            }
            .frame(width: size, height: size)
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .stroke(HousekeepingInk.hairline, lineWidth: 0.5)
            )
        }
    }
}
