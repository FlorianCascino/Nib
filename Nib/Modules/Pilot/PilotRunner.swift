import AppKit

/// Carries out commands: finds what they are about, decides how careful to be, and presses,
/// types, scrolls or points.
@MainActor
final class PilotRunner {
    enum Outcome: Equatable {
        case done(String)
        /// Something to read: what is planned, what came in.
        case answer(String)
        /// Waiting for a yes or a number; the overlay shows what it is about.
        case question(String)
        case failed(String)
    }

    /// What a yes or a number would do now.
    private enum Pending {
        case confirm(() async -> Outcome)
        case choose(ScreenReading, [Int], ClickKind)
        case grid(CGRect)
        case files([FileFinder.Found], FileRequest.Then)
    }

    let overlay = PilotOverlay()
    /// The numbers that stay on screen.
    private(set) lazy var numbers = NumberKeeper(overlay: overlay) { [weak self] in self?.frontApp() }
    /// When you started to say what is done now.
    var saidAt: Date?
    let input = InputDriver()
    /// Short progress under the notch while something takes a moment.
    var onProgress: ((String, StatusTone) -> Void)?
    /// Something for a model, after a command did its part.
    var onTask: ((TaskRequest) -> Void)?
    let agenda = AgendaKeeper()
    let places = WorkPlaces()
    /// What you asked to remember about an app: "in Teams schrijf ik kort".
    var notes: (String) -> [String] = { _ in [] }
    /// The language to answer in, from what was said.
    var isDutch = false

    let context: ModuleContext
    let settings: PilotSettings
    let reasoner: LocalReasoner
    private let live: PilotLive
    private var pending: Pending?
    private(set) var isStopped = false
    /// What Nib typed or pasted last, for "wis dat".
    var lastTyped: (text: String, pid: pid_t?, at: Date)?
    /// What was said to the question on screen.
    private var reply: Reply?

    enum Reply: Equatable { case yes, no, text(String) }
    private var goNow = false
    private(set) var isCountingDown = false

    static let countdown = 3

    init(context: ModuleContext, settings: PilotSettings, reasoner: LocalReasoner, live: PilotLive) {
        self.live = live
        self.context = context
        self.settings = settings
        self.reasoner = reasoner
    }

    var hasPending: Bool { pending != nil }

    /// Esc, or "stop": nothing further happens.
    func stop() {
        isStopped = true
        pending = nil
        live.question = nil
        overlay.hide()
    }

    /// A tap on the command key: yes to a question, or no need to wait for the countdown.
    func hurry() { goNow = true }

    /// The app a command is about when it names none: the one in front, never Nib.
    func frontApp() -> NSRunningApplication? {
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ProcessInfo.processInfo.processIdentifier { return front }
        return context.frontmost.lastExternalApp
    }

    /// Something new was said, so an earlier Esc no longer counts.
    func prepare() {
        isStopped = false
        goNow = false
    }

    // MARK: Questions during a task

    /// A task waits for an answer.
    var isAsking: Bool { live.question != nil }

    func answer(_ reply: Reply) { self.reply = reply }

    /// Waits for a yes: by voice, a tap on the command key, or a click in Nib's panel.
    func askYes(_ question: String) async -> Bool {
        guard let answer = await wait(for: PilotLive.Question(text: question, kind: .yesNo), atMost: 90) else { return false }
        switch answer {
        case .yes: return true
        case .no: return false
        // Anything else that was said is no consent.
        case .text: return false
        }
    }

    func askOpen(_ question: String) async -> String? {
        switch await wait(for: PilotLive.Question(text: question, kind: .open), atMost: 180) {
        case .text(let text): text
        case .yes: "Yes"
        case .no: "No"
        case nil: nil
        }
    }

    private func wait(for question: PilotLive.Question, atMost: Double) async -> Reply? {
        reply = nil
        live.question = question
        onProgress?(question.kind == .yesNo ? "\(question.text) Say yes, or tap \(settings.commandKey.title)" : question.text, .attention)
        defer {
            live.question = nil
            reply = nil
            overlay.hide()
        }
        let end = ContinuousClock.now + .seconds(atMost)
        while ContinuousClock.now < end {
            // A cancelled task doesn't really wait, so it may never count as consent.
            if isStopped || Task.isCancelled { return nil }
            if let reply { return reply }
            try? await Task.sleep(for: .milliseconds(60))
        }
        return nil
    }

