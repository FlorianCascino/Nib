import Foundation

/// A word as a recogniser heard it, and when.
nonisolated struct HeardWord: Equatable, Sendable {
    var text: String
    /// Seconds into the recording.
    var start: Double
    var end: Double
    /// How sure the recogniser was, 0…1.
    var confidence: Double?
}

/// Dutch and English listen at the same time, and each makes the best of it in its own
/// language. This picks, sentence by sentence, the one that was spoken: people dictate a
/// paragraph in English and go on in Dutch. A sentence is decided after about three words;
/// until then the language of the sentence before it counts.
nonisolated enum LanguageTrack {
    struct Piece: Equatable, Sendable {
        var isFirst: Bool
        var text: String
    }

    /// - Parameters:
    ///   - first: what the language you chose heard.
    ///   - second: what the other one made of the same sound.
    static func pieces(_ first: [HeardWord], _ second: [HeardWord], firstIsDutch: Bool) -> [Piece] {
        let first = withoutLooseMarks(first), second = withoutLooseMarks(second)
        if second.isEmpty { return first.isEmpty ? [] : [Piece(isFirst: true, text: joined(first))] }
        if first.isEmpty { return [Piece(isFirst: false, text: joined(second))] }
        let cuts = self.cuts(first, second)
        var parts: [(first: [HeardWord], second: [HeardWord])] = Array(repeating: ([], []), count: cuts.count + 1)
        for word in first { parts[place(of: word, in: cuts)].first.append(word) }
        for word in second { parts[place(of: word, in: cuts)].second.append(word) }
        parts.removeAll { $0.first.isEmpty && $0.second.isEmpty }

        // The best row of languages: what every sentence says for itself, against changing
        // for a word or two.
        var best = (first: Self.home, second: 0.0)
        var path: [(first: Bool, second: Bool)] = [] // where the best way to each came from
        for (index, part) in parts.enumerated() {
            let gain = gain(part.first, part.second, firstIsDutch: firstIsDutch)
            let weight = Double(max(part.first.count, part.second.count))
            let change = index == 0 ? 0 : Self.change
            let toFirst = best.first >= best.second - change, toSecond = best.first - change > best.second
            path.append((toFirst, toSecond))
            best = ((toFirst ? best.first : best.second - change) + gain * weight, toSecond ? best.first - change : best.second)
        }
        var isFirst = best.first >= best.second
        var chosen: [Bool] = []
        for step in path.reversed() {
            chosen.append(isFirst)
            isFirst = isFirst ? step.first : step.second
        }
        chosen.reverse()

        var pieces: [Piece] = []
        for (part, isFirst) in zip(parts, chosen) {
            let text = joined(isFirst ? part.first : part.second)
            guard !text.isEmpty else { continue }
            // For the other recogniser it may have been the middle of a sentence.
            let isStart = pieces.last?.text.last.map { ".?!".contains($0) } ?? true
            let sentence = isStart ? text.prefix(1).uppercased() + text.dropFirst() : text
            if pieces.last?.isFirst == isFirst { pieces[pieces.count - 1].text += " " + text } else { pieces.append(Piece(isFirst: isFirst, text: sentence)) }
        }
        return pieces
    }

    /// A full stop on its own belongs to the word before it, also when it was heard only
    /// after the silence.
    private static func withoutLooseMarks(_ words: [HeardWord]) -> [HeardWord] {
        words.reduce(into: []) { list, word in
            let mark = word.text.trimmingCharacters(in: .whitespaces)
            if !list.isEmpty, !mark.isEmpty, mark.allSatisfy({ ".,?!;:".contains($0) }) {
                let before = list[list.count - 1].text.trimmingCharacters(in: .whitespaces)
                if before.last.map({ ".,?!;:".contains($0) }) != true { list[list.count - 1].text = list[list.count - 1].text.replacing(/\s+$/, with: "") + mark }
            } else {
                list.append(word)
            }
        }
    }

    static func text(_ first: [HeardWord], _ second: [HeardWord], firstIsDutch: Bool) -> String {
        pieces(first, second, firstIsDutch: firstIsDutch).map(\.text).joined(separator: " ")
    }

    /// Your own language wins a tie.
    private static let home = 0.35
    /// What changing language in the middle has to earn.
    private static let change = 0.6

    /// How much more the first language makes of a sentence than the second, -1…1.
    ///
    /// How sure the recogniser is says most: about 0.95 in the language that is spoken, 0.1
    /// to 0.6 in the other. It only tells that once the words are settled. While you talk,
    /// the everyday words have to do: three are enough, with a little more for your own
    /// language, because English makes real words of anything.
    static func gain(_ first: [HeardWord], _ second: [HeardWord], firstIsDutch: Bool) -> Double {
        if first.isEmpty || second.isEmpty { return first.isEmpty ? -0.5 : 0.5 }
        let sense = LanguageChoice.sense(joined(first), isDutch: firstIsDutch) - LanguageChoice.sense(joined(second), isDutch: !firstIsDutch)
        let one = sureness(first), two = sureness(second)
        guard one != nil || two != nil else { return sense + 0.1 }
        return 0.7 * ((one ?? unknown) - (two ?? unknown)) + 0.3 * sense
    }

    /// Between a language that fits and one that doesn't.
    private static let unknown = 0.65

    /// By the length of the words. Nil when they aren't settled yet.
    private static func sureness(_ words: [HeardWord]) -> Double? {
        let known = words.filter { $0.confidence ?? 0 > 0 }
        guard known.count * 2 > words.count else { return nil }
        let weight = known.reduce(0) { $0 + Double($1.text.count) }
        return known.reduce(0) { $0 + ($1.confidence ?? 0) * Double($1.text.count) } / max(weight, 1)
    }

    /// Moments between sentences: a full stop in either language, or a silence in both.
    private static func cuts(_ first: [HeardWord], _ second: [HeardWord]) -> [Double] {
        var cuts: [Double] = []
        for words in [first, second] {
            for (word, next) in zip(words, words.dropFirst()) where word.text.trimmingCharacters(in: .whitespaces).last.map({ ".?!".contains($0) }) == true || next.start - word.end >= 0.5 {
                let moment = (word.end + max(word.end, next.start)) / 2
                // The other one hears a word there: not a pause.
                let others = words == first ? second : first
                if others.contains(where: { $0.start + 0.08 < moment && moment < $0.end - 0.08 }) { continue }
                cuts.append(moment)
            }
        }
        // The same pause, seen by both.
        return cuts.sorted().reduce(into: []) { list, cut in if list.last.map({ cut - $0 > 0.3 }) ?? true { list.append(cut) } }
    }

    private static func place(of word: HeardWord, in cuts: [Double]) -> Int {
        let middle = (word.start + word.end) / 2
        return cuts.firstIndex { middle < $0 } ?? cuts.count
    }

    /// The words with their own spaces when they have them.
    static func joined(_ words: [HeardWord]) -> String {
        var text = ""
        for word in words {
            let hasSpace = text.isEmpty || text.last?.isWhitespace == true || word.text.first?.isWhitespace == true || word.text.first.map { ".,?!;:)".contains($0) } == true
            text += (hasSpace ? "" : " ") + word.text
        }
        return text.replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespaces)
    }
}
