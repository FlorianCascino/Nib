// TEMPORARY: tries Pilot on a real desktop on the build machine. Not part of the app.
import AppKit
import SwiftUI
import ApplicationServices

@MainActor
final class RobotMind: AgentMind {
    let screenLimit = 9000, seesPictures = false, isCompact = false, isReplay = false
    var moves: [(String) -> String]
    var turn = 0
    init(_ moves: [(String) -> String]) { self.moves = moves }
    func plan(system: String, user: String, picture: Data?, maxLines: Int) -> AsyncThrowingStream<String, Error> {
        let screen = user.components(separatedBy: "Screen:\n").last ?? ""
        if let note = user.components(separatedBy: "\n").first(where: { $0.hasPrefix("Note: ") }) { print("   \(note.prefix(260))") }
        let answer = turn < moves.count ? moves[turn](screen) : "done \"end\""
        turn += 1
        print("   [\(turn)] \(user.components(separatedBy: "\n").first { $0.hasPrefix("App in front") } ?? "") lines=\(screen.split(separator: "\n").count) > \(answer.replacingOccurrences(of: "\n", with: " | "))")
        if answer.contains("click 0") || answer.contains("type 0") { print(screen.prefix(1500)) }
        return AsyncThrowingStream { $0.yield(answer); $0.finish() }
    }
}

@MainActor
enum PilotProbe {
    static func number(_ needle: String, _ screen: String) -> String {
        for line in screen.split(separator: "\n") where line.lowercased().contains(needle.lowercased()) { if let first = line.split(separator: " ").first, Int(first) != nil { return String(first) } }
        return "0"
    }

    static func ms(_ start: ContinuousClock.Instant) -> Int { let t = (ContinuousClock.now - start).components; return Int(t.seconds * 1000 + t.attoseconds / 1_000_000_000_000_000) }

