import Foundation

nonisolated enum KeyModifier: String, Codable, Sendable, CaseIterable { case control, option, shift, command }

/// One key press: a key name ("return", "s", "f5") with its modifiers.
nonisolated struct KeyPress: Equatable, Codable, Sendable {
    var key: String
    var modifiers: Set<KeyModifier> = []

    var symbol: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        let names = ["return": "↩", "escape": "⎋", "tab": "⇥", "space": "Space", "delete": "⌫", "forwardDelete": "⌦",
                     "up": "↑", "down": "↓", "left": "←", "right": "→", "home": "↖", "end": "↘", "pageUp": "⇞", "pageDown": "⇟"]
        return text + (names[key] ?? key.uppercased())
    }
}
