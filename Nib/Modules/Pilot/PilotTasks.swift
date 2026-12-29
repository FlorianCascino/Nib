import AppKit
import AVFoundation

/// Runs tasks one after the other: picks the model, gives it the Mac's hands, and keeps
/// what was done.
@MainActor
final class PilotTasks {
    let context: ModuleContext
    private let settings: PilotSettings
    let runner: PilotRunner
    let reasoner: LocalReasoner
    let store: PilotStore
    let live: PilotLive
    private let voice = AVSpeechSynthesizer()

    /// The line under the notch.
    var onLine: ((String, StatusTone, Duration?) -> Void)?
    var onFinished: ((TaskRequest, AgentResult) -> Void)?

    /// For the notch and its alerts.
    var tell: (AppEvent) -> Void = { _ in }

    /// While the microphone is on Nib keeps quiet, or it would hear itself.
    var isListening: () -> Bool = { false }

    private var loop: AgentLoop?
    /// Working in a document instead of on the screen.
    var desk: WorkDesk?
    private var worker: Task<Void, Never>?
    /// The screen as it was while you were still talking.
    private var known: [UUID: ScreenReading] = [:]
    /// What the model has read of that already.
    private var prepared: AgentLoop.Prepared?
    private var replays: [UUID: Routine] = [:]
    /// The text a task is about, when it came with one.
    private var documents: [UUID: AgentDocument] = [:]
    /// A model picked for one task: "with the bigger model".
    private var choices: [UUID: LocalReasoner.Choice] = [:]
    /// What to know from the try before: "you pressed this yourself".
    private var told: [UUID: String] = [:]
    /// What was asked last, for "en stuur die ook naar Jeroen".
    private(set) var exchange: Exchange?
    /// The last task that worked, with the steps as they can be done again.
    private(set) var last: (request: TaskRequest, steps: [RecordedStep])?

    init(context: ModuleContext, settings: PilotSettings, runner: PilotRunner, reasoner: LocalReasoner, store: PilotStore, live: PilotLive) {
        self.context = context
        self.settings = settings
        self.runner = runner
        self.reasoner = reasoner
        self.store = store
        self.live = live
    }

    // MARK: In line

    func add(_ requests: [TaskRequest], reading: ScreenReading? = nil, routine: Routine? = nil, about document: AgentDocument? = nil, with choice: LocalReasoner.Choice? = nil, told: String? = nil) {
        if let first = requests.first {
            choices[first.id] = choice
            self.told[first.id] = told
        }
        for request in requests {
            live.queue.append(request)
            if let routine { replays[request.id] = routine }
        }
        if let first = requests.first, let reading { known[first.id] = reading }
        if let first = requests.first, let document { documents[first.id] = document }
        guard worker == nil else { return }
        worker = Task { [weak self] in
            while let self, !Task.isCancelled, !self.live.queue.isEmpty {
                let next = self.live.queue.removeFirst()
                await self.run(next)
            }
            self?.worker = nil
        }
    }

    func removeFromQueue(_ id: UUID) { live.queue.removeAll { $0.id == id } }

    /// A command counts as well: "zoek het voorstel van vorige week", "mail die naar Anna".
    /// "Scroll omlaag" in between doesn't change what "die" is about.
    func note(_ asked: String, _ result: String) {
        guard SpokenText.words(asked).count >= 4 else { return }
        exchange = Exchange(asked: asked, result: result)
    }

    /// It was taken back, so there is nothing to take back twice.
    func forgetLast() {
        last = nil
        exchange = nil
    }

    /// Waits until everything in line is done.
    func finishAll() async { await worker?.value }

    /// Esc: this task and the ones after it.
    func stop() {
        voice.stopSpeaking(at: .immediate)
        live.queue.removeAll()
        known.removeAll()
        replays.removeAll()
        documents.removeAll()
        choices.removeAll()
        told.removeAll()
        loop?.stop()
        desk?.stop()
    }

    /// Something said while a task runs, for the model to take along.
    func add(remark: String) { loop?.add(remark) }

    // MARK: While you talk

