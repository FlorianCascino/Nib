import Foundation

/// Hands-free: from commands to text. "Dicteer" and then just talk, "dicteer hallo Tom", or
/// "nummer vijf en dicteer".
nonisolated struct DictationStart: Equatable, Sendable {
    /// What was said to do first.
    var before: String?
    /// "Dicteer in Slack"
    var place: String?
    var text = ""

    init?(_ spoken: String) {
        let words = CommandParser.withoutPoliteness(SpokenText.words(spoken))
        guard let first = words.first else { return nil }
        if Self.whole.contains(words.joined(separator: " ")) { return }
        if Self.verbs.contains(first) {
            let rest = Array(words.dropFirst())
            if Self.isHere(rest) { return }
            if ["in", "naar", "into", "to"].contains(rest[0]), rest.count <= 4 { place = rest.dropFirst().joined(separator: " ") }
            guard let match = spoken.firstMatch(of: /(?i)\b(?:dicteer|dikteer|dicteert|dictate)\b[\s,:.]*/) else { return nil }
            text = spoken[match.range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            return
        }
        guard let match = spoken.wholeMatch(of: /(?i)(.+?)(?:[,.;]\s*(?:(?:en|and)\s+)?|\s+(?:en|and)\s+|\s+(?=(?:dan|daarna|then)\s))(?:(?:dan|daarna|then)\s+)?(?:ik\s+)?(?:dicteer|dikteer|(?:ga|begin|start)\s+(?:met\s+)?dicteren|dictate|start\s+dictating)(?:\s+(?:daar|hier|daarin|there|here))?[.!]*/) else { return nil }
        before = String(match.1)
    }

    private static let verbs: Set<String> = ["dicteer", "dikteer", "dicteert", "dictate"]

    private static let whole: Set<String> = [
        "dicteer", "dikteer", "dicteert", "dicteren", "dicteermodus", "dictaat", "begin met dicteren", "begin dicteren", "begin te dicteren", "start dicteren", "start met dicteren", "start dictaat", "ga dicteren", "ik wil dicteren", "ik wil nu dicteren", "ik wil hier dicteren", "ik ga dicteren", "ik ga nu dicteren", "laat me dicteren", "laat mij dicteren", "nu dicteren", "hier dicteren",
        "typ", "typ mee", "typ wat ik zeg", "typ op wat ik zeg", "typ alles wat ik zeg", "schrijf mee", "schrijf wat ik zeg", "schrijf op wat ik zeg", "schrijf alles op wat ik zeg", "schrijf maar mee", "tekst inspreken", "ik wil tekst inspreken", "neem dictaat op", "neem een dictaat op",
        "dictate", "dictation", "dictation mode", "start dictating", "start dictation", "begin dictation", "begin dictating", "take dictation", "i want to dictate", "let me dictate", "type what i say", "write what i say", "write down what i say",
    ]

    /// "Dicteer hier", "dicteer in dit veld", "dicteer mijn prompt": about where, not a text.
    private static func isHere(_ words: [String]) -> Bool {
        if words.isEmpty { return true }
        let fields: Set<String> = ["veld", "tekstveld", "tekstvak", "vak", "invoerveld", "prompt", "promptveld", "promptvak", "chat", "bericht", "berichtveld", "mail", "tekst", "antwoord", "reactie", "document", "field", "box", "message", "text", "reply"]
        let small: Set<String> = ["hier", "daar", "nu", "maar", "even", "verder", "in", "het", "de", "dit", "deze", "die", "een", "mijn", "nieuwe", "nieuw", "de", "here", "now", "the", "this", "my", "a", "new"]
        return words.count <= 4 && words.allSatisfy { fields.contains($0) || small.contains($0) } && (fields.contains(words[words.count - 1]) || ["hier", "daar", "nu", "maar", "verder", "here", "now"].contains(words[words.count - 1]))
    }
}

/// One phrase while Nib writes down what you say, hands-free: text, unless it is one of the
/// few things that end it.
nonisolated struct DictationTurn: Equatable, Sendable {
    enum Next: Equatable, Sendable {
        case goOn
        /// Listen for commands again.
        case stop
        /// "Verstuur het", and then commands again.
        case send
        /// "Nib, klik op opslaan": done in between.
        case commands([PilotCommand])
    }

    var text = ""
    var next = Next.goOn

    init(_ spoken: String, parser: CommandParser) {
        let joined = CommandParser.withoutPoliteness(SpokenText.words(spoken)).joined(separator: " ")
        if Self.ends.contains(joined) { next = .stop; return }
        // Only as a phrase of its own: "Verstuur het" can be part of a prompt.
        if let commands = parser.parse(spoken), commands == [.send] || commands == [.stopListening] {
            next = commands == [.send] ? .send : .commands(commands)
            return
        }
        let order = TaskRequest.withoutName(spoken)
        if order != spoken, let commands = parser.parse(order), !commands.contains(where: { if case .dictate = $0 { true } else { false } }) {
            next = commands == [.send] ? .send : (commands == [.no] ? .stop : .commands(commands))
            return
        }
        if let match = spoken.wholeMatch(of: /(?i)(.*?)[\s.,;!?]*(?:\b(?:oké|oke|ok|okay|en|nu|zo)[\s,.]+)*(?:\b(?:ik ben|i'm|i am)\s+(?:nu\s+|now\s+)?)?\b(?:(?:klaar|stop) met (?:dicteren|typen)|stop dicteren|einde dictaat|einde dicteren|(?:done|stop) dictating|(?:end|stop) dictation)[\s.!]*/) {
            let before = String(match.1)
            // The sign that closed the sentence belongs to it.
            let sign = spoken[match.1.endIndex...].prefix { ".!?".contains($0) }
            text = before.trimmingCharacters(in: .whitespacesAndNewlines) + (before.isEmpty ? "" : String(sign))
            next = .stop
            return
        }
        text = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let ends: Set<String> = [
        "klaar", "stop", "stop maar", "klaar ermee", "ik ben klaar", "klaar met schrijven", "stop met schrijven", "weer opdrachten", "terug naar opdrachten", "nu weer opdrachten", "opdrachten",
        "done", "im done", "i am done", "back to commands", "commands",
    ]
}
