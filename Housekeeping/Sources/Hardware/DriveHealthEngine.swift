// Housekeeping — SSD & External Drive SMART Health Engine
//
// Reads native Darwin diskutil SMART telemetry (`SMARTDeviceSpecificKeysMayVaryNotGuaranteed`),
// IOKit USB link-error / block-driver error counters, and optional `smartctl -a -j`
// (smartmontools) enrichment off the main thread with strict timeouts and 0.0% idle CPU.

import Foundation
import AppKit

public enum DriveHealthStatus: String, Codable, Sendable, Equatable {
    case verified
    case warning
    case critical
    case unknown

    public var title: String {
        switch self {
        case .verified: return "Healthy"
        case .warning: return "Watch"
        case .critical: return "Failing"
        case .unknown: return "Limited"
        }
    }
}

public struct DriveSmartMetrics: Sendable, Equatable {
    public let temperatureCelsius: Int?
    public let percentageUsed: Int?
    public let availableSparePercent: Int?
    public let availableSpareThresholdPercent: Int?
    public let powerOnHours: Int?
    public let powerCycles: Int?
    public let unsafeShutdowns: Int?
    public let mediaErrors: Int?
    public let errorLogEntries: Int?
    public let dataReadBytes: UInt64?
    public let dataWrittenBytes: UInt64?
    public let warningTempThreshold: Int?
    public let criticalTempThreshold: Int?
    public let note: String?

    public var lifeRemainingPercent: Int? {
        guard let used = percentageUsed else { return nil }
        return max(0, min(100, 100 - used))
    }
}

public struct DriveUSBTelemetry: Sendable, Equatable {
    public let linkSpeed: String?
    public let linkErrorCount: Int
    public let ioReadErrors: Int
    public let ioWriteErrors: Int
    public let ioReadRetries: Int
    public let ioWriteRetries: Int

    public var totalErrorsAndRetries: Int {
        linkErrorCount + ioReadErrors + ioWriteErrors + ioReadRetries + ioWriteRetries
    }
}

public struct DriveReport: Identifiable, Sendable, Equatable {
    public var id: String { bsdName }
    public let bsdName: String
    public let displayName: String
    public let modelName: String
    public let serialNumber: String?
    public let firmwareVersion: String?
    public let protocolName: String
    public let isInternal: Bool
    public let isSolidState: Bool
    public let totalBytes: Int64
    public let freeBytes: Int64?
    public let mountPath: String?
    public let diskutilSmartStatus: String
    public let overallStatus: DriveHealthStatus
    public let smart: DriveSmartMetrics?
    public let usb: DriveUSBTelemetry?
    public let plainSummary: String

    public var isEjectableExternal: Bool {
        !isInternal && mountPath != nil
    }
}

public struct SmartctlParsed: Sendable, Equatable {
    public let modelName: String?
    public let serialNumber: String?
    public let firmwareVersion: String?
    public let smartPassed: Bool?
    public let metrics: DriveSmartMetrics?
    public let getLogPageUnsupported: Bool
}

@MainActor
public final class DriveHealthEngine: ObservableObject {
    public static let shared = DriveHealthEngine()

    @Published public private(set) var drives: [DriveReport] = []
    @Published public private(set) var isScanning = false
    @Published public private(set) var smartctlPath: String? = DriveHealthEngine.findSmartctlBinary()
    @Published public private(set) var lastUpdated: Date?
    @Published public var installMessage: String?
    @Published public private(set) var isInstallingEngine = false

    private init() {}

    public func refresh() {
        guard !isScanning else { return }
        isScanning = true
        let smartctl = Self.findSmartctlBinary()
        smartctlPath = smartctl

        Task.detached(priority: .userInitiated) {
            let reports = Self.collectDriveReports(smartctlPath: smartctl)
            await MainActor.run {
                self.drives = reports
                self.lastUpdated = Date()
                self.isScanning = false
            }
        }
    }

