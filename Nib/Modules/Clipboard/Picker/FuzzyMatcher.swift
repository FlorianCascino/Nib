import Foundation

/// Case-insensitive fuzzy matching: contiguous matches score highest (earlier is better),
/// then in-order subsequences (consecutive characters and word starts score higher).
nonisolated enum FuzzyMatcher {
    /// Only the start of long texts is searched, to keep typing snappy.
    static let maxScannedCharacters = 4000

    /// Nil when `query` doesn't match `text`. An empty query matches everything with score 0.
    nonisolated static func score(_ query: String, in text: String) -> Int? {
        let needle = Array(query.lowercased().filter { !$0.isWhitespace })
        guard !needle.isEmpty else { return 0 }
        let haystackString = String(text.prefix(maxScannedCharacters)).lowercased()

        let compactQuery = String(needle)
        if let range = haystackString.range(of: compactQuery) {
            let offset = haystackString.distance(from: haystackString.startIndex, to: range.lowerBound)
            return 10_000 - min(offset, 5_000)
        }

        let haystack = Array(haystackString)
        var score = 0
        var queryIndex = 0
        var previousMatch = -2
        for (index, character) in haystack.enumerated() where queryIndex < needle.count {
            guard character == needle[queryIndex] else { continue }
            score += 10
            if index == previousMatch + 1 { score += 15 }
            if index == 0 || !(haystack[index - 1].isLetter || haystack[index - 1].isNumber) { score += 10 }
            previousMatch = index
            queryIndex += 1
        }
        guard queryIndex == needle.count else { return nil }
        return score
    }
}
