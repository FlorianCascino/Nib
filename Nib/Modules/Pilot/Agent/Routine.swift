import Foundation

/// A step as it can be done again later: what it was about by name, not by number.
nonisolated struct RecordedStep: Equatable, Codable, Sendable {
    enum Action: Equatable, Codable, Sendable {
        case click(ClickKind)
        /// A checkbox: how it was left, so doing it again doesn't turn it back.
        case set(Bool)
        case type(String)
        case press(KeyPress, times: Int)
        case scroll(SpokenDirection)
        case open(String)
        case menu([String])
    }

    var action: Action
    var appName: String
    var bundleID: String?
    /// The thing it was about: its name, its kind, and which one of several with that name.
    var label = ""
    var kind: ElementKind?
    var ordinal = 1

    init?(_ step: AgentStep, in view: AgentView) {
        appName = view.snapshot.appName
        bundleID = view.snapshot.bundleID
        var number: Int?
        switch step {
        case .click(.element(let target), let click):
            action = .click(click)
            number = target
        case .click(.named(let name), let click):
            action = .click(click)
            label = name
        case .set(let target, let isOn):
            action = .set(isOn)
            number = target
        case .type(let text, let into):
            action = .type(text)
            number = into
        case .press(let key, let times): action = .press(key, times: times)
        case .scroll(let direction, _): action = .scroll(direction)
        case .open(let what): action = .open(what)
        case .menu(let path): action = .menu(path)
        case .click(.spot, _), .drag, .wait, .look, .read, .event, .remind, .agenda, .say, .note, .ask, .show, .answer, .done, .fail: return nil
        }
        guard let number else { return }
        guard let element = view.element(number) else { return nil }
        if case .click(.single) = action, element.kind == .checkbox, let isOn = element.isOn { action = .set(!isOn) }
        label = element.label
        kind = element.kind
        ordinal = 1 + view.snapshot.elements.prefix(element.id).count { $0.kind == element.kind && $0.label == element.label && !$0.frame.isEmpty }
    }

    /// The same step on today's screen; nil when the thing isn't there.
    func step(in view: AgentView) -> AgentStep? {
        func find() -> Int? {
            let same = view.table.numbered.filter { view.snapshot.elements[$0.id].kind == kind && view.snapshot.elements[$0.id].label == label && view.snapshot.elements[$0.id].isEnabled }
            if same.indices.contains(ordinal - 1) { return same[ordinal - 1].number }
            if same.count == 1 { return same[0].number }
            guard same.isEmpty, !label.isEmpty else { return nil }
            // A counter or date in the name may have moved on: one clear match is fine.
            let close = view.table.numbered.filter { view.snapshot.elements[$0.id].kind == kind && ElementMatcher.score(label, view.snapshot.elements[$0.id].label) >= 0.9 }
            return close.count == 1 ? close[0].number : nil
        }
        switch action {
        case .click(let click):
            if let number = find() { return .click(.element(number), click) }
            return kind == nil && !label.isEmpty ? .click(.named(label), click) : nil
        case .set(let isOn): return find().map { .set($0, isOn) }
        case .type(let text):
            if kind == nil { return .type(text, into: nil) }
            return find().map { .type(text, into: $0) }
        case .press(let key, let times): return .press(key, times: times)
        case .scroll(let direction): return .scroll(direction, over: nil)
        case .open(let what): return .open(what)
        case .menu(let path): return .menu(path)
        }
    }

    /// For the history: what was typed isn't kept there.
    var withoutText: RecordedStep {
        guard case .type = action else { return self }
        var step = self
        step.action = .type("")
        return step
    }

    /// Something has to be typed here, but what isn't known any more.
    var needsText: Bool { action == .type("") }

    /// Means the same whatever is on the screen that day: opening, menus, keys, buttons and
    /// switches. Not a row or a link, which may be another mail or page by now.
    var isAlwaysTheSame: Bool {
        switch action {
        case .open, .menu, .press: true
        case .type, .scroll: false
        case .click, .set: [.button, .checkbox, .radio, .tab, .menuItem].contains(kind) || (kind == .row && bundleID == "com.apple.systempreferences")
        }
    }

    /// Belongs to an app that should be in front.
    var needsApp: Bool {
        if case .open = action { return false }
        return true
    }
}

