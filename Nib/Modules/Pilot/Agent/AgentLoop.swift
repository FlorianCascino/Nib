import Foundation

/// The model that plans. Pieces of text arrive as it writes them.
@MainActor
protocol AgentMind: AnyObject {
    /// How much of a screen it can take in, in characters.
    var screenLimit: Int { get }
    var seesPictures: Bool { get }
    /// A small model with a short memory gets a shorter prompt.
    var isCompact: Bool { get }
    /// Plays back recorded steps, so doing the same twice is on purpose.
    var isReplay: Bool { get }
    /// How long a conversation may get, in characters. Beyond that a new one starts with what
    /// happened so far. Nothing: every turn is a new one.
    var chatLimit: Int { get }
    /// - Parameter picture: belongs to the last message.
    func plan(_ chat: [ChatMessage], picture: Data?, maxLines: Int) -> AsyncThrowingStream<PlanPiece, Error>
}

/// What a step came to.
nonisolated enum StepOutcome: Equatable, Sendable {
    case did
    /// Did it, and a window or page opened or closed: the list is old news.
    case didAndMoved
    /// The thing is gone or has become something else since the last look.
    case gone
    case failed(String)
}

/// The Mac, as the loop sees it.
@MainActor
protocol AgentHands: AnyObject {
    /// - Parameters:
    ///   - reading: a question about what is there, so the whole page counts and not only what is in sight.
    ///   - old: the list the model has now; what is still there keeps its number.
    func look(limit: Int, reading: Bool, withPicture: Bool, after old: ScreenTable?) async -> AgentView
    /// The whole text of something on the list. Nil when it has none, or it is a password.
    func read(_ number: Int, in view: AgentView) async -> String?
    func perform(_ step: AgentStep, in view: AgentView) async -> StepOutcome
    /// Waits until the screen has stopped changing, `atMost` seconds.
    func settle(atMost: Double) async
    /// Whether the numbers of `view` still mean the same, so a plan can go on without a new look.
    func stillFits(_ view: AgentView) async -> Bool
    /// Shows what is about to happen; true when it may.
    func confirm(_ question: String, step: AgentStep, in view: AgentView) async -> Bool
    func countDown(_ what: String, step: AgentStep, in view: AgentView) async -> Bool
    /// A question for the person; nil when no reply came.
    func ask(_ question: String) async -> String?
    func say(_ text: String) async
    /// Points something out and waits until the person did it or wants to go on. False: they stopped.
    func show(_ text: String, step: AgentStep, in view: AgentView) async -> Bool
    /// Holds the task while the person uses the mouse or keyboard themselves.
    func waitForPerson() async
    /// What is planned on `days` days from `from` ("2026-12-30"), as text; nil when Nib can't know.
    func planned(from: String, days: Int) async -> String?
    var openApps: [String] { get }
}

/// A step in the timeline.
nonisolated struct StepRecord: Identifiable, Equatable, Codable, Sendable {
    enum State: String, Codable, Sendable { case running, done, skipped, failed }
    var id = UUID()
    var text: String
    var state: State = .running
    /// Seconds.
    var duration: Double = 0
    /// What was pressed, by name, so a routine can find it again without a model.
    var recorded: RecordedStep?
}

nonisolated enum AgentResult: Equatable, Sendable {
    case done(String)
    case answer(String)
    case failed(String)
    case stopped

    var text: String {
        switch self {
        case .done(let text), .answer(let text), .failed(let text): text
        case .stopped: "Stopped"
        }
    }
    var isGood: Bool {
        switch self {
        case .done, .answer: true
        default: false
        }
    }
}

/// Look, plan a few steps, do them, look again, until the task is done or stuck.
@MainActor
final class AgentLoop {
    struct Limits: Sendable {
        var turns = 25
        var steps = 60
        var time: Duration = .seconds(600)
        /// Answers in a row that led to nothing.
        var emptyTurns = 3
    }

    struct Context: Sendable {
        var appNotes: @Sendable (String) -> [String] = { _ in [] }
        var remembered: [String] = []
        var today = ""
        var selection: String?
        /// What is on the clipboard, when the task speaks of it.
        var copied: String?
        var document: AgentDocument?
        var previous: String?
        var plan: String?
        /// The screen the model has already read while the person was talking.
        var prepared: Prepared?
    }

    struct Prepared: Sendable {
        var appName: String
        var setting: String
        var table: ScreenTable
    }

    let request: TaskRequest
    let mind: any AgentMind
    let hands: any AgentHands
    let gate: SafetyGate
    var limits = Limits()
    var context = Context()
    var onStep: ((StepRecord) -> Void)?
    /// "Looking", "Thinking" and so on, for the companion.
    var onPhase: ((Phase) -> Void)?

    enum Phase: Equatable, Sendable { case looking, thinking, working, waiting }

