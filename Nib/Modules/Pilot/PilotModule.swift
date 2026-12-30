import AppKit
import SwiftUI

/// Say or type what you want and Nib does it on this Mac: a click or a key at once, by
/// rules; something with more to it step by step, with a model that runs here. Or it shows
/// you where to click. Hold one key to dictate, another to say what you want.
@MainActor
@Observable
final class PilotModule: AssistantModule {
    let id = "pilot"
    let title = "Pilot"
    let systemImage = "cursorarrow.rays"

    enum Mode: Equatable { case idle, dictating, commanding, handsFree }

    private(set) var mode: Mode = .idle
    private(set) var isWorking = false
    private(set) var languageState: SpeechListener.LanguageState = .unknown
    /// The other of Dutch and English, which listens along.
    private(set) var otherLanguageState: SpeechListener.LanguageState = .unknown
    private(set) var lastError: String?

    let settings = PilotSettings()
    let waiting = PilotWaiting()
    let reasoner = LocalReasoner()
    let live = PilotLive()
    let speech: SpeechEngines
    let store: PilotStore

    @ObservationIgnored private var context: ModuleContext?
    @ObservationIgnored private(set) var runner: PilotRunner?
    @ObservationIgnored private var tasks: PilotTasks?
    /// A model is being made ready for the sentence that is being said.
    @ObservationIgnored private var hasWarmed = false
    /// For "do that again".
    @ObservationIgnored private var lastSaid: String?
    /// How much was in the calendar and reminders because of Nib before the last thing it did.
    @ObservationIgnored private var agendaMark = 0
    /// Out of the notes of a meeting, to go through one by one.
    private(set) var points: [ActionPoint] = []
    @ObservationIgnored private var quitObserver: NSObjectProtocol?
    @ObservationIgnored private let listener = SpeechListener()
    @ObservationIgnored private let keys = HoldKeyMonitor()
    @ObservationIgnored private var quickAsk: QuickAskController?
    @ObservationIgnored private let clicks = ClickCatcher()
    /// The focus timer runs, and what waits for its end.
    @ObservationIgnored private var isInFocus = false
    @ObservationIgnored private var held: [AppEvent] = []
    @ObservationIgnored private var isCatchingClick = false
    @ObservationIgnored private var subscription: EventSubscription?
    @ObservationIgnored private var reading: Task<ScreenReading, Never>?
    @ObservationIgnored private var talk: Task<Void, Never>?
    /// What was dictated and what was asked in between, when the command key was held along.
    @ObservationIgnored private var parts: [(isOrder: Bool, text: String)] = []
    @ObservationIgnored private var cutting: Task<Void, Never>?
    /// Hands-free text on its way to the field.
    @ObservationIgnored private var settling: Task<Void, Never>?
    /// The command key is down while dictating.
    @ObservationIgnored private var isOrdering = false
    /// Words have come in since the key went down.
    @ObservationIgnored private var hasHeard = false
    @ObservationIgnored private var hasLookedForCaret = false
    @ObservationIgnored private var caret: CGRect?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var lineTask: Task<Void, Never>?
    @ObservationIgnored private var silence: Task<Void, Never>?
    /// Hands-free, and what you say is text for the field you are in.
    private(set) var isTakingText = false
    /// It began with "dicteer" on a held key: "klaar" ends the listening too.
    @ObservationIgnored private var listensForTextOnly = false
    /// Hands-free, and one of the keys is held down.
    @ObservationIgnored private var heldKey: HoldKey?
    /// Since when words are coming in, and when the last one came.
    @ObservationIgnored private var talkSince: Date?
    @ObservationIgnored private var lastHeard = Date.distantPast
    /// Goes up at every Esc, so work that was still in line doesn't start after it.
    @ObservationIgnored private var stops = 0
    /// Questions an order already dealt with or left to you, so it doesn't repeat itself.
    @ObservationIgnored private var handled: [Int: Date] = [:]

    /// Hands-free listening ends by itself after this long without a command.
    static let handsFreeLimit: Duration = .seconds(180)
    static let claudeBundleID = "com.anthropic.claudefordesktop"

    init(store: PilotStore = PilotStore()) {
        self.store = store
        speech = SpeechEngines(reasoner: reasoner)
    }

    // MARK: Lifecycle

