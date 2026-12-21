import Foundation

/// Memory figures in bytes, using Activity Monitor's definitions.
struct MemoryUsage: Equatable, Sendable {
    var total: UInt64
    /// App memory + wired + compressed (Activity Monitor's "Memory Used").
    var used: UInt64
    var app: UInt64
    var wired: UInt64
    var compressed: UInt64
    /// File-backed and purgeable pages macOS can drop at any time.
    var cached: UInt64

    var usedFraction: Double { total > 0 ? min(1, Double(used) / Double(total)) : 0 }

    /// Builds usage from raw page counts (see `host_statistics64`, HOST_VM_INFO64).
    static func from(pageSize: UInt64, total: UInt64, internalPages: UInt64, purgeablePages: UInt64,
                     wiredPages: UInt64, compressorPages: UInt64, externalPages: UInt64) -> MemoryUsage {
        let app = (internalPages > purgeablePages ? internalPages - purgeablePages : 0) * pageSize
        let wired = wiredPages * pageSize
        let compressed = compressorPages * pageSize
        let cached = (externalPages + purgeablePages) * pageSize
        return MemoryUsage(total: total, used: min(total, app + wired + compressed),
                           app: app, wired: wired, compressed: compressed, cached: cached)
    }
}

struct SwapUsage: Equatable, Sendable {
    var total: UInt64
    var used: UInt64
}

/// CPU tick counters from HOST_CPU_LOAD_INFO.
struct CPUTicks: Equatable, Sendable {
    var user: UInt64
    var system: UInt64
    var idle: UInt64
    var nice: UInt64

    var busy: UInt64 { user + system + nice }
    var total: UInt64 { busy + idle }

    /// Share of time busy between two readings, 0…1. Nil if no time passed.
    static func usage(from previous: CPUTicks, to current: CPUTicks) -> Double? {
        guard current.total > previous.total, current.busy >= previous.busy else { return nil }
        return Double(current.busy - previous.busy) / Double(current.total - previous.total)
    }
}

struct GPUStats: Equatable, Sendable {
    /// 0…1, from the accelerator's "Device Utilization %".
    var utilization: Double?
    /// Unified memory the GPU currently has in use, if the driver reports it.
    var memoryInUse: UInt64?
}

enum ThermalLevel: String, Sendable {
    case nominal, fair, serious, critical

    init(_ state: ProcessInfo.ThermalState) {
        switch state {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .nominal
        }
    }

    var title: String { rawValue.capitalized }
}

/// A llama.cpp (or other watched) process.
struct DiskUsage: Equatable, Sendable {
    var total: UInt64
    var free: UInt64
    var freeFraction: Double { total > 0 ? Double(free) / Double(total) : 0 }
}

/// An app you can see and quit, with its memory.
struct AppUsage: Identifiable, Equatable, Sendable {
    var pid: Int32
    var name: String
    var bundleID: String?
    var footprint: UInt64
    var id: Int32 { pid }
}

struct WatchedProcess: Identifiable, Equatable, Sendable {
    var pid: Int32
    var name: String
    var footprint: UInt64
    /// Share of one CPU core, 0…n.
    var cpu: Double?
    var id: Int32 { pid }
}

/// One full reading for the panel.
struct SystemSnapshot: Equatable, Sendable {
    var date: Date
    var memory: MemoryUsage
    var swap: SwapUsage
    var pressure: MemoryPressureLevel
    /// Activity Monitor's memory pressure as a percentage (100 − free percentage).
    var pressurePercent: Int?
    var cpu: Double?
    var gpu: GPUStats
    var thermal: ThermalLevel
}

/// One point of the 30-minute history.
struct PressureSample: Equatable, Sendable {
    var date: Date
    var level: MemoryPressureLevel
    var usedFraction: Double
}

/// Fixed-size history: appending past capacity drops the oldest element.
struct RingBuffer<Element>: Sequence {
    let capacity: Int
    private var storage: [Element] = []
    private var start = 0

    init(capacity: Int) {
        self.capacity = Swift.max(1, capacity)
    }

    var count: Int { storage.count }
    var isEmpty: Bool { storage.isEmpty }

    mutating func append(_ element: Element) {
        if storage.count < capacity {
            storage.append(element)
        } else {
            storage[start] = element
            start = (start + 1) % capacity
        }
    }

    /// Oldest first.
    var elements: [Element] { Array(storage[start...] + storage[..<start]) }

    func makeIterator() -> IndexingIterator<[Element]> { elements.makeIterator() }
}

/// Matches process names against patterns like "llama-server" or "llama-*" (case-insensitive).
enum ProcessMatcher {
    /// "nemo-speech" runs Murmur's speech model (NeMo-Speech.cpp). "llama" is the single binary `llama service` and the Llama app run (router and
    /// model instances); the others cover classic llama.cpp builds.
    static let defaultPatterns = ["llama", "llama-server", "llama-cli", "llama-*", "nemo-speech"]
    /// Earlier defaults, upgraded on load so existing installs pick up "llama".
    static let legacyDefaults: [[String]] = [
        ["llama-server", "llama-cli", "llama-*"],
        ["llama", "llama-server", "llama-cli", "llama-*"],
    ]

    static func upgraded(_ stored: [String]?) -> [String] {
        guard let stored else { return defaultPatterns }
        return legacyDefaults.contains(stored) ? defaultPatterns : stored
    }

    static func matches(_ name: String, patterns: [String]) -> Bool {
        let lower = name.lowercased()
        return patterns.contains { raw in
            let pattern = raw.trimmingCharacters(in: .whitespaces).lowercased()
            guard !pattern.isEmpty else { return false }
            if pattern.hasSuffix("*") { return lower.hasPrefix(String(pattern.dropLast())) }
            return lower == pattern
        }
    }
}

extension UInt64 {
    /// "12.3 GB" style, decimal like Activity Monitor.
    var byteString: String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: self), countStyle: .memory)
    }
}
