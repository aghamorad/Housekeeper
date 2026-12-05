import Foundation
import Darwin

/// Exact Activity Monitor memory accounting for Apple Silicon and Intel Macs.
/// - `usedBytes` = `appBytes + wiredBytes + compressedBytes` (excludes reclaimable `cachedFilesBytes`).
/// - On Apple Silicon, `wiredBytes` includes locked Metal GPU buffers (such as local AI models).
public struct MemoryBreakdown: Equatable, Sendable {
    public var appBytes: UInt64 = 0
    public var wiredBytes: UInt64 = 0
    public var compressedBytes: UInt64 = 0
    public var cachedFilesBytes: UInt64 = 0
    public var totalBytes: UInt64 = 0

    public init(
        appBytes: UInt64 = 0,
        wiredBytes: UInt64 = 0,
        compressedBytes: UInt64 = 0,
        cachedFilesBytes: UInt64 = 0,
        totalBytes: UInt64 = 0
    ) {
        self.appBytes = appBytes
        self.wiredBytes = wiredBytes
        self.compressedBytes = compressedBytes
        self.cachedFilesBytes = cachedFilesBytes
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
        totalBytes: UInt64
    ) -> MemoryBreakdown {
        let appPages = internalPages > purgeablePages ? internalPages - purgeablePages : 0
        let cachedPages = externalPages &+ purgeablePages
        return MemoryBreakdown(
            appBytes: appPages &* pageSize,
            wiredBytes: wiredPages &* pageSize,
            compressedBytes: compressedPages &* pageSize,
            cachedFilesBytes: cachedPages &* pageSize,
            totalBytes: totalBytes
        )
    }

    public static func readLive() -> MemoryBreakdown {
        let total = ProcessInfo.processInfo.physicalMemory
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
            return MemoryBreakdown(totalBytes: total)
        }
        let page = UInt64(vm_kernel_page_size)
        return compute(
            internalPages: UInt64(stats.internal_page_count),
            purgeablePages: UInt64(stats.purgeable_count),
            wiredPages: UInt64(stats.wire_count),
            compressedPages: UInt64(stats.compressor_page_count),
            externalPages: UInt64(stats.external_page_count),
            pageSize: page,
            totalBytes: total
        )
    }
}
