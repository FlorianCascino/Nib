import AppKit
import Foundation
import Testing
@testable import Nib

/// The clipboard is yours: what Nib puts there for a moment goes away again.
@Suite(.serialized)
struct PilotClipboardTests {
    private func service() -> PasteService {
        PasteService(permissions: PermissionService(), events: EventBus(), frontmost: FrontmostAppMonitor())
    }

    @Test func givesBackWhatWasCopied() {
        let paste = service()
        let board = NSPasteboard.general
        board.clearContents()
        board.setString("https://example.com/a", forType: .string)
        let kept = paste.keep()
        paste.write(.text("Een tekst van Nib"))
        paste.putBack(kept)
        #expect(board.string(forType: .string) == "https://example.com/a")
        #expect(paste.lastWriteChangeCount == board.changeCount, "it isn't a new copy")
    }

    @Test func neverOverWhatYouCopiedSince() {
        let paste = service()
        let board = NSPasteboard.general
        board.clearContents()
        board.setString("oud", forType: .string)
        let kept = paste.keep()
        paste.write(.text("Een tekst van Nib"))
        board.clearContents()
        board.setString("net gekopieerd", forType: .string)
        paste.putBack(kept)
        #expect(board.string(forType: .string) == "net gekopieerd")
    }
}