    private(set) var isStopped = false
    private(set) var looks = 0
    private(set) var pace = TaskPace()
    private var record: [String] = []
    /// The conversation with the model, and how much of `record` it has heard.
    private var chat: [ChatMessage] = []
    private var told = 0
    private var passage: String?
    /// The conversation runs in circles: the next turn begins a new one.
    private var startsAfresh = false
    private var lastAnswer = ""
    private var sameAnswers = 0
    private var flagged: Set<String> = []
    private var steps = 0
    private var tried: [String: Int] = [:]
    /// Things that can't be undone and are done: once is enough.
    private var settled: Set<String> = []
    private var lastTyped = ""
    private var noted: String?
    /// The last of those, for when the model doesn't see that it is finished.
    private var lastDeed: String?
    /// The row, picture or file that was clicked last: what a Delete is about.
    private var picked: String?
    /// A step did nothing, so "done" in the same breath can't be taken at its word.
    private var missed = false
    private var planning: Task<Void, Never>?

    init(request: TaskRequest, mind: any AgentMind, hands: any AgentHands, gate: SafetyGate) {
        self.request = request
        self.mind = mind
        self.hands = hands
        self.gate = gate
    }

    func stop() {
        isStopped = true
        planning?.cancel()
    }

    /// Something the person says while the task runs.
    func add(_ remark: String) { record.append("The person adds: \(remark)") }

    // MARK: Running

