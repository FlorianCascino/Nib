import AppKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Settings → Clipboard → Snippets: folders, snippets, text editor, import/export.
struct SnippetEditorView: View {
    let store: SnippetStore

    @Query(sort: \SnippetFolder.order) private var folders: [SnippetFolder]
    @State private var selectedFolderID: UUID?
    @State private var selectedSnippetID: UUID?
    @State private var message: String?

    private var selectedFolder: SnippetFolder? {
        folders.first { $0.id == selectedFolderID }
    }

    private var selectedSnippet: Snippet? {
        selectedFolder?.snippets.first { $0.id == selectedSnippetID }
    }

    var body: some View {
        VStack(spacing: Spacing.s) {
            HSplitView {
                folderColumn.frame(minWidth: 150, idealWidth: 170)
                snippetColumn.frame(minWidth: 160, idealWidth: 190)
                editor.frame(minWidth: 220)
            }
            HStack {
                Button("Import from Clipy…") { importXML() }
                Button("Export…") { exportXML() }
                if let message {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
        .padding(Spacing.m)
        .onAppear {
            if selectedFolderID == nil { selectedFolderID = folders.first?.id }
        }
    }

    // MARK: Columns

    private var folderColumn: some View {
        VStack(spacing: 0) {
            List(selection: $selectedFolderID) {
                ForEach(folders, id: \.id) { (folder: SnippetFolder) in
                    let title: String = folder.title.isEmpty ? "Untitled" : folder.title
                    Label(title, systemImage: "folder")
                        .tag(Optional(folder.id))
                }
                .onMove { (source: IndexSet, destination: Int) in
                    store.moveFolders(from: source, to: destination)
                }
            }
            columnButtons(add: addFolder, remove: selectedFolder == nil ? nil : removeFolder, label: "folder")
        }
    }

    private var snippetColumn: some View {
        VStack(spacing: 0) {
            List(selection: $selectedSnippetID) {
                if let folder = selectedFolder {
                    ForEach(folder.sortedSnippets, id: \.id) { (snippet: Snippet) in
                        let title: String = snippet.title.isEmpty ? snippet.text : snippet.title
                        Text(verbatim: title)
                            .lineLimit(1)
                            .tag(Optional(snippet.id))
                    }
                    .onMove { (source: IndexSet, destination: Int) in
                        store.moveSnippets(in: folder, from: source, to: destination)
                    }
                }
            }
            columnButtons(add: selectedFolder == nil ? nil : addSnippet,
                          remove: selectedSnippet == nil ? nil : removeSnippet,
                          label: "snippet")
        }
    }

    @ViewBuilder
    private var editor: some View {
        if let snippet = selectedSnippet {
            SnippetDetailEditor(snippet: snippet, store: store)
        } else if let folder = selectedFolder {
            FolderDetailEditor(folder: folder, store: store)
        } else {
            EmptyState(title: "No folder", systemImage: "folder",
                       message: "Add a folder, or import your Clipy snippets.")
        }
    }

    private func addFolder() {
        selectedFolderID = store.addFolder().id
        selectedSnippetID = nil
    }

    private func removeFolder() {
        guard let folder = selectedFolder else { return }
        store.delete(folder)
        selectedFolderID = nil
        selectedSnippetID = nil
    }

    private func addSnippet() {
        guard let folder = selectedFolder else { return }
        selectedSnippetID = store.addSnippet(to: folder).id
    }

    private func removeSnippet() {
        guard let snippet = selectedSnippet else { return }
        store.delete(snippet)
        selectedSnippetID = nil
    }

    private func columnButtons(add: (@MainActor () -> Void)?, remove: (@MainActor () -> Void)?, label: String) -> some View {
        HStack(spacing: 0) {
            Button { add?() } label: { Image(systemName: "plus").frame(width: 24, height: 20) }
                .disabled(add == nil)
                .accessibilityLabel("Add \(label)")
            Button { remove?() } label: { Image(systemName: "minus").frame(width: 24, height: 20) }
                .disabled(remove == nil)
                .accessibilityLabel("Remove \(label)")
            Spacer()
        }
        .buttonStyle(.borderless)
        .padding(4)
    }

    // MARK: Import / export

    private func importXML() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.xml]
        panel.prompt = "Import"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let count = try store.importClipyXML(Data(contentsOf: url))
            message = "Imported \(count) snippets."
            if selectedFolderID == nil { selectedFolderID = folders.first?.id }
        } catch {
            message = error.localizedDescription
        }
    }

    private func exportXML() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.xml]
        panel.nameFieldStringValue = "snippets.xml"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.exportClipyXML().write(to: url)
            message = "Exported to \(url.lastPathComponent)."
        } catch {
            message = error.localizedDescription
        }
    }
}

private struct FolderDetailEditor: View {
    @Bindable var folder: SnippetFolder
    let store: SnippetStore

    var body: some View {
        Form {
            TextField("Folder name", text: $folder.title)
                .onSubmit { store.save() }
            if let shortcutName = folder.shortcutName {
                KeyboardShortcuts.Recorder("Open this folder:", name: KeyboardShortcuts.Name(shortcutName))
            }
            Text("The shortcut opens the picker with only this folder's snippets.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .onDisappear { store.save() }
    }
}

private struct SnippetDetailEditor: View {
    @Bindable var snippet: Snippet
    let store: SnippetStore

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            TextField("Title", text: $snippet.title)
                .textFieldStyle(.roundedBorder)
            TextEditor(text: $snippet.text)
                .font(.body.monospaced())
                .scrollContentBackground(.hidden)
                .padding(4)
                .background(RoundedRectangle(cornerRadius: Radius.row).fill(Color(nsColor: .textBackgroundColor)))
                .accessibilityLabel("Snippet text")
        }
        .padding(Spacing.s)
        .onDisappear { store.save() }
        .onChange(of: snippet.text) { store.save() }
        .onChange(of: snippet.title) { store.save() }
    }
}
