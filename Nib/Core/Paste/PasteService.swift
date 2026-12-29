import AppKit
import CoreGraphics

/// A single key press to synthesize.
struct KeyStroke: Codable, Hashable, Sendable {
    var keyCode: UInt16
    /// `NSEvent.ModifierFlags` raw value (device-independent part only).
    var modifiers: UInt

    var modifierFlags: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: modifiers).intersection(.deviceIndependentFlagsMask)
    }

    var cgFlags: CGEventFlags {
        var flags: CGEventFlags = []
        let mods = modifierFlags
        if mods.contains(.command) { flags.insert(.maskCommand) }
        if mods.contains(.option) { flags.insert(.maskAlternate) }
        if mods.contains(.control) { flags.insert(.maskControl) }
        if mods.contains(.shift) { flags.insert(.maskShift) }
        if mods.contains(.function) { flags.insert(.maskSecondaryFn) }
        return flags
    }

    static let commandV = KeyStroke(keyCode: 9, modifiers: NSEvent.ModifierFlags.command.rawValue)
}

/// Writes to the pasteboard and pastes into the frontmost app with a synthesized ⌘V.
@MainActor
final class PasteService {
    private let permissions: PermissionService
    private let events: EventBus
    private let frontmost: FrontmostAppMonitor

    /// The pasteboard change count right after Nib's own last write, so the clipboard
    /// watcher can tell Nib's writes from the user's copies.
    private(set) var lastWriteChangeCount: Int = -1

    init(permissions: PermissionService, events: EventBus, frontmost: FrontmostAppMonitor) {
        self.permissions = permissions
        self.events = events
        self.frontmost = frontmost
    }

    func write(_ content: PasteContent, plainText: Bool = false, to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        if plainText, let text = content.plainText {
            pasteboard.setString(text, forType: .string)
        } else {
            switch content {
            case .text(let text):
                pasteboard.setString(text, forType: .string)
            case .rich(let plain, let rtf, let html):
                let item = NSPasteboardItem()
                if let rtf { item.setData(rtf, forType: .rtf) }
                if let html { item.setData(html, forType: .html) }
                item.setString(plain, forType: .string)
                pasteboard.writeObjects([item])
            case .image(let data):
                let item = NSPasteboardItem()
                item.setData(data, forType: .png)
                if let tiff = NSImage(data: data)?.tiffRepresentation {
                    item.setData(tiff, forType: .tiff)
                }
                pasteboard.writeObjects([item])
            case .files(let urls):
                pasteboard.writeObjects(urls as [NSURL])
            }
        }
        if pasteboard == .general {
            lastWriteChangeCount = pasteboard.changeCount
        }
    }

    /// Puts `content` on the clipboard and pastes it into `app` (default: the last app that
    /// wasn't Nib). Without Accessibility it only copies, posts `actionFailed` and returns false.
    @discardableResult
    func paste(_ content: PasteContent, plainText: Bool = false, into app: NSRunningApplication? = nil) async -> Bool {
        write(content, plainText: plainText)
        guard permissions.checkAccessibility() else {
            events.post(.actionFailed(reason: "Copied. Allow Accessibility so Nib can paste."))
            return false
        }
        let target = app ?? frontmost.lastExternalApp
        await activate(target)
        // If one of Nib's own windows (e.g. Settings) still holds the keyboard, a normal key
        // press would end up there: then send it straight to the app.
        let nibHasKeyboard = NSApplication.shared.keyWindow != nil
        postKeyStroke(.commandV, to: nibHasKeyboard ? target?.processIdentifier : nil)
        events.post(.pasted)
        return true
    }

    // MARK: Leaving the clipboard as it was

    /// Everything on the clipboard, to put back after Nib used it for a moment.
    struct Kept {
        fileprivate var items: [[(type: NSPasteboard.PasteboardType, data: Data)]] = []
    }

    /// Nil when there is too much to hold on to.
    func keep() -> Kept? {
        var kept = Kept()
        var size = 0
        for item in NSPasteboard.general.pasteboardItems ?? [] {
            var parts: [(type: NSPasteboard.PasteboardType, data: Data)] = []
            for type in item.types {
                guard let data = item.data(forType: type) else { continue }
                size += data.count
                guard size < 60_000_000 else { return nil }
                parts.append((type, data))
            }
            kept.items.append(parts)
        }
        return kept
    }

    /// Puts back what was there, unless something else was copied since Nib's own write.
    func putBack(_ kept: Kept?, ifStill count: Int? = nil) {
        let pasteboard = NSPasteboard.general
        guard let kept, pasteboard.changeCount == count ?? lastWriteChangeCount else { return }
        pasteboard.clearContents()
        let items = kept.items.filter { !$0.isEmpty }.map { parts in
            let item = NSPasteboardItem()
            for part in parts { item.setData(part.data, forType: part.type) }
            return item
        }
        if !items.isEmpty { pasteboard.writeObjects(items) }
        lastWriteChangeCount = pasteboard.changeCount
    }

    /// Synthesizes one key press, for whatever has the keyboard or for one process.
    /// Needs Accessibility.
    func postKeyStroke(_ stroke: KeyStroke, to pid: pid_t? = nil) {
        let source = CGEventSource(stateID: .combinedSessionState)
        let keyCode = CGKeyCode(stroke.keyCode)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else { return }
        down.flags = stroke.cgFlags
        up.flags = stroke.cgFlags
        if let pid {
            down.postToPid(pid)
            up.postToPid(pid)
        } else {
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }
    }

    /// Brings `app` to the front and waits (up to ~0.5 s) until it is.
    func activate(_ app: NSRunningApplication?) async {
        guard let app else { return }
        if !app.isActive {
            if NSApp.isActive { NSApp.yieldActivation(to: app) }
            app.activate(options: [])
            for _ in 0..<25 where !app.isActive {
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        // Give the target a beat to make its window key before keys arrive.
        try? await Task.sleep(for: .milliseconds(50))
    }
}
