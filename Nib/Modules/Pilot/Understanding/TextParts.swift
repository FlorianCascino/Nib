import Foundation

/// Where a word, a sentence, a line or a paragraph stands around the cursor. Counted in
/// UTF-16 units, as Accessibility does.
nonisolated enum TextParts {
    /// The last `count` pieces up to the cursor; for a line or a paragraph the one the
    /// cursor is in. Nil when there is nothing there.
    static func range(_ part: TextPart, count: Int = 1, at cursor: Int, in text: String) -> Range<Int>? {
        let units = Array(text.utf16)
        let cursor = min(max(cursor, 0), units.count)
        let range: Range<Int>
        switch part {
        case .all: range = 0..<units.count
        case .word: range = words(count, before: cursor, in: units)..<cursor
        case .sentence: range = sentences(count, before: cursor, in: units)..<cursor
        case .line, .paragraph: range = lines(count, at: cursor, in: units)
        }
        return range.isEmpty ? nil : range
    }

    private static func isSpace(_ unit: UInt16) -> Bool { [32, 9, 10, 13, 0xA0].contains(unit) }
    private static func isBreak(_ unit: UInt16) -> Bool { [10, 13, 0x2028, 0x2029].contains(unit) }
    /// . ! ? …
    private static func ends(_ unit: UInt16) -> Bool { [46, 33, 63, 0x2026].contains(unit) }

    private static func words(_ count: Int, before cursor: Int, in units: [UInt16]) -> Int {
        var start = cursor
        for _ in 0..<count {
            while start > 0, isSpace(units[start - 1]) { start -= 1 }
            while start > 0, !isSpace(units[start - 1]) { start -= 1 }
        }
        return start
    }

    private static func sentences(_ count: Int, before cursor: Int, in units: [UInt16]) -> Int {
        var start = cursor
        for _ in 0..<count {
            // The end of the sentence itself, and what follows it.
            while start > 0, isSpace(units[start - 1]) || ends(units[start - 1]) { start -= 1 }
            while start > 0 {
                let before = units[start - 1]
                if isBreak(before) { break }
                // "3.14" and "example.com" don't end a sentence.
                if isSpace(before), start > 1, ends(units[start - 2]) { break }
                start -= 1
            }
        }
        return start
    }

    private static func lines(_ count: Int, at cursor: Int, in units: [UInt16]) -> Range<Int> {
        var place = cursor
        // Right after the last word of the text, "deze regel" is the one above an empty one.
        if place > 0, place == units.count || isBreak(units[place]), isBreak(units[place - 1]) {
            while place > 0, isBreak(units[place - 1]) { place -= 1 }
        }
        var start = place, end = place
        while start > 0, !isBreak(units[start - 1]) { start -= 1 }
        while end < units.count, !isBreak(units[end]) { end += 1 }
        for _ in 1..<max(count, 1) {
            while start > 0, isBreak(units[start - 1]) { start -= 1 }
            while start > 0, !isBreak(units[start - 1]) { start -= 1 }
        }
        return start..<end
    }

    /// The first, second … sentence or paragraph from the start; 0 is the last one.
    static func nth(_ number: Int, _ part: TextPart, in text: String) -> Range<Int>? {
        let units = Array(text.utf16)
        var all: [Range<Int>] = []
        var end = units.count
        while end > 0 {
            while end > 0, isSpace(units[end - 1]) { end -= 1 }
            guard end > 0 else { break }
            let start = part == .sentence ? sentences(1, before: end, in: units) : lines(1, at: end, in: units).lowerBound
            guard start < end else { break }
            all.insert(start..<end, at: 0)
            end = start
        }
        return number == 0 ? all.last : (all.indices.contains(number - 1) ? all[number - 1] : nil)
    }

    /// Where these words stand: the last time before the cursor, and else the first time
    /// after it. Whole words only; "vijf" finds "5" as well.
    static func find(_ said: String, near cursor: Int, in text: String) -> Range<Int>? {
        let all = findAll(said, in: text)
        return all.last { $0.lowerBound < cursor } ?? all.first
    }

    static func findAll(_ said: String, in text: String) -> [Range<Int>] {
        for words in spellings(of: said) {
            var found: [Range<Int>] = []
            var start = text.startIndex
            while start < text.endIndex, let next = text.range(of: words, options: [.caseInsensitive, .diacriticInsensitive], range: start..<text.endIndex) {
                let isFree = (next.lowerBound == text.startIndex || !isPartOfWord(text[text.index(before: next.lowerBound)])) && (next.upperBound == text.endIndex || !isPartOfWord(text[next.upperBound]))
                if isFree { found.append(next.lowerBound.utf16Offset(in: text)..<next.upperBound.utf16Offset(in: text)) }
                start = next.upperBound
            }
            if !found.isEmpty { return found }
        }
        return []
    }

    /// The last link before the cursor, or else the first one after it.
    static func link(near cursor: Int, in text: String) -> Range<Int>? {
        var found: [Range<Int>] = []
        for piece in text.split(whereSeparator: \.isWhitespace) {
            let clean = String(piece).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?()\"“”"))
            guard let link = CopiedText.link(in: clean), let place = piece.range(of: link) else { continue }
            found.append(place.lowerBound.utf16Offset(in: text)..<place.upperBound.utf16Offset(in: text))
        }
        return found.last { $0.lowerBound < cursor } ?? found.first
    }

    private static func isPartOfWord(_ character: Character) -> Bool { character.isLetter || character.isNumber }

    private static func spellings(of said: String) -> [String] {
        var all = [said]
        let words = SpokenText.words(said)
        if let number = SpokenText.number(words) {
            all.append(String(number))
            all += SpokenText.names(of: number)
        }
        // The recogniser puts a hyphen or a space where the text has the other.
        if said.contains("-") { all.append(said.replacingOccurrences(of: "-", with: " ")) }
        if said.contains(" ") { all += [said.replacingOccurrences(of: " ", with: "-"), said.replacingOccurrences(of: " ", with: "")] }
        return all
    }

    /// The new words, written the way the old ones stood there: "Maandag" becomes
    /// "Dinsdag", "5" becomes "6".
    static func replacement(of found: String, said: String, with new: String) -> String {
        var new = new
        if found.allSatisfy(\.isNumber), let number = SpokenText.number(SpokenText.words(new)) { new = String(number) }
        guard let first = found.first(where: \.isLetter), let mine = new.first, mine.isLetter else { return new }
        if first.isUppercase, mine.isLowercase { return new.prefix(1).uppercased() + new.dropFirst() }
        // Said with the capital of the start of a sentence, and there was none.
        if first.isLowercase, mine.isUppercase, said.first?.isUppercase == true { return new.prefix(1).lowercased() + new.dropFirst() }
        return new
    }

    static func lettered(_ text: String, _ how: TextEdit.Letters) -> String {
        switch how {
        case .upper: return text.uppercased()
        case .lower: return text.lowercased()
        case .capital:
            guard let index = text.firstIndex(where: \.isLetter) else { return text }
            return text[..<index] + text[index].uppercased() + text[text.index(after: index)...]
        }
    }

    static func text(_ range: Range<Int>, of text: String) -> String {
        String(decoding: Array(text.utf16)[range], as: UTF16.self)
    }

    /// Whether a link that is added in front of a word needs a space behind it.
    static func needsSpace(behind text: String, for after: String?) -> Bool {
        guard let next = after?.first else { return false }
        return (next.isLetter || next.isNumber) && CopiedText.isLink(text)
    }

    /// Whether words that are added here need a space in front.
    static func needsSpace(after before: String?, for text: String) -> Bool {
        guard let last = before?.last, let first = text.first else { return false }
        return !last.isWhitespace && !"([{“‘\"'/".contains(last) && !first.isWhitespace && !".,;:!?)]}”’".contains(first)
    }

    /// Dictating in pieces, every piece starts with a capital. After half a sentence "En" or
    /// "Maar" goes on with it, so there it gets a small letter.
    static func goingOn(_ text: String, after before: String?) -> String {
        guard let first = text.first, first.isUppercase, let last = before?.last(where: { !$0.isWhitespace || $0.isNewline }), last.isLetter || last.isNumber || ",;)".contains(last),
              let word = SpokenText.words(String(text.prefix(20))).first, linking.contains(word) else { return text }
        return first.lowercased() + text.dropFirst()
    }

    private static let linking: Set<String> = [
        "en", "maar", "want", "of", "dus", "omdat", "dat", "die", "zodat", "terwijl", "zoals", "met", "voor", "naar", "van", "om", "ook", "waarbij", "waarin", "als",
        "and", "but", "or", "so", "because", "that", "which", "while", "with", "for", "to", "of", "as", "where",
    ]
}
