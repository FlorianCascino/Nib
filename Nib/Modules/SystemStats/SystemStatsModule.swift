import AppKit
import SwiftUI

/// System stats for running local models (llama.cpp): display only, no alerts.
@MainActor
@Observable
final class SystemStatsModule: AssistantModule {
    static let showDotKey = "stats.showDot"

    let id = "systemStats"
    let title = "System"
    let systemImage = "memorychip"

    private(set) var sampler: SystemStatsSampler?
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
    }

    func stop() {
        sampler?.stop()
        sampler = nil
    }

    var panelView: AnyView {
        AnyView(Group {
            if let sampler { SystemTabView(sampler: sampler) }
        })
    }

    var settingsView: AnyView {
        AnyView(SystemStatsSettingsView(module: self))
    }

    /// A dot while a llama.cpp model is loaded (green, amber or red by memory pressure),
    /// or a pressure dot alone when memory gets tight without one.
    var notchStatus: [NotchStatus] {
        guard showDot, let sampler else { return [] }
        let level = sampler.pressure
        let tone: StatusTone = switch level {
        case .normal: .good
        case .warning: .attention
        case .critical: .critical
        }
        if let model = sampler.runningModels.first {
            let more = sampler.runningModels.count > 1 ? " +\(sampler.runningModels.count - 1)" : ""
            return [NotchStatus(id: "systemStats.llama", tone: tone,
                                label: "Model loaded: \(model)\(more). Memory pressure \(level.title.lowercased())",
                                moduleID: id)]
        }
        guard level > .normal else { return [] }
        return [NotchStatus(id: "systemStats.pressure", tone: tone,
                            label: "Memory pressure \(level.title.lowercased())", moduleID: id)]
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