/// A task you keep under a name.
nonisolated struct Routine: Identifiable, Equatable, Codable, Sendable {
    var id = UUID()
    var name: String
    /// The task in your words: what a model goes by when a step no longer fits.
    var request: TaskRequest
    var steps: [RecordedStep]
    var created = Date.now
    var lastRun: Date?
}

/// A routine's name with a part that differs each time: "weekrapport voor {Philips}". What
/// is between the braces is the word it was recorded with.
nonisolated struct RoutineName: Equatable, Sendable {
    var before: String
    var after: String
    /// Nil: this routine is always the same.
    var value: String?

    init(_ name: String) {
        guard let match = name.firstMatch(of: /\{([^{}]+)\}/) else {
            (before, after, value) = (name, "", nil)
            return
        }
        before = String(name[..<match.range.lowerBound]).trimmingCharacters(in: .whitespaces)
        after = String(name[match.range.upperBound...]).trimmingCharacters(in: .whitespaces)
        value = String(match.1).trimmingCharacters(in: .whitespaces)
    }

    /// Without the braces, to show.
    var title: String { value == nil ? before : [before, "…", after].filter { !$0.isEmpty }.joined(separator: " ") }

    enum Match: Equatable, Sendable {
        case no
        case yes
        case with(String)
        /// It is this one, but the part that differs wasn't said.
        case missing
    }

    private static let glue: Set<String> = ["voor", "for", "van", "of", "met", "with", "aan", "to", "naar", "over", "about", "in", "bij"]

    /// Whether a sentence is this name, and what is in the place of the blank.
    func match(_ sentence: String) -> Match {
        let said = SentenceWords(sentence)
        var start = SpokenText.words(before)
        let end = SpokenText.words(after)
        guard value != nil else { return said.plain == start ? .yes : .no }
        // "Weekrapport Shell" as well as "weekrapport voor Shell".
        while start.count > 1, let last = start.last, Self.glue.contains(last) { start.removeLast() }
        guard !start.isEmpty, Array(said.plain.prefix(start.count)) == start, Array(said.plain.suffix(end.count)) == end, said.count >= start.count + end.count else { return .no }
        var rest = said
        rest.remove((said.count - end.count)..<said.count)
        rest.remove(0..<start.count)
        rest.dropFirst(while: Self.glue)
        guard rest.count > 0 else { return .missing }
        return rest.count <= 6 ? .with(rest.text) : .no
    }
}

nonisolated extension Routine {
    var title: String { RoutineName(name).title }

    /// The same routine for another one: every place where the recorded word stood.
    func filled(with new: String) -> Routine {
        guard let old = RoutineName(name).value, !new.isEmpty else { return self }
        func fill(_ text: String) -> String {
            guard let search = try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])" + NSRegularExpression.escapedPattern(for: old) + "(?![\\p{L}\\p{N}])", options: [.caseInsensitive]) else { return text }
            return search.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: NSRegularExpression.escapedTemplate(for: new))
        }
        var routine = self
        routine.request.text = fill(request.text)
        routine.steps = steps.map { step in
            var step = step
            step.label = fill(step.label)
            switch step.action {
            case .type(let text): step.action = .type(fill(text))
            case .open(let what): step.action = .open(fill(what))
            case .menu(let path): step.action = .menu(path.map(fill))
            default: break
            }
            return step
        }
        return routine
    }
}

/// Runs a routine's steps as they were recorded. It is a mind like any other, so every step
/// goes through the same checks; it just needs no model. When something isn't where it was,
/// it hands over to the real one.
@MainActor
final class RoutineMind: AgentMind {
    private var steps: [RecordedStep]
    private let next: (any AgentMind)?
    private(set) var hasHandedOver = false
    /// The view of this turn: the loop's prompt has it as text, a routine needs the thing itself.
    var view: () -> AgentView

    init(_ routine: Routine, next: (any AgentMind)?, view: @escaping () -> AgentView) {
        steps = routine.steps
        self.next = next
        self.view = view
    }

    var screenLimit: Int { hasHandedOver ? next?.screenLimit ?? 9000 : 60_000 }
    var seesPictures: Bool { hasHandedOver && next?.seesPictures == true }
    var isCompact: Bool { hasHandedOver && next?.isCompact == true }
    var isReplay: Bool { !hasHandedOver }
    var chatLimit: Int { hasHandedOver ? next?.chatLimit ?? 0 : 0 }

