// Housekeeping — SSD & External Drive SMART Health View
//
// Displays internal and external SSD SMART wear, temperature, data read/written,
// power-on hours, unsafe shutdowns, and USB link stability in plain English.

import SwiftUI
import AppKit

struct DriveHealthView: View {
    @Environment(\.uiStyle) private var style
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var appState: AppState
    @StateObject private var engine = DriveHealthEngine.shared

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 22) {
                headerBar

                if let msg = engine.installMessage {
                    statusBanner(msg)
                }

                if engine.smartctlPath == nil {
                    smartEngineNoticeCard
                }

                if engine.isScanning && engine.drives.isEmpty {
                    TaskProgressCue(
                        title: "Reading Drive Health…",
                        detail: "Checking macOS SMART telemetry, SSD wear, temperature, and USB link stability.",
                        symbol: "externaldrive.badge.checkmark"
                    )
                } else if engine.drives.isEmpty {
                    emptyStateCard
                } else {
                    ForEach(engine.drives) { drive in
                        driveCard(drive)
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 960, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .background { HousekeepingBackdrop(style: style) }
        .onAppear {
            if engine.drives.isEmpty {
                engine.refresh()
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Image(systemName: "externaldrive.badge.checkmark")
                        .zoomSystemFont(size: 24, weight: .semibold)
                        .foregroundStyle(style.accent)
                    Text("Drive Health & SSD Wear")
                        .font(style.titleFont)
                        .foregroundStyle(style.text)
                }
                Text("Live SMART wear, temperature, unsafe shutdowns, and USB cable stability for your Mac and external SSDs.")
                    .font(style.bodyFont)
                    .foregroundStyle(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            HStack(spacing: 8) {
                ThemeButton(
                    title: engine.isScanning ? "Checking…" : "Refresh",
                    systemImage: "arrow.clockwise",
                    isEnabled: !engine.isScanning,
                    help: "Re-read SMART telemetry and USB link counters"
                ) {
                    engine.refresh()
                }

                ThemeButton(
                    title: "Ask Housekeeper",
                    systemImage: "bubble.left.and.bubble.right.fill",
                    isPrimary: true,
                    help: "Explain SSD wear, temperature, or USB disconnect counts"
                ) {
                    appState.housekeeperTopic = .driveHealth(engine.drives)
                    appState.showHousekeeper = true
                }
            }
        }
    }

    private func statusBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(style.accent)
            Text(message)
                .font(style.smallFont)
                .foregroundStyle(style.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button {
                engine.installMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .zoomSystemFont(size: 10, weight: .semibold)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss message")
        }
        .padding(14)
        .housekeepingCard(cornerRadius: 16, highlighted: true)
    }

    private var smartEngineNoticeCard: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: "wrench.adjustable")
                .zoomSystemFont(size: 22)
                .foregroundStyle(style.accent)

            VStack(alignment: .leading, spacing: 3) {
                Text("Optional: Add Extended SMART Engine (smartmontools)")
                    .font(style.labelFont)
                    .foregroundStyle(style.text)
                Text("macOS already supplies native NVMe wear and temperature for most drives. Installing smartmontools adds exact firmware IDs, temperature limits, and SATA enclosure support.")
                    .font(style.smallFont)
                    .foregroundStyle(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 10)

            ThemeButton(
                title: engine.isInstallingEngine ? "Installing…" : "Install Engine",
                systemImage: "arrow.down.circle",
                isPrimary: true,
                isEnabled: !engine.isInstallingEngine,
                help: "Runs brew install smartmontools"
            ) {
                engine.installSmartmontools()
            }
        }
        .padding(18)
        .housekeepingCard(cornerRadius: 20, highlighted: true)
    }

    private var emptyStateCard: some View {
        HStack(spacing: 14) {
            Image(systemName: "internaldrive")
                .zoomSystemFont(size: 26)
                .foregroundStyle(style.secondaryText)
            VStack(alignment: .leading, spacing: 4) {
                Text("No physical drives detected yet")
                    .font(style.labelFont)
                Text("Click Refresh to scan your internal SSD and connected external drives.")
                    .font(style.smallFont)
                    .foregroundStyle(style.secondaryText)
            }
            Spacer()
        }
        .padding(20)
        .housekeepingCard(cornerRadius: 20)
    }

    // MARK: - Drive Card (Flat Grouping, Zero Nested Cards)

    private func driveCard(_ drive: DriveReport) -> some View {
        let statusTint = color(for: drive.overallStatus)
        return VStack(alignment: .leading, spacing: 16) {
            // Title Row
            HStack(alignment: .center, spacing: 14) {
                IconChip(
                    systemImage: drive.isInternal ? "internaldrive.fill" : "externaldrive.fill",
                    tint: statusTint,
                    size: 40
                )

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(drive.displayName)
                            .font(style.isRetro ? style.titleFont : TextZoom.customFont(size: 20, weight: .semibold))
                            .foregroundStyle(style.text)
                        BadgePill(
                            text: drive.overallStatus.title,
                            systemImage: statusSymbol(for: drive.overallStatus),
                            tint: statusTint
                        )
                    }
                    Text("\(drive.modelName) · \(drive.protocolName) · \(formatSize(drive.totalBytes)) · /dev/\(drive.bsdName)")
                        .font(style.smallFont)
                        .foregroundStyle(style.secondaryText)
                        .monospacedDigit()
                }

                Spacer(minLength: 10)

                if let temp = drive.smart?.temperatureCelsius {
                    temperaturePill(temp, warningThreshold: drive.smart?.warningTempThreshold)
                }

                if drive.isEjectableExternal {
                    ThemeButton(
                        title: "Eject",
                        systemImage: "eject.fill",
                        help: "Safely unmount and eject \(drive.displayName)"
                    ) {
                        engine.ejectDrive(drive)
                    }
                }
            }

            // Plain-English Summary
            Text(drive.plainSummary)
                .font(style.bodyFont)
                .foregroundStyle(style.text)
                .fixedSize(horizontal: false, vertical: true)

            // Life / Wear Bar when available
            if let life = drive.smart?.lifeRemainingPercent {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Estimated SSD Life Remaining")
                            .font(style.labelFont)
                            .foregroundStyle(style.secondaryText)
                        Spacer()
                        Text("\(life)%")
                            .zoomSystemFont(size: 16, weight: .bold, design: .rounded)
                            .foregroundStyle(life > 30 ? style.positive : (life > 10 ? style.caution : style.negative))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                    ProgressBar(
                        fraction: Double(life) / 100.0,
                        height: 8,
                        tint: life > 30 ? style.positive : (life > 10 ? style.caution : style.negative)
                    )
                }
            }

            Divider().opacity(0.45)

            // Clean Metric Columns (Aligned on Hairlines, No Nested Boxes)
            LazyVGrid(
                columns: [
                    GridItem(.flexible(minimum: 150), spacing: 18, alignment: .leading),
                    GridItem(.flexible(minimum: 150), spacing: 18, alignment: .leading),
                    GridItem(.flexible(minimum: 150), spacing: 18, alignment: .leading),
                    GridItem(.flexible(minimum: 150), spacing: 18, alignment: .leading)
                ],
                alignment: .leading,
                spacing: 14
            ) {
                metricCell("macOS SMART", drive.diskutilSmartStatus, tint: drive.diskutilSmartStatus.lowercased().contains("fail") ? style.negative : style.positive)

                if let free = drive.freeBytes {
                    metricCell("Free Space", formatSize(free))
                }
                if let spare = drive.smart?.availableSparePercent {
                    metricCell("Spare Reserve", "\(spare)%")
                }
                if let hours = drive.smart?.powerOnHours {
                    metricCell("Power-On Time", "\(hours) hrs")
                }
                if let cycles = drive.smart?.powerCycles {
                    metricCell("Power Cycles", "\(cycles)")
                }
                if let written = drive.smart?.dataWrittenBytes {
                    metricCell("Total Written", formatSize(Int64(clamping: written)))
                }
                if let read = drive.smart?.dataReadBytes {
                    metricCell("Total Read", formatSize(Int64(clamping: read)))
                }
                if let mediaErrors = drive.smart?.mediaErrors {
                    metricCell("Media Errors", "\(mediaErrors)", tint: mediaErrors > 0 ? style.negative : style.positive)
                }
                if let unsafe = drive.smart?.unsafeShutdowns {
                    metricCell("Unsafe Shutdowns", "\(unsafe)", tint: unsafe > 25 ? style.caution : style.text)
                }
                if let usb = drive.usb {
                    metricCell(
                        "USB Link Resets",
                        "\(usb.linkErrorCount)",
                        tint: usb.linkErrorCount > 0 ? style.caution : style.positive
                    )
                    metricCell(
                        "I/O Read/Write Errs",
                        "\(usb.ioReadErrors) / \(usb.ioWriteErrors)",
                        tint: (usb.ioReadErrors + usb.ioWriteErrors) > 0 ? style.negative : style.positive
                    )
                }
                if let fw = drive.firmwareVersion {
                    metricCell("Firmware", fw)
                }
            }

            if let note = drive.smart?.note {
                Text(note)
                    .font(style.smallFont)
                    .foregroundStyle(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(22)
        .housekeepingCard(cornerRadius: 22, prominent: drive.isInternal)
        .animation(reduceMotion ? nil : HousekeepingMotion.settle, value: engine.drives)
    }

    private func metricCell(_ label: String, _ value: String, tint: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(style.smallFont)
                .foregroundStyle(style.secondaryText)
            Text(value)
                .zoomSystemFont(size: 14, weight: .semibold, design: .rounded)
                .foregroundStyle(tint ?? style.text)
                .monospacedDigit()
                .lineLimit(1)
        }
    }

    private func temperaturePill(_ celsius: Int, warningThreshold: Int?) -> some View {
        let warn = warningThreshold ?? 72
        let tint: Color = celsius >= warn ? style.negative : (celsius >= 60 ? style.caution : style.positive)
        return HStack(spacing: 5) {
            Image(systemName: "thermometer.medium")
                .zoomSystemFont(size: 11, weight: .semibold)
            Text("\(celsius)°C")
                .zoomSystemFont(size: 12.5, weight: .bold, design: .rounded)
                .monospacedDigit()
                .contentTransition(.numericText())
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 11)
        .padding(.vertical, 5)
        .background(Capsule().fill(tint.opacity(0.14)))
        .overlay(Capsule().strokeBorder(tint.opacity(0.32), lineWidth: 0.9))
    }

    private func color(for status: DriveHealthStatus) -> Color {
        switch status {
        case .verified: return style.positive
        case .warning: return style.caution
        case .critical: return style.negative
        case .unknown: return style.secondaryText
        }
    }

    private func statusSymbol(for status: DriveHealthStatus) -> String {
        switch status {
        case .verified: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .critical: return "xmark.octagon.fill"
        case .unknown: return "questionmark.circle"
        }
    }

    private func formatSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
