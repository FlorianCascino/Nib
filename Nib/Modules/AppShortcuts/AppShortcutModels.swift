import Foundation
import KeyboardShortcuts

/// What a binding does.
enum ShortcutAction: Codable, Hashable, Sendable {
    /// Press a menu item by its titles, e.g. ["Arrange", "Align", "Align Left"].
    case menuPath(path: [String])
    /// Send one or more key presses.
    case keys(strokes: [KeyStroke])
    /// Paste fixed text.
    case pasteText(text: String)

    enum Kind: String, CaseIterable, Identifiable {
        case menuPath, keys, pasteText
        var id: String { rawValue }
        var title: String {
            switch self {
            case .menuPath: "Menu command"
            case .keys: "Key sequence"
            case .pasteText: "Paste text"
            }
        }
    }

    var kind: Kind {
        switch self {
        case .menuPath: .menuPath
        case .keys: .keys
        case .pasteText: .pasteText
        }
    }

    /// Empty action of a kind, used when the user switches types in the editor.
    static func empty(_ kind: Kind) -> ShortcutAction {
        switch kind {
        case .menuPath: .menuPath(path: [])
        case .keys: .keys(strokes: [])
        case .pasteText: .pasteText(text: "")
        }
    }

    var summary: String {
        switch self {
        case .menuPath(let path): path.isEmpty ? "No menu item" : path.joined(separator: " › ")
        case .keys(let strokes): strokes.isEmpty ? "No keys" : strokes.map(\.displayString).joined(separator: " ")
        case .pasteText(let text): text.isEmpty ? "No text" : "“\(text.prefix(40))”"
        }
    }
}

/// One shortcut → action mapping inside an app profile.
struct ShortcutBinding: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var title: String
    var action: ShortcutAction
    var isEnabled = true

    /// KeyboardShortcuts stores the recorded keys under this name.
    var shortcutName: KeyboardShortcuts.Name {
        KeyboardShortcuts.Name("appShortcut-\(id.uuidString)")
    }

    init(id: UUID = UUID(), title: String, action: ShortcutAction, isEnabled: Bool = true) {
        self.id = id
        self.title = title
        self.action = action
        self.isEnabled = isEnabled
    }

    enum CodingKeys: String, CodingKey { case id, title, action, isEnabled }

    /// Lenient decoding so hand-written JSON can leave out id and isEnabled.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        action = try container.decode(ShortcutAction.self, forKey: .action)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
    }
}

/// All bindings for one app, active only while that app is frontmost.
struct AppProfile: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var bundleID: String
    var name: String
    var isEnabled = true
    var bindings: [ShortcutBinding] = []

    init(id: UUID = UUID(), bundleID: String, name: String, isEnabled: Bool = true, bindings: [ShortcutBinding] = []) {
        self.id = id
        self.bundleID = bundleID
        self.name = name
        self.isEnabled = isEnabled
        self.bindings = bindings
    }

    enum CodingKeys: String, CodingKey { case id, bundleID, name, isEnabled, bindings }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        bundleID = try container.decode(String.self, forKey: .bundleID)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? bundleID
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        bindings = try container.decodeIfPresent([ShortcutBinding].self, forKey: .bindings) ?? []
    }

    func matches(bundleID other: String?) -> Bool {
        guard let other else { return false }
        return bundleID.caseInsensitiveCompare(other) == .orderedSame
    }
}

extension KeyStroke {
    /// e.g. "⌥⌘⇧V".
    var displayString: String {
        var result = ""
        let mods = modifierFlags
        if mods.contains(.control) { result += "⌃" }
        if mods.contains(.option) { result += "⌥" }
        if mods.contains(.shift) { result += "⇧" }
        if mods.contains(.command) { result += "⌘" }
        result += KeyCodeNames.name(for: keyCode)
        return result
    }
}

/// Readable names for virtual key codes (US layout positions).
enum KeyCodeNames {
    static let names: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B",
        12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4",
        22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "O",
        32: "U", 33: "[", 34: "I", 35: "P", 36: "↩", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";",
        42: "\\", 43: ",", 44: "/", 45: "N", 46: "M", 47: ".", 48: "⇥", 49: "Space", 50: "`",
        51: "⌫", 53: "esc", 117: "⌦", 115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]

    static func name(for keyCode: UInt16) -> String {
        names[keyCode] ?? "key \(keyCode)"
    }
}