    public func installSmartmontools() {
        guard !isInstallingEngine else { return }
        guard let brew = Self.findBrewBinary() else {
            installMessage = "Homebrew was not found on this Mac. Open Terminal Health in Housekeeper to install Homebrew first."
            return
        }
        isInstallingEngine = true
        installMessage = "Installing smartmontools via Homebrew…"

        Task.detached(priority: .userInitiated) {
            let result = Self.runCommand(executable: brew, arguments: ["install", "smartmontools"], timeout: 120)
            let updatedBinary = Self.findSmartctlBinary()
            await MainActor.run {
                self.isInstallingEngine = false
                self.smartctlPath = updatedBinary
                if result.status == 0, updatedBinary != nil {
                    self.installMessage = "Drive Health Engine (smartmontools) installed cleanly."
                    self.refresh()
                } else {
                    let tail = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.installMessage = tail.isEmpty
                        ? "Could not install smartmontools (exit code \(result.status))."
                        : "Homebrew reported: \(String(tail.suffix(240)))"
                }
            }
        }
    }

    public func ejectDrive(_ drive: DriveReport) {
        guard let mountPath = drive.mountPath else { return }
        let url = URL(fileURLWithPath: mountPath)
        Task.detached(priority: .userInitiated) {
            do {
                try NSWorkspace.shared.unmountAndEjectDevice(at: url)
                try? await Task.sleep(nanoseconds: 600_000_000)
                await MainActor.run {
                    self.installMessage = "Safely ejected \(drive.displayName)."
                    self.refresh()
                }
            } catch {
                await MainActor.run {
                    self.installMessage = "Could not eject \(drive.displayName): \(error.localizedDescription)"
                }
            }
        }
    }

    // MARK: - Discovery & Parsing (Pure / Off-Main)

