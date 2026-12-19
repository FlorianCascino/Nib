import Foundation
import SwiftData

@Model
nonisolated final class SnippetFolder {
    var id: UUID = UUID()
    var title: String = "Untitled"
    var order: Int = 0
    /// KeyboardShortcuts name of the folder's own picker shortcut.
    var shortcutName: String?
    @Relationship(deleteRule: .cascade, inverse: \Snippet.folder)
    var snippets: [Snippet] = []

    init(title: String, order: Int) {
        let newID = UUID()
        self.id = newID
        self.title = title
        self.order = order
        self.shortcutName = "snippetFolder-\(newID.uuidString)"
    }

    var sortedSnippets: [Snippet] { snippets.sorted { $0.order < $1.order } }
}

@Model
nonisolated final class Snippet {
    var id: UUID = UUID()
    var title: String = ""
    var text: String = ""
    var order: Int = 0
    var folder: SnippetFolder?

    init(title: String, text: String, order: Int) {
        self.title = title
        self.text = text
        self.order = order
    }
}
