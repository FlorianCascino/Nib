import Foundation

/// Clipy's snippet export format:
/// `<folders><folder><title/><snippets><snippet><title/><content/></snippet>…</snippets></folder>…</folders>`
enum ClipySnippetsXML {
    struct Folder: Equatable, Sendable {
        var title: String
        var snippets: [SnippetValue]
    }

    struct SnippetValue: Equatable, Sendable {
        var title: String
        var content: String
    }

    enum ImportError: LocalizedError {
        case notClipyFormat

        var errorDescription: String? {
            "This doesn't look like a Clipy snippets export (no <folders> element)."
        }
    }

    nonisolated static func parse(_ data: Data) throws -> [Folder] {
        let document = try XMLDocument(data: data, options: [.nodePreserveWhitespace])
        guard let root = document.rootElement(), root.name == "folders" else { throw ImportError.notClipyFormat }
        return root.elements(forName: "folder").map { folder in
            let title = folder.elements(forName: "title").first?.stringValue ?? "Untitled"
            let snippets = folder.elements(forName: "snippets").first?.elements(forName: "snippet") ?? []
            return Folder(title: title, snippets: snippets.map { snippet in
                SnippetValue(
                    title: snippet.elements(forName: "title").first?.stringValue ?? "",
                    content: snippet.elements(forName: "content").first?.stringValue ?? ""
                )
            })
        }
    }

    nonisolated static func export(_ folders: [Folder]) -> Data {
        let root = XMLElement(name: "folders")
        for folder in folders {
            let folderElement = XMLElement(name: "folder")
            folderElement.addChild(XMLElement(name: "title", stringValue: folder.title))
            let snippetsElement = XMLElement(name: "snippets")
            for snippet in folder.snippets {
                let snippetElement = XMLElement(name: "snippet")
                snippetElement.addChild(XMLElement(name: "title", stringValue: snippet.title))
                snippetElement.addChild(XMLElement(name: "content", stringValue: snippet.content))
                snippetsElement.addChild(snippetElement)
            }
            folderElement.addChild(snippetsElement)
            root.addChild(folderElement)
        }
        let document = XMLDocument(rootElement: root)
        document.version = "1.0"
        document.characterEncoding = "UTF-8"
        return document.xmlData(options: [.nodePrettyPrint])
    }
}
