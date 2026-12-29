import Foundation

/// The words of a sentence twice: comparable, and as they were said ("overleg met Jeroen").
nonisolated struct SentenceWords: Equatable, Sendable {
    private(set) var plain: [String] = []
    private(set) var said: [String] = []

    init(_ text: String) {
        for token in text.split(whereSeparator: \.isWhitespace) {
            for (index, word) in SpokenText.words(String(token)).enumerated() {
                plain.append(word)
                // "e-mail" is two words that were said as one.
                said.append(index == 0 ? String(token) : "")
            }
        }
    }

    var count: Int { plain.count }
    var isEmpty: Bool { plain.isEmpty }

    mutating func remove(_ range: Range<Int>) {
        plain.removeSubrange(range)
        said.removeSubrange(range)
    }

    /// Drops these from the front as long as they are there.
    mutating func dropFirst(while words: Set<String>) {
        while let first = plain.first, words.contains(first) { remove(0..<1) }
    }

    mutating func dropLast(while words: Set<String>) {
        while let last = plain.last, words.contains(last) { remove((count - 1)..<count) }
    }

    /// Takes a phrase out wherever it stands. False when it isn't there.
    @discardableResult
    mutating func take(_ phrase: [String]) -> Bool {
        guard let start = first(of: phrase) else { return false }
        remove(start..<(start + phrase.count))
        return true
    }

    func first(of phrase: [String]) -> Int? {
        guard !phrase.isEmpty, count >= phrase.count else { return nil }
        return (0...(count - phrase.count)).first { Array(plain[$0..<($0 + phrase.count)]) == phrase }
    }

    func has(_ words: String...) -> Bool { !Set(plain).isDisjoint(with: words) }

    /// As it was said, with a capital and without what the sentence ended in.
    var text: String {
        let joined = said.filter { !$0.isEmpty }.joined(separator: " ").trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".,;:!?…")))
        return joined.prefix(1).uppercased() + joined.dropFirst()
    }
}