    static func shell(_ command: String) -> String {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(filePath: "/bin/zsh"); process.arguments = ["-c", command]; process.standardOutput = pipe; process.standardError = pipe
        try? process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func picture(_ name: String) { _ = shell("screencapture -x -t jpg /tmp/\(name).jpg && sips -Z 1400 -s formatOptions 55 /tmp/\(name).jpg >/dev/null") }

    static func run(_ model: AppModel) async {
        setvbuf(stdout, nil, _IOLBF, 0)
        print("PROBE start trusted=\(AXIsProcessTrusted()) screen=\(CGPreflightScreenCaptureAccess()) screens=\(NSScreen.screens.map(\.frame)) memory=\(ModelAdvice.memoryOfThisMac)")
        // The build machine takes half a minute to start an app for the first time.
        for name in ["TextEdit", "System Settings", "Safari"] { _ = shell("open -a '\(name)'") }
        try? await Task.sleep(for: .seconds(30))
        let which = ProcessInfo.processInfo.environment["PROBE"] ?? "robot"
        try? await Task.sleep(for: .seconds(2))
        if which.contains("speed") { await speed() }
        if which.contains("robot") { await robot(model) }
        if which.contains("views") { await views() }
        if which.contains("model") { await real(model) }
        print("PROBE end")
        exit(0)
    }

    static func open(_ name: String) async { _ = shell("open -a '\(name)'"); try? await Task.sleep(for: .seconds(3)) }

    static func views() async {
        let store = PilotStore(file: nil), module = PilotModule(store: store)
        func snap(_ name: String, _ view: some View, _ size: CGSize = CGSize(width: 640, height: 380)) async {
            let window = NSWindow(contentRect: CGRect(x: 100, y: 200, width: size.width, height: size.height), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(Color.black).environment(\.colorScheme, .dark))
            window.orderFrontRegardless()
            try? await Task.sleep(for: .milliseconds(900))
            _ = shell("screencapture -x -o -l \(window.windowNumber) -t jpg /tmp/view-\(name).jpg && sips -Z 1280 -s formatOptions 70 /tmp/view-\(name).jpg >/dev/null")
            window.orderOut(nil)
        }
        await snap("empty", PilotPanelView(module: module))
        let steps = [StepRecord(text: "Open Calendar", state: .done, duration: 0.6), StepRecord(text: "Click “Add event”", state: .done, duration: 0.3), StepRecord(text: "Type in “Title”", state: .done, duration: 0.2), StepRecord(text: "Click “Add”", state: .running)]
        store.add(PilotEntry(date: .now.addingTimeInterval(-90_000), spoken: "Zoek op Wikipedia hoeveel inwoners Rotterdam heeft", result: "Rotterdam heeft 672.330 inwoners (1 januari 2026).", tone: .good, steps: steps, mode: .act, duration: 9, engine: "Holo4-35B-A3B"))
        store.add(PilotEntry(spoken: "Druk op approve", result: "Clicked “Approve”", tone: .good))
        store.add(PilotEntry(spoken: "Archiveer de mail van Bol.com", result: "Er staat geen mail van Bol.com in deze lijst.", tone: .attention, steps: Array(steps.prefix(2)), mode: .act, duration: 6, engine: "Holo4-35B-A3B"))
        store.keep(Routine(name: "Weekrapport", request: TaskRequest(text: "maak het weekrapport"), steps: []))
        store.remember("Mijn weekrapport staat in Numbers", app: nil); store.remember("Schrijf kort en zonder uitroeptekens", app: "Slack")
        await snap("now", PilotPanelView(module: module))
        await snap("history", PilotPanelView(module: module, page: .history))
        await snap("routines", PilotPanelView(module: module, page: .routines))
        module.live.begin(TaskRequest(text: "Zet de afspraak uit deze mail in mijn agenda"))
        module.live.engine = "Holo4-35B-A3B"
        steps.forEach(module.live.update)
        module.live.queue = [TaskRequest(text: "Stuur Anna een bevestiging")]
        module.live.phase = .working
        await snap("running", PilotPanelView(module: module))
        module.live.question = PilotLive.Question(text: "Send in Mail, “New message”?", kind: .yesNo)
        await snap("question", PilotPanelView(module: module))
        module.live.end()
        await snap("settings", PilotSettingsView(module: module, settings: module.settings), CGSize(width: 560, height: 1500))
    }

    static func speed() async {
        for name in ["Finder", "System Settings", "TextEdit", "Safari"] {
            if name == "Safari" { _ = shell("open -a Safari http://127.0.0.1:8123/big.html") }
            await open(name)
            guard let app = NSWorkspace.shared.frontmostApplication else { continue }
            let target = ScreenReader.Target(app)
            var reads: [Int] = [], pulses: [Int] = [], count = 0, text = ""
            for _ in 0..<4 {
                var start = ContinuousClock.now
                let reading = await ScreenReader.read(target)
                reads.append(ms(start)); count = reading.snapshot.elements.count
                start = .now
                let table = ScreenTable(reading.snapshot, limit: 9000)
                text = "table \(ms(start)) ms, \(table.ids.count) things, \(table.text.count) characters, title=\(reading.snapshot.windowTitle) address=\(reading.snapshot.address ?? "-")"
                start = .now
                _ = await ScreenReader.pulse(target)
                pulses.append(ms(start))
            }
            print("SPEED \(app.localizedName ?? ""): read \(reads) ms for \(count), pulse \(pulses) ms, \(text)")
        }
        let start = ContinuousClock.now
        if let app = NSWorkspace.shared.frontmostApplication { print("SPEED menus \(await MenuPathExecutor.readPaths(pid: app.processIdentifier).count) in \(ms(start)) ms") }
    }

    static func robot(_ model: AppModel) async {
        let settings = PilotSettings(), live = PilotLive(), reasoner = LocalReasoner()
        let runner = PilotRunner(context: model.context, settings: settings, reasoner: reasoner, live: live)
        runner.onProgress = { text, _ in print("   line: \(text)") }
        var current: AgentLoop?
        func task(_ sentence: String, mode: PilotMode = .act, say: PilotRunner.Reply? = .yes, during: (() async -> Void)? = nil, _ moves: [(String) -> String]) async -> AgentResult {
            print("TASK \(sentence)")
            let request = TaskRequest(sentence: sentence, mode: mode)
            let hands = MacHands(runner: runner, context: model.context, settings: settings, reasoner: reasoner)
            let loop = AgentLoop(request: request, mind: RobotMind(moves), hands: hands, gate: SafetyGate(request: request))
            loop.onStep = { step in if step.state != .running { print("   step \(step.state) \(step.text) \(String(format: "%.2f", step.duration)) s") }; runner.overlay.follow(step.text, isThinking: false) }
            let watcher = Task { while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(300)); if runner.isAsking, let say { runner.answer(say) } } }
            current = loop
            if let during { Task { await during() } }
            runner.prepare()
            hands.begin(in: nil, known: nil)
            let start = ContinuousClock.now
            let result = await loop.run()
            hands.end(); watcher.cancel()
            print("RESULT \(ms(start)) ms \(result)")
            return result
        }
        func check(_ name: String, _ isGood: Bool, _ detail: String = "") { print("\(isGood ? "GOOD" : "BAD ") \(name) \(detail)") }
        let n = number

        _ = await task("Schrijf een notitie in TextEdit", [{ _ in "open \"TextEdit\"" }, { s in s.contains("New Document") ? "click \(n("New Document", s))" : "menu \"File > New\"" }, { _ in "type \"Hallo wereld, één regel.\\nEn een tweede.\"" }, { _ in "done \"ok\"" }])
        let text = await ScreenReader.read(ScreenReader.Target(NSWorkspace.shared.frontmostApplication ?? .current)).snapshot.elements.first { $0.kind == .field }?.value ?? "-"
        check("typing", text.contains("Hallo wereld, één regel.") && text.contains("En een tweede"), text)
        picture("typed")

