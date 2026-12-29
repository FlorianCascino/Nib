import Foundation

/// Sentences about what waits for you in Nib: alerts, and decisions in Project Office.
nonisolated enum SectionPhrase {
    private static let small: Set<String> = [
        "de", "het", "een", "the", "a", "an", "mijn", "my", "ik", "i", "er", "is", "zijn", "are", "there", "van", "from", "in", "op", "voor", "for", "me", "mij", "nog", "wat", "wie", "welke", "heb", "have", "nu", "now", "any", "do", "to", "eens", "even",
        "die", "dat", "that", "project", "office", "kantoor", "nieuwe", "new", "laatste", "last", "latest", "staan", "staat", "allemaal", "all", "alle", "over", "about", "dit", "deze", "this", "of", "en", "and",
    ]

    static func parse(_ words: [String]) -> [PilotCommand]? {
        guard (2...14).contains(words.count) else { return nil }
        let said = Set(words)
        let joined = words.joined(separator: " ")
        func has(_ any: String...) -> Bool { !said.isDisjoint(with: any) }
        func rest(_ known: String...) -> [String] { words.filter { !small.contains($0) && !known.contains($0) } }

        // Murmur
        if joined.contains(/\b(?:actiepunten|actiepuntjes|action points|action items)\b/) {
            let about = rest("actiepunten", "actiepuntjes", "action", "points", "items", "neem", "take", "haal", "get", "toon", "show", "laat", "zien", "lees", "read", "what", "were", "waren", "uit", "out", "opname", "recording", "vergadering", "meeting", "gesprek", "overleg", "murmur", "voor", "aloud", "vorige", "previous")
            if about.isEmpty { return [.nib(.actionPoints)] }
        }

        // Alerts
        if ["wat heb ik gemist", "heb ik iets gemist", "what did i miss", "did i miss anything", "wie heeft me nodig", "wat vraagt aandacht"].contains(joined) { return [.nib(.alerts)] }
        if has("melding", "meldingen", "alert", "alerts", "notificatie", "notificaties", "notification", "notifications") {
            let about = rest("melding", "meldingen", "alert", "alerts", "notificatie", "notificaties", "notification", "notifications", "lees", "read", "toon", "show", "laat", "zien", "voor", "aloud", "out", "open", "ga", "go", "naar", "wis", "clear", "verwijder", "remove")
            if has("open", "ga", "go") { return [.nib(.openAlert(about))] }
            if about.isEmpty, !has("wis", "clear", "verwijder", "remove"), has("lees", "read", "toon", "show", "wat", "welke", "heb", "zijn", "is", "any", "what", "laat") { return [.nib(.alerts)] }
            return nil
        }
        // "Open wat Claude Code vraagt (en lees het voor)"
        if words[0] == "open", ["wat", "what"].contains(words[1]), has("vraagt", "asks", "wil", "wants", "nodig", "needs", "zegt", "says") {
            let reads = has("lees", "read", "vertel", "tell")
            let about = rest("open", "vraagt", "asks", "wil", "wants", "nodig", "heeft", "needs", "zegt", "says", "lees", "read", "vertel", "tell", "voor", "aloud", "out", "code", "it", "what")
            guard about.count <= 2 else { return nil }
            return [.nib(.openAlert(about))] + (reads ? [.task(has("vraagt", "lees", "nodig", "zegt") ? "Wat wordt hier gevraagd?" : "What is being asked here?")] : [])
        }

        // Project Office
        if has("besluit", "besluiten", "besluitje", "decision", "decisions", "goedkeuringen", "approvals") || joined.contains("project office") {
            let about = rest("besluit", "besluiten", "besluitje", "decision", "decisions", "goedkeuringen", "approvals", "keur", "goed", "af", "approve", "reject", "weiger", "decline", "wachten", "wacht", "waiting", "open", "openstaande", "pending", "lees", "read", "toon", "show", "what", "which", "moet", "nemen", "make", "need", "needs", "laat", "zien", "met", "akkoord", "neem")
            if has("weiger", "reject", "decline") || (has("keur") && has("af")) { return [.nib(.decide(approve: false, about: about))] }
            if has("approve") || (has("keur") && has("goed")) || has("akkoord") { return [.nib(.decide(approve: true, about: about))] }
            if about.isEmpty, has("wat", "welke", "wachten", "wacht", "waiting", "lees", "read", "toon", "show", "what", "which", "zijn", "are", "heb", "moet", "openstaande", "pending", "laat") { return [.nib(.decisions)] }
        }
        return nil
    }
}

