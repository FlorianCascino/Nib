import Foundation

/// What one order came to.
nonisolated struct WorkReply: Equatable, Sendable {
    var isGood = true
    /// What it did, or why not; for `calc` and `count` the result.
    var text = ""

    static func good(_ text: String = "") -> WorkReply { WorkReply(isGood: true, text: text) }
    static func bad(_ text: String) -> WorkReply { WorkReply(isGood: false, text: text) }
}

/// A document in one of the apps, as the desk sees it.
@MainActor
protocol WorkHands: AnyObject {
    func read() async throws -> WorkPage
    func perform(_ order: WorkOrder) async -> WorkReply
    /// A question before something is taken away that the person didn't name.
    func confirm(_ question: String) async -> Bool
}

/// Does a task in a document: the model writes orders, and each one is carried out as soon
/// as its line is complete, so you see the slides appear.
@MainActor
final class WorkDesk {
    enum Result: Equatable, Sendable {
        case done(String), answer(String), failed(String), stopped
        /// Needs menus or another app: something for the ordinary way of working.
        case hands
    }

    struct Limits: Sendable {
        var turns = 5
        var orders = 90
        var lines = 40
    }

    typealias Think = (_ chat: [ChatMessage], _ grammar: String, _ maxLines: Int) -> AsyncThrowingStream<PlanPiece, Error>

    let app: WorkApp
    let request: TaskRequest
    private let hands: any WorkHands
    private let think: Think
    private let limit: Int
    private let limits: Limits
    private(set) var isStopped = false
    /// How many changes were made, for taking them back.
    private(set) var changes = 0
    private(set) var pace = ModelSpeed()
    /// The numbers of what was put in a group, as the page has them now.
    private var grouped: Set<Int> = []

    var source: AgentDocument?
    var remembered: [String] = []
    var previous: String?
    var today = ""
    var onStep: ((StepRecord) -> Void)?
    var onThinking: ((Bool) -> Void)?

    /// - Parameter limit: how many characters of document the model can take in.
    init(app: WorkApp, request: TaskRequest, hands: any WorkHands, limit: Int, limits: Limits = Limits(), think: @escaping Think) {
        self.app = app
        self.request = request
        self.hands = hands
        self.limit = limit
        self.limits = limits
        self.think = think
    }

    func stop() { isStopped = true }

