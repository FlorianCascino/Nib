import Foundation

/// Dictated text with orders in between: "Kijk eens naar deze pagina. Plak de link. Wat
/// vind je ervan?" An order counts only where it can't be part of the text: as a sentence
/// or clause of its own.
nonisolated enum DictationScript {
    enum Piece: Equatable, Sendable {
        case text(String)
        case commands([PilotCommand])
    }

    static func pieces(_ text: String) -> [Piece] {
        var pieces: [Piece] = []
        func add(_ words: some StringProtocol) {
            let clean = words.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return }
            if case .text(let before)? = pieces.last { pieces[pieces.count - 1] = .text(before + " " + clean) } else { pieces.append(.text(clean)) }
        }
        func add(_ command: PilotCommand) {
            if case .commands(let before)? = pieces.last { pieces[pieces.count - 1] = .commands(before + [command]) } else { pieces.append(.commands([command])) }
        }
        for clause in clauses(of: text) {
            if let command = order(clause.words) { add(command); continue }
            var rest = Substring(clause.words)
            // "Hallo Tom nieuwe regel hoe gaat het"
            while let match = rest.firstMatch(of: /(?i)\b(?:nieuwe (?:regel|alinea)|new (?:line|paragraph))\b/) {
                let before = rest[..<match.range.lowerBound]
                let previous = before.split(whereSeparator: \.isWhitespace).last.map { SpokenText.normalize(String($0)) } ?? ""
                guard !linking.contains(previous), !articles.contains(previous) else {
                    add(rest[..<match.range.upperBound])
                    rest = rest[match.range.upperBound...]
                    continue
                }
                add(before)
                add(SpokenText.words(String(match.output)).last.map { ["alinea", "paragraph"].contains($0) } == true ? .edit(.newParagraph) : .edit(.newLine))
                rest = rest[match.range.upperBound...]
            }
            // "Kijk eens naar deze pagina plak de link"
            if let match = rest.firstMatch(of: /(?i)\s((?:plak|paste)\s.{3,60})$/), let command = order(String(match.1)) {
                let before = rest[..<match.range.lowerBound]
                let previous = before.split(whereSeparator: \.isWhitespace).last.map { SpokenText.normalize(String($0)) } ?? ""
                if !linking.contains(previous) {
                    add(before)
                    add(command)
                    continue
                }
            }
            add(rest + clause.sign)
        }
        return pieces
    }

    /// Words before "plak de link" or "nieuwe regel" that make it part of the sentence.
    private static let linking: Set<String> = ["en", "of", "dan", "and", "or", "then", "te", "to", "om", "je", "you", "ik", "i", "we", "eerst", "first", "moet", "must", "please", "letterlijk", "literally", "daarna"]
    private static let articles: Set<String> = ["een", "de", "elke", "iedere", "geen", "per", "op", "naar", "die", "deze", "a", "the", "every", "each", "any", "no", "this", "that", "mijn", "my", "met", "with", "volgende", "hele", "lege"]

    /// What may be said while dictating. Sending isn't: that needs the command key.
    private static func order(_ text: String) -> PilotCommand? {
        let words = SpokenText.words(text)
        guard (1...10).contains(words.count), let commands = WritingPhrase.one(words), commands.count == 1 else { return nil }
        switch commands[0] {
        case .paste(let paste):
            // "Plak dit" is a sentence as well; "plak de link" and "plak mijn klembord" say more.
            guard ["plak", "paste"].contains(words[0]), paste.kind != nil || !Set(words).isDisjoint(with: ["klembord", "clipboard", "gekopieerd", "gekopieerde", "kopieerde", "copied"]) else { return nil }
            return commands[0]
        case .edit(.newLine), .edit(.newParagraph): return words.count <= 3 ? commands[0] : nil
        case .edit(.deleteLast), .edit(.part(.delete, .sentence, _)), .edit(.part(.delete, .word, _)): return commands[0]
        default: return nil
        }
    }

    /// Cuts at the signs a recogniser puts where you pause. "3,5" and "example.com" stay whole.
    private static func clauses(of text: String) -> [(words: String, sign: String)] {
        var result: [(String, String)] = []
        var rest = Substring(text)
        while let match = rest.firstMatch(of: /[.,;:!?…]+(?=\s|$)|\n+/) {
            result.append((rest[..<match.range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines), String(match.output).trimmingCharacters(in: .newlines)))
            rest = rest[match.range.upperBound...]
        }
        let last = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        if !last.isEmpty { result.append((last, "")) }
        return result
    }
}

/// Whether a text that must be written is about something that was copied.
nonisolated enum ClipboardMention: Equatable, Sendable {
    /// "Wat ik gekopieerd heb", "plak de link erin".
    case clear
    /// "Met de link erin": only when there is a link to be had.
    case link
    case none

    init(_ request: String) {
        let words = SpokenText.words(request)
        let said = Set(words)
        if !said.isDisjoint(with: ["gekopieerd", "gekopieerde", "kopieerde", "klembord", "copied", "clipboard", "gecopieerd", "plak", "plakken", "paste"]) { self = .clear; return }
        let pointing: Set<String> = ["de", "die", "deze", "dit", "dat", "mijn", "the", "this", "that", "my", "het"]
        let hasLink = words.indices.dropFirst().contains { ["link", "linkje", "url", "webadres"].contains(words[$0]) && pointing.contains(words[$0 - 1]) }
        self = hasLink && CopiedText.link(in: request) == nil ? .link : .none
    }

    /// The link the way it was copied, also when the model left it out or changed it.
    static func text(_ written: String, with link: String) -> String {
        if written.contains(link) { return written }
        // A model that shortened it or made something up in its place.
        for mark in ["[link]", "[LINK]", "<link>", "[url]", "[URL]", "[Link]", "[jouw link]", "[de link]", "{link}"] where written.contains(mark) { return written.replacingOccurrences(of: mark, with: link) }
        return written.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n" + link
    }
}
