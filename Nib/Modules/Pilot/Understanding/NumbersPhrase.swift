import Foundation

/// "Laat de nummers zien", "laat de nummers staan", "nummers weg". By the words that are in
/// it and nothing else in between, so every order of them will do.
nonisolated enum NumbersPhrase {
    static func parse(_ words: [String]) -> PilotCommand? {
        var said = Set(words)
        guard words.count <= 12, said.isSubset(of: all) else { return nil }
        // "Show the numbers on the screen"
        if let on = words.firstIndex(of: "on"), on + 1 < words.count, ["the", "my", "screen"].contains(words[on + 1]) { said.remove("on") }
        guard !said.isDisjoint(with: ["nummers", "nummertjes", "cijfers", "cijfertjes", "numbers"]) else {
            // "Laat nummer zien": one letter got lost.
            return !said.isDisjoint(with: ["nummer", "number"]) && !said.isDisjoint(with: showing) && said.isDisjoint(with: hiding.union(keeping)) ? .showNumbers : nil
        }
        let isDenied = !said.isDisjoint(with: denying)
        // "Laat de nummers niet verdwijnen"
        if !said.isDisjoint(with: hiding) { return isDenied ? .keepNumbers : .hide }
        if !said.isDisjoint(with: keeping) { return isDenied ? .hide : .keepNumbers }
        return isDenied ? .hide : .showNumbers
    }

    private static let hiding: Set<String> = ["verberg", "verbergen", "weg", "weghalen", "wegblijven", "uit", "uitzetten", "verdwijnen", "geen", "stop", "stoppen", "hide", "off", "away", "no", "disappear", "remove"]
    private static let keeping: Set<String> = [
        "staan", "houd", "hou", "houden", "vast", "vaste", "vasthouden", "aan", "aanzetten", "aanlaten", "aanhouden", "aanstaan", "altijd", "steeds", "telkens", "blijf", "blijven", "blijvend", "blijvende", "continu", "doorlopend", "permanent", "permanente", "zichtbaar", "bewaar",
        "keep", "always", "stay", "staying", "leave", "on", "visible",
    ]
    private static let showing: Set<String> = ["toon", "tonen", "zien", "show", "showing", "geef", "erbij", "neer", "display", "see", "ververs", "vernieuw", "opnieuw", "nieuwe", "bereken", "herbereken", "refresh", "new", "recalculate"]
    private static let denying: Set<String> = ["niet", "not", "dont"]
    /// "Laatste nummers zien" is what the recogniser makes of "laat de nummers zien".
    private static let rest: Set<String> = [
        "nummers", "nummertjes", "cijfers", "cijfertjes", "numbers", "nummer", "number", "de", "die", "deze", "alle", "maar", "eens", "nu", "even", "gewoon", "mij", "me", "laat", "laten", "laatste", "op", "het", "mijn", "scherm", "in", "beeld", "en", "ze", "dan", "met", "moeten", "mogen", "moet", "mag", "zet", "haal", "ik", "wil", "meer", "weer", "ook",
        "turn", "the", "all", "screen", "to", "them", "my", "do", "i", "want", "let", "again", "any",
    ]
    private static let all = hiding.union(keeping).union(showing).union(denying).union(rest)
}