/// A day, or a few in a row, named in speech: "vrijdag", "3 maart", "volgende week".
nonisolated struct SpokenDay: Equatable, Sendable {
    enum Part: Equatable, Sendable { case morning, afternoon, evening }

    /// Midnight at which it begins.
    var start: Date
    var days = 1
    var part: Part?

    func end(_ calendar: Calendar) -> Date { calendar.date(byAdding: .day, value: days, to: start) ?? start.addingTimeInterval(Double(days) * 86_400) }

    private static let weekdays: [String: Int] = [
        "zondag": 1, "maandag": 2, "dinsdag": 3, "woensdag": 4, "donderdag": 5, "vrijdag": 6, "zaterdag": 7,
        "sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5, "friday": 6, "saturday": 7,
    ]
    private static let months: [String: Int] = [
        "januari": 1, "februari": 2, "maart": 3, "april": 4, "mei": 5, "juni": 6, "juli": 7, "augustus": 8, "september": 9, "oktober": 10, "november": 11, "december": 12,
        "january": 1, "february": 2, "march": 3, "may": 5, "june": 6, "july": 7, "august": 8, "october": 10,
    ]
    private static let parts: [String: Part] = [
        "ochtend": .morning, "ochtends": .morning, "vroeg": .morning, "morning": .morning, "morgens": .morning, "middag": .afternoon, "middags": .afternoon, "afternoon": .afternoon,
        "avond": .evening, "avonds": .evening, "evening": .evening, "night": .evening,
    ]

    /// "maandag" → 2, "vrijdagmiddag" → 6 in the afternoon. "Maandags" is every Monday.
    static func weekday(_ word: String) -> (day: Int, part: Part?)? {
        if let day = weekdays[word] { return (day, nil) }
        for (name, day) in weekdays where word.hasPrefix(name) {
            let rest = String(word.dropFirst(name.count))
            if let part = parts[rest] ?? (rest == "morgen" ? .morning : nil) { return (day, part) }
        }
        return nil
    }

    /// Takes the day out of the sentence, the words that belong to it included.
    static func take(from words: inout SentenceWords, now: Date = .now, calendar: Calendar = .current) -> SpokenDay? {
        for index in words.plain.indices {
            guard let found = find(at: index, in: words.plain, now: now, calendar: calendar) else { continue }
            var range = found.range
            var day = found.day
            // "'s Middags" or "in de ochtend" after it.
            var next = range.upperBound
            while next < words.count, ["in", "de", "the", "s", "at"].contains(words.plain[next]) { next += 1 }
            if day.part == nil, next < words.count, let part = parts[words.plain[next]] {
                day.part = part
                range = range.lowerBound..<(next + 1)
            }
            if range.lowerBound > 0, ["op", "on", "van", "for"].contains(words.plain[range.lowerBound - 1]) { range = (range.lowerBound - 1)..<range.upperBound }
            words.remove(range)
            return day
        }
        return nil
    }

    private static func find(at index: Int, in words: [String], now: Date, calendar: Calendar) -> (day: SpokenDay, range: Range<Int>)? {
        let today = calendar.startOfDay(for: now)
        func word(_ offset: Int) -> String { words.indices.contains(index + offset) ? words[index + offset] : "" }
        func day(_ offset: Int, _ count: Int, days: Int = 1, part: Part? = nil) -> (day: SpokenDay, range: Range<Int>)? {
            calendar.date(byAdding: .day, value: offset, to: today).map { (SpokenDay(start: $0, days: days, part: part), index..<(index + count)) }
        }
        /// Days since Monday.
        let sinceMonday = (calendar.component(.weekday, from: now) + 5) % 7

        switch word(0) {
        case "vandaag", "today": return day(0, 1)
        case "vanochtend", "vanmorgen": return day(0, 1, part: .morning)
        case "vanmiddag": return day(0, 1, part: .afternoon)
        case "vanavond", "tonight": return day(0, 1, part: .evening)
        case "morgenochtend", "morgenvroeg": return day(1, 1, part: .morning)
        case "morgenmiddag": return day(1, 1, part: .afternoon)
        case "morgenavond": return day(1, 1, part: .evening)
        case "overmorgen": return day(2, 1)
        case "day" where word(1) == "after" && word(2) == "tomorrow": return day(2, 3)
        case "morgen", "tomorrow":
            if let part = parts[word(1)] { return day(1, 2, part: part) }
            return day(1, 1)
        case "over", "in":
            guard let number = SpokenText.number(at: index + 1, in: words) ?? (["een", "a", "n"].contains(word(1)) ? (1, 1) : nil) else { return nil }
            switch word(1 + number.count) {
            case "dag", "dagen", "day", "days": return day(number.value, 2 + number.count)
            case "week", "weken", "weeks": return day(number.value * 7, 2 + number.count)
            default: return nil
            }
        case "volgende", "komende", "next", "coming", "aankomende":
            if word(1) == "week" {
                // "Volgende week vrijdag"
                let next = word(2) == "op" || word(2) == "on" ? 3 : 2
                if let found = weekday(word(next)) { return day(7 - sinceMonday + (found.day + 5) % 7, next + 1, part: found.part) }
                return day(7 - sinceMonday, 2, days: 7)
            }
            if word(1) == "weekend" { return day(5 - sinceMonday + (sinceMonday >= 5 ? 7 : 0), 2, days: 2) }
            guard let found = weekday(word(1)) else { return nil }
            return day(ahead(to: found.day, now, calendar), 2, part: found.part)
        case "deze", "this":
            if word(1) == "week" { return day(0, 2, days: 7 - sinceMonday) }
            if let part = parts[word(1)] { return day(0, 2, part: part) }
            if let found = weekday(word(1)) { return day(ahead(to: found.day, now, calendar), 2, part: found.part) }
            fallthrough
        case "dit", "het", "the":
            guard word(1) == "weekend" else { return nil }
            return day(max(5 - sinceMonday, 0), 2, days: sinceMonday == 6 ? 1 : 2)
        default: break
        }

        if let found = weekday(word(0)) {
            // "Vrijdag over een week", "vrijdag volgende week"
            if ["volgende", "next"].contains(word(1)), word(2) == "week" { return day(7 - sinceMonday + (found.day + 5) % 7, 3, part: found.part) }
            return day(ahead(to: found.day, now, calendar), 1, part: found.part)
        }

        // "3 maart", "3 maart 2027", "march 3rd", "de 15e"
        func date(_ dayNumber: Int, _ month: Int, _ count: Int) -> (day: SpokenDay, range: Range<Int>)? {
            guard (1...31).contains(dayNumber) else { return nil }
            var count = count
            var year: Int?
            if let said = Int(word(count)), (2000...2100).contains(said) { year = said; count += 1 }
            var parts = DateComponents(year: year ?? calendar.component(.year, from: now), month: month, day: dayNumber)
            guard var date = calendar.date(from: parts), calendar.component(.day, from: date) == dayNumber else { return nil }
            if year == nil, date < today {
                parts.year = calendar.component(.year, from: now) + 1
                guard let next = calendar.date(from: parts) else { return nil }
                date = next
            }
            return (SpokenDay(start: date), index..<(index + count))
        }
        if let month = months[word(0)], let number = ordinal(word(1)), word(0) != "mei" || Int(word(1)) != nil { return date(number.value, month, 2) }
        if let number = ordinal(word(0)) {
            if let month = months[word(1)] { return date(number.value, month, 2) }
            if word(1) == "of", let month = months[word(2)] { return date(number.value, month, 3) }
            // "De 15e": this month or the next.
            if number.isOrdinal, index > 0, ["de", "the"].contains(words[index - 1]), let next = calendar.nextDate(after: today.addingTimeInterval(-1), matching: DateComponents(day: number.value), matchingPolicy: .nextTime) {
                return (SpokenDay(start: calendar.startOfDay(for: next)), (index - 1)..<(index + 1))
            }
        } else if let number = SpokenText.number(at: index, in: words), let month = months[word(number.count)] {
            return date(number.value, month, number.count + 1)
        }
        return nil
    }

    /// The same day as today is meant a week from now: otherwise one says "vandaag".
    private static func ahead(to weekday: Int, _ now: Date, _ calendar: Calendar) -> Int {
        let distance = (weekday - calendar.component(.weekday, from: now) + 7) % 7
        return distance == 0 ? 7 : distance
    }

    /// "3", "3e", "3rd", "15de"
    private static func ordinal(_ word: String) -> (value: Int, isOrdinal: Bool)? {
        if let value = Int(word) { return (1...31).contains(value) ? (value, false) : nil }
        guard let match = word.wholeMatch(of: /(\d{1,2})(?:e|de|ste|st|nd|rd|th)/), let value = Int(match.1), (1...31).contains(value) else { return nil }
        return (value, true)
    }
}

