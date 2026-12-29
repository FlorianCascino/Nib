import Foundation

/// "Vervang maandag door dinsdag", "verander vijf in zes", "maak van maandag dinsdag": a
/// change in the text you are writing. Spelled the way it was said, so with its capitals.
nonisolated enum ReplacePhrase {
    static func parse(_ spoken: String) -> PilotCommand? {
        let polite = /^(?i)(?:(?:en|dan|oh|oke|oké|ok|nee|nou|eh|uh|nib|please|kun je|kan je|wil je|can you|could you|even|and|then)[,]?\s+)+/
        var text = CommandParser.trimmed(spoken)
        if let match = text.prefixMatch(of: polite) { text = String(text[match.range.upperBound...]) }
        // "Kun je maandag door dinsdag vervangen": the verb at the end is the one at the front.
        if let match = text.wholeMatch(of: /(?i)(.{1,60}?)\s+(door|in|naar|met|with|to)\s+(.{1,200}?)\s+(vervangen|veranderen|wijzigen)/) { text = "vervang \(match.1) \(match.4.lowercased() == "vervangen" ? "door" : "in") \(match.3)" }
        let old: String, new: String
        var isLoose = false
        if let match = text.wholeMatch(of: /(?i)(?:vervang|replace)\s+(.{1,80}?)\s+(?:door|met|with|by)\s+(.{1,400})/) {
            (old, new) = (String(match.1), String(match.2))
        } else if let match = text.wholeMatch(of: /(?i)(?:verander|wijzig|change)\s+(.{1,40}?)\s+(?:in|naar|to|into)\s+(.{1,40})/) {
            (old, new) = (String(match.1), String(match.2))
            isLoose = true
        } else if let match = text.wholeMatch(of: /(?i)maak\s+van\s+(\S{1,30})\s+(\S{1,30})/) {
            (old, new) = (String(match.1), String(match.2))
            isLoose = true
        } else if let match = text.wholeMatch(of: /(?i)(\S{2,30})\s+moet\s+(\S{1,30})\s+(?:zijn|worden)/) {
            (old, new) = (String(match.1), String(match.2))
            isLoose = true
        } else {
            return nil
        }
        var words = SpokenText.words(old)
        guard !words.isEmpty, !SpokenText.words(new).isEmpty else { return nil }
        // "Overal", "alle keren": every one of them.
        var plainOld = old, plainNew = clean(new)
        var isAll = false
        if let match = plainOld.wholeMatch(of: /(?i)(?:overal|elke|iedere|alle|every|all)\s+(.+)/) { plainOld = String(match.1); isAll = true }
        if let match = plainOld.wholeMatch(of: /(?i)(.+)\s+(?:overal|everywhere)/) { plainOld = String(match.1); isAll = true }
        if let match = plainNew.wholeMatch(of: /(?i)(.+)\s+(?:overal|everywhere)/) { plainNew = String(match.1); isAll = true }
        words = SpokenText.words(plainOld)
        // "Het laatste woord", "de laatste zin", "dit"
        let pointing: Set<String> = ["dit", "dat", "deze", "die", "het", "this", "that", "it", "selectie", "selection"]
        let named = words.filter { !["de", "het", "the", "laatste", "last", "deze", "this", "mijn", "my", "hele"].contains($0) }
        if named.count == 1, let part = pieces[named[0]], words.count > 1 { return .edit(.replacePart(part, with: plainNew)) }
        if words.count <= 2, !words.isEmpty, words.allSatisfy({ pointing.contains($0) || ["de", "the"].contains($0) }), words != ["de"] { return .edit(.replacePart(nil, with: plainNew)) }
        // "Het woord maandag", "de naam Jan"
        if let match = plainOld.wholeMatch(of: /(?i)(?:(?:het|de|the)\s+)?(?:woord|woorden|naam|getal|word|name|number)\s+(.+)/) { plainOld = String(match.1) }
        if let match = plainNew.wholeMatch(of: /(?i)(?:(?:het|de|the)\s+)?(?:woord|woorden|word|words)\s+(.+)/) { plainNew = String(match.1) }
        plainOld = clean(plainOld)
        words = SpokenText.words(plainOld)
        let newWords = SpokenText.words(plainNew)
        guard !words.isEmpty, words.count <= 8 else { return nil }
        // "Verander de titel in …", "verander de taal naar Engels" say what, not which words.
        if isLoose {
            let vague: Set<String> = ["de", "het", "een", "die", "deze", "dit", "dat", "mijn", "er", "alles", "iets", "wat", "the", "a", "an", "my", "this", "that", "it", "everything", "ik", "je", "we", "hij", "zij", "ze"]
            guard !vague.contains(words[0]), words.count <= 4, newWords.count <= 5, !["een", "a", "an"].contains(newWords[0]) || newWords.count == 1 else { return nil }
        }
        // Something else than text.
        let things: Set<String> = ["bestand", "file", "map", "folder", "afspraak", "appointment", "meeting", "wachtwoord", "password", "achtergrond", "wallpaper"]
        guard Set(words).isDisjoint(with: things) else { return nil }
        return .edit(.replace(plainOld, with: plainNew, isAll: isAll))
    }

    private static let pieces: [String: TextPart] = ["woord": .word, "word": .word, "zin": .sentence, "sentence": .sentence, "regel": .line, "line": .line, "alinea": .paragraph, "paragraaf": .paragraph, "paragraph": .paragraph, "alles": .all, "tekst": .all, "text": .all]

    private static func clean(_ text: String) -> String { text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "“”\"'‘’,;:"))) }
}