/// "Draai mijn opdracht Factuur": a command from the Shortcuts app.
nonisolated enum ShortcutPhrase {
    static func parse(_ text: String) -> String? {
        let clean = CommandParser.trimmed(text)
        if let match = clean.firstMatch(of: /(?i)^(?:kun je |kan je |even )?(?:draai|voer|start|doe|run|do)\s+(?:mijn |de |het |my |the )?(?:opdracht|snelkoppeling|shortcut)\s+[“"']?(.+?)[”"']?(?:\s+uit)?$/) { return String(match.1) }
        if let match = clean.firstMatch(of: /(?i)^(?:run|do)\s+(?:my |the )?(.+?)\s+shortcut$/) { return String(match.1) }
        return nil
    }
}

/// Something that happens on this Mac, after which a task may start.
nonisolated enum Happening: Equatable, Codable, Sendable {
    /// Murmur has finished a recording, words and summary included.
    case recordingDone
    case focusDone
    /// Claude Code, Codex or something else Nib gets word from.
    case finished(String)
    case asks(String)

    var title: String {
        switch self {
        case .recordingDone: "Murmur finishes a recording"
        case .focusDone: "the focus timer ends"
        case .finished(let who): "\(who) is done"
        case .asks(let who): "\(who) needs you"
        }
    }
}

/// "Als Murmur klaar is, zet de actiepunten in Herinneringen."
nonisolated struct WhenPhrase: Equatable, Sendable {
    var happening: Happening
    var everyTime: Bool
    /// What to do then, in the person's words.
    var task: String

    init?(_ text: String) {
        let sentence = CommandParser.trimmed(TaskRequest.withoutName(text))
        let opener = /(?i)^(elke keer (?:als|dat|wanneer)|iedere keer (?:als|dat|wanneer)|telkens (?:als|wanneer)|altijd (?:als|wanneer)|steeds (?:als|wanneer)|als|zodra|wanneer|every time|whenever|as soon as|when|once|if)\s+(.+)$/
        if let match = sentence.firstMatch(of: opener) {
            let words = SentenceWords(String(match.2))
            // The shortest beginning that is something that happens; the rest is the task.
            for end in 2..<max(min(words.count, 9), 2) {
                guard let happening = Self.happening(Array(words.plain[..<end])) else { continue }
                var rest = words
                // "is klaar is": take every word that still belongs to it.
                var taken = end
                while taken < min(words.count, 9), Self.happening(Array(words.plain[..<(taken + 1)])) != nil { taken += 1 }
                rest.remove(0..<taken)
                rest.dropFirst(while: ["dan", "then"])
                guard rest.count >= 2 else { return nil }
                self.happening = happening
                everyTime = Self.repeats(String(match.1))
                task = rest.text
                return
            }
            return nil
        }
        // "Zet de actiepunten in Herinneringen als Murmur klaar is"
        guard let match = sentence.firstMatch(of: /(?i)^(.+?),?\s+(elke keer als|telkens als|altijd als|als|zodra|wanneer|every time|whenever|as soon as|when|once)\s+((?:(?!\bals\b|\bzodra\b|\bwhen\b).)+)$/),
              let happening = Self.happening(SpokenText.words(String(match.3))) else { return nil }
        self.happening = happening
        everyTime = Self.repeats(String(match.2))
        task = String(match.1)
    }

    private static func repeats(_ opener: String) -> Bool { opener.contains(" ") && !opener.lowercased().hasPrefix("as soon") || opener.lowercased() == "whenever" }

    private static func happening(_ words: [String]) -> Happening? {
        let small: Set<String> = ["de", "het", "een", "mijn", "the", "a", "my", "is", "are", "zijn", "heeft", "has", "van", "of", "met", "with", "code", "app", "en", "alles", "helemaal", "weer", "me", "mij", "iets", "something", "for"]
        let said = Set(words)
        func has(_ any: String...) -> Bool { !said.isDisjoint(with: any) }
        let ends = ["klaar", "done", "finished", "finishes", "ready", "afgelopen", "afloopt", "ends", "over", "voorbij", "gestopt", "uitgewerkt", "verwerkt", "processed", "gedaan"]
        let asks = ["nodig", "needs", "need", "vraagt", "asks", "wacht", "waits", "waiting", "vraag", "question"]
        let ended = !said.isDisjoint(with: ends), asked = !said.isDisjoint(with: asks)
        guard ended != asked else { return nil }
        let about = said.subtracting(small).subtracting(ends).subtracting(asks).subtracting(["wat", "op", "on", "you"])
        if ended, about.isSubset(of: ["murmur", "opname", "recording", "transcript", "transcriptie", "verslag", "samenvatting", "summary", "gesprek", "vergadering", "meeting"]), !about.isEmpty { return .recordingDone }
        if ended, about.isSubset(of: ["timer", "focustimer", "focus", "focussessie", "sessie", "session", "pomodoro"]), !about.isEmpty { return .focusDone }
        guard about.count == 1, let who = about.first else { return nil }
        let known = ["claude": "Claude Code", "codex": "Codex", "groundup": "GroundUp", "solaria": "Solaria", "figma": "Figma Make"]
        guard let name = known[who] else { return nil }
        return ended ? .finished(name) : .asks(name)
    }
}
