import SwiftUI
import KeyboardShortcuts

/// Renders a shortcut like ⌘⇧V as small key caps.
struct ShortcutChip: View {
    let text: String

    init(_ text: String) { self.text = text }

    init(shortcut: KeyboardShortcuts.Shortcut) {
        self.text = shortcut.description
    }

    /// Shows the shortcut currently assigned to `name`, or nothing if unset.
    init?(name: KeyboardShortcuts.Name) {
        guard let shortcut = KeyboardShortcuts.getShortcut(for: name) else { return nil }
        self.init(shortcut: shortcut)
    }

    var body: some View {
        HStack(spacing: Spacing.xxs) {
            ForEach(Array(Self.keys(in: text).enumerated()), id: \.offset) { _, key in
                Text(key)
                    .font(NibFont.shortcut)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .frame(minWidth: 16)
                    .background(
                        RoundedRectangle(cornerRadius: Radius.chip, style: .continuous)
                            .fill(Color.primary.opacity(0.08))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Radius.chip, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5)
                    )
            }
        }
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spokenDescription(of: text))
    }

    /// Splits "⌘⇧V" into ["⌘", "⇧", "V"]: each modifier glyph is its own cap, the rest is the key.
    nonisolated static func keys(in text: String) -> [String] {
        var caps: [String] = []
        var rest = ""
        for character in text {
            if rest.isEmpty, ["⌃", "⌥", "⇧", "⌘", "🌐"].contains(character) {
                caps.append(String(character))
            } else {
                rest.append(character)
            }
        }
        if !rest.isEmpty { caps.append(rest) }
        return caps
    }

    nonisolated static func spokenDescription(of text: String) -> String {
        let names: [Character: String] = ["⌃": "Control", "⌥": "Option", "⇧": "Shift", "⌘": "Command"]
        return keys(in: text).map { key in
            key.count == 1 ? (key.first.flatMap { names[$0] } ?? key) : key
        }.joined(separator: " ")
    }
}
