import Foundation

/// One thing on screen, as read through Accessibility (or from a picture of the screen).
nonisolated struct ScreenElement: Equatable, Sendable, Identifiable {
    /// Its place in the snapshot.
    var id: Int
    /// The box it sits in.
    var parent: Int?
    var kind: ElementKind
    var label: String
    /// Global screen points, origin at the top left of the main screen.
    var frame: CGRect
    var isEnabled = true
    /// For checkboxes and switches.
    var isOn: Bool?
    /// Can be pressed without moving the pointer.
    var canPress = false
    /// First element after everything inside this one.
    var end: Int = 0
    /// What is in a field, or chosen in a pop-up. Never of a password field.
    var value: String?
    /// How many characters there are in all, when `value` is only the beginning.
    var valueLength: Int?
    var isFocused = false
    /// A password field: never read, never typed in.
    var isSecure = false
    /// A dialog, sheet or alert: what is in it comes first.
    var isDialog = false
    /// Scrolled out of sight. Only there when the whole page was read, for a question.
    var isOutOfView = false
    /// Behind another window of the same app: it can be named, but not seen.
    var isCovered = false

    var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
}

/// What an app shows right now. Elements are in reading order of the window's tree: a box
/// comes first, then everything in it (up to `end`).
nonisolated struct ScreenSnapshot: Equatable, Sendable {
    var appName = ""
    var bundleID: String?
    var pid: Int32 = 0
    var windowTitle = ""
    /// The address of the page in front, in a browser.
    var address: String?
    var elements: [ScreenElement] = []
    /// False when reading stopped at the time or size limit.
    var isComplete = true
    /// False when the app gave no answer: it is still starting, or busy.
    var isAnswering = true
    /// False for an app that only has its menus.
    var hasWindow = true

    var actionable: [ScreenElement] { elements.filter { $0.kind.isActionable && !$0.frame.isEmpty && !$0.isOutOfView } }

    /// Whether a list made of this screen still holds for `now`: the same things to press in
    /// the same order, whatever they contain. A key of a calculator that turns from "AC"
    /// into "C" doesn't matter; a question on top does.
    func hasSameControls(as now: ScreenSnapshot) -> Bool {
        guard pid == now.pid, appName == now.appName, windowTitle == now.windowTitle, address == now.address, now.isAnswering, isComplete, now.isComplete,
              elements.count(where: \.isDialog) == now.elements.count(where: \.isDialog) else { return false }
        let old = actionable, new = now.actionable
        guard !old.isEmpty, old.count == new.count else { return false }
        let renamed = zip(old, new).count { $0.label != $1.label }
        return zip(old, new).allSatisfy { $0.kind == $1.kind } && renamed <= min(2, old.count / 8)
    }

    /// Marks what lies behind another window of the app.
    /// - Parameters:
    ///   - windows: the elements that are windows, the one you are in first.
    ///   - order: the frames of the app's windows on screen, front to back.
    mutating func markCovered(windows: [Int], order: [CGRect]) {
        var left = order.map(Optional.some)
        var depths: [(id: Int, depth: Int)] = []
        for id in windows where elements.indices.contains(id) {
            let frame = elements[id].frame
            guard let depth = left.firstIndex(where: { other in
                other.map { abs($0.minX - frame.minX) <= 2 && abs($0.minY - frame.minY) <= 2 && abs($0.width - frame.width) <= 2 && abs($0.height - frame.height) <= 2 } ?? false
            }) else { continue }
            left[depth] = nil
            depths.append((id, depth))
        }
        for window in depths {
            let above = depths.filter { $0.depth < window.depth }.map { elements[$0.id].frame }
            guard !above.isEmpty else { continue }
            for index in elements.indices where index > window.id && index < elements[window.id].end {
                elements[index].isCovered = above.contains { $0.contains(elements[index].center) }
            }
        }
    }

    /// Names worth telling the speech recogniser about, so it hears "Approve" and not "a proof".
    func vocabulary(limit: Int = 100) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for element in elements where element.kind.isActionable {
            let label = element.label.trimmingCharacters(in: .whitespacesAndNewlines)
            guard (2...40).contains(label.count), label.contains(where: \.isLetter), seen.insert(label.lowercased()).inserted else { continue }
            result.append(label)
            if result.count == limit { break }
        }
        return result
    }

    /// The sentences on the screen, without buttons and menus: what there was to read.
    func gist(limit: Int) -> String {
        var lines: [String] = []
        var length = 0
        var seen: Set<String> = []
        for element in elements where element.kind == .text && element.label.count > 14 && !element.frame.isEmpty {
            guard !ScreenTable.givesOrders(element.label), seen.insert(element.label).inserted else { continue }
            let line = String(element.label.prefix(300))
            guard length + line.count <= limit else { break }
            lines.append(line)
            length += line.count
        }
        return lines.joined(separator: "\n")
    }

    /// All text inside an element, up to `limit` characters. Nil when there is more.
    func text(inside id: Int, limit: Int) -> String? {
        guard elements.indices.contains(id) else { return nil }
        var parts: [String] = []
        var length = 0
        for index in id..<max(elements[id].end, id + 1) where index < elements.count {
            let label = elements[index].label
            guard !label.isEmpty, label != parts.last else { continue }
            parts.append(label)
            length += label.count
            if length > limit { return nil }
        }
        return parts.joined(separator: " ")
    }

    /// The smallest box around an element whose text mentions one of `terms`, with that text.
    func surroundings(of id: Int, mentioning terms: [String], limit: Int = 1200, levels: Int = 12) -> String? {
        guard elements.indices.contains(id) else { return nil }
        var current: Int? = id
        for _ in 0..<levels {
            guard let index = current, let text = text(inside: index, limit: limit) else { return nil }
            if Topic.mentions(terms, in: text) { return text }
            current = elements[index].parent
        }
        return nil
    }
}

/// What a question is about, across Dutch and English.
nonisolated enum Topic {
    private static let families: [Set<String>] = [
        ["merge", "merg", "merging", "samenvoeg", "squash"],
        ["push", "pushen"],
        ["commit"],
        ["deploy", "uitrol", "release", "publish", "publiceer"],
        ["edit", "bewerk", "wijzig", "aanpas", "change"],
        ["run", "uitvoer", "execute", "command"],
        ["read", "lees", "lezen"],
        ["install", "installeer"],
        ["delete", "verwijder", "remove", "wis"],
        ["send", "verstuur", "verzend", "stuur"],
        ["download"], ["upload"],
        ["access", "toegang"],
    ]

    /// "mergen" → every word that means it, as word beginnings.
    static func terms(for topic: String) -> [String] {
        var result: [String] = []
        for word in SpokenText.words(topic) where word.count > 2 {
            let stem = stem(word)
            if let family = families.first(where: { $0.contains { $0 == word || $0 == stem || (stem.count >= 4 && $0.hasPrefix(stem)) || ($0.count >= 4 && word.hasPrefix($0)) } }) {
                result += family.sorted()
            } else {
                result.append(stem)
            }
        }
        return result
    }

    private static func stem(_ word: String) -> String {
        for ending in ["ing", "en", "t", "e", "s"] where word.hasSuffix(ending) && word.count - ending.count >= 4 {
            return String(word.dropLast(ending.count))
        }
        return word
    }

    static func mentions(_ terms: [String], in text: String) -> Bool {
        let words = SpokenText.words(text)
        return terms.contains { term in words.contains { $0 == term || (term.count >= 4 && $0.hasPrefix(term)) } }
    }
}
