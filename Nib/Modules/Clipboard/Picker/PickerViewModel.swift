import Foundation
import Observation

enum PickerMode: Equatable {
    /// History, then snippets.
    case all
    case history
    case snippets
    /// One snippet folder only.
    case folder(UUID)

    var showsHistory: Bool { self == .all || self == .history }
    var showsSnippets: Bool { self != .history }

    var placeholder: String {
        switch self {
        case .all: "Search clipboard and snippets"
        case .history: "Search clipboard"
        case .snippets, .folder: "Search snippets"
        }
    }
}

/// One row of the picker.
enum PickerEntry: Identifiable {
    case clip(ClipItem)
    case snippet(SnippetEntry)

    var id: String {
        switch self {
        case .clip(let item): "clip-\(item.id.uuidString)"
        case .snippet(let snippet): "snippet-\(snippet.id.uuidString)"
        }
    }

    var searchableText: String {
        switch self {
        case .clip(let item): item.searchableText
        case .snippet(let snippet): snippet.title + " " + snippet.text
        }
    }

    var clip: ClipItem? {
        if case .clip(let item) = self { item } else { nil }
    }
}

/// A snippet as the picker sees it (filled in by the snippets feature).
struct SnippetEntry: Identifiable, Hashable {
    let id: UUID
    let title: String
    let text: String
    let folderID: UUID
    let folderTitle: String
}

/// Supplies snippets to the picker, so the picker doesn't depend on how they're stored.
@MainActor
protocol SnippetSource: AnyObject {
    func snippetEntries(folderID: UUID?) -> [SnippetEntry]
    func folderTitle(_ id: UUID) -> String?
}

/// State and actions of the ⌘⇧V picker; the panel controller feeds it keys.
@MainActor
@Observable
final class PickerViewModel {
    var query = "" {
        didSet {
            guard query != oldValue else { return }
            refresh()
            selection = 0
        }
    }
    var mode: PickerMode = .all
    var selection = 0
    /// Bumped every time the picker opens, so the view can refocus the search field.
    var presentationCount = 0
    private(set) var historyEntries: [PickerEntry] = []
    private(set) var snippetEntries: [PickerEntry] = []

    var entries: [PickerEntry] { historyEntries + snippetEntries }

    @ObservationIgnored private let store: ClipboardStore
    @ObservationIgnored weak var snippets: (any SnippetSource)?
    @ObservationIgnored var onPaste: (PickerEntry, _ plainText: Bool) -> Void = { _, _ in }
    @ObservationIgnored var onClose: () -> Void = {}

    init(store: ClipboardStore) {
        self.store = store
    }

    var title: String {
        switch mode {
        case .all: "Clipboard"
        case .history: "History"
        case .snippets: "Snippets"
        case .folder(let id): snippets?.folderTitle(id) ?? "Snippets"
        }
    }

    func refresh() {
        historyEntries = mode.showsHistory ? filtered(historyItems().map(PickerEntry.clip)) : []
        let folderID: UUID? = if case .folder(let id) = mode { id } else { nil }
        let snippetList = mode.showsSnippets ? (snippets?.snippetEntries(folderID: folderID) ?? []) : []
        snippetEntries = filtered(snippetList.map(PickerEntry.snippet))
        selection = min(selection, max(entries.count - 1, 0))
    }

    /// Pinned first, then most recently used.
    private func historyItems() -> [ClipItem] {
        let all = store.allItems()
        return all.filter(\.isPinned) + all.filter { !$0.isPinned }
    }

    private func filtered(_ list: [PickerEntry]) -> [PickerEntry] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return list }
        return list
            .compactMap { entry in FuzzyMatcher.score(query, in: entry.searchableText).map { (entry, $0) } }
            .enumerated()
            .sorted { lhs, rhs in
                lhs.element.1 != rhs.element.1 ? lhs.element.1 > rhs.element.1 : lhs.offset < rhs.offset
            }
            .map(\.element.0)
    }

    // MARK: Actions

    func moveSelection(by delta: Int) {
        guard !entries.isEmpty else { return }
        selection = min(max(selection + delta, 0), entries.count - 1)
    }

    func pasteSelected(plainText: Bool) {
        paste(at: selection, plainText: plainText)
    }

    /// `index` is zero-based; ⌘1 pastes index 0.
    func paste(at index: Int, plainText: Bool) {
        guard entries.indices.contains(index) else { return }
        onPaste(entries[index], plainText)
    }

    func togglePinSelected() {
        guard let item = entries[safe: selection]?.clip else { return }
        store.togglePin(item)
        refresh()
    }

    func deleteSelected() {
        guard let item = entries[safe: selection]?.clip else { return }
        store.delete(item)
        refresh()
    }

    func close() { onClose() }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
