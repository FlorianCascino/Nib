import Foundation

/// What is in the document in front, as the app itself told it: numbered paragraphs, slides
/// with what is on them, rows of cells, or stickies.
nonisolated struct WorkPage: Equatable, Sendable {
    struct Item: Equatable, Sendable {
        /// "12", "3.2" (thing 2 on slide 3), "5" for row 5.
        var id: String
        /// "heading1", "slide", "title", "sticky"; empty for plain text.
        var kind = ""
        var text: String
        /// The section a sticky is in.
        var group = ""
        /// The person has selected this.
        var isSelected = false
    }

    var app: WorkApp
    var name = ""
    /// What to know besides: which sheet, what is selected.
    var facts: [String] = []
    var items: [Item] = []

    /// How the scripts write it down: a line for each thing, fields between tabs.
    init(app: WorkApp, record: String) {
        self.app = app
        for line in record.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            switch fields.first {
            case "name" where fields.count > 1: name = fields[1]
            case "fact" where fields.count > 1: facts.append(fields[1...].joined(separator: " "))
            case "item" where fields.count > 3: items.append(Item(id: fields[1], kind: fields[2], text: fields[3...].joined(separator: " | "), isSelected: false))
            case "here" where fields.count > 1: for index in items.indices where items[index].id == fields[1] { items[index].isSelected = true }
            default: break
            }
        }
    }

    init(app: WorkApp, name: String = "", facts: [String] = [], items: [Item] = []) {
        self.app = app
        self.name = name
        self.facts = facts
        self.items = items
    }

    /// As a model reads it, in at most `limit` characters.
    func text(limit: Int) -> String {
        var head = [name.isEmpty ? app.name : "\(app.name), “\(name)”"] + facts
        guard !items.isEmpty else { return (head + ["(It is still empty.)"]).joined(separator: "\n") }
        // First shorter paragraphs, then fewer of them.
        for length in [4000, 600, 240, 120] {
            let lines = lines(cutAt: length)
            let size = lines.reduce(0) { $0 + $1.count + 1 }
            if size <= limit { return (head + lines).joined(separator: "\n") }
            guard length == 120 else { continue }
            // What is around the selection matters most.
            let middle = items.firstIndex(where: \.isSelected).map { min($0, lines.count - 1) } ?? 0
            var from = middle, to = middle, used = lines[middle].count + 1
            while true {
                if to + 1 < lines.count, used + lines[to + 1].count < limit { to += 1; used += lines[to].count + 1 }
                else if from > 0, used + lines[from - 1].count < limit { from -= 1; used += lines[from].count + 1 }
                else { break }
            }
            head.append("(This is only part of it: \(items.count) in all, \(to - from + 1) shown here. Say so when you answer.)")
            return (head + lines[from...to]).joined(separator: "\n")
        }
        return head.joined(separator: "\n")
    }

    private func lines(cutAt length: Int) -> [String] {
        var lines: [String] = [], group = ""
        for item in items {
            if item.group != group {
                group = item.group
                lines.append(group.isEmpty ? "Not in a section:" : "Section “\(group)”:")
            }
            let text = item.text.replacing(/[\r\n\u{0B}]+/, with: " / ").trimmingCharacters(in: .whitespaces)
            let cut = text.count > length ? text.prefix(length) + "…" : text
            lines.append([item.id, item.kind, cut].filter { !$0.isEmpty }.joined(separator: " ") + (item.isSelected ? "   <- selected" : ""))
        }
        return lines
    }

    var isEmpty: Bool { items.isEmpty }

    /// The texts themselves, for a prompt or a presentation about them.
    var plainText: String { items.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n") }
}

/// Keeps the numbers of a page right while things are added and taken away: a model goes on
/// with the numbers it was given.
nonisolated struct WorkNumbers: Sendable {
    private var added: [(after: Int, count: Int)] = []
    private var gone: Set<Int> = []
    private(set) var count: Int

    init(count: Int) { self.count = count }

    /// Where number `old` is now. Nil when it was taken away.
    func now(_ old: Int) -> Int? {
        guard !gone.contains(old) else { return nil }
        return old + added.reduce(0) { $0 + ($1.after < old ? $1.count : 0) } - gone.count { $0 < old }
    }

    /// The place after `old` and after what was put there already, and makes room for `count` more.
    mutating func add(_ count: Int, after old: Int) -> Int {
        let place = old + added.reduce(0) { $0 + ($1.after <= old ? $1.count : 0) } - gone.count { $0 <= old }
        added.append((old, count))
        self.count += count
        return place
    }

    mutating func remove(_ old: Int) {
        guard gone.insert(old).inserted else { return }
        count -= 1
    }
}

