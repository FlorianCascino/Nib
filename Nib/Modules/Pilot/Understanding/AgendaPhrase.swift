import Foundation

/// Something for the calendar or the reminders of this Mac.
nonisolated enum AgendaRequest: Equatable, Codable, Sendable {
    /// What is planned in these days.
    case show(from: Date, days: Int)
    case next
    case add(title: String, start: Date, minutes: Int, isAllDay: Bool)
    case remind(text: String, due: Date?, hasTime: Bool, list: String?)
    /// What is still open, in one list or in all.
    case reminders(list: String?)

    /// Adds something, so it is shown first and waits for a yes.
    var adds: Bool {
        switch self {
        case .add, .remind: true
        default: false
        }
    }
}

/// Sentences about appointments and reminders. Only when it is all in the sentence: "zet de
/// afspraak uit deze mail in mijn agenda" needs a model that reads the mail.
nonisolated enum AgendaPhrase {
    static func parse(_ text: String, now: Date = .now, calendar: Calendar = .current) -> AgendaRequest? {
        var words = SentenceWords(CommandParser.trimmed(text))
        for opener in [["kun", "je"], ["kan", "je"], ["wil", "je"], ["zou", "je"], ["can", "you"], ["could", "you"]] where Array(words.plain.prefix(2)) == opener { words.remove(0..<2) }
        words.dropFirst(while: ["please", "alsjeblieft", "even", "nib", "hey", "en"])
        words.dropLast(while: ["please", "alsjeblieft", "graag", "even"])
        guard words.count > 1, words.count <= 40 else { return nil }
        // About something on the screen, or a job with more to it.
        let elsewhere = ["mail", "mailtje", "email", "bericht", "message", "pagina", "page", "scherm", "screen", "selectie", "selection", "document", "bestand", "file", "deze", "dit", "hier", "this", "these", "actiepunten"]
        let isAbout = !Set(words.plain).isDisjoint(with: elsewhere)
        return shown(words, now, calendar) ?? (isAbout ? nil : reminder(words, now, calendar) ?? added(words, now, calendar))
    }

    // MARK: Looking

    private static let agenda: Set<String> = ["agenda", "kalender", "calendar", "schedule", "planning"]
    private static let meetings: Set<String> = ["afspraak", "afspraken", "meeting", "meetings", "appointment", "appointments", "overleg", "overleggen", "event", "events"]

    private static func shown(_ spoken: SentenceWords, _ now: Date, _ calendar: Calendar) -> AgendaRequest? {
        var words = spoken
        guard let first = words.plain.first, ["wat", "welke", "hoe", "heb", "wanneer", "toon", "laat", "lees", "hoeveel", "what", "whats", "which", "when", "show", "do", "any", "is", "read", "staat", "staan", "how", "am", "ben"].contains(first) else { return nil }
        if words.has("volgende", "eerstvolgende", "next"), !Set(words.plain).isDisjoint(with: meetings), !words.has("week") { return .next }
        // "Wat staat er op mijn boodschappenlijst?", "wat moet ik nog doen?"
        guard !words.has("deze", "dit", "this", "these", "hier", "here") else { return nil }
        if words.has("herinneringen", "reminders") || words.plain.contains(where: { $0.hasSuffix("lijst") || $0 == "list" || $0 == "lijstje" }) {
            return .reminders(list: takeList(&words))
        }
        if ["wat moet ik nog doen", "wat moet ik doen", "what do i have to do", "wat heb ik nog te doen", "whats left to do"].contains(words.plain.joined(separator: " ")) { return .reminders(list: nil) }
        let day = SpokenDay.take(from: &words, now: now, calendar: calendar)
        let rest = Set(words.plain)
        let known: Set<String> = ["wat", "welke", "hoe", "heb", "wanneer", "toon", "laat", "lees", "hoeveel", "what", "whats", "which", "when", "show", "do", "any", "is", "read", "staat", "staan", "how", "am", "i", "me", "ik", "er", "ben",
                                  "in", "op", "on", "my", "mijn", "de", "het", "the", "eens", "zien", "voor", "for", "have", "there", "are", "vrij", "free", "bezet", "busy", "gepland", "planned", "te", "doen", "allemaal", "ziet", "eruit", "uit", "dag", "day", "look", "does", "like", "s", "vandaag", "nog", "ook", "a", "een", "week", "weekend", "vol", "full", "all", "alle", "at", "om"]
        guard rest.subtracting(known).subtracting(agenda).subtracting(meetings).isEmpty else { return nil }
        let isNamed = !rest.isDisjoint(with: agenda) || !rest.isDisjoint(with: meetings)
        // "Wat heb ik morgen?", "hoe ziet mijn dag eruit?"
        guard isNamed || (day != nil && rest.isSuperset(of: ["heb", "ik"])) || rest.isSuperset(of: ["hoe", "ziet", "mijn", "eruit"]) || (day != nil && rest.isSuperset(of: ["do", "i", "have"])) else { return nil }
        return .show(from: day?.start ?? calendar.startOfDay(for: now), days: day?.days ?? 1)
    }

    // MARK: Appointments

    private static func added(_ spoken: SentenceWords, _ now: Date, _ calendar: Calendar) -> AgendaRequest? {
        var words = spoken
        guard let verb = words.plain.first, ["zet", "plan", "maak", "voeg", "boek", "noteer", "schrijf", "blokkeer", "add", "put", "schedule", "create", "book", "block", "make"].contains(verb) else { return nil }
        // Where: "in mijn agenda", "aan mijn agenda toe".
        var isInAgenda = false
        for start in words.plain.indices where ["in", "aan", "op", "on", "to"].contains(words.plain[start]) {
            var end = start + 1
            while end < words.count, ["mijn", "de", "my", "the", "m"].contains(words.plain[end]) { end += 1 }
            guard end < words.count, agenda.contains(words.plain[end]) else { continue }
            words.remove(start..<(end + 1))
            isInAgenda = true
            break
        }
        let isMeeting = !Set(words.plain).isDisjoint(with: meetings)
        guard isInAgenda || (isMeeting && ["plan", "maak", "boek", "schedule", "create", "book", "make"].contains(verb)) || ["plan", "schedule", "blokkeer", "block"].contains(verb) else { return nil }
        words.remove(0..<1)
        words.dropLast(while: ["in", "toe", "to"]) // "voeg … toe", "plan … in"
        guard let plan = SpokenPlan.take(from: &words, now: now, calendar: calendar), plan.hasDay || plan.hasTime else { return nil }
        // Without a time it is only for the calendar when that was named: "plan morgen een taart".
        guard plan.hasTime || isInAgenda, plan.days == 1 || !plan.hasTime else { return nil }
        words.dropFirst(while: ["een", "a", "an", "de", "het", "the", "in"])
        words.dropLast(while: ["in", "toe", "op", "voor", "for", "on", "to"])
        guard !words.isEmpty, words.count <= 14 else { return nil }
        return .add(title: words.text, start: plan.start, minutes: plan.hasTime ? plan.minutes ?? 60 : plan.days * 1440, isAllDay: !plan.hasTime)
    }

    // MARK: Reminders

    private static func reminder(_ spoken: SentenceWords, _ now: Date, _ calendar: Calendar) -> AgendaRequest? {
        var words = spoken
        let first = words.plain.prefix(2).joined(separator: " ")
        if ["herinner me", "herinner mij", "remind me", "help me", "zet een", "maak een", "set a", "create a", "geef me"].contains(first) {
            let asksReminder = first.hasPrefix("herinner") || first.hasPrefix("remind") || words.has("herinnering", "reminder", "herinneren", "onthouden")
            guard asksReminder else { return nil }
            words.remove(0..<2)
            words.dropFirst(while: ["herinnering", "reminder", "nieuwe", "new"])
            words.take(["herinneren"])
            words.take(["onthouden"])
        } else {
            // "Zet melk op mijn boodschappenlijst"
            guard let verb = words.plain.first, ["zet", "voeg", "add", "put"].contains(verb), let list = listPlace(in: words) else { return nil }
            words.remove(list.range)
            words.remove(0..<1)
            words.dropLast(while: ["toe"])
            let plan = SpokenPlan.take(from: &words, now: now, calendar: calendar)
            guard !words.isEmpty, words.count <= 14 else { return nil }
            return .remind(text: words.text, due: plan?.start, hasTime: plan?.hasTime ?? false, list: list.name)
        }
        let plan = SpokenPlan.take(from: &words, now: now, calendar: calendar)
        // "… eraan dat ik Jeroen bel", "… om de offerte te sturen", "… to call Tom"
        words.dropFirst(while: ["eraan", "er", "aan", "dat", "om", "that", "to", "about", "of", "voor", "ik", "i", "even", "de", "het", "the"])
        words.dropLast(while: ["eraan", "aan", "moet", "om"])
        guard !words.isEmpty, words.count <= 24 else { return nil }
        return .remind(text: words.text, due: plan?.start, hasTime: plan?.hasTime ?? false, list: nil)
    }

    /// "op mijn boodschappenlijst", "aan mijn lijst werk", "to my shopping list"
    private static func listPlace(in words: SentenceWords) -> (range: Range<Int>, name: String?)? {
        for start in words.plain.indices where ["op", "aan", "in", "on", "to", "bij"].contains(words.plain[start]) {
            var end = start + 1
            while end < words.count, ["mijn", "de", "het", "my", "the"].contains(words.plain[end]) { end += 1 }
            guard end < words.count else { continue }
            let word = words.plain[end]
            if ["herinneringen", "reminders"].contains(word) { return (start..<(end + 1), nil) }
            if word == "lijst" || word == "lijstje" || word == "list" {
                // "Mijn lijst werk"
                if end + 1 < words.count, words.plain[end + 1] != "toe" { return (start..<(end + 2), words.plain[end + 1]) }
                return (start..<(end + 1), nil)
            }
            for suffix in ["lijstje", "lijst"] where word.hasSuffix(suffix) { return (start..<(end + 1), String(word.dropLast(suffix.count))) }
            if end + 1 < words.count, words.plain[end + 1] == "list" { return (start..<(end + 2), word == "todo" ? nil : word) }
        }
        return nil
    }

    private static func takeList(_ words: inout SentenceWords) -> String? { listPlace(in: words)?.name }
}

/// A moment as a model writes it: "2026-12-30" or "2026-12-30 10:00".
nonisolated struct WrittenMoment: Equatable, Sendable {
    var date: Date
    var hasTime: Bool

    init?(_ text: String, calendar: Calendar = .current) {
        guard let match = text.firstMatch(of: /(\d{4})-(\d{1,2})-(\d{1,2})(?:[T\x20]+(\d{1,2})[:.](\d{2}))?/),
              let year = Int(match.1), let month = Int(match.2), let day = Int(match.3) else { return nil }
        var parts = DateComponents(year: year, month: month, day: day)
        hasTime = match.4 != nil
        parts.hour = match.4.flatMap { Int($0) } ?? 0
        parts.minute = match.5.flatMap { Int($0) } ?? 0
        // The 31st of February doesn't become a day in March.
        guard parts.isValidDate(in: calendar), let date = calendar.date(from: parts) else { return nil }
        self.date = date
    }
}