    func start(context: ModuleContext) {
        self.context = context
        let runner = PilotRunner(context: context, settings: settings, reasoner: reasoner, live: live)
        runner.notes = { [store] app in store.notes(for: app) }
        runner.onProgress = { [weak self] text, tone in self?.show(text, tone: tone) }
        runner.onTask = { [weak self] request in self?.startTask(request, reading: nil) }
        runner.numbers.isFrozen = { [weak self] in self?.holdsNumbersStill ?? false }
        runner.numbers.isHidden = { [weak self] in self?.hidesNumbers ?? true }
        runner.overlay.onAway = { [events = context.events] isAway in events.post(.mascotAway(isAway)) }
        self.runner = runner
        applyCompanion()
        reasoner.stay = settings.stay
        speech.stay = settings.stay
        speech.start()
        let tasks = PilotTasks(context: context, settings: settings, runner: runner, reasoner: reasoner, store: store, live: live)
        tasks.onLine = { [weak self] text, tone, time in self?.show(text, tone: tone, for: time) }
        tasks.tell = { [weak self] event in self?.tell(event) }
        tasks.isListening = { [weak self] in self?.mode != .idle }
        self.tasks = tasks
        quitObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [store, speech] _ in
            MainActor.assumeIsolated {
                store.saveNow()
                speech.stop()
            }
        }
        keys.onOutput = { [weak self] output in self?.keyChanged(output) }
        keys.onEscape = { [weak self] in self?.escape() }
        keys.keepsThroughClicks = { [weak self] in self.map { $0.hasHeard && ($0.mode == .commanding || $0.mode == .dictating || $0.heldKey != nil) } ?? false }
        applyKeys()
        keys.start()
        let quickAsk = QuickAskController(module: self)
        self.quickAsk = quickAsk
        context.hotkeys.register(.pilotQuickAsk) { [weak quickAsk] in quickAsk?.toggle() }
        waiting.onDue = { [weak self] command in await self?.runDue(command) }
        waiting.onMissed = { [weak self] command, reason in self?.missed(command, reason) }
        waiting.onCheck = { [weak self] order in await self?.check(order) }
        waiting.start()
        subscription = context.events.subscribe { [weak self] event in
            switch event {
            case .needsAttention(_, _, let notice):
                self?.waiting.checkNow()
                if let source = notice?.source { self?.happened(.asks(source)) }
            case .taskFinished(_, _, let notice):
                if let source = notice?.source { self?.happened(.finished(source)) }
            case .timerStarted: self?.isInFocus = true
            case .timerStopped, .breakStarted: self?.endFocus()
            case .timerFinished(let kind):
                self?.endFocus()
                if kind == .focus { self?.happened(.focusDone) }
            case .recordingFinished(let title, let notes):
                self?.happened(.recordingDone, about: notes.isEmpty ? nil : AgentDocument(name: title, text: notes))
            case .actionPoints(let title, let notes): self?.take(points: ActionPoint.list(in: notes, from: title))
            case .panelShown(let isShown): self?.runner?.overlay.isNibHome = isShown
            default: break
            }
        }
        refreshLanguage()
    }

    func stop() {
        keys.stop()
        context?.hotkeys.unregister(.pilotQuickAsk)
        quickAsk?.hide()
        quickAsk = nil
        waiting.stop()
        subscription?.cancel()
        subscription = nil
        talk?.cancel()
        work?.cancel()
        silence?.cancel()
        tasks?.stop()
        runner?.stop()
        runner?.numbers.stop()
        runner?.overlay.dropCompanion()
        if let quitObserver { NotificationCenter.default.removeObserver(quitObserver) }
        quitObserver = nil
        store.saveNow()
        endText()
        mode = .idle
        speech.stop()
        Task { [listener, reasoner] in
            await listener.cancel()
            await reasoner.unloadAll()
        }
        show(nil)
        runner = nil
        tasks = nil
        context = nil
    }

    /// "Mail": what a typed task is about.
    var appInFront: String? { runner?.frontApp()?.localizedName }

    /// What Pilot did by itself can wait until your focus time is over. Questions can't.
    private func tell(_ event: AppEvent) {
        if isInFocus { held.append(event) } else { context?.events.post(event) }
    }

    private func endFocus() {
        isInFocus = false
        let waiting = held
        held = []
        for event in waiting { context?.events.post(event) }
    }

    var isBusy: Bool { mode != .idle || !waiting.isEmpty || live.isRunning || runner?.numbers.isOn == true }

    /// The number you are saying is the one you saw.
    private var holdsNumbersStill: Bool {
        mode == .commanding || heldKey != nil || isWorking || runner?.hasPending == true || runner?.isCountingDown == true || Date.now.timeIntervalSince(lastHeard) < 1.6
    }

    private var hidesNumbers: Bool { mode == .dictating || isTakingText || heldKey == settings.dictateKey || live.isRunning || runner?.overlay.isNibHome == true }

    func applyCompanion() {
        runner?.overlay.showsCompanion = settings.showsCompanion
        if !settings.showsCompanion { runner?.overlay.dropCompanion() }
    }

    func applyKeys() {
        var all: Set<HoldKey> = [settings.dictateKey, settings.commandKey]
        if settings.commandKey == .rightOption { all.insert(.leftOption) }
        keys.keys = all
    }

    // MARK: Keys

    private func keyChanged(_ output: HoldKeyMachine.Output) {
        let output = settings.leftOptionToo ? output.asRightOption : output
        switch output {
        case .began(.leftOption):
            pointAtRightKey()
        case .ended(.leftOption), .cancelled(.leftOption):
            break
        case .joined(let key):
            // Dictating, and now something to do in between.
            guard mode == .dictating, isCommandKey(key), !isOrdering else { return }
            cut(isOrder: false)
            isOrdering = true
            show("Say what to do, then let go of \(key.title)", tone: .live)
        case .left(let key):
            guard isOrdering, isCommandKey(key) else { return }
            cut(isOrder: true)
            isOrdering = false
        case .began(let key):
            guard mode != .handsFree else { return holdHandsFree(key) }
            begin(key == settings.commandKey ? .commanding : .dictating)
        case .ended:
            if heldKey != nil { return releaseHandsFree() }
            guard mode == .commanding || mode == .dictating else { return }
            finish()
        case .cancelled:
            if heldKey != nil { return releaseHandsFree(isCancelled: true) }
            guard mode == .commanding || mode == .dictating else { return }
            cancelListening()
        case .tapped(let key):
            guard key == settings.commandKey, let runner else { return }
            if runner.isCountingDown { runner.hurry() }
            else if live.isRunning { runner.answer(.yes) }
            else if runner.hasPending { execute([.yes], spoken: "✓") }
        case .doubleTapped(let key):
            guard key == settings.commandKey, runner?.isCountingDown != true, !isWorking, !live.isRunning else { return }
            toggleHandsFree()
        case .wait:
            break
        }
    }

    /// Along with the dictation key either ⌥ will do: there it can't mean anything else.
    private func isCommandKey(_ key: HoldKey) -> Bool { key == settings.commandKey || (key == .leftOption && settings.commandKey == .rightOption) }

    /// Settles what was said with the keys as they were.
    private func cut(isOrder: Bool) {
        let before = cutting
        cutting = Task { [weak self] in
            await before?.value
            guard let self else { return }
            let text = WordList.corrected(await self.listener.cut(), with: self.store.words)
            guard !text.isEmpty, !Task.isCancelled else { return }
            self.parts.append((isOrder, text))
        }
    }

    /// The left ⌥ was held: that isn't the one. Said a few times at most.
    private func pointAtRightKey() {
        let shown = UserDefaults.standard.integer(forKey: "pilot.leftOptionHints")
        guard mode == .idle, !isWorking, !live.isRunning, shown < 4 else { return }
        UserDefaults.standard.set(shown + 1, forKey: "pilot.leftOptionHints")
        show(settings.speaksDutch ? "Houd de rechter ⌥ ingedrukt, naast de pijltjes. Of zet de linker aan in Settings → Pilot" : "Hold the right ⌥, next to the arrow keys. Or turn on the left one in Settings → Pilot", tone: .attention, for: .seconds(5))
    }

    /// Esc stops whatever Nib is doing; it still reaches the app you are in.
    private func escape() {
        guard mode != .idle || isWorking || live.isRunning || isCatchingClick || runner?.hasPending == true || runner?.isCountingDown == true || runner?.numbers.isOn == true else { return }
        stopWork()
        runner?.numbers.stop()
        if mode == .handsFree { stopHandsFree() } else { cancelListening() }
    }

    /// The Stop button: the task, and what stands in line.
    func stopTasks() { stopWork() }

    private func stopWork() {
        stops += 1
        clicks.cancel()
        tasks?.stop()
        runner?.stop()
    }

    // MARK: Listening

    private func begin(_ mode: Mode) {
        guard let context, talk == nil else { return }
        guard context.permissions.checkAccessibility() else {
            fail("Nib needs Accessibility to press and type for you", spoken: nil)
            return
        }
        self.mode = mode
        lastError = nil
        hasWarmed = false
        hasHeard = false
        isOrdering = false
        parts = []
        cutting = nil
        endText()
        talkSince = nil
        hideDraft()
        show("Listening…", tone: .live)
        if settings.speech != .system { speech.warm(settings.speech) }
        prepareReading()
        talk = Task { [weak self] in
            await self?.listen()
            self?.talk = nil
        }
    }

    /// Reads the screen while you talk, so the answer is there when you stop.
    private func prepareReading() {
        guard let app = runner?.frontApp(), !SafetyGate.isPrivate(app.bundleIdentifier) else {
            reading = nil
            return
        }
        let target = ScreenReader.Target(app)
        let task = Task { await ScreenReader.read(target) }
        reading = task
        Task { [weak self] in
            let result = await task.value
            guard let self, self.mode != .idle else { return }
            await self.listener.addHints(self.store.words.map(\.word) + result.snapshot.vocabulary(limit: 80) + (self.mode == .dictating || self.isTakingText ? Self.writingWords : Self.commandWords))
        }
    }

    private func listen() async {
        guard let context else { return }
        guard await context.permissions.requestMicrophone() else {
            fail("Nib may not use the microphone. Allow it in System Settings.", spoken: nil)
            return
        }
        guard mode != .idle else { return }
        let handsFree = mode == .handsFree
        listener.expects = mode == .dictating || isTakingText ? .text : .command
        listener.isCommand = { [weak self] in self?.parser.parse($0) != nil }
        do {
            try await listener.start(locale: settings.locale, second: settings.otherLocale, hints: store.words.map(\.word) + (mode == .dictating ? (settings.ordersInDictation ? Self.writingWords : []) : Self.commandWords), handsFree: handsFree, microphone: settings.microphone, records: settings.speech != .system) { [weak self] update in
                self?.heard(update)
            }
        } catch is CancellationError {
            return
        } catch {
            if case SpeechListener.Failure.languageMissing = error { languageState = .missing }
            fail(error.localizedDescription, spoken: nil)
        }
    }

    private func heard(_ update: SpeechListener.Update) {
        guard mode != .idle else { return }
        if update.isPhraseDone {
            // A question or a running task hears you first.
            if isTakingText, !live.isRunning, live.question == nil, runner?.hasPending != true { take(update.text) } else { phrase(update.text) }
            talkSince = nil
        } else if !update.text.isEmpty {
            hasHeard = true
            lastHeard = .now
            if talkSince == nil { talkSince = .now }
            if !isWorking, !live.isRunning { show(update.text, tone: .live) }
            if mode == .dictating || isTakingText || heldKey == settings.dictateKey { showDraft(update.text) }
            if mode == .commanding { warmUp(for: update.text) }
        }
    }

    /// The words below the cursor. Where that is, is asked once: an app may be slow to tell.
    private func showDraft(_ text: String) {
        guard settings.showsDraft, let runner else { return }
        if !hasLookedForCaret {
            hasLookedForCaret = true
            ScreenReader.keepPatience()
            caret = AX.caretRect().flatMap { rect -> CGRect? in
                // A few apps answer with a rectangle of nothing in a corner.
                guard rect.height > 4, rect.height < 200, let main = NSScreen.screens.first?.frame.height else { return nil }
                return CGRect(x: rect.minX, y: main - rect.maxY, width: rect.width, height: rect.height)
            }
        }
        guard let caret else { return }
        runner.overlay.show(draft: PilotOverlay.Draft(caret: caret, text: text))
    }

    private func hideDraft() {
        hasLookedForCaret = false
        caret = nil
        runner?.overlay.show(draft: nil)
    }

    /// A sentence that the rules won't manage: get the model ready while you finish it.
    private func warmUp(for text: String) {
        guard !hasWarmed, !live.isRunning, SpokenText.words(text).count >= 4, parser.parse(text) == nil else { return }
        hasWarmed = true
        let reading = reading
        Task { [weak self] in
            guard let screen = await reading?.value, let self, self.mode == .commanding else { return }
            await self.tasks?.readAhead(text, screen)
        }
    }

    private func finish() {
        let finished = mode
        let reading = reading
        let cutting = cutting, wasOrdering = isOrdering
        mode = .idle
        isOrdering = false
        Task { [weak self] in
            guard let self else { return }
            await cutting?.value
            let heard = await self.listener.finish()
            let text = await self.settled(heard, isWhole: cutting == nil && (finished == .dictating || self.settings.speechForCommands))
            self.hideDraft()
            if finished == .dictating, cutting != nil {
                let all = self.parts + (text.isEmpty ? [] : [(wasOrdering, text)])
                self.parts = []
                self.dictated(all)
                return
            }
            guard !text.isEmpty else {
                self.show(nil)
                return
            }
            if finished == .dictating {
                self.dictated([(false, text)])
            } else {
                self.understand(text, reading: await reading?.value)
            }
        }
    }

    /// What was heard, by the best of what listened, with your own words put right.
    private func settled(_ text: String, isWhole: Bool) async -> String {
        if isWhole, settings.speech != .system, let wav = listener.takeRecording()?.wav(), await speech.isReady(settings.speech) {
            show("Reading it back…", tone: .busy)
            if let better = await speech.transcribe(wav, with: settings.speech) { return WordList.corrected(better, with: store.words) }
        }
        return WordList.corrected(text, with: store.words)
    }

    private func cancelListening() {
        endText()
        heldKey = nil
        hideDraft()
        mode = .idle
        isOrdering = false
        cutting?.cancel()
        cutting = nil
        parts = []
        reading = nil
        Task { [listener] in await listener.cancel() }
        show(nil)
    }

    private func fail(_ message: String, spoken: String?) {
        endText()
        heldKey = nil
        hideDraft()
        mode = .idle
        lastError = message
        show(message, tone: .attention, for: .seconds(4))
        Task { [listener] in await listener.cancel() }
    }

    // MARK: Hands-free

    func toggleHandsFree() { mode == .handsFree ? stopHandsFree() : startHandsFree() }

    private func startHandsFree() {
        guard mode == .idle else { return }
        begin(.handsFree)
        guard mode == .handsFree else { return }
        restartSilence()
    }

    private func stopHandsFree() {
        silence?.cancel()
        if !listensForTextOnly { runner?.numbers.stop() }
        cancelListening()
        show("Stopped listening", tone: .good, for: .seconds(1.5))
    }

    private func restartSilence() {
        silence?.cancel()
        silence = Task { [weak self] in
            try? await Task.sleep(for: Self.handsFreeLimit)
            guard !Task.isCancelled else { return }
            self?.stopHandsFree()
        }
    }

    // MARK: Hands-free: a key held in between

    /// Hands-free, the keys do what they always do for as long as you hold them: ⌘ writes
    /// down what you say, ⌥ takes it as something to do, also when that needs a model.
    private func holdHandsFree(_ key: HoldKey) {
        guard heldKey == nil, key != .none else { return }
        heldKey = key
        hasHeard = false
        restartSilence()
        hideDraft()
        // Silence ends nothing while the key is down.
        listener.expects = .held(isText: key == settings.dictateKey)
        show(key == settings.dictateKey ? "Dictating…" : "Say what you want…", tone: .live)
        let before = cutting
        cutting = Task { [weak self] in
            await before?.value
            guard let self else { return }
            // What was said just before the key went down is a phrase of its own.
            let text = await self.listener.cut()
            if !text.isEmpty, self.mode == .handsFree { self.isTakingText ? self.take(text) : self.phrase(text) }
            _ = self.listener.takeSound()
        }
    }

    private func releaseHandsFree(isCancelled: Bool = false) {
        guard let key = heldKey else { return }
        let before = cutting
        cutting = Task { [weak self] in
            await before?.value
            guard let self else { return }
            var text = WordList.corrected(await self.listener.cut(), with: self.store.words)
            let engine = self.settings.speech
            if engine != .system, !isCancelled, !text.isEmpty, key == self.settings.dictateKey || self.settings.speechForCommands, let sound = self.listener.takeSound(),
               await self.speech.isReady(engine), let better = await self.speech.transcribe(sound, with: engine) { text = WordList.corrected(better, with: self.store.words) }
            self.listener.expects = self.isTakingText ? .text : .command
            self.heldKey = nil
            self.hideDraft()
            guard self.mode == .handsFree else { return }
            guard !text.isEmpty, !isCancelled else { return self.show(nil) }
            self.restartSilence()
            if key == self.settings.dictateKey {
                self.dictated([(false, text)])
            } else {
                self.understand(text, reading: nil)
                self.prepareReading()
            }
        }
    }

    // MARK: Hands-free: text

    /// "Dicteer": what you say from here on goes into the field, until "klaar met dicteren".
    /// With a held key only a text of its own is typed; without one, listening starts.
    private func dictate(_ text: String) {
        guard !live.isRunning else {
            show(settings.speaksDutch ? "Nib is nog bezig met een taak" : "Nib is still working on a task", tone: .attention, for: .seconds(3))
            return
        }
        if !text.isEmpty {
            dictated([(false, text)])
            guard mode == .handsFree else { return }
        }
        guard ScreenReader.takesText() else {
            show(settings.speaksDutch ? "Klik eerst in het veld waarin je wilt schrijven" : "Click the field you want to write in first", tone: .attention, for: .seconds(4))
            return
        }
        if mode == .idle {
            startHandsFree()
            guard mode == .handsFree else { return }
            listensForTextOnly = true
        }
        isTakingText = true
        listener.expects = .text
        _ = listener.takeSound()
        prepareReading()
        if !isWorking { show(nil) }
    }

    /// Commands again, or silence when it was only about the text.
    private func stopDictating() {
        guard isTakingText else { return }
        let isOver = listensForTextOnly
        endText()
        hideDraft()
        if isOver { stopHandsFree() } else {
            show(nil)
            prepareReading()
        }
    }

    private func endText() {
        isTakingText = false
        listensForTextOnly = false
        listener.expects = .command
    }

    /// One phrase while dictating hands-free.
    private func take(_ heard: String) {
        let text = WordList.corrected(heard, with: store.words)
        let turn = DictationTurn(text, parser: parser)
        restartSilence()
        hideDraft()
        let engine = settings.speech
        let sound = engine == .system ? nil : listener.takeSound()
        let mine = stops
        let before = settling
        settling = Task { [weak self] in
            await before?.value // in the order it was said
            guard let self, self.stops == mine else { return }
            var words = turn.text
            if !words.isEmpty, let sound, await self.speech.isReady(engine), let better = await self.speech.transcribe(sound, with: engine) {
                let again = DictationTurn(WordList.corrected(better, with: self.store.words), parser: self.parser)
                if again.next == turn.next, !again.text.isEmpty { words = again.text }
            }
            guard self.stops == mine else { return }
            if !words.isEmpty { self.dictated([(false, words)]) }
            switch turn.next {
            case .goOn, .stop: break
            case .send: self.execute([.send], spoken: text)
            case .commands(let commands): self.execute(commands, spoken: text)
            }
        }
        switch turn.next {
        case .stop, .send: stopDictating()
        case .goOn, .commands: break
        }
    }

    /// One sentence while listening hands-free. Ordinary talk is left alone: only what the
    /// rules recognise does something, and no model is woken for the rest.
    private func phrase(_ heard: String) {
        let text = WordList.corrected(heard, with: store.words)
        // Calling Nib by name makes anything a task; a running task may be waiting for words.
        if TaskRequest.isAddressed(text) || live.question != nil {
            restartSilence()
            understand(text, reading: nil)
            return
        }
        guard let commands = parser.parse(text) else {
            // A whole sentence in a text field was probably meant for that field.
            let isText = SpokenText.words(text).count >= 5 && WritingField.focused()?.isText == true
            if !isWorking { show("Listening…", detail: isText ? (settings.speaksDutch ? "Zeg “dicteer” om hier te schrijven" : "Say “dictate” to write here") : "“\(text)” isn't a command", tone: .live) }
            return
        }
        restartSilence()
        if commands == [.no] {
            if !isWorking, !live.isRunning, runner?.hasPending != true { runner?.numbers.stop() }
            stopWork()
            show("Listening…", tone: .live)
            return
        }
        execute(commands, spoken: text)
        // The screen will look different for the next sentence.
        prepareReading()
    }

    // MARK: Doing

    private var parser: CommandParser {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName)
        let front = WorkApp(bundleID: runner?.frontApp()?.bundleIdentifier)
        return CommandParser(apps: running, front: front, isTyping: front != nil && WritingField.focused()?.isText == true)
    }

    /// Types what was dictated and does what was asked in between, in that order.
    private func dictated(_ parts: [(isOrder: Bool, text: String)]) {
        guard let runner else { return }
        var pieces: [DictationScript.Piece] = []
        var last: String?
        for (index, part) in parts.enumerated() {
            if !part.isOrder {
                pieces += settings.ordersInDictation ? DictationScript.pieces(part.text) : [.text(part.text)]
            } else if let commands = parser.parse(TaskRequest.withoutName(part.text)), commands.allSatisfy(CommandParser.canWait) {
                pieces.append(.commands(commands))
            } else if index == parts.count - 1 {
                last = part.text
            } else {
                show("“\(part.text)” can only be done afterwards", tone: .attention, for: .seconds(3))
            }
        }
        guard !pieces.isEmpty else {
            if let last { understand(last, reading: nil) } else { show(nil) }
            return
        }
        let spoken = parts.map(\.text).joined(separator: " ")
        runner.isDutch = SpokenLanguage.isDutch(spoken)
        isWorking = true
        let before = work
        let mine = stops
        work = Task { [weak self] in
            await before?.value // one thing at a time
            guard self?.stops == mine else {
                self?.isWorking = false
                return
            }
            let outcome = await runner.dictate(pieces)
            self?.finished(outcome, spoken: spoken, isDictation: true)
            if let last, self?.stops == mine { self?.understand(last, reading: nil) }
        }
    }

    /// What to do with a sentence, said or typed.
    private func understand(_ sentence: String, reading: ScreenReading?) {
        let text = TaskRequest.withoutName(sentence)
        let parser = parser
        if live.isRunning || live.question != nil {
            duringTask(text, parser.parse(text))
            return
        }
        switch PilotRoute(text, parser: parser, routines: store.routines, mode: settings.mode) {
        case .phrase(let phrase):
            handle(phrase, spoken: text, reading: reading)
        case .commands(let commands):
            lastSaid = text
            execute(commands, spoken: text, reading: reading)
        case .task(let request):
            lastSaid = text
            startTask(request, reading: reading)
        case .nothing:
            show("Didn't get that", tone: .attention, for: .seconds(2))
        }
    }

    private func duringTask(_ text: String, _ commands: [PilotCommand]?) {
        guard let runner, let tasks else { return }
        if commands == [.no], live.question == nil {
            stopWork()
            return
        }
        if let question = live.question {
            if commands == [.yes] || (question.kind == .yesNo && SpokenText.agrees(text)) { runner.answer(.yes) }
            else if commands == [.no] || question.kind == .yesNo { runner.answer(.no) }
            else { runner.answer(.text(text)) }
            return
        }
        // Showing the way: "next" goes on without having clicked.
        if commands == [.yes] || ["verder", "volgende", "next", "go on", "gedaan", "done"].contains(SpokenText.normalize(text)) {
            runner.answer(.yes)
            return
        }
        if let later = text.prefixMatch(of: /(?i)(?:en\s+)?(?:daarna|hierna|straks|afterwards|after that|then|next)[,:]?\s+/) {
            startTask(TaskRequest(sentence: String(text[later.range.upperBound...]), mode: settings.mode), reading: nil)
            show("In line: \(text[later.range.upperBound...])", tone: .busy)
            return
        }
        tasks.add(remark: text)
        show("Nib takes that along: \(text)", tone: .busy)
    }

    private func handle(_ phrase: PilotPhrase, spoken: String, reading: ScreenReading?) {
        switch phrase {
        case .keepRoutine(let name):
            guard let last = tasks?.last else {
                finished(.failed("There is no finished task to keep yet"), spoken: spoken)
                return
            }
            let routine = Routine(name: name, request: last.request, steps: last.steps)
            store.keep(routine)
            finished(.done("Kept as “\(routine.title)”. Say “\(settings.speaksDutch ? "doe" : "do") \(routine.title)” to run it."), spoken: spoken)
        case .runRoutine(let id, let match):
            guard let routine = store.routines.first(where: { $0.id == id }) else { return }
            run(routine, match)
        case .learn(let correction):
            store.learn(correction.word, heard: correction.heard)
            isWorking = true
            work = Task { [weak self] in
                // It was typed wrong just now: put it right there too.
                if let heard = correction.heard { await self?.runner?.correct(heard, to: correction.word) }
                self?.finished(.done(self?.settings.speaksDutch == true ? "Voortaan “\(correction.word)”" : "“\(correction.word)” from now on"), spoken: spoken)
            }
        case .remember(let text, let app):
            store.remember(text, app: app)
            finished(.done(app.map { "Remembered for \($0)" } ?? "Remembered"), spoken: spoken)
        case .again:
            guard let lastSaid else {
                finished(.failed("There is nothing to repeat yet"), spoken: spoken)
                return
            }
            understand(lastSaid, reading: reading)
        case .undoTask:
            undoLast(spoken)
        case .showNotes:
            let notes = store.notes.prefix(6).map { ($0.app.map { "\($0): " } ?? "") + $0.text }.joined(separator: "\n")
            show(notes.isEmpty ? "Nothing yet. Say “onthoud dat …” or “remember that …”." : notes, tone: .good, for: .seconds(8))
        }
    }

    // MARK: Tasks

    private func startTask(_ request: TaskRequest, reading: ScreenReading?, routine: Routine? = nil, about document: AgentDocument? = nil, with choice: LocalReasoner.Choice? = nil, told: String? = nil) {
        guard let context else { return }
        guard context.permissions.checkAccessibility() else {
            fail("Nib needs Accessibility to press and type for you", spoken: nil)
            return
        }
        lineTask?.cancel()
        if !live.isRunning { agendaMark = runner?.agenda.count ?? 0 }
        tasks?.add([request], reading: reading, routine: routine, about: document, with: choice, told: told)
    }

    /// Takes back the last task: what it put in the calendar, and its steps.
    private func undoLast(_ spoken: String) {
        guard let runner else { return }
        let isDutch = SpokenLanguage.isDutch(spoken)
        let gone = runner.agenda.undo(downTo: agendaMark)
        if gone > 0 {
            finished(.done(isDutch ? "Weggehaald uit je agenda of herinneringen (\(gone))" : "Taken out of your calendar or reminders (\(gone))"), spoken: spoken)
            return
        }
        if runner.places.trace != nil {
            isWorking = true
            work = Task { [weak self] in
                let outcome = await runner.undoWork(within: .infinity, in: nil)
                self?.tasks?.forgetLast()
                self?.finished(outcome ?? .failed(isDutch ? "Er is niets om terug te draaien" : "There is nothing to take back"), spoken: spoken)
            }
            return
        }
        guard let last = tasks?.last else {
            finished(.failed(isDutch ? "Er is geen taak om terug te draaien" : "There is no task to take back"), spoken: spoken)
            return
        }
        switch TaskUndo(last.request, last.steps) {
        case .steps(let steps):
            tasks?.forgetLast()
            let request = TaskRequest(text: spoken)
            startTask(request, reading: nil, routine: Routine(name: spoken, request: request, steps: steps))
        case .task(let text):
            tasks?.forgetLast()
            startTask(TaskRequest(text: text), reading: nil)
        case .nothing: finished(.failed(isDutch ? "De laatste taak heeft niets veranderd" : "The last task changed nothing"), spoken: spoken)
        case .sent: finished(.failed(isDutch ? "Er is iets verstuurd, en dat kan Nib niet terughalen" : "Something was sent, and Nib can't take that back"), spoken: spoken)
        }
    }

    // MARK: Action points

    private func take(points new: [ActionPoint]) {
        guard let from = new.first?.from else { return }
        points.removeAll { $0.from == from }
        points += new
    }

    func drop(_ point: ActionPoint) { points.removeAll { $0.id == point.id } }

    func start(_ point: ActionPoint) {
        drop(point)
        submit(point.text, mode: settings.mode)
    }

    /// As a reminder, on the day the point names if it names one.
    func remind(_ point: ActionPoint) {
        drop(point)
        var words = SentenceWords(point.text)
        let plan = SpokenPlan.take(from: &words)
        execute([.agenda(.remind(text: point.text, due: plan?.start, hasTime: plan?.hasTime ?? false, list: nil))], spoken: point.text)
    }

    /// From the field in the section: one task per line.
    func submit(_ text: String, mode: PilotMode) {
        let lines = TaskRequest.list(text, mode: mode)
        guard !lines.isEmpty else { return }
        lastError = nil
        if let question = live.question {
            if question.kind == .yesNo { runner?.answer(SpokenText.agrees(text) ? .yes : .no) }
            else { runner?.answer(.text(text.trimmingCharacters(in: .whitespacesAndNewlines))) }
            return
        }
        // Give the keyboard back to the app the task is about.
        NotificationCenter.default.post(name: .nibClosePanel, object: nil)
        if lines.count == 1, mode == .act, !live.isRunning {
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                // The whole sentence: "op de achtergrond" and "laat zien" say how.
                self?.understand(text.trimmingCharacters(in: .whitespacesAndNewlines), reading: nil)
            }
            return
        }
        for line in lines { startTask(line, reading: nil) }
    }

    func answer(_ isYes: Bool) { runner?.answer(isYes ? .yes : .no) }

    // MARK: When a task went wrong

    /// The same again, perhaps with another model.
    func retry(_ failure: PilotLive.Failure, with model: LlamaModel? = nil) {
        live.failure = nil
        NotificationCenter.default.post(name: .nibClosePanel, object: nil)
        var request = failure.request
        request.id = UUID()
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250)) // the app in front gets the keyboard back
            self?.startTask(request, reading: nil, with: model.map { .llama($0.id) })
        }
    }

    /// You press what Nib couldn't find. It remembers that for this app and goes on from there.
    func pointItOut(_ failure: PilotLive.Failure) {
        live.failure = nil
        NotificationCenter.default.post(name: .nibClosePanel, object: nil)
        let isDutch = SpokenLanguage.isDutch(failure.request.text)
        show(isDutch ? "Klik zelf op de juiste plek, dan gaat Nib verder. Esc stopt." : "Click the right place yourself, and Nib goes on. Esc stops.", tone: .attention)
        let mine = stops
        Task { [weak self] in
            guard let self else { return }
            self.isCatchingClick = true
            let thing = await self.clicks.next()
            self.isCatchingClick = false
            guard self.stops == mine else { return self.show(nil) }
            guard let thing else {
                self.show(isDutch ? "Daar staat geen naam bij, dus dat kan Nib niet onthouden" : "That has no name, so Nib can't remember it", tone: .attention, for: .seconds(4))
                return
            }
            let task = failure.request.text.prefix(80)
            self.store.remember("For “\(task)”: press “\(thing.label)”", app: thing.appName)
            self.show(isDutch ? "Onthouden: “\(thing.label)” in \(thing.appName)" : "Remembered: “\(thing.label)” in \(thing.appName)", tone: .good)
            try? await Task.sleep(for: .milliseconds(900)) // what the click opened
            guard self.stops == mine else { return }
            var request = failure.request
            request.id = UUID()
            self.startTask(request, reading: nil, told: "You tried this task just before and got stuck: \(failure.reason.prefix(200)). The person then pressed “\(thing.label)” in \(thing.appName) themselves. That step is done; go on from the screen as it is now.")
        }
    }

    func dismissFailure() { live.failure = nil }

    /// A routine with a blank: with what was said, or after asking for it.
    private func run(_ routine: Routine, _ match: RoutineName.Match) {
        switch match {
        case .with(let value): run(routine.filled(with: value))
        case .yes, .no: run(routine)
        case .missing: ask(for: routine)
        }
    }

    /// From the list, or said without the part that differs.
    func ask(for routine: Routine) {
        guard let runner, let old = RoutineName(routine.name).value else { return run(routine) }
        lineTask?.cancel()
        Task { [weak self] in
            let question = self?.settings.speaksDutch == true ? "\(routine.title): voor wie of wat? (vorige keer \(old))" : "\(routine.title): for whom or what? (\(old) last time)"
            guard let value = await runner.askOpen(question)?.trimmingCharacters(in: CharacterSet(charactersIn: " .!?")), !value.isEmpty else { return }
            self?.run(routine.filled(with: value))
        }
    }

    func run(_ routine: Routine) {
        NotificationCenter.default.post(name: .nibClosePanel, object: nil)
        var request = routine.request
        request.id = UUID()
        request.mode = .act
        startTask(request, reading: nil, routine: routine)
    }

    /// From the history.
    func runAgain(_ entry: PilotEntry) { submit(entry.spoken, mode: entry.mode ?? .act) }

    /// Keeps a task from the history under a name. The one that was just done still has what
    /// was typed; for an older one a model fills that in.
    func keep(_ entry: PilotEntry, as name: String) {
        if let last = tasks?.last, entry.id == store.entries.first?.id, last.request.text == entry.spoken {
            store.keep(Routine(name: name, request: last.request, steps: last.steps))
        } else if let steps = entry.recorded {
            store.keep(Routine(name: name, request: TaskRequest(sentence: entry.spoken), steps: steps))
        }
    }

    var canKeepLast: Bool { tasks?.last != nil }
    func keepLast(as name: String) { handle(.keepRoutine(name), spoken: name, reading: nil) }
    func removeFromQueue(_ id: UUID) { tasks?.removeFromQueue(id) }

    private func execute(_ commands: [PilotCommand], spoken: String, reading: ScreenReading? = nil) {
        guard let runner else { return }
        if commands == [.stopListening] {
            if mode == .handsFree { stopHandsFree() }
            return
        }
        if case .schedule(let moment, let later)? = commands.first {
            finished(schedule(moment, later, spoken: spoken), spoken: spoken)
            return
        }
        if case .standingOrder(let order)? = commands.first {
            finished(stand(order, spoken: spoken), spoken: spoken)
            return
        }
        if case .repeating(let days, let hour, let minute, let later)? = commands.first {
            guard let command = RepeatingCommand(spoken: spoken, repeats: days, hour: hour, minute: minute, commands: later) else { return }
            waiting.add(command)
            finished(.done("\(days.title) at \(command.time)"), spoken: spoken)
            return
        }
        if case .whenever(let happening, let everyTime, let later)? = commands.first {
            waiting.add(WhenOrder(spoken: spoken, happening: happening, everyTime: everyTime, commands: later))
            finished(.done("\(everyTime ? "Every time" : "Once,") when \(happening.title)"), spoken: spoken)
            return
        }
        // "Nummer vijf en dicteer": first the rest, then text.
        var commands = commands
        var text: String?
        if case .dictate(let words)? = commands.last {
            commands.removeLast()
            guard !commands.isEmpty else { return dictate(words) }
            text = words
        }
        // "Open wat Claude vraagt en lees het voor": the last part is for a model.
        var after: String?
        if commands.count > 1, case .task(let text)? = commands.last {
            after = text
            commands.removeLast()
        }
        runner.isDutch = SpokenLanguage.isDutch(spoken)
        runner.saidAt = talkSince
        talkSince = nil
        let before = work
        let mine = stops
        isWorking = true
        show(spoken, tone: .busy)
        work = Task { [weak self] in
            await before?.value // one thing at a time
            guard self?.stops == mine else {
                self?.isWorking = false
                return
            }
            let mark = runner.agenda.count
            let outcome = await runner.run(commands, reading: reading)
            guard let self else { return }
            if runner.agenda.count > mark { self.agendaMark = mark }
            runner.numbers.refreshSoon()
            if let text, case .done = outcome, self.stops == mine {
                await runner.waitForField(turns: { if case .open? = commands.last { 60 } else { 12 } }())
                self.finished(outcome, spoken: spoken)
                if self.stops == mine { self.dictate(text) }
                return
            }
            if let after, case .done = outcome, self.stops == mine {
                self.isWorking = false
                try? await Task.sleep(for: .milliseconds(700)) // the app that was opened comes in front
                self.startTask(TaskRequest(sentence: after), reading: nil)
                return
            }
            // Nothing with that name: a model may still know what is meant.
            if case .failed(let reason) = outcome, self.mode != .handsFree, self.stops == mine, commands.count == 1, Self.canBecomeTask(commands[0], spoken, reason) {
                self.isWorking = false
                if (try? await self.reasoner.engine(for: self.settings.thinker, .heavy)) != nil {
                    self.startTask(TaskRequest(sentence: spoken, mode: self.settings.mode), reading: nil)
                    return
                }
            }
            self.finished(outcome, spoken: spoken)
            if case .done = outcome, self.stops == mine { await self.offerToWrite(after: commands.last) }
        }
    }

    /// Hands-free and just clicked into a text field: how to fill it.
    private func offerToWrite(after command: PilotCommand?) async {
        switch command {
        case .click, .pick, .clickHere: break
        default: return
        }
        guard mode == .handsFree, !isTakingText else { return }
        try? await Task.sleep(for: .milliseconds(350))
        guard mode == .handsFree, !isTakingText, !isWorking, talkSince == nil, WritingField.focused()?.isText == true else { return }
        show("Listening…", detail: settings.speaksDutch ? "Zeg “dicteer” om hier te schrijven" : "Say “dictate” to write here", tone: .live, for: .seconds(6))
    }

    private static func canBecomeTask(_ command: PilotCommand, _ spoken: String, _ reason: String) -> Bool {
        guard reason != "Stopped" else { return false }
        switch command {
        case .click(let target, _): return !target.phrase.isEmpty
        case .open, .menu, .approve: return SpokenText.words(spoken).count >= 3
        case .write: return reason == PilotRunner.nothingSelected
        // "Verwijder alles" in a list, "verstuur" where there is no button, "voeg de foto toe".
        case .edit: return reason == PilotRunner.notWriting
        case .paste(let order): return order.isLoose
        default: return false
        }
    }

    private func finished(_ outcome: PilotRunner.Outcome, spoken: String, isDictation: Bool = false) {
        isWorking = false
        switch outcome {
        case .done(let text):
            // What you dictate is yours: it isn't kept.
            if !isDictation {
                add(PilotEntry(spoken: Self.withoutTypedText(spoken), result: Self.withoutTypedText(text), tone: .good))
                tasks?.note(spoken, text)
            }
            if isDictation { show(nil) } else { show(text, tone: .good, for: .seconds(1.8)) }
        case .answer(let text):
            if !isDictation {
                add(PilotEntry(spoken: spoken, result: text, tone: .good))
                tasks?.note(spoken, text)
            }
            let time = PilotTasks.readingTime(text)
            show(text, tone: .good, for: time)
            runner?.overlay.show(answer: text, for: time)
            tasks?.speak(text)
        case .question(let text):
            show(text, tone: .attention)
            // Unanswered, a question goes away by itself.
            lineTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(45))
                guard !Task.isCancelled, let self, self.runner?.hasPending == true else { return }
                self.runner?.stop()
                self.show(nil)
            }
        case .failed(let text):
            if !isDictation { add(PilotEntry(spoken: Self.withoutTypedText(spoken), result: text, tone: .attention)) }
            // Without a field every next sentence would go nowhere.
            else if isTakingText { stopDictating() }
            show(text, tone: .attention, for: .seconds(4))
        }
    }

    /// "Typ mijn code is 1234" is kept as "Typ …".
    private static func withoutTypedText(_ text: String) -> String {
        guard let match = text.prefixMatch(of: /(?i)(?:typ|type|typed|schrijf|write|dicteer|dictate|tik)\b/) else { return text }
        return "\(match.output) …"
    }

    private func add(_ entry: PilotEntry) { store.add(entry) }

    // MARK: Later

    private func schedule(_ moment: SpokenMoment, _ commands: [PilotCommand], spoken: String) -> PilotRunner.Outcome {
        guard let date = moment.time.date(after: .now) else { return .failed("Didn't get the time") }
        let app = runner?.frontApp()
        waiting.add(ScheduledCommand(date: date, spoken: spoken, commands: commands, bundleID: app?.bundleIdentifier, appName: app?.localizedName ?? "the app in front"))
        let day = Calendar.current.isDateInToday(date) ? "" : " tomorrow"
        return .done("Set for \(date.formatted(date: .omitted, time: .shortened))\(day), in \(app?.localizedName ?? "the app in front")")
    }

    private func runDue(_ command: ScheduledCommand) async {
        guard let runner else { return }
        // Let you finish your sentence first.
        for _ in 0..<60 where mode == .commanding || mode == .dictating { try? await Task.sleep(for: .milliseconds(500)) }
        await work?.value
        await tasks?.finishAll()
        let app = command.bundleID.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
        if command.bundleID != nil, app == nil {
            missed(command, "\(command.appName) isn't open")
            return
        }
        runner.prepareCountdown(ring: nil)
        guard await runner.countDown("“\(command.spoken)”") else {
            missed(command, "You stopped it", quietly: true)
            return
        }
        await carryOut(command.commands, spoken: command.spoken, in: app)
    }

    /// Does what was planned for this moment. A task is understood only now, so "vandaag" is
    /// today and a routine is the way it is now.
    private func carryOut(_ planned: [PilotCommand], spoken: String, in app: NSRunningApplication? = nil, about document: AgentDocument? = nil) async {
        guard let runner else { return }
        var commands = planned
        if case .task(let text)? = planned.first {
            switch PilotRoute(text, parser: parser, routines: store.routines) {
            case .phrase(.runRoutine(let id, let match)):
                guard let routine = store.routines.first(where: { $0.id == id }) else { return }
                // Nobody may be there to answer: without a value it runs as it was recorded.
                if case .with(let value) = match { run(routine.filled(with: value)) } else { run(routine) }
                return
            case .commands(let found) where found.allSatisfy(CommandParser.canRunLater):
                commands = found
            default:
                if let app { await context?.paste.activate(app) }
                startTask(TaskRequest(sentence: text), reading: nil, about: document)
                return
            }
        }
        isWorking = true
        runner.isDutch = SpokenLanguage.isDutch(spoken)
        let mark = runner.agenda.count
        let outcome = await runner.run(commands, in: app)
        if runner.agenda.count > mark { agendaMark = mark }
        finished(outcome, spoken: spoken)
        switch outcome {
        case .done(let text): tell(.taskFinished(title: text, detail: app?.localizedName ?? spoken))
        case .answer(let text): tell(.taskFinished(title: spoken, detail: String(text.prefix(200))))
        case .question(let text), .failed(let text): context?.events.post(.needsAttention(title: text, detail: spoken))
        }
    }

    // MARK: When something happens

    private func happened(_ happening: Happening, about document: AgentDocument? = nil) {
        for order in waiting.take(for: happening) {
            Task { [weak self] in
                // Behind the lock nothing happens. Come back within half an hour and it does.
                for _ in 0..<180 where PilotWaiting.isScreenLocked { try? await Task.sleep(for: .seconds(10)) }
                guard let self, let runner = self.runner else { return }
                guard !PilotWaiting.isScreenLocked else { return self.notDone(order.spoken, "The Mac was locked") }
                for _ in 0..<60 where self.mode == .commanding || self.mode == .dictating { try? await Task.sleep(for: .milliseconds(500)) }
                await self.work?.value
                await self.tasks?.finishAll()
                runner.prepareCountdown(ring: nil)
                guard await runner.countDown("“\(order.spoken)”") else { return self.notDone(order.spoken, "You stopped it", quietly: true) }
                await self.carryOut(order.commands, spoken: order.spoken, about: document)
            }
        }
    }

    private func missed(_ command: ScheduledCommand, _ reason: String, quietly: Bool = false) { notDone(command.spoken, reason, quietly: quietly) }

    private func notDone(_ spoken: String, _ reason: String, quietly: Bool = false) {
        add(PilotEntry(spoken: spoken, result: reason, tone: .attention))
        if quietly { show(reason, tone: .attention, for: .seconds(2)) }
        else { tell(.needsAttention(title: "Not done: “\(spoken)”", detail: reason)) }
    }

    // MARK: Standing orders

    private func stand(_ order: StandingOrder, spoken: String) -> PilotRunner.Outcome {
        guard !Topic.terms(for: order.topic).isEmpty else {
            return .failed("Say what it may approve, for example “… to merge”")
        }
        let named = order.app.flatMap { name in NSWorkspace.shared.runningApplications.first { $0.localizedName == name } }
        guard let app = named ?? runner?.frontApp() else { return .failed("No app in front to watch") }
        let name = app.localizedName ?? "this app"
        waiting.add(ActiveOrder(order: order, spoken: spoken, bundleID: app.bundleIdentifier, appName: name,
                                until: .now.addingTimeInterval(ActiveOrder.lifetime), usesLeft: order.everyTime ? ActiveOrder.maximumUses : 1))
        return .done("Watching \(name): “\(order.topic)” gets approved" + (order.everyTime ? " every time, for 8 hours" : " once"))
    }

    private func check(_ active: ActiveOrder) async {
        // You are talking or something is running: your own commands come first.
        guard let runner, isFree, !runner.hasPending, let context, context.permissions.isAccessibilityTrusted,
              let bundleID = active.bundleID, let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return }
        let target = ScreenReader.Target(app)
        let reading = await ScreenReader.read(target, budget: 1)
        handled = handled.filter { Date.now.timeIntervalSince($0.value) < 600 }
        switch Approvals.check(active.order, in: reading.snapshot) {
        case .nothing:
            return
        case .leave(let reason):
            let mark = Self.fingerprint(active.id, reason)
            guard handled[mark] == nil else { return }
            handled[mark] = .now
            add(PilotEntry(spoken: active.spoken, result: "Left to you: \(reason)", tone: .attention))
            context.events.post(.needsAttention(title: "\(active.appName) needs you", detail: reason))
        case .press(let id, let question):
            let mark = Self.fingerprint(active.id, question)
            if let last = handled[mark], Date.now.timeIntervalSince(last) < 30 { return }
            handled[mark] = .now
            guard isFree else { return }
            let task = Task { await self.approve(active, id, question, in: reading, runner: runner) }
            work = task // whatever you say meanwhile waits for it
            await task.value
        }
    }

    /// Nothing of yours is going on.
    private var isFree: Bool { (mode == .idle || mode == .handsFree) && !isWorking && !live.isRunning }

    /// Counts down in sight, looks again, and presses only when it is still the same question.
    private func approve(_ active: ActiveOrder, _ id: Int, _ question: String, in reading: ScreenReading, runner: PilotRunner) async {
        isWorking = true
        defer { isWorking = false }
        runner.prepareCountdown(ring: reading.snapshot.elements[id].frame)
        guard await runner.countDown("\(active.appName) asks about “\(active.order.topic)”: approving") else {
            add(PilotEntry(spoken: active.spoken, result: "You stopped it. The order is off.", tone: .attention))
            waiting.remove(active.id)
            show("Stopped, and the order is off", tone: .attention, for: .seconds(3))
            return
        }
        guard let app = NSRunningApplication(processIdentifier: reading.snapshot.pid) else { return }
        let now = await ScreenReader.read(ScreenReader.Target(app), budget: 1)
        guard case .press(let current, let still) = Approvals.check(active.order, in: now.snapshot), still == question,
              await runner.pressForOrder(current, in: now) else {
            show("The question changed, so Nib left it", tone: .attention, for: .seconds(3))
            return
        }
        waiting.use(active.id)
        add(PilotEntry(spoken: active.spoken, result: "Approved in \(active.appName): \(question.prefix(120))", tone: .good))
        show(nil)
        tell(.taskFinished(title: "Approved in \(active.appName)", detail: String(question.prefix(80))))
    }

    private static func fingerprint(_ id: UUID, _ text: String) -> Int {
        var hasher = Hasher()
        hasher.combine(id)
        hasher.combine(text)
        return hasher.finalize()
    }

    // MARK: The line under the notch

    private func show(_ text: String?, detail: String? = nil, tone: StatusTone = .busy, for time: Duration? = nil) {
        lineTask?.cancel()
        guard let text else {
            // Hands-free keeps saying that it listens.
            let howToStop = settings.speaksDutch ? "“Klaar met dicteren” om te stoppen" : "“Stop dictating” to end"
            context?.events.post(.pilot(mode == .handsFree ? (isTakingText ? PilotLine(text: "Dictating…", detail: howToStop, tone: .live) : PilotLine(text: "Listening…", tone: .live)) : nil))
            return
        }
        context?.events.post(.pilot(PilotLine(text: text, detail: detail, tone: tone)))
        guard let time else { return }
        lineTask = Task { [weak self] in
            try? await Task.sleep(for: time)
            guard !Task.isCancelled else { return }
            self?.show(nil)
        }
    }

    // MARK: Language

    func refreshLanguage() {
        let locale = settings.locale
        Task { [weak self] in
            let state = await SpeechListener.state(of: locale)
            guard let self, self.settings.locale == locale else { return }
            self.languageState = state
        }
        guard let other = settings.otherLocale else { return }
        Task { [weak self] in
            let state = await SpeechListener.state(of: other)
            self?.otherLanguageState = state
        }
    }

    func downloadOtherLanguage() {
        guard let locale = settings.otherLanguage else { return }
        otherLanguageState = .downloading
        lastError = nil
        Task { [weak self] in
            do { try await SpeechListener.download(locale) } catch { self?.lastError = error.localizedDescription }
            self?.refreshLanguage()
        }
    }

    func downloadLanguage() {
        let locale = settings.locale
        languageState = .downloading
        lastError = nil
        Task { [weak self] in
            do { try await SpeechListener.download(locale) } catch { self?.lastError = error.localizedDescription }
            self?.refreshLanguage()
        }
    }

    /// Words the recogniser should expect in a command, whatever is on screen.
    /// What may be said in the middle of a dictation.
    static let writingWords = ["plak de link", "plak de link die ik gekopieerd heb", "nieuwe regel", "nieuwe alinea", "wis dat", "klaar met dicteren", "stop met dicteren", "verstuur het",
                               "paste the link", "new line", "new paragraph", "delete that", "stop dictating", "send it"]

    static let commandWords = [
        "klik op", "druk op", "vinkje", "knop", "approve", "keur goed", "geef toestemming", "toets", "enter", "escape", "command", "option", "control", "shift",
        "plak de link", "plak de link die ik gekopieerd heb", "gekopieerd", "klembord", "plak dit", "nieuwe regel", "nieuwe alinea", "wis de laatste zin", "verstuur", "schrijf een prompt",
        "scroll omlaag", "scroll omhoog", "muis", "raster", "toon nummers", "laat de nummers zien", "laat de nummers staan", "nummers weg", "dicteer", "klaar met dicteren", "typ", "open", "dubbelklik", "mergen", "merge", "pull request", "tab",
    ]

    // MARK: AssistantModule

    var claudeUsesSameKeys: Bool {
        (settings.dictateKey == .rightCommand || settings.commandKey == .rightOption)
            && !NSRunningApplication.runningApplications(withBundleIdentifier: Self.claudeBundleID).isEmpty
    }

    var permissions: PermissionService? { context?.permissions }

    var panelView: AnyView { AnyView(PilotPanelView(module: self)) }
    var settingsView: AnyView { AnyView(PilotSettingsView(module: self, settings: settings)) }

    var showsOwnStatus: Bool { true }

    var notchStatus: [NotchStatus] {
        var items: [NotchStatus] = []
        if mode != .idle {
            items.append(NotchStatus(id: "pilot.listening", tone: .live, label: mode == .dictating || isTakingText ? "Dictating" : "Listening to you",
                                     pulses: true, moduleID: id, activity: .piloting))
        } else if let request = live.request {
            items.append(NotchStatus(id: "pilot.task", tone: live.question == nil ? .busy : .attention, label: live.question?.text ?? request.text,
                                     pulses: true, moduleID: id, activity: .piloting))
        }
        if live.request == nil, let model = reasoner.busyWith {
            items.append(NotchStatus(id: "pilot.model", tone: .busy, label: "\(model) is thinking", pulses: true, moduleID: id))
        }
        if !waiting.orders.isEmpty {
            let topics = waiting.orders.map { "“\($0.order.topic)” in \($0.appName)" }.joined(separator: ", ")
            items.append(NotchStatus(id: "pilot.orders", tone: .busy, label: "Will approve \(topics)", moduleID: id))
        }
        if let next = waiting.scheduled.first {
            items.append(NotchStatus(id: "pilot.scheduled", tone: .busy, label: "\(next.date.formatted(date: .omitted, time: .shortened)): \(next.spoken)", moduleID: id))
        }
        return items
    }
}
