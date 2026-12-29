import Foundation

/// Finds the menu item a model means. Models know menus roughly: "File > Export as PDF"
/// where the app has "File > Export To > PDF…".
nonisolated enum MenuSearch {
    /// The item, when one clearly fits; otherwise what comes close, to choose from.
    static func find(_ wanted: [String], in paths: [[String]]) -> (found: [String]?, close: [[String]]) {
        guard let leaf = wanted.last else { return (nil, []) }
        let whole = wanted.joined(separator: " ")
        var best: (path: [String], score: Double)?
        var close: [(path: [String], score: Int)] = []
        let words = Set(wanted.dropFirst(wanted.count > 1 ? 1 : 0).flatMap(SpokenText.words)).filter { $0.count > 2 }
        for path in paths {
            let title = path.last ?? ""
            let score = max(ElementMatcher.score(whole, path.joined(separator: " ")), ElementMatcher.score(leaf, title) - 0.01)
            if score >= 0.85, score > best?.score ?? 0 { best = (path, score) }
            let its = path.dropFirst().flatMap(SpokenText.words)
            let shared = words.count { word in its.contains { $0 == word || (word.count > 3 && $0.hasPrefix(word.prefix(4))) } }
            if shared > 0 { close.append((path, shared)) }
        }
        if let best { return (best.path, []) }
        let near = close.enumerated().sorted { ($1.element.score, $0.offset) < ($0.element.score, $1.offset) }.prefix(8).map(\.element.path)
        return (nil, near)
    }

    static func explained(_ wanted: [String], _ close: [[String]]) -> String {
        let text = "there is no menu item “\(wanted.joined(separator: " > "))”"
        return close.isEmpty ? text : text + ". There is: " + close.map { $0.joined(separator: " > ") }.joined(separator: "; ")
    }
}