    /// Points at something and waits until `isDone`, a tap on the command key, or a
    /// "next". False after Esc.
    func pointOut(_ frame: CGRect, text: String, isDone: () async -> Bool) async -> Bool {
        reply = nil
        overlay.show(ring: frame, note: text)
        onProgress?(text, .attention)
        defer { overlay.hide() }
        let end = ContinuousClock.now + .seconds(300)
        while ContinuousClock.now < end {
            if isStopped || Task.isCancelled { return false }
            if reply == .no { return false }
            if reply != nil { reply = nil; return true }
            if await isDone() { return true }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return false
    }

    /// Presses something of an earlier look, when it is still the same thing.
    func act(on id: Int, in reading: ScreenReading, _ kind: ClickKind) async -> Bool {
        guard reading.snapshot.elements.indices.contains(id) else { return false }
        if case .done = await pressNow(Match(reading: reading, id: id, score: 1), kind, label: "") { return true }
        return false
    }

    /// Where something is in a picture of the window: by its words, else by the pointing model.
    func findInPicture(_ name: String, app: NSRunningApplication) async -> CGRect? {
        guard settings.lookAtScreen, ScreenText.isAllowed, let window = Self.windowFrame(of: app), let picture = await ScreenText.picture(of: window) else { return nil }
        let (image, area) = (picture.image, picture.area)
        let words = await ScreenText.read(image, in: area)
        if case .found(let id, _) = ElementMatcher(snapshot: words).find(SpokenTarget(phrase: name)) { return words.elements[id].frame }
        guard let model = await reasoner.pointer(for: settings.pointer), let jpeg = ScreenText.jpeg(image, longestSide: 1600),
              let spot = try? await reasoner.locate(name, in: jpeg, model: model) else { return nil }
        return CGRect(x: area.minX + spot.x * area.width - 14, y: area.minY + spot.y * area.height - 14, width: 28, height: 28)
    }

    // MARK: Running

    /// Runs the commands one after the other; the first that fails or asks something ends it.
    func run(_ commands: [PilotCommand], in app: NSRunningApplication? = nil, reading: ScreenReading? = nil) async -> Outcome {
        prepare()
        // Something new was said: an open question is no longer the point.
        switch commands.first {
        case .yes, .no, .pick, .clickHere, .hide: break
        default: clearPending()
        }
        var known = reading
        var results: [String] = []
        for (index, command) in commands.enumerated() {
            guard !isStopped else { return .failed("Stopped") }
            if index > 0 { try? await Task.sleep(for: .milliseconds(450)) } // let the app catch up
            // "Open Claude en plak de link": it takes a moment before there is a field to write in.
            if index > 0, case .open = commands[index - 1], command.writes { await waitForField() }
            let outcome = await perform(command, app: app, known: known)
            known = nil
            guard case .done(let text) = outcome else { return outcome }
            results.append(text)
        }
        return .done(results.count == 1 ? results[0] : "\(results.count) steps done")
    }

    /// Until the app in front has a text field with the keyboard, at most six seconds, or two
    /// when it doesn't tell what has the keyboard.
    func waitForField(turns: Int = 60) async {
        var asked: pid_t?
        for turn in 0..<turns {
            if isStopped { return }
            if let front = frontApp(), front.processIdentifier != asked {
                asked = front.processIdentifier
                ScreenReader.wake(front)
            }
            if let field = WritingField.focused() {
                if field.isText { return }
            } else if turn >= 20 { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    func perform(_ command: PilotCommand, app: NSRunningApplication?, known: ScreenReading?) async -> Outcome {
        switch command {
        case .click(let target, let kind):
            return await click(target, kind, app: app, known: known)
        case .clickHere(let kind):
            var point = input.pointer
            if case .grid(let area) = pending { point = CGPoint(x: area.midX, y: area.midY) }
            clearPending()
            await input.click(at: point, button: kind == .right ? .right : .left, count: kind == .double ? 2 : 1)
            return .done("Clicked")
        case .approve(let topic, let name):
            return await answer(topic: topic, denying: false, app: named(name) ?? app, known: name == nil ? known : nil)
        case .deny(let name):
            return await answer(topic: nil, denying: true, app: named(name) ?? app, known: name == nil ? known : nil)
        case .press(let key, let times):
            // "Maak ongedaan" right after Nib changed a document: all of that at once.
            if key == KeyPress(key: "z", modifiers: [.command]), times == 1, let outcome = await undoWork(within: 180, in: app) { return outcome }
            if let app { await context.paste.activate(app) }
            guard await input.press(key, times: times) else { return .failed("Nib doesn't know the key “\(key.key)”") }
            return .done("Pressed \(key.symbol)" + (times > 1 ? " \(times)×" : ""))
        case .type(let text):
            if let app { await context.paste.activate(app) }
            return await type(text, isSpaced: ["(", "“"].contains(text))
        case .pointer(let move):
            return await movePointer(move, app: app, known: known)
        case .scroll(let direction, let amount):
            await scroll(direction, amount, app: app)
            return .done("Scrolled \(direction.rawValue)")
        case .open(let name):
            return await open(name, known: known)
        case .menu(let name):
            return await menu(name, app: app)
        case .write(let request):
            return await write(request)
        case .work(let app, let orders):
            return await work(in: app, orders)
        case .nib(let request):
            let reply = NibReply(isDutch: isDutch)
            context.events.post(.asked(request, reply))
            // Something to paste goes the same way as the clipboard itself.
            if let content = reply.content {
                if case .pasteSeveral = request, let text = content.plainText { return await putTogether(text, app: app) }
                return await put(content, named: content.plainText ?? "", app: app)
            }
            guard let text = reply.text else { return .failed("The \(request.section) section is off. Turn it on in Settings → Modules.") }
            if let action = reply.action {
                return askFirst(text) {
                    let result = await action()
                    return result.isGood ? .done(result.text) : .failed(result.text)
                }
            }
            return reply.isGood ? (request.isQuestion ? .answer(text) : .done(text)) : .failed(text)
        case .mac(let action):
            switch await MacControls.perform(action, app: app ?? frontApp(), input: input) {
            case .done(let text): return .done(text)
            case .failed(let text): return .failed(text)
            }
        case .agenda(let request):
            return outcome(of: await agenda.handle(request, isDutch: isDutch))
        case .file(let request):
            return await find(request)
        case .pasteChanged(let request):
            return await pasteChanged(request)
        case .paste(let order):
            return await paste(order, app: app)
        case .edit(let change):
            return await edit(change, app: app)
        case .send:
            return await send(app: app)
        case .pageLink(let use, let browser):
            return await pageLink(use, browser: browser, app: app)
        case .openCopied:
            return await openCopied()
        case .shortcut(let name):
            return await runShortcut(name)
        case .showNumbers:
            return settings.keepsNumbers ? await keepNumbers(app: app, known: known) : await showNumbers(app: app, known: known)
        case .keepNumbers:
            return await keepNumbers(app: app, known: known)
        case .showGrid:
            let point = input.pointer
            let screens = NSScreen.screens.map(PilotOverlay.topLeftFrame(of:))
            guard let screen = screens.first(where: { $0.contains(point) }) ?? screens.first else { return .failed("No screen") }
            pending = .grid(screen)
            overlay.show(grid: screen)
            return .question("Say a number to zoom in, then “click”")
        case .pick(let number):
            return await pick(number, app: app, known: known)
        case .yes:
            guard case .confirm(let action) = pending else { return .failed("Nothing to say yes to") }
            clearPending()
            return await action()
        case .no, .hide:
            clearPending()
            if command == .hide { numbers.stop() }
            return .done("OK")
        case .stopListening, .dictate, .schedule, .standingOrder, .task, .repeating, .whenever:
            return .failed("Not here") // the module handles these before they get here
        }
    }

    /// Shows what would happen; a yes does it.
    func askFirst(_ question: String, _ action: @escaping () async -> Outcome) -> Outcome {
        pending = .confirm(action)
        return .question("\(question) Say yes, or tap \(settings.commandKey.title)")
    }

    private func outcome(of answer: AgendaKeeper.Answer) -> Outcome {
        switch answer {
        case .text(let text): return .answer(text)
        case .done(let text): return .done(text)
        case .failed(let text): return .failed(text)
        case .ask(let question, let action):
            return askFirst(question) { [weak self] in
                guard let self else { return .failed("Stopped") }
                return self.outcome(of: await action())
            }
        }
    }

    // MARK: Files and shortcuts

    private func find(_ request: FileRequest) async -> Outcome {
        onProgress?("Looking for \(request.spokenDescription)…", .busy)
        let found = await FileFinder.find(request)
        guard !isStopped else { return .failed("Stopped") }
        guard let best = found.first else { return .failed(isDutch ? "Geen bestand gevonden voor \(request.spokenDescription)" : "No file found for \(request.spokenDescription)") }
        // One that stands out, or the newest when that was asked.
        if found.count == 1 || request.isNewest || (request.then != .show && best.score - found[1].score > 2) { return use(best, request.then) }
        pending = .files(found, request.then)
        let list = found.enumerated().map { index, file in "\(index + 1)  \(file.name)" + (file.date.map { ", \($0.formatted(.relative(presentation: .named)))" } ?? "") }.joined(separator: "\n")
        overlay.show(answer: list, for: .seconds(45))
        return .question((isDutch ? "Welke? Zeg het nummer.\n" : "Which one? Say the number.\n") + list)
    }

    private func use(_ file: FileFinder.Found, _ then: FileRequest.Then) -> Outcome {
        switch then {
        case .open:
            guard NSWorkspace.shared.open(file.url) else { return .failed("“\(file.name)” couldn't be opened") }
            return .done("Opened \(file.name)")
        case .show:
            NSWorkspace.shared.activateFileViewerSelecting([file.url])
            return .done("Found: \(file.name)")
        case .ask(let question):
            var request = TaskRequest(text: question, isQuestion: true)
            request.file = file.url.path
            onTask?(request)
            return .done("Reading \(file.name)")
        }
    }

    private func runShortcut(_ name: String) async -> Outcome {
        let names = await ShortcutsApp.names()
        guard let match = AgendaKeeper.match(name, in: names) else { return .failed(isDutch ? "Er is geen opdracht “\(name)” in de app Opdrachten" : "There is no shortcut called “\(name)”") }
        onProgress?("Running “\(match)”…", .busy)
        guard let result = await ShortcutsApp.run(match) else { return .failed("“\(match)” didn't finish") }
        let text = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || text.count > 1500 ? .done("Ran “\(match)”") : .answer(text)
    }

    private func clearPending() {
        pending = nil
        overlay.hide()
    }

    private func named(_ name: String?) -> NSRunningApplication? {
        guard let name else { return nil }
        return NSWorkspace.shared.runningApplications.first { $0.localizedName == name }
    }

    // MARK: Finding

    private struct Match {
        var reading: ScreenReading
        var id: Int
        var score: Double
        var element: ScreenElement { reading.snapshot.elements[id] }
    }

    private enum Search {
        case found(Match)
        case several(ScreenReading, [Int])
        case none
    }

    private func search(_ target: SpokenTarget, app: NSRunningApplication?, known: ScreenReading?) async -> Search {
        let named = named(target.app)
        guard let app = named ?? app ?? frontApp() else { return .none }
        func look(_ reading: ScreenReading) -> Search {
            switch ElementMatcher(snapshot: reading.snapshot).find(target) {
            case .found(let id, let score): .found(Match(reading: reading, id: id, score: score))
            case .several(let ids): .several(reading, ids)
            case .none: .none
            }
        }
        if named == nil, let known, !known.snapshot.elements.isEmpty {
            switch look(known) {
            case .found(let match) where await isUnchanged(match): return .found(match)
            case .several(let reading, let ids): return .several(reading, ids)
            default: break // gone or different since you started talking
            }
        }
        let fresh = await ScreenReader.read(ScreenReader.Target(app))
        let result = look(fresh)
        if case .none = result {} else { return result }

        // A question can sit in another app's window, or in a banner. Only a clear match counts there.
        if named == nil, !target.phrase.isEmpty {
            for other in ScreenReader.visibleApps().prefix(8) where other.pid != app.processIdentifier && !isStopped {
                let reading = await ScreenReader.read(other, budget: 0.6, limit: 2500)
                if case .found(let match) = look(reading), match.score >= 0.9 { return .found(match) }
            }
        }
        return .none
    }

    /// Pages change while you talk or while Nib counts down. Never press a button that has
    /// become another one.
    private func isUnchanged(_ match: Match) async -> Bool {
        guard let ref = match.reading.ref(match.id) else { return false }
        return await ScreenReader.isUnchanged(ref, match.element)
    }

    // MARK: Clicking

    private func click(_ target: SpokenTarget, _ kind: ClickKind, app: NSRunningApplication?, known: ScreenReading?) async -> Outcome {
        // "Dubbelklik op nummer 5"
        let said = target.phrase.split(separator: " ").map(String.init)
        if numbers.isOn, target.app == nil, target.near == nil, target.kind == nil,
           let number = SpokenText.number(["nummer", "number"].contains(said.first) ? Array(said.dropFirst()) : said), let match = standing(number) { return await press(match, kind) }
        switch await search(target, app: app, known: known) {
        case .found(let match):
            if let desired = target.desired, match.element.isOn == desired {
                return .done("“\(name(of: match.element, target))” is already \(desired ? "on" : "off")")
            }
            // "Zet … aan" is about a switch, not about any line that says those words.
            let element = match.element
            guard target.desired == nil || element.isOn != nil || element.kind == .checkbox || (element.kind == .button && match.score >= 0.9) else {
                return .failed("Can't find a switch called “\(target.phrase)”")
            }
            return await press(match, kind)
        case .several(let reading, let ids):
            return ask(which: ids, in: reading, kind)
        case .none:
            guard !isStopped else { return .failed("Stopped") }
            if !target.phrase.isEmpty, let outcome = await lookAtPicture(for: target, kind, app: app) { return outcome }
            return .failed("Can't find \(target.spokenDescription)")
        }
    }

    private func name(of element: ScreenElement, _ target: SpokenTarget? = nil) -> String {
        if !element.label.isEmpty { return String(element.label.prefix(40)) }
        return target?.near ?? target?.phrase ?? element.kind.rawValue
    }

    /// Presses what was found, as carefully as its name and the match call for.
    private func press(_ match: Match, _ kind: ClickKind) async -> Outcome {
        let label = name(of: match.element)
        let act: () async -> Outcome = { [weak self] in
            guard let self else { return .failed("Stopped") }
            return await self.pressNow(match, kind, label: label)
        }
        switch Risk.care(label: match.element.label, score: match.score, askFirst: settings.askFirst) {
        case .go:
            return await act()
        case .countdown:
            overlay.show(ring: match.element.frame)
            guard await countDown("Clicking “\(label)”") else { return .failed("Stopped") }
            return await act()
        case .ask:
            pending = .confirm(act)
            overlay.show(ring: match.element.frame)
            return .question("“\(label)”? Say yes, or tap \(settings.commandKey.title)")
        }
    }

    private func pressNow(_ match: Match, _ kind: ClickKind, label: String) async -> Outcome {
        let element = match.element
        guard let ref = match.reading.ref(match.id), await ScreenReader.isUnchanged(ref, element) else {
            return .failed("“\(label)” is gone or changed. Say it again.")
        }
        let app = NSRunningApplication(processIdentifier: match.reading.snapshot.pid)
        let elsewhere = app.map { $0.processIdentifier != frontApp()?.processIdentifier } ?? false
        let place = elsewhere ? " in \(match.reading.snapshot.appName)" : ""
        overlay.show(ring: element.frame, briefly: true)

        // Asking the app itself is the surest way: it works behind other windows and leaves
        // the pointer where it is. Text fields want the pointer, or nothing blinks in them.
        if kind == .single, element.canPress, element.kind != .field, await ScreenReader.press(ref) {
            return .done("Clicked “\(label)”\(place)")
        }
        if elsewhere, let app { await context.paste.activate(app) }
        guard let frame = await ScreenReader.frame(ref) else { return .failed("“\(label)” is gone") }
        if element.kind == .field { _ = await ScreenReader.focus(ref) }
        await input.click(at: CGPoint(x: frame.midX, y: frame.midY), button: kind == .right ? .right : .left, count: kind == .double ? 2 : 1)
        return .done("Clicked “\(label)”\(place)")
    }

    /// True when the seconds passed without Esc.
    func countDown(_ what: String) async -> Bool {
        isCountingDown = true
        defer {
            isCountingDown = false
            goNow = false
            overlay.hide()
        }
        goNow = false
        for left in stride(from: Self.countdown, to: 0, by: -1) {
            onProgress?("\(what) in \(left) s. Esc stops it.", .attention)
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(50))
                // A cancelled task doesn't really wait, so it may never count as consent.
                if isStopped || Task.isCancelled { return false }
                if goNow { return true }
            }
        }
        return !isStopped && !Task.isCancelled
    }

    // MARK: Numbers

    private func ask(which ids: [Int], in reading: ScreenReading, _ kind: ClickKind) -> Outcome {
        pending = .choose(reading, ids, kind)
        overlay.show(marks: ids.enumerated().map { PilotOverlay.Mark(number: $0.offset + 1, frame: reading.snapshot.elements[$0.element].frame) })
        return .question("Which one? Say the number")
    }

    private func showNumbers(app: NSRunningApplication?, known: ScreenReading?) async -> Outcome {
        guard let app = app ?? frontApp() else { return .failed("No app in front") }
        var reading = known ?? ScreenReading()
        if reading.snapshot.elements.isEmpty { reading = await ScreenReader.read(ScreenReader.Target(app)) }
        let ids = NumberKeeper.numbered(reading.snapshot)
        guard !ids.isEmpty else { return .failed("\(reading.snapshot.appName) doesn't tell what can be clicked. Try “show grid”.") }
        _ = ask(which: ids, in: reading, .single)
        return .question(isDutch ? "Zeg een nummer om te klikken. “Laat de nummers staan” houdt ze in beeld" : "Say a number to click it. “Keep the numbers” leaves them on")
    }

    private func keepNumbers(app: NSRunningApplication?, known: ScreenReading?) async -> Outcome {
        guard let app = app ?? frontApp() else { return .failed("No app in front") }
        guard !SafetyGate.isPrivate(app.bundleIdentifier) else { return .failed("Nib doesn't look in \(app.localizedName ?? "this app")") }
        var reading = known ?? ScreenReading()
        if reading.snapshot.elements.isEmpty { reading = await ScreenReader.read(ScreenReader.Target(app)) }
        guard !isStopped else { return .failed("Stopped") }
        numbers.start(with: reading)
        guard !NumberKeeper.numbered(reading.snapshot).isEmpty else {
            return .done(isDutch ? "\(reading.snapshot.appName) vertelt niet wat je kunt aanklikken. In andere apps komen de nummers wel" : "\(reading.snapshot.appName) doesn't tell what can be clicked. In other apps the numbers do show")
        }
        return .done(isDutch ? "De nummers blijven staan. “Nummers weg” haalt ze weg" : "The numbers stay. “Hide the numbers” takes them away")
    }

    /// What has this number among those that stay.
    private func standing(_ number: Int) -> Match? {
        numbers.thing(number, saidAt: saidAt).map { Match(reading: $0.reading, id: $0.id, score: 1) }
    }

    private func pick(_ number: Int, app: NSRunningApplication?, known: ScreenReading?) async -> Outcome {
        switch pending {
        case .choose(let reading, let ids, let kind):
            guard ids.indices.contains(number - 1) else { return .question("There is no \(number)") }
            clearPending()
            return await press(Match(reading: reading, id: ids[number - 1], score: 1), kind)
        case .grid(let area):
            guard let cell = PilotOverlay.cell(number, of: area) else { return .question("Say 1 to 9, or “click”") }
            pending = .grid(cell)
            overlay.show(grid: cell)
            return .question("Say a number to zoom in, then “click”")
        case .files(let files, let then):
            guard files.indices.contains(number - 1) else { return .question("There is no \(number)") }
            clearPending()
            return use(files[number - 1], then)
        case .confirm, nil:
            if let match = standing(number) { return await press(match, .single) }
            // No numbers on screen: "klik op 14" means something called 14.
            return await click(SpokenTarget(phrase: String(number)), .single, app: app, known: known)
        }
    }

    // MARK: Questions from apps

    private func answer(topic: String?, denying: Bool, app: NSRunningApplication?, known: ScreenReading?) async -> Outcome {
        guard let app = app ?? frontApp() else { return .failed("No app in front") }
        func look(_ reading: ScreenReading, isOlder: Bool = false) async -> Outcome? {
            switch Approvals.button(in: reading.snapshot, topic: topic, denying: denying) {
            case .found(let id, let score):
                let match = Match(reading: reading, id: id, score: score)
                if isOlder, await !isUnchanged(match) { return nil }
                return await press(match, .single)
            case .several(let ids): return ask(which: ids, in: reading, .single)
            case .none: return nil
            }
        }
        if let known, let outcome = await look(known, isOlder: true) { return outcome }
        if let outcome = await look(await ScreenReader.read(ScreenReader.Target(app))) { return outcome }
        for other in ScreenReader.visibleApps().prefix(8) where other.pid != app.processIdentifier && !isStopped {
            if let outcome = await look(await ScreenReader.read(other, budget: 0.6, limit: 2500)) { return outcome }
        }
        return .failed(topic.map { "No open question about “\($0)”" } ?? "No question to answer on screen")
    }

    /// Presses the button of a standing order. The caller has counted down and looked again.
    func pressForOrder(_ id: Int, in reading: ScreenReading) async -> Bool {
        guard let ref = reading.ref(id) else { return false }
        overlay.show(ring: reading.snapshot.elements[id].frame, briefly: true)
        return await ScreenReader.press(ref)
    }

    /// Lets a countdown start after an earlier stop.
    func prepareCountdown(ring: CGRect?) {
        isStopped = false
        if let ring { overlay.show(ring: ring) }
    }

    // MARK: Looking at a picture

    /// Reads the words in the window's picture, then lets the pointing model look for the
    /// thing itself. What it finds is always shown first: such a model is often wrong.
    private func lookAtPicture(for target: SpokenTarget, _ kind: ClickKind, app: NSRunningApplication?) async -> Outcome? {
        guard settings.lookAtScreen, ScreenText.isAllowed, target.near == nil, target.desired == nil, let app = named(target.app) ?? app ?? frontApp(),
              let window = Self.windowFrame(of: app), let picture = await ScreenText.picture(of: window) else { return nil }
        let (image, area) = (picture.image, picture.area)
        let words = await ScreenText.read(image, in: area)
        switch ElementMatcher(snapshot: words).find(SpokenTarget(phrase: target.phrase, ordinal: target.ordinal)) {
        case .found(let id, let score):
            let element = words.elements[id]
            return await point(at: element.frame, label: element.label, score: score, kind)
        case .several(let ids):
            return ask(which: ids, in: ScreenReading(snapshot: words), kind)
        case .none:
            break
        }
        guard let model = await reasoner.pointer(for: settings.pointer), let jpeg = ScreenText.jpeg(image, longestSide: 1600) else { return nil }
        onProgress?("Looking for “\(target.phrase)” with \(LlamaModel(id: model).shortName)…", .busy)
        do {
            guard let spot = try await reasoner.locate(target.phrase, in: jpeg, model: model), !isStopped else { return nil }
            let center = CGPoint(x: area.minX + spot.x * area.width, y: area.minY + spot.y * area.height)
            return await point(at: CGRect(x: center.x - 14, y: center.y - 14, width: 28, height: 28), label: target.phrase, score: 0.5, kind)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// Clicks a place instead of a control, as careful as with a control.
    private func point(at frame: CGRect, label: String, score: Double, _ kind: ClickKind) async -> Outcome {
        let act: () async -> Outcome = { [weak self] in
            guard let self else { return .failed("Stopped") }
            self.overlay.hide()
            await self.input.click(at: CGPoint(x: frame.midX, y: frame.midY), button: kind == .right ? .right : .left, count: kind == .double ? 2 : 1)
            return .done("Clicked “\(label.prefix(40))”")
        }
        overlay.show(ring: frame)
        switch Risk.care(label: label, score: score, askFirst: settings.askFirst) {
        case .go: return await act()
        case .countdown: return await countDown("Clicking “\(label.prefix(40))”") ? await act() : .failed("Stopped")
        case .ask:
            pending = .confirm(act)
            return .question("Here? Say yes, or tap \(settings.commandKey.title)")
        }
    }

    /// The frontmost normal window of an app, in points from the top left.
    static func windowFrame(of app: NSRunningApplication) -> CGRect? {
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        for window in list where (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == app.processIdentifier {
            guard (window[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary), frame.width > 100, frame.height > 80 else { continue }
            return frame
        }
        return nil
    }

    // MARK: Pointer, scrolling, apps and menus

    private func movePointer(_ move: PointerMove, app: NSRunningApplication?, known: ScreenReading?) async -> Outcome {
        let now = input.pointer
        switch move {
        case .by(let direction, let distance):
            let step = CGFloat(min(distance, 5000))
            let target = switch direction {
            case .up: CGPoint(x: now.x, y: now.y - step)
            case .down: CGPoint(x: now.x, y: now.y + step)
            case .left: CGPoint(x: now.x - step, y: now.y)
            case .right: CGPoint(x: now.x + step, y: now.y)
            }
            await input.move(to: target)
        case .center:
            guard let screen = NSScreen.screens.map(PilotOverlay.topLeftFrame(of:)).first(where: { $0.contains(now) }) else { return .failed("No screen") }
            await input.move(to: CGPoint(x: screen.midX, y: screen.midY))
        case .to(let target):
            switch await search(target, app: app, known: known) {
            case .found(let match): await input.move(to: match.element.center)
            case .several(let reading, let ids): await input.move(to: reading.snapshot.elements[ids[0]].center)
            case .none: return .failed("Can't find \(target.spokenDescription)")
            }
        }
        return .done("Moved the pointer")
    }

    func scroll(_ direction: SpokenDirection, _ amount: ScrollAmount, app: NSRunningApplication?) async {
        // Scrolling goes to what is under the pointer, so it has to be over the window.
        if let app = app ?? frontApp(), let window = Self.windowFrame(of: app), !window.contains(input.pointer) {
            await input.move(to: CGPoint(x: window.midX, y: window.midY))
        }
        let lines = switch amount {
        case .little: 4
        case .page: 18
        case .end: 900
        }
        let sideways = direction == .left || direction == .right
        await input.scroll(lines: direction == .up || direction == .left ? -lines : lines, sideways: sideways)
    }

    private func open(_ name: String, known: ScreenReading?) async -> Outcome {
        if case .file(let url) = Opening(name) {
            guard NSWorkspace.shared.open(url) else { return .failed("“\(url.lastPathComponent)” couldn't be opened") }
            return .done("Opened \(FileManager.default.displayName(atPath: url.path))")
        }
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        if let match = AppName.match(name, in: running.compactMap(\.localizedName)), let app = running.first(where: { $0.localizedName == match }) {
            app.unhide()
            await context.paste.activate(app)
            return .done("Opened \(match)")
        }
        let installed = InstalledApps.all()
        if let match = AppName.match(name, in: Array(installed.keys)), let url = installed[match] {
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            return .done("Opened \(match)")
        }
        // Not an app: a tab, a link or a file with that name.
        let outcome = await click(SpokenTarget(phrase: name), .single, app: nil, known: known)
        if case .failed = outcome { return .failed("No app or button called “\(name)”") }
        return outcome
    }

    private func menu(_ name: String, app: NSRunningApplication?) async -> Outcome {
        guard let app = app ?? frontApp() else { return .failed("No app in front") }
        let paths = await MenuPathExecutor.readPaths(pid: app.processIdentifier)
        let scored = paths.map { path in
            (path, max(ElementMatcher.score(name, path.last ?? ""), ElementMatcher.score(name, path.joined(separator: " "))))
        }
        guard let best = scored.max(by: { $0.1 < $1.1 }), best.1 >= ElementMatcher.threshold else { return .failed("No menu item called “\(name)”") }
        let title = best.0.joined(separator: " › ")
        let act: () async -> Outcome = { [weak self] in
            guard let self else { return .failed("Stopped") }
            do {
                await self.context.paste.activate(app)
                try await MenuPathExecutor.pressLater(path: best.0, pid: app.processIdentifier)
                return .done("Chose \(title)")
            } catch {
                return .failed(error.localizedDescription)
            }
        }
        switch Risk.care(label: best.0.last ?? "", score: best.1, askFirst: settings.askFirst) {
        case .go: return await act()
        case .countdown: return await countDown("Choosing \(title)") ? await act() : .failed("Stopped")
        case .ask:
            pending = .confirm(act)
            return .question("\(title)? Say yes, or tap \(settings.commandKey.title)")
        }
    }
}

/// Apps on this Mac by name, for "open Teams".
enum InstalledApps {
    private static var cache: (apps: [String: URL], at: Date)?

    static func all() -> [String: URL] {
        if let cache, Date.now.timeIntervalSince(cache.at) < 600 { return cache.apps }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let folders = [URL(filePath: "/Applications"), URL(filePath: "/Applications/Utilities"), URL(filePath: "/System/Applications"),
                       URL(filePath: "/System/Applications/Utilities"), home.appending(path: "Applications")]
        var apps: [String: URL] = [:]
        for folder in folders {
            let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for item in items where item.pathExtension == "app" { apps[item.deletingPathExtension().lastPathComponent] = item }
        }
        cache = (apps, .now)
        return apps
    }
}
