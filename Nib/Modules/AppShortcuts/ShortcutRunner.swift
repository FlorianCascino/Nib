import AppKit

/// Runs a binding's action in the frontmost app and reports failures to the mascot.
@MainActor
final class ShortcutRunner {
    private let paste: PasteService
    private let events: EventBus
    private let permissions: PermissionService

    init(paste: PasteService, events: EventBus, permissions: PermissionService) {
        self.paste = paste
        self.events = events
        self.permissions = permissions
    }

    func run(_ action: ShortcutAction, in app: NSRunningApplication?) {
        Task { await runAsync(action, in: app) }
    }

    func runAsync(_ action: ShortcutAction, in app: NSRunningApplication?) async {
        do {
            guard permissions.checkAccessibility() else { throw ShortcutActionError.accessibilityMissing }
            guard let app else { throw ShortcutActionError.appNotRunning }
            switch action {
            case .menuPath(let path):
                try MenuPathExecutor.press(path: path, in: app)
            case .keys(let strokes):
                guard !strokes.isEmpty else { throw ShortcutActionError.emptyAction }
                // Let the user release the shortcut's own modifiers' effect settle.
                try? await Task.sleep(for: .milliseconds(30))
                for stroke in strokes {
                    paste.postKeyStroke(stroke)
                    try? await Task.sleep(for: .milliseconds(30))
                }
            case .pasteText(let text):
                guard !text.isEmpty else { throw ShortcutActionError.emptyAction }
                await paste.paste(.text(text), plainText: true, into: app)
            }
        } catch {
            events.post(.actionFailed(reason: error.localizedDescription))
        }
    }
}
