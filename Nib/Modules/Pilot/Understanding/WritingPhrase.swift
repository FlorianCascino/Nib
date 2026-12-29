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
    /// In front of or after words that are in the text.
    case goBeside(String, isAfter: Bool)
    /// The same for the first, second … sentence or paragraph; 0 is the last one.
    case goBesidePart(TextPart, Int, isAfter: Bool)
    /// Words or lines back (minus) or on (plus).
    case move(TextPart, Int)
    /// The selected text between these.
    case wrap(String, String)
    /// What is selected, or else what was dictated last.
    case deleteLast
    /// "Haal de link weg"
    case removeLink
    /// "Vervang maandag door dinsdag": the last one before the cursor, or all of them.
    case replace(String, with: String, isAll: Bool)
    /// "Vervang de laatste zin door …"; nil is what is selected.
    case replacePart(TextPart?, with: String)
    /// Capitals or small letters, for a piece or for what is selected.
    case letters(Letters, TextPart?)

    enum Letters: String, Codable, Sendable { case upper, lower, capital }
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
                if words.isEmpty || fillers.contains(words.joined(separator: " ")) { continue }
                if let found = whole(part) { add(found, to: &all, said: words) } else if let key = CommandParser.keyboard(words) { all.append(key) } else { return whole(text) }
            }
            return all.isEmpty ? nil : all
        }
        return whole(text)
    }

    /// "Pak de link die ik gekopieerd heb en zet hem hier neer" is one link, not two.
    private static func add(_ found: [PilotCommand], to all: inout [PilotCommand], said words: [String]) {
        guard case .paste(let first)? = all.last, first.kind != nil,
              let place = found.firstIndex(where: { if case .paste(let second) = $0 { second.kind == nil } else { false } }), case .paste(let second) = found[place],
              !Set(words).isDisjoint(with: ["hem", "m", "em", "die", "deze", "dat", "het", "t", "it", "that"]), Set(words).isDisjoint(with: ["nog", "opnieuw", "weer", "again", "more"]) else {
            all += found
            return
        }
        all.removeLast()
        all += found[..<place] + [.paste(PasteOrder(kind: first.kind, isPlain: first.isPlain || second.isPlain))] + found[(place + 1)...]
    }

    private static func whole(_ text: String) -> [PilotCommand]? {
        if let change = ReplacePhrase.parse(text) { return [change] }
        var words = CommandParser.withoutPoliteness(SpokenText.words(text))
        // "Ja plak de link", without the comma.
        while let first = words.first, words.count > 1, fillers.contains(first) || first == "nee", pasteVerbs.contains(words[1]) || fillers.contains(words[1]) { words.removeFirst() }
        return one(CommandParser.withoutPoliteness(words))
    }

    /// "Klaar, versturen"
    private static let fillers: Set<String> = ["klaar", "zo", "oke", "ok", "okay", "goed", "prima", "top", "mooi", "nou", "ja", "done", "good", "right", "great", "alright"]

    static func one(_ said: [String]) -> [PilotCommand]? {
        guard (1...18).contains(said.count), let last = said.last else { return nil }
        // "Kun je de laatste zin verwijderen": the verb at the end is the one at the front.
        let spoken = infinitives[last].map { [$0] + said.dropLast() } ?? said
        if let sign = signs[spoken.joined(separator: " ")] { return [.type(sign)] }
        if sending.contains(spoken.joined(separator: " ")) { return [.send] }
        if let link = pageLink(spoken) ?? opening(spoken) ?? several(spoken) ?? pasting(spoken) { return link }
        if let change = breaking(spoken) ?? changing(spoken) ?? letters(spoken) ?? styling(spoken) { return change }
        return goingBeside(spoken) ?? going(spoken) ?? wrapping(spoken)
    }

    private static let infinitives = [
        "verwijderen": "verwijder", "wissen": "wis", "schrappen": "schrap", "weghalen": "verwijder", "selecteren": "selecteer", "kopieren": "kopieer", "knippen": "knip", "versturen": "verstuur", "verzenden": "verzend", "sturen": "stuur", "invoegen": "voeg", "toevoegen": "voeg", "neerzetten": "zet",
    ]

    // MARK: Pasting

    /// Words that say nothing about what is meant.
    private static let small: Set<String> = [
        "de", "het", "een", "the", "a", "an", "mijn", "mn", "my", "dit", "deze", "die", "dat", "this", "that", "van", "of", "nu", "now", "maar", "eens", "even", "eventjes", "ff", "effe", "effen", "ook", "nog", "wel", "gewoon", "just",
        "ik", "i", "ive", "heb", "had", "have", "net", "zojuist", "daarnet", "zonet", "please", "graag", "alsjeblieft", "nib", "wil", "want", "to", "er", "daar", "there", "it", "hem", "m", "em", "t", "je", "you", "me", "mij", "voor", "for", "me", "kun", "kan", "can", "kunnen", "mag", "zou", "could", "would", "dan", "then",
    ]
    private static let copied: Set<String> = ["gekopieerd", "gekopieerde", "gekopieert", "kopieerde", "kopieer", "copied", "copy", "klembord", "clipboard", "gecopieerd", "gecopieerde", "copieerde"]
    static let kinds: [String: CopiedKind] = [
        "link": .link, "linkje": .link, "links": .link, "linkt": .link, "linken": .link, "url": .link, "webadres": .link, "hyperlink": .link, "weblink": .link, "koppeling": .link,
        "mailadres": .mail, "emailadres": .mail, "email": .mail, "mailadress": .mail,
        "plaatje": .image, "afbeelding": .image, "foto": .image, "screenshot": .image, "schermafbeelding": .image, "schermfoto": .image, "image": .image, "picture": .image, "photo": .image,
        "bestand": .file, "file": .file, "bestandje": .file,
    ]
    /// The recogniser mishears a short word at the start now and then.
    private static let pasteVerbs: Set<String> = ["plak", "plakken", "plakt", "plakte", "geplakt", "paste", "insert", "plaats", "plaatsen", "place"]
    private static let misheard: Set<String> = ["plek", "vlak", "blak", "flak", "lak", "plakje", "plaque", "plack", "plag", "pak", "pakt", "klak", "past", "pace", "based"]
    private static let looseVerbs: Set<String> = ["zet", "voeg", "doe", "put", "add", "typ", "type", "drop", "stop", "gooi", "knal", "mik", "smijt", "prop"]
    /// What the recogniser makes of "link" now and then.
    private static let misheardLink: Set<String> = ["ling", "lint", "linc", "linck", "lin", "linkie"]
    /// "De link die ik gekopieerd heb", "hier de link": the verb goes without saying.
    private static let verbless: Set<String> = ["de", "het", "die", "dat", "mijn", "hier", "the", "my", "here", "gekopieerde", "copied", "gebruik", "use", "neem", "pak", "link", "linkje", "mag", "moet"]
    private static let places: Set<String> = ["hier", "here", "erin", "erbij", "neer", "in", "bij", "op", "on", "into", "toe", "tussen", "down", "at", "aan", "plek", "cursor", "place", "spot", "tekst", "text", "veld", "tekstveld", "vak", "field", "box", "prompt", "prom", "bericht", "message", "chat", "mail", "document", "erachter", "achter", "after", "hierachter", "daarachter", "hierna", "tekstvak", "tekstvlak", "invoerveld", "invulveld", "berichtveld", "chatveld"]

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
        // "Tussen haakjes": the signs go around it.
        var signs: (String, String)?
        if take([["tussen", "haakjes"], ["in", "brackets"], ["between", "brackets"], ["in", "parentheses"]]) { signs = ("(", ")") }
        if take([["tussen", "aanhalingstekens"], ["in", "quotes"], ["between", "quotes"]]) { signs = ("“", "”") }
        if take([["op", "een", "nieuwe", "regel"], ["op", "de", "volgende", "regel"], ["on", "a", "new", "line"], ["hier", "onder"], ["daar", "onder"], ["er", "onder"], ["eronder"], ["daaronder"], ["hieronder"], ["onder", "deze", "regel"], ["onder", "de", "laatste", "zin"], ["below"], ["underneath"]]) { before = [.edit(.newLine)] }
        if take([["helemaal", "onderaan"], ["onderaan"], ["onder", "de", "tekst"], ["onder", "mijn", "tekst"], ["onder", "de", "prompt"], ["onder", "mijn", "prompt"], ["onder", "het", "bericht"], ["onder", "mijn", "bericht"], ["aan", "het", "einde"], ["aan", "het", "eind"], ["at", "the", "end"], ["at", "the", "bottom"]]) { before = [.edit(.go(.all, toEnd: true)), .edit(.newLine)] }
        if take([["achter", "de", "laatste", "zin"], ["achter", "de", "tekst"], ["achter", "mijn", "tekst"], ["achter", "de", "prompt"], ["achter", "mijn", "prompt"], ["achteraan"], ["after", "the", "text"], ["after", "the", "last", "sentence"]]) { before = [.edit(.go(.all, toEnd: true))] }
        if take([["helemaal", "bovenaan"], ["bovenaan"], ["boven", "de", "tekst"], ["boven", "mijn", "tekst"], ["boven", "de", "prompt"], ["aan", "het", "begin"], ["at", "the", "top"], ["at", "the", "start"], ["at", "the", "beginning"]]) { before = [.edit(.go(.all, toEnd: false))]; after = [.edit(.newLine)] }
        // "Achter het woord pagina", "na de eerste zin"
        if before.isEmpty, let beside = beside(&rest) { before = [.edit(beside)] }
        let isPlain = take([["zonder", "opmaak"], ["als", "platte", "tekst"], ["als", "gewone", "tekst"], ["platte", "tekst"], ["without", "formatting"], ["as", "plain", "text"], ["plain"]])

        if let first = rest.first, pasteVerbs.contains(first), !rest.contains(where: { kinds[$0] != nil }), let index = rest.firstIndex(where: misheardLink.contains) { rest[index] = "link" }
        let said = Set(rest)
        let kind = rest.lazy.compactMap { kinds[$0] }.first ?? (rest.contains("adres") && !said.isDisjoint(with: ["mail", "e"]) ? .mail : nil)
        let isCopied = !said.isDisjoint(with: copied)
        let isPronoun = !said.isDisjoint(with: ["dit", "dat", "het", "hem", "m", "em", "t", "die", "deze", "this", "that", "it"])
        let first = rest.first ?? ""
        var isLoose = false
        // "Hier moet de link komen", "mag de link hier in"
        let isComing = !said.isDisjoint(with: ["hier", "here"]) && !said.isDisjoint(with: ["komt", "moet", "mag", "goes"])
        if ["mag", "moet"].contains(first), !isComing { return nil }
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
            } else if verbless.contains(first), kind != nil || (isCopied && ["gebruik", "use", "neem", "pak"].contains(first)), isCopied || (kind == .link && rest.count <= (first == "neem" ? 4 : isComing ? 6 : 3) && first != "gebruik" && first != "use") {
                // "De link" alone may be one on the screen.
                isLoose = !isCopied && !["hier", "here", "neem"].contains(first) && said.isDisjoint(with: ["erin", "erbij"])
                rest.removeAll { ["gebruik", "use", "neem", "pak"].contains($0) }
            } else {
                return nil
            }
        }
        let known = small.union(copied).union(pasteVerbs).union(places).union(["wat", "what", "adres", "address", "e", "alles", "everything", "inhoud", "contents", "stuk", "stukje", "laatste", "last", "latest", "nieuwste", "newest", "huidige", "current", "eerder", "earlier", "straks", "item", "ding", "thing", "staat", "zit", "is", "whats", "keer", "weer", "opnieuw", "again", "once", "more", "over"])
            .union(isComing ? ["komt", "komen", "moet", "goes", "staan"] : []).union(kind == .image ? ["gemaakt", "maakte", "genomen", "taken", "took", "made"] : [])
        let left = rest.filter { !known.contains($0) && kinds[$0] == nil }
        if let signs {
            before.append(.type(signs.0))
            after.insert(.type(signs.1), at: 0)
        }
        // "Plak de link van Figma", "plak de link naar het rapport": the one that has it in it.
        let linking: Set<String> = ["van", "over", "naar", "uit", "of", "from", "about", "to", "met", "with"]
        let about = left.filter { !linking.contains($0) }
        let others: Set<String> = ["pagina", "page", "browser", "tabblad", "tab", "site", "website", "volgende", "next", "eerste", "first", "tweede", "second"]
        if let kind, (1...3).contains(about.count), others.isDisjoint(with: about), let start = rest.firstIndex(of: about[0]), rest[..<start].contains(where: linking.contains) {
            return before + [.nib(.pasteAbout(about, kind))] + after
        }
        // "Plak de Figma link"
        if kind == .link, before.isEmpty, (1...2).contains(left.count), others.isDisjoint(with: left), !said.isDisjoint(with: pasteVerbs), let noun = rest.firstIndex(where: { kinds[$0] == .link }), noun >= left.count, Array(rest[(noun - left.count)..<noun]) == left,
           Set(left).isDisjoint(with: ["korte", "lange", "juiste", "goede", "andere", "oude", "hele", "short", "long", "right", "other", "old", "whole", "nieuwe", "new"]) {
            return [.nib(.pasteAbout(left, kind))] + after
        }
        // "Plak de url van de website die ik gekopieerd heb": a copy, not the page that is open.
        guard left.isEmpty || (kind == .link && isCopied && left.allSatisfy { linking.contains($0) || ["pagina", "page", "site", "website", "webpagina", "artikel", "article"].contains($0) }) else { return nil }
        // "Plak dat adres van net", "plak wat ik eerder kopieerde": not what is there now.
        if kind == nil, !said.isDisjoint(with: ["eerder", "earlier", "straks"]) { return before + [.nib(.paste(1))] + after }
        return before + [.paste(PasteOrder(kind: kind, isPlain: isPlain, isLoose: isLoose))] + after
    }

    /// "Plak de laatste drie links", "plak de vorige link", "plak alle links"
    private static func several(_ words: [String]) -> [PilotCommand]? {
        guard let first = words.first, pasteVerbs.contains(first), words.count > 1 else { return nil }
        var rest = Array(words.dropFirst())
        var count = 1, skip = 0
        if let index = rest.firstIndex(where: { ["vorige", "previous", "voorlaatste"].contains($0) }) { rest.remove(at: index); skip = 1 }
        for (place, names) in [["tweede", "second"], ["derde", "third"], ["vierde", "fourth"]].enumerated() {
            if skip == 0, let index = rest.firstIndex(where: names.contains) { rest.remove(at: index); skip = place + 1 }
        }
        if skip == 0 {
            if let index = rest.firstIndex(where: { ["alle", "all"].contains($0) }) { rest.remove(at: index); count = 0 }
            else if let index = rest.indices.first(where: { !["een", "a", "one", "n"].contains(rest[$0]) && SpokenText.number(at: $0, in: rest) != nil }), let number = SpokenText.number(at: index, in: rest), (2...20).contains(number.value) {
                rest.removeSubrange(index..<(index + number.count))
                count = number.value
            }
        }
        guard skip > 0 || count != 1 else { return nil }
        let kind = rest.lazy.compactMap { kinds[$0] }.first ?? (rest.contains { ["links", "linkjes"].contains($0) } ? .link : rest.contains("mailadressen") ? .mail : nil)
        let things: Set<String> = ["dingen", "items", "teksten", "stukken", "stukjes", "things", "texts", "linkjes", "mailadressen", "urls"]
        // "Plak de vorige" and "plak de tweede" without a kind are known already.
        guard kind == .link || kind == .mail || (count > 1 && !Set(rest).isDisjoint(with: things)) else { return nil }
        let known = small.union(copied).union(things).union(places).union(["laatste", "last", "latest", "ervoor", "before"])
        guard rest.allSatisfy({ known.contains($0) || kinds[$0] != nil }) else { return nil }
        return [.nib(.pasteSeveral(kind, skip: skip, count: count))]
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
        // "Plak de link in de browser" is just pasting, and so is what you copied already.
        if !isCopying, !Set(words).isDisjoint(with: ["gekopieerd", "gekopieerde", "gekopieert", "kopieerde", "copied"]) { return nil }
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
        while let last = said.last, ["beginnen", "toe", "in", "hier", "here", "eronder", "maar", "graag", "ertussen", "tussen", "between", "overslaan"].contains(last), said.count > 1 { said.removeLast() }
        if ["sla een regel over", "sla regel over", "sla een regeltje over", "skip a line", "regel overslaan", "een regel overslaan", "laat een regel open", "laat een regel vrij"].contains(words.joined(separator: " ")) { return [.edit(.newParagraph)] }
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

    private static func changing(_ spoken: [String]) -> [PilotCommand]? {
        // "De laatste zin mag weg", "laatste woord weg"
        var words = spoken
        if words.last == "weg", let first = words.first, ways[first] == nil, words.contains(where: { parts[$0] != nil }) {
            words = ["wis"] + words.dropLast().filter { !["mag", "mogen", "kan", "kunnen", "moet", "moeten", "laat"].contains($0) }
        }
        let joined = words.joined(separator: " ")
        if lastWords.contains(joined) { return [.edit(.deleteLast)] }
        // "Haal de link weg": out of the text you are writing, or else it is a task.
        if let way = words.first, ["haal", "verwijder", "wis", "schrap", "delete", "remove"].contains(way), words.contains(where: { ["link", "linkje", "url"].contains($0) }), words.dropFirst().allSatisfy({ ["de", "die", "het", "dat", "laatste", "the", "that", "last", "link", "linkje", "url", "weg", "eruit", "uit", "tekst", "mijn", "prompt", "bericht", "weer", "maar"].contains($0) }) { return [.edit(.removeLink)] }
        if ["maak het veld leeg", "maak dit veld leeg", "maak het vak leeg", "maak leeg", "leeg het veld", "clear the field", "begin opnieuw met schrijven"].contains(joined) { return [.edit(.part(.delete, .all, 1))] }
        guard let first = words.first, let way = ways[first] else { return nil }
        // "Was" only sounds like "wis" in front of a piece of text.
        var rest = Array(words.dropFirst())
        let whole: Set<String> = ["hele", "alle", "whole", "entire", "all", "volledige"]
        let texts: Set<String> = ["tekst", "text", "bericht", "message", "prompt", "prom"]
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
        // "Kopieer mijn prompt", "wis mijn tekst": what you are writing.
        if part == nil, way == .copy || ["wis", "leeg", "clear"].contains(first), !Set(rest).isDisjoint(with: ["mijn", "my"]), !Set(rest).isDisjoint(with: texts) { part = .all }
        guard let part, (1...50).contains(count) else { return nil }
        let known = small.union(whole).union(["laatste", "last", "vorige", "previous", "huidige", "current", "weg", "tekst", "text", "veld", "vak", "field", "bericht", "message", "prompt", "prom", "in", "uit", "from", "hier", "here", "away", "out"])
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

    /// "Alles in hoofdletters", "zet de laatste zin in kleine letters", "het laatste woord met
    /// een hoofdletter"
    private static func letters(_ words: [String]) -> [PilotCommand]? {
        let said = Set(words)
        let how: TextEdit.Letters
        if !said.isDisjoint(with: ["hoofdletters", "kapitalen", "uppercase", "capitals"]) { how = .upper }
        else if said.contains("kleine") && said.contains("letters") || !said.isDisjoint(with: ["lowercase"]) { how = .lower }
        else if !said.isDisjoint(with: ["hoofdletter", "capital"]) { how = .capital }
        else { return nil }
        let names: Set<String> = ["hoofdletters", "kapitalen", "uppercase", "capitals", "kleine", "letters", "letter", "lowercase", "hoofdletter", "capital"]
        let rest = words.filter { !names.contains($0) }
        let part = rest.lazy.compactMap { parts[$0] }.first
        let texts: Set<String> = ["tekst", "text", "bericht", "message", "prompt", "selectie", "selection"]
        let known = small.union(texts).union(["zet", "put", "maak", "make", "in", "met", "with", "laatste", "last", "hele", "whole", "beginnen", "begin", "laat", "schrijf", "write", "doe", "om", "naar"])
        guard rest.allSatisfy({ known.contains($0) || parts[$0] != nil }), rest.count <= 9 else { return nil }
        // "Met een hoofdletter" says which word: the last one, unless something is selected.
        let isMine = said.contains("mijn") || said.contains("my") || said.contains("hele") || said.contains("whole")
        return [.edit(.letters(how, part ?? (isMine && !said.isDisjoint(with: texts) ? .all : nil)))]
    }

    /// "Maak de laatste zin vet": that piece selected, and then the key for it.
    private static func styling(_ words: [String]) -> [PilotCommand]? {
        let keys = ["vet": "b", "vetgedrukt": "b", "bold": "b", "cursief": "i", "schuin": "i", "italic": "i", "onderstreept": "u", "underlined": "u"]
        guard ["maak", "make", "zet", "put"].contains(words.first), let style = words.lazy.compactMap({ keys[$0] }).first, words.count <= 9 else { return nil }
        let rest = words.dropFirst().filter { keys[$0] == nil }
        let press = PilotCommand.press(KeyPress(key: style, modifiers: [.command]), times: 1)
        var count = 1
        var part: TextPart?
        for word in rest {
            if let found = parts[word] { part = part ?? found } else if let number = SpokenText.number([word]), word != "een" { count = number }
            else if !small.union(["laatste", "last", "in", "tekst", "text", "selectie", "selection", "hele", "whole"]).contains(word) { return nil }
        }
        guard let part else { return [press] }
        if part == .all { return [.press(KeyPress(key: "a", modifiers: [.command]), times: 1), press] }
        // "Maak een zin vet": which one isn't said.
        guard !rest.contains("een"), (1...20).contains(count) else { return nil }
        return [.edit(.part(.select, part, count)), press]
    }

    // MARK: Moving the cursor

    /// "Achter het woord pagina", "voor de tweede alinea": taken out of the words around it.
    private static func beside(_ words: inout [String]) -> TextEdit? {
        let order = ["eerste": 1, "first": 1, "tweede": 2, "second": 2, "derde": 3, "third": 3, "vierde": 4, "fourth": 4, "vijfde": 5, "fifth": 5, "laatste": 0, "last": 0]
        for index in words.indices {
            let isAfter = ["achter", "na", "after"].contains(words[index])
            guard isAfter || ["voor", "before"].contains(words[index]), ["het", "de", "the"].contains(words[safe: index + 1]) else { continue }
            if ["woord", "woorden", "word", "words"].contains(words[safe: index + 2]), index + 3 < words.count {
                // Up to "de link" when that comes after it: "zet achter het woord pagina de link".
                var end = index + 3
                while end < words.count, !["de", "het", "die", "the", "that", "neer", "die"].contains(words[end]) { end += 1 }
                guard end > index + 3, end - index <= 7 else { return nil }
                let text = words[(index + 3)..<end].joined(separator: " ")
                words.removeSubrange(index..<end)
                return .goBeside(text, isAfter: isAfter)
            }
            if let number = words[safe: index + 2].flatMap({ order[$0] }), let part = words[safe: index + 3].flatMap({ parts[$0] }), part == .sentence || part == .paragraph {
                words.removeSubrange(index...(index + 3))
                return .goBesidePart(part, number, isAfter: isAfter)
            }
        }
        return nil
    }

    /// "Zet de cursor achter het woord pagina", "ga naar het woord pagina"
    private static func goingBeside(_ words: [String]) -> [PilotCommand]? {
        guard ["ga", "go", "spring", "jump", "zet", "put", "move", "verplaats", "beweeg"].contains(words.first) else { return nil }
        var rest = words
        if let place = beside(&rest) { return rest.allSatisfy({ ["ga", "go", "spring", "jump", "zet", "put", "move", "verplaats", "beweeg", "de", "the", "mijn", "my", "cursor", "staan", "naar", "to"].contains($0) }) ? [.edit(place)] : nil }
        if ["ga", "go", "spring", "jump"].contains(words[0]), words.count > 4, ["naar", "to"].contains(words[1]), ["het", "the"].contains(words[2]), ["woord", "word"].contains(words[3]) { return [.edit(.goBeside(words[4...].joined(separator: " "), isAfter: true))] }
        return nil
    }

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

    /// "Typ dubbele punt" is the sign, not the words.
    static func sign(_ name: String) -> String? { signs[SpokenText.words(name).joined(separator: " ")] }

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