    func run() async -> AgentResult {
        let start = ContinuousClock.now
        var feedback: String?
        var wantsPicture = false
        var empty = 0
        var claimed: AgentStep?
        var lastFingerprint: Int?
        var lastTable: ScreenTable?
        var didAct = false
        var lastSnapshot: ScreenSnapshot?
        var carried: String?
        /// What the steps of the last answer should have led to, for Nib to check by itself.
        var proofs: [Proof] = []
        /// Every number on the screens so far: an answer with another one was made up.
        let seeks = request.isQuestion || request.wantsToKnow
        // A long text leaves less room for the screen, which matters less then.
        let document = context.document?.cut(to: mind.isCompact ? 3000 : max(mind.chatLimit * 6 / 10, 12_000))
        let screenLimit = document == nil ? mind.screenLimit : min(mind.screenLimit, 2500)
        var seen = Self.numbers(in: [request.text, context.selection ?? "", context.copied ?? "", document?.text ?? "", context.previous ?? "", context.today, context.remembered.joined(separator: " ")].joined(separator: " "))

        while !isStopped {
            guard looks < limits.turns, steps < limits.steps else { return .failed(inTheirLanguage("Dit duurde te veel stappen, dus ik ben gestopt", "This took too many steps, so I stopped")) }
            guard ContinuousClock.now - start < limits.time else { return .failed(inTheirLanguage("Dit duurde te lang, dus ik ben gestopt", "This took too long, so I stopped")) }

            onPhase?(.looking)
            let old = chat.isEmpty ? (mind.chatLimit > 0 && !request.isQuestion ? context.prepared?.table : nil) : lastTable
            let view = await timed(\.looking) { await hands.look(limit: screenLimit, reading: request.isQuestion && document == nil, withPicture: wantsPicture && mind.seesPictures, after: old) }
            looks += 1
            guard !isStopped else { return .stopped }
            let isUnchanged = lastFingerprint == view.fingerprint
            if didAct, feedback == nil, isUnchanged {
                feedback = "Nothing on the screen changed after that. If it should have, try another way."
            }
            lastFingerprint = view.fingerprint
            didAct = false
            do { for element in view.snapshot.elements { seen.formUnion(Self.numbers(in: element.label)); if let value = element.value { seen.formUnion(Self.numbers(in: value)) } } }
            if let last = lastSnapshot, last.appName != view.snapshot.appName, !SafetyGate.isPrivate(last.bundleID) {
                let text = last.gist(limit: mind.isCompact ? 400 : 900)
                if !text.isEmpty { carried = "\(last.appName) said before this:\n\(text)" }
            }
            let isSameApp = lastSnapshot?.appName == view.snapshot.appName
            lastSnapshot = view.snapshot
            lastTable = view.table
            if wantsPicture, !mind.seesPictures { feedback = "There is no picture: this model can't see. Use the list." }
            wantsPicture = false
            if let passage { seen.formUnion(Self.numbers(in: passage)) }

            // Text that arrived and a switch that is right need no second opinion.
            if let claimed, case .done = claimed, request.isSimple, !proofs.isEmpty, proofs.allSatisfy({ $0.holds(in: view.snapshot) }), !view.snapshot.elements.contains(where: \.isDialog) {
                return finished(claimed)
            }

            let turn = AgentPrompt.Turn(request: request, record: record, feedback: feedback, passage: passage, view: view,
                                        appNotes: context.appNotes(view.snapshot.appName), remembered: context.remembered,
                                        openApps: hands.openApps, document: document, previous: context.previous, plan: context.plan, selection: context.selection, copied: context.copied, carried: carried, today: context.today)
            feedback = nil
            passage = nil
            prepare(turn, isSameApp: isSameApp)
            onPhase?(.thinking)
            let maxLines = request.mode == .rehearse ? 12 : (mind.isCompact ? 3 : 6)
            let lines = answer(picture: view.picture, maxLines: maxLines)
            pace.turns += 1
            // What it wrote, as far as Nib did something with it.
            var written: [String] = []
            var speed = ModelSpeed()
            proofs = []
            var count = 0
            var ending: AgentStep?
            var useless: [String] = []
            var error: String?

            var mark = ContinuousClock.now
            batch: for await line in lines {
                pace.thinking += Self.seconds(since: mark)
                defer { mark = .now }
                guard !isStopped else { break }
                switch line {
                case .problem(let text):
                    error = text
                    break batch
                case .speed(let now):
                    speed = now
                case .cutOff(let half):
                    // Half a text typed as if it were whole is worse than none.
                    feedback = "Your last line was too long and stopped halfway, so nothing was done with it: \(half.prefix(60))… Write a long text in parts: type the first part in the field, then more lines with type and no number to go on where you were."
                    count += 1
                case .text(let raw):
                    written.append(raw)
                    guard let step = PlanLine.parse(raw) else {
                        useless.append(raw)
                        continue
                    }
                    count += 1
                    if step.ends {
                        ending = step
                        break batch
                    }
                    let next: Next
                    if let sum = madeUp(in: step, seen) { next = .lookAgain("\(sum) isn't anywhere on the screens you saw, so it wasn't typed. Go and look it up first, and note it.") }
                    else { next = await take(step, in: view) }
                    switch next {
                    case .skipped: break
                    case .passed(let remark): feedback = remark
                    case .carryOn, .lookAgain, .end:
                        if step.acts { didAct = true }
                    }
                    if step.acts { if let proof = Proof(step, in: view), next == .carryOn || next == .lookAgain(nil) { proofs = [proof] } else if next != .carryOn { proofs = [] } }
                    switch next {
                    case .carryOn, .skipped, .passed: break
                    case .lookAgain(let remark):
                        feedback = remark
                        if step == .look { wantsPicture = true }
                        break batch
                    case .end(let result):
                        planning?.cancel()
                        return result
                    }
                    if count >= maxLines { break batch }
                }
            }
            planning?.cancel()
            pace.add(speed)
            // A model that gives the same answer on the same screen keeps doing so.
            let said = written.joined(separator: "\n")
            sameAnswers = isUnchanged && !said.isEmpty && said == lastAnswer ? sameAnswers + 1 : 0
            lastAnswer = said
            if sameAnswers == 2 {
                startsAfresh = true
                feedback = "You keep giving the same answer: \(said.prefix(80)). That brings nothing new. Try another way, or fail and say what is missing."
            } else if sameAnswers > 4 {
                return .failed(inTheirLanguage("Ik kom niet verder dan “\(said.prefix(60))”", "I'm stuck at “\(said.prefix(60))”"))
            }
            guard !isStopped else { return .stopped }
            if let error {
                // A conversation that turned out too long for the model: once more, in short.
                guard chat.count > 2, tried["afresh", default: 0] == 0 else { return .failed(error) }
                tried["afresh"] = 1
                chat = []
                continue
            }
            if startsAfresh || mind.chatLimit <= 0 {
                chat = []
                startsAfresh = false
            } else { chat.append(.assistant(written.isEmpty ? "wait 1" : written.joined(separator: "\n"))) }

            if let ending {
                // It said "done" in the same breath as the steps: only the new screen tells.
                // An answer in the same breath as the steps can't come from the screen they led to.
                if case .answer = ending, didAct, claimed == nil {
                    claimed = ending
                    await timed(\.waiting) { await hands.settle(atMost: 4) }
                    feedback = "You answered before you saw this screen. Answer only with what it says now, or go on looking."
                    didAct = false
                    continue
                }
                if case .answer(let text) = ending, seeks, let number = Self.numbers(in: worded(text)).first(where: { !seen.contains($0) }) {
                    if tried["number", default: 0] == 0 {
                        tried["number"] = 1
                        feedback = "\(number) isn't anywhere on the screens you saw. Never answer from memory: look further, or fail with what is missing."
                        continue
                    }
                    return .answer(worded(text) + inTheirLanguage(" (Let op: niet alle getallen hierin stonden op het scherm.)", " (Careful: not every number in this was on the screen.)"))
                }
                if case .done = ending, request.mode == .act, didAct || missed, claimed == nil {
                    missed = false
                    claimed = ending
                    await timed(\.waiting) { await hands.settle(atMost: 2.5) }
                    feedback = (feedback.map { $0 + " " } ?? "") + "Your steps are done, and you wrote \(Self.quoted(ending)). This is the screen now. You were asked: \(request.text) Unless something went wrong or a part of that is still missing, write done again. Don't repeat what is done."
                    didAct = false
                    continue
                }
                switch ending {
                case .answer(let text): return .answer(worded(text))
                case .done(let text):
                    if request.wantsToKnow {
                        if tried["answer", default: 0] == 0 {
                            tried["answer"] = 1
                            feedback = "The person only sees what you write in answer. Write answer \"…\" with what you found."
                            continue
                        }
                        // Better its own note than nothing.
                        return .answer(noted.map { text.contains(where: \.isNumber) ? text : $0 } ?? text)
                    }
                    return finished(ending)
                case .fail(let text):
                    // One more try with a picture, when it hadn't seen one.
                    if view.picture == nil, mind.seesPictures, !didAct, record.count < 40, tried["fail", default: 0] == 0, view.table.numbered.count < 40 {
                        tried["fail"] = 1
                        wantsPicture = true
                        feedback = "You wrote \(Self.quoted(ending)). Here is a picture as well. Look again before you give up."
                        continue
                    }
                    return .failed(text.isEmpty ? inTheirLanguage("Dat lukte niet", "That didn't work") : text)
                default: break
                }
            }
            claimed = nil
            proofs = []
            if request.mode == .rehearse, count > 0 { return .done(inTheirLanguage("Dit zou ik doen", "This is what I would do")) }
            if count == 0 {
                empty += 1
                if empty >= limits.emptyTurns { return .failed(inTheirLanguage("Het model gaf geen bruikbaar antwoord", "The model gave no usable answer")) }
                feedback = useless.isEmpty ? "Your answer was empty. Write at least one step." : "“\(useless[0].prefix(80))” isn't a step. Answer only with the steps listed above."
            } else {
                empty = 0
            }
            if didAct {
                onPhase?(.working)
                await timed(\.waiting) { await hands.settle(atMost: 4) }
            }
        }
        return .stopped
    }