/// When something is: the day, the time and how long, taken out of a sentence.
nonisolated struct SpokenPlan: Equatable, Sendable {
    var start: Date
    var hasTime = false
    var hasDay = false
    var minutes: Int?
    /// More than one day, such as "volgende week".
    var days = 1

    /// Nil when the sentence names no moment; then nothing is taken out.
    static func take(from words: inout SentenceWords, now: Date = .now, calendar: Calendar = .current) -> SpokenPlan? {
        var rest = words
        let day = SpokenDay.take(from: &rest, now: now, calendar: calendar)
        var plan = SpokenPlan(start: day?.start ?? calendar.startOfDay(for: now), hasDay: day != nil, days: day?.days ?? 1)

        // "Van tien tot elf", "from 10 to 11:30"
        if let range = hours(in: rest) {
            rest.remove(range.words)
            guard let start = moment(range.from, on: day, now: now, calendar), var end = moment(range.to, on: SpokenDay(start: calendar.startOfDay(for: start)), now: start, calendar) else { return nil }
            // "Van half twaalf tot een": the end comes after the start.
            while end <= start, end < start.addingTimeInterval(43_200) { end = end.addingTimeInterval(43_200) }
            plan.start = start
            plan.hasTime = true
            plan.minutes = min(Int(end.timeIntervalSince(start) / 60), 24 * 60)
        } else {
            // How long comes first: "om drie uur een half uur overleg".
            if let time = time(in: rest, afterDay: day != nil) {
                rest.remove(time.range)
                guard let start = moment(time.time, on: day, now: now, calendar) else { return nil }
                plan.start = start
                plan.hasTime = true
            }
            plan.minutes = takeLength(&rest)
        }
        guard plan.hasTime || plan.hasDay else { return nil }
        if !plan.hasTime, let part = day?.part {
            plan.start = calendar.date(bySettingHour: part == .morning ? 9 : part == .afternoon ? 13 : 19, minute: 0, second: 0, of: plan.start) ?? plan.start
            plan.hasTime = true
        }
        words = rest
        return plan
    }

    private static func time(in words: SentenceWords, afterDay: Bool) -> (time: SpokenTime, range: Range<Int>)? {
        if let found = SpokenTime.find(in: words.plain) { return found }
        // "Vrijdag 15:00", "morgen tien uur": without "om" only in full or with a day.
        for index in words.plain.indices {
            let isWritten = words.plain[index].contains(":")
            guard isWritten || (afterDay && index + 1 < words.count && words.plain[index + 1] == "uur" && (index == 0 || !["een", "van", "voor", "a"].contains(words.plain[index - 1]))) else { continue }
            guard let found = SpokenTime.find(in: ["om"] + words.plain[index...]), found.range.lowerBound == 0 else { continue }
            return (found.time, index..<(index + found.range.count - 1))
        }
        return nil
    }

    private static func hours(in words: SentenceWords) -> (from: SpokenTime, to: SpokenTime, words: Range<Int>)? {
        for index in words.plain.indices where ["van", "from", "tussen", "between"].contains(words.plain[index]) {
            guard let first = SpokenTime.find(in: ["om"] + words.plain[(index + 1)...]), first.range.lowerBound == 0 else { continue }
            let middle = index + first.range.count
            guard middle < words.count, ["tot", "to", "en", "and", "until", "till"].contains(words.plain[middle]), middle + 1 < words.count,
                  let second = SpokenTime.find(in: ["om"] + words.plain[(middle + 1)...]), second.range.lowerBound == 0 else { continue }
            return (first.time, second.time, index..<(middle + second.range.count))
        }
        return nil
    }

    /// "Drie uur" on a working day is in the afternoon, "negen uur" in the morning.
    private static func moment(_ time: SpokenTime, on day: SpokenDay?, now: Date, _ calendar: Calendar) -> Date? {
        guard let day else { return time.date(after: now, calendar: calendar) }
        guard case .clock(var hour, let minute, let isExact, _) = time else { return time.date(after: now, calendar: calendar) }
        if !isExact, hour < 12 {
            switch day.part {
            case .morning: break
            case .afternoon, .evening: hour += 12
            case nil: if hour < 7 { hour += 12 }
            }
        }
        guard var date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day.start) else { return nil }
        // "Vandaag om acht uur", said at noon.
        if !isExact, date < now, hour < 12, let later = calendar.date(byAdding: .hour, value: 12, to: date), later > now { date = later }
        return date
    }

    /// Takes "van een half uur", "anderhalf uur" or "een uur lang" out, in minutes.
    private static func takeLength(_ words: inout SentenceWords) -> Int? {
        for index in words.plain.indices {
            var found: (minutes: Int, count: Int)?
            if words.plain[index] == "anderhalf", index + 1 < words.count, words.plain[index + 1].hasPrefix("uur") { found = (90, 2) }
            else if let duration = SpokenTime.duration(at: index, in: words.plain) { found = (duration.seconds / 60, duration.count) }
            guard let found, found.minutes > 0 else { continue }
            var lower = index, upper = index + found.count
            if lower > 0, ["van", "voor", "for", "of"].contains(words.plain[lower - 1]) { lower -= 1 }
            if upper < words.count, ["lang", "long"].contains(words.plain[upper]) { upper += 1 }
            words.remove(lower..<upper)
            return found.minutes
        }
        return nil
    }
}

