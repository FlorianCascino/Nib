import Dispatch
import Foundation
import Observation

/// Keeps system stats fresh without costing CPU when nobody looks:
/// - always: memory pressure, from a dispatch source (instant) plus a 30 s poll that
///   also records the 30-minute history;
/// - only while the System tab is visible: a full snapshot and processes every 2 s.
@MainActor
@Observable
final class SystemStatsSampler {
    static let historyInterval: Duration = .seconds(30)
    static let liveInterval: Duration = .seconds(2)
    static let processPatternsKey = "stats.processPatterns"

    private(set) var pressure: MemoryPressureLevel = .normal
    private(set) var snapshot: SystemSnapshot?
    private(set) var history = RingBuffer<PressureSample>(capacity: 60)
    private(set) var processes: [WatchedProcess] = []
    /// Names of watched (llama.cpp) processes running now, checked every 10 s even when
    /// the System tab is closed, for the notch dot.
    private(set) var runningModels: [String] = []

    var processPatterns: [String] {
        didSet { defaults.set(processPatterns, forKey: Self.processPatternsKey) }
    }

    /// Set by the System tab while it's on screen.
    var isLive = false {
        didSet {
            guard isLive != oldValue else { return }
            isLive ? startLive() : stopLive()
        }
    }

    @ObservationIgnored private let events: EventBus
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var pressureSource: DispatchSourceMemoryPressure?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var liveTask: Task<Void, Never>?
    @ObservationIgnored private var lastTicks: CPUTicks?
    @ObservationIgnored private var lastProcessTimes: [Int32: (cpuTime: UInt64, at: Date)] = [:]

    init(events: EventBus, defaults: UserDefaults = .standard) {
        self.events = events
        self.defaults = defaults
        self.processPatterns = defaults.stringArray(forKey: Self.processPatternsKey) ?? ProcessMatcher.defaultPatterns
    }

    func start() {
        updatePressure()
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.updatePressure() }
        }
        source.resume()
        pressureSource = source

        pollTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                if tick % 3 == 0 { self?.recordHistory() }
                self?.checkRunningModels()
                tick += 1
                try? await Task.sleep(for: .seconds(10), tolerance: .seconds(2))
            }
        }
    }

    func stop() {
        pressureSource?.cancel()
        pressureSource = nil
        pollTask?.cancel()
        pollTask = nil
        stopLive()
    }

    // MARK: Sampling

    private func updatePressure() {
        let level = SystemReader.pressureLevel()
        guard level != pressure else { return }
        pressure = level
        events.post(.memoryPressureChanged(level))
    }

    private func checkRunningModels() {
        let names = SystemReader.processes(matching: processPatterns).map(\.name)
        if names != runningModels { runningModels = names }
    }

    private func recordHistory() {
        updatePressure()
        let used = SystemReader.memory()?.usedFraction ?? 0
        history.append(PressureSample(date: .now, level: pressure, usedFraction: used))
    }

    private func startLive() {
        guard liveTask == nil else { return }
        lastTicks = SystemReader.cpuTicks()
        liveTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.sampleNow()
                try? await Task.sleep(for: Self.liveInterval, tolerance: .milliseconds(200))
            }
        }
    }

    private func stopLive() {
        liveTask?.cancel()
        liveTask = nil
        lastProcessTimes.removeAll()
    }

    /// Takes a full reading now.
    func sampleNow() {
        let now = Date.now
        updatePressure()

        var cpu: Double?
        if let ticks = SystemReader.cpuTicks() {
            if let lastTicks { cpu = CPUTicks.usage(from: lastTicks, to: ticks) }
            lastTicks = ticks
        }

        if let memory = SystemReader.memory() {
            snapshot = SystemSnapshot(
                date: now,
                memory: memory,
                swap: SystemReader.swap() ?? SwapUsage(total: 0, used: 0),
                pressure: pressure,
                cpu: cpu ?? snapshot?.cpu,
                gpu: SystemReader.gpu(),
                thermal: SystemReader.thermal()
            )
        }

        let readings = SystemReader.processes(matching: processPatterns)
        var times: [Int32: (cpuTime: UInt64, at: Date)] = [:]
        processes = readings.map { reading in
            var cpuShare: Double?
            if let previous = lastProcessTimes[reading.pid] {
                let elapsed = now.timeIntervalSince(previous.at)
                if elapsed > 0, reading.cpuTime >= previous.cpuTime {
                    cpuShare = Double(reading.cpuTime - previous.cpuTime) / 1e9 / elapsed
                }
            }
            times[reading.pid] = (reading.cpuTime, now)
            return WatchedProcess(pid: reading.pid, name: reading.name, footprint: reading.footprint, cpu: cpuShare)
        }
        lastProcessTimes = times
    }
}