    func run() async -> Result {
        var page: WorkPage
        do { page = try await hands.read() } catch { return .failed(error.localizedDescription) }
        guard !isStopped else { return .stopped }
        var numbers = WorkNumbers(count: Self.count(page))
        var chat: [ChatMessage] = [.system(WorkPrompt.system(app)),
                                   .user(WorkPrompt.opening(page, task: request.text, isQuestion: request.isQuestion, source: source, remembered: remembered, previous: previous, today: today, limit: limit))]
        var done: [String] = [], ordered = 0, empty = 0, isReminded = false
        grouped = []
        for turn in 0..<limits.turns {
            var results: [String] = [], problems: [String] = [], answer = "", ending: WorkOrder?, isCut = false, hasWork = false
            onThinking?(true)
            do {
                var splitter = LineSplitter()
                reading: for try await piece in think(chat, WorkLanguage.grammar(app, maxLines: limits.lines), limits.lines) {
                    if isStopped { return .stopped }
                    var lines: [String] = []
                    switch piece {
                    case .text(let text):
                        answer += text
                        lines = splitter.add(text)
                    case .speed(let speed): pace = speed
                    case .cutOff: isCut = true
                    }
                    for line in lines {
                        if let end = await carryOut(line) { ending = end; break reading }
                        if ordered >= limits.orders { break reading }
                    }
                }
                if ending == nil, !isCut, let last = splitter.finish() { ending = await carryOut(last) }
            } catch {
                if isStopped { return .stopped }
                return .failed(error.localizedDescription)
            }
            if isStopped { return .stopped }

            // Grouping isn't finished while some are still loose.
            if ending?.verb == .done, app == .figma, !isReminded, let left = loose(in: page) {
                isReminded = true
                problems.append("Not in a group yet: \(left). Put each of them in a group that fits, or in one of their own")
            }
            if let ending, problems.isEmpty || turn == limits.turns - 1 {
                switch ending.verb {
                case .hands where changes == 0: return .hands
                case .fail where changes == 0: return .failed(ending.texts.first ?? "It can't be done")
                // Said "done" without having done or answered anything: once more.
                case .done where changes == 0 && results.isEmpty && !hasWork && turn == 0 && !request.isQuestion:
                    problems.append("Nothing has changed yet. Carry out the task, or write hands when it needs a menu or another app.")
                case .answer: return .answer(ending.texts.first ?? "")
                default: return .done(ending.texts.first ?? summary(done))
                }
            }
            if ordered >= limits.orders { return .done(summary(done)) }
            // Everything done, and it only forgot to say so.
            if !hasWork, problems.isEmpty, results.isEmpty {
                empty += 1
                if changes > 0 { return .done(summary(done)) }
                if empty > 1 { return .failed(SpokenLanguage.isDutch(request.text) ? "Het model wist niet wat het moest doen" : "The model didn't know what to do") }
            }
            chat.append(.assistant(answer.trimmingCharacters(in: .whitespacesAndNewlines)))
            // After changes the numbers may have moved on; a new look keeps them right.
            var now: String?
            if changes > 0, let fresh = try? await hands.read() {
                page = fresh
                grouped = []
                numbers = WorkNumbers(count: Self.count(page))
                now = page.text(limit: min(limit / 3, 6000))
            }
            chat.append(.user(WorkPrompt.next(results: results, problems: problems, page: now)))

            /// Nil when there is more to come.
            func carryOut(_ line: String) async -> WorkOrder? {
                guard let written = WorkLanguage.parse(line, in: app) else {
                    problems.append("\(line.prefix(120)): not a line I know, or a part is missing")
                    return nil
                }
                if written.ends { return written }
                hasWork = true
                ordered += 1
                if app == .figma, written.verb == .sticky, let known = Self.known(written.texts, in: page) {
                    problems.append("\(line.prefix(120)): these are there already, as number \(known). Use group, colour or text with those numbers")
                    return nil
                }
                let order = Self.whole(written, in: page)
                guard let placed = place(order, &numbers) else {
                    problems.append("\(line.prefix(120)): there is no such number")
                    return nil
                }
                if order.removes, !isAskedToRemove {
                    guard await hands.confirm(Self.question(order, in: page, isDutch: SpokenLanguage.isDutch(request.text))) else {
                        problems.append("\(line.prefix(120)): the person doesn't want that")
                        return nil
                    }
                }
                var step = StepRecord(text: order.summary)
                onThinking?(false)
                onStep?(step)
                let started = Date.now
                let reply = await hands.perform(placed)
                step.duration = Date.now.timeIntervalSince(started)
                step.state = reply.isGood ? .done : .failed
                if order.verb == .calc, reply.isGood { step.text += " → \(reply.text.prefix(60))" }
                onStep?(step)
                if !reply.isGood { problems.append("\(line.prefix(120)): \(reply.text)") }
                else if order.changes {
                    changes += 1
                    done.append(step.text)
                    if order.verb == .group { grouped.formUnion(order.numbers) }
                }
                else { results.append("\(order.texts.first ?? order.place) → \(reply.text)") }
                return nil
            }
        }
        return changes > 0 ? .done(summary(done)) : .failed(SpokenLanguage.isDutch(request.text) ? "Dat lukte niet na een paar keer proberen" : "That didn't work after a few tries")
    }

    /// The stickies that no group took, when some were grouped.
    private func loose(in page: WorkPage) -> String? {
        guard !grouped.isEmpty else { return nil }
        let left = page.items.filter { $0.kind.hasPrefix("sticky") && $0.group.isEmpty }.compactMap { Int($0.id) }.filter { !grouped.contains($0) }
        return left.isEmpty || left.count > page.items.count / 2 ? nil : left.map(String.init).joined(separator: ", ")
    }

