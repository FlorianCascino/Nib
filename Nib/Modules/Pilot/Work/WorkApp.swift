import Foundation

/// The apps Pilot works in directly, on the document itself instead of through buttons.
nonisolated enum WorkApp: String, Codable, Sendable, CaseIterable {
    case word, powerpoint, excel, figma

    init?(bundleID: String?) {
        guard let id = bundleID?.lowercased(), let app = Self.allCases.first(where: { id == $0.bundleID.lowercased() }) else { return nil }
        self = app
    }

    var bundleID: String {
        switch self {
        case .word: "com.microsoft.Word"
        case .powerpoint: "com.microsoft.Powerpoint"
        case .excel: "com.microsoft.Excel"
        case .figma: "com.figma.Desktop"
        }
    }

    var name: String {
        switch self {
        case .word: "Microsoft Word"
        case .powerpoint: "Microsoft PowerPoint"
        case .excel: "Microsoft Excel"
        case .figma: "Figma"
        }
    }

    var isOffice: Bool { self != .figma }

    /// What people call it, and what the recogniser makes of that.
    private static let names: [(WorkApp, [String])] = [
        (.powerpoint, ["powerpoint", "power point", "powerpoints", "ppt"]),
        (.excel, ["excel", "exel", "excell"]),
        (.figma, ["figjam", "fig jam", "figma", "vigma", "fikma", "figjem", "fig jem"]),
        (.word, ["word"]),
    ]

    /// "Maak in PowerPoint vijf slides over …" → the app, and the sentence without it.
    static func named(in sentence: String) -> (app: WorkApp, rest: String)? {
        for (app, names) in names {
            for name in names {
                let pattern = name.replacingOccurrences(of: " ", with: "\\s?")
                let verb = app == .word ? "(?:microsoft\\s+)?" : "(?:microsoft\\s+|mijn\\s+|my\\s+|de\\s+|het\\s+|the\\s+|een\\s+)?"
                let around = "(?i)[,\\s]*\\b(?:in|naar|op|into|to|on|met|with)\\s+" + verb + pattern + "\\b(?!\\s*(?:make|app\\s+store|bestand|file|document))"
                if let range = sentence.range(of: around, options: .regularExpression) {
                    var rest = sentence
                    rest.replaceSubrange(range, with: range.lowerBound == sentence.startIndex ? "" : " ")
                    rest = rest.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ",:")))
                    return (app, rest.replacing(/\s{2,}/, with: " "))
                }
            }
        }
        return nil
    }

    /// "Open PowerPoint en maak vijf slides over …"
    static func opened(in sentence: String) -> (app: WorkApp, rest: String)? {
        guard let match = sentence.prefixMatch(of: /(?i)(?:open|start|launch|ga naar|go to)\s+(?:de\s+|the\s+|mijn\s+|my\s+)?(?:microsoft\s+)?(.{4,12}?)[,.;]?\s+(?:(?:en|and)\s+(?:dan\s+|then\s+)?|daarna\s+|then\s+)(.+)/) else { return nil }
        let said = SpokenText.normalize(String(match.1))
        guard let app = names.first(where: { $0.1.contains(said) })?.0 else { return nil }
        return (app, String(match.2))
    }
}

/// One thing to do in a document: a word, where, and texts.
///
///     cell B4 "=SUM(B1:B3)"
///     slide end "Planning" "Start in maart" "Klaar in juni"
///     sticky yellow "Betere zoekfunctie"
nonisolated struct WorkOrder: Equatable, Codable, Sendable {
    enum Verb: String, Codable, Sendable, CaseIterable {
        // Word
        case add, heading, bullets, style, comment, contents, `break`, track
        // PowerPoint
        case slide, cover, title, body, notes, hide, present, align, size, font
        // Excel
        case cell, fill, rows, format, sort, filter, chart, insert, sheet, mark, freeze, width, calc, total
        // Figma
        case section, sticky, flow, group, colour, link, tidy, screen
        // More than one
        case text, table, replace, delete, move, copy, go, count
        // How it ends
        case answer, done, fail, hands
    }

    var verb: Verb
    /// A cell, a number from the list, "end".
    var place = ""
    var texts: [String] = []

    init(_ verb: Verb, _ place: String = "", _ texts: [String] = []) {
        self.verb = verb
        self.place = place
        self.texts = texts
    }

    var ends: Bool { [.answer, .done, .fail, .hands].contains(verb) }
    /// Changes the document.
    var changes: Bool { !ends && ![.go, .calc, .count, .present].contains(verb) }
    /// Takes something away that was there.
    var removes: Bool { verb == .delete }
    /// The numbers in the place.
    var numbers: [Int] { place.matches(of: /\d+/).compactMap { Int($0.0) } }
}

