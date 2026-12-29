import AppKit

/// The real Mac for a task: reads the app in front, presses, types and opens, and checks
/// after every step whether the screen moved on.
@MainActor
final class MacHands: AgentHands {
    private let runner: PilotRunner
    private let context: ModuleContext
    private let settings: PilotSettings
    private let reasoner: LocalReasoner
    private let person = PersonWatch()

    /// What the last look saw, with the references to act on it.
    private var reading = ScreenReading()
    private(set) var view = AgentView()
    /// Where the last picture was taken.
    private var pictureArea: CGRect?
    /// The app being worked in, so a click elsewhere by the person doesn't send Nib astray.
    private var app: NSRunningApplication?

    /// The task runs in the background: only what an app takes without coming to the front.
    /// Your screen, pointer and keyboard stay yours.
    var isAway = false

    /// The app the task works in now.
    private var working: NSRunningApplication? { isAway ? app : runner.frontApp() }

    var onSay: ((String) -> Void)?
    var onPause: ((Bool) -> Void)?

    init(runner: PilotRunner, context: ModuleContext, settings: PilotSettings, reasoner: LocalReasoner) {
        self.runner = runner
        self.context = context
        self.settings = settings
        self.reasoner = reasoner
    }

    /// Starts in the app the person is in. Reading it can happen while they still talk.
    func begin(in app: NSRunningApplication?, known: ScreenReading?) {
        self.app = app ?? runner.frontApp()
        first = known
        guard !isAway else { return }
        person.start()
        // Nib's own panel may have the keyboard after typing a task.
        if let app = self.app, NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier { Task { await context.paste.activate(app) } }
    }

    private var first: ScreenReading?

    func end() {
        person.stop()
        watcher.stop()
    }

    /// Hears from the app itself when something changes.
    private let watcher = AppWatcher()

    // MARK: Looking

    var openApps: [String] { Self.openApps }