    private func finished(_ ending: AgentStep) -> AgentResult {
        guard case .done(let text) = ending else { return .done(inTheirLanguage("Klaar", "Done")) }
        if request.isQuestion, !text.isEmpty { return .answer(worded(text)) }
        // Pointing something out changes nothing, whatever the model makes of it.
        if request.mode == .show { return .done(inTheirLanguage("Dat was het. Er is niets veranderd.", "That's it. Nothing was changed.")) }
        return .done(text.isEmpty ? inTheirLanguage("Klaar", "Done") : text)
    }

    private func timed<T>(_ part: WritableKeyPath<TaskPace, Double>, _ work: () async -> T) async -> T {
        let start = ContinuousClock.now
        defer { pace[keyPath: part] += Self.seconds(since: start) }
        return await work()
    }

    // MARK: The conversation

    /// Adds what is new to the conversation, or starts one.
    private func prepare(_ turn: AgentPrompt.Turn, isSameApp: Bool) {
        if !chat.isEmpty, mind.chatLimit > 0, turn.view.table.highest < 9000 {
            let message = AgentPrompt.next(turn, news: record.suffix(record.count - told).map { String($0.prefix(600)) }, isSameApp: isSameApp)
            if chat.reduce(message.count, { $0 + $1.text.count }) <= mind.chatLimit {
                chat.append(.user(message))
                told = record.count
                return
            }
        }
        told = record.count
        var setting: String?
        if chat.isEmpty, mind.chatLimit > 0, !request.isQuestion, let prepared = context.prepared, prepared.appName == turn.view.snapshot.appName, turn.view.table.changes != nil { setting = prepared.setting }
        chat = [.system(AgentPrompt.system(mode: request.mode, isCompact: mind.isCompact)), .user(AgentPrompt.opening(turn, isCompact: mind.isCompact, setting: setting))]
    }

    /// Something Nib can see for itself after a step.
    private enum Proof {
        case text(String), state(ElementKind, String, Bool), app(String)

        init?(_ step: AgentStep, in view: AgentView) {
            switch step {
            case .type(let text, _?) where text.count > 1: self = .text(Self.plain(text))
            case .set(let number, let isOn):
                guard let element = view.element(number), !element.label.isEmpty else { return nil }
                self = .state(element.kind, element.label, isOn)
            case .open(let name):
                guard case .app(let app) = Opening(name) else { return nil }
                self = .app(app)
            default: return nil
            }
        }

        private static func plain(_ text: String) -> String { String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(200)) }

