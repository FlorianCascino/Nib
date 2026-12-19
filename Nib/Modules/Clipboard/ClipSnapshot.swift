import CryptoKit
import Foundation

/// What was read from the pasteboard, before it's stored.
nonisolated struct ClipSnapshot: Equatable, Sendable {
    var kind: ClipKind
    var text: String?
    var rtfData: Data?
    var htmlData: Data?
    var imageData: Data?
    var fileURLs: [URL] = []
    var sourceBundleID: String?

    /// Identity for de-duplication: same kind and same content, whatever the source app.
    var contentHash: String {
        var hasher = SHA256()
        // Rich and plain text with the same characters count as the same clip.
        let kindTag = kind == .richText ? ClipKind.text.rawValue : kind.rawValue
        hasher.update(data: Data(kindTag.utf8))
        switch kind {
        case .text, .richText:
            hasher.update(data: Data((text ?? "").utf8))
        case .image:
            hasher.update(data: imageData ?? Data())
        case .files:
            hasher.update(data: Data(fileURLs.map(\.absoluteString).joined(separator: "\n").utf8))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
