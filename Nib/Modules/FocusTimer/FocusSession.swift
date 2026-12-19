import Foundation
import SwiftData

/// One finished or stopped timer session, for stats.
@Model
nonisolated final class FocusSession {
    var id: UUID = UUID()
    var kindRaw: String = TimerKind.focus.rawValue
    var start: Date = Date.now
    var end: Date = Date.now
    var completed: Bool = false
    var label: String = ""

    init(_ session: TimerEngine.Session) {
        self.kindRaw = session.kind.rawValue
        self.start = session.start
        self.end = session.end
        self.completed = session.completed
        self.label = session.label
    }

    var kind: TimerKind { TimerKind(rawValue: kindRaw) ?? .focus }
}

/// Today's and the last 7 days' focus totals.
struct FocusStats: Equatable {
    struct Day: Equatable, Identifiable {
        var date: Date
        var sessions: Int
        var minutes: Int
        var id: Date { date }
    }

    var todaySessions: Int
    var todayMinutes: Int
    /// Oldest first, ending today.
    var lastSevenDays: [Day]

    /// Counts completed focus sessions only.
    static func make(from sessions: [(kind: TimerKind, start: Date, end: Date, completed: Bool)],
                     now: Date, calendar: Calendar = .current) -> FocusStats {
        let today = calendar.startOfDay(for: now)
        let days = (0..<7).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        var totals: [Date: (Int, TimeInterval)] = [:]
        for session in sessions where session.kind == .focus && session.completed {
            let day = calendar.startOfDay(for: session.start)
            let current = totals[day] ?? (0, 0)
            totals[day] = (current.0 + 1, current.1 + session.end.timeIntervalSince(session.start))
        }
        let list = days.map { day in
            Day(date: day, sessions: totals[day]?.0 ?? 0, minutes: Int(((totals[day]?.1 ?? 0) / 60).rounded()))
        }
        return FocusStats(todaySessions: list.last?.sessions ?? 0,
                          todayMinutes: list.last?.minutes ?? 0,
                          lastSevenDays: list)
    }
}