        func holds(in now: ScreenSnapshot) -> Bool {
            switch self {
            case .text(let text): now.elements.contains { $0.kind == .field && !$0.isSecure && Self.plain($0.value ?? "").contains(text) }
            case .state(let kind, let label, let isOn): now.elements.contains { $0.kind == kind && $0.label == label && $0.isOn == isOn }
            case .app(let name): SpokenText.normalize(now.appName) == SpokenText.normalize(name)
            }
        }
    }

    /// Numbers of two digits or more, without the signs in them: "672.330" and "672 330" are the same.
    static func numbers(in text: String) -> Set<String> {
        var result: Set<String> = []
        var current: [UInt8] = []
        var gap = false
        func close() {
            if current.count > 1 { result.insert(String(decoding: current, as: UTF8.self)) }
            current = []
        }
        for byte in text.utf8 {
            if (48...57).contains(byte) {
                current.append(byte)
                gap = false
            } else if !current.isEmpty, !gap, byte == 46 || byte == 44 || byte == 58 {
                gap = true
            } else {
                close()
                gap = false
            }
        }
        close()
        return result
    }

    /// An amount or a long number to type that was on no screen and in no task: small models
    /// fill those in from nowhere. The first time only; it may still have a reason.
    private func madeUp(in step: AgentStep, _ seen: Set<String>) -> String? {
        guard case .type(let text, _) = step, request.mode == .act else { return nil }
        for match in text.matches(of: /\d{1,3}(?:[.\x20]\d{3})+(?:,\d{2})?|\d+,\d{2}\b|\d{4,}/) {
            let plain = String(match.0).filter(\.isNumber)
            // Years, and dates or times written out.
            if plain.count == 4, let year = Int(plain), (1900...2100).contains(year) { continue }
            if plain.count < 3 || seen.contains(where: { $0 == plain || $0.contains(plain) }) || !flagged.insert(plain).inserted { continue }
            return String(match.0)
        }
        return nil
    }

    /// "I noted the answer" is no answer to a person; the note is.
    private func worded(_ answer: String) -> String {
        guard let noted, !Set(SpokenText.words(answer)).isDisjoint(with: ["genoteerd", "opgeslagen", "opgeschreven", "notitie", "noted", "saved", "recorded"]) else { return answer }
        return noted
    }

    // MARK: One step

    private enum Next: Equatable {
        case carryOn, skipped
        /// Nothing done for this line, and the model should know; the rest still counts.
        case passed(String)
        case lookAgain(String?)
        case end(AgentResult)
    }

    /// What a model means when it writes something slightly else.
    private func understood(_ step: AgentStep, in view: AgentView) -> AgentStep {
        // "Herinner me aan …" is a reminder, also when the model makes an appointment of it.
        if case .event(let title, let start, _) = step, request.wantsReminder { return .remind(title, due: start) }
        guard case .click(.named(let name), .single) = step else { return step }
        // Something of the list, by name instead of by number.
        let named = view.table.numbered.filter { SpokenText.normalize(view.snapshot.elements[$0.id].label) == SpokenText.normalize(name) }
        if named.count == 1 { return .click(.element(named[0].number), .single) }
        // Another app: that isn't on this screen, so it wants to go there.
        if named.isEmpty, let app = hands.openApps.first(where: { SpokenText.normalize($0) == SpokenText.normalize(name) }) { return .open(app) }
        return step
    }

    private func take(_ planned: AgentStep, in view: AgentView) async -> Next {
        var step = understood(planned, in: view)
        steps += 1
        let summary = step.summary { view.element($0)?.label.nonEmpty ?? view.element($0)?.kind.rawValue }

        // The number has to be in the list.
        for number in step.numbers where view.element(number) == nil {
            return .lookAgain("There is no number \(number) in the list.")
        }

        if case .set(let number, let isOn) = step, request.mode != .rehearse {
            // One choice out of several goes off only when another one is chosen.
            if !isOn, let element = view.element(number), element.kind == .radio {
                missed = true
                return .passed("\(summary) did nothing: “\(element.label)” is one choice out of several\(element.isOn == true ? "" : " and isn't chosen now"). Click the one that should be chosen.")
            }
            guard let element = view.element(number), element.isOn != isOn else {
                record.append("\(summary): it was already so")
                return .carryOn
            }
            step = .click(.element(number), .single)
        }

        // Clicking a date together in Calendar is slow and goes wrong; the lines for it don't need the app.
        if case .open(let name) = step, request.plansSomething, ["calendar", "agenda", "reminders", "herinneringen"].contains(SpokenText.normalize(name)), tried["calendar", default: 0] == 0 {
            tried["calendar"] = 1
            missed = true
            return .passed("You don't need \(name) for this: write event \"title\" \"date time\" 60 for an appointment, or remind \"text\" \"date time\" for a reminder. That works from any app.")
        }

        if request.mode == .rehearse {
            if step.acts || step.plans || step == .look { onStep?(StepRecord(text: summary, state: .skipped)) }
            else if case .say(let text) = step { onStep?(StepRecord(text: text, state: .skipped)) }
            return .skipped
        }

        switch step {
        case .say(let text):
            onStep?(StepRecord(text: text, state: .done))
            await hands.say(text)
            record.append("You told the person: \(text)")
            return .carryOn
        case .note(let text):
            onStep?(StepRecord(text: summary, state: .done))
            record.append("You noted: \(text)")
            noted = text
            return .carryOn
        case .look:
            if tried["look \(view.fingerprint)", default: 0] > 0 || view.picture != nil { return .lookAgain("You already have the picture of this screen.") }
            tried["look \(view.fingerprint)"] = 1
            return .lookAgain(nil)
        case .read(let number):
            onStep?(StepRecord(text: summary, state: .done))
            let name = view.element(number)?.label.nonEmpty ?? "number \(number)"
            let text = await timed(\.looking) { await hands.read(number, in: view) } ?? ""
            // The same text again brings nothing new, and small models can keep asking for it.
            let again = "read \(name) \(text.count) \(text.prefix(400))"
            tried[again, default: 0] += 1
            let times = tried[again, default: 0]
            guard times < 4 else { return .end(.failed(inTheirLanguage("Ik kom niet verder dan het lezen van “\(name.prefix(60))”", "I'm stuck reading “\(name.prefix(60))”"))) }
            if text.isEmpty { return .lookAgain("“\(name.prefix(60))” has no text to read.") }
            if times == 2 {
                let use = request.isQuestion || request.wantsToKnow ? "Write answer \"…\" now with what it says, or go and look somewhere else." : "Go on with the task."
                // An answer in the same breath still counts: it has read this.
                return .passed("You have read “\(name.prefix(60))” already, it is above and hasn't changed. \(use)")
            }
            startsAfresh = times == 3
            let limit = mind.isCompact ? 1500 : max(mind.screenLimit, 4000)
            record.append("You read “\(name.prefix(60))”: \(text.count) characters")
            passage = "The text of “\(name.prefix(60))”:\n<<<\n\(text.prefix(limit))\n>>>" + (text.count > limit ? "\n(\(text.count - limit) more characters don't fit)" : "")
            return .lookAgain(nil)
        case .agenda(let from, let days):
            onStep?(StepRecord(text: summary, state: .done))
            tried[summary, default: 0] += 1
            guard tried[summary, default: 0] < 3 else { return .end(.failed(inTheirLanguage("Ik kom niet verder dan je agenda lezen", "I'm stuck reading your calendar"))) }
            guard let text = await timed(\.looking, { await hands.planned(from: from, days: days) }) else {
                record.append("\(summary): failed, Nib may not read the calendar")
                return .lookAgain("Nib can't read the calendar. Open the app the person uses for it, or fail.")
            }
            record.append("You read the calendar of \(from), \(days) days")
            passage = "Planned from \(from), \(days) days:\n<<<\n\(text.prefix(4000))\n>>>"
            return .lookAgain(nil)
        case .event, .remind:
            guard request.mode == .act else {
                await hands.say(summary)
                return .carryOn
            }
            return await plan(step, summary, in: view)
        case .wait(let seconds):
            onPhase?(.waiting)
            let started = ContinuousClock.now
            defer { pace.waiting += Self.seconds(since: started) }
            await hands.settle(atMost: Double(seconds))
            // Quiet already: give a page that hasn't started yet the time that was asked.
            while !isStopped, Self.seconds(since: started) < min(Double(seconds), 6) { try? await Task.sleep(for: .milliseconds(150)) }
            record.append("Waited")
            return .lookAgain(nil)
        case .ask(let question):
            onPhase?(.waiting)
            onStep?(StepRecord(text: summary, state: .done))
            guard let reply = await timed(\.waiting, { await hands.ask(question) }), !isStopped else {
                return .end(isStopped ? .stopped : .failed(inTheirLanguage("Geen antwoord op: \(question)", "No reply to: \(question)")))
            }
            record.append("You asked: \(question) The person said: \(reply)")
            return .lookAgain(nil)
        case .show(let number, let text):
            guard request.mode == .show else {
                await hands.say(text)
                return .carryOn
            }
            return await point(step, "\(text)", number: number, in: view)
        default:
            break
        }

        // A lesson never presses: what the model wants to press is what to point at.
        if request.mode == .show {
            switch step {
            case .click(.element(let number), _): return await point(.show(number, ""), "", number: number, in: view)
            case .type(let text, let number?): return await point(.show(number, text), text, number: number, in: view)
            // Opening the app where it happens is part of showing.
            case .scroll, .open: break
            default:
                await hands.say(summary)
                record.append("You told the person: \(summary)")
                return .carryOn
            }
        }

        // Some keys and scrolling change nothing the list tells, so those get more tries.
        // By place and not by number, which can be a new one for the same thing.
        let key = "\(step.summary(name: { _ in "" }, hidesText: false)) \(step.numbers.compactMap { view.table.id(of: $0) }) \(view.fingerprint)"
        let patience = switch step {
        case .press, .scroll: 4
        default: 1
        }
        if !mind.isReplay { tried[key, default: 0] += 1 }
        if tried[key, default: 0] == patience + 1 { return .lookAgain("You did “\(summary)” before on this same screen and it changed nothing. Try something else.") }
        if tried[key, default: 0] > patience + 1, let deed = lastDeed { return .end(.done(inTheirLanguage("Gedaan: \(deed)", "Done: \(deed)"))) }
        if tried[key, default: 0] > patience + 1 { return .end(.failed(inTheirLanguage("Ik kom niet verder: “\(summary)” doet niets", "I'm stuck: “\(summary)” does nothing"))) }

        await timed(\.waiting) { await hands.waitForPerson() }
        guard !isStopped else { return .end(.stopped) }

        var line = StepRecord(text: summary, recorded: RecordedStep(step, in: view))
        let start = ContinuousClock.now
        func close(_ state: StepRecord.State) {
            line.state = state
            line.duration = Self.seconds(since: start)
            onStep?(line)
        }
        var verdict = gate.check(step, in: view)
        // A second message is another message, a second "Send" of the same one isn't.
        let deed = "\(summary) \(view.snapshot.windowTitle) \(lastTyped) \(picked ?? "")"
        if verdict != .go, settled.contains(deed), !mind.isReplay {
            tried["again", default: 0] += 1
            if tried["again", default: 0] > 1 { return .end(.done(inTheirLanguage("Gedaan: \(summary)", "Done: \(summary)"))) }
            return .passed("You already did “\(summary)”, and that worked. Don't do it twice. Is anything else left? Otherwise write done.")
        }
        // A task that sends or deletes a second time needs a yes: small models forget that
        // they already did.
        if case .countdown(let what) = verdict, lastDeed != nil, !mind.isReplay, !["confirm", "bevestig"].contains(where: summary.lowercased().contains) { verdict = .ask("\(what), once more?") }
        // "Gooi de foto weg" with the invoice picked: look again, and if it stays that way, a person decides.
        if verdict != .go, let picked, !mind.isReplay, SafetyGate.deletesWhatIsPicked(step, in: view) {
            if !request.isAbout(picked) {
                if tried["picked \(picked)", default: 0] == 0 {
                    tried["picked \(picked)"] = 1
                    tried[key] = 0
                    close(.skipped)
                    return .lookAgain("Not done: “\(picked)” is picked now, and the task is: \(request.text) Click the right one first.")
                }
                verdict = .ask("Delete “\(picked.prefix(60))”?")
            } else if case .countdown = verdict { verdict = .countdown("Delete “\(picked.prefix(60))”") }
        }
        // "Merge als alle checks groen zijn": first in words what the screen says about it.
        if verdict != .go, !mind.isReplay, tried["condition", default: 0] == 0, let condition = request.condition {
            tried["condition"] = 1
            // Held back, not tried: the same step may come again once the condition is met.
            tried[key] = 0
            close(.skipped)
            return .lookAgain("Not yet: the task has a condition, “\(condition)”. First write note \"…\" with what the screen says about exactly that. If it isn't so, write fail and why. Only if it is so, do this step.")
        }
        switch verdict {
        case .go: break
        case .refuse(let reason):
            line.text += " (not done: \(reason))"
            close(.failed)
            record.append("\(summary): refused, because \(reason).")
            tried["refused", default: 0] += 1
            if tried["refused", default: 0] >= 3 { return .end(.failed(inTheirLanguage("Dit doe ik niet: \(reason)", "I won't do this: \(reason)"))) }
            return .lookAgain("Nib refused “\(summary)”: \(reason). Find another way or fail.")
        case .countdown(let what):
            onPhase?(.waiting)
            onStep?(line)
            guard await timed(\.waiting, { await hands.countDown(what, step: step, in: view) }) else {
                close(.skipped)
                return .end(.stopped)
            }
        case .ask(let question):
            onPhase?(.waiting)
            onStep?(line)
            guard await timed(\.waiting, { await hands.confirm(question, step: step, in: view) }), !isStopped else {
                close(.skipped)
                return .end(isStopped ? .stopped : .failed(inTheirLanguage("Niet gedaan: je zei geen ja op “\(question)”", "Not done: you didn't say yes to “\(question)”")))
            }
        }
        guard !isStopped else { return .end(.stopped) }

        onPhase?(.working)
        onStep?(line)
        let outcome = await timed(\.acting) { await hands.perform(step, in: view) }
        guard !isStopped else {
            close(.skipped)
            return .end(.stopped)
        }
        switch outcome {
        case .did, .didAndMoved:
            close(.done)
            if case .type(let text, _) = step { lastTyped = text }
            if case .click(.element(let number), _) = step, let element = view.element(number), [.row, .image, .link, .text, .tab].contains(element.kind) { picked = element.label.nonEmpty }
            tried["again"] = 0
            if verdict != .go {
                settled.insert(deed)
                lastDeed = summary
            }
            // The model needs to know what it typed; the history doesn't.
            record.append(step.summary(name: { view.element($0)?.label.nonEmpty }, hidesText: false).prefix(200) + ": done" + Self.newState(step, in: view))
            if step.needsNewLook || verdict != .go { return .lookAgain(nil) }
            if outcome == .did { return .carryOn }
            // Something changed. Still the same things to press (a calculator, a form)? Then
            // the rest of the plan holds, and that saves asking the model again.
            return await hands.stillFits(view) ? .carryOn : .lookAgain(nil)
        case .gone:
            close(.failed)
            return .lookAgain("“\(summary)” wasn't possible: that thing has gone or changed. This is the new screen.")
        case .failed(let reason):
            close(.failed)
            record.append("\(summary): failed, \(reason)")
            return .lookAgain("“\(summary)” failed: \(reason)")
        }
    }

    /// An appointment or a reminder. Nothing on the screen changes, so the rest of the answer
    /// still holds.
    private func plan(_ step: AgentStep, _ summary: String, in view: AgentView) async -> Next {
        guard settled.insert(summary).inserted else { return .passed("“\(summary)” is done already. Don't do it twice.") }
        var line = StepRecord(text: summary)
        let start = ContinuousClock.now
        func close(_ state: StepRecord.State) {
            line.state = state
            line.duration = Self.seconds(since: start)
            onStep?(line)
        }
        onStep?(line)
        switch gate.check(step, in: view) {
        case .go: break
        case .refuse(let reason):
            close(.failed)
            record.append("\(summary): refused, because \(reason).")
            return .lookAgain("Nib refused “\(summary)”: \(reason).")
        case .ask(let question), .countdown(let question):
            onPhase?(.waiting)
            guard await timed(\.waiting, { await hands.confirm(question, step: step, in: view) }), !isStopped else {
                close(.skipped)
                return .end(isStopped ? .stopped : .failed(inTheirLanguage("Niet gedaan: je zei geen ja", "Not done: you didn't say yes")))
            }
        }
        onPhase?(.working)
        switch await timed(\.acting, { await hands.perform(step, in: view) }) {
        case .did, .didAndMoved:
            close(.done)
            lastDeed = summary
            record.append("\(summary): done")
            return .carryOn
        case .gone:
            close(.failed)
            return .lookAgain("“\(summary)” didn't work.")
        case .failed(let reason):
            close(.failed)
            settled.remove(summary)
            record.append("\(summary): failed, \(reason)")
            return .lookAgain("“\(summary)” failed: \(reason)")
        }
    }

    private func point(_ step: AgentStep, _ text: String, number: Int, in view: AgentView) async -> Next {
        onPhase?(.waiting)
        let label = view.element(number)?.label.nonEmpty ?? "this"
        var line = StepRecord(text: text.isEmpty ? inTheirLanguage("Klik op “\(label)”", "Click “\(label)”") : text)
        onStep?(line)
        let start = ContinuousClock.now
        let goesOn = await timed(\.waiting) { await hands.show(line.text, step: step, in: view) }
        line.state = goesOn ? .done : .skipped
        line.duration = Self.seconds(since: start)
        onStep?(line)
        guard goesOn, !isStopped else { return .end(.stopped) }
        record.append("You pointed at “\(label)”: \(line.text). The person went on.")
        return .lookAgain(nil)
    }

    // MARK: The model's answer

    private enum Line: Sendable {
        case text(String)
        case problem(String)
        /// The answer stopped in the middle of this line.
        case cutOff(String)
        case speed(ModelSpeed)
    }

    /// Lines as they are ready, so the first step starts while the model writes the next.
    private func answer(picture: Data?, maxLines: Int) -> AsyncStream<Line> {
        let pieces = mind.plan(chat, picture: picture, maxLines: maxLines)
        let (stream, output) = AsyncStream.makeStream(of: Line.self)
        planning = Task {
            var splitter = LineSplitter()
            var isCutOff = false
            do {
                for try await piece in pieces {
                    switch piece {
                    case .text(let text): for line in splitter.add(text) { output.yield(.text(line)) }
                    case .speed(let speed): output.yield(.speed(speed))
                    case .cutOff: isCutOff = true
                    }
                }
                if let last = splitter.finish() { output.yield(isCutOff ? .cutOff(last) : .text(last)) }
            } catch is CancellationError {
                // Stopped, or enough lines.
            } catch {
                output.yield(.problem(error.localizedDescription))
            }
            output.finish()
        }
        return stream
    }

    /// ", it is on now": otherwise a model loses track of what a click on a checkbox did.
    private static func newState(_ step: AgentStep, in view: AgentView) -> String {
        guard case .click(.element(let number), .single) = step, let element = view.element(number), element.kind == .checkbox, let isOn = element.isOn else { return "" }
        return isOn ? ", it is off now" : ", it is on now"
    }

    private static func quoted(_ step: AgentStep) -> String {
        switch step {
        case .done(let text): "done “\(text)”"
        case .fail(let text): "fail “\(text)”"
        default: "that"
        }
    }

    private static func seconds(since start: ContinuousClock.Instant) -> Double {
        let time = (ContinuousClock.now - start).components
        return Double(time.seconds) + Double(time.attoseconds) / 1e18
    }

    /// What Nib itself says in a task, in the language it was asked in.
    private func inTheirLanguage(_ dutch: String, _ english: String) -> String { SpokenLanguage.isDutch(request.text) ? dutch : english }
}

