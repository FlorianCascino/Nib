import AppKit
import ApplicationServices

/// The text field that has the keyboard, as far as its app tells about it.
@MainActor
struct WritingField {
    private let element: AXUIElement
    private let role: String

    /// Nil when the app doesn't say where the keyboard is.
    static func focused() -> WritingField? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 1)
        guard let element = AX.element(AX.attribute(system, kAXFocusedUIElementAttribute)), let role = AX.string(element, kAXRoleAttribute) else { return nil }
        return WritingField(element: element, role: role)
    }

    private init(element: AXUIElement, role: String) {
        self.element = element
        self.role = role
    }

    /// Certainly something you write in.
    var isText: Bool {
        if [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole, "AXSearchField"].contains(role) { return true }
        var canChange: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, kAXSelectedTextRangeAttribute as CFString, &canChange) == .success && canChange.boolValue && role != "AXWebArea"
    }

    /// All of it, unless that is a whole book.
    var text: String? {
        if let length = (AX.attribute(element, kAXNumberOfCharactersAttribute) as? NSNumber)?.intValue, length > 200_000 { return nil }
        return AX.string(element, kAXValueAttribute)
    }

    /// The grey hint in an empty field, which some apps pass off as text.
    var isPlaceholder: Bool {
        guard let hint = AX.string(element, kAXPlaceholderValueAttribute), !hint.isEmpty else { return false }
        return AX.string(element, kAXValueAttribute) == hint
    }

    var selection: Range<Int>? {
        guard let value = AX.axValue(AX.attribute(element, kAXSelectedTextRangeAttribute)) else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value, .cfRange, &range), range.location >= 0, range.length >= 0 else { return nil }
        return range.location..<(range.location + range.length)
    }

    var selectedText: String? {
        guard let text = AX.string(element, kAXSelectedTextAttribute), !text.isEmpty else { return nil }
        return text
    }

    /// What stands right before the cursor.
    var before: String? { before(40) }

    func before(_ length: Int) -> String? {
        guard !isPlaceholder, let text, let cursor = selection?.lowerBound, cursor <= text.utf16.count else { return nil }
        return TextParts.text(max(0, cursor - length)..<cursor, of: text)
    }

    /// The character right behind the cursor or the selection.
    var after: String? {
        guard !isPlaceholder, let text, let cursor = selection?.upperBound, cursor < text.utf16.count else { return nil }
        return TextParts.text(cursor..<(cursor + 1), of: text)
    }

    /// True only when exactly this text is selected now: apps count differently, and a
    /// wrong piece must never be deleted.
    func select(_ range: Range<Int>, expecting text: String) async -> Bool {
        let old = selection
        var wanted = CFRange(location: range.lowerBound, length: range.count)
        guard let value = AXValueCreate(.cfRange, &wanted), AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value) == .success else { return false }
        for _ in 0..<8 {
            try? await Task.sleep(for: .milliseconds(25))
            if let now = selectedText, Self.isSame(now, text) { return true }
        }
        if let old {
            var back = CFRange(location: old.lowerBound, length: old.count)
            if let value = AXValueCreate(.cfRange, &back) { AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value) }
        }
        return false
    }

    func place(_ cursor: Int) {
        var range = CFRange(location: max(cursor, 0), length: 0)
        if let value = AXValueCreate(.cfRange, &range) { AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value) }
    }

    private static func isSame(_ a: String, _ b: String) -> Bool { plain(a) == plain(b) }

    static func plain(_ text: String) -> String { text.replacingOccurrences(of: "\u{A0}", with: " ").trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The address of the page in the front window of a browser, or of an app that shows one.
    static func page(of app: NSRunningApplication) -> String? {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 1)
        guard let window = AX.element(AX.attribute(root, kAXFocusedWindowAttribute)) ?? AX.element(AX.attribute(root, kAXMainWindowAttribute)) else { return nil }
        if let document = AX.string(window, kAXDocumentAttribute), document.hasPrefix("http") { return document }
        var line = [window]
        var seen = 0
        while !line.isEmpty, seen < 600 {
            let next = line.removeFirst()
            seen += 1
            if AX.string(next, kAXRoleAttribute) == "AXWebArea" {
                let address = (AX.attribute(next, "AXURL") as? URL)?.absoluteString
                if let address, address.hasPrefix("http") { return address }
                continue
            }
            line += AX.children(next)
        }
        return nil
    }
}
