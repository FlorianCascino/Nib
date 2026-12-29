import Foundation

/// Sentences about the document in front that need no model: "nieuwe slide met de titel
/// Planning", "sorteer op kolom B", "zet 500 in B4", "plaats een sticky met betere zoekfunctie".
/// Places may be told in words the app understands itself: "this", "last", "here", "selection".
nonisolated enum WorkPhrase {
    static func parse(_ sentence: String, in app: WorkApp) -> [WorkOrder]? {
        let text = trimmed(sentence)
        let words = CommandParser.withoutPoliteness(SpokenText.words(text))
        // "Plak de tabel en maak er een grafiek van" is more than the chart.
        guard let first = words.first, words.count <= 60, app == .figma || !["plak", "paste"].contains(first) else { return nil }
        let said = Said(text: text, words: words)
        switch app {
        case .word: return word(said)
        case .powerpoint: return powerpoint(said)
        case .excel: return ExcelPhrase.parse(said)
        case .figma: return FigmaPhrase.parse(said)
        }
    }

    /// The sentence, whole and in words.
    struct Said {
        var text: String
        var words: [String]
        var set: Set<String> { Set(words) }
        var first: String { words.first ?? "" }

        func has(_ any: String...) -> Bool { !set.isDisjoint(with: any) }
        func has(_ any: Set<String>) -> Bool { !set.isDisjoint(with: any) }
    }

    static let making: Set<String> = ["maak", "voeg", "zet", "plaats", "nieuw", "nieuwe", "add", "create", "make", "new", "insert", "put", "place", "begin", "plak", "teken", "draw", "doe", "geef", "give"]
    static let removing: Set<String> = ["verwijder", "gooi", "haal", "wis", "delete", "remove", "schrap", "weg"]
    /// Has to be thought up or worked out.
    static let thinking: Set<String> = ["over", "about", "waarin", "waarop", "samenvatting", "samenvat", "samen", "summary", "vat", "summarize", "summarise", "bedenk", "brainstorm", "verzin", "vertaal", "translate", "korter", "shorter", "langer", "beter", "better", "duidelijker", "clearer",
                                        "herschrijf", "rewrite", "leg", "uitleg", "explain", "elke", "iedere", "alle", "each", "every", "all", "op basis", "gebaseerd", "based"]

    static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?,;")))
    }

    /// "Budget, planning en risico's" → three things.
    static func items(_ text: String) -> [String] {
        let marks = text.contains("\n") ? "\n" : (text.contains(";") ? ";" : ",")
        var parts = text.split(separator: Character(marks)).map { trimmed(String($0)) }
        if marks == ",", let last = parts.last {
            let link = parts.count > 1 ? /(?i)^(?:en|and|of|or)\s+|\s+(?:en|and)\s+/ : /(?i)\s+(?:en|and)\s+/
            parts.removeLast()
            parts += last.split(separator: link).map { trimmed(String($0)) }
        }
        return parts.filter { !$0.isEmpty }.map(capitalised)
    }

    /// Copied text as separate things: a line each, without its bullet or number.
    static func lines(of text: String, limit: Int = 60) -> [String] {
        let lines = text.split(whereSeparator: \.isNewline).map { line in
            line.replacing(/^\s*(?:[-–—•*·▪◦☐☑]|\d{1,2}[.)]|\[[ x]?\])\s+/, with: "").trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }
        let parts = lines.count == 1 && lines[0].contains(";") ? lines[0].split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } : lines
        return Array(parts.prefix(limit))
    }

    static func capitalised(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    /// What follows "met de titel", "genaamd", ":" and the like, as it was said.
    static func content(_ text: String, after pattern: Regex<Substring>) -> String? {
        guard let match = text.firstMatch(of: pattern) else { return nil }
        let rest = trimmed(String(text[match.range.upperBound...])).trimmingCharacters(in: CharacterSet(charactersIn: "\"“”„‘’"))
        return rest.isEmpty ? nil : rest
    }

    // MARK: PowerPoint

    private static let slideNames: Set<String> = ["slide", "slides", "dia", "dias", "sheet", "sheets", "pagina", "slaid", "slyde"]

    /// Which slide: "slide 3", "de derde dia", "de laatste slide", "deze".
    static func slide(_ words: [String]) -> String? {
        for (index, word) in words.enumerated() where slideNames.contains(word) {
            if let number = SpokenText.number(at: index + 1, in: words) { return String(number.value) }
            if ["nummer", "number"].contains(words[safe: index + 1] ?? ""), let number = SpokenText.number(at: index + 2, in: words) { return String(number.value) }
            guard index > 0 else { return nil }
            let before = words[index - 1]
            if ["laatste", "last", "achterste"].contains(before) { return "last" }
            if ["eerste", "first", "voorste"].contains(before) { return "1" }
            if ["volgende", "next"].contains(before) { return "next" }
            if ["vorige", "previous"].contains(before) { return "previous" }
            if ["deze", "die", "dit", "this", "huidige", "current", "de", "the", "that"].contains(before) { return "this" }
            if let nth = ordinal(before) { return String(nth) }
        }
        return nil
    }

    static func ordinal(_ word: String) -> Int? {
        let names = [["eerste", "first"], ["tweede", "second"], ["derde", "third"], ["vierde", "fourth"], ["vijfde", "fifth"], ["zesde", "sixth"], ["zevende", "seventh"], ["achtste", "eighth"], ["negende", "ninth"], ["tiende", "tenth"]]
        return names.firstIndex { $0.contains(word) }.map { $0 + 1 }
    }

    private static func powerpoint(_ said: Said) -> [WorkOrder]? {
        let (text, words) = (said.text, said.words)
        let which = slide(words)
        let isSlide = said.has(slideNames)

        if let order = presenting(said) { return [order] }
        if said.first == "hoeveel" || (said.first == "how" && words[safe: 1] == "many"), isSlide { return [WorkOrder(.count, "slides")] }
        if let order = replacing(said) { return [order] }
        if let order = looks(said) { return [order] }
        if said.has(thinking) { return nil }

        // "Verander de titel in Planning 2027", "noem deze slide Planning"
        if let title = titled(text) { return [WorkOrder(.title, which ?? "this", [title])] }
        if let match = text.wholeMatch(of: /(?i)(?:zet|schrijf|typ|put|write|voeg)\s+(?:in|bij|aan|to|in to)\s+(?:de|the|mijn)?\s*(?:spreker|sprekers|speaker)?\s*(?:notities|notes|notitie)(?:\s+(?:van|bij|of)\s+(?:deze |de |this )?(?:slide|dia)(?:\s+\d+)?)?\s*(?:toe)?\s*[:,]?\s*(?:dat\s+|that\s+)?(.+)/) ?? text.wholeMatch(of: /(?i)(?:spreker)?(?:notities|notitie|notes?)\s*:\s*(.+)/) {
            return [WorkOrder(.notes, which ?? "this", [capitalised(trimmed(String(match.1)))])]
        }

        // "Voeg een punt toe: levertijd", "nieuwe bullet levertijd"
        if let match = text.wholeMatch(of: /(?i)(?:(?:voeg|zet|maak|add|put)\s+)?(?:nog\s+)?(?:een |a |another |het |de |nieuwe? |new |drie |twee |\d+ )*(?:punt|punten|bullet|bullets|bulletpoint|bullet point|bulletpoints|bullet points|opsommingsteken|regel)\s*(?:toe|erbij|aan toe)?\s*(?:met|with)?\s*[:,]?\s+(.{2,})/), !said.has("nummer", "size", "lettergrootte") {
            let points = items(String(match.1).replacing(/(?i)\s+(?:toe|erbij|aan toe)$/, with: ""))
            if !points.isEmpty, !said.has("van", "tot") { return [WorkOrder(.add, which ?? "this", points)] }
        }

        guard isSlide else { return nil }
        // "Volgende slide", "ga naar slide 5"
        if ["ga", "go", "spring", "jump", "toon", "show", "open", "naar", "to"].contains(said.first) || words.count <= 3, let which, !said.has(making), !said.has(removing), !said.has("dupliceer", "duplicate", "kopieer", "copy", "verberg", "hide", "verplaats", "move"), which != "this" { return [WorkOrder(.go, which)] }
        if said.has(removing), words.count <= 7, let which { return [WorkOrder(.delete, which)] }
        if ["dupliceer", "duplicate", "kopieer", "copy", "verdubbel"].contains(said.first) || (said.has("kopie", "copy", "duplicaat") && said.has(making)), words.count <= 8 { return [WorkOrder(.copy, which ?? "this")] }
        if ["verberg", "hide"].contains(said.first), words.count <= 5 { return [WorkOrder(.hide, which ?? "this")] }
        if ["verplaats", "move", "zet", "schuif", "sleep", "put"].contains(said.first), let which, let to = destination(words) { return [WorkOrder(.move, "\(which) \(to)")] }
        return newSlide(said)
    }

    /// "Nieuwe slide met de titel Planning en de punten start, bouw en oplevering"
    private static func newSlide(_ said: Said) -> [WorkOrder]? {
        guard said.has(making), said.has("slide", "dia", "slaid") else { return nil }
        let isNew = said.has("nieuw", "nieuwe", "new", "toe", "add", "insert", "extra", "lege", "empty", "blank", "nog", "another") || said.words.contains("een") || said.words.contains("a")
        guard isNew else { return nil }
        let after = said.text.contains(/(?i)\baan het eind|achteraan|at the end/) ? "end" : (said.text.contains(/(?i)\baan het begin|vooraan|at the (?:start|beginning|front)/) ? "0" : "this")
        let isCover = said.has("titelslide", "titeldia", "voorblad", "cover")
        if let match = said.text.firstMatch(of: /(?i)\b(?:met|with|genaamd|called|getiteld|titled)\s+(?:als\s+|as\s+)?(?:de\s+|the\s+)?(?:titel|title|kop)?\s*:?\s*(.+?)(?:\s*,?\s+(?:en|and|met|with)\s+(?:de |the |als |as )?(?:punten|points|bullets|bulletpoints|bullet points|tekst|text)\s*:?\s+(.+))?$/) {
            let title = capitalised(trimmed(String(match.1)))
            guard SpokenText.words(title).count <= 14 else { return nil }
            // "Met drie punten over …" has to be thought up.
            if match.2 == nil, let first = SpokenText.words(title).first, SpokenText.number(at: 0, in: [first]) != nil || ["punten", "bullets", "een", "a", "daarin", "daarop"].contains(first) { return nil }
            return [WorkOrder(isCover ? .cover : .slide, after, [title] + (match.2.map { items(String($0)) } ?? []))]
        }
        if let title = content(said.text, after: /:\s*/), SpokenText.words(title).count <= 14 { return [WorkOrder(isCover ? .cover : .slide, after, [capitalised(title)])] }
        // Any other word says what should be on it.
        let plain: Set<String> = ["een", "a", "nieuwe", "nieuw", "new", "lege", "empty", "blank", "extra", "nog", "another", "toe", "slide", "dia", "slaid", "hier", "here", "hierna", "aan", "het", "de", "the", "einde", "eind", "begin", "at", "end", "achteraan", "vooraan", "start", "er", "bij", "erbij", "in", "na", "deze", "after", "this", "titelslide", "titeldia"]
        guard said.set.subtracting(making).isSubset(of: plain) else { return nil }
        return [WorkOrder(isCover ? .cover : .slide, after, [""])]
    }

    /// "Zet als titel …", "verander de titel in …", "titel: …", "noem deze slide …"
    private static func titled(_ text: String) -> String? {
        let patterns: [Regex<(Substring, Substring)>] = [
            /(?i)(?:zet|schrijf|typ|put|write|set)\s+(?:er\s+)?(?:als|as)\s+(?:de\s+|the\s+)?(?:titel|title)\s*[:,]?\s+(.+)/,
            /(?i)(?:zet|schrijf|typ|put|write|set)\s+(?:de\s+|the\s+)?(?:titel|title)\s*(?:van [^:]{3,20}?)?\s+(?:op|naar|to|als)\s*[:,]?\s+(.+)/,
            /(?i)(?:verander|wijzig|change|pas)\s+(?:de\s+|the\s+)?(?:titel|title)(?:\s+(?:van|of)\s+(?:deze |de |this )?(?:slide|dia)(?:\s+\d+)?)?\s*(?:aan)?\s+(?:in|naar|to)\s*[:,]?\s+(.+)/,
            /(?i)(?:geef|give)\s+(?:slide\s+\d+|dia\s+\d+|deze (?:slide|dia)|this slide)\s+(?:als titel|de titel|the title)\s*[:,]?\s+(.+)/,
            /(?i)(?:noem|call|name)\s+(?:slide\s+\d+|dia\s+\d+|deze (?:slide|dia)|this slide)\s*[:,]?\s+(.+)/,
            /(?i)(?:de\s+|the\s+)?(?:titel|title)\s+(?:moet|wordt|is|should be|must be)\s+(.+?)(?:\s+(?:zijn|worden|heten))?/,
            /(?i)(?:titel|title)\s*:\s*(.+)/,
            /(?i)maak\s+van\s+de\s+titel\s*[:,]?\s+(.+)/,
        ]
        for pattern in patterns {
            if let match = text.wholeMatch(of: pattern) {
                let title = trimmed(String(match.1)).trimmingCharacters(in: CharacterSet(charactersIn: "\"“”„‘’"))
                // "In iets korters" is for a model.
                guard Set(SpokenText.words(title)).isDisjoint(with: ["iets", "korter", "korters", "beters", "pakkender", "something", "shorter", "engels", "nederlands", "english", "dutch"]), SpokenText.words(title).count <= 20 else { return nil }
                return capitalised(title)
            }
        }
        return nil
    }

    private static func presenting(_ said: Said) -> WorkOrder? {
        let show = said.has("presentatie", "diavoorstelling", "voorstelling", "slideshow", "presentation", "show", "presenteren", "presenteer", "present")
        guard show, said.words.count <= 8 else { return nil }
        if said.has("stop", "stoppen", "sluit", "beeindig", "beindig", "end", "exit") { return WorkOrder(.present, "stop") }
        guard said.has("start", "begin", "speel", "play", "presenteer", "present", "presenteren", "run"), !said.has("maak", "make", "nieuwe", "new", "open", "over") else { return nil }
        if said.has("deze", "hier", "this", "here", "huidige", "current") && said.has("vanaf", "from", "bij", "hier", "here") { return WorkOrder(.present, "this") }
        return WorkOrder(.present, slide(said.words).flatMap { Int($0) == nil ? nil : $0 } ?? "1")
    }

    /// "Naar het begin", "op plek 2", "achteraan", "na slide 4"
    private static func destination(_ words: [String]) -> String? {
        if words.contains(where: { ["vooraan", "begin", "eerste", "front", "start", "first", "beginning"].contains($0) }) { return "first" }
        if words.contains(where: { ["achteraan", "einde", "eind", "laatste", "end", "last"].contains($0) }) { return "end" }
        for (index, word) in words.enumerated().dropFirst() {
            if ["plek", "plaats", "positie", "position", "place", "spot"].contains(word), let number = SpokenText.number(at: index + 1, in: words) { return String(number.value) }
            guard ["na", "achter", "after", "voor", "before", "behind"].contains(word) else { continue }
            var next = index + 1
            while let skip = words[safe: next], slideNames.contains(skip) || ["de", "the", "nummer"].contains(skip) { next += 1 }
            if let number = SpokenText.number(at: next, in: words) { return (["voor", "before"].contains(word) ? "before " : "after ") + String(number.value) }
        }
        return nil
    }

    // MARK: Word

    private static func word(_ said: Said) -> [WorkOrder]? {
        let (text, words) = (said.text, said.words)
        if said.first == "hoeveel" || (said.first == "how" && words[safe: 1] == "many"), words.count <= 9 {
            if said.has("woorden", "words") { return [WorkOrder(.count, "words")] }
            if said.has("paginas", "pagina", "pages", "bladzijden") { return [WorkOrder(.count, "pages")] }
            if said.has("tekens", "characters", "letters") { return [WorkOrder(.count, "characters")] }
        }
        if let order = replacing(said) { return [order] }
        if let order = looks(said) { return [order] }

        let isDocument = said.has("document", "bestand", "doc")
        if ["ga", "go", "spring", "jump", "scroll", "naar"].contains(said.first) {
            if said.has("begin", "start", "top", "bovenaan", "beginning"), isDocument || words.count <= 5 { return [WorkOrder(.go, "start")] }
            if said.has("einde", "eind", "end", "onderaan", "bottom"), isDocument || words.count <= 5 { return [WorkOrder(.go, "end")] }
            if let index = words.firstIndex(where: { ["pagina", "page", "bladzijde"].contains($0) }), let number = SpokenText.number(at: index + 1, in: words) { return [WorkOrder(.go, "page \(number.value)")] }
            if let match = text.wholeMatch(of: /(?i).*?\b(?:hoofdstuk|kop|kopje|paragraaf|sectie|heading|chapter|section)\s+(?:over |genaamd |about |called )?(.+)/) { return [WorkOrder(.go, "heading", [trimmed(String(match.1))])] }
        }

        // "Zet een opmerking bij deze zin: klopt dit nog?"
        if let match = text.wholeMatch(of: /(?i)(?:zet|voeg|plaats|maak|add|put|leave|insert)\s+(?:er\s+|hier\s+)?(?:een\s+|a\s+)?(?:opmerking|comment|commentaar|kanttekening)\s*(?:toe|erbij|hierbij|here)?\s*(?:(?:bij|to|on|aan)\s+(?:deze|dit|die|this|that)(?:\s+(?:zin|alinea|tekst|stuk|woord|sentence|paragraph|text))?)?\s*(?:toe)?\s*[:,]?\s*(?:dat\s+|met\s+|that\s+|with\s+|saying\s+)?(.+)/)
            ?? text.wholeMatch(of: /(?i)(?:opmerking|comment)\s*:\s*(.+)/) {
            let comment = capitalised(trimmed(String(match.1)))
            // "Opmerkingen bij alles wat onduidelijk is" has to be read first.
            if !said.has("elke", "alle", "alles", "onduidelijk", "unclear", "every", "all", "waar", "where") { return [WorkOrder(.comment, "selection", [comment])] }
        }

        if said.has("wijzigingen", "changes", "revisies") {
            if said.has("bijhouden", "bij", "track", "houd", "tracking"), !said.has("accepteer", "accept") { return [WorkOrder(.track, said.has("uit", "off", "stop", "niet", "geen") ? "off" : "on")] }
            if said.has("accepteer", "accept", "accepteren"), said.has("alle", "all", "alles") { return [WorkOrder(.track, "accept")] }
        }
        if said.has("inhoudsopgave", "inhoudsopave"), said.has(["werk", "update", "ververs", "bijwerken", "vernieuw"]) || said.has(making) { return [WorkOrder(.contents, said.has(["werk", "update", "ververs", "bijwerken", "vernieuw"]) ? "update" : (said.has("hier", "here") ? "here" : "0"))] }
        if text.contains(/(?i)table of contents/) { return [WorkOrder(.contents, said.has("update", "refresh") ? "update" : "0")] }
        if words.count <= 6, text.contains(/(?i)pagina[- ]?einde|page break|(?:nieuwe|new) (?:pagina|page)$/) { return [WorkOrder(.break, "here")] }

        if let order = emptyTable(said) { return [order] }

        // "Maak dit een kop", "maak hier kop 2 van", "zet dit als titel"
        let points = said.has("dit", "deze", "hier", "hiervan", "this", "here", "it")
        if points, words.count <= 9, ["maak", "zet", "make", "turn", "geef", "set"].contains(said.first) {
            if said.has("kop", "kopje", "heading", "hoofdstuk", "tussenkop", "tussenkopje") {
                let level = words.firstIndex { ["kop", "heading", "niveau", "level"].contains($0) }.flatMap { SpokenText.number(at: $0 + 1, in: words)?.value } ?? (said.has("tussenkop", "tussenkopje", "kopje") ? 2 : 1)
                return [WorkOrder(.style, "selection heading\(min(max(level, 1), 3))")]
            }
            if said.has("titel", "title") { return [WorkOrder(.style, "selection title")] }
            if said.has("normale", "gewone", "normal", "standaard", "plain"), said.has("tekst", "text") { return [WorkOrder(.style, "selection normal")] }
            if said.has("citaat", "quote") { return [WorkOrder(.style, "selection quote")] }
            if said.has("bullets", "bulletpoints", "opsommingstekens") { return [WorkOrder(.style, "selection bullets")] }
            if said.has("genummerde", "nummering", "numbered") { return [WorkOrder(.style, "selection numbers")] }
        }
        if said.has(thinking) { return nil }
        // "Voeg een kop toe: Aanpak", "nieuw hoofdstuk Aanpak"
        if let match = text.wholeMatch(of: /(?i)(?:(?:maak|voeg|zet|begin|add|insert|start)\s+)?(?:hier\s+)?(?:een\s+|a\s+)?(?:nieuwe?\s+|new\s+)?(kop|kopje|tussenkop|tussenkopje|hoofdstuk|heading|chapter)(?:\s+([123]))?\s*(?:toe|in)?\s*(?:met de naam|genaamd|met|called|with)?\s*[:,]?\s+(.+)/), said.has(making) || text.contains(":") {
            let title = capitalised(trimmed(String(match.3)))
            guard SpokenText.words(title).count <= 14 else { return nil }
            let level = match.2.map(String.init) ?? (["kopje", "tussenkop", "tussenkopje"].contains(String(match.1).lowercased()) ? "2" : "1")
            return [WorkOrder(.heading, "here \(level)", [title])]
        }
        return nil
    }

    /// "Voeg een tabel toe van drie bij vier", "tabel met 3 kolommen en 5 rijen"
    private static func emptyTable(_ said: Said) -> WorkOrder? {
        guard said.has("tabel", "table"), said.has(making), !said.has(thinking) else { return nil }
        let words = said.words
        func count(before names: Set<String>) -> Int? {
            guard let index = words.firstIndex(where: names.contains), index > 0 else { return nil }
            return SpokenText.number(at: index - 1, in: words)?.value
        }
        var columns = count(before: ["kolommen", "columns", "kolom", "column"]), rows = count(before: ["rijen", "rows", "regels", "rij", "row"])
        if columns == nil, rows == nil, let link = words.firstIndex(where: { ["bij", "by", "x"].contains($0) }), link > 0, let first = SpokenText.number(at: link - 1, in: words), let second = SpokenText.number(at: link + 1, in: words) {
            columns = first.value
            rows = second.value
        }
        guard columns != nil || rows != nil else { return nil }
        let wide = min(max(columns ?? 3, 1), 12), high = min(max(rows ?? 4, 1), 40)
        return WorkOrder(.table, "here", Array(repeating: Array(repeating: " ", count: wide).joined(separator: "|"), count: high))
    }

    // MARK: Word and PowerPoint

    /// "Vervang 2026 door 2027 in het hele document"
    static func replacing(_ said: Said) -> WorkOrder? {
        guard ["vervang", "replace", "verander"].contains(said.first),
              let match = said.text.wholeMatch(of: /(?i)(?:vervang|replace|verander)\s+(?:overal\s+|everywhere\s+)?(?:elke\s+|alle\s+|every\s+|all\s+|het woord\s+|the word\s+)?[“"‘']?(.+?)[”"’']?\s+(?:door|with|by|in|to)\s+[“"‘']?(.+?)[”"’']?(?:\s+(?:in|op|on)\s+(?:het|de|the|dit|deze|this|alle|all|mijn|my)\s+(?:hele\s+|whole\s+|entire\s+)?(?:document|presentatie|presentation|deck|slides|dias|werkblad|sheet|bestand|file|tekst|text)|\s+(?:overal|everywhere))?/) else { return nil }
        let isWhole = said.has("overal", "everywhere", "hele", "whole", "entire", "alle", "all", "elke", "every") || said.first != "verander"
        let old = trimmed(String(match.1)), new = trimmed(String(match.2))
        guard isWhole, !old.isEmpty, old.count <= 80, new.count <= 120, Set(SpokenText.words(old)).isDisjoint(with: ["titel", "title", "tekst", "text", "zin", "alinea", "sentence", "woord", "dit", "deze", "this"]) else { return nil }
        return WorkOrder(.replace, "", [old, new])
    }

    private static let colours: [String: String] = ["rood": "red", "rode": "red", "red": "red", "blauw": "blue", "blauwe": "blue", "blue": "blue", "groen": "green", "groene": "green", "green": "green", "zwart": "black", "zwarte": "black", "black": "black", "wit": "white", "witte": "white", "white": "white",
                                                    "grijs": "gray", "grijze": "gray", "gray": "gray", "grey": "gray", "oranje": "orange", "orange": "orange", "geel": "yellow", "gele": "yellow", "yellow": "yellow", "paars": "purple", "paarse": "purple", "purple": "purple"]

    /// How the selected text or things look: size, font, colour, alignment.
    private static func looks(_ said: Said) -> WorkOrder? {
        let words = said.words
        guard words.count <= 9 else { return nil }
        if let index = words.firstIndex(where: { ["lettergrootte", "tekengrootte", "punts", "tekstgrootte"].contains($0) }) ?? (said.text.contains(/(?i)font size/) ? words.firstIndex(of: "size") : nil),
           let number = SpokenText.number(at: index + 1, in: words) ?? SpokenText.number(at: index + 2, in: words) ?? SpokenText.number(at: index - 1, in: words), (4...400).contains(number.value) { return WorkOrder(.size, String(number.value)) }
        if said.has("tekst", "letters", "text", "font", "lettertype", "letter"), said.has("maak", "make", "zet"), !said.has("titel", "alle", "elke") {
            if said.has("groter", "bigger", "larger") { return WorkOrder(.size, "up") }
            if said.has("kleiner", "smaller") { return WorkOrder(.size, "down") }
        }
        if let match = said.text.wholeMatch(of: /(?i).*?(?:lettertype|font)\s+(?:in |naar |to |op )?([A-Za-z][A-Za-z ]{2,30})/), ["zet", "maak", "verander", "gebruik", "lettertype", "font", "set", "use", "change", "make", "wijzig"].contains(said.first) {
            let name = trimmed(String(match.1))
            if !["groter", "kleiner", "bigger", "smaller", "size"].contains(name.lowercased()) { return WorkOrder(.font, "", [name]) }
        }
        let points = said.has("dit", "deze", "het", "this", "it", "tekst", "text", "die", "dat", "these")
        if ["maak", "kleur", "zet", "make", "color", "colour"].contains(said.first), points, let colour = words.lazy.compactMap({ colours[$0] }).first, words.count <= 6, !said.has("cellen", "cells") { return WorkOrder(.colour, "selection \(colour)") }
        if said.has("verdeel", "distribute") { return WorkOrder(.align, said.has("verticaal", "vertically", "vertical", "boven", "hoogte") ? "spread vertical" : "spread horizontal") }
        if said.has("uit", "uitlijnen", "align", "centreer", "center", "centre", "gecentreerd", "centreren", "uitgelijnd"), said.has("lijn", "uitlijnen", "align", "centreer", "center", "centre", "gecentreerd", "centreren", "uitgelijnd") {
            for (name, set) in [("left", ["links", "left"]), ("right", ["rechts", "right"]), ("top", ["boven", "bovenkant", "top"]), ("bottom", ["onder", "onderkant", "bottom"]), ("middle", ["verticaal", "vertically"])] where !said.set.isDisjoint(with: set) { return WorkOrder(.align, name) }
            if said.has("centreer", "center", "centre", "gecentreerd", "centreren", "midden") { return WorkOrder(.align, "center") }
            return WorkOrder(.align, "left")
        }
        return nil
    }
}
