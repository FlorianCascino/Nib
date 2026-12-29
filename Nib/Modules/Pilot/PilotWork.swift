import AppKit

/// Working in a document itself: in Word, PowerPoint, Excel, Figma and FigJam.
extension PilotRunner {
    /// Orders the rules made of a sentence: at once, without a model.
    func work(in app: WorkApp, _ orders: [WorkOrder]) async -> Outcome {
        guard !input.isSecureInputOn else { return .failed("This is a password field, so Nib doesn't work here") }
        let hands: any WorkHands
        do {
            if WorkPlaces.running(app) == nil { onProgress?("Opening \(app.name)…", .busy) }
            hands = try await places.hands(app, isNew: false, paste: context.paste) { [weak self] question in await self?.askYes(question) ?? false }
        } catch { return .failed(error.localizedDescription) }
        var texts: [String] = [], answer: String?, failure: String?
        for order in orders {
            guard !isStopped else { failure = "Stopped"; break }
            guard let whole = filled(order) else { failure = say("Er is geen tekst gekopieerd", "No text was copied"); break }
            let reply = await hands.perform(whole)
            guard reply.isGood else { failure = reply.text; break }
            texts.append(whole.summary)
            if [.count, .calc].contains(order.verb) { answer = counted(order, reply.text, in: app) }
            if order.verb == .total { answer = reply.text }
        }
        await places.finish(hands)
        if let failure { return .failed(failure) }
        if let answer { return .answer(answer) }
        return .done(texts.count == 1 ? texts[0] : say("\(texts.count) dingen gedaan", "\(texts.count) things done"))
    }

    /// "Zet wat ik gekopieerd heb op stickies": a sticky for each line.
    private func filled(_ order: WorkOrder) -> WorkOrder? {
        guard order.place.hasPrefix("copied") else { return order }
        let board = NSPasteboard.general
        guard board.types?.contains(NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) != true, let text = board.string(forType: .string) else { return nil }
        let lines = WorkPhrase.lines(of: text)
        guard !lines.isEmpty else { return nil }
        return WorkOrder(order.verb, order.place.dropFirst("copied".count).trimmingCharacters(in: .whitespaces), lines)
    }

    private func counted(_ order: WorkOrder, _ result: String, in app: WorkApp) -> String {
        guard order.verb == .count, app != .excel else { return result }
        let number = Int(result).map { $0.formatted(.number.locale(Locale(identifier: isDutch ? "nl_NL" : "en_GB"))) } ?? result
        return switch order.place {
        case "pages": say("Dit document heeft \(number) pagina’s", "This document has \(number) pages")
        case "characters": say("Er staan \(number) tekens in dit document", "There are \(number) characters in this document")
        case _ where app == .powerpoint: say("Er zijn \(number) slides", "There are \(number) slides")
        case _ where app == .figma: say("Er zijn \(number) stickies", "There are \(number) stickies")
        default: say("Dit document heeft \(number) woorden", "This document has \(number) words")
        }
    }

    /// Takes back what Nib did last in a document. Nil when that isn't what "undo" is about.
    func undoWork(within seconds: Double, in app: NSRunningApplication?) async -> Outcome? {
        guard let trace = places.trace, Date.now.timeIntervalSince(trace.date) < seconds, WorkApp(bundleID: (app ?? frontApp())?.bundleIdentifier) == trace.app || seconds > 3600 else { return nil }
        do {
            if let running = WorkPlaces.running(trace.app) { await context.paste.activate(running) }
            let isDone = try await places.undo { [weak self] in _ = await self?.input.press(KeyPress(key: "z", modifiers: [.command])) }
            return isDone ? .done(say("Teruggedraaid", "Taken back")) : nil
        } catch { return .failed(error.localizedDescription) }
    }
}

extension PilotTasks {
    enum WorkResult {
        case finished(AgentResult)
        /// The document can't do it: buttons and menus can.
        case hands
    }