    // MARK: What is there already

    /// The numbers of stickies that have exactly these texts.
    private static func known(_ texts: [String], in page: WorkPage) -> String? {
        let numbers = texts.compactMap { text in page.items.first { SpokenText.normalize($0.text) == SpokenText.normalize(text) }?.id }
        return numbers.count == texts.count && !numbers.isEmpty ? numbers.joined(separator: ",") : nil
    }

    /// Replacing all that is in one place is a change of that place: the document has several
    /// lines there, where the model saw one with slashes.
    private static func whole(_ order: WorkOrder, in page: WorkPage) -> WorkOrder {
        guard page.app == .powerpoint else { return order }
        var order = order
        func plain(_ text: String) -> String { text.replacing(/\s*(?:\/|\n)\s*/, with: " / ") }
        if order.verb == .replace, order.texts.count == 2, let item = page.items.first(where: { $0.id.contains(".") && plain($0.text) == plain(order.texts[0]) }) {
            order = WorkOrder(.text, item.id, [order.texts[1]])
        }
        if order.verb == .text, let item = page.items.first(where: { $0.id == order.place }), item.text.contains(" / ") || item.text.contains("\n") {
            order.texts = order.texts.map { $0.replacing(" / ", with: "\n") }
        }
        return order
    }

    // MARK: Numbers

    private static func count(_ page: WorkPage) -> Int {
        page.app == .powerpoint ? page.items.count { $0.kind == "slide" } : page.items.count
    }

    /// The order with the numbers as they are by now. Nil when it is about something that isn't there.
    private func place(_ order: WorkOrder, _ numbers: inout WorkNumbers) -> WorkOrder? {
        guard app == .word || app == .powerpoint else { return order }
        var placed = order
        let parts = order.place.split(separator: " ").map(String.init)
        guard let first = parts.first else { return order }
        let total = numbers.count
        switch order.verb {
        case .add where app == .word,
             .table where app == .word,
             .heading, .bullets, .slide, .cover:
            guard let after = Int(first) else { return order } // "end" and "here"
            // A little past the end is the end.
            let count = [.heading, .slide, .cover].contains(order.verb) ? 1 : (order.verb == .table ? 1 : order.texts.count)
            let place = numbers.add(count, after: after)
            placed.place = ([place > total ? "end" : String(place)] + parts.dropFirst()).joined(separator: " ")
        case .delete:
            if app == .powerpoint, first.contains(".") { return moved(first, numbers).map { WorkOrder(.delete, $0) } }
            let ends = first.split(separator: "-").compactMap { Int($0) }
            guard let from = ends.first, let to = ends.last, from >= 1, to >= from, to - from < 60 else { return nil }
            guard let start = numbers.now(from), let end = numbers.now(to), end <= total else { return nil }
            for one in from...to { numbers.remove(one) }
            placed.place = start == end ? String(start) : "\(start)-\(end)"
        case .move:
            // Everything between shifts; what comes after gets a new look at the next turn.
            guard parts.count == 2, let from = Int(parts[0]).flatMap({ numbers.now($0) }), let to = Int(parts[1]), from <= total else { return nil }
            placed.place = "\(from) \(min(max(to, 1), total))"
        case .copy:
            guard let number = Int(first), let now = numbers.now(number), now <= total else { return nil }
            _ = numbers.add(1, after: number)
            placed.place = String(now)
        case .style, .text, .comment, .title, .body, .notes, .table, .add:
            guard let now = moved(first, numbers) else { return nil }
            placed.place = ([now] + parts.dropFirst()).joined(separator: " ")
        default: break
        }
        return placed
    }

    /// "12", "12-15" and "3.2" with today's numbers.
    private func moved(_ place: String, _ numbers: WorkNumbers) -> String? {
        if let dot = place.firstIndex(of: "."), let slide = Int(place[..<dot]) { return numbers.now(slide).flatMap { $0 <= numbers.count ? "\($0)\(place[dot...])" : nil } }
        let all = place.split(separator: "-").compactMap { Int($0) }.map { numbers.now($0) }
        guard !all.isEmpty, all.allSatisfy({ $0.map { $0 >= 1 && $0 <= numbers.count } ?? false }) else { return nil }
        return all.compactMap { $0.map(String.init) }.joined(separator: "-")
    }