    /// Lets the model read the screen while you finish your sentence, so it can start on the
    /// first step the moment you let go.
    func readAhead(_ sentence: String, _ reading: ScreenReading) async {
        prepared = nil
        let request = TaskRequest(sentence: sentence, mode: settings.mode)
        // In a document it is the document that gets read, not the window.
        guard WorkRoute.find(sentence, front: WorkApp(bundleID: reading.snapshot.bundleID), general: nil) == nil else { return }
        guard !live.isRunning, !SafetyGate.isPrivate(reading.snapshot.bundleID), let engine = try? await reasoner.engine(for: settings.thinker, .heavy) else { return }
        guard engine.chatLimit > 0, !request.isQuestion, !request.isAboutDocument, store.known(request) == nil, !reading.snapshot.elements.isEmpty else { return reasoner.warm(engine) }
        let view = AgentView(snapshot: reading.snapshot, table: await MacHands.table(reading.snapshot, limit: engine.screenLimit, reading: false))
        let app = reading.snapshot.appName
        let turn = AgentPrompt.Turn(request: request, view: view, appNotes: store.notes(for: app), remembered: store.generalNotes, openApps: MacHands.openApps)
        let setting = AgentPrompt.setting(turn, isCompact: false)
        prepared = AgentLoop.Prepared(appName: app, setting: setting, table: view.table)
        reasoner.readAhead([.system(AgentPrompt.system(mode: request.mode, isCompact: false)), .user(setting)], with: engine)
    }

    // MARK: One task

    private func run(_ request: TaskRequest) async {
        let reading = known.removeValue(forKey: request.id)
        var routine = replays.removeValue(forKey: request.id)
        // Done before, with steps that mean the same today: no model needed.
        let isFromMemory = routine == nil
        if routine == nil, let steps = store.known(request) { routine = Routine(name: request.text, request: request, steps: steps) }
        let choice = choices.removeValue(forKey: request.id) ?? settings.thinker
        let told = self.told.removeValue(forKey: request.id)
        let prepared = prepared
        self.prepared = nil
        runner.prepare()
        runner.isDutch = SpokenLanguage.isDutch(request.text)
        live.begin(request)
        onLine?(request.text, .busy, nil)
        var document = documents.removeValue(forKey: request.id)
        var unread: String?
        if document == nil, let file = await file(for: request) {
            if let text = await FileText.read(file) { document = AgentDocument(name: file.lastPathComponent, text: text) }
            else if request.file != nil { unread = file.lastPathComponent }
        }

        // "Vat samen wat ik gekopieerd heb", "stuur Anna de link die ik gekopieerd heb"
        let copied = SafetyGate.isPrivate(runner.frontApp()?.bundleIdentifier) ? nil : Self.copied(for: request)
        if document == nil, request.isQuestion, let copied { document = AgentDocument(name: "what was copied", text: copied) }

        // "En wat staat er over de kosten in?" is about the same text as the question before.
        let before = FollowUp.refersBack(request.text) && routine == nil ? exchange.flatMap { $0.isRecent() ? $0 : nil } : nil
        if document == nil, request.isQuestion { document = before?.document }

        if let app = request.work, routine == nil {
            if document == nil { document = copied.map { AgentDocument(name: "what was copied", text: $0) } }
            if document == nil { document = await material(for: request, in: app) }
            if case .finished(let result) = await work(request, in: app, with: choice, source: document, previous: told ?? before?.told) {
                runner.overlay.hide()
                let end: AgentResult = runner.isStopped ? .stopped : result
                if end.isGood { exchange = Exchange(asked: request.text, result: end.text, steps: live.steps.filter { $0.state == .done }.map(\.text), document: document) }
                finish(request, end, [], routine: nil, pace: nil)
                return
            }
        }

        let hands = MacHands(runner: runner, context: context, settings: settings, reasoner: reasoner)
        hands.isAway = request.isInBackground
        hands.onSay = { [weak self] text in self?.say(text) }
        hands.onPause = { [weak self] isPaused in
            self?.live.phase = isPaused ? .paused : .working
            self?.follow()
        }
        var recorded: [RecordedStep] = []
        var pace: TaskPace?
        var result: AgentResult
        do {
            let mind = try await mind(for: request, choice, routine: routine, hands: hands)
            // Stopped while the model was being looked up.
            if runner.isStopped {
                result = .stopped
            } else if let unread {
                result = .failed(runner.isDutch ? "In “\(unread)” staat geen tekst die Nib kan lezen" : "There is no text in “\(unread)” that Nib can read")
            } else {
                let gate = SafetyGate(request: request, countsDown: settings.askFirst)
                let loop = AgentLoop(request: request, mind: mind, hands: hands, gate: gate)
                var situation = AgentLoop.Context(appNotes: { [notes = store.notes] app in notes.filter { $0.app == app }.map(\.text) },
                                                 remembered: store.generalNotes, today: Self.today(),
                                                 selection: SafetyGate.isPrivate(runner.frontApp()?.bundleIdentifier) ? nil : ScreenReader.selectedText(),
                                                 copied: document == nil ? copied : nil, document: document, previous: told ?? before?.told, prepared: nil)
                hands.begin(in: runner.frontApp(), known: reading)
                if settings.plansFirst, routine == nil, request.mode == .act, !request.isQuestion {
                    switch await plan(request, mind, hands, gate, situation) {
                    case .agreed(let plan): situation.plan = plan
                    case .none: break
                    case .refused:
                        runner.stop()
                    }
                } else if reading != nil { situation.prepared = prepared }
                loop.context = situation
                loop.onPhase = { [weak self] phase in
                    self?.live.phase = switch phase {
                    case .looking: .looking
                    case .thinking: .thinking
                    case .working: .working
                    case .waiting: .waiting
                    }
                    self?.follow()
                }
                loop.onStep = { [weak self] step in
                    if step.state == .done, let one = step.recorded { recorded.append(one) }
                    self?.live.update(step)
                    self?.follow()
                }
                self.loop = loop
                result = runner.isStopped ? .stopped : await loop.run()
                hands.end()
                pace = loop.pace
                self.loop = nil
            }
        } catch {
            result = .failed(Self.explained(error))
        }
        runner.overlay.hide()
        if runner.isStopped, case .failed = result { result = .stopped }
        if isFromMemory, routine != nil { live.engine = live.engine == "Routine" ? "the steps of last time" : live.engine }
        if result.isGood { exchange = Exchange(asked: request.text, result: result.text, steps: live.steps.filter { $0.state == .done }.map(\.text), document: document) }
        finish(request, result, recorded, routine: isFromMemory ? nil : routine, pace: pace)
    }

