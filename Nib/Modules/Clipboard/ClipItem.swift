import Foundation
import SwiftData

nonisolated enum ClipKind: String, Codable, Sendable {
    case text
    case richText
    case image
    case files
}

/// One entry of the clipboard history.
@Model
nonisolated final class ClipItem {
    var id: UUID = UUID()
    var kindRaw: String = ClipKind.text.rawValue
    /// Plain text, or the plain fallback of rich text, or file paths joined by newlines.
    var text: String?
    @Attribute(.externalStorage) var rtfData: Data?
    @Attribute(.externalStorage) var htmlData: Data?
    /// PNG, downscaled to `ImageProcessing.maxPixelSize`.
    @Attribute(.externalStorage) var imageData: Data?
    var fileURLStrings: [String] = []
    var sourceBundleID: String?
    var createdAt: Date = Date.now
    var lastUsedAt: Date = Date.now
    var isPinned: Bool = false
    var contentHash: String = ""

    init(snapshot: ClipSnapshot, now: Date = .now) {
        self.kindRaw = snapshot.kind.rawValue
        self.text = snapshot.text
        self.rtfData = snapshot.rtfData
        self.htmlData = snapshot.htmlData
        self.imageData = snapshot.imageData
        self.fileURLStrings = snapshot.fileURLs.map(\.absoluteString)
        self.sourceBundleID = snapshot.sourceBundleID
        self.createdAt = now
        self.lastUsedAt = now
        self.contentHash = snapshot.contentHash
    }

    var kind: ClipKind { ClipKind(rawValue: kindRaw) ?? .text }

    var fileURLs: [URL] { fileURLStrings.compactMap(URL.init(string:)) }

    /// What to put back on the pasteboard.
    var pasteContent: PasteContent {
        switch kind {
        case .text: .text(text ?? "")
        case .richText: .rich(plain: text ?? "", rtf: rtfData, html: htmlData)
        case .image: imageData.map(PasteContent.image) ?? .text(text ?? "")
        case .files: .files(fileURLs)
        }
    }

    /// One-line title for lists.
    var title: String {
        switch kind {
        case .text, .richText:
            let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let firstLine = trimmed.split(whereSeparator: \.isNewline).first.map(String.init) ?? trimmed
            return firstLine.isEmpty ? "(blank)" : firstLine
        case .image:
            return "Image"
        case .files:
            let names = fileURLs.map(\.lastPathComponent)
            return names.count == 1 ? (names.first ?? "File") : "\(names.count) files"
        }
    }

    /// Text used for searching.
    var searchableText: String {
        switch kind {
        case .files: fileURLs.map(\.lastPathComponent).joined(separator: " ")
        case .image: "image"
        default: text ?? ""
        }
    }
}