    func plan(_ chat: [ChatMessage], picture: Data?, maxLines: Int) -> AsyncThrowingStream<PlanPiece, Error> {
        if hasHandedOver, let next { return next.plan(chat, picture: picture, maxLines: maxLines) }
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: PlanPiece.self)
        let output = Output(continuation)
        defer { output.finish() }
        guard let recorded = steps.first else {
            output.yield("done \"\"")
            return stream
        }
        // What to type is in the person's words, so a model has to work it out.
        if recorded.needsText {
            if next != nil {
                hasHandedOver = true
                output.yield("note \(PlanLine.quote("the first steps are done; what to type in “\(recorded.label)” follows from the task"))")
            } else {
                output.yield("fail \(PlanLine.quote("Nib doesn't keep what was typed, and without a model it can't know what to type in “\(recorded.label)”"))")
            }
            return stream
        }
        let now = view()
        if recorded.needsApp, let app = recorded.bundleID, app != now.snapshot.bundleID {
            output.yield("open \(PlanLine.quote(recorded.appName))")
            return stream
        }
        if let step = recorded.step(in: now), let line = PlanLine.line(for: step) {
            steps.removeFirst()
            misses = 0
            output.yield(line)
            return stream
        }
        // A page may still be loading.
        misses += 1
        if misses <= 3 {
            output.yield("wait 2")
            return stream
        }
        if next != nil {
            hasHandedOver = true
            output.yield("note \(PlanLine.quote("the recorded steps no longer fit from “\(recorded.label)” on"))")
        } else {
            output.yield("fail \(PlanLine.quote("“\(recorded.label)” isn't there any more"))")
        }
        return stream
    }

    private var misses = 0

    /// Lines as pieces of an answer.
    private struct Output {
        let continuation: AsyncThrowingStream<PlanPiece, Error>.Continuation
        init(_ continuation: AsyncThrowingStream<PlanPiece, Error>.Continuation) { self.continuation = continuation }
        func yield(_ line: String) { continuation.yield(.text(line)) }
        func finish() { continuation.finish() }
    }
}

nonisolated extension PlanLine {
    static func quote(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\t", with: "\\t") + "\""
    }

    /// A step written the way a model would.
    static func line(for step: AgentStep) -> String? {
        func target(_ target: AgentTarget) -> String {
            switch target {
            case .element(let number): "\(number)"
            case .named(let name): quote(name)
            case .spot(let x, let y): "@ \(x) \(y)"
            }
        }
        switch step {
        case .click(let about, let kind): return "\(kind == .single ? "click" : kind.rawValue) \(target(about))"
        case .set(let number, let isOn): return "set \(number) \(isOn ? "on" : "off")"
        case .type(let text, let into): return "type \(into.map { "\($0) " } ?? "")\(quote(text))"
        case .press(let key, let times):
            let names: [KeyModifier: String] = [.command: "cmd", .option: "alt", .control: "ctrl", .shift: "shift"]
            let modifiers = KeyModifier.allCases.filter(key.modifiers.contains).compactMap { names[$0] }
            return "press \((modifiers + [key.key]).joined(separator: "+"))" + (times > 1 ? " \(times)x" : "")
        case .scroll(let direction, let over): return "scroll \(direction.rawValue)" + (over.map { " \($0)" } ?? "")
        case .drag(let from, let to): return "drag \(from) \(to)"
        case .open(let what): return "open \(quote(what))"
        case .menu(let path): return "menu \(quote(path.joined(separator: " > ")))"
        case .wait(let seconds): return "wait \(seconds)"
        case .look: return "look"
        case .read(let number): return "read \(number)"
        case .event(let title, let start, let minutes): return "event \(quote(title)) \(quote(start)) \(minutes)"
        case .remind(let text, let due): return "remind \(quote(text))" + (due.map { " \(quote($0))" } ?? "")
        case .agenda(let from, let days): return "agenda \(quote(from)) \(days)"
        case .say(let text): return "say \(quote(text))"
        case .note(let text): return "note \(quote(text))"
        case .ask(let text): return "ask \(quote(text))"
        case .show(let number, let text): return "show \(number) \(quote(text))"
        case .answer(let text): return "answer \(quote(text))"
        case .done(let text): return "done \(quote(text))"
        case .fail(let text): return "fail \(quote(text))"
        }
    }
}
