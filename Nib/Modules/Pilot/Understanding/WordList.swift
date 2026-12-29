import Foundation

/// A name or term of yours, and what the recogniser makes of it.
nonisolated struct SpokenWord: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var word: String
    var heard: [String] = []
}

/// Puts your own words back in what was heard.
nonisolated enum WordList {
    static func corrected(_ text: String, with words: [SpokenWord]) -> String {
        var result = text
        // The longest first, so "de lojte consulting" isn't broken up by "de lojte".
        let pairs = words.flatMap { word in (word.heard + [word.word]).map { (heard: $0, word: word.word) } }.filter { $0.heard.count > 1 }.sorted { $0.heard.count > $1.heard.count }
        for (heard, word) in pairs {
            let pattern = NSRegularExpression.escapedPattern(for: heard).replacingOccurrences(of: "\\ ", with: "\\s+").replacingOccurrences(of: " ", with: "\\s+")
            guard let search = try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])\(pattern)(?![\\p{L}\\p{N}])", options: [.caseInsensitive]) else { continue }
            result = search.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: NSRegularExpression.escapedTemplate(for: word))
        }
        return result
    }
}

/// "Nee, het is Deloitte, niet de lojte", "je schrijft Solaria met een S".
nonisolated struct WordCorrection: Equatable, Sendable {
    var word: String
    /// What was heard instead; nil: the word is only to be expected from now on.
    var heard: String?

    init?(_ text: String) {
        let clean = CommandParser.trimmed(text)
        func tidy(_ part: Substring) -> String { part.trimmingCharacters(in: CharacterSet(charactersIn: " “”\"'.,!")) }
        if let match = clean.firstMatch(of: /(?i)^(?:nee,?\s+)?(?:het is|ik zei|ik bedoel|ik bedoelde)\s+(.{2,40}?),?\s+(?:en\s+)?niet\s+(.{2,40})$/) ?? clean.firstMatch(of: /(?i)^(?:no,?\s+)?(?:it's|it is|i said|i mean|i meant)\s+(.{2,40}?),?\s+(?:and\s+)?not\s+(.{2,40})$/) {
            (word, heard) = (tidy(match.1), tidy(match.2))
        } else if let match = clean.firstMatch(of: /(?i)^(?:schrijf|write|spell)\s+(.{2,40}?)\s+(?:voortaan|from now on|always)?\s*(?:als|as)\s+(.{2,40})$/) {
            (word, heard) = (tidy(match.2), tidy(match.1))
        } else if let match = clean.firstMatch(of: /(?i)^(?:onthoud|leer|remember|learn)\s+(?:het woord|de naam|the word|the name)\s+(.{2,40})$/) {
            (word, heard) = (tidy(match.1), nil)
        } else { return nil }
        // Three words at most: more is a sentence and not a name.
        guard !word.isEmpty, word.split(separator: " ").count <= 3, heard.map({ $0.split(separator: " ").count <= 4 }) ?? true, word != heard else { return nil }
    }
}

/// Two recognisers heard the same, each in its own language: which one makes sense?
nonisolated enum LanguageChoice {
    private static let dutch: Set<String> = [
        "de", "het", "een", "en", "van", "op", "naar", "in", "met", "voor", "dat", "dit", "die", "mijn", "ik", "je", "jij", "we", "wij", "ze", "wat", "waar", "hoe", "is", "zijn", "was", "heb", "heeft", "niet", "ook", "maar", "als", "dan", "er", "om", "te", "aan", "uit", "bij",
        "nog", "wel", "geen", "zet", "maak", "zoek", "stuur", "open", "klik", "druk", "vat", "samen", "schrijf", "kan", "moet", "wil", "gaat", "morgen", "vandaag", "door", "over", "dus", "even", "alle", "deze", "nieuwe", "goed", "naam", "jullie", "worden", "wordt",
    ]
    private static let english: Set<String> = [
        "the", "a", "an", "and", "of", "on", "to", "in", "with", "for", "that", "this", "those", "my", "i", "you", "we", "they", "it", "what", "where", "how", "is", "are", "was", "have", "has", "not", "also", "but", "if", "then", "there", "at", "from", "by", "no", "yes",
        "still", "put", "make", "find", "send", "open", "click", "press", "write", "can", "must", "should", "want", "will", "tomorrow", "today", "about", "so", "all", "these", "new", "good", "name", "be", "do", "does", "please", "show", "me", "as", "would", "could",
    ]

    /// Everyday words of the language per word, 0…1.
    static func sense(_ text: String, isDutch: Bool) -> Double {
        let words = SpokenText.words(text)
        guard !words.isEmpty else { return 0 }
        return Double(words.count { (isDutch ? dutch : english).contains($0) }) / Double(words.count)
    }

    /// - Parameter isCommand: whether the rules know a sentence as it stands.
    static func best(_ first: String, _ second: String, firstIsDutch: Bool, isCommand: (String) -> Bool = { _ in false }) -> String {
        if second.isEmpty { return first }
        if first.isEmpty { return second }
        // A command in your own language settles it.
        if isCommand(first) { return first }
        let one = sense(first, isDutch: firstIsDutch), two = sense(second, isDutch: !firstIsDutch)
        if isCommand(second), two >= one { return second }
        // Your own language wins unless the other is clearly the one.
        return two > one + 0.2 ? second : first
    }
}

/// How much of a text that was read aloud came through.
nonisolated enum SpeechScore {
    /// Words wrong, missing or too many, against the words that were read. 0 is perfect.
    static func errors(_ heard: String, against text: String) -> (wrong: Int, of: Int) {
        let a = SpokenText.words(text), b = SpokenText.words(heard)
        guard !a.isEmpty else { return (b.count, 0) }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var corner = row[0]
            row[0] = i
            for j in b.indices {
                let cost = a[i - 1] == b[j] ? corner : min(corner, row[j], row[j + 1]) + 1
                corner = row[j + 1]
                row[j + 1] = cost
            }
        }
        return (row[b.count], a.count)
    }

    /// What to read aloud: everyday Dutch with names, numbers and English in between.
    static let dutch = [
        "Zet de afspraak met Jeroen op donderdag om half drie in mijn agenda.",
        "Kun je de pull request mergen als alle checks groen zijn?",
        "De offerte voor Philips is twaalfduizend vijfhonderd euro.",
        "Open Outlook en stuur Anna een korte reactie.",
        "We gaan volgende week live met de nieuwe homepage.",
        "Ik wil graag een overzicht van de actiepunten uit de vergadering.",
        "Klik op het tweede vinkje naast Rapport.",
        "Het budget voor het derde kwartaal is nog niet goedgekeurd.",
        "Vat deze pagina samen in vijf zinnen.",
        "Herinner me er morgenochtend aan dat ik de presentatie moet afmaken.",
    ]
    static let english = [
        "Put the meeting with Jeroen in my calendar on Thursday at half past two.",
        "Can you merge the pull request when all checks are green?",
        "The quote for Philips is twelve thousand five hundred euros.",
        "Open Outlook and send Anna a short reply.",
        "We go live with the new homepage next week.",
        "I would like an overview of the action items from the meeting.",
        "Click the second checkbox next to Report.",
        "The budget for the third quarter hasn't been approved yet.",
        "Summarise this page in five sentences.",
        "Remind me tomorrow morning that I have to finish the presentation.",
    ]
}
