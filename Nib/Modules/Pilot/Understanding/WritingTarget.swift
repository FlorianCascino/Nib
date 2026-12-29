import Foundation

/// Which text an order to write is about: something new, or a piece of what you are writing.
nonisolated enum WritingTarget: Equatable, Sendable {
    /// Something new at the cursor.
    case new
    /// "Voeg toe dat …": it goes on after what is there.
    case adding
    /// What is selected, and else the whole message.
    case selection
    /// "De laatste zin", "deze alinea"
    case part(TextPart, Int)

    init(_ request: String) {
        let words = CommandParser.withoutPoliteness(SpokenText.words(request))
        let said = Set(words)
        if Self.adds(words) { self = .adding; return }
        let first = words.first ?? ""
        let creates: Set<String> = ["schrijf", "write", "maak", "make", "bedenk", "formuleer", "genereer", "verzin", "stel", "geef", "create", "draft", "generate", "compose", "give"]
        // "Schrijf een prompt dat …": "dat" points at nothing when the text is still to come.
        if creates.contains(first), words.count > 1, ["een", "a", "an", "drie", "twee", "three", "two"].contains(words[1]) { self = .new; return }
        // "Schrijf dat ik later kom", but not "schrijf dat korter".
        if ["schrijf", "write"].contains(first), words.count > 3, ["dat", "that"].contains(words[1]), !["in", "wat", "nog", "iets", "even", "netter", "korter", "langer", "opnieuw", "anders", "vriendelijker", "formeler", "a", "more", "again", "shorter", "differently"].contains(words[2]) { self = .new; return }
        if let (part, count) = Self.piece(in: words) { self = .part(part, count); return }
        if Self.changesWhatIsThere(words) { self = .selection; return }
        let pointing: Set<String> = ["dit", "dat", "deze", "hier", "hiervan", "this", "that", "it", "tekst", "text", "selectie", "selection"]
        if creates.contains(first), words.count > 1, !pointing.contains(words[1]), words[1] != "het" { self = .new; return }
        self = said.isDisjoint(with: pointing) ? .new : .selection
    }

    private static let texts: Set<String> = ["prompt", "prom", "tekst", "bericht", "berichtje", "zin", "zinnen", "alinea", "woorden", "verhaal", "stuk", "stukje", "antwoord", "reactie", "mail", "mailtje", "text", "message", "sentence", "sentences", "paragraph", "reply", "email"]
    private static let mine: Set<String> = ["mijn", "de", "het", "deze", "dit", "die", "dat", "laatste", "vorige", "hele", "alles", "my", "the", "this", "that", "last", "previous", "whole", "everything"]
    /// How a text looks, or something else than text.
    static let others: Set<String> = [
        "venster", "window", "raam", "scherm", "screen", "geluid", "volume", "sound", "muziek", "helderheid", "brightness", "tabblad", "app", "knop",
        "groter", "kleiner", "vet", "vetgedrukt", "bold", "cursief", "italic", "schuin", "onderstreept", "rood", "blauw", "groen", "zwart", "wit", "geel", "kleur", "lettertype", "font", "bigger", "smaller", "red", "blue", "green",
        "leeg", "open", "dicht", "af", "map", "folder", "bestand", "file", "grafiek", "chart", "notitie", "note", "afspraak", "agenda", "pagina", "page", "website", "artikel", "document", "presentatie",
    ]

    /// "Maak mijn prompt duidelijker", "haal de spelfouten eruit", "maak er een lijstje van":
    /// about what stands there, so the model gets it to see.
    static func changesWhatIsThere(_ words: [String]) -> Bool {
        guard let first = words.first, (2...16).contains(words.count) else { return false }
        let said = Set(words)
        guard said.isDisjoint(with: others) else { return false }
        let mistakes: Set<String> = ["spelfouten", "spelfout", "typefouten", "tikfouten", "taalfouten", "fouten", "typfouten", "typos", "typo", "spelling", "grammatica", "grammar", "mistakes", "interpunctie", "punctuation", "leestekens", "hoofdletters"]
        if ["haal", "verbeter", "corrigeer", "herstel", "fix", "correct", "check", "controleer", "remove"].contains(first), !said.isDisjoint(with: mistakes) {
            return said.isDisjoint(with: ["cel", "cell", "code", "bug", "excel"])
        }
        // "Maak er een lijstje van", "maak er drie punten van"
        if ["maak", "make"].contains(first), words.count > 3, words[1] == "er", words.last == "van" { return true }
        if first == "make", words[1] == "it", words.count > 3, words[2] == "a" { return true }
        let changing: Set<String> = ["maak", "make", "herschrijf", "rewrite", "verbeter", "improve", "vertaal", "translate", "kort", "shorten", "corrigeer", "correct", "formuleer", "rephrase", "herformuleer", "vereenvoudig", "simplify", "verkort", "zet", "schrijf"]
        guard changing.contains(first), words.count > 2 || words[1] == "alles" else { return false }
        if ["alles", "everything"].contains(words[1]) { return !["zet", "schrijf"].contains(first) || said.contains("engels") || said.contains("nederlands") }
        // "Maak mijn prompt duidelijker", "herschrijf de laatste zin"
        guard mine.contains(words[1]), let text = words.firstIndex(where: texts.contains), text <= 4, words[1..<text].allSatisfy({ mine.contains($0) || SpokenText.number([$0]) != nil }) else { return false }
        if ["zet", "schrijf"].contains(first) { return said.contains("engels") || said.contains("nederlands") || said.contains("om") || said.contains("opnieuw") }
        return ["maak", "make"].contains(first) ? words.count > text + 1 : true
    }

    /// "Voeg toe dat …", "zet er nog bij dat …", "zeg er ook bij …", "add that …"
    static func adds(_ words: [String]) -> Bool {
        guard words.count > 3, let first = words.first else { return false }
        if ["add", "mention"].contains(first), ["that", "a", "something"].contains(words[1]) { return words[1] == "that" || !Set(words.prefix(5)).isDisjoint(with: ["sentence", "line", "paragraph", "closing", "greeting"]) }
        guard ["voeg", "zet", "zeg", "schrijf", "vermeld", "meld", "noem"].contains(first) else { return false }
        let said = Set(words)
        let between: Set<String> = ["er", "hier", "nog", "ook", "even", "daar", "aan", "een", "zin", "zinnetje", "alinea", "regel", "twee", "paar", "zinnen", "afsluiting", "groet", "slotzin", "inleiding"]
        for (index, word) in words.enumerated().dropFirst() {
            if ["toe", "bij", "erbij", "erin", "onder", "eronder", "achter", "erachter"].contains(word) {
                guard index + 1 < words.count else { return !Set(words).isDisjoint(with: ["afsluiting", "groet", "slotzin", "inleiding"]) }
                return ["dat", "om", "over", "waarin", "met", "of"].contains(words[index + 1]) || (["wat", "waar"].contains(words[index + 1]) && said.isDisjoint(with: ["gekopieerd", "gekopieerde", "kopieerde"]))
            }
            // "Vermeld ook dat …", "noem ook …"
            if word == "dat", ["vermeld", "meld"].contains(first) { return true }
            guard between.contains(word) else { return false }
        }
        return false
    }

    /// What a model needs to know to go on with a text. Tried with Qwen3.5 4B: without the
    /// examples it wrote the old text out again, or said something else.
    static func addingGuidance(for request: String) -> String {
        let isDutch = SpokenLanguage.isDutch(request)
        return """
        The person is writing a text and wants one thing added to it. Give only the new sentence that says exactly what they ask, in their own voice (\(isDutch ? "ik stays ik" : "I stays I")). Never repeat or rewrite what is already there.

        """ + (isDutch ? """
        Example. Already written: Kun je de cijfers sturen?
        Request: zeg er nog bij dat ik ze maandag nodig heb
        Answer: Ik heb ze maandag nodig.
        Example. Already written: Maak een tabel van deze gegevens.
        Request: voeg toe dat de bedragen in euro's moeten
        Answer: Zet de bedragen in euro's.
        """ : """
        Example. Already written: Can you send me the figures?
        Request: add that I need them on Monday
        Answer: I need them on Monday.
        Example. Already written: Make a table of this data.
        Request: add that the amounts should be in euros
        Answer: Put the amounts in euros.
        """)
    }

    static func addingOrder(_ request: String, after before: String?) -> String {
        guard let before = before?.trimmingCharacters(in: .whitespacesAndNewlines), !before.isEmpty else { return request }
        return "\(request)\nAlready written: \(before.suffix(600))"
    }

    /// Small models write the old text out again first.
    static func onlyNew(_ text: String, after before: String?) -> String {
        guard let old = before?.trimmingCharacters(in: .whitespacesAndNewlines), old.count > 3, text.hasPrefix(old) else { return text }
        let rest = text.dropFirst(old.count).trimmingCharacters(in: .whitespacesAndNewlines)
        return rest.isEmpty ? text : rest
    }

    /// "Vat hem samen in vijf punten in het Nederlands": the last sentence again, with the
    /// addition in it. Then it takes the place of that sentence.
    static func isNewVersion(_ text: String, of sentence: String) -> Bool {
        let old = SpokenText.words(sentence), new = SpokenText.words(text)
        guard old.count >= 4, new.count > old.count else { return false }
        let shared = zip(old, new).prefix { $0 == $1 }.count
        return Double(shared) >= 0.6 * Double(old.count)
    }

    /// "De laatste zin", "de vorige twee zinnen", "deze alinea"
    private static func piece(in words: [String]) -> (TextPart, Int)? {
        let names: [String: TextPart] = ["zin": .sentence, "zinnen": .sentence, "sentence": .sentence, "sentences": .sentence, "alinea": .paragraph, "alineas": .paragraph, "paragraph": .paragraph, "paragraphs": .paragraph, "regel": .line, "regels": .line, "line": .line, "woord": .word, "word": .word]
        for (index, word) in words.enumerated() {
            guard let part = names[word], index > 0 else { continue }
            var place = index - 1
            var count = 1
            if let number = SpokenText.number([words[place]]), number > 1, place > 0 { count = number; place -= 1 }
            guard ["laatste", "vorige", "deze", "die", "last", "previous", "this", "that"].contains(words[place]), (1...20).contains(count) else { continue }
            return (part, count)
        }
        return nil
    }
}
