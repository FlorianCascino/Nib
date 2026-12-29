import Foundation

/// Sentences about a worksheet. A column may be said by its letter or by its heading:
/// "sorteer op omzet". The heading goes along as a text, for Excel to look up.
nonisolated enum ExcelPhrase {
    static func parse(_ said: WorkPhrase.Said) -> [WorkOrder]? {
        let (text, words) = (said.text, said.words)
        if let order = WorkPhrase.replacing(said) { return [order] }
        if let orders = value(text) { return orders }
        if let order = sorting(said) ?? filtering(said) ?? sheet(said) ?? total(said) { return [order] }
        if let order = chart(said) { return [order] }

        if ["ga", "go", "spring", "jump", "selecteer", "select", "naar"].contains(said.first), words.count <= 7, let place = range(words) { return [WorkOrder(.go, place)] }

        if said.has("rij", "row", "regel", "rijen", "rows", "kolom", "kolommen", "column", "columns") {
            let isRow = said.has("rij", "row", "regel", "rijen", "rows")
            if said.has(WorkPhrase.removing), words.count <= 8 {
                if isRow { return [WorkOrder(.delete, "row " + (number(after: ["rij", "row", "regel"], in: words) ?? "selection"))] }
                if let column = column(words) { return [WorkOrder(.delete, "column \(column.letter)", column.header)] }
                return [WorkOrder(.delete, "column selection")]
            }
            if said.has("toe", "nieuwe", "extra", "add", "insert", "new", "lege", "empty"), words.count <= 10, !said.has("met", "with", "waarin", "berekent", "die") {
                if isRow { return [WorkOrder(.insert, "row " + (number(after: ["rij", "row", "regel"], in: words) ?? (said.has("onder", "hieronder", "eronder", "below") ? "below" : "selection")))] }
                if let letter = column(words)?.letter, letter != "?" { return [WorkOrder(.insert, "column " + letter)] }
                return [WorkOrder(.insert, "column selection")]
            }
            if said.has("vast", "vastzetten", "freeze", "blokkeer", "bevries"), words.count <= 9 { return [WorkOrder(.freeze, isRow ? "row" : "column")] }
            if said.has("passend", "breedte", "breed", "fit", "width", "autofit", "breder"), words.count <= 9 { return [WorkOrder(.width)] }
        }
        if said.has("titels", "kopteksten", "koppen", "headers"), said.has("vast", "freeze") { return [WorkOrder(.freeze, "row")] }
        if said.has("titels", "vast") && said.has("bevries") { return [WorkOrder(.freeze, "row")] }

        // "Trek de formule door", "vul dit naar beneden door"
        if words.count <= 9, (said.has("door", "down", "beneden", "doortrekken", "doorvoeren") && said.has("trek", "vul", "sleep", "fill", "drag", "kopieer", "copy", "voer", "doortrekken", "doorvoeren")) { return [WorkOrder(.fill, "down")] }

        if let order = look(said) ?? marking(said) { return [order] }

        if said.has("tabel", "table"), said.has("maak", "make", "zet", "turn"), said.has("hier", "hiervan", "dit", "deze", "this", "here"), words.count <= 9 { return [WorkOrder(.table, "selection")] }
        return nil
    }

    // MARK: Places

    /// "B4", "b 4", "cel b vier", "a1 tot b6", "kolom B"
    static func range(_ words: [String]) -> String? {
        var cells: [String] = []
        var index = 0
        while index < words.count {
            if let (cell, count) = cell(at: index, in: words) {
                cells.append(cell)
                index += count
            } else { index += 1 }
        }
        if cells.count >= 2, !Set(words).isDisjoint(with: ["tot", "tm", "t", "to", "through", "until", "en"]) { return "\(cells[0]):\(cells[1])" }
        if let one = cells.first { return one }
        if let column = column(words), column.letter != "?" { return "\(column.letter):\(column.letter)" }
        if let row = number(after: ["rij", "row"], in: words) { return "\(row):\(row)" }
        return nil
    }

    static func cell(at index: Int, in words: [String]) -> (String, Int)? {
        let word = words[index]
        if word.wholeMatch(of: /[a-z]{1,2}[1-9][0-9]{0,5}/) != nil { return (word.uppercased(), 1) }
        // "Een" and "a 4" as separate words: only with a letter that stands alone.
        let letters = ["bee": "b", "cee": "c", "see": "c", "dee": "d", "gee": "g", "haa": "h", "jee": "j", "kaa": "k", "pee": "p", "tee": "t", "vee": "v", "wee": "w"]
        let letter = letters[word] ?? word
        guard letter.count == 1, letter.first?.isLetter == true, let number = SpokenText.number(at: index + 1, in: words), (1...99999).contains(number.value) else { return nil }
        // "Voeg a 3 …" doesn't happen, but "a 3" in "cel a 3" does.
        return (letter.uppercased() + String(number.value), 1 + number.count)
    }

    private static func number(after names: Set<String>, in words: [String]) -> String? {
        guard let index = words.firstIndex(where: names.contains) else { return nil }
        for place in words.indices where names.contains(words[place]) {
            if let number = SpokenText.number(at: place + 1, in: words) { return String(number.value) }
        }
        if let before = words[safe: index - 1], let nth = WorkPhrase.ordinal(before) { return String(nth) }
        return nil
    }

    /// "Kolom B", or "de kolom omzet" by its heading.
    static func column(_ words: [String]) -> (letter: String, header: [String])? {
        guard let index = words.firstIndex(where: { ["kolom", "column", "colom"].contains($0) }) else { return nil }
        if let next = words[safe: index + 1] {
            if next.count <= 2, next.allSatisfy(\.isLetter), !["op", "in", "is", "en", "af", "of", "by", "to", "as"].contains(next) { return (next.uppercased(), []) }
            let name = words[(index + 1)...].prefix { !stops.contains($0) }.joined(separator: " ")
            if !name.isEmpty { return ("?", [name]) }
        }
        // "De omzetkolom" is one word; "the sales column" two.
        if let before = words[safe: index - 1], !["de", "the", "deze", "this", "een", "a", "in", "op", "hele", "nieuwe", "new", "lege", "die"].contains(before), before.count > 2 { return ("?", [before]) }
        return nil
    }

    private static let stops: Set<String> = ["van", "aflopend", "oplopend", "descending", "ascending", "from", "op", "als", "naar", "in", "met", "with", "hoog", "laag", "hoogste", "laagste", "groot", "klein", "as", "to", "a", "z", "eerst", "first", "weg", "toe", "en", "and", "is", "staat", "bij", "zien", "alfabetisch", "alphabetically", "tot"]

    // MARK: Values

    /// "Zet 500 in B4", "B4 is 500", "vul in B4 =SUM(B1:B3) in"
    private static func value(_ text: String) -> [WorkOrder]? {
        let forms: [(Regex<(Substring, Substring, Substring)>, Bool)] = [
            (/(?i)(?:zet|vul|typ|schrijf|plaats|put|enter|write|type)\s+(.+?)\s+(?:in|into|op)\s+(?:cel\s+|cell\s+)?([a-z]{1,2}\s?[1-9][0-9]{0,5})(?:\s+in)?/, false),
            (/(?i)(?:zet|vul|typ|schrijf|plaats|put|enter|write|type)\s+(?:in|into|op)\s+(?:cel\s+|cell\s+)?([a-z]{1,2}\s?[1-9][0-9]{0,5})\s*[:,]?\s+(.+?)(?:\s+in)?/, true),
            (/(?i)(?:maak\s+(?:van\s+)?|make\s+)?(?:cel\s+|cell\s+)?([a-z]{1,2}\s?[1-9][0-9]{0,5})\s+(?:is|wordt|moet|should be|becomes|=)\s+(.+?)(?:\s+(?:zijn|worden))?/, true),
        ]
        for (form, cellFirst) in forms {
            guard let match = text.wholeMatch(of: form) else { continue }
            let cell = String(cellFirst ? match.1 : match.2).replacing(" ", with: "").uppercased()
            let said = String(cellFirst ? match.2 : match.1)
            let words = SpokenText.words(said)
            // "Zet de som van kolom B in B12": that is a formula to work out.
            if let kind = kind(words), !said.hasPrefix("=") {
                let place = range(words) ?? column(words).map({ $0.letter })
                // "Zet totaal in A10" is the word; "zet het totaal in B10" adds up what is above it.
                if place == nil, words.count == 1 { return [WorkOrder(.cell, cell, [amount(said)])] }
                guard let place = place ?? (words.count <= 3 ? "above" : nil) else { return nil }
                return [WorkOrder(.total, "\(place) \(kind) \(cell)", column(words)?.header ?? [])]
            }
            guard words.count <= 20, Set(words).isDisjoint(with: ["formule", "formula", "verschil", "difference", "groei", "growth", "dit", "deze", "this", "het", "keer", "gedeeld", "maal", "plus", "min", "percentage"]) || said.hasPrefix("=") else { return nil }
            return [WorkOrder(.cell, cell, [amount(said)])]
        }
        return nil
    }

    /// "Vijfhonderd" → 500, "1.250,50" → 1250.50.
    static func amount(_ said: String) -> String {
        let text = WorkPhrase.trimmed(said)
        if let number = SpokenText.number(SpokenText.words(text)), !text.contains(where: \.isNumber) { return String(number) }
        return ExcelFormula.value(text)
    }

    // MARK: Totals

    /// What to work out: the name of Excel's own function.
    static func kind(_ words: [String]) -> String? {
        let set = Set(words)
        if !set.isDisjoint(with: ["gemiddelde", "gemiddeld", "average", "mean"]) { return "AVERAGE" }
        if !set.isDisjoint(with: ["hoogste", "maximum", "grootste", "highest", "largest", "max"]) { return "MAX" }
        if !set.isDisjoint(with: ["laagste", "minimum", "kleinste", "lowest", "smallest"]) { return "MIN" }
        if !set.isDisjoint(with: ["mediaan", "median"]) { return "MEDIAN" }
        if !set.isDisjoint(with: ["som", "totaal", "optellen", "sum", "total", "opgeteld", "subtotaal"]) { return "SUM" }
        return nil
    }

    /// "Tel kolom B op", "zet eronder het totaal", "wat is het gemiddelde van omzet"
    private static func total(_ said: WorkPhrase.Said) -> WorkOrder? {
        let words = said.words
        guard words.count <= 14 else { return nil }
        let adds = (said.first == "tel" && words.last == "op") || (said.first == "tel" && said.has("op")) || (said.first == "add" && said.has("up"))
        guard let kind = kind(words) ?? (adds ? "SUM" : nil) else { return nil }
        // "Welke maand had de hoogste omzet" asks for the month.
        if said.has("welke", "wie", "which", "who", "wanneer", "when", "waar", "where", "per", "elke", "every", "each", "behalve", "except", "als", "if", "waarvan") { return nil }
        if words.indices.contains(where: { ["boven", "onder", "dan", "above", "below", "than"].contains(words[$0]) && SpokenText.number(at: $0 + 1, in: words) != nil }) { return nil }
        let asks = ["wat", "what", "hoeveel", "how", "whats"].contains(said.first)
        var header = column(words)?.header ?? []
        var place = range(words) ?? column(words)?.letter
        if place == nil, let match = said.text.firstMatch(of: /(?i)\b(?:van|of)\s+(?:de |het |the |mijn |alle )?([A-Za-zÀ-ÿ]{3,}(?: [A-Za-zÀ-ÿ]{3,})?)$/) {
            let name = SpokenText.normalize(String(match.1))
            if !["dit", "deze", "deze cellen", "selectie", "this", "deze getallen", "these"].contains(name) {
                place = "?"
                header = [name]
            }
        }
        if place == nil, said.has("dit", "deze", "this", "these", "selectie", "selection", "eronder", "hieronder", "onder", "below", "getallen", "cijfers") || adds { place = "selection" }
        guard let place else { return nil }
        return WorkOrder(asks ? .count : .total, "\(place) \(kind)", header)
    }

    // MARK: Sorting and filtering

    private static func sorting(_ said: WorkPhrase.Said) -> WorkOrder? {
        guard ["sorteer", "sorteren", "sort", "orden", "rangschik", "order"].contains(said.first), said.words.count <= 16 else { return nil }
        let text = " " + said.words.joined(separator: " ") + " "
        let isDown = said.has("aflopend", "descending") || [" hoog naar laag ", " groot naar klein ", " z naar a ", " z tot a ", " high to low ", " hoogste eerst ", " grootste eerst ", " nieuwste eerst ", " hoogste bovenaan ", " highest first ", " largest first ", " newest first ", " hoogste boven "].contains { text.contains($0) }
        let how = isDown ? "down" : "up"
        if let column = column(said.words) { return WorkOrder(.sort, "\(column.letter) \(how)", column.header) }
        if let match = said.text.firstMatch(of: /(?i)\b(?:op|by|on)\s+(?:de |het |the )?(.+)/) {
            let name = SpokenText.words(String(match.1)).prefix { !stops.contains($0) }.joined(separator: " ")
            if name.count == 1 { return WorkOrder(.sort, "\(name.uppercased()) \(how)") }
            if !name.isEmpty { return WorkOrder(.sort, "? \(how)", [name]) }
        }
        return WorkOrder(.sort, "selection \(how)")
    }

    private static func filtering(_ said: WorkPhrase.Said) -> WorkOrder? {
        let words = said.words
        guard said.has("filter", "filters", "filteren") || (said.has("alleen", "only") && said.has("laat", "toon", "show")), words.count <= 16 else { return nil }
        if said.has("filter", "filters"), said.has("weg", "uit", "wis", "verwijder", "clear", "remove", "off", "haal") { return WorkOrder(.filter, "off") }
        let text = said.text
        // "Filter kolom C op Open", "laat alleen Open zien in kolom status"
        if let match = text.wholeMatch(of: /(?i)filter(?:en)?\s+(?:de\s+|the\s+)?(?:kolom\s+|column\s+)?(.+?)\s+(?:op|on|by|for)\s+(.+)/) { return named(String(match.1), String(match.2)) }
        if let match = text.wholeMatch(of: /(?i)(?:filter(?:en)?\s+(?:op|on|by|for)|(?:laat|toon|show)\s+(?:me\s+)?(?:alleen|only))\s+(?:de\s+|the\s+)?(?:rijen\s+(?:met|waar)\s+|rows\s+(?:with|where)\s+)?(.+?)(?:\s+(?:zien|see))?\s+(?:in|bij|van)\s+(?:de\s+)?(?:kolom\s+|column\s+)?(.+?)(?:\s+zien)?/) { return named(String(match.2), String(match.1)) }
        return nil

        func named(_ column: String, _ value: String) -> WorkOrder? {
            let name = SpokenText.normalize(column)
            var value = WorkPhrase.trimmed(value)
            if let match = value.wholeMatch(of: /(?i)(?:meer dan|groter dan|hoger dan|boven|more than|above|over)\s+(?:de\s+|the\s+)?(.+)/) { value = ">" + amount(String(match.1)) }
            else if let match = value.wholeMatch(of: /(?i)(?:minder dan|kleiner dan|lager dan|onder|less than|below|under)\s+(?:de\s+|the\s+)?(.+)/) { value = "<" + amount(String(match.1)) }
            guard !name.isEmpty, SpokenText.words(name).count <= 3 else { return nil }
            return name.count <= 2 ? WorkOrder(.filter, name.uppercased(), [value]) : WorkOrder(.filter, "?", [value, name])
        }
    }

    // MARK: The rest

    private static func chart(_ said: WorkPhrase.Said) -> WorkOrder? {
        guard said.words.contains(where: { $0.hasSuffix("grafiek") || $0.hasSuffix("diagram") || $0 == "chart" || $0 == "graph" }), said.has(WorkPhrase.making), said.words.count <= 14 else { return nil }
        // "Een grafiek van de omzet per maand": which columns, a model sorts out.
        let text = said.words.joined(separator: " ")
        let kind = text.contains(/cirkel|taart|pie/) ? "pie" : (text.contains(/lijn|line/) ? "line" : (text.contains(/bar chart|liggende/) ? "bar" : "column"))
        if let place = range(said.words), place.contains(":") { return WorkOrder(.chart, "\(kind) \(place)") }
        guard said.has("hier", "hiervan", "dit", "deze", "this", "here", "selectie", "selection", "tabel", "table") || said.words.count <= 4 else { return nil }
        return WorkOrder(.chart, "\(kind) selection")
    }

    private static func sheet(_ said: WorkPhrase.Said) -> WorkOrder? {
        let isSheet = said.has("werkblad", "tabblad", "blad", "sheet", "worksheet", "tab")
        guard isSheet, said.words.count <= 9 else { return nil }
        if ["noem", "hernoem", "rename", "call"].contains(said.first), let match = said.text.wholeMatch(of: /(?i)(?:her)?(?:noem|name|rename|call)\s+(?:dit|deze|this|het|the)\s+(?:werkblad|tabblad|blad|sheet|worksheet|tab)\s+(?:naar |in |to )?(.+)/) { return WorkOrder(.sheet, "name", [WorkPhrase.trimmed(String(match.1))]) }
        if said.has(WorkPhrase.removing) { return nil }
        let isNew = said.has("nieuw", "nieuwe", "new", "toe", "add", "extra")
        if let match = said.text.wholeMatch(of: /(?i).*?\b(?:werkblad|tabblad|blad|sheet|worksheet|tab)\s*(?:toe\s*)?(?:met de naam|genaamd|called|named)?\s*[:,]?\s*(.*)/) {
            let name = WorkPhrase.trimmed(String(match.1)).replacing(/(?i)\s*(?:toe|aan)$/, with: "")
            if isNew { return WorkOrder(.sheet, "new", [name]) }
            if !name.isEmpty, ["ga", "go", "open", "naar", "toon", "show", "spring", "switch"].contains(said.first) { return WorkOrder(.sheet, "", [name]) }
        }
        return nil
    }

    private static let shapes: [(String, Set<String>)] = [
        ("euro", ["euro", "euros", "valuta", "currency", "bedrag", "bedragen", "geld"]), ("percent", ["procent", "percentage", "percentages", "percent", "procenten"]), ("date", ["datum", "datums", "date", "dates"]),
        ("whole", ["heel", "hele", "afgerond", "whole", "rounded"]), ("number", ["decimalen", "decimals", "getal", "getallen", "number", "numbers"]), ("text", ["tekst", "text"]),
        ("header", ["kopregel", "koprij", "header", "kop"]), ("plain", ["gewoon", "normaal", "plain", "opmaak"]),
    ]

    /// "Maak hier euro's van", "zet kolom B als percentage"
    private static func look(_ said: WorkPhrase.Said) -> WorkOrder? {
        guard ["maak", "zet", "toon", "make", "format", "show", "geef", "opmaak"].contains(said.first), said.words.count <= 10, !said.has("grafiek", "tabel", "chart", "table") else { return nil }
        guard let shape = shapes.first(where: { !said.set.isDisjoint(with: $0.1) })?.0 else { return nil }
        let points = said.has("dit", "deze", "hier", "hiervan", "this", "here", "er", "these", "selectie")
        if let place = range(said.words) { return WorkOrder(.format, "\(place) \(shape)") }
        if let column = column(said.words) { return WorkOrder(.format, "\(column.letter) \(shape)", column.header) }
        return points ? WorkOrder(.format, "selection \(shape)") : nil
    }

    private static let tints: [String: String] = ["groen": "green", "green": "green", "rood": "red", "red": "red", "geel": "yellow", "yellow": "yellow", "oranje": "orange", "orange": "orange", "blauw": "blue", "blue": "blue"]

    /// "Kleur alles boven 100 in kolom B groen"
    private static func marking(_ said: WorkPhrase.Said) -> WorkOrder? {
        guard ["kleur", "markeer", "maak", "highlight", "color", "colour", "mark", "make"].contains(said.first), said.words.count <= 16 else { return nil }
        let tint = said.words.lazy.compactMap { tints[$0] }.first
        guard let tint = tint ?? (["markeer", "highlight", "mark"].contains(said.first) ? "yellow" : nil) else { return nil }
        let column = column(said.words)
        let place = range(said.words.filter { !$0.allSatisfy(\.isNumber) }) ?? column.map(\.letter) ?? "selection"
        for (index, word) in said.words.enumerated() {
            let sign: String? = ["boven", "above", "over"].contains(word) ? ">" : ["onder", "below", "under"].contains(word) ? "<" : (word == "dan" || word == "than") ? (["groter", "hoger", "meer", "more", "greater", "higher"].contains(said.words[safe: index - 1] ?? "") ? ">" : "<") : nil
            guard let sign else { continue }
            var next = index + 1
            if ["de", "the"].contains(said.words[safe: next] ?? "") { next += 1 }
            if let number = SpokenText.number(at: next, in: said.words) { return WorkOrder(.mark, "\(place) \(tint)", ["\(sign)\(number.value)"] + (column?.header ?? [])) }
        }
        if said.has("negatieve", "negatief", "negative") { return WorkOrder(.mark, "\(place) \(tint)", ["<0"] + (column?.header ?? [])) }
        return said.has("dit", "deze", "this", "these", "selectie", "cel", "cellen") && said.words.count <= 6 ? WorkOrder(.mark, "selection \(tint)", ["all"]) : nil
    }
}
