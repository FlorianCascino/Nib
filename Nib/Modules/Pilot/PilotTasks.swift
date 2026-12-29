import AppKit
import AVFoundation

/// Runs tasks one after the other: picks the model, gives it the Mac's hands, and keeps
/// what was done.
@MainActor
final class PilotTasks {
    private let context: ModuleContext
    private let settings: PilotSettings
    private let runner: PilotRunner
    private let reasoner: LocalReasoner
    private let store: PilotStore
    private let live: PilotLive
    private let voice = AVSpeechSynthesizer()

    /// The line under the notch.
    var onLine: ((String, StatusTone, Duration?) -> Void)?
    var onFinished: ((TaskRequest, AgentResult) -> Void)?

    /// While the microphone is on Nib keeps quiet, or it would hear itself.
    var isListening: () -> Bool = { false }

    private var loop: AgentLoop?
    private var worker: Task<Void, Never>?
    /// The screen as it was while you were still talking.
    private var known: [UUID: ScreenReading] = [:]
    /// What the model has read of that already.
    private var prepared: AgentLoop.Prepared?
    private var replays: [UUID: Routine] = [:]
    /// The text a task is about, when it came with one.
    private var documents: [UUID: AgentDocument] = [:]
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

    func add(_ requests: [TaskRequest], reading: ScreenReading? = nil, routine: Routine? = nil, about document: AgentDocument? = nil) {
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

    /// It was taken back, so there is nothing to take back twice.
    func forgetLast() { last = nil }

    /// Waits until everything in line is done.
    func finishAll() async { await worker?.value }

    /// Esc: this task and the ones after it.
    func stop() {
        voice.stopSpeaking(at: .immediate)
        live.queue.removeAll()
        known.removeAll()
        replays.removeAll()
        documents.removeAll()
        loop?.stop()
    }

    /// Something said while a task runs, for the model to take along.
    func add(remark: String) { loop?.add(remark) }

    // MARK: While you talk

    /// Lets the model read the screen while you finish your sentence, so it can start on the
    /// first step the moment you let go.
    func readAhead(_ sentence: String, _ reading: ScreenReading) async {
        prepared = nil
        let request = TaskRequest(sentence: sentence, mode: settings.mode)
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

        let hands = MacHands(runner: runner, context: context, settings: settings, reasoner: reasoner)
        hands.onSay = { [weak self] text in self?.say(text) }
        hands.onPause = { [weak self] isPaused in
            self?.live.phase = isPaused ? .paused : .working
            self?.follow()
        }
        var recorded: [RecordedStep] = []
        var pace: TaskPace?
        var result: AgentResult
        do {
            let mind = try await mind(for: request, routine: routine, hands: hands)
            // Stopped while the model was being looked up.
            if runner.isStopped {
                result = .stopped
            } else if let unread {
                result = .failed(runner.isDutch ? "In “\(unread)” staat geen tekst die Nib kan lezen" : "There is no text in “\(unread)” that Nib can read")
            } else {
                let gate = SafetyGate(request: request, countsDown: settings.askFirst)
                let loop = AgentLoop(request: request, mind: mind, hands: hands, gate: gate)
                loop.context = AgentLoop.Context(appNotes: { [notes = store.notes] app in notes.filter { $0.app == app }.map(\.text) },
                                                 remembered: store.generalNotes, today: Self.today(),
                                                 selection: SafetyGate.isPrivate(runner.frontApp()?.bundleIdentifier) ? nil : ScreenReader.selectedText(),
                                                 copied: document == nil ? copied : nil, document: document, prepared: reading == nil ? nil : prepared)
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
                hands.begin(in: runner.frontApp(), known: reading)
                result = await loop.run()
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

    private func mind(for request: TaskRequest, routine: Routine?, hands: MacHands) async throws -> any AgentMind {
        guard let routine else {
            let engine = try await reasoner.engine(for: settings.thinker, .heavy)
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
        store.add(PilotEntry(spoken: routine?.name ?? request.text, result: result.text, tone: result.isGood ? .good : .attention, steps: steps.isEmpty ? nil : steps,
                             mode: request.mode, duration: duration, engine: live.engine.isEmpty ? nil : live.engine, pace: pace,
                             recorded: request.mode == .act && result.isGood && !recorded.isEmpty ? recorded.map(\.withoutText) : nil))
        if result.isGood {
            if request.mode == .act, !recorded.isEmpty { last = (request, recorded) }
            if let routine { store.ran(routine.id) }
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
        if duration > 45 {
            switch result {
            case .done(let text), .answer(let text): context.events.post(.taskFinished(title: text, detail: request.text))
            case .failed(let text): context.events.post(.needsAttention(title: text, detail: request.text))
            case .stopped: break
            }
        }
        onFinished?(request, result)
    }

    /// Keeps the notch and the companion in step with the task.
    private func follow() {
        guard live.isRunning, live.question == nil, !runner.isCountingDown else { return }
        onLine?(live.line, live.phase == .paused ? .attention : .busy, nil)
        runner.overlay.follow(live.line, isThinking: live.phase == .thinking || live.phase == .looking)
    }

    private func say(_ text: String) {
        live.said = text
        onLine?(text, .busy, nil)
        runner.overlay.follow(text, isThinking: false)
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

    private static func explained(_ error: Error) -> String {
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
