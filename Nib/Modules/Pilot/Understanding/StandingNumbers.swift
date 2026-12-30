import Foundation

/// The numbers while they stay on screen. What is still there keeps its number when the
/// screen changes, so a number you are about to say stays right.
nonisolated struct StandingNumbers: Equatable, Sendable {
    private(set) var things: [Int: ScreenElement] = [:]

    init() {}

    init(_ elements: [ScreenElement], numbers: [Int]) { things = Dictionary(zip(numbers, elements), uniquingKeysWith: { first, _ in first }) }

    /// Which number each of these gets, after the ones there were.
    func numbers(for elements: [ScreenElement]) -> [Int] {
        let fresh = Array(1..<(elements.count + 1))
        guard !things.isEmpty, !elements.isEmpty else { return fresh }
        var old: [Key: [(number: Int, center: CGPoint)]] = [:]
        for (number, element) in things { old[Key(element), default: []].append((number, element.center)) }
        var new: [Key: [Int]] = [:]
        for (index, element) in elements.enumerated() { new[Key(element), default: []].append(index) }

        var result = [Int?](repeating: nil, count: elements.count)
        var moves: [CGPoint] = []
        // The only one with that name, before and now.
        for (key, indices) in new where indices.count == 1 && !key.name.isEmpty {
            guard let before = old[key], before.count == 1 else { continue }
            result[indices[0]] = before[0].number
            let center = elements[indices[0]].center
            moves.append(CGPoint(x: center.x - before[0].center.x, y: center.y - before[0].center.y))
        }
        // How far the page was scrolled, for things that all have the same name.
        let shift = CGPoint(x: Self.middle(moves.map(\.x).filter { $0 != 0 }), y: Self.middle(moves.map(\.y).filter { $0 != 0 }))
        for (key, indices) in new {
            guard var left = old[key], indices.count > 1 || left.count > 1 || key.name.isEmpty else { continue }
            for index in indices {
                let center = elements[index].center
                func distance(_ from: CGPoint) -> Double {
                    min(hypot(center.x - from.x, center.y - from.y), hypot(center.x - from.x - shift.x, center.y - from.y - shift.y))
                }
                guard let nearest = left.indices.min(by: { distance(left[$0].center) < distance(left[$1].center) }), distance(left[nearest].center) <= 12 else { continue }
                result[index] = left.remove(at: nearest).number
            }
        }
        // Another screen altogether: count from 1 again.
        guard result.count(where: { $0 != nil }) * 3 >= elements.count else { return fresh }
        let taken = Set(result.compactMap { $0 })
        var next = 1
        return result.map { number in
            if let number { return number }
            while taken.contains(next) { next += 1 }
            defer { next += 1 }
            return next
        }
    }

    /// Whether this number means the same thing in both.
    func agrees(with other: StandingNumbers, on number: Int) -> Bool {
        guard let mine = things[number], let theirs = other.things[number] else { return false }
        return Key(mine) == Key(theirs)
    }

    /// Counters in a name don't make it another thing.
    private struct Key: Hashable {
        var kind: ElementKind
        var name: String

        init(_ element: ScreenElement) {
            kind = element.kind
            name = element.label.lowercased().filter { !$0.isNumber && !$0.isWhitespace }
        }
    }

    private static func middle(_ values: [CGFloat]) -> CGFloat { values.isEmpty ? 0 : values.sorted()[values.count / 2] }
}
