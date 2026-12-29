import Foundation

/// What was asked just before this, for "en stuur die ook naar Jeroen".
nonisolated struct Exchange: Equatable, Sendable {
    var asked: String
    var result: String
    /// What was done, one line each.
    var steps: [String] = []
    var document: AgentDocument?
    var date = Date.now

    /// Later than this and "die" is about something else.
    static let lifetime: TimeInterval = 300

    func isRecent(at now: Date = .now) -> Bool { now.timeIntervalSince(date) < Self.lifetime }

    /// How a model hears about it.
    var told: String {
        var lines = ["Just before this the person asked: “\(asked.prefix(300))”."]
        if !steps.isEmpty { lines.append("What was done then: " + steps.suffix(8).map { String($0.prefix(120)) }.joined(separator: "; ") + ".") }
        if !result.isEmpty { lines.append("How it ended: \(result.prefix(600))") }
        lines.append("The new task goes on from there. Do only what is new.")
        return lines.joined(separator: "\n")
    }
}

/// Sentences that only make sense after another one.
nonisolated enum FollowUp {
    static func refersBack(_ text: String) -> Bool {
        let words = SpokenText.words(text)
        guard let first = words.first, words.count <= 20 else { return false }
        if ["en", "ook", "and", "also", "nu", "dan", "then", "maar", "but"].contains(first) { return true }
        if !Set(words).isDisjoint(with: ["ook", "hetzelfde", "dezelfde", "nogmaals", "same", "also", "too", "daarvan", "daarmee", "daarover", "daarbij", "them"]) { return true }
        // "Stuur die naar Tom", "zet hem in de agenda": straight after the verb, or after a small word.
        let small: Set<String> = ["en", "naar", "in", "van", "met", "op", "voor", "aan", "to", "of", "with", "for", "and"]
        return words.indices.dropFirst().contains { index in
            switch words[index] {
            case "die", "hem", "haar", "ze", "deze", "those", "these", "it", "that": index == 1 || small.contains(words[index - 1])
            // "Zeg dat ik later kom" is no reference, "zet dat in mijn agenda" is.
            case "dat": index == 1 && words.indices.contains(2) && (small.contains(words[2]) || ["ook", "nog", "even", "als", "weer"].contains(words[2]))
            default: false
            }
        }
    }
}
