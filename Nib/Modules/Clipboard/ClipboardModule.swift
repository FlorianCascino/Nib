import SwiftUI

/// Clipboard history and snippets, with Clipy-style global shortcuts.
@MainActor
@Observable
final class ClipboardModule: AssistantModule {
    let id = "clipboard"
    let title = "Clipboard"
    let systemImage = "doc.on.clipboard"
    /// ⌘⇧V and the history work whether or not the section is in the bar.
    let worksInBackground = true

    let settings = ClipboardSettings()
    private(set) var store: ClipboardStore?
    private(set) var snippetStore: SnippetStore?

    @ObservationIgnored private var watcher: ClipboardWatcher?
    @ObservationIgnored private(set) var picker: ClipboardPickerController?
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
        var found: (item: ClipItem, content: PasteContent)?
        switch request {
        case .paste(let index):
            found = store.allItems()[safe: index].map { ($0, $0.pasteContent) }
        case .pasteAbout(let words, let kind, let moment):
            for item in store.allItems() {
                if let moment, !moment.holds(item.createdAt) { continue }
                guard let content = Self.content(of: item, kind) else { continue }
                let source = item.sourceBundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.deletingPathExtension().lastPathComponent } ?? ""
                guard NibRequest.names(words, item.searchableText, source) else { continue }
                found = (item, content)
                break
            }
        case .copied:
            func line(_ item: ClipItem) -> String {
                let text = (item.pasteContent.plainText ?? "").trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
                return text.isEmpty ? (reply.isDutch ? "Een afbeelding" : "A picture") : text.count > 160 ? "\(text.prefix(159))…" : text
            }
            let items = store.allItems().prefix(3).map(line)
            guard let latest = items.first else { return reply.answer("Er is nog niets gekopieerd", "Nothing was copied yet", isGood: false) }
            let earlier = items.dropFirst().map { "• \($0)" }.joined(separator: "\n")
            reply.answer(latest + (earlier.isEmpty ? "" : "\n\nDaarvoor:\n" + earlier), latest + (earlier.isEmpty ? "" : "\n\nBefore that:\n" + earlier))
            return
        case .pasteSeveral(let kind, let skip, let count):
            var texts: [String] = []
            for item in store.allItems() {
                if count == 0, !CopiedMoment.today.holds(item.createdAt) { continue }
                guard let content = Self.content(of: item, kind), let text = content.plainText, !text.isEmpty, !texts.contains(text) else { continue }
                texts.append(text)
                if texts.count == skip + (count == 0 ? 50 : count) { break }
            }
            let wanted = texts.dropFirst(skip)
            guard !wanted.isEmpty else {
                reply.answer(kind == .link ? "Zoveel links zijn er niet gekopieerd" : "Zoveel is er niet gekopieerd", kind == .link ? "Not that many links were copied" : "Not that much was copied", isGood: false)
                return
            }
            // In the order they were copied.
            reply.give(.text(wanted.reversed().joined(separator: "\n")))
            return
        default: return
        }
        guard let found else {
            return switch request {
            case .pasteAbout(_, .link, _): reply.answer("Er is geen link gekopieerd", "No link was copied", isGood: false)
            case .pasteAbout(_, .image, _): reply.answer("Er is geen afbeelding gekopieerd", "No picture was copied", isGood: false)
            default: reply.answer("Zoiets staat niet bij wat je gekopieerd hebt", "There is nothing like that in the clipboard history", isGood: false)
            }
        }
        store.markUsed(found.item)
        reply.give(found.content)
    }

    /// The item, or the link or mail address in it when that was asked for.
    private static func content(of item: ClipItem, _ kind: CopiedKind?) -> PasteContent? {
        switch (kind, item.kind) {
        case (nil, _), (.image, .image), (.file, .files): return item.pasteContent
        case (.link, .text), (.link, .richText):
            if let link = CopiedText.link(in: item.text ?? "") { return .text(link) }
            return item.htmlData.flatMap { CopiedText.link(inHTML: String(decoding: $0, as: UTF8.self)) }.map(PasteContent.text)
        case (.mail, .text), (.mail, .richText): return CopiedText.mail(in: item.text ?? "").map(PasteContent.text)
        default: return nil
        }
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
