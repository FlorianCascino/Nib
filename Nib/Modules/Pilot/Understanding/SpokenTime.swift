import Foundation

/// A moment named in speech: "om half vier", "at 3:30 pm", "over tien minuten".
nonisolated enum SpokenTime: Equatable, Sendable {
    /// `isExact` is false for "drie uur", which can be 3:00 or 15:00.
    case clock(hour: Int, minute: Int, isExact: Bool, dayOffset: Int)
    case after(seconds: Int)

    /// The first such moment after `now`.
    func date(after now: Date, calendar: Calendar = .current) -> Date? {
        switch self {
        case .after(let seconds):
            return now.addingTimeInterval(TimeInterval(seconds))
        case .clock(let hour, let minute, let isExact, let dayOffset):
            let today = calendar.startOfDay(for: now)
            guard let day = calendar.date(byAdding: .day, value: dayOffset, to: today) else { return nil }
            let hours = !isExact && (1...11).contains(hour) ? [hour, hour + 12] : (!isExact && hour == 12 ? [12, 24] : [hour])
            for offset in 0...1 where dayOffset == 0 || offset == 0 {
                for candidate in hours {
                    guard let base = calendar.date(byAdding: .day, value: offset + candidate / 24, to: day),
                          let date = calendar.date(bySettingHour: candidate % 24, minute: minute, second: 0, of: base) else { continue }
                    if date > now { return date }
                }
            }
            return nil
        }
    }

    /// Finds a time in the words and says which words it took, day words included.
    static func find(in words: [String]) -> (time: SpokenTime, range: Range<Int>)? {
        for start in words.indices {
            switch words[start] {
            case "om", "at":
                guard var found = clock(at: start + 1, in: words) else { continue }
                var lower = start, upper = start + 1 + found.count
                applyDay(&found.time, words: words, lower: &lower, upper: &upper)
                return (found.time, lower..<upper)
            case "over", "in", "na":
                guard let found = duration(at: start + 1, in: words) else { continue }
                return (.after(seconds: found.seconds), start..<(start + 1 + found.count))
            default:
                continue
            }
        }
        return nil
    }

    private static func applyDay(_ time: inout SpokenTime, words: [String], lower: inout Int, upper: inout Int) {
        func effect(_ word: String) -> (day: Int, evening: Bool)? {
            switch word {
            case "morgen", "tomorrow": (1, false)
            case "vandaag", "today": (0, false)
            case "vanmiddag", "vanavond", "tonight": (0, true)
            default: nil
            }
        }
        var found: (day: Int, evening: Bool)?
        if lower > 0, let before = effect(words[lower - 1]) {
            found = before
            lower -= 1
        } else if upper < words.count, let after = effect(words[upper]) {
            found = after
            upper += 1
        }
        guard let found, case .clock(let hour, let minute, let isExact, _) = time else { return }
        let evening = found.evening && hour < 12
        time = .clock(hour: evening ? hour + 12 : hour, minute: minute,
                      isExact: isExact || evening || (found.day == 1 && hour >= 7), dayOffset: found.day)
    }

    private static func clock(at start: Int, in words: [String]) -> (time: SpokenTime, count: Int)? {
        guard start < words.count else { return nil }
        func word(_ offset: Int) -> String? { start + offset < words.count ? words[start + offset] : nil }
        func number(_ offset: Int) -> (value: Int, count: Int)? { SpokenText.number(at: start + offset, in: words) }

        /// "pm", "am" or "uur" after the time itself.
        func finish(_ hour: Int, _ minute: Int, _ count: Int, exact: Bool = false) -> (time: SpokenTime, count: Int)? {
            var hour = hour, count = count, exact = exact || hour > 12 || hour == 0
            switch word(count) {
            case "uur": count += 1
            case "pm":
                if hour < 12 { hour += 12 }
                exact = true
                count += 1
            case "am":
                if hour == 12 { hour = 0 }
                exact = true
                count += 1
            default: break
            }
            guard (0...24).contains(hour), (0...59).contains(minute) else { return nil }
            return (.clock(hour: hour % 24, minute: minute, isExact: exact, dayOffset: 0), count)
        }
        func before(_ hour: Int) -> Int { hour == 1 ? 12 : hour - 1 }

        if let first = word(0), first.contains(":") {
            let parts = first.split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2 else { return nil }
            // "09:30" is written out in full, "3:30" can still be the afternoon.
            return finish(parts[0], parts[1], 1, exact: first.hasPrefix("0"))
        }
        if word(0) == "half" {
            if word(1) == "past", let hour = number(2) { return finish(hour.value, 30, 2 + hour.count) }
            if let hour = number(1), (1...12).contains(hour.value) { return finish(before(hour.value), 30, 1 + hour.count) }
            return nil
        }
        if word(0) == "kwart" || word(0) == "quarter", let hour = number(2) {
            switch word(1) {
            case "voor", "to": return finish(before(hour.value), 45, 2 + hour.count)
            case "over", "past": return finish(hour.value, 15, 2 + hour.count)
            default: return nil
            }
        }
        guard let first = number(0) else { return nil }
        let next = word(first.count)
        if next == "voor" || next == "over" || next == "to" || next == "past", (1...29).contains(first.value) {
            let isBefore = next == "voor" || next == "to"
            if word(first.count + 1) == "half", let hour = number(first.count + 2), (1...12).contains(hour.value) {
                return finish(before(hour.value), isBefore ? 30 - first.value : 30 + first.value, first.count + 2 + hour.count)
            }
            if let hour = number(first.count + 1) {
                return isBefore ? finish(before(hour.value), 60 - first.value, first.count + 1 + hour.count)
                    : finish(hour.value, first.value, first.count + 1 + hour.count)
            }
        }
        if next == "uur" {
            // "Drie uur dertig", but not "drie uur een half uur overleg".
            if let minute = number(first.count + 1), (2...59).contains(minute.value), !["uur", "minuten", "minuut", "minutes"].contains(word(first.count + 1 + minute.count) ?? "") {
                return finish(first.value, minute.value, first.count + 1 + minute.count)
            }
            return finish(first.value, 0, first.count)
        }
        if next == "o", word(first.count + 1) == "clock" { return finish(first.value, 0, first.count + 2) }
        if next == "oclock" { return finish(first.value, 0, first.count + 1) }
        return finish(first.value, 0, first.count)
    }

    static func duration(at start: Int, in words: [String]) -> (seconds: Int, count: Int)? {
        func word(_ offset: Int) -> String? { start + offset < words.count ? words[start + offset] : nil }
        func unit(_ text: String?) -> Int? {
            switch text {
            case "seconde", "seconden", "second", "seconds": 1
            case "minuut", "minuten", "minuutje", "minute", "minutes": 60
            case "uur", "uren", "uurtje", "hour", "hours": 3600
            default: nil
            }
        }
        let article = ["een", "a", "an"].contains(word(0) ?? "") ? 1 : 0
        if word(article) == "half" || word(article) == "halfuur" {
            if word(article) == "halfuur" { return (1800, article + 1) }
            let extra = ["een", "a", "an"].contains(word(article + 1) ?? "") ? 1 : 0
            if let seconds = unit(word(article + 1 + extra)), seconds > 1 { return (seconds / 2, article + 2 + extra) }
            return nil
        }
        if word(article) == "kwartier" { return (900, article + 1) }
        if let number = SpokenText.number(at: start, in: words), let seconds = unit(word(number.count)) {
            return (number.value * seconds, number.count + 1)
        }
        if article == 1, let seconds = unit(word(1)) { return (seconds, 2) }
        return nil
    }
}