    /// A task in a document, with a model that writes what has to change there.
    func work(_ request: TaskRequest, in app: WorkApp, with choice: LocalReasoner.Choice, source: AgentDocument?, previous: String?) async -> WorkResult {
        do {
            let engine = try await reasoner.engine(for: choice, .heavy)
            guard engine != .apple else {
                return .finished(.failed(runner.isDutch ? "Hiervoor is een model in de Llama-app nodig. Instellingen → Pilot laat zien welk past." : "This needs a model in the Llama app. Settings → Pilot shows which one fits this Mac."))
            }
            live.engine = engine.name
            live.phase = .looking
            follow()
            let ask: (String) async -> Bool = { [weak self] question in
                self?.live.phase = .waiting
                return await self?.runner.askYes(question) ?? false
            }
            let hands = try await runner.places.hands(app, isNew: request.isNewDocument == true, paste: context.paste, ask: ask)
            guard !runner.isStopped else { return .finished(.stopped) }
            let desk = WorkDesk(app: app, request: request, hands: hands, limit: engine.chatLimit / 2) { [reasoner] chat, grammar, maxLines in
                reasoner.plan(chat, picture: nil, grammar: grammar, maxLines: maxLines, with: engine)
            }
            desk.source = source
            desk.previous = previous
            desk.remembered = store.generalNotes + store.notes.filter { $0.app == app.name || $0.app.map { app.name.hasSuffix($0) } == true }.map(\.text)
            desk.today = Self.today()
            desk.onStep = { [weak self] step in
                self?.live.phase = .working
                self?.live.update(step)
                self?.follow()
            }
            desk.onThinking = { [weak self] isThinking in
                self?.live.phase = isThinking ? .thinking : .working
                self?.follow()
            }
            self.desk = desk
            let result = await desk.run()
            self.desk = nil
            await runner.places.finish(hands)
            switch result {
            case .done(let text): return .finished(.done(text))
            case .answer(let text): return .finished(.answer(text))
            case .failed(let text): return .finished(.failed(text))
            case .stopped: return .finished(.stopped)
            case .hands: return .hands
            }
        } catch {
            return .finished(.failed(Self.explained(error)))
        }
    }

    /// The text a task in another app is about: "maak hier een presentatie van", said in
    /// Word, on a web page or with something selected.
    func material(for request: TaskRequest, in app: WorkApp) async -> AgentDocument? {
        guard WorkRoute.pointsBack(request.text), let front = runner.frontApp(), !SafetyGate.isPrivate(front.bundleIdentifier) else { return nil }
        let place = WorkApp(bundleID: front.bundleIdentifier)
        // "Deze slide" in PowerPoint is in the document that is read anyway.
        guard place != app else { return nil }
        let name = front.localizedName ?? "the app in front"
        if place == nil, let selected = ScreenReader.selectedText(), selected.count > 40 { return AgentDocument(name: "selected in \(name)", text: selected) }
        if let place {
            guard let hands = try? await runner.places.hands(place, isNew: false, paste: context.paste, ask: { _ in false }), let page = try? await hands.read(), !page.isEmpty else { return nil }
            let selected = page.items.filter(\.isSelected)
            let isPart = place == .word ? selected.count > 1 : false
            return AgentDocument(name: page.name.isEmpty ? place.name : page.name, text: isPart ? selected.map(\.text).joined(separator: "\n") : page.plainText)
        }
        if let file = await CurrentFile.find(in: front), let text = await FileText.read(file) { return AgentDocument(name: file.lastPathComponent, text: text) }
        let page = await ScreenReader.read(ScreenReader.Target(front), budget: 2.5, limit: 6000, wholePage: true)
        let text = WorkRoute.readable(page.snapshot)
        return text.count > 80 ? AgentDocument(name: page.snapshot.windowTitle.nonEmpty ?? name, text: text) : nil
    }
}
