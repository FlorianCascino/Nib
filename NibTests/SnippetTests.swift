import Foundation
import SwiftData
import Testing
@testable import Nib

@MainActor
@Suite struct SnippetTests {
    static let clipyXML = """
    <?xml version="1.0" encoding="UTF-8"?>
    <folders>
      <folder>
        <title>Excel formulas</title>
        <snippets>
          <snippet>
            <title>Sum</title>
            <content>=SUM(A1:A10)</content>
          </snippet>
          <snippet>
            <title>Lookup</title>
            <content>=XLOOKUP(A2, B:B, C:C)</content>
          </snippet>
        </snippets>
      </folder>
      <folder>
        <title>Signatures</title>
        <snippets>
          <snippet>
            <title>Sig</title>
            <content>Best regards,
    Florian &amp; team</content>
          </snippet>
        </snippets>
      </folder>
    </folders>
    """

    let store: SnippetStore

    init() throws {
        let container = try Persistence.makeContainer(models: AppModel.models, inMemory: true)
        store = SnippetStore(context: ModelContext(container))
    }

    @Test func parsesClipyXML() throws {
        let folders = try ClipySnippetsXML.parse(Data(Self.clipyXML.utf8))
        #expect(folders.map(\.title) == ["Excel formulas", "Signatures"])
        #expect(folders[0].snippets.map(\.title) == ["Sum", "Lookup"])
        #expect(folders[1].snippets[0].content == "Best regards,\nFlorian & team")
    }

    @Test func importThenExportRoundTrips() throws {
        let original = try ClipySnippetsXML.parse(Data(Self.clipyXML.utf8))
        let count = try store.importClipyXML(Data(Self.clipyXML.utf8))
        #expect(count == 3)

        let exported = store.exportClipyXML()
        let reparsed = try ClipySnippetsXML.parse(exported)
        #expect(reparsed == original)
    }

    @Test func rejectsOtherXML() {
        #expect(throws: ClipySnippetsXML.ImportError.self) {
            try ClipySnippetsXML.parse(Data("<plist></plist>".utf8))
        }
    }

    @Test func entriesFilterByFolder() throws {
        try store.importClipyXML(Data(Self.clipyXML.utf8))
        let folders = store.folders()
        let excel = try #require(folders.first)
        #expect(store.snippetEntries(folderID: nil).count == 3)
        #expect(store.snippetEntries(folderID: excel.id).map(\.title) == ["Sum", "Lookup"])
    }

    @Test func reorderingSnippets() throws {
        try store.importClipyXML(Data(Self.clipyXML.utf8))
        let excel = try #require(store.folders().first)
        store.moveSnippets(in: excel, from: IndexSet(integer: 1), to: 0)
        #expect(excel.sortedSnippets.map(\.title) == ["Lookup", "Sum"])
    }

    @Test func folderShortcutNamesHaveNoDots() {
        let folder = store.addFolder()
        #expect(folder.shortcutName?.contains(".") == false)
    }
}
