import SwiftUI

/// Clipboard history (and, from T10b, snippets).
@MainActor
@Observable
final class ClipboardModule: AssistantModule {
    let id = "clipboard"
    let title = "Clipboard"
    let systemImage = "doc.on.clipboard"

    let settings = ClipboardSettings()
    private(set) var store: ClipboardStore?

    @ObservationIgnored private var watcher: ClipboardWatcher?
    @ObservationIgnored private var context: ModuleContext?

    func start(context: ModuleContext) {
        self.context = context
        let store = ClipboardStore(context: context.modelContainer.mainContext)
        self.store = store
        let watcher = ClipboardWatcher(store: store, settings: settings, paste: context.paste,
                                       events: context.events, frontmost: context.frontmost)
        watcher.start()
        self.watcher = watcher
    }

    func stop() {
        watcher?.stop()
        watcher = nil
    }

    var panelView: AnyView {
        AnyView(Text("Clipboard history arrives in T10.").foregroundStyle(.secondary))
    }

    var settingsView: AnyView {
        AnyView(Form { Text("Clipboard settings arrive in T10.") }.formStyle(.grouped))
    }
}
