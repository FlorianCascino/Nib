import Foundation

/// What to paste, and where.
nonisolated struct PasteOrder: Equatable, Codable, Sendable {
    /// Nil: whatever is on the clipboard.
    var kind: CopiedKind?
    /// Without fonts, colours and sizes.
    var isPlain = false
    /// Said loosely ("voeg de afbeelding toe"): it may be about something that wasn't copied.
    var isLoose = false
}

/// A piece of the text around the cursor.
nonisolated enum TextPart: String, Codable, Sendable { case word, sentence, line, paragraph, all }

/// A small change to the text you are writing.
nonisolated enum TextEdit: Equatable, Codable, Sendable {
    enum Way: String, Codable, Sendable { case delete, select, copy, cut }

    case newLine, newParagraph
    case part(Way, TextPart, Int)
    /// The start or the end of a line, a paragraph or the whole text.
    case go(TextPart, toEnd: Bool)
    /// Words or lines back (minus) or on (plus).
    case move(TextPart, Int)
    /// The selected text between these.
    case wrap(String, String)
    /// What is selected, or else what was dictated last.
    case deleteLast
}

/// The small things you say while you are writing: "plak de link", "nieuwe regel", "wis de
/// laatste zin", "verstuur". They work at once, without a model. Every word must be
/// accounted for, so a sentence about something else goes on to the rest.
nonisolated enum WritingPhrase {
    /// `text` may hold more than one: "plak de link en druk op enter".
    static func parse(_ text: String) -> [PilotCommand]? {
        let parts = text.replacing(/(?i)[,.;:!?]*\s+(?:(?:en|and)(?:\s+(?:dan|daarna|then))?|daarna|then)\s+|[,.;!?]+\s+/, with: "\u{1}").split(separator: "\u{1}").map(String.init)
        if parts.count > 1, parts.count <= 6 {
            var all: [PilotCommand] = []
            for part in parts {
                let words = CommandParser.withoutPoliteness(SpokenText.words(part))
                if words.isEmpty { continue }
                guard let found = one(words) ?? CommandParser.keyboard(words).map({ [$0] }) else { return one(CommandParser.withoutPoliteness(SpokenText.words(text))) }
                all += found
            }
            return all.isEmpty ? nil : all
        }
        return one(CommandParser.withoutPoliteness(SpokenText.words(text)))
    }

    static func one(_ said: [String]) -> [PilotCommand]? {
        guard (1...18).contains(said.count), let last = said.last else { return nil }
        // "Kun je de laatste zin verwijderen": the verb at the end is the one at the front.
        let spoken = infinitives[last].map { [$0] + said.dropLast() } ?? said
        if let sign = signs[spoken.joined(separator: " ")] { return [.type(sign)] }
        if sending.contains(spoken.joined(separator: " ")) { return [.send] }
        return pageLink(spoken) ?? opening(spoken) ?? pasting(spoken) ?? breaking(spoken) ?? changing(spoken) ?? going(spoken) ?? wrapping(spoken)
    }

    private static let infinitives = [
        "verwijderen": "verwijder", "wissen": "wis", "schrappen": "schrap", "weghalen": "verwijder", "selecteren": "selecteer", "kopieren": "kopieer", "knippen": "knip", "versturen": "verstuur", "verzenden": "verzend", "sturen": "stuur", "invoegen": "voeg", "toevoegen": "voeg", "neerzetten": "zet",
    ]

    // MARK: Pasting

    /// Words that say nothing about what is meant.
    private static let small: Set<String> = [
        "de", "het", "een", "the", "a", "an", "mijn", "mn", "my", "dit", "deze", "die", "dat", "this", "that", "van", "of", "nu", "now", "maar", "eens", "even", "eventjes", "ff", "effe", "effen", "ook", "nog", "wel", "gewoon", "just",
        "ik", "i", "ive", "heb", "had", "have", "net", "zojuist", "daarnet", "zonet", "please", "graag", "alsjeblieft", "nib", "wil", "want", "to", "er", "daar", "there", "it", "hem", "m", "em", "t", "je", "you", "me", "mij", "voor", "for", "me", "kun", "kan", "can",
    ]
    private static let copied: Set<String> = ["gekopieerd", "gekopieerde", "gekopieert", "kopieerde", "kopieer", "copied", "copy", "klembord", "clipboard", "gecopieerd", "gecopieerde", "copieerde"]
    static let kinds: [String: CopiedKind] = [
        "link": .link, "linkje": .link, "links": .link, "linkt": .link, "linken": .link, "url": .link, "webadres": .link, "hyperlink": .link, "weblink": .link, "koppeling": .link,
        "mailadres": .mail, "emailadres": .mail, "email": .mail, "mailadress": .mail,
        "plaatje": .image, "afbeelding": .image, "foto": .image, "screenshot": .image, "schermafbeelding": .image, "schermfoto": .image, "image": .image, "picture": .image, "photo": .image,
        "bestand": .file, "file": .file, "bestandje": .file,
    ]
    /// The recogniser mishears a short word at the start now and then.
    private static let pasteVerbs: Set<String> = ["plak", "plakken", "plakt", "plakte", "geplakt", "paste", "insert"]
    private static let misheard: Set<String> = ["plek", "vlak", "blak", "plaque", "plack", "plag", "pak", "pakt", "klak", "past", "pace", "based"]
    private static let looseVerbs: Set<String> = ["zet", "voeg", "doe", "put", "add", "typ", "type", "drop", "stop", "gooi"]
    private static let places: Set<String> = ["hier", "here", "erin", "erbij", "neer", "in", "bij", "op", "on", "into", "toe", "tussen", "down", "at", "aan", "plek", "cursor", "place", "spot", "tekst", "text", "veld", "tekstveld", "vak", "field", "box", "prompt", "prom", "bericht", "message", "chat", "mail", "document", "erachter", "achter", "after"]

    private static func pasting(_ words: [String]) -> [PilotCommand]? {
        var rest = words
        // "op een nieuwe regel", "eronder", "aan het einde"
        var before: [PilotCommand] = [], after: [PilotCommand] = []
        func take(_ phrases: [[String]]) -> Bool {
            for phrase in phrases {
                guard rest.count > phrase.count, let start = rest.indices.first(where: { rest[$0...].starts(with: phrase) }) else { continue }
                rest.removeSubrange(start..<(start + phrase.count))
                return true
            }
            return false
        }
        if take([["op", "een", "nieuwe", "regel"], ["op", "de", "volgende", "regel"], ["on", "a", "new", "line"], ["eronder"], ["daaronder"], ["hieronder"], ["onder", "deze", "regel"], ["below"], ["underneath"]]) { before = [.edit(.newLine)] }
        if take([["helemaal", "onderaan"], ["onderaan"], ["aan", "het", "einde"], ["aan", "het", "eind"], ["at", "the", "end"], ["at", "the", "bottom"]]) { before = [.edit(.go(.all, toEnd: true)), .edit(.newLine)] }
        if take([["helemaal", "bovenaan"], ["bovenaan"], ["aan", "het", "begin"], ["at", "the", "top"], ["at", "the", "start"], ["at", "the", "beginning"]]) { before = [.edit(.go(.all, toEnd: false))]; after = [.edit(.newLine)] }
        let isPlain = take([["zonder", "opmaak"], ["als", "platte", "tekst"], ["als", "gewone", "tekst"], ["platte", "tekst"], ["without", "formatting"], ["as", "plain", "text"], ["plain"]])

        let said = Set(rest)
        let kind = rest.lazy.compactMap { kinds[$0] }.first ?? (rest.contains("adres") && !said.isDisjoint(with: ["mail", "e"]) ? .mail : nil)
        let isCopied = !said.isDisjoint(with: copied)
        let isPronoun = !said.isDisjoint(with: ["dit", "dat", "het", "hem", "m", "em", "t", "die", "deze", "this", "that", "it"])
        let first = rest.first ?? ""
        var isLoose = false
        if said.isDisjoint(with: pasteVerbs) {
            if misheard.contains(first), kind != nil || isCopied {
                rest.removeFirst()
            } else if looseVerbs.contains(first) {
                // "Voeg een link toe" is about making one; "voeg de link toe" about the one you have.
                let isPlaced = !said.isDisjoint(with: ["hier", "here", "erin", "erbij", "neer"]) || !before.isEmpty
                guard isCopied || (kind != nil && said.isDisjoint(with: ["een", "a", "an"])) || (isPronoun && isPlaced && ["zet", "put"].contains(first)) else { return nil }
                if ["typ", "type"].contains(first), !isCopied, kind != .link { return nil }
                isLoose = !isCopied && kind != .link
                rest.removeFirst()
            } else {
                return nil
            }
        }
        let known = small.union(copied).union(pasteVerbs).union(places).union(["wat", "what", "adres", "address", "e", "alles", "everything", "inhoud", "contents", "stuk", "stukje", "laatste", "last", "latest", "nieuwste", "newest", "huidige", "current", "eerder", "earlier", "straks", "item", "ding", "thing"])
        let left = rest.filter { !known.contains($0) && kinds[$0] == nil }
        guard left.isEmpty else { return nil }
        // "Plak dat adres van net", "plak wat ik eerder kopieerde": not what is there now.
        if kind == nil, !said.isDisjoint(with: ["eerder", "earlier", "straks"]) { return before + [.nib(.paste(1))] + after }
        return before + [.paste(PasteOrder(kind: kind, isPlain: isPlain, isLoose: isLoose))] + after
    }

    /// "Kopieer de link van deze pagina", "plak de link van de pagina in Safari"
    private static func pageLink(_ words: [String]) -> [PilotCommand]? {
        guard let verb = words.first, words.contains(where: { kinds[$0] == .link || $0 == "adres" || $0 == "address" }) else { return nil }
        let page: Set<String> = ["pagina", "page", "site", "website", "webpagina", "tabblad", "tab", "browser", "artikel", "article"]
        let browsers = ["safari": "Safari", "chrome": "Google Chrome", "edge": "Microsoft Edge", "arc": "Arc", "firefox": "Firefox"]
        let browser = words.lazy.compactMap { browsers[$0] }.first
        guard browser != nil || !Set(words).isDisjoint(with: page) else { return nil }
        let isCopying = ["kopieer", "copy", "pak", "get", "onthoud"].contains(verb)
        guard isCopying || pasteVerbs.contains(verb) || looseVerbs.contains(verb) else { return nil }
        // "Plak de link in de browser" is just pasting.
        if !isCopying, Set(words).isDisjoint(with: ["van", "of", "from", "uit"]) { return nil }
        let known = small.union(page).union(places).union(copied).union(["open", "staat", "heb", "uit", "from", "google", "microsoft", "huidige", "current", "waar", "where", "ben", "zit", "am", "is", "adres", "address", "which", "what", "openstaat", "nu"])
        guard words.dropFirst().allSatisfy({ known.contains($0) || kinds[$0] == .link || browsers[$0] != nil }) else { return nil }
        return [.pageLink(isCopying ? .copy : .paste, app: browser)]
    }

    /// "Open de link die ik gekopieerd heb"
    private static func opening(_ words: [String]) -> [PilotCommand]? {
        guard ["open", "ga", "go", "bezoek", "visit"].contains(words.first), !Set(words).isDisjoint(with: copied), words.contains(where: { kinds[$0] == .link || kinds[$0] == .file || $0 == "wat" || $0 == "what" }) else { return nil }
        let known = small.union(copied).union(["naar", "wat", "what", "in", "op", "adres", "browser", "laatste", "last"])
        return words.dropFirst().allSatisfy { known.contains($0) || kinds[$0] != nil } ? [.openCopied] : nil
    }

    // MARK: Sending

    private static let sending: Set<String> = [
        "verstuur", "versturen", "verstuur het", "verstuur dit", "verstuur dat", "verstuur maar", "verstuur het maar", "verstuur hem", "verstuur m", "verstuur bericht", "verstuur het bericht", "verstuur dit bericht", "verstuur de mail", "verstuur deze mail",
        "verstuur de prompt", "verstuur deze prompt", "verstuur mijn bericht", "verstuur mijn prompt", "stuur", "stuur maar", "stuur het", "stuur het maar", "stuur hem", "stuur dit", "stuur op", "stuur dit bericht", "stuur het bericht", "verzend", "verzenden", "verzend het", "verzend dit", "verzend bericht", "verzend de mail",
        "send", "send it", "send this", "send that", "send message", "send the message", "send this message", "send the prompt", "send the mail", "send the email", "submit", "submit it",
    ]

    // MARK: Lines

    private static func breaking(_ words: [String]) -> [PilotCommand]? {
        var said = words
        while let first = said.first, ["begin", "start", "maak", "ga", "naar", "een", "de", "het", "volgende", "start", "make", "a", "go", "to", "the", "voeg", "op", "on", "met", "with", "nu"].contains(first), said.count > 1 {
            // "De volgende regel" is a new line; "een volgende" alone isn't.
            if first == "volgende" { break }
            said.removeFirst()
        }
        while let last = said.last, ["beginnen", "toe", "in", "hier", "here", "eronder", "maar", "graag"].contains(last), said.count > 1 { said.removeLast() }
        // In a table "voeg een regel toe" is a row.
        if words.first == "voeg", !words.contains("hier") { return nil }
        switch said.joined(separator: " ") {
        case "nieuwe regel", "new line", "newline", "volgende regel", "regel naar beneden", "nieuwe lijn", "next line": return [.edit(.newLine)]
        case "nieuwe alinea", "new paragraph", "witregel", "lege regel", "blank line", "empty line", "nieuwe paragraaf": return [.edit(.newParagraph)]
        default: return nil
        }
    }

    // MARK: Deleting, selecting, copying

    private static let ways: [String: TextEdit.Way] = [
        "verwijder": .delete, "verwijderen": .delete, "wis": .delete, "wissen": .delete, "schrap": .delete, "haal": .delete, "gooi": .delete, "delete": .delete, "remove": .delete, "erase": .delete, "clear": .delete, "leeg": .delete, "scratch": .delete, "weg": .delete, "was": .delete,
        "selecteer": .select, "select": .select, "markeer": .select, "highlight": .select, "kopieer": .copy, "copy": .copy, "knip": .cut, "cut": .cut,
    ]
    private static let parts: [String: TextPart] = [
        "woord": .word, "woorden": .word, "word": .word, "words": .word, "zin": .sentence, "zinnen": .sentence, "sentence": .sentence, "sentences": .sentence, "regel": .line, "regels": .line, "line": .line, "lines": .line,
        "alinea": .paragraph, "alineas": .paragraph, "paragraaf": .paragraph, "paragraph": .paragraph, "paragraphs": .paragraph, "alles": .all, "everything": .all, "all": .all,
    ]

    private static func changing(_ words: [String]) -> [PilotCommand]? {
        let joined = words.joined(separator: " ")
        if lastWords.contains(joined) { return [.edit(.deleteLast)] }
        if ["maak het veld leeg", "maak dit veld leeg", "maak het vak leeg", "maak leeg", "leeg het veld", "clear the field", "begin opnieuw met schrijven"].contains(joined) { return [.edit(.part(.delete, .all, 1))] }
        guard let first = words.first, let way = ways[first] else { return nil }
        // "Was" only sounds like "wis" in front of a piece of text.
        var rest = Array(words.dropFirst())
        let whole: Set<String> = ["hele", "alle", "whole", "entire", "all", "volledige"]
        var part: TextPart?
        var count = 1
        var index = 0
        while index < rest.count {
            if let found = SpokenText.number(at: index, in: rest), !["een", "a", "one"].contains(rest[index]) {
                count = found.value
                rest.removeSubrange(index..<(index + found.count))
            } else if let found = parts[rest[index]], !(rest[index] == "all" && rest.count > index + 1) {
                part = part ?? found
                rest.remove(at: index)
            } else {
                index += 1
            }
        }
        if part == nil, !Set(rest).isDisjoint(with: whole), !Set(rest).isDisjoint(with: ["tekst", "text", "veld", "vak", "field", "bericht", "message", "prompt"]) { part = .all }
        guard let part, (1...50).contains(count) else { return nil }
        let known = small.union(whole).union(["laatste", "last", "vorige", "previous", "huidige", "current", "weg", "tekst", "text", "veld", "vak", "field", "bericht", "message", "prompt", "in", "uit", "from", "hier", "here", "away", "out"])
        guard rest.allSatisfy(known.contains) else { return nil }
        // "Verwijder een regel", "selecteer een woord": which one isn't said.
        if part != .all, rest.contains("een"), Set(rest).isDisjoint(with: ["laatste", "last"]) { return nil }
        // "Kopieer alles" is fine; "wis alle regels" is something else.
        if part != .all, rest.contains("alle") || rest.contains("all") { return nil }
        if part == .all, way == .select { return [.press(KeyPress(key: "a", modifiers: [.command]), times: 1)] }
        return [.edit(.part(way, part, count))]
    }

    private static let lastWords: Set<String> = [
        "wis dat", "wis dit", "wis het", "wis dat maar", "schrap dat", "schrap dit", "haal dat weg", "haal dit weg", "wis wat ik net zei", "verwijder wat ik net zei", "schrap wat ik net zei", "wis wat ik zei", "wis de laatste tekst", "wis de selectie", "verwijder de selectie", "wis mijn laatste tekst",
        "scratch that", "delete that", "remove that", "erase that", "delete what i just said", "delete the selection",
    ]

    // MARK: Moving the cursor

    private static func going(_ words: [String]) -> [PilotCommand]? {
        var rest = words
        let verbs: Set<String> = ["ga", "go", "spring", "jump", "zet", "put", "move", "naar", "to", "cursor", "de", "het", "the", "a", "een", "aan", "at", "helemaal", "back", "beweeg", "verplaats"]
        while let first = rest.first, verbs.contains(first), rest.count > 1, SpokenText.number(at: 0, in: rest) == nil || first == "een" && parts[rest[1]] == nil { rest.removeFirst() }
        let said = Set(rest)
        let isEnd = !said.isDisjoint(with: ["einde", "eind", "end"]), isStart = !said.isDisjoint(with: ["begin", "start", "beginning"])
        if isEnd != isStart, words.count > 1, words.count > rest.count {
            let place = rest.lazy.compactMap { parts[$0] }.first ?? .all
            let known: Set<String> = ["einde", "eind", "end", "begin", "start", "beginning", "van", "of", "de", "het", "the", "deze", "this", "tekst", "text", "bericht", "message", "prompt", "mijn", "my", "veld", "field"]
            guard rest.allSatisfy({ known.contains($0) || parts[$0] != nil }), place != .word, place != .sentence else { return nil }
            return [.edit(.go(place, toEnd: isEnd))]
        }
        // "Twee woorden terug", "een regel omhoog"
        let isBack = !Set(words).isDisjoint(with: ["back", "terug"])
        guard let number = SpokenText.number(at: 0, in: rest) ?? (rest.first == "a" || rest.first == "one" ? (1, 1) : nil), (1...50).contains(number.value), rest.count > number.count, let part = parts[rest[number.count]], part == .word || part == .line else { return nil }
        let way = rest[(number.count + 1)...].filter { !["naar", "to", "de", "the"].contains($0) }.joined(separator: " ")
        switch way {
        case "terug", "back", "links", "left", "omhoog", "up", "hoger", "boven", "naar links": return [.edit(.move(part, -number.value))]
        case "vooruit", "verder", "forward", "on", "rechts", "right", "omlaag", "down", "lager", "beneden": return [.edit(.move(part, number.value))]
        case "" where isBack: return [.edit(.move(part, -number.value))]
        default: return nil
        }
    }

    // MARK: Around the text

    private static func wrapping(_ words: [String]) -> [PilotCommand]? {
        let said = Set(words)
        guard ["zet", "put", "wrap"].contains(words.first), !said.isDisjoint(with: ["dit", "dat", "het", "deze", "die", "selectie", "this", "that", "it", "selection"]) else { return nil }
        let known: Set<String> = ["zet", "put", "wrap", "dit", "dat", "het", "deze", "die", "selectie", "this", "that", "it", "selection", "de", "the", "tekst", "text", "woord", "word", "tussen", "between", "in", "maar"]
        let left = words.filter { !known.contains($0) }.joined(separator: " ")
        switch left {
        case "aanhalingstekens", "aanhalingsteken", "quotes", "quotation marks", "quotation", "dubbele aanhalingstekens": return [.edit(.wrap("“", "”"))]
        case "haakjes", "brackets", "parentheses": return [.edit(.wrap("(", ")"))]
        case "enkele aanhalingstekens", "single quotes": return [.edit(.wrap("‘", "’"))]
        case "backticks", "code": return [.edit(.wrap("`", "`"))]
        default: return nil
        }
    }

    private static let signs: [String: String] = {
        var table: [String: String] = [:]
        for (sign, names) in [
            (".", ["punt", "period", "full stop"]), (",", ["komma", "comma"]), ("?", ["vraagteken", "question mark"]), ("!", ["uitroepteken", "exclamation mark", "exclamation point"]),
            (":", ["dubbele punt", "colon"]), (";", ["puntkomma", "semicolon"]), ("-", ["streepje", "koppelteken", "dash", "hyphen"]), ("/", ["slash", "schuine streep"]), ("@", ["apenstaartje", "at sign"]), ("#", ["hekje", "hashtag"]),
            ("“", ["aanhalingstekens openen", "open quote"]), ("”", ["aanhalingstekens sluiten", "close quote"]), (" ", ["spatie"]),
        ] {
            for name in names {
                table[name] = sign
                table["zet er een \(name) achter"] = sign
                table["zet er een \(name) neer"] = sign
                table["een \(name)"] = sign
                table["add a \(name)"] = sign
            }
        }
        return table
    }()
}