    /// The copied text, when the task speaks of it. A password manager marks what it copies;
    /// that stays out.
    private static func copied(for request: TaskRequest) -> String? {
        let mention = ClipboardMention(request.text)
        let board = NSPasteboard.general
        guard mention != .none, board.types?.contains(NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) != true, let text = board.string(forType: .string) else { return nil }
        return mention == .link ? CopiedText.link(in: text) : text
    }

    private enum Agreement { case none, agreed(String), refused }

    /// Has the model write down what it would do, and asks whether that is right.
    private func plan(_ request: TaskRequest, _ mind: any AgentMind, _ hands: MacHands, _ gate: SafetyGate, _ context: AgentLoop.Context) async -> Agreement {
        var rehearsal = request
        rehearsal.mode = .rehearse
        let loop = AgentLoop(request: rehearsal, mind: mind, hands: hands, gate: gate)
        loop.context = context
        var steps: [String] = []
        loop.onStep = { steps.append($0.text) }
        loop.onPhase = { [weak self] _ in
            self?.live.phase = .thinking
            self?.follow()
        }
        self.loop = loop
        let result = await loop.run()
        self.loop = nil
        guard !runner.isStopped else { return .refused }
        // One step isn't a plan, and what it can't foresee it still can try.
        guard result.isGood, steps.count > 1 else { return .none }
        let plan = steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        runner.overlay.show(answer: plan, for: .seconds(90))
        live.phase = .waiting
        return await runner.askYes((runner.isDutch ? "Zal ik het zo doen?\n" : "Shall I do it like this?\n") + plan) ? .agreed(plan) : .refused
    }

    private func mind(for request: TaskRequest, _ choice: LocalReasoner.Choice, routine: Routine?, hands: MacHands) async throws -> any AgentMind {
        guard let routine else {
            let engine = try await reasoner.engine(for: choice, .heavy)
            live.engine = engine.name
            return EngineMind(reasoner: reasoner, engine: engine)
        }
        // A routine runs without a model; one only steps in when the screen has changed.
        live.engine = "Routine"
        let engine = try? await reasoner.engine(for: settings.thinker, .heavy)
        return RoutineMind(routine, next: engine.map { EngineMind(reasoner: reasoner, engine: $0) }) { hands.view }
    }

