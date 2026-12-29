import Foundation

/// What Nib may do with a task.
nonisolated enum PilotMode: String, Codable, Sendable, CaseIterable {
    /// Presses and types.
    case act
    /// Points and explains; you press.
    case show
    /// Says what it would do, and does nothing.
    case rehearse

    var title: String {
        switch self {
        case .act: "Do it"
        case .show: "Show me"
        case .rehearse: "Rehearse"
        }
    }

    var explanation: String {
        switch self {
        case .act: "Nib presses and types for you."
        case .show: "Nib points out where to click. You press."
        case .rehearse: "Nib says what it would do, and does nothing."
        }
    }
}

/// A task in the person's own words.
nonisolated struct TaskRequest: Equatable, Codable, Sendable, Identifiable {
    var id = UUID()
    var text: String
    var mode: PilotMode = .act
    /// It asks what something says or means, so the answer is what counts.
    var isQuestion = false
    /// The file the question is about, by its path.
    var file: String?
    /// "… op de achtergrond": without taking the screen, the pointer or the keyboard. Optional,
    /// so routines from before still open.
    var background: Bool?
    var isInBackground: Bool { background == true }
    /// The app in whose document this happens, without its buttons. Optional like `background`.
    var work: WorkApp?
    var isNewDocument: Bool?

    init(text: String, mode: PilotMode = .act, isQuestion: Bool = false) {
        self.text = text
        self.mode = mode
        self.isQuestion = isQuestion
    }

    /// Reads from the sentence itself whether to do, show or answer.
    init(sentence: String, mode chosen: PilotMode = .act) {
        let (text, isAway) = Self.background(in: Self.withoutName(sentence.trimmingCharacters(in: .whitespacesAndNewlines)))
        let plain = SpokenText.normalize(text)
        func starts(_ phrases: [String]) -> Bool { phrases.contains { plain == $0 || plain.hasPrefix($0 + " ") } }
        var mode = chosen
        if chosen == .act {
            if starts(Self.showing) { mode = .show }
            if starts(Self.rehearsing) { mode = .rehearse }
        }
        let asks = starts(Self.asking) || plain.contains(/^leg .+ uit$/) || (text.hasSuffix("?") && !starts(Self.politeOrders))
        self.init(text: text, mode: mode, isQuestion: asks && mode == .act)
        if isAway, mode == .act { background = true }
    }

    /// "Zet dit in Notities op de achtergrond" → the task, and that it runs out of sight.
    static func background(in sentence: String) -> (text: String, isAway: Bool) {
        let end = /(?i)[,\s]+(?:(?:maar |en )?(?:doe (?:dat|dit|het) )?(?:op|in) de achtergrond|terwijl ik (?:verder|door)\s?(?:werk|ga|typ)|(?:but |and )?(?:do (?:it|that|this) )?in the background|while i (?:keep working|work on|go on|carry on))[.!]*$/
        let start = /(?i)^(?:(?:op|in) de achtergrond|in the background)[:,]?\s+/
        var text = sentence
        if let match = sentence.firstMatch(of: end) { text = String(sentence[..<match.range.lowerBound]) }
        else if let match = sentence.prefixMatch(of: start) { text = String(sentence[match.range.upperBound...]) }
        else { return (sentence, false) }
        // "Zet deze foto op de achtergrond" is about the picture.
        let words = SpokenText.words(text)
        if let first = words.first, ["zet", "plaats", "leg", "put", "place", "move"].contains(first), Set(words).isDisjoint(with: ["in", "naar", "to", "into"]) { return (sentence, false) }
        return words.count >= 2 ? (text, true) : (sentence, false)
    }

    /// "Vat dit bestand samen": about the document in front, all of it.
    var isAboutDocument: Bool {
        guard isQuestion, file == nil else { return false }
        let words = Set(SpokenText.words(text))
        return !words.isDisjoint(with: ["bestand", "document", "file", "pdf", "rapport", "report", "presentatie", "presentation", "contract", "offerte", "verslag", "deck", "spreadsheet"]) && !words.isDisjoint(with: ["dit", "deze", "this", "het", "de", "the"])
    }

    /// "Zoek op hoeveel inwoners Rotterdam heeft": something to do, but it is done only when
    /// the person has heard the answer.
    var wantsToKnow: Bool {
        guard mode == .act, !isQuestion else { return false }
        let words = SpokenText.words(text)
        guard let first = words.first, ["zoek", "zoeken", "kijk", "check", "controleer", "vind", "ga", "open", "find", "look", "search", "go", "see"].contains(first) else { return false }
        return !Set(words.dropFirst()).isDisjoint(with: ["hoeveel", "wanneer", "wat", "welke", "welk", "wie", "waarom", "hoelang", "hoe", "of", "when", "what", "which", "who", "why", "how", "whether", "if"])
    }

    /// One thing to do and no "if" in it, so what Nib sees for itself settles whether it is done.
    var isSimple: Bool {
        guard mode == .act, !isQuestion, !wantsToKnow else { return false }
        let words = SpokenText.words(text)
        guard words.count <= 14, Set(words).isDisjoint(with: Self.conditions) else { return false }
        // "Zet het geluid uit en de donkere modus aan": one verb, two things to do.
        guard words.count(where: ["aan", "uit", "on", "off"].contains) <= 1 else { return false }
        return words.count(where: Self.deeds.contains) <= 1
    }

    var wantsReminder: Bool {
        let words = Set(SpokenText.words(text))
        return !words.isDisjoint(with: ["herinner", "remind"]) && words.isDisjoint(with: ["agenda", "kalender", "calendar", "afspraak", "appointment"])
    }

    /// Whether the sentence can be about something with this name: "de foto van het strand" is
    /// about "foto-strand.jpg", not about "factuur-114.pdf". "Dit" and "alles" can be about anything.
    func isAbout(_ name: String) -> Bool {
        let said = SpokenText.words(text)
        guard Self.pointing.isDisjoint(with: said) else { return true }
        let parts = SpokenText.words(name.replacing(/[^\p{L}\p{N}]+/, with: " ")).filter { $0.count > 2 }
        guard !parts.isEmpty else { return true }
        return parts.contains { part in said.contains { $0 == part || ($0.count > 3 && part.count > 3 && ($0.hasPrefix(part.prefix(5)) || part.hasPrefix($0.prefix(5)))) } }
    }

    /// "Herinner me aan …", "zet het etentje in mijn agenda": something new on a day, not a change to what is there.
    var plansSomething: Bool {
        guard mode == .act, !isQuestion else { return false }
        let words = Set(SpokenText.words(text))
        let asks = !words.isDisjoint(with: ["herinner", "herinnering", "remind", "reminder", "inplannen", "schedule"])
            || (!words.isDisjoint(with: ["agenda", "kalender", "calendar"]) && !words.isDisjoint(with: ["zet", "plan", "maak", "add", "put", "create", "make"]))
        return asks && words.isDisjoint(with: ["verwijder", "verplaats", "verzet", "wijzig", "verander", "afvinken", "vink", "delete", "remove", "move", "change", "cancel", "check"])
    }

    /// What must be so before anything happens: "als alle checks groen zijn".
    var condition: String? {
        let words = SentenceWords(text)
        guard let start = words.plain.firstIndex(where: { ["als", "indien", "tenzij", "mits", "if", "unless"].contains($0) }) else { return nil }
        // "Zet hem als eerste", "sla op als pdf": no condition.
        let after = words.plain.dropFirst(start + 1)
        guard after.count >= 3 else { return nil }
        let said = words.said[start...].filter { !$0.isEmpty }
        let end = said.firstIndex { $0.hasSuffix(",") } ?? said.endIndex - 1
        return said[...min(end, said.endIndex - 1)].joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ",.!? "))
    }

    static let conditions: Set<String> = ["als", "indien", "tenzij", "mits", "alleen", "wanneer", "zodra", "totdat", "if", "unless", "only", "when", "until", "daarna", "vervolgens", "then"]
    private static let pointing: Set<String> = [
        "dit", "deze", "die", "dat", "hem", "alles", "alle", "allemaal", "ze", "eerste", "laatste", "tweede", "bovenste", "onderste", "nieuwste", "oudste",
        "this", "that", "these", "those", "it", "them", "all", "everything", "first", "last", "second", "top", "newest", "oldest",
    ]
    private static let deeds: Set<String> = [
        "zet", "zetten", "maak", "maken", "stuur", "sturen", "verstuur", "versturen", "mail", "schrijf", "schrijven", "typ", "type", "plak", "plakken", "sluit", "sluiten", "sla", "opslaan", "bewaar", "verwijder", "archiveer",
        "beantwoord", "antwoord", "meld", "vul", "invullen", "boek", "plan", "deel", "delen", "exporteer", "print", "klik", "merge", "merg", "verplaats", "hernoem", "noem", "kopieer", "download", "upload",
        "put", "make", "create", "send", "write", "paste", "close", "save", "delete", "archive", "reply", "fill", "submit", "book", "share", "export", "click", "move", "rename", "copy", "add", "set", "turn",
    ]

    private static let showing = [
        "laat zien", "laat me zien", "laat eens zien", "wijs aan", "wijs me", "waar zit", "waar staat", "waar vind ik", "waar kan ik", "waar is", "waar moet ik", "hoe kan ik",
        "hoe moet ik", "hoe zet ik", "hoe maak ik", "hoe doe ik", "hoe verander ik", "leer me", "show me", "point at", "point out", "where is", "where are", "where do i", "where can i", "how do i",
        "how can i", "how to", "teach me", "walk me through",
    ]
    private static let rehearsing = ["oefen", "rehearse", "wat zou je doen", "what would you do"]
    private static let asking = [
        "wat", "wie", "wanneer", "waarom", "welke", "welk", "hoeveel", "hoe laat", "hoe lang", "vat", "samenvatting", "geef een samenvatting", "leg uit", "leg dit uit", "lees voor", "is er", "zijn er", "staat er",
        "what", "who", "when", "why", "which", "how many", "how much", "how long", "summarize", "summarise", "explain", "read", "beschrijf", "describe", "vergelijk", "compare", "is there", "are there", "does", "tell me",
    ]
    private static let politeOrders = ["kun je", "kan je", "wil je", "zou je", "can you", "could you", "would you", "will you"]

    /// "Nib, zoek …" → "zoek …".
    static func withoutName(_ sentence: String) -> String {
        guard let match = sentence.prefixMatch(of: /(?:(?:hey|hé|he|hoi|oké|oke|ok)[\s,]+)?nib\b[\s,.:!]*/.ignoresCase()) else { return sentence }
        let rest = String(sentence[match.range.upperBound...])
        return rest.isEmpty ? sentence : rest
    }

    /// Hands-free, only a sentence that calls Nib by name may become a task.
    static func isAddressed(_ sentence: String) -> Bool { withoutName(sentence) != sentence }

    /// One task per line, as pasted or typed: bullets and numbers go.
    static func list(_ text: String, mode: PilotMode) -> [TaskRequest] {
        text.split(whereSeparator: \.isNewline).compactMap { raw in
            var line = raw.trimmingCharacters(in: .whitespaces)
            if let match = line.prefixMatch(of: /(?:[-*•]|\d+[.)]|\[[ x]?\])\s+/) { line = String(line[match.range.upperBound...]) }
            return line.isEmpty ? nil : TaskRequest(sentence: line, mode: mode)
        }
    }
}
