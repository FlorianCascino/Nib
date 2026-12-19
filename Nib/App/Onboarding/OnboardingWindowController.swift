import AppKit
import SwiftUI

/// Shows the first-launch onboarding in a plain AppKit window, since a menu bar app
/// has no SwiftUI view on screen at launch to call `openWindow` from.
@MainActor
final class OnboardingWindowController {
    static let completedKey = "onboarding.completed"

    private let model: AppModel
    private let defaults: UserDefaults
    private var window: NSWindow?

    init(model: AppModel, defaults: UserDefaults = .standard) {
        self.model = model
        self.defaults = defaults
    }

    var hasCompleted: Bool { defaults.bool(forKey: Self.completedKey) }

    func showIfNeeded() {
        guard !hasCompleted else { return }
        show()
    }

    func show() {
        // Shown once: even if the user closes it early, it won't come back on its own.
        defaults.set(true, forKey: Self.completedKey)
        let window = self.window ?? makeWindow()
        self.window = window
        NSApp.activate()
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.close()
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 460),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Welcome to Nib"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(
            rootView: OnboardingView(onFinish: { [weak self] in self?.close() })
                .environment(model)
                .nibAccent()
        )
        return window
    }
}