    private func finish(_ request: TaskRequest, _ result: AgentResult, _ recorded: [RecordedStep], routine: Routine?, pace: TaskPace?) {
        let duration = live.started.map { Date.now.timeIntervalSince($0) } ?? 0
        // The history gets what was done, without what was typed.
        let steps = live.steps.map { step in
            var plain = step
            plain.recorded = nil
            if plain.state == .running { plain.state = .skipped }
            return plain
        }
        store.add(PilotEntry(spoken: routine?.title ?? request.text, result: result.text, tone: result.isGood ? .good : .attention, steps: steps.isEmpty ? nil : steps,
                             mode: request.mode, duration: duration, engine: live.engine.isEmpty ? nil : live.engine, pace: pace,
                             recorded: request.mode == .act && result.isGood && !recorded.isEmpty ? recorded.map(\.withoutText) : nil))
        if let speed = pace?.model, speed.read > 0 { context.events.post(.modelRan(name: live.engine, speed: speed)) }
        if result.isGood {
            if request.mode == .act, !recorded.isEmpty {
                last = (request, recorded)
                runner.places.trace = nil // this one is the last now
            }
            if let routine { store.ran(routine.id) }
        }
        if case .failed(let reason) = result, !(request.mode == .rehearse) {
            live.failure = PilotLive.Failure(request: request, reason: reason, step: steps.last { $0.state != .done }?.text)
            lookForBetter(than: live.engine)
        }
        live.end()
        switch result {
        case .answer(let text):
            onLine?(text, .good, Self.readingTime(text))
            runner.overlay.show(answer: text, for: Self.readingTime(text))
            speak(text)
        case .done(let text):
            onLine?(text, .good, .seconds(3))
            if request.mode != .rehearse { speak(text) }
        case .failed(let text):
            onLine?(text, .attention, .seconds(6))
            speak(text)
        case .stopped:
            onLine?("Stopped", .attention, .seconds(1.5))
        }
        // You may have looked away from a long one.
        if duration > 45 || request.isInBackground {
            switch result {
            case .done(let text), .answer(let text): tell(.taskFinished(title: text, detail: request.text))
            case .failed(let text): tell(.needsAttention(title: text, detail: request.text))
            case .stopped: break
            }
        }
        onFinished?(request, result)
    }

    /// A better model may be on this Mac already.
    private func lookForBetter(than name: String) {
        guard settings.thinker != .off else { return }
        Task { [weak self] in
            guard let probe = await LlamaServer.probe(), LocalReasoner.isLocal(probe.url) else { return }
            self?.live.failure?.better = ModelAdvice.better(than: name, of: probe.models)
        }
    }

    /// Keeps the notch and the companion in step with the task.
    func follow() {
        guard live.isRunning, live.question == nil, !runner.isCountingDown else { return }
        onLine?(live.line, live.phase == .paused ? .attention : .busy, nil)
        // In the background Nib stays out of the way.
        if live.request?.isInBackground != true { runner.overlay.follow(live.line, isThinking: live.phase == .thinking || live.phase == .looking) }
    }

    private func say(_ text: String) {
        live.said = text
        onLine?(text, .busy, nil)
        if live.request?.isInBackground != true { runner.overlay.follow(text, isThinking: false) }
        speak(text)
    }

    func speak(_ text: String) {
        guard settings.speaks, !text.isEmpty, !isListening() else { return }
        let words = AVSpeechUtterance(string: text)
        let language = SpokenLanguage.isDutch(text) ? (settings.speaksDutch ? settings.language : "nl-NL") : (settings.speaksDutch ? "en-US" : settings.language)
        // The best voice that is on this Mac already.
        words.voice = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == language }.max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: language)
        voice.speak(words)
    }

    /// The file a question is about: the one that was found, or the document in front.
    private func file(for request: TaskRequest) async -> URL? {
        if let path = request.file { return URL(fileURLWithPath: path) }
        guard request.isAboutDocument, let app = runner.frontApp(), !SafetyGate.isPrivate(app.bundleIdentifier) else { return nil }
        return await CurrentFile.find(in: app)
    }

    // MARK: Small things

    static func readingTime(_ text: String) -> Duration { .seconds(min(max(Double(text.count) / 14, 4), 25)) }

    static func today(_ date: Date = .now) -> String {
        // English names, as the rest of the prompt.
        date.formatted(Date.FormatStyle(date: .complete, time: .shortened, locale: Locale(identifier: "en_GB")))
    }

    static func explained(_ error: Error) -> String {
        if case LocalReasoner.Failure.noModel = error { return "This needs a local model. Settings → Pilot shows which one fits this Mac." }
        return error.localizedDescription
    }
}

/// A local model as the loop's mind.
@MainActor
final class EngineMind: AgentMind {
    private let reasoner: LocalReasoner
    private let engine: LocalReasoner.Engine

    init(reasoner: LocalReasoner, engine: LocalReasoner.Engine) {
        self.reasoner = reasoner
        self.engine = engine
    }

    var screenLimit: Int { engine.screenLimit }
    var seesPictures: Bool { engine.seesPictures }
    var isCompact: Bool { engine == .apple }
    let isReplay = false
    var chatLimit: Int { engine.chatLimit }

    func plan(_ chat: [ChatMessage], picture: Data?, maxLines: Int) -> AsyncThrowingStream<PlanPiece, Error> {
        reasoner.plan(chat, picture: picture, grammar: PlanLine.grammar(maxLines: maxLines, allowsSpots: picture != nil), maxLines: maxLines, with: engine)
    }
}