/// Formulas the way Excel wants them from another app: English names, commas and points,
/// whatever language Excel shows on this Mac.
nonisolated enum ExcelFormula {
    private static let names: [String: String] = [
        "SOM": "SUM", "SOM.ALS": "SUMIF", "SOMMEN.ALS": "SUMIFS", "GEMIDDELDE": "AVERAGE", "GEMIDDELDE.ALS": "AVERAGEIF", "GEMIDDELDEN.ALS": "AVERAGEIFS", "ALS": "IF", "ALS.FOUT": "IFERROR", "ALS.NB": "IFNA", "ALS.VOORWAARDEN": "IFS",
        "EN": "AND", "OF": "OR", "NIET": "NOT", "WAAR": "TRUE", "ONWAAR": "FALSE", "AANTAL": "COUNT", "AANTALARG": "COUNTA", "AANTAL.ALS": "COUNTIF", "AANTALLEN.ALS": "COUNTIFS", "AANTAL.LEGE.CELLEN": "COUNTBLANK",
        "VERT.ZOEKEN": "VLOOKUP", "HORIZ.ZOEKEN": "HLOOKUP", "X.ZOEKEN": "XLOOKUP", "VERGELIJKEN": "MATCH", "AFRONDEN": "ROUND", "AFRONDEN.NAAR.BOVEN": "ROUNDUP", "AFRONDEN.NAAR.BENEDEN": "ROUNDDOWN", "GEHEEL": "INT", "REST": "MOD",
        "VANDAAG": "TODAY", "NU": "NOW", "DATUM": "DATE", "JAAR": "YEAR", "MAAND": "MONTH", "DAG": "DAY", "WEEKDAG": "WEEKDAY", "WEEKNUMMER": "WEEKNUM", "DATUMVERSCHIL": "DATEDIF", "NETTO.WERKDAGEN": "NETWORKDAYS", "WERKDAG": "WORKDAY",
        "TEKST": "TEXT", "TEKST.SAMENV": "CONCAT", "TEKST.SAMENVOEGEN": "CONCATENATE", "TEKST.COMBINEREN": "TEXTJOIN", "LENGTE": "LEN", "LINKS": "LEFT", "RECHTS": "RIGHT", "DEEL": "MID", "HOOFDLETTERS": "UPPER", "KLEINE.LETTERS": "LOWER", "BEGINLETTERS": "PROPER", "SPATIES.WISSEN": "TRIM", "SUBSTITUEREN": "SUBSTITUTE", "VIND.ALLES": "FIND", "VIND.SPEC": "SEARCH",
        "MEDIAAN": "MEDIAN", "GROOTSTE": "LARGE", "KLEINSTE": "SMALL", "RANG": "RANK", "SOMPRODUCT": "SUMPRODUCT", "SUBTOTAAL": "SUBTOTAL", "UNIEK": "UNIQUE", "SORTEREN": "SORT", "SORTEREN.OP": "SORTBY", "INDIRECT": "INDIRECT", "WORTEL": "SQRT", "MACHT": "POWER", "ASELECTTUSSEN": "RANDBETWEEN", "WAARDE": "VALUE", "ISLEEG": "ISBLANK", "ISFOUT": "ISERROR", "RIJ": "ROW", "KOLOM": "COLUMN", "KIEZEN": "CHOOSE", "VERSCHUIVING": "OFFSET", "INTERVAL": "FREQUENCY", "STDEV": "STDEV",
    ]

    static func english(_ formula: String) -> String {
        guard formula.hasPrefix("=") else { return formula }
        var result = "", word = "", isQuoted = false
        // "SOM(A1;A2)" and "1,5" only where the semicolon shows that commas mean something else.
        let isLocal = outsideQuotes(formula).contains(";")
        for character in formula {
            if character == "\"" { isQuoted.toggle() }
            if !isQuoted, character.isLetter || character == "." && !word.isEmpty && word.last?.isLetter == true {
                word.append(character)
                continue
            }
            result += character == "(" ? (names[word.uppercased()] ?? word) : (["WAAR", "ONWAAR"].contains(word.uppercased()) ? names[word.uppercased()] ?? word : word)
            word = ""
            if isLocal, !isQuoted { result.append(character == ";" ? "," : (character == "," ? "." : character)) } else { result.append(character) }
        }
        return result + word
    }

    private static func outsideQuotes(_ text: String) -> String {
        text.split(separator: "\"", omittingEmptySubsequences: false).enumerated().filter { $0.offset.isMultiple(of: 2) }.map { String($0.element) }.joined()
    }

    /// A value as a Dutch speaker says or types it: "1.250,50" → 1250.50, "31-12-2026" → 2026-12-31.
    static func value(_ text: String) -> String {
        if text.hasPrefix("=") { return english(text) }
        if text.wholeMatch(of: /-?\d{1,3}(?:\.\d{3})+(?:,\d+)?%?/) != nil { return text.replacing(".", with: "").replacing(",", with: ".") }
        if text.wholeMatch(of: /-?\d+,\d+%?/) != nil { return text.replacing(",", with: ".") }
        if let date = text.wholeMatch(of: /(\d{1,2})[-\/](\d{1,2})[-\/](\d{4})/), let day = Int(date.1), let month = Int(date.2), (1...31).contains(day), (1...12).contains(month) {
            return "\(date.3)-" + (month < 10 ? "0" : "") + "\(month)-" + (day < 10 ? "0" : "") + "\(day)"
        }
        return text
    }
}

/// AppleScript writes large and small numbers as "1.2E+4", with a comma on a Dutch Mac.
nonisolated enum ExcelNumber {
    static func plain(_ text: String) -> String {
        text.replacing(/(-?\d+(?:[.,]\d+)?)E([+-]?\d+)/) { match in
            guard let value = Double(match.1.replacing(",", with: ".") + "E" + match.2) else { return String(match.0) }
            return written(value)
        }
    }

    private static func written(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 { return String(Int(value)) }
        var text = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }
}
