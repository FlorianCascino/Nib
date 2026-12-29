import Foundation

/// Sentences about Pilot itself: keeping a routine, remembering something, doing it again.
nonisolated enum PilotPhrase: Equatable, Sendable {
    /// "Bewaar dit als weekrapport".
    case keepRoutine(String)
    /// "Doe weekrapport", "weekrapport voor Shell".
    case runRoutine(UUID, RoutineName.Match)
    /// "Het is Deloitte, niet de lojte."
    case learn(WordCorrection)
    /// "Onthoud dat ik met de trein reis", "onthoud voor Teams: groet met hoi".
    case remember(String, app: String?)
    /// "Doe dat nog een keer".
    case again
    /// "Wat heb je onthouden?"
    case showNotes
    /// "Draai de laatste taak terug".
    case undoTask

    init?(_ sentence: String, routines: [Routine] = [], apps: [String] = []) {
        let text = TaskRequest.withoutName(sentence.trimmingCharacters(in: .whitespacesAndNewlines))
        let plain = SpokenText.normalize(text)
        guard !plain.isEmpty else { return nil }
        if Self.repeats.contains(plain) { self = .again; return }
        if Self.asksNotes.contains(plain) { self = .showNotes; return }
        if plain.contains(/^(?:draai|maak|zet|undo|revert|take back)\b.*\b(?:laatste|vorige|last|previous|die|that)\b.*\b(?:taak|task|opdracht)\b/) && plain.contains(/\b(?:terug|ongedaan|undo|revert|back)\b/) || ["draai dat terug", "draai dit terug", "draai het terug", "roll that back"].contains(plain) {
            self = .undoTask
            return
        }

        if let correction = WordCorrection(text) { self = .learn(correction); return }
        // "Bewaar dit als weekrapport waarbij Philips wisselt"
        if let match = text.firstMatch(of: /(?i)^(?:bewaar|onthoud|save|keep|remember)\s+(?:dit|dat|deze taak|die taak|this|that|it|this task)\s+(?:als|as)\s+(.+?),?\s+(?:waarbij|en|where|and)\s+(.{2,40}?)\s+(?:wisselt|verandert|anders is|changes|varies|differs)$/) {
            let name = String(match.1).trimmingCharacters(in: CharacterSet(charactersIn: " “”\"'")), value = String(match.2)
            let place = name.range(of: value, options: .caseInsensitive)
            self = .keepRoutine(place.map { name.replacingCharacters(in: $0, with: "{\(value)}") } ?? "\(name) {\(value)}")
            return
        }
        if let match = text.firstMatch(of: /(?i)^(?:bewaar|onthoud|sla|save|keep|remember)\s+(?:dit|dat|deze taak|die taak|this|that|it|this task)\s+(?:op\s+)?(?:als|as)\s+(?:routine\s+)?[“"']?(.+?)[”"'.!]*$/) {
            self = .keepRoutine(String(match.1))
            return
        }
        if let match = text.firstMatch(of: /(?i)^(?:onthoud|remember)\s+(?:voor|for|in|bij)\s+([^:,]{2,30})[:,]\s*(.{3,})$/) {
            let app = AppName.match(String(match.1), in: apps) ?? String(match.1).trimmingCharacters(in: .whitespaces)
            self = .remember(Self.sentence(String(match.2)), app: app)
            return
        }
        if let match = text.firstMatch(of: /(?i)^(?:onthoud|remember)(?:\s+(?:dat|that))?[:,]?\s+(.{5,})$/) {
            self = .remember(Self.sentence(String(match.1)), app: nil)
            return
        }
        // The name alone is enough, with or without "doe" in front.
        let short = text.replacing(/(?i)^(?:doe|draai|start|voer|run|do|play)\s+(?:de |the )?(?:routine )?/, with: "").replacing(/(?i)\s+(?:uit|routine)[.!]*$/, with: "")
        for routine in routines {
            let name = RoutineName(routine.name)
            for sentence in [short, text] {
                let match = name.match(sentence)
                if match != .no { self = .runRoutine(routine.id, match); return }
            }
        }
        return nil
    }

    private static func sentence(_ text: String) -> String {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.prefix(1).uppercased() + clean.dropFirst()
    }

    private static let repeats: Set<String> = ["doe dat nog een keer", "doe dat nog eens", "nog een keer", "nog eens", "doe het nog een keer", "herhaal dat", "opnieuw", "doe het opnieuw", "probeer het opnieuw", "probeer het nog eens", "try again", "do that again", "again", "do it again", "repeat that"]
    private static let asksNotes: Set<String> = ["wat heb je onthouden", "wat onthoud je", "what do you remember", "what did you remember"]
}
