import AppKit
import SwiftUI

/// Talk to the Mac. Hold one key to dictate into any app, hold another to say what to do:
/// press a button, move the pointer, type, scroll, open something, now, at a time, or
/// when an app asks for it. Speech and understanding stay on this Mac.
@MainActor
@Observable
final class VoiceModule: AssistantModule {
    let id = "voice"
    let title = "Voice"
    let systemImage = "waveform"

    enum Mode: Equatable { case idle, dictating, commanding, handsFree }

    private(set) var mode: Mode = .idle
    private(set) var isWorking = false
    private(set) var log: [VoiceEntry] = []
    private(set) var languageState: SpeechListener.LanguageState = .unknown
    private(set) var lastError: String?

    let settings = VoiceSettings()
    let waiting = VoiceWaiting()
    let reasoner = LocalReasoner()

    @ObservationIgnored private var context: ModuleContext?
    @ObservationIgnored private var runner: VoiceRunner?
    @ObservationIgnored private let listener = SpeechListener()
    @ObservationIgnored private let keys = HoldKeyMonitor()
    @ObservationIgnored private var subscription: EventSubscription?
    @ObservationIgnored private var reading: Task<ScreenReading, Never>?
    @ObservationIgnored private var talk: Task<Void, Never>?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var lineTask: Task<Void, Never>?
    @ObservationIgnored private var silence: Task<Void, Never>?
    /// Goes up at every Esc, so work that was still in line doesn't start after it.
    @ObservationIgnored private var stops = 0
    /// Questions an order already dealt with or left to you, so it doesn't repeat itself.
    @ObservationIgnored private var handled: [Int: Date] = [:]

    /// Hands-free listening ends by itself after this long without a command.
    static let handsFreeLimit: Duration = .seconds(180)
    static let maximumLog = 30
    static let claudeBundleID = "com.anthropic.claudefordesktop"

    // MARK: Lifecycle

    func start(context: ModuleContext) {
        self.context = context
        let runner = VoiceRunner(context: context, settings: settings, reasoner: reasoner)
        runner.onProgress = { [weak self] text, tone in self?.show(text, tone: tone) }
        self.runner = runner
        keys.onOutput = { [weak self] output in self?.keyChanged(output) }
        keys.onEscape = { [weak self] in self?.escape() }
        applyKeys()
        keys.start()
        waiting.onDue = { [weak self] command in await self?.runDue(command) }
        waiting.onMissed = { [weak self] command, reason in self?.missed(command, reason) }
        waiting.onCheck = { [weak self] order in await self?.check(order) }
        waiting.start()
        subscription = context.events.subscribe { [weak self] event in
            if case .needsAttention = event { self?.waiting.checkNow() }
        }
        refreshLanguage()
    }

    func stop() {
        keys.stop()
        waiting.stop()
        subscription?.cancel()
        subscription = nil
        talk?.cancel()
        work?.cancel()
        silence?.cancel()
        runner?.stop()
        mode = .idle
        Task { [listener, reasoner] in
            await listener.cancel()
            await reasoner.unloadAll()
        }
        show(nil)
        runner = nil
        context = nil
    }

    var isBusy: Bool { mode != .idle || !waiting.isEmpty }

    func applyKeys() { keys.keys = [settings.dictateKey, settings.commandKey] }

    // MARK: Keys

    private func keyChanged(_ output: HoldKeyMachine.Output) {
        switch output {
        case .began(let key):
            guard mode != .handsFree else { return }
            begin(key == settings.commandKey ? .commanding : .dictating)
        case .ended:
            guard mode == .commanding || mode == .dictating else { return }
            finish()
        case .cancelled:
            guard mode == .commanding || mode == .dictating else { return }
            cancelListening()
        case .tapped(let key):
            guard key == settings.commandKey, let runner else { return }
            if runner.isCountingDown { runner.hurry() } else if runner.hasPending { execute([.yes], spoken: "✓") }
        case .doubleTapped(let key):
            guard key == settings.commandKey, runner?.isCountingDown != true, !isWorking else { return }
            toggleHandsFree()
        case .wait:
            break
        }
    }

