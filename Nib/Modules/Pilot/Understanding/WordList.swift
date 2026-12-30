import Foundation

/// A name or term of yours, and what the recogniser makes of it.
nonisolated struct SpokenWord: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var word: String
    var heard: [String] = []
}

/// Puts your own words back in what was heard.
nonisolated enum WordList {
    /// "Deloitte, Solaria" or a pasted list with one on each line.
    static func split(_ text: String) -> [String] {
        var seen: Set<String> = []
        return text.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isNewline })
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t“”\"•")) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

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
        "de", "het", "een", "en", "van", "op", "naar", "in", "met", "voor", "dat", "dit", "die", "mijn", "ik", "je", "jij", "jou", "jouw", "we", "wij", "ze", "zij", "hij", "hem", "haar", "hun", "ons", "onze", "u", "uw", "wat",
        "waar", "waarom", "hoe", "wie", "welke", "wanneer", "is", "zijn", "ben", "bent", "was", "waren", "heb", "hebt", "heeft", "hebben", "had", "niet", "ook", "maar", "als", "dan", "er", "om", "te", "aan", "uit", "bij", "af",
        "nog", "weer", "verder", "samen", "wel", "geen", "iets", "iemand", "niets", "alles", "altijd", "nooit", "soms", "vaak", "zet", "maak", "maakt", "maken", "zoek", "stuur", "sturen", "open", "klik", "druk", "vat", "schrijf", "schrijven",
        "kan", "kun", "kunt", "kunnen", "moet", "moeten", "mag", "wil", "willen", "wilt", "gaat", "gaan", "ga", "morgen", "vandaag", "gisteren", "door", "over", "dus", "even", "alle", "deze", "nieuwe", "nieuw", "goed", "goede",
        "naam", "jullie", "worden", "wordt", "werd", "zou", "zouden", "zal", "zullen", "eerst", "eerste", "tweede", "laatste", "volgende", "vorige", "week", "maand", "jaar", "dag", "uur", "tijd", "mensen", "graag", "bedankt",
        "hallo", "groetjes", "want", "omdat", "zodat", "terwijl", "tussen", "onder", "boven", "tegen", "zonder", "binnen", "buiten", "na", "tot", "sinds", "veel", "weinig", "meer", "minder", "meest", "beter", "best", "groot",
        "klein", "kort", "lang", "snel", "hier", "daar", "toen", "nu", "al", "zo", "heel", "erg", "echt", "misschien", "natuurlijk", "eigenlijk", "gewoon", "staat", "staan", "zit", "zitten", "komt", "komen", "kom", "doe", "doet",
        "doen", "zeg", "zegt", "zeggen", "weet", "weten", "denk", "denken", "vind", "vinden", "geef", "geven", "neem", "nemen", "laat", "laten", "zien", "kijk", "kijken", "lees", "lezen", "werk", "werkt", "werken", "gebruik",
        "gebruiken", "nodig", "zelf", "elkaar", "andere", "ander", "ding", "dingen", "stuk", "deel", "tekst", "zin", "alinea", "vraag", "antwoord", "probleem", "idee", "keer", "paar", "twee", "drie", "vier", "vijf", "zes",
        "zeven", "acht", "negen", "tien", "ja", "nee",
    ]
    private static let english: Set<String> = [
        "the", "a", "an", "and", "of", "on", "to", "in", "into", "with", "for", "that", "this", "those", "these", "my", "mine", "i", "you", "your", "he", "him", "his", "she", "her", "we", "us", "our", "they", "them", "their",
        "it", "its", "what", "why", "which", "who", "when", "where", "how", "is", "are", "was", "were", "be", "been", "being", "am", "have", "has", "had", "having", "not", "also", "but", "if", "then", "than", "there", "here",
        "at", "from", "by", "no", "yes", "still", "put", "make", "makes", "made", "making", "find", "send", "sent", "open", "click", "press", "write", "writes", "written", "can", "cant", "cannot", "could", "must", "should",
        "shall", "would", "want", "wants", "wanted", "will", "wont", "tomorrow", "today", "yesterday", "about", "so", "all", "any", "some", "every", "each", "both", "new", "good", "better", "best", "great", "name", "do", "does",
        "did", "doing", "done", "dont", "doesnt", "didnt", "isnt", "please", "show", "me", "as", "or", "because", "while", "after", "before", "during", "between", "through", "without", "within", "under", "over", "against", "im",
        "ill", "id", "ive", "youre", "youll", "well", "weve", "thats", "theres", "lets", "let", "first", "second", "last", "next", "previous", "week", "month", "year", "day", "hour", "time", "people", "thanks", "thank", "hello",
        "hi", "many", "much", "more", "most", "less", "few", "very", "really", "just", "maybe", "actually", "only", "even", "again", "always", "never", "sometimes", "often", "now", "out", "up", "down", "off", "back", "go", "goes",
        "going", "gone", "went", "come", "comes", "came", "take", "takes", "get", "gets", "got", "give", "gives", "given", "say", "says", "said", "tell", "know", "knows", "think", "thinks", "look", "looks", "see", "use", "uses",
        "used", "using", "need", "needs", "work", "works", "working", "try", "start", "stop", "keep", "help", "ask", "change", "add", "create", "build", "read", "text", "part", "thing", "things", "something", "anything",
        "nothing", "everything", "way", "page", "question", "answer", "problem", "idea", "sentence", "paragraph", "other", "another", "same", "own", "like", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
        "one",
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
