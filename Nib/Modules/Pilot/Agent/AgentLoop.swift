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
    func plan(system: String, user: String, picture: Data?, maxLines: Int) -> AsyncThrowingStream<String, Error>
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
    func look(limit: Int, reading: Bool, withPicture: Bool) async -> AgentView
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
    private var record: [String] = []
    private var steps = 0
    private var tried: [String: Int] = [:]
    /// Things that can't be undone and are done: once is enough.
    private var settled: Set<String> = []
    private var lastTyped = ""
    private var noted: String?
    /// The last of those, for when the model doesn't see that it is finished.
    private var lastDeed: String?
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
        var didAct = false
        var lastSnapshot: ScreenSnapshot?
        var carried: String?
        /// Every number on the screens so far: an answer with another one was made up.
        let seeks = request.isQuestion || request.wantsToKnow
        var seen = Self.numbers(in: [request.text, context.selection ?? "", context.today, context.remembered.joined(separator: " ")].joined(separator: " "))

        while !isStopped {
            guard looks < limits.turns, steps < limits.steps else { return .failed(inTheirLanguage("Dit duurde te veel stappen, dus ik ben gestopt", "This took too many steps, so I stopped")) }
            guard ContinuousClock.now - start < limits.time else { return .failed(inTheirLanguage("Dit duurde te lang, dus ik ben gestopt", "This took too long, so I stopped")) }

            onPhase?(.looking)
            let view = await hands.look(limit: mind.screenLimit, reading: request.isQuestion, withPicture: wantsPicture && mind.seesPictures)
            looks += 1
            guard !isStopped else { return .stopped }
            if didAct, feedback == nil, lastFingerprint == view.fingerprint {
                feedback = "Nothing on the screen changed after that. If it should have, try another way."
            }
            lastFingerprint = view.fingerprint
            didAct = false
            if seeks { for element in view.snapshot.elements { seen.formUnion(Self.numbers(in: element.label)); if let value = element.value { seen.formUnion(Self.numbers(in: value)) } } }
            if let last = lastSnapshot, last.appName != view.snapshot.appName, !SafetyGate.isPrivate(last.bundleID) {
                let text = last.gist(limit: mind.isCompact ? 400 : 900)
                if !text.isEmpty { carried = "\(last.appName) said before this:\n\(text)" }
            }
            lastSnapshot = view.snapshot
            if wantsPicture, !mind.seesPictures { feedback = "There is no picture: this model can't see. Use the list." }
            wantsPicture = false

            let turn = AgentPrompt.Turn(request: request, record: record, feedback: feedback, view: view,
                                        appNotes: context.appNotes(view.snapshot.appName), remembered: context.remembered,
                                        openApps: hands.openApps, selection: context.selection, carried: carried, today: context.today)
            feedback = nil
            onPhase?(.thinking)
            let maxLines = request.mode == .rehearse ? 12 : (mind.isCompact ? 3 : 6)
            let lines = answer(to: turn, maxLines: maxLines)
            var count = 0
            var ending: AgentStep?
            var useless: [String] = []
            var error: String?

            batch: for await line in lines {
                guard !isStopped else { break }
                switch line {
                case .problem(let text):
                    error = text
                    break batch
                case .text(let raw):
                    guard let step = PlanLine.parse(raw) else {
                        useless.append(raw)
                        continue
                    }
                    count += 1
                    if step.ends {
                        ending = step
                        break batch
                    }
                    let next = await take(step, in: view)
                    switch next {
                    case .skipped: break
                    case .passed(let remark): feedback = remark
                    case .carryOn, .lookAgain, .end: if step.acts { didAct = true }
                    }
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
            guard !isStopped else { return .stopped }
            if let error { return .failed(error) }

            if let ending {
                // It said "done" in the same breath as the steps: only the new screen tells.
                // An answer in the same breath as the steps can't come from the screen they led to.
                if case .answer = ending, didAct, claimed == nil {
                    claimed = ending
                    await hands.settle(atMost: 4)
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
                if case .done = ending, request.mode == .act, didAct, claimed == nil {
                    claimed = ending
                    await hands.settle(atMost: 2.5)
                    feedback = "Your steps are done, and you wrote \(Self.quoted(ending)). This is the screen now. Unless it shows that something went wrong or is still missing, write done again. Don't repeat what is done."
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
                    if request.isQuestion, !text.isEmpty { return .answer(worded(text)) }
                    return .done(text.isEmpty ? inTheirLanguage("Klaar", "Done") : text)
                case .fail(let text):
                    // One more try with a picture, when it hadn't seen one.
                    if view.picture == nil, mind.seesPictures, !didAct, record.count < 40, tried["fail", default: 0] == 0, view.table.ids.count < 40 {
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
                await hands.settle(atMost: 4)
            }
        }
        return .stopped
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
        guard case .click(.named(let name), .single) = step else { return step }
        // Something of the list, by name instead of by number.
        let named = view.table.ids.enumerated().filter { SpokenText.normalize(view.snapshot.elements[$0.element].label) == SpokenText.normalize(name) }
        if named.count == 1 { return .click(.element(named[0].offset + 1), .single) }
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
            guard let element = view.element(number), element.isOn != isOn else {
                record.append("\(summary): it was already so")
                return .carryOn
            }
            step = .click(.element(number), .single)
        }

        if request.mode == .rehearse {
            if step.acts || step == .look { onStep?(StepRecord(text: summary, state: .skipped)) }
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
        case .wait(let seconds):
            onPhase?(.waiting)
            let started = ContinuousClock.now
            await hands.settle(atMost: Double(seconds))
            // Quiet already: give a page that hasn't started yet the time that was asked.
            while !isStopped, Self.seconds(since: started) < min(Double(seconds), 6) { try? await Task.sleep(for: .milliseconds(150)) }
            record.append("Waited")
            return .lookAgain(nil)
        case .ask(let question):
            onPhase?(.waiting)
            onStep?(StepRecord(text: summary, state: .done))
            guard let reply = await hands.ask(question), !isStopped else {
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
        let key = "\(step) \(view.fingerprint)"
        let patience = switch step {
        case .press, .scroll: 4
        default: 1
        }
        if !mind.isReplay { tried[key, default: 0] += 1 }
        if tried[key, default: 0] == patience + 1 { return .lookAgain("You did “\(summary)” before on this same screen and it changed nothing. Try something else.") }
        if tried[key, default: 0] > patience + 1, let deed = lastDeed { return .end(.done(inTheirLanguage("Gedaan: \(deed)", "Done: \(deed)"))) }
        if tried[key, default: 0] > patience + 1 { return .end(.failed(inTheirLanguage("Ik kom niet verder: “\(summary)” doet niets", "I'm stuck: “\(summary)” does nothing"))) }

        await hands.waitForPerson()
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
        let deed = "\(summary) \(view.snapshot.windowTitle) \(lastTyped)"
        if verdict != .go, settled.contains(deed), !mind.isReplay {
            tried["again", default: 0] += 1
            if tried["again", default: 0] > 1 { return .end(.done(inTheirLanguage("Gedaan: \(summary)", "Done: \(summary)"))) }
            return .passed("You already did “\(summary)”, and that worked. Don't do it twice. Is anything else left? Otherwise write done.")
        }
        // A task that sends or deletes a second time needs a yes: small models forget that
        // they already did.
        if case .countdown(let what) = verdict, lastDeed != nil, !mind.isReplay, !["confirm", "bevestig"].contains(where: summary.lowercased().contains) { verdict = .ask("\(what), once more?") }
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
            guard await hands.countDown(what, step: step, in: view) else {
                close(.skipped)
                return .end(.stopped)
            }
        case .ask(let question):
            onPhase?(.waiting)
            onStep?(line)
            guard await hands.confirm(question, step: step, in: view), !isStopped else {
                close(.skipped)
                return .end(isStopped ? .stopped : .failed(inTheirLanguage("Niet gedaan: je zei geen ja op “\(question)”", "Not done: you didn't say yes to “\(question)”")))
            }
        }
        guard !isStopped else { return .end(.stopped) }

        onPhase?(.working)
        onStep?(line)
        let outcome = await hands.perform(step, in: view)
        guard !isStopped else {
            close(.skipped)
            return .end(.stopped)
        }
        switch outcome {
        case .did, .didAndMoved:
            close(.done)
            if case .type(let text, _) = step { lastTyped = text }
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

    private func point(_ step: AgentStep, _ text: String, number: Int, in view: AgentView) async -> Next {
        onPhase?(.waiting)
        let label = view.element(number)?.label.nonEmpty ?? "this"
        var line = StepRecord(text: text.isEmpty ? inTheirLanguage("Klik op “\(label)”", "Click “\(label)”") : text)
        onStep?(line)
        let start = ContinuousClock.now
        let goesOn = await hands.show(line.text, step: step, in: view)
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
    }

    /// Lines as they are ready, so the first step starts while the model writes the next.
    private func answer(to turn: AgentPrompt.Turn, maxLines: Int) -> AsyncStream<Line> {
        let system = AgentPrompt.system(mode: request.mode, isCompact: mind.isCompact, hasPicture: turn.view.picture != nil)
        let user = AgentPrompt.user(turn, isCompact: mind.isCompact)
        let pieces = mind.plan(system: system, user: user, picture: turn.view.picture, maxLines: maxLines)
        let (stream, output) = AsyncStream.makeStream(of: Line.self)
        planning = Task {
            var splitter = LineSplitter()
            do {
                for try await piece in pieces {
                    for line in splitter.add(piece) { output.yield(.text(line)) }
                }
                if let last = splitter.finish() { output.yield(.text(last)) }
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
                                             "geef", "laat", "zien", "alle", "niet", "die", "bij", "aan", "uit", "mail", "vat", "samen", "schrijf", "welke", "wie", "wanneer", "er", "nieuwe", "nieuw", "deze", "om", "te"]
    private static let english: Set<String> = ["the", "a", "an", "and", "of", "on", "to", "in", "with", "for", "that", "this", "my", "i", "you", "what", "where", "how", "is", "put", "make", "find", "send", "click",
                                               "give", "show", "me", "all", "not", "those", "at", "from", "mail", "write", "which", "who", "when", "new", "open", "please", "search", "create"]

    static func isDutch(_ text: String) -> Bool {
        let words = SpokenText.words(text)
        let difference = words.count(where: dutch.contains) - words.count(where: english.contains)
        if difference != 0 { return difference > 0 }
        // No small words to go by: how it is spelled.
        func clues(_ parts: [String]) -> Int { words.count { word in parts.contains { word.contains($0) } } }
        return clues(["ij", "aa", "uu", "sch", "oe", "eeu", "ui", "eel", "eef", "eer", "euw", "ieu", "gen"]) > clues(["th", "sh", "wh", "ing", "ck", "ough", "y"])
    }
}