    /// Esc stops whatever Nib is doing; it still reaches the app you are in.
    private func escape() {
        guard mode != .idle || isWorking || runner?.hasPending == true || runner?.isCountingDown == true else { return }
        stopWork()
        if mode == .handsFree { stopHandsFree() } else { cancelListening() }
    }

    private func stopWork() {
        stops += 1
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
        show("Listening…", tone: .live)
        prepareReading()
        talk = Task { [weak self] in
            await self?.listen()
            self?.talk = nil
        }
    }

    /// Reads the screen while you talk, so the answer is there when you stop.
    private func prepareReading() {
        guard mode != .dictating, let app = runner?.frontApp() else {
            reading = nil
            return
        }
        let target = ScreenReader.Target(app)
        let task = Task { await ScreenReader.read(target) }
        reading = task
        Task { [weak self] in
            let result = await task.value
            guard let self, self.mode != .idle else { return }
            await self.listener.addHints(result.snapshot.vocabulary(limit: 80) + Self.commandWords)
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
        do {
            try await listener.start(locale: settings.locale, hints: mode == .dictating ? [] : Self.commandWords, handsFree: handsFree) { [weak self] update in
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
            phrase(update.text)
        } else if !update.text.isEmpty, !isWorking {
            show(update.text, tone: .live)
        }
    }

    private func finish() {
        let finished = mode
        let reading = reading
        mode = .idle
        Task { [weak self] in
            guard let self else { return }
            let text = await self.listener.finish()
            guard !text.isEmpty else {
                self.show(nil)
                return
            }
            if finished == .dictating {
                self.dictated(text)
            } else {
                self.understand(text, reading: await reading?.value)
            }
        }
    }

    private func cancelListening() {
        mode = .idle
        reading = nil
        Task { [listener] in await listener.cancel() }
        show(nil)
    }

    private func fail(_ message: String, spoken: String?) {
        mode = .idle
        lastError = message
        add(VoiceEntry(spoken: spoken ?? "", result: message, tone: .attention))
        show(message, tone: .attention, for: .seconds(4))
        context?.events.post(.actionFailed(reason: message))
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

    /// One sentence while listening hands-free. Ordinary talk is left alone: only what the
    /// rules recognise does something, and no model is woken for the rest.
    private func phrase(_ text: String) {
        guard let commands = parser.parse(text) else {
            if !isWorking { show("Listening…", detail: "“\(text)” isn't a command", tone: .live) }
            return
        }
        restartSilence()
        if commands == [.no] {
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
        return CommandParser(apps: running)
    }

    private func dictated(_ text: String) {
        guard let runner else { return }
        isWorking = true
        work = Task { [weak self] in
            if self?.settings.tidy == true { self?.show("Tidying up…", tone: .busy) }
            guard let final = await runner.tidied(text) else {
                self?.finished(.failed("Stopped"), spoken: text)
                return
            }
            let outcome = await runner.type(final)
            self?.finished(outcome, spoken: final, isDictation: true)
        }
    }

    private func understand(_ text: String, reading: ScreenReading?) {
        if let commands = parser.parse(text) {
            execute(commands, spoken: text, reading: reading)
            return
        }
        guard let runner else { return }
        isWorking = true
        work = Task { [weak self] in
            let outcome = await runner.guess(text, known: reading)
            self?.finished(outcome, spoken: text)
        }
    }

    private func execute(_ commands: [VoiceCommand], spoken: String, reading: ScreenReading? = nil) {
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
            let outcome = await runner.run(commands, reading: reading)
            self?.finished(outcome, spoken: spoken)
        }
    }

    private func finished(_ outcome: VoiceRunner.Outcome, spoken: String, isDictation: Bool = false) {
        isWorking = false
        switch outcome {
        case .done(let text):
            add(VoiceEntry(spoken: spoken, result: text, tone: .good))
            if isDictation { show(nil) } else { show(text, tone: .good, for: .seconds(1.8)) }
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
            add(VoiceEntry(spoken: spoken, result: text, tone: .attention))
            show(text, tone: .attention, for: .seconds(4))
        }
    }

    private func add(_ entry: VoiceEntry) {
        log.insert(entry, at: 0)
        if log.count > Self.maximumLog { log.removeLast(log.count - Self.maximumLog) }
    }

    func clearLog() { log.removeAll() }

    // MARK: Later

    private func schedule(_ moment: SpokenMoment, _ commands: [VoiceCommand], spoken: String) -> VoiceRunner.Outcome {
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
        isWorking = true
        let outcome = await runner.run(command.commands, in: app)
        finished(outcome, spoken: command.spoken)
        switch outcome {
        case .done(let text): context?.events.post(.taskFinished(title: text, detail: command.appName))
        case .question(let text), .failed(let text): context?.events.post(.needsAttention(title: text, detail: command.spoken))
        }
    }

    private func missed(_ command: ScheduledCommand, _ reason: String, quietly: Bool = false) {
        add(VoiceEntry(spoken: command.spoken, result: reason, tone: .attention))
        if quietly { show(reason, tone: .attention, for: .seconds(2)) }
        else { context?.events.post(.needsAttention(title: "Not done: “\(command.spoken)”", detail: reason)) }
    }

    // MARK: Standing orders

    private func stand(_ order: StandingOrder, spoken: String) -> VoiceRunner.Outcome {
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
            add(VoiceEntry(spoken: active.spoken, result: "Left to you: \(reason)", tone: .attention))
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
    private var isFree: Bool { (mode == .idle || mode == .handsFree) && !isWorking }

    /// Counts down in sight, looks again, and presses only when it is still the same question.
    private func approve(_ active: ActiveOrder, _ id: Int, _ question: String, in reading: ScreenReading, runner: VoiceRunner) async {
        isWorking = true
        defer { isWorking = false }
        runner.prepareCountdown(ring: reading.snapshot.elements[id].frame)
        guard await runner.countDown("\(active.appName) asks about “\(active.order.topic)”: approving") else {
            add(VoiceEntry(spoken: active.spoken, result: "You stopped it. The order is off.", tone: .attention))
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
        add(VoiceEntry(spoken: active.spoken, result: "Approved in \(active.appName): \(question.prefix(120))", tone: .good))
        show(nil)
        context?.events.post(.taskFinished(title: "Approved in \(active.appName)", detail: String(question.prefix(80))))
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
            context?.events.post(.voice(mode == .handsFree ? VoiceLine(text: "Listening…", tone: .live) : nil))
            return
        }
        context?.events.post(.voice(VoiceLine(text: text, detail: detail, tone: tone)))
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
    static let commandWords = [
        "klik op", "druk op", "vinkje", "knop", "approve", "keur goed", "geef toestemming", "toets", "enter", "escape", "command", "option", "control", "shift",
        "scroll omlaag", "scroll omhoog", "muis", "raster", "toon nummers", "typ", "open", "dubbelklik", "mergen", "merge", "pull request", "tab",
    ]

    // MARK: AssistantModule

    var claudeUsesSameKeys: Bool {
        (settings.dictateKey == .rightCommand || settings.commandKey == .rightOption)
            && !NSRunningApplication.runningApplications(withBundleIdentifier: Self.claudeBundleID).isEmpty
    }

    var permissions: PermissionService? { context?.permissions }

    var panelView: AnyView { AnyView(VoicePanelView(module: self)) }
    var settingsView: AnyView { AnyView(VoiceSettingsView(module: self, settings: settings)) }

    var notchStatus: [NotchStatus] {
        var items: [NotchStatus] = []
        if mode != .idle {
            items.append(NotchStatus(id: "voice.listening", tone: .live, label: mode == .dictating ? "Dictating" : "Listening to you",
                                     pulses: true, moduleID: id, activity: .recording))
        }
        if let model = reasoner.busyWith {
            items.append(NotchStatus(id: "voice.model", tone: .busy, label: "\(model) is thinking", pulses: true, moduleID: id))
        }
        if !waiting.orders.isEmpty {
            let topics = waiting.orders.map { "“\($0.order.topic)” in \($0.appName)" }.joined(separator: ", ")
            items.append(NotchStatus(id: "voice.orders", tone: .busy, label: "Will approve \(topics)", moduleID: id))
        }
        if let next = waiting.scheduled.first {
            items.append(NotchStatus(id: "voice.scheduled", tone: .busy, label: "\(next.date.formatted(date: .omitted, time: .shortened)): \(next.spoken)", moduleID: id))
        }
        return items
    }
}
