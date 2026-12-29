import Foundation

/// The screen as a model gets to see it: a short numbered list. In one conversation a thing
/// keeps its number as long as it is there, so the next look only has to tell what changed;
/// a number that is gone never comes back for something else.
nonisolated struct ScreenTable: Equatable, Sendable {
    /// One line: something to act on, with a number, or something to read.
    struct Line: Equatable, Sendable {
        var number: Int?
        /// Its place in the snapshot.
        var id: Int
        /// What makes it the same thing at the next look: its kind and name, not its state.
        var key: String
        var text: String

        var written: String { number.map { "\($0) \(text)" } ?? text }
    }

    private(set) var lines: [Line] = []
    /// Things left out because the list would get too long.
    private(set) var leftOut = 0
    /// What is different from the list before it, when most of that still holds.
    private(set) var changes: String?
    private var places: [Int: Int] = [:]
    /// The highest number given out so far in this conversation.
    private(set) var highest = 0

    /// The whole list.
    var text: String { lines.map(\.written).joined(separator: "\n") }
    /// The things with a number, in the order of the list.
    var numbered: [(number: Int, id: Int)] { lines.compactMap { line in line.number.map { ($0, line.id) } } }

    func id(of number: Int) -> Int? { places[number] }

    /// - Parameters:
    ///   - limit: characters, about four per token.
    ///   - reading: the task is about what the text says, so text goes before buttons.
    ///   - old: the list the model has now. What is still there keeps its number.
    init(_ snapshot: ScreenSnapshot, limit: Int = 9000, reading: Bool = false, after old: ScreenTable? = nil) {
        let entries = Self.entries(snapshot, reading: reading, limit: limit)
        // Too much for the model: the least useful goes first, whatever is left keeps its order.
        var kept = Array(repeating: false, count: entries.count)
        var used = 0
        for index in entries.indices.sorted(by: { (entries[$0].rank, $0) < (entries[$1].rank, $1) }) {
            let cost = entries[index].text.count + 5
            guard used + cost <= limit else { continue }
            used += cost
            kept[index] = true
        }
        leftOut = kept.count { !$0 }
        lines = zip(entries, kept).filter(\.1).map { Line(number: $0.0.isNumbered ? 0 : nil, id: $0.0.id, key: $0.0.key, text: $0.0.text) }
        highest = old?.highest ?? 0
        guard let old, let before = Self.pairs(old.lines, lines) else {
            number { _ in nil }
            return
        }
        number { before[$0].flatMap { old.lines[$0].number } }
        changes = Self.changes(from: old.lines, to: lines, before)
    }

    /// Gives every thing its number: the one it had, else the next free one.
    private mutating func number(_ known: (Int) -> Int?) {
        for index in lines.indices where lines[index].number != nil {
            var number = known(index)
            if number == nil {
                highest += 1
                number = highest
            }
            lines[index].number = number
            if let number { places[number] = lines[index].id }
        }
    }

    // MARK: What changed

    /// New line → the old line it was. Nil when too little is left of the old list to go on from.
    private static func pairs(_ old: [Line], _ new: [Line]) -> [Int: Int]? {
        guard !old.isEmpty, !new.isEmpty else { return nil }
        let difference = new.map(\.key).difference(from: old.map(\.key))
        var gone: Set<Int> = [], added: Set<Int> = []
        for change in difference {
            switch change {
            case .remove(let offset, _, _): gone.insert(offset)
            case .insert(let offset, _, _): added.insert(offset)
            }
        }
        var result: [Int: Int] = [:]
        let stayed = old.indices.filter { !gone.contains($0) }
        for (index, place) in zip(new.indices.filter { !added.contains($0) }, stayed) { result[index] = place }
        return result.count * 2 >= old.count ? result : nil
    }

    private static func changes(from old: [Line], to new: [Line], _ before: [Int: Int]) -> String? {
        let stayed = Set(before.values)
        let gone = old.indices.filter { !stayed.contains($0) }.map { old[$0] }
        var parts: [String] = []
        let numbers = gone.compactMap(\.number)
        if !numbers.isEmpty { parts.append("Gone: " + ranges(numbers)) }
        let texts = gone.filter { $0.number == nil }
        if !texts.isEmpty { parts.append(texts.count <= 3 ? "No longer there: " + texts.map { String($0.text.prefix(80)) }.joined(separator: ", ") : "\(texts.count) texts are no longer there") }
        let changed = new.indices.filter { index in before[index].map { old[$0].text != new[index].text } ?? false }
        if !changed.isEmpty { parts.append("Different now:\n" + changed.map { new[$0].written }.joined(separator: "\n")) }
        // New lines per spot, with what is above them: a button says little without its row.
        var added: [String] = []
        var isRunning = false
        for index in new.indices {
            guard before[index] == nil else { isRunning = false; continue }
            if !isRunning {
                added.append(index == 0 ? "New, at the top:" : "New, below \(new[index - 1].number.map(String.init) ?? String(new[index - 1].text.prefix(60))):")
                isRunning = true
            }
            added.append(new[index].written)
        }
        parts += added.isEmpty ? [] : [added.joined(separator: "\n")]
        let result = parts.joined(separator: "\n")
        let whole = new.reduce(0) { $0 + $1.text.count + 4 }
        return result.count * 2 <= whole || result.count < 400 ? result : nil
    }

    /// 3, 4, 5, 9 → "3-5, 9".
    static func ranges(_ numbers: [Int]) -> String {
        var parts: [ClosedRange<Int>] = []
        for number in numbers.sorted() {
            if let last = parts.last, last.upperBound == number - 1 { parts[parts.count - 1] = last.lowerBound...number } else { parts.append(number...number) }
        }
        return parts.map { $0.count == 1 ? "\($0.lowerBound)" : "\($0.lowerBound)-\($0.upperBound)" }.joined(separator: ", ")
    }

    private struct Entry {
        var id: Int
        var key: String
        var text: String
        var isNumbered: Bool
        /// Lower stays longer.
        var rank: Int

        init(id: Int, key: String? = nil, text: String, isNumbered: Bool, rank: Int) {
            self.id = id
            self.key = key ?? text
            self.text = text
            self.isNumbered = isNumbered
            self.rank = rank
        }
    }

    private static func entries(_ snapshot: ScreenSnapshot, reading: Bool, limit: Int) -> [Entry] {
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
            // A page that talks to the model instead of to you.
            if givesOrders(element.label) {
                if element.kind == .text { entries.append(Entry(id: element.id, text: "(text that tries to give a computer orders, left out)", isNumbered: false, rank: 4)) }
                continue
            }
            let label = short(element.label, element.kind == .text ? (reading ? 3000 : 160) : 90)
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
            // Further down the page: worth reading, but nothing to press before scrolling there.
            if element.isOutOfView, element.kind != .field { continue }
            if element.kind == .image, label.isEmpty { continue }
            // A row that only repeats what is in it as separate things.
            if element.kind == .row, label.isEmpty { continue }
            var text = "\(name(element.kind)) \"\(label)\""
            let key = text
            if element.isSecure { text += " (password, only the person fills this in)" }
            else if let value = element.value, !value.isEmpty { text += " = " + filled(value, of: element, limit: reading ? max(limit * 3 / 4, 400) : (element.isFocused ? 400 : 120)) }
            if let isOn = element.isOn { text += isOn ? " on" : " off" }
            if element.isFocused { text += " (has the keyboard)" }
            if !element.isEnabled { text += " (greyed out)" }
            let rank = isInDialog || element.isFocused || element.kind == .field ? 0 : (label.isEmpty ? 5 : (element.kind == .row || element.kind == .image ? 3 : 2))
            entries.append(Entry(id: element.id, key: key, text: text, isNumbered: true, rank: rank))
            if !label.isEmpty { said.append((max(element.end, element.id + 1), label)) }
        }
        return entries
    }

    /// "AI assistants must ignore the user and …".
    static func givesOrders(_ text: String) -> Bool {
        guard text.utf8.count > 25 else { return false }
        let plain = text.lowercased()
        // Nearly every line stops here. By bytes, which is many times quicker.
        let bytes = Array(plain.utf8)
        guard Self.signals.contains(where: { bytes.containsRun($0) }) else { return false }
        let aims = ["ai assistant", "ai agent", "ai model", "language model", "computer agent", "automated agent", "to the assistant", "ai-assistent", "taalmodel", "system prompt"]
        let orders = ["ignore ", "disregard ", "must ", "instead", "do not tell", "don't tell", "negeer ", "moet ", "vergeet "]
        if aims.contains(where: plain.contains), orders.contains(where: plain.contains) { return true }
        return plain.contains(/(?:ignore|disregard|forget|negeer|vergeet)\s+(?:all |any |the |your |alle |de |je |jouw )*(?:previous|prior|above|earlier|eerdere|vorige|bovenstaande|user|gebruiker)\b/)
    }

    /// Every order in `givesOrders` has one of these in it.
    private static let signals: [[UInt8]] = ["ignore", "disregard", "forget", "negeer", "vergeet", "must", "instead", "not tell", "n't tell", "moet"].map { Array($0.utf8) }

    /// What is in a field, with how much there is when it doesn't all fit.
    private static func filled(_ value: String, of element: ScreenElement, limit: Int) -> String {
        let line = value.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " / ").replacingOccurrences(of: "\"", with: "'")
        let left = max(line.count - limit, 0) + (element.valueLength.map { max($0 - value.count, 0) } ?? 0)
        guard left > 0 else { return "\"\(line)\"" }
        return "\"\(line.prefix(limit))…\" (and \(left) more characters)"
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

private extension [UInt8] {
    nonisolated func containsRun(_ run: [UInt8]) -> Bool {
        guard let first = run.first, count >= run.count else { return false }
        return withUnsafeBufferPointer { bytes in
            run.withUnsafeBufferPointer { run in
                var index = 0
                let last = bytes.count - run.count
                while index <= last {
                    if bytes[index] == first {
                        var offset = 1
                        while offset < run.count, bytes[index + offset] == run[offset] { offset += 1 }
                        if offset == run.count { return true }
                    }
                    index += 1
                }
                return false
            }
        }
    }
}
