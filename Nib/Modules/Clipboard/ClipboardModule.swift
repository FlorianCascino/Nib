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
    private(set) var snippetStore: SnippetStore?

    @ObservationIgnored private var watcher: ClipboardWatcher?
    @ObservationIgnored private var picker: ClipboardPickerController?
    @ObservationIgnored private var context: ModuleContext?
    @ObservationIgnored private var folderShortcuts: [KeyboardShortcuts.Name] = []
    @ObservationIgnored private var subscription: EventSubscription?

    static let globalShortcuts: [KeyboardShortcuts.Name] = [
        .clipboardPicker, .clipboardHistory, .snippetsPicker, .pastePreviousItem, .pastePlainText,
    ]

    func start(context: ModuleContext) {
        self.context = context
        let store = ClipboardStore(context: context.modelContainer.mainContext)
        self.store = store

        let watcher = ClipboardWatcher(store: store, settings: settings, paste: context.paste,
                                       events: context.events, frontmost: context.frontmost)
        watcher.start()
        self.watcher = watcher

        let snippetStore = SnippetStore(context: context.modelContainer.mainContext)
        snippetStore.onFoldersChanged = { [weak self] in self?.registerFolderShortcuts() }
        self.snippetStore = snippetStore

        let model = PickerViewModel(store: store)
        model.snippets = snippetStore
        model.onPaste = { [weak self] entry, plain in self?.paste(entry, plainText: plain) }
        picker = ClipboardPickerController(model: model, settings: settings)

        let hotkeys = context.hotkeys
        hotkeys.register(.clipboardPicker) { [weak self] in self?.picker?.toggle(.all) }
        hotkeys.register(.clipboardHistory) { [weak self] in self?.picker?.toggle(.history) }
        hotkeys.register(.snippetsPicker) { [weak self] in self?.picker?.toggle(.snippets) }
        hotkeys.register(.pastePreviousItem) { [weak self] in self?.pasteHistoryItem(at: 1, plainText: false) }
        hotkeys.register(.pastePlainText) { [weak self] in self?.pasteHistoryItem(at: 0, plainText: true) }
        registerFolderShortcuts()
        subscription = context.events.subscribe { [weak self] event in
            if case .asked(let request, let reply) = event { self?.answer(request, reply) }
        }
    }

    /// Asked by voice.
    private func answer(_ request: NibRequest, _ reply: NibReply) {
        guard let store else { return }
        let found: ClipItem?
        switch request {
        case .paste(let index):
            found = store.allItems()[safe: index]
        case .pasteAbout(let words):
            found = store.allItems().first { item in
                let source = item.sourceBundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.deletingPathExtension().lastPathComponent } ?? ""
                let text = "\(item.searchableText) \(source)".lowercased()
                return words.allSatisfy(text.contains)
            }
        default: return
        }
        guard let found else { return reply.answer("There is nothing like that in the clipboard history", isGood: false) }
        paste(found, plainText: false)
        reply.answer("Pasted")
    }

    /// One global shortcut per snippet folder, opening the picker on that folder.
    func registerFolderShortcuts() {
        guard let context, let snippetStore else { return }
        for name in folderShortcuts { context.hotkeys.unregister(name) }
        folderShortcuts = snippetStore.folders().compactMap { folder in
            guard let raw = folder.shortcutName else { return nil }
            let name = KeyboardShortcuts.Name(raw)
            let folderID = folder.id
            context.hotkeys.register(name) { [weak self] in self?.picker?.toggle(.folder(folderID)) }
            return name
        }
    }

    func stop() {
        subscription?.cancel()
        subscription = nil
        watcher?.stop()
        watcher = nil
        picker?.hide()
        picker = nil
        for name in Self.globalShortcuts + folderShortcuts {
            context?.hotkeys.unregister(name)
        }
        folderShortcuts = []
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

    /// Puts an item back on the clipboard, without pasting it anywhere.
    func copy(_ item: ClipItem, plainText: Bool = false) {
        guard let context, let store else { return }
        store.markUsed(item)
        context.paste.write(item.pasteContent, plainText: plainText)
    }

    func paste(_ item: ClipItem, plainText: Bool) {
        guard let context, let store else { return }
        let content = item.pasteContent
        store.markUsed(item)
        Task { await context.paste.paste(content, plainText: plainText) }
    }

    /// Index 0 is the current clipboard, 1 the item before it.
    private func pasteHistoryItem(at index: Int, plainText: Bool) {
        guard let item = store?.allItems()[safe: index] else { return }
        paste(item, plainText: plainText)
    }

    /// Prunes right away after the history size changes.
    func applyHistoryLimit() {
        store?.prune(limit: settings.historyLimit)
    }

    // MARK: Views

    var panelView: AnyView {
        AnyView(ClipboardTabView(module: self))
    }

    var settingsView: AnyView {
        AnyView(ClipboardSettingsContainer(module: self))
    }
}
