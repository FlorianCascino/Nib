import Foundation

/// Finds the control a sentence is about among everything on screen.
nonisolated struct ElementMatcher: Sendable {
    enum Result: Equatable, Sendable {
        /// `score` is 1 for the exact name, lower the more Nib had to guess.
        case found(Int, score: Double)
        /// Several fit equally well: let the person pick a number.
        case several([Int])
        case none
    }

    static let threshold = 0.72
    /// Closer than this and two candidates count as equally good.
    static let margin = 0.04

    let snapshot: ScreenSnapshot

    func find(_ target: SpokenTarget) -> Result {
        let pool = snapshot.actionable.filter(\.isEnabled)

        // The whole phrase as a name comes first: "Zoek bij Rapport" may just be a button.
        if let near = target.near, target.kind == nil, target.ordinal == nil {
            for word in ["bij", "naast", "beside"] {
                let whole = best(pool, named: "\(target.phrase) \(word) \(near)", ordinal: nil)
                if case .found(_, let score) = whole, score >= 0.95 { return whole }
            }
        }

        var candidates = pool
        if let kind = target.kind { candidates = Self.ofKind(kind, in: pool) }

        if let near = target.near {
            return beside(near, candidates: named(target.phrase, in: candidates), ordinal: target.ordinal)
        }
        if target.phrase.isEmpty { return pick(candidates.map { ($0, 1) }, ordinal: target.ordinal) }

        let direct = best(candidates, named: target.phrase, ordinal: target.ordinal)
        if direct != .none { return direct }
        // Many checkboxes carry no name of their own; the text beside them does.
        if target.kind != nil {
            let neighbour = beside(target.phrase, candidates: candidates, ordinal: target.ordinal)
            if neighbour != .none { return neighbour }
            return best(pool, named: target.phrase, ordinal: target.ordinal)
        }
        return .none
    }

    /// Controls of a kind. Web pages often draw a checkmark or an icon as a plain button.
    static func ofKind(_ kind: ElementKind, in pool: [ScreenElement]) -> [ScreenElement] {
        let exact = pool.filter { $0.kind == kind }
        switch kind {
        case .checkbox:
            let toggles = pool.filter { $0.kind == .checkbox || ($0.kind == .radio) }
            if !toggles.isEmpty { return exact.isEmpty ? toggles : exact }
            let marks: Set<String> = ["check", "checkmark", "vinkje", "done", "gereed", "klaar", "confirm", "bevestig", "bevestigen", "approve", "goedkeuren", "mark as done", "✓", "✔"]
            return pool.filter { marks.contains(SpokenText.normalize($0.label)) || ["✓", "✔"].contains($0.label.trimmingCharacters(in: .whitespaces)) }
        case .button: return pool.filter { [.button, .menuItem, .link, .image].contains($0.kind) }
        case .link: return exact.isEmpty ? pool.filter { $0.kind == .button } : exact
        case .tab: return exact.isEmpty ? pool.filter { $0.kind == .radio || $0.kind == .button } : exact
        case .image: return pool.filter { $0.kind == .image || $0.kind == .button }
        default: return exact
        }
    }

    // MARK: By name

    private func named(_ phrase: String, in pool: [ScreenElement]) -> [ScreenElement] {
        guard !phrase.isEmpty else { return pool }
        return pool.filter { Self.score(phrase, $0.label) >= Self.threshold }
    }

    private func best(_ pool: [ScreenElement], named phrase: String, ordinal: Int?) -> Result {
        let scored = pool.map { ($0, Self.score(phrase, $0.label)) }.filter { $0.1 >= Self.threshold }
        guard let top = scored.map(\.1).max() else { return .none }
        return pick(scored.filter { $0.1 >= top - Self.margin && ($0.1 == top || top < 1) }, ordinal: ordinal)
    }

    private func pick(_ scored: [(ScreenElement, Double)], ordinal: Int?) -> Result {
        let merged = Self.withoutDoubles(scored)
        guard !merged.isEmpty else { return .none }
        if let ordinal {
            let ordered = merged.sorted { ($0.0.frame.minY.rounded(), $0.0.frame.minX) < ($1.0.frame.minY.rounded(), $1.0.frame.minX) }
            let index = ordinal > 0 ? ordinal - 1 : ordered.count - 1
            guard ordered.indices.contains(index) else { return .none }
            return .found(ordered[index].0.id, score: ordered[index].1)
        }
        if merged.count == 1 { return .found(merged[0].0.id, score: merged[0].1) }
        return .several(merged.map(\.0.id))
    }

    /// A link around a button around an icon is one thing to a person. Keeps the one that
    /// is best to press.
    static func withoutDoubles(_ scored: [(ScreenElement, Double)]) -> [(ScreenElement, Double)] {
        func rank(_ element: ScreenElement) -> Int {
            (element.canPress ? 0 : 10) + ([.button, .checkbox, .link, .tab, .menuItem].contains(element.kind) ? 0 : 1)
        }
        // Things in the same place share a strip of the screen, so only those are compared:
        // a page with thousands of links would take seconds otherwise.
        func strips(_ frame: CGRect) -> ClosedRange<Int> {
            func strip(_ y: CGFloat) -> Int { Int(min(max(y / 60, -2000), 2000)) }
            return strip(frame.minY)...max(strip(frame.minY), strip(frame.maxY))
        }
        var kept: [(ScreenElement, Double)] = []
        var inStrip: [Int: [Int]] = [:]
        for item in scored {
            let own = strips(item.0.frame)
            let same = own.lazy.compactMap { inStrip[$0]?.first { Self.isSamePlace(kept[$0].0.frame, item.0.frame) } }.min()
            if let index = same {
                guard rank(item.0) < rank(kept[index].0) else { continue }
                kept[index] = item
                for strip in own where inStrip[strip]?.contains(index) != true { inStrip[strip, default: []].append(index) }
            } else {
                for strip in own { inStrip[strip, default: []].append(kept.count) }
                kept.append(item)
            }
        }
        return kept
    }

    private static func isSamePlace(_ a: CGRect, _ b: CGRect) -> Bool {
        let overlap = a.intersection(b)
        guard !overlap.isNull, !overlap.isEmpty else { return false }
        let smaller = min(a.width * a.height, b.width * b.height)
        let larger = max(a.width * a.height, b.width * b.height)
        // Inside each other and not wildly different in size: a row isn't its button.
        return overlap.width * overlap.height >= 0.8 * smaller && larger <= 6 * smaller
    }

    // MARK: By what is beside it

    private func beside(_ near: String, candidates: [ScreenElement], ordinal: Int?) -> Result {
        guard !candidates.isEmpty else { return .none }
        let anchors = snapshot.elements.compactMap { element -> (ScreenElement, Double)? in
            guard element.kind != .group, !element.frame.isEmpty else { return nil }
            let score = Self.score(near, element.label)
            return score >= Self.threshold ? (element, score) : nil
        }
        guard let top = anchors.map(\.1).max() else { return .none }
        var results: [(element: ScreenElement, score: Double, distance: Double)] = []
        for (anchor, score) in anchors where score >= top - Self.margin {
            let measured = candidates.filter { $0.id != anchor.id }.map { ($0, Self.gap($0.frame, anchor.frame)) }
            guard let nearest = measured.min(by: { $0.1 < $1.1 }), nearest.1 < 1200 else { continue }
            if !results.contains(where: { $0.element.id == nearest.0.id }) { results.append((nearest.0, score, nearest.1)) }
        }
        // The same text in two places (a heading and a row): the one with a control right there wins.
        guard let closest = results.map(\.distance).min() else { return .none }
        let good = results.filter { $0.distance <= closest + 40 }
        return pick(good.map { ($0.element, min($0.score, 0.97)) }, ordinal: ordinal)
    }

    /// Distance in which being on the same line counts as close, however far apart.
    static func gap(_ a: CGRect, _ b: CGRect) -> Double {
        let vertical = max(0, max(a.minY, b.minY) - min(a.maxY, b.maxY))
        let horizontal = max(0, max(a.minX, b.minX) - min(a.maxX, b.maxX))
        let overlap = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        let sameLine = overlap >= 0.4 * min(a.height, b.height)
        return sameLine ? horizontal * 0.2 : vertical * 4 + horizontal + 40
    }

    // MARK: Score

    /// Labels that mean the same in Dutch and English.
    private static let synonyms: [Set<String>] = [
        ["approve", "goedkeuren", "keur goed"], ["allow", "toestaan", "sta toe"], ["accept", "accepteren", "accepteer"],
        ["deny", "weigeren", "weiger"], ["reject", "afwijzen", "weigeren"], ["cancel", "annuleer", "annuleren"], ["save", "opslaan", "bewaar", "bewaren"],
        ["save as", "opslaan als"], ["delete", "verwijder", "verwijderen"], ["send", "verstuur", "versturen", "verzend", "verzenden", "stuur"],
        ["close", "sluit", "sluiten"], ["open", "openen"], ["next", "volgende"], ["previous", "vorige"], ["back", "terug"], ["continue", "doorgaan", "ga door"],
        ["search", "zoek", "zoeken"], ["settings", "instellingen"], ["edit", "bewerk", "bewerken"], ["copy", "kopieer", "kopieren"], ["new", "nieuw"],
        ["done", "gereed", "klaar"], ["submit", "indienen", "verstuur"], ["reply", "beantwoorden", "beantwoord", "antwoord"], ["download", "downloaden"],
        ["yes", "ja"], ["no", "nee"], ["confirm", "bevestig", "bevestigen"], ["merge", "samenvoegen", "mergen"], ["print", "afdrukken"],
        ["sign in", "log in", "inloggen", "aanmelden"], ["share", "delen", "deel"], ["add", "voeg toe", "toevoegen"], ["file", "bestand"],
    ]

    /// How well a spoken phrase fits a label, 0…1.
    static func score(_ phrase: String, _ label: String) -> Double {
        let wanted = SpokenText.words(phrase), actual = SpokenText.words(label)
        guard !wanted.isEmpty, !actual.isEmpty else { return 0 }
        if wanted == actual { return 1 }
        let wantedText = wanted.joined(separator: " "), actualText = actual.joined(separator: " ")
        if wanted.joined() == actual.joined() { return 0.99 }
        var best = 0.0
        if synonyms.contains(where: { $0.contains(wantedText) && $0.contains(actualText) }) { best = 0.92 }

        let extra = Double(actual.count - wanted.count)
        if actual.count > wanted.count, (0...(actual.count - wanted.count)).contains(where: { Array(actual[$0..<($0 + wanted.count)]) == wanted }) {
            // "merge" for "Merge pull request": the more is left unsaid, the less sure.
            let lead = actual.starts(with: wanted) ? 0.94 : 0.91
            best = max(best, lead - min(0.02 * extra, 0.3))
        }
        // Every word of the phrase, each allowed a small mistake.
        let wordScores = wanted.map { word in actual.map { word.count < 4 ? (word == $0 ? 1 : 0) : SpokenText.similarity(word, $0) }.max() ?? 0 }
        if wordScores.allSatisfy({ $0 >= 0.75 }) {
            let average = wordScores.reduce(0, +) / Double(wordScores.count)
            best = max(best, average * 0.93 - min(0.02 * max(extra, 0), 0.3))
        }
        // The phrase as a whole, for names the recogniser split differently.
        if min(wantedText.count, actualText.count) >= 4 {
            let whole = SpokenText.similarity(wantedText, actualText)
            if whole >= 0.7 { best = max(best, whole * 0.95) }
        }
        // More was said than the label has: "opslaan rechtsboven".
        if actualText.count >= 4, wanted.count > actual.count, wanted.count <= actual.count * 2 + 1,
           (0...(wanted.count - actual.count)).contains(where: { Array(wanted[$0..<($0 + actual.count)]) == actual }) {
            best = max(best, 0.78)
        }
        return min(max(best, 0), 0.985)
    }
}
