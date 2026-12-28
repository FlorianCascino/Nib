import AppKit
import SwiftUI
import Testing
@testable import Nib

/// Temporary: pictures of the section, printed as text in the log.
@Suite @MainActor struct LookMeasurement {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MEASURE"] != nil))
    func pictures() throws {
        let module = VoiceModule()
        module.waiting.add(ScheduledCommand(date: .now.addingTimeInterval(3600), spoken: "klik om half vier op het vinkje", commands: [.showGrid], bundleID: "a", appName: "Safari"))
        module.waiting.add(ActiveOrder(order: StandingOrder(topic: "merge", app: nil, everyTime: false), spoken: "x", bundleID: "a", appName: "Claude", until: .now.addingTimeInterval(8 * 3600), usesLeft: 1))
        try draw(AnyView(VoicePanelView(module: module).frame(width: 640, height: 330, alignment: .topLeading).background(Color.black)), CGSize(width: 640, height: 330), "panel")
        try draw(AnyView(VoiceSettingsView(module: module, settings: module.settings).frame(width: 560, height: 1250)), CGSize(width: 560, height: 1250), "settings")
        module.waiting.orders.map(\.id).forEach(module.waiting.remove)
        module.waiting.scheduled.map(\.id).forEach(module.waiting.remove)
    }

    private func draw(_ view: AnyView, _ size: CGSize, _ name: String) throws {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
        host.appearance = NSAppearance(named: .darkAqua)
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: .now.addingTimeInterval(0.5))
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let data = try #require(rep.representation(using: .png, properties: [:]))
        let text = Array(data.base64EncodedString())
        for start in stride(from: 0, to: text.count, by: 4000) { print("PIC \(name) \(String(text[start..<min(start + 4000, text.count)]))") }
    }
}
