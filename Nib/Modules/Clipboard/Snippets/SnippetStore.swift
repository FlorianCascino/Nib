import Foundation
import SwiftData

/// Snippet folders and snippets on top of SwiftData.
@MainActor
final class SnippetStore: SnippetSource {
    let context: ModelContext
    /// Called after folders are added or removed (to re-register folder shortcuts).
    var onFoldersChanged: () -> Void = {}

    init(context: ModelContext) {
        self.context = context
    }

    func folders() -> [SnippetFolder] {
        let descriptor = FetchDescriptor<SnippetFolder>(sortBy: [SortDescriptor(\.order)])
        return (try? context.fetch(descriptor)) ?? []
    }

    func folder(withID id: UUID) -> SnippetFolder? {
        var descriptor = FetchDescriptor<SnippetFolder>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    @discardableResult
    func addFolder(title: String = "New Folder") -> SnippetFolder {
        let folder = SnippetFolder(title: title, order: (folders().map(\.order).max() ?? -1) + 1)
        context.insert(folder)
        save()
        onFoldersChanged()
        return folder
    }

    @discardableResult
    func addSnippet(to folder: SnippetFolder, title: String = "New Snippet", text: String = "") -> Snippet {
        let snippet = Snippet(title: title, text: text, order: (folder.snippets.map(\.order).max() ?? -1) + 1)
        context.insert(snippet)
        snippet.folder = folder
        save()
        return snippet
    }

    func delete(_ folder: SnippetFolder) {
        context.delete(folder)
        save()
        onFoldersChanged()
    }

    func delete(_ snippet: Snippet) {
        context.delete(snippet)
        save()
    }

    /// Applies a List `.onMove` to folders.
    func moveFolders(from source: IndexSet, to destination: Int) {
        var list = folders()
        list.move(fromOffsets: source, toOffset: destination)
        for (index, folder) in list.enumerated() { folder.order = index }
        save()
    }

    func moveSnippets(in folder: SnippetFolder, from source: IndexSet, to destination: Int) {
        var list = folder.sortedSnippets
        list.move(fromOffsets: source, toOffset: destination)
        for (index, snippet) in list.enumerated() { snippet.order = index }
        save()
    }

    func save() {
        try? context.save()
    }

    // MARK: Clipy XML

    /// Adds the folders from a Clipy export after the existing ones. Returns the number of snippets.
    @discardableResult
    func importClipyXML(_ data: Data) throws -> Int {
        let imported = try ClipySnippetsXML.parse(data)
        var order = (folders().map(\.order).max() ?? -1) + 1
        var count = 0
        for value in imported {
            let folder = SnippetFolder(title: value.title, order: order)
            order += 1
            context.insert(folder)
            for (index, snippetValue) in value.snippets.enumerated() {
                let snippet = Snippet(title: snippetValue.title, text: snippetValue.content, order: index)
                context.insert(snippet)
                snippet.folder = folder
                count += 1
            }
        }
        save()
        onFoldersChanged()
        return count
    }

    func exportClipyXML() -> Data {
        ClipySnippetsXML.export(folders().map { folder in
            ClipySnippetsXML.Folder(
                title: folder.title,
                snippets: folder.sortedSnippets.map { .init(title: $0.title, content: $0.text) }
            )
        })
    }

    // MARK: SnippetSource

    func snippetEntries(folderID: UUID?) -> [SnippetEntry] {
        folders()
            .filter { folderID == nil || $0.id == folderID }
            .flatMap { folder in
                folder.sortedSnippets.map {
                    SnippetEntry(id: $0.id, title: $0.title, text: $0.text,
                                 folderID: folder.id, folderTitle: folder.title)
                }
            }
    }

    func folderTitle(_ id: UUID) -> String? {
        folder(withID: id)?.title
    }
}
