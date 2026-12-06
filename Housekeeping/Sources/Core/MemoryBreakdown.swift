import Foundation
import Darwin

/// macOS kernel memory pressure levels (`kern.memorystatus_vm_pressure_level`).
public enum MemoryPressureLevel: Int, Equatable, Sendable {
    case normal = 1
    case warn = 2
    case critical = 4

    public var label: String {
        switch self {
        case .normal: return "Normal"
        case .warn: return "Tight"
        case .critical: return "Critical"
        }
    }

    public static func parse(_ raw: Int32) -> MemoryPressureLevel {
        switch raw {
        case 4...: return .critical
        case 2, 3: return .warn
        default: return .normal
        }
    }
}

/// Exact Activity Monitor memory accounting for Apple Silicon and Intel Macs.
/// - `usedBytes` = `appBytes + wiredBytes + compressedBytes` (excludes reclaimable `cachedFilesBytes`).
/// - On Apple Silicon, `wiredBytes` includes locked Metal GPU buffers (such as local AI models).
public struct MemoryBreakdown: Equatable, Sendable {
    public var appBytes: UInt64 = 0
    public var wiredBytes: UInt64 = 0
    public var compressedBytes: UInt64 = 0
    public var cachedFilesBytes: UInt64 = 0
    public var swapUsedBytes: UInt64 = 0
    public var pressure: MemoryPressureLevel = .normal
    public var totalBytes: UInt64 = 0

    public init(
        appBytes: UInt64 = 0,
        wiredBytes: UInt64 = 0,
        compressedBytes: UInt64 = 0,
        cachedFilesBytes: UInt64 = 0,
        swapUsedBytes: UInt64 = 0,
        pressure: MemoryPressureLevel = .normal,
        totalBytes: UInt64 = 0
    ) {
        self.appBytes = appBytes
        self.wiredBytes = wiredBytes
        self.compressedBytes = compressedBytes
        self.cachedFilesBytes = cachedFilesBytes
        self.swapUsedBytes = swapUsedBytes
        self.pressure = pressure
        self.totalBytes = totalBytes
    }

    public var usedBytes: UInt64 {
        min(appBytes &+ wiredBytes &+ compressedBytes, totalBytes)
    }

    public var availableBytes: UInt64 {
        totalBytes > usedBytes ? totalBytes - usedBytes : 0
    }

    public static func compute(
        internalPages: UInt64,
        purgeablePages: UInt64,
        wiredPages: UInt64,
        compressedPages: UInt64,
        externalPages: UInt64,
        pageSize: UInt64,
        totalBytes: UInt64,
        swapUsedBytes: UInt64 = 0,
        pressure: MemoryPressureLevel = .normal
    ) -> MemoryBreakdown {
        let appPages = internalPages > purgeablePages ? internalPages - purgeablePages : 0
        let cachedPages = externalPages &+ purgeablePages
        return MemoryBreakdown(
            appBytes: appPages &* pageSize,
            wiredBytes: wiredPages &* pageSize,
            compressedBytes: compressedPages &* pageSize,
            cachedFilesBytes: cachedPages &* pageSize,
            swapUsedBytes: swapUsedBytes,
            pressure: pressure,
            totalBytes: totalBytes
        )
    }

    public static func readPressure() -> MemoryPressureLevel {
        var level: Int32 = 1
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else {
            return .normal
        }
        return MemoryPressureLevel.parse(level)
    }

    public static func readSwapUsedBytes() -> UInt64 {
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 else {
            return 0
        }
        return swap.xsu_used
    }

    public static func readLive() -> MemoryBreakdown {
        let total = ProcessInfo.processInfo.physicalMemory
        let pressure = readPressure()
        let swapUsed = readSwapUsedBytes()
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride
        )
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else {
            return MemoryBreakdown(swapUsedBytes: swapUsed, pressure: pressure, totalBytes: total)
        }
        let page = UInt64(vm_kernel_page_size)
        return compute(
            internalPages: UInt64(stats.internal_page_count),
            purgeablePages: UInt64(stats.purgeable_count),
            wiredPages: UInt64(stats.wire_count),
            compressedPages: UInt64(stats.compressor_page_count),
            externalPages: UInt64(stats.external_page_count),
            pageSize: page,
            totalBytes: total,
            swapUsedBytes: swapUsed,
            pressure: pressure
        )
    }
}
