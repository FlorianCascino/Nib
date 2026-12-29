import Foundation

/// Buttons that say yes or no to a question, and when Nib may press one for you.
nonisolated enum Approvals {
    /// Best first. "Always allow" isn't here on purpose: Nib never gives away more than once.
    private static let yes: [[String]] = [
        ["approve", "goedkeuren", "keur goed", "approve once"],
        ["allow once", "sta eenmalig toe", "eenmaal toestaan", "eenmalig toestaan", "yes allow once"],
        ["allow", "toestaan", "sta toe", "accept", "accepteer", "accepteren", "akkoord", "agree", "grant"],
        ["yes", "ja", "confirm", "bevestig", "bevestigen", "proceed", "continue", "doorgaan", "ok", "oke"],
    ]
    private static let no: [[String]] = [
        ["deny", "reject", "weigeren", "weiger", "dont allow", "sta niet toe", "niet toestaan", "afwijzen", "decline"],
        ["no", "nee", "cancel", "annuleer", "annuleren"],
    ]
    /// Buttons that are the action itself when the question is about that subject.
    private static let direct: [[String]] = [["confirm merge", "merge", "merge pull request", "squash and merge", "confirm squash and merge", "samenvoegen"]]

    /// The button to press. With a topic, only in a box whose text is about it. A bare
    /// "Merge pull request" button is an offer, not a question, so a standing order
    /// (`onlyQuestions`) leaves it alone.
    static func button(in snapshot: ScreenSnapshot, topic: String?, denying: Bool = false, onlyQuestions: Bool = false) -> ElementMatcher.Result {
        let terms = topic.map(Topic.terms(for:)) ?? []
        if topic != nil, terms.isEmpty { return .none }
        let buttons = snapshot.actionable.filter { $0.isEnabled && [.button, .link, .menuItem].contains($0.kind) }
        var groups = denying ? no : yes
        if !denying, !onlyQuestions, !terms.isEmpty {
            groups += direct.map { $0.filter { Topic.mentions(terms, in: $0) } }
        }
        for group in groups {
            let matches = buttons.filter { button in
                guard group.contains(label(button.label)) else { return false }
                return terms.isEmpty || snapshot.surroundings(of: button.id, mentioning: terms) != nil
            }
            let single = ElementMatcher.withoutDoubles(matches.map { ($0, 1) }).map(\.0.id)
            if single.count == 1 { return .found(single[0], score: 1) }
            if single.count > 1 { return .several(single) }
        }
        return .none
    }

    /// A button's name without the shortcut or count some apps add: "Approve ⌘↩", "Allow (1)".
    private static func label(_ text: String) -> String {
        var words = SpokenText.words(text)
        while words.count > 1, let last = words.last, Int(last) != nil || ["enter", "return", "esc", "y", "n"].contains(last) { words.removeLast() }
        return words.joined(separator: " ")
    }

    enum Verdict: Equatable, Sendable {
        case press(Int, question: String)
        /// It is about the subject, but also about something Nib shouldn't decide.
        case leave(reason: String)
        case nothing
    }

    /// Whether a standing order applies to what is on screen now.
    static func check(_ order: StandingOrder, in snapshot: ScreenSnapshot) -> Verdict {
        let terms = Topic.terms(for: order.topic)
        guard !terms.isEmpty else { return .nothing }
        switch button(in: snapshot, topic: order.topic, onlyQuestions: true) {
        case .none: return .nothing
        case .several: return .leave(reason: "More than one question is open")
        case .found(let id, _):
            let question = snapshot.surroundings(of: id, mentioning: terms) ?? snapshot.elements[id].label
            if let word = Risk.word(in: question, except: terms) { return .leave(reason: "It also mentions “\(word)”") }
            return .press(id, question: question)
        }
    }
}

/// How careful to be before pressing something.
nonisolated enum Risk {
    enum Care: Equatable, Sendable {
        case go
        /// Named exactly, but hard to undo: a few seconds to stop it.
        case countdown
        /// Nib had to guess, or it pays, orders or signs: point at it and wait for a yes.
        case ask
    }

    private static let words: Set<String> = [
        "delete", "verwijder", "verwijderen", "wis", "wissen", "erase", "remove", "trash", "prullenmand", "send", "verstuur", "versturen", "verzend",
        "verzenden", "pay", "betaal", "betalen", "buy", "koop", "kopen", "purchase", "order", "bestel", "bestellen", "transfer", "overboeken", "merge", "deploy",
        "publish", "publiceer", "publiceren", "submit", "indienen", "sign", "onderteken", "ondertekenen", "reset", "format", "uninstall", "force",
        "production", "productie", "discard", "overwrite", "overschrijven", "revoke", "unsubscribe", "shutdown", "restart",
    ]

    /// What costs money or binds you. No setting and no order given beforehand replaces a yes.
    private static let binding: Set<String> = [
        "pay", "payment", "betaal", "betalen", "betaling", "buy", "koop", "kopen", "purchase", "checkout", "afrekenen", "order", "bestel", "bestellen", "bestelling", "subscribe",
        "abonneer", "transfer", "overboeken", "overmaken", "sign", "onderteken", "ondertekenen",
    ]

    /// The first hard-to-undo word in a text.
    static func word(in text: String, except terms: [String] = []) -> String? {
        SpokenText.words(text).first { word in words.contains(word) && (binding.contains(word) || !Topic.mentions(terms, in: word)) }
    }

    /// Whether a button pays, orders or signs. A long label is something to read, and
    /// "Sign in" signs nothing.
    static func binds(_ label: String) -> Bool {
        let words = SpokenText.words(label)
        guard words.count <= 8 else { return false }
        return words.indices.contains { index in
            let next = index + 1 < words.count ? words[index + 1] : ""
            return binding.contains(words[index]) && !(words[index] == "sign" && ["in", "up", "out", "off"].contains(next))
        }
    }

    /// `score` as the matcher gave it; `askFirst` is the setting "Count down before sending, deleting or merging".
    static func care(label: String, score: Double, askFirst: Bool) -> Care {
        if binds(label) { return .ask }
        let risky = word(in: label) != nil
        if score < 0.85 { return .ask }
        if risky, score < 0.9 { return .ask }
        return risky && askFirst ? .countdown : .go
    }
}
