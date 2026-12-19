import KeyboardShortcuts
import SwiftUI

/// Clipboard history and snippets, with Clipy-style global shortcuts.
@MainActor
@Observable
final class ClipboardModule: AssistantModule {
    let id = "clipboard"
    let title = "Clipboard"
    let systemImage = "doc.on.clipboard"

    let settings = ClipboardSettings()
    private(set) var store: ClipboardStore?
    /// Bumped whenever history changes outside SwiftUI's view (e.g. a pin in the picker).
    private(set) var revision = 0

    @ObservationIgnored private var watcher: ClipboardWatcher?
    @ObservationIgnored private var picker: ClipboardPickerController?
    @ObservationIgnored private var context: ModuleContext?

    static let globalShortcuts: [KeyboardShortcuts.Name] = [
        .clipboardPicker, .clipboardHistory, .pastePreviousItem, .pastePlainText,
    ]

    func start(context: ModuleContext) {
        self.context = context
        let store = ClipboardStore(context: context.modelContainer.mainContext)
        self.store = store

        let watcher = ClipboardWatcher(store: store, settings: settings, paste: context.paste,
                                       events: context.events, frontmost: context.frontmost)
        watcher.start()
        self.watcher = watcher

        let model = PickerViewModel(store: store)
        model.onPaste = { [weak self] entry, plain in self?.paste(entry, plainText: plain) }
        picker = ClipboardPickerController(model: model, settings: settings)

        let hotkeys = context.hotkeys
        hotkeys.register(.clipboardPicker) { [weak self] in self?.picker?.toggle(.all) }
        hotkeys.register(.clipboardHistory) { [weak self] in self?.picker?.toggle(.history) }
        hotkeys.register(.pastePreviousItem) { [weak self] in self?.pasteHistoryItem(at: 1, plainText: false) }
        hotkeys.register(.pastePlainText) { [weak self] in self?.pasteHistoryItem(at: 0, plainText: true) }
    }

    func stop() {
        watcher?.stop()
        watcher = nil
        picker?.hide()
        picker = nil
        for name in Self.globalShortcuts {
            context?.hotkeys.unregister(name)
        }
    }

    // MARK: Paste

    func paste(_ entry: PickerEntry, plainText: Bool) {
        picker?.hide()
        switch entry {
        case .clip(let item):
            paste(item, plainText: plainText)
        case .snippet(let snippet):
            guard let context else { return }
            Task { await context.paste.paste(.text(snippet.text), plainText: true) }
        }
    }

    func paste(_ item: ClipItem, plainText: Bool) {
        guard let context, let store else { return }
        let content = item.pasteContent
        store.markUsed(item)
        revision += 1
        Task { await context.paste.paste(content, plainText: plainText) }
    }

    /// Index 0 is the current clipboard, 1 the item before it.
    private func pasteHistoryItem(at index: Int, plainText: Bool) {
        guard let item = store?.allItems()[safe: index] else { return }
        paste(item, plainText: plainText)
    }

    // MARK: Views

    var panelView: AnyView {
        AnyView(Text("Clipboard history arrives in T10.").foregroundStyle(.secondary))
    }

    var settingsView: AnyView {
        AnyView(Form { Text("Clipboard settings arrive in T10.") }.formStyle(.grouped))
    }
}
