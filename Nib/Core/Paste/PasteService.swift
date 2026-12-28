import AppKit
import CoreGraphics

/// Something that can be put on the pasteboard.
nonisolated enum PasteContent: Equatable, Sendable {
    case text(String)
    case rich(plain: String, rtf: Data?, html: Data?)
    case image(Data)
    case files([URL])

    /// Plain-text version, if there is one.
    var plainText: String? {
        switch self {
        case .text(let text): text
        case .rich(let plain, _, _): plain
        case .files(let urls): urls.map(\.path).joined(separator: "\n")
        case .image: nil
        }
    }
}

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
