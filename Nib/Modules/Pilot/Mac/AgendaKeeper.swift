import EventKit

/// The calendar and reminders of this Mac, through macOS itself: no app to open and no
/// buttons to look for. macOS asks once whether Nib may.
@MainActor
final class AgendaKeeper {
    enum Answer {
        case text(String)
        case done(String)
        case failed(String)
        /// Shown first; only a yes adds it.
        case ask(String, () async -> Answer)
    }

    private let store = EKEventStore()
    /// Take away again what was added, the last one at the end.
    private var undos: [() -> Bool] = []

    /// How much was added since Nib started.
    var count: Int { undos.count }

    /// Takes away everything that was added after the first `count`. The number that went.
    func undo(downTo count: Int) -> Int {
        var gone = 0
        while undos.count > max(count, 0) { if undos.removeLast()() { gone += 1 } }
        return gone
    }

    func handle(_ request: AgendaRequest, isDutch: Bool) async -> Answer {
        switch request {
        case .show(let from, let days):
            guard await mayUseCalendar() else { return .failed(Self.noAccess("Calendars", isDutch)) }
            return .text(planned(from, days: days, isDutch: isDutch))
        case .next:
            guard await mayUseCalendar() else { return .failed(Self.noAccess("Calendars", isDutch)) }
            return .text(nextUp(isDutch: isDutch))
        case .add(let title, let start, let minutes, let isAllDay):
            guard await mayUseCalendar() else { return .failed(Self.noAccess("Calendars", isDutch)) }
            guard let question = question(title, start, minutes, isAllDay: isAllDay, isDutch: isDutch) else { return .failed(Self.noCalendar(isDutch)) }
            return .ask(question) { [weak self] in self?.insert(title, start, minutes, isAllDay: isAllDay, isDutch: isDutch) ?? .failed("Stopped") }
        case .remind(let text, let due, let hasTime, let list):
            guard await mayUseReminders() else { return .failed(Self.noAccess("Reminders", isDutch)) }
            let lists = store.calendars(for: .reminder)
            let named = list.flatMap { name in Self.match(name, in: lists.map(\.title)) }.flatMap { title in lists.first { $0.title == title } }
            guard let target = named ?? store.defaultCalendarForNewReminders() else { return .failed(isDutch ? "Er is geen lijst met herinneringen op deze Mac" : "There is no reminders list on this Mac") }
            let reminder = EKReminder(eventStore: store)
            reminder.title = text
            reminder.calendar = target
            if let due {
                reminder.dueDateComponents = Calendar.current.dateComponents(hasTime ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day], from: due)
                if hasTime { reminder.addAlarm(EKAlarm(absoluteDate: due)) }
            }
            do { try store.save(reminder, commit: true) } catch { return .failed(error.localizedDescription) }
            undos.append { [weak self] in (try? self?.store.remove(reminder, commit: true)) != nil }
            let moment = due.map { ", " + Self.when($0, $0, isAllDay: !hasTime) } ?? ""
            let missing = list != nil && named == nil ? (isDutch ? " (een lijst “\(list ?? "")” is er niet)" : " (there is no list “\(list ?? "")”)") : ""
            return .done(isDutch ? "In “\(target.title)” gezet: \(text)\(moment)\(missing)" : "Added to “\(target.title)”: \(text)\(moment)\(missing)")
        case .reminders(let list):
            guard await mayUseReminders() else { return .failed(Self.noAccess("Reminders", isDutch)) }
            let lists = store.calendars(for: .reminder)
            let named = list.flatMap { name in Self.match(name, in: lists.map(\.title)) }.flatMap { title in lists.first { $0.title == title } }
            if let list, named == nil { return .failed(isDutch ? "Er is geen lijst “\(list)” in Herinneringen" : "There is no list “\(list)” in Reminders") }
            let open = await openReminders(in: named.map { [$0] })
            guard !open.isEmpty else { return .text(isDutch ? "Daar staat niets meer open." : "Nothing is left open there.") }
            return .text(open.prefix(12).map { item in "• \(item.title)" + (item.due.map { " (\(Self.when($0, $0, isAllDay: true)))" } ?? "") }.joined(separator: "\n") + (open.count > 12 ? "\n… +\(open.count - 12)" : ""))
        }
    }

    // MARK: Appointments

    /// What to ask before adding it, with what is there already. Nil without a calendar.
    private func question(_ title: String, _ start: Date, _ minutes: Int, isAllDay: Bool, isDutch: Bool) -> String? {
        guard let calendar = store.defaultCalendarForNewEvents else { return nil }
        let end = start.addingTimeInterval(Double(minutes) * 60)
        let other = isAllDay ? nil : events(from: start, to: end).first { !$0.isAllDay && $0.startDate < end && $0.endDate > start }
        let question = "“\(title)”, \(Self.when(start, end, isAllDay: isAllDay)), " + (isDutch ? "in agenda “\(calendar.title)”?" : "in calendar “\(calendar.title)”?")
        guard let other else { return question }
        return question + (isDutch ? " Let op: dan heb je al “\(other.title ?? "")”." : " Careful: you already have “\(other.title ?? "")” then.")
    }

    private func insert(_ title: String, _ start: Date, _ minutes: Int, isAllDay: Bool, isDutch: Bool) -> Answer {
        guard let calendar = store.defaultCalendarForNewEvents else { return .failed(Self.noCalendar(isDutch)) }
        let end = start.addingTimeInterval(Double(minutes) * 60)
        let event = EKEvent(eventStore: store)
        event.title = title
        event.startDate = start
        event.endDate = isAllDay ? end.addingTimeInterval(-60) : end
        event.isAllDay = isAllDay
        event.calendar = calendar
        do { try store.save(event, span: .thisEvent) } catch { return .failed(error.localizedDescription) }
        undos.append { [weak self] in (try? self?.store.remove(event, span: .thisEvent)) != nil }
        return .done(isDutch ? "In je agenda gezet: \(title)" : "Added to your calendar: \(title)")
    }

    private static func noCalendar(_ isDutch: Bool) -> String { isDutch ? "Er is geen agenda op deze Mac om iets in te zetten" : "There is no calendar on this Mac to put it in" }

    // MARK: For a task

    /// The gate's question, better: with the calendar's name and what is there already.
    func question(for step: AgentStep, isDutch: Bool) async -> String? {
        guard case .event(let title, let start, let minutes) = step, let moment = WrittenMoment(start), await mayUseCalendar() else { return nil }
        return question(title, moment.date, moment.hasTime ? minutes : 1440, isAllDay: !moment.hasTime, isDutch: isDutch)
    }

    /// Adds what a model planned; the person said yes to an appointment before this.
    func add(_ step: AgentStep, isDutch: Bool) async -> StepOutcome {
        let answer: Answer
        switch step {
        case .event(let title, let start, let minutes):
            guard let moment = WrittenMoment(start) else { return .failed("write the moment as 2026-12-30 10:00") }
            guard await mayUseCalendar() else { return .failed(Self.noAccess("Calendars", isDutch)) }
            answer = insert(title, moment.date, moment.hasTime ? minutes : 1440, isAllDay: !moment.hasTime, isDutch: isDutch)
        case .remind(let text, let due):
            let moment = due.flatMap { WrittenMoment($0) }
            guard due == nil || moment != nil else { return .failed("write the moment as 2026-12-30 09:00") }
            answer = await handle(.remind(text: text, due: moment?.date, hasTime: moment?.hasTime ?? false, list: nil), isDutch: isDutch)
        default: return .failed("that isn't for the calendar")
        }
        switch answer {
        case .done, .text: return .did
        case .failed(let reason): return .failed(reason)
        case .ask: return .failed("that needs a yes first")
        }
    }

    func planned(from: String, days: Int, isDutch: Bool) async -> String? {
        guard let moment = WrittenMoment(from), await mayUseCalendar() else { return nil }
        return planned(Calendar.current.startOfDay(for: moment.date), days: days, isDutch: isDutch)
    }

    // MARK: Reading

    private func events(from: Date, to: Date) -> [EKEvent] {
        store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: nil)).sorted { $0.startDate < $1.startDate }
    }

    /// The days as text, for a person and for a model.
    func planned(_ from: Date, days: Int, isDutch: Bool) -> String {
        let calendar = Calendar.current
        let end = calendar.date(byAdding: .day, value: min(max(days, 1), 31), to: from) ?? from
        let found = events(from: from, to: end).prefix(60)
        let first = from.formatted(.dateTime.weekday(.wide).day().month(.wide))
        guard !found.isEmpty else {
            return isDutch ? "Er staat niets gepland \(days > 1 ? "in die dagen" : "op \(first)") in de agenda's van deze Mac." : "Nothing is planned \(days > 1 ? "in those days" : "on \(first)") in the calendars of this Mac."
        }
        var lines: [String] = []
        for (day, items) in Dictionary(grouping: found, by: { calendar.startOfDay(for: max($0.startDate, from)) }).sorted(by: { $0.key < $1.key }) {
            lines.append(day.formatted(.dateTime.weekday(.wide).day().month(.wide)).capitalized)
            lines += items.map(Self.line)
        }
        return lines.joined(separator: "\n")
    }

    private static func line(_ event: EKEvent) -> String {
        let time = event.isAllDay ? "•" : "\(event.startDate.formatted(date: .omitted, time: .shortened))–\(event.endDate.formatted(date: .omitted, time: .shortened))"
        let place = event.location.map { $0.contains("http") || $0.isEmpty ? "" : " (\($0.prefix(40).replacingOccurrences(of: "\n", with: ", ")))" } ?? ""
        return "\(time) \(event.title ?? "")\(place)"
    }

    private func nextUp(isDutch: Bool) -> String {
        let now = Date.now
        guard let event = events(from: now, to: now.addingTimeInterval(30 * 86_400)).first(where: { !$0.isAllDay && $0.startDate > now }) else {
            return isDutch ? "De komende maand staat er niets gepland in de agenda's van deze Mac." : "Nothing is planned in the coming month in the calendars of this Mac."
        }
        return "\(event.title ?? ""): \(Self.when(event.startDate, event.endDate, isAllDay: false)), \(event.startDate.formatted(.relative(presentation: .named)))"
    }

    private nonisolated struct Item: Sendable { var title: String; var due: Date? }

    private func openReminders(in lists: [EKCalendar]?) async -> [Item] {
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: lists)
        return await withCheckedContinuation { result in
            store.fetchReminders(matching: predicate) { @Sendable found in
                let items = (found ?? []).map { Item(title: $0.title ?? "", due: $0.dueDateComponents.flatMap { Calendar.current.date(from: $0) }) }
                result.resume(returning: items.sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) })
            }
        }
    }

    // MARK: Access

    private func mayUseCalendar() async -> Bool {
        if EKEventStore.authorizationStatus(for: .event) == .fullAccess { return true }
        return await withCheckedContinuation { result in store.requestFullAccessToEvents { @Sendable isAllowed, _ in result.resume(returning: isAllowed) } }
    }

    private func mayUseReminders() async -> Bool {
        if EKEventStore.authorizationStatus(for: .reminder) == .fullAccess { return true }
        return await withCheckedContinuation { result in store.requestFullAccessToReminders { @Sendable isAllowed, _ in result.resume(returning: isAllowed) } }
    }

    private static func noAccess(_ page: String, _ isDutch: Bool) -> String {
        isDutch ? "Nib mag er niet bij. Zet Nib aan in Systeeminstellingen → Privacy en beveiliging → \(page == "Calendars" ? "Agenda's" : "Herinneringen")." : "Nib has no access. Turn Nib on in System Settings → Privacy & Security → \(page)."
    }

    // MARK: Words

    static func when(_ start: Date, _ end: Date, isAllDay: Bool) -> String {
        let day = start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        if isAllDay { return day }
        let from = start.formatted(date: .omitted, time: .shortened)
        return end > start ? "\(day) \(from)–\(end.formatted(date: .omitted, time: .shortened))" : "\(day) \(from)"
    }

    /// "boodschappen" finds "Boodschappenlijst", "shopping" finds "Shopping".
    nonisolated static func match(_ name: String, in titles: [String]) -> String? {
        let wanted = SpokenText.normalize(name)
        return titles.first { SpokenText.normalize($0) == wanted }
            ?? titles.first { SpokenText.normalize($0).hasPrefix(wanted) || SpokenText.normalize($0).contains(" " + wanted) }
            ?? titles.map { ($0, SpokenText.similarity(SpokenText.normalize($0), wanted)) }.filter { $0.1 >= 0.75 }.max { $0.1 < $1.1 }?.0
    }
}