    // MARK: Taking away

    private var isAskedToRemove: Bool {
        let words = SpokenText.words(request.text)
        return words.contains { word in ["verwijder", "wis", "schrap", "gooi", "delete", "remove", "weg", "weghalen", "leeg", "clear", "ontdubbel", "opruimen"].contains(word) || word.hasPrefix("verwijder") } || Set(words).isSuperset(of: ["haal", "weg"])
    }

    private static func question(_ order: WorkOrder, in page: WorkPage, isDutch: Bool) -> String {
        let text = page.items.first { $0.id == order.place }.map { " (“\($0.text.prefix(50))”)" } ?? ""
        return isDutch ? "Mag \(order.place)\(text) weg?" : "Delete \(order.place)\(text)?"
    }

    private func summary(_ done: [String]) -> String {
        guard done.count > 1 else { return done.first ?? (SpokenLanguage.isDutch(request.text) ? "Klaar" : "Done") }
        return SpokenLanguage.isDutch(request.text) ? "Klaar: \(done.count) dingen gedaan" : "Done: \(done.count) things"
    }
}

nonisolated extension WorkOrder {
    /// How it reads in the timeline.
    var summary: String {
        let first = texts.first.map { "“\($0.replacing("\n", with: " ").prefix(50))”" } ?? ""
        let more = texts.count > 1 ? " +\(texts.count - 1)" : ""
        return switch verb {
        case .add: "Add \(first)\(more)"
        case .heading: "Heading \(first)"
        case .bullets: "List \(first)\(more)"
        case .style: "Style \(place)"
        case .comment: "Comment \(first)"
        case .contents: "Table of contents"
        case .break: "New page"
        case .track: "Track changes \(place)"
        case .slide, .cover: "Slide \(first)"
        case .title: "Title of slide \(place): \(first)"
        case .body: "Text of slide \(place)"
        case .notes: "Notes of slide \(place)"
        case .hide: "Hide slide \(place)"
        case .present: "Slide show"
        case .align: "Align \(place)"
        case .size: "Text size \(place)"
        case .font: "Font \(first)"
        case .cell: "\(place): \(texts.first?.prefix(60) ?? "")"
        case .fill: "\(place): \(texts.first?.prefix(60) ?? "")"
        case .rows: "\(texts.count) rows from \(place)"
        case .format: "Format \(place)"
        case .sort: "Sort \(place)"
        case .filter: "Filter \(place) \(first)"
        case .chart: "Chart \(place)"
        case .insert: "Insert \(place)"
        case .sheet: "Sheet \(first)"
        case .mark: "Colour \(place) \(first)"
        case .freeze: "Freeze \(place)"
        case .width: "Fit the columns"
        case .calc: "Work out \(texts.first?.prefix(60) ?? "")"
        case .total: "Total \(place)"
        case .section: "Section \(first)"
        case .sticky: texts.count == 1 ? "Sticky \(first)" : "\(texts.count) stickies"
        case .flow: "Flow of \(texts.count) steps"
        case .group: "Group \(first)"
        case .colour: "Colour \(place)"
        case .link: "Arrow \(place)"
        case .tidy: "Arrange"
        case .screen: "Sketch of \(first)"
        case .text: "Change \(place): \(first)"
        case .table: "Table of \(texts.count) rows"
        case .replace: "Replace \(first) with “\(texts.last?.prefix(50) ?? "")”"
        case .delete: "Delete \(place)"
        case .move: "Move \(place)"
        case .copy: "Copy \(place)"
        case .go: "Go to \(place)"
        case .count: "Count \(place)"
        case .answer, .done, .fail: texts.first ?? ""
        case .hands: "Another way"
        }
    }
}
