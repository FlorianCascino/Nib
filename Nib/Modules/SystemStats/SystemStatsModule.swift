import AppKit
import SwiftUI

/// The Server room: how the Mac holds up and which local models run on it (the Llama
/// app's llama.cpp, Murmur's NeMo-Speech). Display only: models are loaded in the Llama app.
@MainActor
@Observable
final class SystemStatsModule: AssistantModule {
    static let showDotKey = "stats.showDot"

    let id = "systemStats"
    let title = "Server room"
    let systemImage = "server.rack"

    private(set) var sampler: SystemStatsSampler?
    let cleaner = CacheCleaner()
    let models = LocalModelsMonitor()
    @ObservationIgnored private var subscription: EventSubscription?
    var showDot: Bool {
        didSet { UserDefaults.standard.set(showDot, forKey: Self.showDotKey) }
    }

    init() {
        showDot = UserDefaults.standard.object(forKey: Self.showDotKey) as? Bool ?? true
    }

    func start(context: ModuleContext) {
        let sampler = SystemStatsSampler(events: context.events)
        sampler.start()
        self.sampler = sampler
        models.start()
        subscription = context.events.subscribe { [weak self] event in
            if case .modelRan(let name, let speed) = event { self?.models.ran(name, speed) }
        }
    }

    func stop() {
        models.stop()
        subscription?.cancel()
        subscription = nil
        sampler?.stop()
        sampler = nil
    }

    var panelView: AnyView {
        AnyView(Group {
            if let sampler { SystemTabView(sampler: sampler, cleaner: cleaner, models: models) }
        })
    }

    var settingsView: AnyView {
        AnyView(SystemStatsSettingsView(module: self))
    }

    /// A running model (green, or amber/red under memory pressure), else a dot only when
    /// memory gets tight.
    var notchStatus: [NotchStatus] {
        let pressure = sampler?.pressure ?? .normal
        if let loading = models.runningModels.first(where: \.isLoading) {
            return [NotchStatus(id: "systemStats.models", tone: .busy, label: "Loading \(loading.shortName)…",
                                pulses: true, moduleID: id, activity: .working)]
        }
        if let speech = models.speech, !speech.isReady {
            return [NotchStatus(id: "systemStats.models", tone: .busy, label: "Loading \(speech.name)…",
                                pulses: true, moduleID: id, activity: .working)]
        }
        let names = models.runningModels.filter(\.isLoaded).map(\.shortName) + (models.speech.map { [$0.name] } ?? [])
        if !names.isEmpty {
            let tone: StatusTone = switch pressure {
            case .normal: .good
            case .warning: .attention
            case .critical: .critical
            }
            let memory = pressure == .normal ? "" : ". Memory pressure \(pressure.title.lowercased())"
            return [NotchStatus(id: "systemStats.models", tone: tone,
                                label: "\(names.count == 1 ? "Model running" : "Models running"): \(names.joined(separator: ", "))\(memory)",
                                moduleID: id, activity: .serving)]
        }
        guard showDot, pressure > .normal else { return [] }
        let percent = SystemReader.pressurePercent().map { " (\($0)%)" } ?? ""
        return [NotchStatus(id: "systemStats.pressure", tone: pressure == .critical ? .critical : .attention,
                            label: "Memory pressure \(pressure.title.lowercased())\(percent)", moduleID: id)]
    }
}

enum PressureDot {
    nonisolated static func color(for level: MemoryPressureLevel) -> NSColor {
        switch level {
        case .normal: .systemGreen
        case .warning: .systemOrange
        case .critical: .systemRed
        }
    }

    private static var cache: [MemoryPressureLevel: NSImage] = [:]

    /// A non-template image, so the menu bar keeps its colour.
    static func image(for level: MemoryPressureLevel) -> NSImage {
        if let cached = cache[level] { return cached }
        let image = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { rect in
            PressureDot.color(for: level).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).fill()
            return true
        }
        image.isTemplate = false
        cache[level] = image
        return image
    }
}

extension MemoryPressureLevel {
    var color: Color { Color(nsColor: PressureDot.color(for: self)) }
}
