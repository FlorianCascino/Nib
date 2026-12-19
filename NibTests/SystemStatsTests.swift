import Foundation
import Testing
@testable import Nib

@Suite struct SystemStatsTests {
    @Test func pressureMapping() {
        #expect(MemoryPressureLevel(sysctlValue: 1) == .normal)
        #expect(MemoryPressureLevel(sysctlValue: 2) == .warning)
        #expect(MemoryPressureLevel(sysctlValue: 4) == .critical)
        #expect(MemoryPressureLevel(sysctlValue: 0) == .normal)
        #expect(MemoryPressureLevel.warning < .critical)
    }

    @Test func cpuDeltaMath() throws {
        let first = CPUTicks(user: 100, system: 50, idle: 850, nice: 0)
        let second = CPUTicks(user: 200, system: 100, idle: 1_000, nice: 0)
        // 150 busy out of 300 elapsed ticks.
        let usage = try #require(CPUTicks.usage(from: first, to: second))
        #expect(abs(usage - 0.5) < 0.0001)
        #expect(CPUTicks.usage(from: second, to: second) == nil)
    }

    @Test func ringBufferDropsOldest() {
        var buffer = RingBuffer<Int>(capacity: 3)
        for value in 1...5 { buffer.append(value) }
        #expect(buffer.elements == [3, 4, 5])
        #expect(buffer.count == 3)
        #expect(Array(buffer) == [3, 4, 5])
    }

    @Test func processNameMatching() {
        let patterns = ProcessMatcher.defaultPatterns
        #expect(ProcessMatcher.matches("llama-server", patterns: patterns))
        #expect(ProcessMatcher.matches("Llama-Bench", patterns: patterns))
        #expect(!ProcessMatcher.matches("ollama", patterns: patterns))
        #expect(!ProcessMatcher.matches("Safari", patterns: patterns))
        #expect(ProcessMatcher.matches("ollama", patterns: ["ollama"]))
        #expect(!ProcessMatcher.matches("anything", patterns: ["  "]))
    }

    @Test func memoryUsageLikeActivityMonitor() {
        let page: UInt64 = 16_384
        let usage = MemoryUsage.from(pageSize: page, total: 64 * 1_073_741_824,
                                     internalPages: 1_000_000, purgeablePages: 100_000,
                                     wiredPages: 200_000, compressorPages: 50_000, externalPages: 300_000)
        #expect(usage.app == 900_000 * page)
        #expect(usage.used == (900_000 + 200_000 + 50_000) * page)
        #expect(usage.cached == 400_000 * page)
        #expect(usage.usedFraction > 0 && usage.usedFraction < 1)
    }

    @MainActor
    @Test func liveReadingsWorkOnThisMac() {
        #expect(SystemReader.memory() != nil)
        #expect(SystemReader.cpuTicks() != nil)
        let sampler = SystemStatsSampler(events: EventBus(),
                                         defaults: UserDefaults(suiteName: "nib.tests.\(UUID().uuidString)") ?? .standard)
        sampler.sampleNow()
        #expect(sampler.snapshot?.memory.total == ProcessInfo.processInfo.physicalMemory)
    }
}