    public nonisolated static func findSmartctlBinary(fileManager: FileManager = .default) -> String? {
        for candidate in ["/opt/homebrew/bin/smartctl", "/usr/local/bin/smartctl", "/opt/local/bin/smartctl"] {
            if fileManager.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    public nonisolated static func findBrewBinary(fileManager: FileManager = .default) -> String? {
        for candidate in ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"] {
            if fileManager.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    /// Parses `diskutil list -plist` into physical whole-disk BSD identifiers (`disk0`, `disk4`, ...),
    /// excluding synthesized APFS containers and disk images.
    public nonisolated static func parsePhysicalWholeDisks(fromDiskutilListPlist data: Data) -> [String] {
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let entries = root["AllDisksAndPartitions"] as? [[String: Any]] else {
            return []
        }
        var result: [String] = []
        for entry in entries {
            guard let bsd = entry["DeviceIdentifier"] as? String else { continue }
            // Synthesized APFS containers carry APFSVolumes directly and no GUID_partition_scheme.
            if entry["APFSVolumes"] != nil { continue }
            if (entry["OSInternal"] as? Bool) == true { continue }
            let content = (entry["Content"] as? String) ?? ""
            if content == "GUID_partition_scheme" || content == "FDisk_partition_scheme" || content == "Apple_partition_scheme" {
                result.append(bsd)
            }
        }
        return result
    }

    /// Maps a physical whole-disk identifier (e.g. `disk4`) to mounted volume metadata
    /// using `diskutil list -plist` APFS container store mapping + mounted URLs.
    public nonisolated static func resolveMountedVolume(
        forPhysicalDisk physicalBSD: String,
        diskutilListPlist data: Data
    ) -> (name: String, mountPath: String, freeBytes: Int64?)? {
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let entries = root["AllDisksAndPartitions"] as? [[String: Any]] else {
            return nil
        }

        // Collect all partition identifiers belonging to this physical disk.
        var partitionIDs: Set<String> = [physicalBSD]
        var directMount: (String, String)?
        if let diskEntry = entries.first(where: { ($0["DeviceIdentifier"] as? String) == physicalBSD }),
           let parts = diskEntry["Partitions"] as? [[String: Any]] {
            for part in parts {
                if let id = part["DeviceIdentifier"] as? String {
                    partitionIDs.insert(id)
                    if let mp = part["MountPoint"] as? String, !mp.isEmpty {
                        let volName = (part["VolumeName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                            ?? URL(fileURLWithPath: mp).lastPathComponent
                        directMount = (volName, mp)
                    }
                }
            }
        }

        if let directMount {
            return (directMount.0, directMount.1, freeSpaceBytes(at: directMount.1))
        }

        // Match synthesized APFS containers whose PhysicalStore belongs to `physicalBSD`.
        for entry in entries {
            guard let stores = entry["APFSPhysicalStores"] as? [[String: Any]] else { continue }
            let ownsContainer = stores.contains { store in
                if let id = store["DeviceIdentifier"] as? String {
                    return partitionIDs.contains(id)
                }
                return false
            }
            guard ownsContainer, let volumes = entry["APFSVolumes"] as? [[String: Any]] else { continue }
            // Prefer "/" or "/Volumes/..." user-visible Data/mounted volumes.
            let sorted = volumes.sorted { lhs, rhs in
                let lm = (lhs["MountPoint"] as? String) ?? ""
                let rm = (rhs["MountPoint"] as? String) ?? ""
                if lm == "/" { return true }
                if rm == "/" { return false }
                if lm.hasPrefix("/Volumes/") != rm.hasPrefix("/Volumes/") { return lm.hasPrefix("/Volumes/") }
                return lm.count < rm.count
            }
            for vol in sorted {
                guard let mp = vol["MountPoint"] as? String, !mp.isEmpty else { continue }
                if mp.hasPrefix("/System/Volumes/") && mp != "/System/Volumes/Data" { continue }
                let volName = (vol["VolumeName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? (mp == "/" ? "Macintosh HD" : URL(fileURLWithPath: mp).lastPathComponent)
                return (volName, mp, freeSpaceBytes(at: mp))
            }
        }
        return nil
    }

    private nonisolated static func freeSpaceBytes(at mountPath: String) -> Int64? {
        let url = URL(fileURLWithPath: mountPath)
        if let vals = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]) {
            if let important = vals.volumeAvailableCapacityForImportantUsage { return important }
            if let avail = vals.volumeAvailableCapacity { return Int64(avail) }
        }
        return nil
    }

    /// Parses macOS `diskutil info -plist <bsd>` SMART dictionary (`SMARTDeviceSpecificKeysMayVaryNotGuaranteed`).
    public nonisolated static func parseDiskutilInfoPlist(_ data: Data) -> (
        mediaName: String,
        protocolName: String,
        isInternal: Bool,
        isSolidState: Bool,
        totalBytes: Int64,
        smartStatus: String,
        deviceTreePath: String?,
        smartMetrics: DriveSmartMetrics?
    )? {
        guard let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return nil
        }
        let mediaName = (dict["MediaName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (dict["IORegistryEntryName"] as? String)
            ?? "Storage Drive"
        let protocolName = (dict["BusProtocol"] as? String) ?? "Unknown"
        let isInternal = (dict["Internal"] as? Bool) ?? false
        let isSolidState = (dict["SolidState"] as? Bool) ?? true
        let totalBytes = (dict["TotalSize"] as? NSNumber)?.int64Value
            ?? (dict["Size"] as? NSNumber)?.int64Value
            ?? 0
        let smartStatus = (dict["SMARTStatus"] as? String) ?? "Not Supported"
        let deviceTreePath = dict["DeviceTreePath"] as? String

        var metrics: DriveSmartMetrics?
        if let smartDict = dict["SMARTDeviceSpecificKeysMayVaryNotGuaranteed"] as? [String: Any], !smartDict.isEmpty {
            let rawTemp = (smartDict["TEMPERATURE"] as? NSNumber)?.intValue
            let tempC: Int? = rawTemp.map { val in
                // Apple / NVMe IOKit reports Kelvin (e.g., 313 K = 40 C, 322 K = 49 C).
                val > 150 ? (val - 273) : val
            }
            let pctUsed = (smartDict["PERCENTAGE_USED"] as? NSNumber)?.intValue
            let spare = (smartDict["AVAILABLE_SPARE"] as? NSNumber)?.intValue
            let spareThresh = (smartDict["AVAILABLE_SPARE_THRESHOLD"] as? NSNumber)?.intValue
            let hours = (smartDict["POWER_ON_HOURS_0"] as? NSNumber)?.intValue
            let cycles = (smartDict["POWER_CYCLES_0"] as? NSNumber)?.intValue
            let unsafe = (smartDict["UNSAFE_SHUTDOWNS_0"] as? NSNumber)?.intValue
            let mediaErr = (smartDict["MEDIA_ERRORS_0"] as? NSNumber)?.intValue
            let errEntries = (smartDict["NUM_ERROR_INFO_LOG_ENTRIES_0"] as? NSNumber)?.intValue
            let readUnits = (smartDict["DATA_UNITS_READ_0"] as? NSNumber)?.uint64Value
            let writeUnits = (smartDict["DATA_UNITS_WRITTEN_0"] as? NSNumber)?.uint64Value

            metrics = DriveSmartMetrics(
                temperatureCelsius: tempC,
                percentageUsed: pctUsed,
                availableSparePercent: spare,
                availableSpareThresholdPercent: spareThresh,
                powerOnHours: hours,
                powerCycles: cycles,
                unsafeShutdowns: unsafe,
                mediaErrors: mediaErr,
                errorLogEntries: errEntries,
                dataReadBytes: readUnits.map { $0 &* 512_000 },
                dataWrittenBytes: writeUnits.map { $0 &* 512_000 },
                warningTempThreshold: nil,
                criticalTempThreshold: nil,
                note: nil
            )
        }

        return (mediaName, protocolName, isInternal, isSolidState, totalBytes, smartStatus, deviceTreePath, metrics)
    }

    /// Parses `smartctl -a -j` JSON output cleanly (works for both full NVMe SMART and
    /// USB-NVMe enclosures that return identity + temperature thresholds even when GetLogPage fails).
    public nonisolated static func parseSmartctlJSON(_ data: Data) -> SmartctlParsed? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let modelName = root["model_name"] as? String
        let serialNumber = root["serial_number"] as? String
        let firmware = root["firmware_version"] as? String
        let smartStatus = (root["smart_status"] as? [String: Any])?["passed"] as? Bool

        var warningTemp: Int?
        var criticalTemp: Int?
        if let nvmeCtrl = root["nvme_controller_identify"] as? [String: Any] {
            warningTemp = nvmeCtrl["wctemp"] as? Int
            criticalTemp = nvmeCtrl["cctemp"] as? Int
        }

        var getLogUnsupported = false
        if let smartctlObj = root["smartctl"] as? [String: Any],
           let messages = smartctlObj["messages"] as? [[String: Any]] {
            for msg in messages {
                if let str = msg["string"] as? String,
                   str.contains("GetLogPage failed") || str.contains("Read NVMe SMART/Health Information") {
                    getLogUnsupported = true
                }
            }
        }

        var metrics: DriveSmartMetrics?
        if let nvme = root["nvme_smart_health_information_log"] as? [String: Any] {
            let tempC = (nvme["temperature"] as? NSNumber)?.intValue
            let spare = (nvme["available_spare"] as? NSNumber)?.intValue
            let spareThresh = (nvme["available_spare_threshold"] as? NSNumber)?.intValue
            let pctUsed = (nvme["percentage_used"] as? NSNumber)?.intValue
            let readUnits = (nvme["data_units_read"] as? NSNumber)?.uint64Value
            let writeUnits = (nvme["data_units_written"] as? NSNumber)?.uint64Value
            let cycles = (nvme["power_cycles"] as? NSNumber)?.intValue
            let hours = (nvme["power_on_hours"] as? NSNumber)?.intValue
            let unsafe = (nvme["unsafe_shutdowns"] as? NSNumber)?.intValue
            let mediaErr = (nvme["media_errors"] as? NSNumber)?.intValue
            let errEntries = (nvme["num_err_log_entries"] as? NSNumber)?.intValue

            metrics = DriveSmartMetrics(
                temperatureCelsius: tempC,
                percentageUsed: pctUsed,
                availableSparePercent: spare,
                availableSpareThresholdPercent: spareThresh,
                powerOnHours: hours,
                powerCycles: cycles,
                unsafeShutdowns: unsafe,
                mediaErrors: mediaErr,
                errorLogEntries: errEntries,
                dataReadBytes: readUnits.map { $0 &* 512_000 },
                dataWrittenBytes: writeUnits.map { $0 &* 512_000 },
                warningTempThreshold: warningTemp,
                criticalTempThreshold: criticalTemp,
                note: nil
            )
        } else if let tempObj = root["temperature"] as? [String: Any],
                  let currentTemp = (tempObj["current"] as? NSNumber)?.intValue {
            metrics = DriveSmartMetrics(
                temperatureCelsius: currentTemp,
                percentageUsed: nil,
                availableSparePercent: nil,
                availableSpareThresholdPercent: nil,
                powerOnHours: (root["power_on_time"] as? [String: Any])?["hours"] as? Int,
                powerCycles: (root["power_cycle_count"] as? NSNumber)?.intValue,
                unsafeShutdowns: nil,
                mediaErrors: nil,
                errorLogEntries: nil,
                dataReadBytes: nil,
                dataWrittenBytes: nil,
                warningTempThreshold: warningTemp,
                criticalTempThreshold: criticalTemp,
                note: nil
            )
        }

        return SmartctlParsed(
            modelName: modelName,
            serialNumber: serialNumber,
            firmwareVersion: firmware,
            smartPassed: smartStatus,
            metrics: metrics,
            getLogPageUnsupported: getLogUnsupported
        )
    }

    /// Merges native `diskutil` SMART metrics with `smartctl` enrichment (keeping whichever
    /// source has each live counter and adding temperature thresholds / notes).
    public nonisolated static func mergeMetrics(
        native: DriveSmartMetrics?,
        smartctl: SmartctlParsed?,
        isInternal: Bool
    ) -> DriveSmartMetrics? {
        let sc = smartctl?.metrics
        if native == nil && sc == nil && smartctl?.getLogPageUnsupported != true {
            return nil
        }
        let note: String? = {
            if native == nil && sc == nil && smartctl?.getLogPageUnsupported == true {
                return isInternal
                    ? "macOS did not expose detailed NVMe wear counters."
                    : "This USB bridge does not forward raw smartctl GetLogPage counters; macOS IOKit values are used where supported."
            }
            return nil
        }()
        return DriveSmartMetrics(
            temperatureCelsius: native?.temperatureCelsius ?? sc?.temperatureCelsius,
            percentageUsed: native?.percentageUsed ?? sc?.percentageUsed,
            availableSparePercent: native?.availableSparePercent ?? sc?.availableSparePercent,
            availableSpareThresholdPercent: native?.availableSpareThresholdPercent ?? sc?.availableSpareThresholdPercent,
            powerOnHours: native?.powerOnHours ?? sc?.powerOnHours,
            powerCycles: native?.powerCycles ?? sc?.powerCycles,
            unsafeShutdowns: native?.unsafeShutdowns ?? sc?.unsafeShutdowns,
            mediaErrors: native?.mediaErrors ?? sc?.mediaErrors,
            errorLogEntries: native?.errorLogEntries ?? sc?.errorLogEntries,
            dataReadBytes: native?.dataReadBytes ?? sc?.dataReadBytes,
            dataWrittenBytes: native?.dataWrittenBytes ?? sc?.dataWrittenBytes,
            warningTempThreshold: sc?.warningTempThreshold ?? native?.warningTempThreshold,
            criticalTempThreshold: sc?.criticalTempThreshold ?? native?.criticalTempThreshold,
            note: note
        )
    }

    private nonisolated static func collectDriveReports(smartctlPath: String?) -> [DriveReport] {
        let listRes = runCommand(executable: "/usr/sbin/diskutil", arguments: ["list", "-plist"], timeout: 5)
        guard listRes.status == 0, let listData = listRes.output.data(using: .utf8) else {
            return []
        }
        let physicalDisks = parsePhysicalWholeDisks(fromDiskutilListPlist: listData)
        let usbCounters = readUSBLinkAndDriverStats()

        var reports: [DriveReport] = []
        for bsd in physicalDisks {
            let infoRes = runCommand(executable: "/usr/sbin/diskutil", arguments: ["info", "-plist", bsd], timeout: 5)
            guard infoRes.status == 0,
                  let infoData = infoRes.output.data(using: .utf8),
                  let info = parseDiskutilInfoPlist(infoData) else { continue }

            // Skip virtual disk images that occasionally present as GUID disks.
            if info.protocolName.localizedCaseInsensitiveContains("Disk Image") { continue }

            let mounted = resolveMountedVolume(forPhysicalDisk: bsd, diskutilListPlist: listData)
            var smartctlParsed: SmartctlParsed?
            if let smartctlPath {
                let scRes = runCommand(executable: smartctlPath, arguments: ["-a", "-j", "/dev/\(bsd)"], timeout: 5)
                if let scData = scRes.output.data(using: .utf8) {
                    smartctlParsed = parseSmartctlJSON(scData)
                }
            }

            let mergedSmart = mergeMetrics(native: info.smartMetrics, smartctl: smartctlParsed, isInternal: info.isInternal)
            let usbTelemetry: DriveUSBTelemetry? = info.isInternal ? nil : usbCounters[info.mediaName] ?? usbCounters["*"]

            let status = evaluateHealth(
                smartStatus: info.smartStatus,
                smartctlPassed: smartctlParsed?.smartPassed,
                metrics: mergedSmart,
                usb: usbTelemetry
            )

            let displayName = mounted?.name ?? info.mediaName
            let modelName = smartctlParsed?.modelName ?? info.mediaName
            let summary = buildPlainSummary(
                displayName: displayName,
                status: status,
                smartStatus: info.smartStatus,
                metrics: mergedSmart,
                usb: usbTelemetry,
                isInternal: info.isInternal
            )

            reports.append(
                DriveReport(
                    bsdName: bsd,
                    displayName: displayName,
                    modelName: modelName,
                    serialNumber: smartctlParsed?.serialNumber,
                    firmwareVersion: smartctlParsed?.firmwareVersion,
                    protocolName: info.protocolName,
                    isInternal: info.isInternal,
                    isSolidState: info.isSolidState,
                    totalBytes: info.totalBytes,
                    freeBytes: mounted?.freeBytes,
                    mountPath: mounted?.mountPath,
                    diskutilSmartStatus: info.smartStatus,
                    overallStatus: status,
                    smart: mergedSmart,
                    usb: usbTelemetry,
                    plainSummary: summary
                )
            )
        }

        // Internal SSD first, then external drives alphabetically.
        return reports.sorted { lhs, rhs in
            if lhs.isInternal != rhs.isInternal { return lhs.isInternal }
            return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
        }
    }

    public nonisolated static func evaluateHealth(
        smartStatus: String,
        smartctlPassed: Bool?,
        metrics: DriveSmartMetrics?,
        usb: DriveUSBTelemetry?
    ) -> DriveHealthStatus {
        let lower = smartStatus.lowercased()
        if lower.contains("fail") || smartctlPassed == false {
            return .critical
        }
        if let mediaErr = metrics?.mediaErrors, mediaErr > 0 {
            return .critical
        }
        if let temp = metrics?.temperatureCelsius, temp >= 78 {
            return .warning
        }
        if let used = metrics?.percentageUsed, used >= 90 {
            return .warning
        }
        if let spare = metrics?.availableSparePercent, let thresh = metrics?.availableSpareThresholdPercent, spare <= thresh {
            return .warning
        }
        if let usb, (usb.ioReadErrors > 0 || usb.ioWriteErrors > 0 || usb.linkErrorCount >= 5) {
            return .warning
        }
        if lower.contains("verified") || smartctlPassed == true {
            return .verified
        }
        return .unknown
    }

    private nonisolated static func buildPlainSummary(
        displayName: String,
        status: DriveHealthStatus,
        smartStatus: String,
        metrics: DriveSmartMetrics?,
        usb: DriveUSBTelemetry?,
        isInternal: Bool
    ) -> String {
        switch status {
        case .critical:
            return "\(displayName) is reporting hardware or media errors. Back up important files right away."
        case .warning:
            if let usb, usb.ioReadErrors + usb.ioWriteErrors > 0 {
                return "\(displayName) had \(usb.ioReadErrors + usb.ioWriteErrors) read/write errors—try another USB-C port or cable."
            }
            if let temp = metrics?.temperatureCelsius, temp >= 78 {
                return "\(displayName) is running hot (\(temp)°C). Let it cool down before heavy transfers."
            }
            return "\(displayName) shows elevated SSD wear. Keep backups current."
        case .verified:
            var parts: [String] = []
            if let life = metrics?.lifeRemainingPercent {
                parts.append("\(life)% SSD life remaining")
            }
            if let temp = metrics?.temperatureCelsius {
                parts.append("\(temp)°C")
            }
            if let mediaErr = metrics?.mediaErrors {
                parts.append("\(mediaErr) media errors")
            }
            if !isInternal, let usb {
                if usb.linkErrorCount > 0 {
                    parts.append("\(usb.linkErrorCount) USB link reset\(usb.linkErrorCount == 1 ? "" : "s") (watch cable/port)")
                } else {
                    parts.append("0 USB I/O errors")
                }
            }
            if parts.isEmpty {
                return "\(displayName) passes macOS SMART verification (\(smartStatus))."
            }
            return "\(displayName) is healthy: \(parts.joined(separator: " · "))."
        case .unknown:
            return "\(displayName) did not report full SMART status over \(isInternal ? "its controller" : "this USB adapter")."
        }
    }

    /// Reads USB link-error-count and IOBlockStorageDriver error/retry counters from `ioreg`.
    private nonisolated static func readUSBLinkAndDriverStats() -> [String: DriveUSBTelemetry] {
        let res = runCommand(executable: "/usr/sbin/ioreg", arguments: ["-lw0", "-r", "-n", "Portable SSD"], timeout: 3)
        let usbRes = res.output.isEmpty
            ? runCommand(executable: "/usr/sbin/ioreg", arguments: ["-lw0", "-p", "IOService"], timeout: 4)
            : res

        var linkErrors = 0
        var readErrors = 0
        var writeErrors = 0
        var readRetries = 0
        var writeRetries = 0

        for line in usbRes.output.split(separator: "\n") {
            let s = String(line)
            if s.contains("\"link-error-count\" ="), let val = extractFirstInt(after: "\"link-error-count\" =", in: s) {
                linkErrors += val
            }
            if s.contains("\"Errors (Read)\"=") {
                readErrors += extractFirstInt(after: "\"Errors (Read)\"=", in: s) ?? 0
                writeErrors += extractFirstInt(after: "\"Errors (Write)\"=", in: s) ?? 0
                readRetries += extractFirstInt(after: "\"Retries (Read)\"=", in: s) ?? 0
                writeRetries += extractFirstInt(after: "\"Retries (Write)\"=", in: s) ?? 0
            }
        }

        // Also check the USB3 port link-error-count directly when scanning external drives.
        if linkErrors == 0 {
            let portRes = runCommand(executable: "/usr/sbin/ioreg", arguments: ["-lw0", "-c", "AppleUSB30XHCIARMPort"], timeout: 3)
            var currentPortHasDevice = false
            for line in portRes.output.split(separator: "\n") {
                let s = String(line)
                if s.contains("\"port-status\" =") {
                    currentPortHasDevice = !s.contains("\"port-status\" = 0")
                }
                if currentPortHasDevice && s.contains("\"link-error-count\" ="),
                   let val = extractFirstInt(after: "\"link-error-count\" =", in: s) {
                    linkErrors += val
                }
            }
        }

        return ["*": DriveUSBTelemetry(
            linkSpeed: "USB 3",
            linkErrorCount: linkErrors,
            ioReadErrors: readErrors,
            ioWriteErrors: writeErrors,
            ioReadRetries: readRetries,
            ioWriteRetries: writeRetries
        )]
    }

    private nonisolated static func extractFirstInt(after marker: String, in line: String) -> Int? {
        guard let range = line.range(of: marker) else { return nil }
        let tail = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
        let digits = tail.prefix { $0.isNumber }
        return Int(digits)
    }

    private nonisolated static func runCommand(executable: String, arguments: [String], timeout: TimeInterval) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return (1, error.localizedDescription)
        }
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + timeout)
        timer.setEventHandler {
            if process.isRunning { process.terminate() }
        }
        timer.resume()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timer.cancel()
        return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }
}
