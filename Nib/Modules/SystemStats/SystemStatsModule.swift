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

    /// The coloured memory pressure dot: the only colour in the menu bar item.
    var menuBarAccessory: AnyView? {
        guard showDot, let sampler else { return nil }
        let level = sampler.pressure
        return AnyView(
            Image(nsImage: PressureDot.image(for: level))
                .renderingMode(.original)
                .accessibilityLabel("Memory pressure \(level.title)")
        )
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