/// On which days something comes back: "elke werkdag", "iedere maandag en donderdag".
nonisolated struct SpokenRepeat: Equatable, Codable, Sendable {
    /// 1 is Sunday, as the calendar counts.
    var weekdays: Set<Int>

    static let everyDay = SpokenRepeat(weekdays: Set(1...7))
    static let workdays = SpokenRepeat(weekdays: Set(2...6))

    static func take(from words: inout SentenceWords) -> SpokenRepeat? {
        let plain = words.plain
        for index in plain.indices {
            let word = plain[index]
            func done(_ count: Int, _ result: SpokenRepeat) -> SpokenRepeat {
                words.remove(index..<(index + count))
                return result
            }
            if ["dagelijks", "daily", "everyday"].contains(word) { return done(1, everyDay) }
            if ["doordeweeks", "weekdays"].contains(word) { return done(1, workdays) }
            if word.hasSuffix("s"), let day = SpokenDay.weekday(String(word.dropLast())), day.part == nil { return done(1, SpokenRepeat(weekdays: [day.day])) }
            guard ["elke", "iedere", "every", "each", "alle"].contains(word), index + 1 < plain.count else { continue }
            switch plain[index + 1] {
            case "dag", "day", "ochtend", "morning", "avond", "evening", "middag", "afternoon", "dagen": return done(2, everyDay)
            case "werkdag", "werkdagen", "doordeweekse", "weekday", "workday": return done(plain.indices.contains(index + 2) && plain[index + 2] == "dag" ? 3 : 2, workdays)
            case "week", "weekend": if plain[index + 1] == "weekend" { return done(2, SpokenRepeat(weekdays: [1, 7])) }
            default: break
            }
            var days: Set<Int> = []
            var next = index + 1
            while next < plain.count {
                if let day = SpokenDay.weekday(plain[next]) { days.insert(day.day); next += 1; continue }
                guard ["en", "and", "elke", "iedere", "every"].contains(plain[next]), !days.isEmpty, next + 1 < plain.count, SpokenDay.weekday(plain[next + 1]) != nil else { break }
                next += 1
            }
            if !days.isEmpty { return done(next - index, SpokenRepeat(weekdays: days)) }
        }
        return nil
    }

    /// The first moment after `now` on one of the days.
    func next(hour: Int, minute: Int, after now: Date, calendar: Calendar = .current) -> Date? {
        let today = calendar.startOfDay(for: now)
        for offset in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today), weekdays.contains(calendar.component(.weekday, from: day)),
                  let date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day), date > now else { continue }
            return date
        }
        return nil
    }

    var title: String {
        if weekdays.count == 7 { return "Every day" }
        if weekdays == Self.workdays.weekdays { return "Every workday" }
        if weekdays == [1, 7] { return "Every weekend" }
        let names = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        return "Every " + [2, 3, 4, 5, 6, 7, 1].filter(weekdays.contains).map { names[$0 - 1] }.joined(separator: " and ")
    }
}
