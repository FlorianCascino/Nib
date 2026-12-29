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

    static func text(_ range: Range<Int>, of text: String) -> String {
        String(decoding: Array(text.utf16)[range], as: UTF16.self)
    }

    /// Whether words that are added here need a space in front.
    static func needsSpace(after before: String?, for text: String) -> Bool {
        guard let last = before?.last, let first = text.first else { return false }
        return !last.isWhitespace && !"([{“‘\"'/".contains(last) && !first.isWhitespace && !".,;:!?)]}”’".contains(first)
    }
}