// MARK: The language

/// What a model may answer with in each app: the words, how each is written, and the grammar
/// that holds llama.cpp to it.
nonisolated enum WorkLanguage {
    struct Word: Sendable {
        var verb: WorkOrder.Verb
        /// GBNF for the place, "" when there is none.
        var place: String
        var texts: ClosedRange<Int>
        /// How it looks, for the prompt.
        var example: String
        var meaning: String
    }

    static func words(_ app: WorkApp) -> [Word] { table[app] ?? [] }

    private static let table: [WorkApp: [Word]] = [
        .word: [
            Word(verb: .add, place: "spot", texts: 1...20, example: "add 12 \"text\" \"text\"", meaning: "new paragraphs after paragraph 12; add 0 at the top, add end at the bottom, add here at the cursor"),
            Word(verb: .heading, place: "spot \" \" [1-3]", texts: 1...1, example: "heading 12 2 \"Title\"", meaning: "a new heading of level 2 after paragraph 12"),
            Word(verb: .bullets, place: "spot", texts: 1...20, example: "bullets 12 \"point\" \"point\"", meaning: "a bulleted list after paragraph 12"),
            Word(verb: .table, place: "spot", texts: 1...40, example: "table 12 \"Wie | Wat\" \"Anna | Budget\"", meaning: "a table after paragraph 12, one text for each row, the header first"),
            Word(verb: .text, place: "num", texts: 1...1, example: "text 12 \"new text\"", meaning: "replaces paragraph 12"),
            Word(verb: .style, place: "num (\"-\" num)? \" \" style", texts: 0...0, example: "style 12 heading1", meaning: "heading1, heading2, heading3, title, normal, bullets, numbers or quote; also style 12-15 bullets"),
            Word(verb: .comment, place: "num", texts: 1...1, example: "comment 12 \"text\"", meaning: "a comment in the margin at paragraph 12; the text itself stays as it is"),
            Word(verb: .replace, place: "", texts: 2...2, example: "replace \"old\" \"new\"", meaning: "everywhere in the document"),
            Word(verb: .delete, place: "num (\"-\" num)?", texts: 0...0, example: "delete 12", meaning: "takes paragraph 12 away; delete 12-14 takes three"),
        ],
        .powerpoint: [
            Word(verb: .slide, place: "after", texts: 1...12, example: "slide end \"Title\" \"point\" \"point\"", meaning: "a new slide with its title and points at the end; slide 3 puts it after slide 3"),
            Word(verb: .cover, place: "after", texts: 1...2, example: "cover 0 \"Title\" \"subtitle\"", meaning: "a title slide; cover 0 is the very first one"),
            Word(verb: .title, place: "num", texts: 1...1, example: "title 3 \"new title\"", meaning: "changes the title of slide 3"),
            Word(verb: .body, place: "num", texts: 1...12, example: "body 3 \"point\" \"point\"", meaning: "replaces the text under the title of slide 3"),
            Word(verb: .add, place: "num", texts: 1...12, example: "add 3 \"point\"", meaning: "adds points to the text of slide 3"),
            Word(verb: .text, place: "num \".\" num", texts: 1...1, example: "text 3.2 \"new text\"", meaning: "replaces the text of thing 2 on slide 3"),
            Word(verb: .notes, place: "num", texts: 1...1, example: "notes 3 \"what to say\"", meaning: "the speaker notes of slide 3"),
            Word(verb: .table, place: "num", texts: 1...20, example: "table 3 \"Wie | Wat\" \"Anna | Budget\"", meaning: "a table on slide 3, one text for each row, the header first"),
            Word(verb: .replace, place: "", texts: 2...2, example: "replace \"old\" \"new\"", meaning: "everywhere in the presentation"),
            Word(verb: .move, place: "num \" \" num", texts: 0...0, example: "move 5 2", meaning: "slide 5 becomes slide 2"),
            Word(verb: .copy, place: "num", texts: 0...0, example: "copy 3", meaning: "a copy of slide 3 right after it"),
            Word(verb: .delete, place: "num (\".\" num)?", texts: 0...0, example: "delete 3", meaning: "takes slide 3 away; delete 3.2 only thing 2 on it"),
        ],
        .excel: [
            Word(verb: .cell, place: "ref", texts: 1...1, example: "cell B12 \"=SUM(B2:B11)\"", meaning: "a text, number or formula in one cell"),
            Word(verb: .fill, place: "range", texts: 1...1, example: "fill D2:D20 \"=C2/B2\"", meaning: "the same formula in a whole range; write it for the first cell, it moves along"),
            Word(verb: .rows, place: "ref", texts: 1...60, example: "rows A1 \"Maand | Omzet\" \"Jan | 1200\"", meaning: "several rows at once from that cell on, one text for each row"),
            Word(verb: .format, place: "range \" \" look", texts: 0...0, example: "format B2:B20 euro", meaning: "euro, percent, number, whole, date, text, bold, header or plain"),
            Word(verb: .mark, place: "range \" \" tint", texts: 1...1, example: "mark B2:B20 red \"<0\"", meaning: "colours the cells for which this is so; green, yellow, orange, red or blue"),
            Word(verb: .sort, place: "col \" \" (\"up\" | \"down\")", texts: 0...0, example: "sort B down", meaning: "sorts the table by column B, highest first; up is lowest first"),
            Word(verb: .filter, place: "col", texts: 1...1, example: "filter C \"Open\"", meaning: "shows only the rows with that in column C; also filter C \">100\""),
            Word(verb: .chart, place: "chart \" \" range", texts: 0...1, example: "chart column A1:B7 \"Title\"", meaning: "a chart of just those columns: column, bar, line or pie"),
            Word(verb: .insert, place: "(\"row \" num | \"column \" col)", texts: 0...0, example: "insert row 5", meaning: "an empty row above row 5; insert column C puts one before C"),
            Word(verb: .delete, place: "(\"row \" num | \"column \" col | range)", texts: 0...0, example: "delete row 5", meaning: "also delete column C; delete A2:B5 empties those cells"),
            Word(verb: .sheet, place: "", texts: 1...1, example: "sheet \"Overzicht\"", meaning: "goes to that sheet, or makes it"),
            Word(verb: .calc, place: "", texts: 1...1, example: "calc \"=SUMIF(A2:A90,\\\"Jan\\\",B2:B90)\"", meaning: "works something out without changing the sheet; you get the result in the next message"),
        ],
        .figma: [
            Word(verb: .section, place: "", texts: 1...1, example: "section \"Name\"", meaning: "a new section; the stickies after it go in there"),
            Word(verb: .sticky, place: "tint?", texts: 1...30, example: "sticky yellow \"idea\" \"idea\"", meaning: "a sticky for each text; yellow, green, blue, pink, orange, violet or gray"),
            Word(verb: .flow, place: "", texts: 2...15, example: "flow \"step\" \"step\" \"question?\" \"step\"", meaning: "boxes with arrows from one to the next; a text that ends with ? becomes a decision"),
            Word(verb: .table, place: "", texts: 1...20, example: "table \"Wie | Wat\" \"Anna | Budget\"", meaning: "a table, one text for each row, the header first"),
            Word(verb: .screen, place: "", texts: 2...20, example: "screen \"Meldingen\" \"heading Wat wil je horen?\" \"list Nieuws\" \"button Bewaar\"", meaning: "a simple sketch of an app screen: its name, then heading, text, field, button, image, list or tabs with their text"),
            Word(verb: .text, place: "num", texts: 1...1, example: "text 5 \"new text\"", meaning: "replaces the text of number 5"),
            Word(verb: .group, place: "nums", texts: 1...1, example: "group 3,5,9 \"Name\"", meaning: "puts these together in a new section with that name"),
            Word(verb: .colour, place: "nums \" \" tint", texts: 0...0, example: "colour 3,5 green", meaning: "gives these that colour"),
            Word(verb: .link, place: "num \" \" num", texts: 0...1, example: "link 3 5 \"leads to\"", meaning: "an arrow from 3 to 5"),
            Word(verb: .delete, place: "nums", texts: 0...0, example: "delete 3,5", meaning: "takes these away"),
        ],
    ]

    private static let endings: [Word] = [
        Word(verb: .answer, place: "", texts: 1...1, example: "answer \"text\"", meaning: "the answer to a question; ends the work"),
        Word(verb: .done, place: "", texts: 1...1, example: "done \"text\"", meaning: "it is finished; say in a few words what you did"),
        Word(verb: .fail, place: "", texts: 1...1, example: "fail \"reason\"", meaning: "it can't be done"),
        Word(verb: .hands, place: "", texts: 0...0, example: "hands", meaning: "this needs a menu, a file or another app, and none of the words above; someone else takes over"),
    ]

    static func usage(_ app: WorkApp) -> String {
        (words(app) + endings).map { $0.example + "\n    " + $0.meaning }.joined(separator: "\n")
    }

    private static func isKnown(_ verb: WorkOrder.Verb, _ app: WorkApp) -> Bool { (words(app) + endings).contains { $0.verb == verb } }

    /// One line of an answer. Forgiving about bullets, numbering and missing quotes.
    static func parse(_ raw: String, in app: WorkApp) -> WorkOrder? {
        var line = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "`")))
        for bullet in ["- ", "* ", "• ", "> "] where line.hasPrefix(bullet) { line.removeFirst(bullet.count) }
        if let match = line.prefixMatch(of: /\d+[.)]\s+/) { line = String(line[match.range.upperBound...]) }
        var name = line.prefix { $0.isLetter }.lowercased()
        var rest = line.dropFirst(name.count).trimmingCharacters(in: CharacterSet(charactersIn: " \t:"))
        name = ["color": "colour", "formula": "cell", "row": "rows", "paragraph": "add", "stickies": "sticky", "finished": "done", "failed": "fail"][name] ?? name
        guard let verb = WorkOrder.Verb(rawValue: name), isKnown(verb, app) else { return nil }
        var texts: [String]
        if let quote = rest.firstIndex(where: { "\"“”".contains($0) }) {
            texts = rest[quote...].matches(of: /[“”"]((?:[^“”"\\]|\\.)*)(?:[“”"]|$)/).map { unescaped(String($0.1)).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            rest = rest[..<quote].trimmingCharacters(in: .whitespaces)
        } else if [.answer, .done, .fail].contains(verb) {
            return WorkOrder(verb, "", rest.isEmpty ? [] : [unescaped(rest)])
        } else {
            texts = []
        }
        // Small models go round in circles there.
        if verb == .flow { texts = texts.reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
        let order = WorkOrder(verb, rest.trimmingCharacters(in: CharacterSet(charactersIn: " ,:")), texts)
        return order.ends || isValid(order, in: app) ? order : nil
    }

    /// Whether the order is written the way the app needs it.
    static func isValid(_ order: WorkOrder, in app: WorkApp) -> Bool {
        guard let word = words(app).first(where: { $0.verb == order.verb }), order.texts.count >= word.texts.lowerBound else { return false }
        let place = order.place
        func fits(_ pattern: String) -> Bool { place.range(of: "^(?:\(pattern))$", options: .regularExpression) != nil }
        let ref = "(?:'[^']{1,31}'!|[A-Za-z0-9_]{1,31}!)?\\$?[A-Za-z]{1,3}\\$?[0-9]{1,7}"
        let range = ref + "(?::\\$?[A-Za-z]{1,3}\\$?[0-9]{1,7})?|[A-Za-z]{1,3}:[A-Za-z]{1,3}|[0-9]+:[0-9]+"
        switch (app, order.verb) {
        case (.word, .add), (.word, .bullets), (.word, .table): return fits("[0-9]+|end|here")
        case (.word, .heading): return fits("(?:[0-9]+|end|here) [1-3]")
        case (.word, .text), (.word, .comment): return fits("[0-9]+")
        case (.word, .style): return fits("[0-9]+(?:-[0-9]+)? [a-z]+[0-9]?")
        case (.word, .delete): return fits("[0-9]+(?:-[0-9]+)?")
        case (.powerpoint, .slide), (.powerpoint, .cover): return fits("[0-9]+|end")
        case (.powerpoint, .text): return fits("[0-9]+\\.[0-9]+")
        case (.powerpoint, .delete): return fits("[0-9]+(?:\\.[0-9]+)?")
        case (.powerpoint, .move): return fits("[0-9]+ [0-9]+")
        case (.powerpoint, .replace), (.word, .replace), (.excel, .sheet), (.excel, .calc): return true
        case (.powerpoint, _): return fits("[0-9]+")
        case (.excel, .cell), (.excel, .rows): return fits(ref)
        case (.excel, .fill): return fits(range)
        case (.excel, .format), (.excel, .mark): return fits("(?:\(range)) [a-z]+")
        case (.excel, .sort): return fits("[A-Za-z]{1,3} (?:up|down)")
        case (.excel, .filter): return fits("[A-Za-z]{1,3}")
        case (.excel, .chart): return fits("(?:column|bar|line|pie) (?:\(range))")
        case (.excel, .insert): return fits("row [0-9]+|column [A-Za-z]{1,3}")
        case (.excel, .delete): return fits("row [0-9]+|column [A-Za-z]{1,3}|\(range)")
        case (.figma, .text): return fits("[0-9]+")
        case (.figma, .group), (.figma, .delete): return fits("[0-9]+(?:[ ,]+[0-9]+)*")
        case (.figma, .colour): return fits("[0-9]+(?:[ ,]+[0-9]+)* [a-z]+")
        case (.figma, .link): return fits("[0-9]+ [0-9]+")
        case (.figma, _): return true
        default: return false
        }
    }

    private static func unescaped(_ text: String) -> String {
        guard text.contains("\\") else { return text }
        return text.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\t", with: " ").replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
    }

    /// The same language for llama.cpp.
    static func grammar(_ app: WorkApp, maxLines: Int) -> String {
        let lines = (words(app) + endings).map { word -> String in
            var parts = ["\"\(word.verb.rawValue)\""]
            if !word.place.isEmpty { parts.append(word.place.hasSuffix("?") ? "(\" \" \(word.place.dropLast()))?" : "\" \" (\(word.place))") }
            switch (word.texts.lowerBound, word.texts.upperBound) {
            case (_, 0): break
            case (0, let most): parts.append("(\" \" text){0,\(most)}")
            case (let least, let most): parts.append("(\" \" text){\(least),\(most)}")
            }
            return parts.joined(separator: " ")
        }
        return """
        root ::= line ("\\n" line){0,\(max(maxLines - 1, 0))}
        line ::= \(lines.joined(separator: " | "))
        num ::= [1-9] [0-9]{0,3}
        nums ::= num ("," num){0,40}
        spot ::= "0" | "end" | "here" | num
        after ::= "0" | "end" | num
        col ::= [A-Z]{1,2}
        ref ::= ([A-Za-z0-9_]{1,31} "!")? [A-Z]{1,2} [1-9] [0-9]{0,5}
        range ::= ref (":" [A-Z]{1,2} [1-9] [0-9]{0,5})?
        style ::= "heading1" | "heading2" | "heading3" | "title" | "normal" | "bullets" | "numbers" | "quote"
        look ::= "euro" | "percent" | "number" | "whole" | "date" | "text" | "bold" | "header" | "plain"
        tint ::= "yellow" | "green" | "blue" | "red" | "pink" | "orange" | "violet" | "gray"
        chart ::= "column" | "bar" | "line" | "pie"
        text ::= "\\"" ([^"\\\\\\n] | "\\\\" ["\\\\n])+ "\\""
        """
    }
}