nonisolated extension AgentStep {
    /// The list numbers it uses.
    var numbers: [Int] {
        switch self {
        case .click(.element(let number), _), .show(let number, _): [number]
        case .set(let number, _): [number]
        case .type(_, let into): into.map { [$0] } ?? []
        case .scroll(_, let over): over.map { [$0] } ?? []
        case .drag(let from, let to): [from, to]
        case .read(let number): [number]
        default: []
        }
    }
}

nonisolated extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

/// Dutch or not, by its everyday words.
nonisolated enum SpokenLanguage {
    private static let dutch: Set<String> = ["de", "het", "een", "en", "van", "op", "naar", "in", "met", "voor", "dat", "dit", "mijn", "ik", "je", "wat", "waar", "hoe", "is", "zet", "maak", "zoek", "stuur", "klik",
                                             "geef", "laat", "zien", "alle", "niet", "die", "bij", "aan", "uit", "mail", "vat", "samen", "schrijf", "welke", "wie", "wanneer", "er", "nieuwe", "nieuw", "deze", "om", "te",
                                             "plak", "wis", "vervang", "verwijder", "alles", "overal", "door", "zin", "regel", "woord", "alinea", "hoofdletters", "verstuur", "selecteer", "kopieer", "druk", "ga", "terug", "verder", "korter", "langer", "ongedaan", "sluit"]
    private static let english: Set<String> = ["the", "a", "an", "and", "of", "on", "to", "in", "with", "for", "that", "this", "my", "i", "you", "what", "where", "how", "is", "put", "make", "find", "send", "click",
                                               "give", "show", "me", "all", "not", "those", "at", "from", "mail", "write", "which", "who", "when", "new", "open", "please", "search", "create",
                                               "paste", "delete", "replace", "remove", "everything", "line", "word", "sentence", "copy", "select", "go", "back", "shorter", "undo", "close"]

    static func isDutch(_ text: String) -> Bool {
        let words = SpokenText.words(text)
        let difference = words.count(where: dutch.contains) - words.count(where: english.contains)
        if difference != 0 { return difference > 0 }
        // No small words to go by: how it is spelled.
        func clues(_ parts: [String]) -> Int { words.count { word in parts.contains { word.contains($0) } } }
        return clues(["ij", "aa", "uu", "sch", "oe", "eeu", "ui", "eel", "eef", "eer", "euw", "ieu", "gen"]) > clues(["th", "sh", "wh", "ing", "ck", "ough", "y"])
    }
}
