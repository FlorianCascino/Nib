import Foundation

/// The screen as a model gets to see it: a short numbered list. The numbers count from 1
/// each time, so they take few tokens and can't be mixed up with an earlier look by Nib.
nonisolated struct ScreenTable: Equatable, Sendable {
    var text = ""
    /// Number − 1 → place in the snapshot.
    var ids: [Int] = []
    /// Things left out because the list would get too long.
    var leftOut = 0

    func id(of number: Int) -> Int? { ids.indices.contains(number - 1) ? ids[number - 1] : nil }

    /// - Parameters:
    ///   - limit: characters, about four per token.
    ///   - reading: the task is about what the text says, so text goes before buttons.
    init(_ snapshot: ScreenSnapshot, limit: Int = 9000, reading: Bool = false) {
        let entries = Self.entries(snapshot, reading: reading)
        // Too much for the model: the least useful goes first, whatever is left keeps its order.
        var kept = Array(repeating: false, count: entries.count)
        var used = 0
        for index in entries.indices.sorted(by: { (entries[$0].rank, $0) < (entries[$1].rank, $1) }) {
            let cost = entries[index].text.count + 5
            guard used + cost <= limit else { continue }
            used += cost
            kept[index] = true
        }
        var lines: [String] = []
        for (index, entry) in entries.enumerated() where kept[index] {
            if entry.isNumbered {
                ids.append(entry.id)
                lines.append("\(ids.count) \(entry.text)")
            } else {
                lines.append(entry.text)
            }
        }
        leftOut = kept.count { !$0 }
        text = lines.joined(separator: "\n")
    }

    private struct Entry {
        var id: Int
        var text: String
        var isNumbered: Bool
        /// Lower stays longer.
        var rank: Int
    }

    private static func entries(_ snapshot: ScreenSnapshot, reading: Bool) -> [Entry] {
        let elements = snapshot.elements
        // The same thing twice (a link around its button) is one line.
        let single = Set(ElementMatcher.withoutDoubles(elements.filter { $0.kind.isActionable && !$0.frame.isEmpty }.map { ($0, 1) }).map(\.0.id))
        var entries: [Entry] = []
        var dialogs: [Range<Int>] = []
        /// What a line above already says, up to where it holds.
        var said: [(end: Int, text: String)] = []
        var lastText = ""
        for element in elements {
            said.removeAll { $0.end <= element.id }
            let label = short(element.label, element.kind == .text ? (reading ? 400 : 160) : 90)
            if element.isDialog {
                dialogs.append(element.id..<max(element.end, element.id + 1))
                entries.append(Entry(id: element.id, text: "— dialog\(label.isEmpty ? "" : " \"\(label)\"") —", isNumbered: false, rank: 0))
                continue
            }
            let isInDialog = dialogs.contains { $0.contains(element.id) }
            if element.kind == .text {
                guard label.count > 1, !element.frame.isEmpty, label != lastText, !said.contains(where: { $0.text.contains(label) }) else { continue }
                lastText = label
                entries.append(Entry(id: element.id, text: "\"\(label)\"", isNumbered: false, rank: isInDialog ? 0 : (reading ? 1 : (label.count <= 60 ? 3 : 4))))
                continue
            }
            guard element.kind.isActionable, single.contains(element.id), !element.frame.isEmpty else { continue }
            if element.kind == .image, label.isEmpty { continue }
            // A row that only repeats what is in it as separate things.
            if element.kind == .row, label.isEmpty { continue }
            var text = "\(name(element.kind)) \"\(label)\""
            if element.isSecure { text += " (password, only the person fills this in)" }
            else if let value = element.value, !value.isEmpty { text += " = \"\(short(value, 120))\"" }
            if let isOn = element.isOn { text += isOn ? " on" : " off" }
            if element.isFocused { text += " (has the keyboard)" }
            if !element.isEnabled { text += " (greyed out)" }
            let rank = isInDialog || element.isFocused || element.kind == .field ? 0 : (label.isEmpty ? 5 : (element.kind == .row || element.kind == .image ? 3 : 2))
            entries.append(Entry(id: element.id, text: text, isNumbered: true, rank: rank))
            if !label.isEmpty { said.append((max(element.end, element.id + 1), label)) }
        }
        return entries
    }

    private static func name(_ kind: ElementKind) -> String {
        switch kind {
        case .menuItem: "menu item"
        default: kind.rawValue
        }
    }

    private static func short(_ text: String, _ limit: Int) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ").replacingOccurrences(of: "\"", with: "'")
        return line.count > limit ? String(line.prefix(limit)) + "…" : line
    }
}