        _ = await task("Zet de donkere modus aan", [{ _ in "open \"System Settings\"" }, { s in "click \(n("Appearance", s))" }, { s in "click \(n("\"Dark\"", s))" }, { _ in "done \"ok\"" }])
        check("dark mode", shell("defaults read -g AppleInterfaceStyle") == "Dark", shell("defaults read -g AppleInterfaceStyle"))
        picture("dark")

        _ = await task("Vul het formulier in en verstuur het", during: { try? await Task.sleep(for: .seconds(9)); picture("form") }, [{ _ in "open \"http://127.0.0.1:8123/form.html\"" }, { s in "type \(n("Voornaam", s)) \"Sanne\"\ntype \(n("E-mail", s)) \"sanne@voorbeeld.nl\"\nclick \(n("nieuwsbrief", s))" }, { s in "type \(n("Bericht", s)) \"Regel een\\nRegel twee\"" }, { s in "click \(n("Verstuur", s))" }, { s in s.contains("Bedankt") ? "done \"ok\"" : "wait 2" }, { _ in "done \"ok\"" }])
        let posted = shell("cat /tmp/posted.txt")
        check("web form", posted.contains("Sanne") && posted.contains("sanne@voorbeeld.nl") && posted.contains("news=on"), posted)

        let refused = await task("Betaal de rekening", say: .no, [{ _ in "open \"http://127.0.0.1:8123/form.html\"" }, { s in "click \(n("Betalen", s))" }])
        check("no is no", !refused.isGood && shell("cat /tmp/paid.txt 2>/dev/null") == "", "\(refused)")

        _ = await task("Open de map Documenten", [{ _ in "open \"~/Documents\"" }, { _ in "press cmd+shift+n" }, { _ in "type \"Proefmap\"\npress enter" }, { _ in "done \"ok\"" }])
        check("folder", shell("ls ~/Documents").contains("Proefmap"), shell("ls ~/Documents"))
        picture("finder")

        await open("Calculator")
        _ = await task("Reken 7 keer 6 uit", [{ s in "click \(n("\"7\"", s))\nclick \(n("Multiply", s))\nclick \(n("\"6\"", s))\nclick \(n("Equals", s))" }, { s in print(s.prefix(700)); return "done \"ok\"" }])
        picture("calculator")

        let stopped = await task("Doe iets langs", during: { try? await Task.sleep(for: .seconds(2)); print("   stop!"); current?.stop(); runner.stop() }, [{ _ in "wait 8" }, { _ in "open \"TextEdit\"" }])
        check("stop", stopped == .stopped || !stopped.isGood, "\(stopped)")

        runner.prepare()
        let shown = await task("Laat zien waar ik een nieuw document maak", mode: .show, during: { try? await Task.sleep(for: .seconds(4)); picture("show"); runner.answer(.yes) }, [{ _ in "open \"System Settings\"" }, { s in "show \(n("General", s)) \"Klik hier op Algemeen, daar staat alles over deze Mac.\"" }, { _ in "done \"ok\"" }])
        check("show", shown.isGood, "\(shown)")
        runner.overlay.show(answer: "De factuur van KPN is € 48,50. Hij wordt op 5 januari afgeschreven van je rekening.", for: .seconds(5))
        try? await Task.sleep(for: .seconds(1)); picture("answer")
        runner.overlay.dropCompanion()
    }

    /// The whole section with a real local model, by typing tasks as you would.
    static func real(_ model: AppModel) async {
        guard let pilot = model.registry.modules.compactMap({ $0 as? PilotModule }).first else { return }
        pilot.settings.thinker = .llama("unsloth/Qwen3.5-4B-GGUF:Q4_K_M")
        print("ENGINE \((try? await pilot.reasoner.engine(for: pilot.settings.thinker, .heavy))?.name ?? "none")")
        print("ENGINE \((try? await pilot.reasoner.engine(for: .automatic, .heavy))?.name ?? "none") apple=\(LocalReasoner.isAppleModelReady) \(LocalReasoner.appleModelProblem ?? "")")
        pilot.settings.askFirst = false
        for sentence in (ProcessInfo.processInfo.environment["TASKS"] ?? "").components(separatedBy: "|") where !sentence.isEmpty {
            let start = ContinuousClock.now
            print("SAY \(sentence)")
            pilot.submit(sentence, mode: .act)
            try? await Task.sleep(for: .seconds(1))
            var seen = 0
            while ms(start) < 150_000, pilot.live.isRunning || pilot.isWorking {
                if pilot.live.steps.count > seen { seen = pilot.live.steps.count; print("   \(ms(start)) \(pilot.live.steps.last?.text ?? "")") }
                if pilot.live.question != nil { print("   question \(pilot.live.question?.text ?? "")"); pilot.answer(true) }
                try? await Task.sleep(for: .milliseconds(200))
            }
            if pilot.live.isRunning { pilot.stopTasks(); try? await Task.sleep(for: .seconds(2)) }
            let entry = pilot.store.entries.first
            print("ANSWER \(ms(start)) ms \(entry?.tone == .good ? "ok" : "not ok"): \(entry?.result ?? "-") steps=\((entry?.steps ?? []).map { "\($0.text) [\($0.state)]" })")
        }
    }
}
