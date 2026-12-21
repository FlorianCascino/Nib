import Darwin
import Foundation
import IOKit

/// Thin, side-effect-free readers over Darwin and IOKit. Each call is cheap
/// (a syscall or two); the sampler decides how often to call them.
enum SystemReader {
    static func pageSize() -> UInt64 {
        UInt64(getpagesize())
    }

    /// Cached: each `mach_host_self()` call adds a port right.
    private static let host = mach_host_self()

    static func memory() -> MemoryUsage? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return MemoryUsage.from(
            pageSize: pageSize(),
            total: ProcessInfo.processInfo.physicalMemory,
            internalPages: UInt64(stats.internal_page_count),
            purgeablePages: UInt64(stats.purgeable_count),
            wiredPages: UInt64(stats.wire_count),
            compressorPages: UInt64(stats.compressor_page_count),
            externalPages: UInt64(stats.external_page_count)
        )
    }

    static func swap() -> SwapUsage? {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return nil }
        return SwapUsage(total: usage.xsu_total, used: usage.xsu_used)
    }

    static func pressureLevel() -> MemoryPressureLevel {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else {
            return .normal
        }
        return MemoryPressureLevel(sysctlValue: Int(level))
    }

    /// Memory pressure in percent, as `memory_pressure` reports it: 100 minus
    /// `kern.memorystatus_level` (the system-wide free percentage).
    static func pressurePercent() -> Int? {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_level", &level, &size, nil, 0) == 0, (0...100).contains(level) else {
            return nil
        }
        return 100 - Int(level)
    }

        static func cpuTicks() -> CPUTicks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let ticks = info.cpu_ticks
        return CPUTicks(user: UInt64(ticks.0), system: UInt64(ticks.1), idle: UInt64(ticks.2), nice: UInt64(ticks.3))
    }

    /// Reads the first GPU's PerformanceStatistics from the IORegistry.
    static func gpu() -> GPUStats {
        var iterator: io_iterator_t = 0
        guard let matching = IOServiceMatching("IOAccelerator"),
              IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return GPUStats()
        }
        defer { IOObjectRelease(iterator) }

        var stats = GPUStats()
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            defer {
                IOObjectRelease(entry)
                entry = IOIteratorNext(iterator)
            }
            var properties: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(entry, &properties, nil, 0) == KERN_SUCCESS,
                  let dictionary = properties?.takeRetainedValue() as? [String: Any],
                  let performance = dictionary["PerformanceStatistics"] as? [String: Any] else { continue }
            if let utilization = (performance["Device Utilization %"] as? NSNumber)?.doubleValue {
                stats.utilization = max(stats.utilization ?? 0, utilization / 100)
            }
            if let inUse = (performance["In use system memory"] as? NSNumber)?.uint64Value {
                stats.memoryInUse = (stats.memoryInUse ?? 0) + inUse
            }
        }
        return stats
    }

    static func thermal() -> ThermalLevel {
        ThermalLevel(ProcessInfo.processInfo.thermalState)
    }

    // MARK: Processes

    struct ProcessReading {
        var pid: Int32
        var name: String
        var footprint: UInt64
        /// User + system CPU time in nanoseconds.
        var cpuTime: UInt64
    }

    /// Processes whose name matches `patterns`, with memory footprint and CPU time.
    static func processes(matching patterns: [String]) -> [ProcessReading] {
        guard !patterns.isEmpty else { return [] }
        let capacity = Int(proc_listallpids(nil, 0)) + 64
        guard capacity > 64 else { return [] }
        var pids = [Int32](repeating: 0, count: capacity)
        let filled = pids.withUnsafeMutableBytes { buffer in
            proc_listallpids(buffer.baseAddress, Int32(buffer.count))
        }
        guard filled > 0 else { return [] }

        var results: [ProcessReading] = []
        var nameBuffer = [CChar](repeating: 0, count: 256)
        for pid in pids.prefix(Int(filled)) where pid > 0 {
            let length = proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
            guard length > 0 else { continue }
            var name = String(decoding: nameBuffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if !ProcessMatcher.matches(name, patterns: patterns) {
                // proc_name can differ from the executable (renamed or truncated
                // processes): also try the file name of the executable.
                guard let file = executableName(pid), ProcessMatcher.matches(file, patterns: patterns) else { continue }
                name = file
            }

            var usage = rusage_info_v4()
            let status = withUnsafeMutablePointer(to: &usage) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
                }
            }
            guard status == 0 else { continue }
            results.append(ProcessReading(
                pid: pid,
                name: name,
                footprint: usage.ri_phys_footprint,
                cpuTime: machToNanoseconds(usage.ri_user_time + usage.ri_system_time)
            ))
        }
        return results.sorted { $0.footprint > $1.footprint }
    }

    /// File name of a process's executable, if readable.
    static func executableName(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        let path = String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return (path as NSString).lastPathComponent
    }

    /// Memory footprint of one process (Activity Monitor's "Memory" column), if readable.
    static func footprint(pid: Int32) -> UInt64? {
        var usage = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        return status == 0 ? usage.ri_phys_footprint : nil
    }

    /// Free and total space on the startup disk. "Free" counts space macOS can make
    /// available (purgeable files), like Finder does.
    static func disk() -> DiskUsage? {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        guard let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity,
              let free = values.volumeAvailableCapacityForImportantUsage else { return nil }
        return DiskUsage(total: UInt64(max(total, 0)), free: UInt64(max(free, 0)))
    }

    /// rusage CPU times are in Mach absolute time units on Apple silicon.
    static func machToNanoseconds(_ value: UInt64) -> UInt64 {
        var timebase = mach_timebase_info_data_t()
        guard mach_timebase_info(&timebase) == KERN_SUCCESS, timebase.denom != 0 else { return value }
        return value &* UInt64(timebase.numer) / UInt64(timebase.denom)
    }
}