    static var openApps: [String] {
        NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }.compactMap(\.localizedName)
    }

    func look(limit: Int, reading isReading: Bool, withPicture: Bool, after old: ScreenTable?) async -> AgentView {
        await waitForSystemQuestion()
        if !isAway, let front = runner.frontApp() { app = front }
        guard let app else { return AgentView() }
        watcher.watch(app.processIdentifier)
        func read() async -> ScreenReading {
            // A question is about all of the page, and that may take a moment longer.
            await ScreenReader.read(ScreenReader.Target(app), budget: isReading ? 2.5 : 1.2, limit: isReading ? 6000 : 4000, wholePage: isReading)
        }
        var now: ScreenReading
        if let first, first.isWholePage == isReading, first.snapshot.pid == app.processIdentifier, !first.snapshot.elements.isEmpty { now = first } else { now = await read() }
        first = nil
        // Just opened, or busy: worth a little patience, there is nothing to plan on yet.
        for _ in 0..<8 where !now.snapshot.isAnswering && !Task.isCancelled && !runner.isStopped {
            try? await Task.sleep(for: .milliseconds(400))
            now = await read()
        }
        pictureArea = nil
        var picture: Data?
        let isPoor = now.snapshot.actionable.count < 4
        // Behind other windows there is no picture of it.
        if withPicture || isPoor, !isAway, settings.lookAtScreen, ScreenText.isAllowed, !SafetyGate.isPrivate(app.bundleIdentifier),
           let window = PilotRunner.windowFrame(of: app), let shot = await ScreenText.picture(of: window) {
            let (image, area) = (shot.image, shot.area)
            pictureArea = area
            // An app that names nothing: the words in its picture, as things to press.
            if isPoor {
                var words = await ScreenText.read(image, in: area).elements
                let start = now.snapshot.elements.count
                for index in words.indices {
                    words[index].id += start
                    words[index].end += start
                }
                now.snapshot.elements += words
            }
            if withPicture { picture = ScreenText.jpeg(image, longestSide: 1400) }
        }
        reading = now
        view = AgentView(snapshot: now.snapshot, table: await Self.table(now.snapshot, limit: limit, reading: isReading, after: old), picture: picture)
        return view
    }

    /// Off the main actor: a long page takes a moment.
    @concurrent
    static func table(_ snapshot: ScreenSnapshot, limit: Int, reading: Bool, after old: ScreenTable? = nil) async -> ScreenTable { ScreenTable(snapshot, limit: limit, reading: reading, after: old) }

    func read(_ number: Int, in view: AgentView) async -> String? {
        guard let element = view.element(number), !element.isSecure else { return nil }
        guard let ref = reading.ref(element.id) else { return element.value ?? element.label }
        return await ScreenReader.wholeText(ref) ?? element.label.nonEmpty
    }

    func settle(atMost: Double) async {
        guard let app = working else { return }
        let target = ScreenReader.Target(app)
        let start = ContinuousClock.now
        let end = start + .seconds(atMost)
        try? await Task.sleep(for: .milliseconds(90))
        var last = await ScreenReader.pulse(target)
        var isSecondTime = false
        while ContinuousClock.now < end, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(110))
            let impression = await ScreenReader.impression(target)
            let now = impression?.pulse
            // An app without a window is probably about to show one.
            if let impression, now == last, impression.hasWindow || ContinuousClock.now - start > .seconds(2) {
                // A page that is still empty often sits still for a moment too, unless the app
                // told of changes itself and has been quiet since.
                if isSecondTime || atMost < 3 || watcher.isQuiet(target.pid) { return }
                isSecondTime = true
            } else {
                isSecondTime = false
            }
            last = now
        }
    }

    func stillFits(_ view: AgentView) async -> Bool {
        guard let app = working, app.processIdentifier == view.snapshot.pid else { return false }
        return view.snapshot.hasSameControls(as: await ScreenReader.read(ScreenReader.Target(app), budget: 0.6, limit: 4000).snapshot)
    }

    /// macOS's own questions ("… would like to access …") lie on top of everything. Those
    /// are for the person; the task waits.
    private func waitForSystemQuestion() async {
        let asks: Set<String> = ["com.apple.UserNotificationCenter", "com.apple.coreservices.uiagent", "com.apple.SecurityAgent", "com.apple.LocalAuthentication.UIAgent"]
        func isAsking() -> Bool { asks.contains(runner.frontApp()?.bundleIdentifier ?? "") }
        guard isAsking() else { return }
        onSay?("macOS is asking you something. Answer that first.")
        onPause?(true)
        let end = ContinuousClock.now + .seconds(90)
        while isAsking(), ContinuousClock.now < end, !Task.isCancelled, !runner.isStopped { try? await Task.sleep(for: .milliseconds(250)) }
        onPause?(false)
    }

    // MARK: Doing

    func perform(_ step: AgentStep, in view: AgentView) async -> StepOutcome {
        guard !PilotWaiting.isScreenLocked else { return .failed("the screen is locked") }
        if step.plans { return await runner.agenda.add(step, isDutch: runner.isDutch) }
        guard let app = working else { return .failed("there is no app in front") }
        if isAway, let outcome = await performAway(step, in: view, app: app) { return outcome }
        switch step {
        case .open, .menu: break
        default:
            // Another app came in front since the list was made: these numbers are from before.
            guard app.processIdentifier == view.snapshot.pid else { return .gone }
        }
        let target = ScreenReader.Target(app)
        switch step {
        case .click(let about, let kind):
            let before = await ScreenReader.pulse(target)
            let outcome = await click(about, kind, in: view, app: app)
            guard case .did = outcome else { return outcome }
            return await changed(since: before, target)
        case .type(let text, let into):
            return await type(text, into: into)
        case .press(let key, let times):
            await handBackKeyboard()
            let before = await ScreenReader.pulse(target)
            guard await runner.input.press(key, times: times) else { return .failed("there is no key “\(key.key)”") }
            return await changed(since: before, target)
        case .scroll(let direction, let over):
            if let frame = over.flatMap(view.element)?.frame { await runner.input.move(to: CGPoint(x: frame.midX, y: frame.midY)) }
            await runner.scroll(direction, .page, app: app)
            return .didAndMoved
        case .drag(let from, let to):
            guard let start = await frame(from, in: view), let end = await frame(to, in: view) else { return .gone }
            await runner.input.drag(from: CGPoint(x: start.midX, y: start.midY), to: CGPoint(x: end.midX, y: end.midY))
            return .didAndMoved
        case .open(let name):
            return await open(name)
        case .menu(let path):
            return await menu(path, app: app)
        default:
            return .did
        }
    }

    /// Whether the screen is another one now. Gives the app a moment, but not more than needed.
    private func changed(since before: Int?, _ target: ScreenReader.Target) async -> StepOutcome {
        for wait in [60, 90, 140] {
            try? await Task.sleep(for: .milliseconds(wait))
            if working?.processIdentifier != target.pid { return .didAndMoved }
            if await ScreenReader.pulse(target) != before { return .didAndMoved }
        }
        return .did
    }

    private func frame(_ number: Int, in view: AgentView) async -> CGRect? {
        guard let element = view.element(number) else { return nil }
        guard let ref = reading.ref(element.id) else { return element.frame }
        guard await ScreenReader.isUnchanged(ref, element) else { return nil }
        return await ScreenReader.frame(ref)
    }

    private func click(_ about: AgentTarget, _ kind: ClickKind, in view: AgentView, app: NSRunningApplication) async -> StepOutcome {
        switch about {
        case .element(let number):
            guard let element = view.element(number) else { return .gone }
            guard element.isEnabled else { return .failed("“\(element.label)” is greyed out") }
            guard reading.ref(element.id) != nil else {
                // Read from a picture: there is only a place.
                return await clickPlace(element.frame, kind)
            }
            return await runner.act(on: element.id, in: reading, kind) ? .did : .gone
        case .spot(let x, let y):
            guard let area = pictureArea else { return .failed("there was no picture to point in") }
            let point = CGPoint(x: area.minX + CGFloat(x) / 1000 * area.width, y: area.minY + CGFloat(y) / 1000 * area.height)
            return await clickPlace(CGRect(x: point.x - 12, y: point.y - 12, width: 24, height: 24), kind)
        case .named(let name):
            if case .found(let id, let score) = ElementMatcher(snapshot: reading.snapshot).find(SpokenTarget(phrase: name)), score >= 0.85 {
                // The gate only knew the name; the thing itself may be something to be careful with.
                let element = reading.snapshot.elements[id]
                if Risk.binds(element.label) || Risk.word(in: element.label) != nil {
                    guard await confirm("Click “\(element.label.prefix(40))”?", step: .click(about, kind), in: view) else { return .failed("the person said no") }
                }
                return await runner.act(on: id, in: reading, kind) ? .did : .gone
            }
            guard let found = await runner.findInPicture(name, app: app) else { return .failed("“\(name)” isn't on this screen") }
            runner.overlay.show(ring: found)
            guard await confirm("Click here, on “\(name.prefix(40))”?", step: .click(about, kind), in: view) else { return .failed("the person said no") }
            return await clickPlace(found, kind)
        }
    }

    private func clickPlace(_ frame: CGRect, _ kind: ClickKind) async -> StepOutcome {
        runner.overlay.show(ring: frame, briefly: true)
        await runner.input.click(at: CGPoint(x: frame.midX, y: frame.midY), button: kind == .right ? .right : .left, count: kind == .double ? 2 : 1)
        return .did
    }

    /// Nib's panel may be open to follow along. It can stay, but the keys go to the app.
    private func handBackKeyboard() async {
        guard let window = NSApp.keyWindow else { return }
        window.orderOut(nil)
        window.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(60))
    }

    private func type(_ text: String, into number: Int?) async -> StepOutcome {
        await handBackKeyboard()
        var isLine = false
        var old: String?
        if let number {
            guard let element = view.element(number), let ref = reading.ref(element.id) else { return .gone }
            guard let kind = await ScreenReader.fieldKind(ref) else { return .failed("“\(element.label.isEmpty ? element.kind.rawValue : element.label)” isn't a text field") }
            guard kind != .password else { return .failed("that is a password field; only the person fills it in") }
            runner.overlay.show(ring: element.frame, briefly: true)
            _ = await ScreenReader.focus(ref)
            if await !ScreenReader.isFocused(ref) {
                guard let frame = await ScreenReader.frame(ref) else { return .gone }
                await runner.input.click(at: CGPoint(x: min(frame.midX, frame.minX + 60), y: frame.midY))
                try? await Task.sleep(for: .milliseconds(60))
            }
            isLine = kind == .line
            old = await ScreenReader.value(ref)
            // One line gets replaced. In a page of text it goes where the cursor is, so
            // nothing you wrote disappears.
            if isLine, old?.isEmpty == false { _ = await runner.input.press(KeyPress(key: "a", modifiers: [.command])) }
        }
        guard !runner.input.isSecureInputOn else { return .failed("a password is being typed somewhere, so nothing else can type") }
        guard number != nil || ScreenReader.takesText() else { return .failed("no text field has the keyboard; give the number of a field") }
        if text.isEmpty {
            if isLine { _ = await runner.input.press(KeyPress(key: "delete")) }
            return .did
        }
        let final = isLine ? text.replacingOccurrences(of: "\n", with: " ") : text
        await runner.input.type(final)
        try? await Task.sleep(for: .milliseconds(80))
        // A page that is still loading, or a window that wasn't quite in front, swallows it.
        if let number, let element = view.element(number), let ref = reading.ref(element.id), await !hasArrived(final, in: ref, before: old) {
            guard !runner.isStopped, let frame = await ScreenReader.frame(ref), await ScreenReader.isUnchanged(ref, element) else { return .gone }
            await runner.input.click(at: CGPoint(x: min(frame.midX, frame.minX + 60), y: frame.midY))
            try? await Task.sleep(for: .milliseconds(150))
            if isLine, old?.isEmpty == false { _ = await runner.input.press(KeyPress(key: "a", modifiers: [.command])) }
            await runner.input.type(final)
            guard await hasArrived(final, in: ref, before: old) else { return .failed("the text didn't arrive in “\(element.label.isEmpty ? element.kind.rawValue : element.label)”") }
        }
        return .did
    }

    /// Whether typing did anything to a field. Only certain when the field tells its text
    /// and that is still exactly what it was; anything else counts as arrived, so nothing
    /// gets typed twice.
    private func hasArrived(_ text: String, in ref: ElementRef, before: String?) async -> Bool {
        guard let before, before != text else { return true }
        for _ in 0..<6 {
            guard let now = await ScreenReader.value(ref), now == before else { return true }
            try? await Task.sleep(for: .milliseconds(80))
        }
        return false
    }

    // MARK: In the background

    /// A step without coming to the front. Nil: the person let the app come forward after
    /// all, so it goes the usual way.
    private func performAway(_ step: AgentStep, in view: AgentView, app: NSRunningApplication) async -> StepOutcome? {
        let target = ScreenReader.Target(app)
        switch step {
        case .open(let name): return await openAway(name)
        // Choosing from a menu works behind other windows as it is.
        case .menu(let path): return await menu(path, app: app)
        case .click(.element(let number), .single):
            guard let element = view.element(number), let ref = reading.ref(element.id) else { return .gone }
            guard element.isEnabled else { return .failed("“\(element.label)” is greyed out") }
            guard await ScreenReader.isUnchanged(ref, element) else { return .gone }
            let before = await ScreenReader.pulse(target)
            var isPressed = false
            if element.kind == .field { isPressed = await ScreenReader.focus(ref) } else if element.canPress { isPressed = await ScreenReader.press(ref) }
            if isPressed { return await changed(since: before, target) }
        case .type(let text, let number?):
            guard let element = view.element(number), let ref = reading.ref(element.id) else { return .gone }
            guard let kind = await ScreenReader.fieldKind(ref) else { return .failed("“\(element.label.isEmpty ? element.kind.rawValue : element.label)” isn't a text field") }
            guard kind != .password else { return .failed("that is a password field; only the person fills it in") }
            let old = await ScreenReader.value(ref) ?? ""
            let new = kind == .line ? text.replacingOccurrences(of: "\n", with: " ") : old + text
            if await ScreenReader.set(ref, to: new) { return .did }
        case .press(let key, let times):
            let before = await ScreenReader.pulse(target)
            // Keys can go to one app only. Whether it listens shows on its screen.
            if await runner.input.press(key, times: times, to: app.processIdentifier), case .didAndMoved = await changed(since: before, target) { return .didAndMoved }
        case .scroll(let direction, _):
            // The list has what is out of sight as well, as far as the app tells.
            let key: String? = direction == .up ? "pageUp" : direction == .down ? "pageDown" : nil
            let before = await ScreenReader.pulse(target)
            if let key, await runner.input.press(KeyPress(key: key), to: app.processIdentifier), case .didAndMoved = await changed(since: before, target) { return .didAndMoved }
        default: break
        }
        // It doesn't take this from behind. Coming forward is for the person to decide.
        let name = app.localizedName ?? "the app"
        guard await runner.askYes(runner.isDutch ? "\(name) doet dit niet op de achtergrond. Mag \(name) naar voren komen?" : "\(name) doesn't do this in the background. May it come to the front?") else {
            return .failed("this can't be done while \(name) is in the background, and the person doesn't want it in front")
        }
        isAway = false
        person.start()
        await context.paste.activate(app)
        _ = await waitUntilFront { $0.processIdentifier == app.processIdentifier }
        return nil
    }

    private func openAway(_ name: String) async -> StepOutcome {
        nonisolated func quietly() -> sending NSWorkspace.OpenConfiguration {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            return configuration
        }
        switch Opening(name.trimmingCharacters(in: .whitespacesAndNewlines)) {
        case .app(let wanted):
            let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            if let match = AppName.match(wanted, in: running.compactMap(\.localizedName)), let found = running.first(where: { $0.localizedName == match }) {
                app = found
                return .didAndMoved
            }
            let installed = InstalledApps.all()
            guard let match = AppName.match(wanted, in: Array(installed.keys)), let url = installed[match] else { return .failed("there is no app called “\(wanted)” on this Mac") }
            guard let opened = try? await NSWorkspace.shared.openApplication(at: url, configuration: quietly()) else { return .failed("\(match) couldn't be opened") }
            app = opened
            try? await Task.sleep(for: .seconds(1))
            await settle(atMost: 5)
            return .didAndMoved
        case .site(let url), .file(let url):
            guard let opened = try? await NSWorkspace.shared.open(url, configuration: quietly()) else { return .failed("that couldn't be opened") }
            app = opened
            try? await Task.sleep(for: .milliseconds(800))
            await settle(atMost: 4)
            return .didAndMoved
        case .refused(let reason): return .failed(reason)
        }
    }

    private func open(_ name: String) async -> StepOutcome {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        switch Opening(trimmed) {
        case .app(let app):
            let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            if let match = AppName.match(app, in: running.compactMap(\.localizedName)), let found = running.first(where: { $0.localizedName == match }) {
                found.unhide()
                await context.paste.activate(found)
                return await waitUntilFront { $0.processIdentifier == found.processIdentifier } ? .didAndMoved : .failed("\(match) didn't come to the front")
            }
            let installed = InstalledApps.all()
            guard let match = AppName.match(app, in: Array(installed.keys)), let url = installed[match] else { return .failed("there is no app called “\(app)” on this Mac") }
            guard (try? await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())) != nil else { return .failed("\(match) couldn't be opened") }
            return await waitUntilFront(atMost: 8) { $0.bundleURL?.lastPathComponent == url.lastPathComponent } ? .didAndMoved : .failed("\(match) was opened but didn't come to the front")
        case .site(let url):
            guard NSWorkspace.shared.open(url) else { return .failed("that page couldn't be opened") }
            try? await Task.sleep(for: .milliseconds(500))
            await settle(atMost: 4)
            return .didAndMoved
        case .file(let url):
            guard NSWorkspace.shared.open(url) else { return .failed("that couldn't be opened") }
            try? await Task.sleep(for: .milliseconds(300))
            return .didAndMoved
        case .refused(let reason):
            return .failed(reason)
        }
    }

    private func waitUntilFront(atMost: Double = 3, _ isIt: (NSRunningApplication) -> Bool) async -> Bool {
        let end = ContinuousClock.now + .seconds(atMost)
        while ContinuousClock.now < end, !Task.isCancelled {
            if let front = NSWorkspace.shared.frontmostApplication, isIt(front) { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    private func menu(_ path: [String], app: NSRunningApplication) async -> StepOutcome {
        if path.count > 1, let top = path.first, let found = MenuSearch.find(path, in: await MenuPathExecutor.readPaths(pid: app.processIdentifier, menu: top)).found {
            return await choose(found, asked: path, app: app)
        }
        var paths = await MenuPathExecutor.readPaths(pid: app.processIdentifier)
        // An app that has only just started hands over its menus a moment later.
        for _ in 0..<5 where paths.isEmpty && !runner.isStopped {
            try? await Task.sleep(for: .milliseconds(500))
            paths = await MenuPathExecutor.readPaths(pid: app.processIdentifier)
        }
        let (found, close) = MenuSearch.find(path, in: paths)
        guard let found else { return .failed(MenuSearch.explained(path, close)) }
        return await choose(found, asked: path, app: app)
    }

    private func choose(_ found: [String], asked path: [String], app: NSRunningApplication) async -> StepOutcome {
        // What was found may be something else than what the gate judged.
        if ElementMatcher.score(path.last ?? "", found.last ?? "") < 0.95, Risk.word(in: found.last ?? "") != nil {
            guard await confirm("Choose “\(found.joined(separator: " › "))”?", step: .menu(found), in: view) else { return .failed("the person said no") }
        }
        do {
            if !isAway { await context.paste.activate(app) }
            try await MenuPathExecutor.pressLater(path: found, pid: app.processIdentifier)
            return .didAndMoved
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    // MARK: The person

    private func ring(_ step: AgentStep, in view: AgentView) {
        guard !isAway, let number = step.numbers.first, let element = view.element(number) else { return }
        runner.overlay.show(ring: element.frame)
    }

    func confirm(_ question: String, step: AgentStep, in view: AgentView) async -> Bool {
        ring(step, in: view)
        return await runner.askYes(await runner.agenda.question(for: step, isDutch: runner.isDutch) ?? question)
    }

    func countDown(_ what: String, step: AgentStep, in view: AgentView) async -> Bool {
        ring(step, in: view)
        return await runner.countDown(what)
    }

    func ask(_ question: String) async -> String? { await runner.askOpen(question) }

    func planned(from: String, days: Int) async -> String? { await runner.agenda.planned(from: from, days: days, isDutch: runner.isDutch) }

    func say(_ text: String) async { onSay?(text) }

    func show(_ text: String, step: AgentStep, in view: AgentView) async -> Bool {
        guard let number = step.numbers.first, let element = view.element(number), let app = runner.frontApp() else { return true }
        let target = ScreenReader.Target(app)
        let before = await ScreenReader.pulse(target)
        return await runner.pointOut(element.frame, text: text) {
            // They did it when the screen moved on.
            if self.runner.frontApp()?.processIdentifier != target.pid { return true }
            return await ScreenReader.pulse(target) != before
        }
    }

    func waitForPerson() async {
        guard !isAway, person.isBusy else { return }
        onPause?(true)
        while person.isBusy, !Task.isCancelled, !runner.isStopped { try? await Task.sleep(for: .milliseconds(100)) }
        onPause?(false)
    }
}
