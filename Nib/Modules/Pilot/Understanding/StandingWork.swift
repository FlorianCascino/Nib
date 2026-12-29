import Foundation

/// Something Nib does again and again: "elke werkdag om negen uur, lees mijn agenda voor".
nonisolated struct RepeatingCommand: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var spoken: String
    var repeats: SpokenRepeat
    var hour: Int
    var minute: Int
    var commands: [PilotCommand]
    var isOn = true
    /// The next time it is due.
    var next: Date

    init?(spoken: String, repeats: SpokenRepeat, hour: Int, minute: Int, commands: [PilotCommand], now: Date = .now, calendar: Calendar = .current) {
        guard let next = repeats.next(hour: hour, minute: minute, after: now, calendar: calendar) else { return nil }
        self.spoken = spoken
        self.repeats = repeats
        self.hour = hour
        self.minute = minute
        self.commands = commands
        self.next = next
    }

    /// Later than this and it waits for the next time.
    static let grace: TimeInterval = 30 * 60

    mutating func moveOn(after now: Date, calendar: Calendar = .current) {
        next = repeats.next(hour: hour, minute: minute, after: now, calendar: calendar) ?? .distantFuture
    }

    var time: String { String(format: "%d:%02d", hour, minute) }
}

/// Something Nib does when something else happens: "als Murmur klaar is, …".
nonisolated struct WhenOrder: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var spoken: String
    var happening: Happening
    var everyTime: Bool
    var commands: [PilotCommand]
    var isOn = true

    /// Whether what happened is what it waits for.
    func waits(for other: Happening) -> Bool {
        guard isOn else { return false }
        switch (happening, other) {
        case (.finished(let mine), .finished(let theirs)), (.asks(let mine), .asks(let theirs)):
            return SpokenText.normalize(theirs).hasPrefix(SpokenText.normalize(mine))
        default: return happening == other
        }
    }
}

/// A point somebody has to do, out of the notes of a meeting.
nonisolated struct ActionPoint: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var text: String
    var owner: String?
    var from: String

    /// The lines with an empty box, as Murmur writes them: "- [ ] Anna: offerte sturen, vrijdag".
    static func list(in notes: String, from title: String) -> [ActionPoint] {
        notes.split(separator: "\n").compactMap { raw in
            guard let match = raw.firstMatch(of: /^\s*[-*•]\s*\[\s?\]\s*(.+)$/) else { return nil }
            let line = String(match.1).replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces)
            // A name before the colon is one or two words, not half a sentence.
            if let split = line.firstMatch(of: /^([^:]{2,32}):\s+(.+)$/), split.1.split(separator: " ").count <= 3 { return ActionPoint(text: String(split.2), owner: String(split.1), from: title) }
            return ActionPoint(text: line, from: title)
        }
    }
}
