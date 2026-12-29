import AppKit
import SwiftUI

extension KeyboardShortcuts.Name {
    static let pilotQuickAsk = Self("pilotQuickAsk", default: .init(.p, modifiers: [.control, .option]))
}

/// A field in the middle of the screen to type what you want, for when you can't talk. The
/// app you are in stays in front, so "deze mail" is still that mail.
@MainActor
final class QuickAskController: NSObject, NSWindowDelegate {
    private static let size = NSSize(width: 560, height: 120)

    private weak var module: PilotModule?
    private var panel: KeyPanel?
    private var keyMonitor: Any?

    init(module: PilotModule) { self.module = module }

    func toggle() { panel?.isVisible == true ? hide() : show() }

    private func show() {
        guard let module else { return }
        hide()
        // Made anew each time, so the field has the keyboard and is empty.
        let panel = KeyPanel(size: Self.size)
        panel.delegate = self
        let view = QuickAskView(module: module, close: { [weak self] in self?.hide() })
        let hosting = NSHostingView(rootView: view.nibAccent())
        hosting.frame = NSRect(origin: .zero, size: Self.size)
        hosting.sizingOptions = []
        panel.contentView = hosting
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let room = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        panel.setFrameOrigin(NSPoint(x: room.midX - Self.size.width / 2, y: room.minY + room.height * 0.68 - Self.size.height / 2))
        self.panel = panel
        panel.makeKeyAndOrderFront(nil)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53, let self, event.window === self.panel else { return event }
            self.hide()
            return nil
        }
    }

    func hide() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        let old = panel
        panel = nil // first, because losing the keyboard ends up here again
        old?.orderOut(nil)
    }

    /// Clicking anywhere else closes it.
    func windowDidResignKey(_ notification: Notification) { hide() }
}

private struct QuickAskView: View {
    let module: PilotModule
    let close: () -> Void
    @State private var draft = ""
    @State private var mode = PilotMode.act

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let question = module.live.question {
                Text(question.text).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.9)).lineLimit(2)
            }
            PilotAskField(module: module, draft: $draft, mode: $mode, onSent: close)
            Text(hint).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.black.opacity(0.92)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear { mode = module.settings.mode }
    }

    private var hint: String {
        guard module.live.question == nil else { return "Return answers, Esc closes" }
        let app = module.appInFront.map { "About \($0). " } ?? ""
        return app + "Return starts it, ⌥Return adds another task, Esc closes"
    }
}
