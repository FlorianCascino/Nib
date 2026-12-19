import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    /// History and snippets (Clipy's main menu key).
    static let clipboardPicker = Self("clipboardPicker", default: .init(.v, modifiers: [.command, .shift]))
    /// History only.
    static let clipboardHistory = Self("clipboardHistory", default: .init(.c, modifiers: [.command, .shift]))
    /// Snippets only.
    static let snippetsPicker = Self("snippetsPicker", default: .init(.b, modifiers: [.command, .shift]))
    /// Pastes the item before the current clipboard. Unset by default.
    static let pastePreviousItem = Self("pastePreviousItem")
    /// Pastes the current clipboard as plain text. Unset by default.
    static let pastePlainText = Self("pastePlainText")
}
