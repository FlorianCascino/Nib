import AppKit

/// Temporary: tries the writing orders on a real Mac, in real apps.
@MainActor
enum WritingProbe {
    static func start(_ model: AppModel) {
        if CommandLine.arguments.contains("--try-new") { Task { await runNew(model) } }
        guard CommandLine.arguments.contains("--try-writing") else { return }
        Task { await run(model) }
    }

    private static func out(_ text: String) {
        print("TRY " + text.replacingOccurrences(of: "\n", with: "⏎"))
        fflush(stdout)
    }

    private static func run(_ model: AppModel) async {
        try? await Task.sleep(for: .seconds(3))
        let defaults = UserDefaults(suiteName: "nib.probe") ?? .standard
        let settings = PilotSettings(defaults: defaults)
        settings.thinker = .llama("ggml-org/Qwen3.5-4B-GGUF:Q4_K_M")
        settings.askFirst = false
        let runner = PilotRunner(context: model.context, settings: settings, reasoner: LocalReasoner(), live: PilotLive())
        runner.onProgress = { text, _ in out("   … \(text)") }
        out("accessibility \(model.permissions.checkAccessibility())")

        func copy(_ text: String) async {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            try? await Task.sleep(for: .milliseconds(1100)) // the history notices
        }
        func say(_ sentence: String) async {
            let route = PilotRoute(sentence, parser: CommandParser(apps: ["TextEdit", "Safari", "Google Chrome"]))
            guard case .commands(let commands) = route else { return out("   “\(sentence)” is no command") }
            runner.isDutch = SpokenLanguage.isDutch(sentence)
            let start = Date.now
            let outcome = await runner.run(commands)
            out("   “\(sentence)” → \(outcome) in \(Int(Date.now.timeIntervalSince(start) * 1000)) ms")
            try? await Task.sleep(for: .milliseconds(500))
        }
        func field() -> String { WritingField.focused()?.text ?? "(no text)" }
        func check(_ name: String, _ expected: String) {
            let got = field()
            let same = got.replacingOccurrences(of: "\u{A0}", with: " ").trimmingCharacters(in: .newlines) == expected.trimmingCharacters(in: .newlines)
            out("\(same ? "OK  " : "FAIL") \(name): \(got)" + (same ? "" : " — expected: \(expected)"))
        }
        func empty() async {
            _ = await runner.input.press(KeyPress(key: "a", modifiers: [.command]))
            _ = await runner.input.press(KeyPress(key: "delete"))
            try? await Task.sleep(for: .milliseconds(200))
        }
        func round(_ place: String) async {
            let link = "https://example.com/rapport?id=42"
            let focused = WritingField.focused()
            out("== \(place): front \(runner.frontApp()?.localizedName ?? "-"), text field \(String(describing: focused?.isText)), text \(focused?.text ?? "nil"), selection \(String(describing: focused?.selection))")
            await empty()
            await copy(link)
            await runner.input.type("Kijk eens naar")
            await say("plak de link die ik gekopieerd heb")
            check("\(place) link", "Kijk eens naar \(link)")
            await say("wis dat")
            check("\(place) wis dat", "Kijk eens naar ")

            await empty()
            await copy("iets anders")
            await say("plak de link")
            check("\(place) link from the history", link)

            await empty()
            await copy("Zie \(link), daar staat het.")
            await say("plak de link")
            check("\(place) link out of a text", link)

            await empty()
            await copy(link)
            _ = await runner.dictate(DictationScript.pieces("Vat deze pagina samen. Plak de link. Nieuwe regel. Maak er vijf punten van."))
            try? await Task.sleep(for: .milliseconds(500))
            check("\(place) dictation with orders", "Vat deze pagina samen. \(link)\nMaak er vijf punten van.")

            await empty()
            await runner.input.type("Een zin. Nog een zin. En dit kan weg.")
            await say("wis de laatste zin")
            check("\(place) last sentence", "Een zin. Nog een zin. ")
            await say("verwijder het laatste woord")
            check("\(place) last word", "Een zin. Nog een ")
            await say("nieuwe regel")
            await say("punt")
            check("\(place) new line", "Een zin. Nog een \n.")
            await say("ga naar het begin en plak de link")
            check("\(place) to the start", "\(link)Een zin. Nog een \n.")

            await empty()
            await runner.input.type("Hallo wereld")
            await say("selecteer het laatste woord")
            await say("zet dit tussen aanhalingstekens")
            check("\(place) quotes", "Hallo “wereld”")
            await say("kopieer alles")
            out("\(NSPasteboard.general.string(forType: .string) == "Hallo “wereld”" ? "OK  " : "FAIL") \(place) copy everything: \(NSPasteboard.general.string(forType: .string) ?? "-")")

            await empty()
            await copy(link)
            await say("Schrijf een prompt die de link die ik gekopieerd heb samenvat")
            check("\(place) written with the link", "Vat deze pagina samen in vijf punten.\n\n\(link)")
            out("\(NSPasteboard.general.string(forType: .string) == link ? "OK  " : "FAIL") \(place) clipboard kept: \(NSPasteboard.general.string(forType: .string) ?? "-")")
            await say("maak dit korter")
            check("\(place) whole field changed", "Korter.")
            await say("wis alles")
            check("\(place) everything gone", "")
        }

        for app in CommandLine.arguments.drop(while: { $0 != "--try-writing" }).dropFirst() {
            let arguments = app == "TextEdit" ? ["-a", "TextEdit", "/tmp/probe.txt"] : ["-a", app, "http://127.0.0.1:8123/chat.html"]
            let open = Process()
            open.executableURL = URL(filePath: "/usr/bin/open")
            open.arguments = arguments
            try? open.run()
            try? await Task.sleep(for: .seconds(app == "TextEdit" ? 4 : 9))
            for turn in 0..<20 where runner.frontApp()?.localizedName != app || (app == "TextEdit" && WritingField.focused() == nil) {
                if runner.frontApp()?.localizedName == app, app == "TextEdit" {
                    _ = await runner.input.press(KeyPress(key: "n", modifiers: [.command]))
                } else {
                    NSWorkspace.shared.runningApplications.first { $0.localizedName == app }?.activate()
                }
                if turn % 5 == 0 { out("   waiting for \(app), front \(runner.frontApp()?.localizedName ?? "-")") }
                try? await Task.sleep(for: .seconds(3))
            }
            if app != "TextEdit" {
                for name in ["Bericht", "Opsteller"] {
                    await say("klik op het veld \(name)")
                    await round("\(app) \(name)")
                    await runner.input.type("Dit moet weg")
                    let before = title(of: runner.frontApp())
                    await say("nieuwe regel")
                    out("\(title(of: runner.frontApp()) == before ? "OK  " : "FAIL") \(app) \(name) a new line doesn't send: \(title(of: runner.frontApp()))")
                    await say("verstuur het")
                    try? await Task.sleep(for: .milliseconds(500))
                    out("\(title(of: runner.frontApp()) != before ? "OK  " : "FAIL") \(app) \(name) sent: \(title(of: runner.frontApp()))")
                }
                await say("kopieer de link van deze pagina")
                out("   clipboard: \(NSPasteboard.general.string(forType: .string) ?? "-")")
            } else {
                await round(app)
            }
        }
        out("done")
        exit(0)
    }

    private static func title(of app: NSRunningApplication?) -> String {
        guard let app else { return "-" }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        guard let window = AX.element(AX.attribute(root, kAXFocusedWindowAttribute)) else { return "-" }
        return AX.string(window, kAXTitleAttribute) ?? "-"
    }

    private static func picture(_ name: String) {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "/tmp/\(name).png"]
        try? process.run()
        process.waitUntilExit()
    }

    private static func open(_ arguments: [String]) async {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/open")
        process.arguments = arguments
        try? process.run()
        try? await Task.sleep(for: .seconds(6))
    }

    /// What is new in 0.15.0.
    private static func runNew(_ model: AppModel) async {
        try? await Task.sleep(for: .seconds(3))
        guard let pilot = model.registry.modules.compactMap({ $0 as? PilotModule }).first else { return out("no pilot") }
        pilot.settings.thinker = .llama("ggml-org/Qwen3.5-4B-GGUF:Q4_K_M")
        pilot.settings.askFirst = false
        let runner = PilotRunner(context: model.context, settings: pilot.settings, reasoner: LocalReasoner(), live: PilotLive())
        func front() -> String { runner.frontApp()?.localizedName ?? "-" }
        func wait(_ seconds: Int, until isSo: () -> Bool) async { for _ in 0..<(seconds * 4) where !isSo() { try? await Task.sleep(for: .milliseconds(250)) } }
        func result(_ isGood: Bool, _ name: String, _ detail: String) { out("\(isGood ? "OK  " : "FAIL") \(name): \(detail)") }

        await open(["-a", "TextEdit", "/tmp/probe.txt"])
        for _ in 0..<5 where WritingField.focused() == nil { _ = await runner.input.press(KeyPress(key: "n", modifiers: [.command])); try? await Task.sleep(for: .seconds(2)) }
        out("text field in \(front()): \(WritingField.focused() != nil)")
        // Your own words, put right where they stand.
        _ = await runner.dictate(DictationScript.pieces("Ik werk bij de lojte aan dit rapport."))
        try? await Task.sleep(for: .milliseconds(400))
        await runner.correct("de lojte", to: "Deloitte")
        try? await Task.sleep(for: .milliseconds(300))
        let text = WritingField.focused()?.text ?? "-"
        result(text.hasPrefix("Ik werk bij Deloitte aan dit rapport"), "word put right", text)
        // The words below the cursor.
        let caret = AX.caretRect()
        result(caret != nil, "caret", String(describing: caret))
        if let caret, let main = NSScreen.screens.first?.frame.height {
            runner.overlay.show(draft: PilotOverlay.Draft(caret: CGRect(x: caret.minX, y: main - caret.maxY, width: caret.width, height: caret.height), text: "En dit zijn de woorden terwijl je ze zegt, ook als het er wat meer worden dan op een regel passen"))
            try? await Task.sleep(for: .milliseconds(600))
            picture("draft")
            runner.overlay.show(draft: nil)
        }

        await open(["-a", "Safari", "http://127.0.0.1:8123/chat.html"])
        await wait(30) { front() == "Safari" }
        // A task behind the window you are in.
        let request = TaskRequest(sentence: "Typ hallo van achteren in TextEdit op de achtergrond")
        out("in the background: \(request.isInBackground), “\(request.text)”")
        var wasElsewhere = false
        pilot.submit("Typ hallo van achteren in TextEdit op de achtergrond", mode: .act)
        for _ in 0..<120 {
            try? await Task.sleep(for: .milliseconds(250))
            if front() != "Safari" { wasElsewhere = true }
            if !pilot.live.isRunning, pilot.live.queue.isEmpty, pilot.store.entries.first?.spoken.contains("achteren") == true { break }
        }
        out("result: \(pilot.store.entries.first?.result ?? "-"), steps \(pilot.store.entries.first?.steps?.map(\.text) ?? [])")
        result(!wasElsewhere, "stayed in Safari", front())
        if let edit = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == "TextEdit" }) {
            let reading = await ScreenReader.read(ScreenReader.Target(edit), budget: 2, limit: 4000)
            let value = reading.snapshot.elements.first { $0.kind == .field }?.value ?? "-"
            result(value.contains("hallo van achteren") && value.contains("Deloitte"), "typed from behind", value)
        }
        // What is under a point.
        if let safari = runner.frontApp() {
            let reading = await ScreenReader.read(ScreenReader.Target(safari), budget: 2, limit: 4000)
            if let button = reading.snapshot.elements.first(where: { $0.label == "Tel" }) {
                let thing = ScreenReader.thing(at: CGPoint(x: button.frame.midX, y: button.frame.midY))
                result(thing?.label == "Tel", "thing under a point", "\(thing?.label ?? "-") \(thing?.kind.rawValue ?? "-")")
            } else { out("FAIL no Tel button") }
        }
        // The field to type in, from any app.
        let quick = QuickAskController(module: pilot)
        quick.toggle()
        try? await Task.sleep(for: .seconds(1))
        result(front() == "Safari", "quick field leaves the app in front", front())
        await runner.input.type("open TextEdit")
        try? await Task.sleep(for: .milliseconds(500))
        picture("quick")
        _ = await runner.input.press(KeyPress(key: "return"))
        await wait(10) { front() == "TextEdit" }
        result(front() == "TextEdit", "typed in the quick field", front())
        // A task that goes wrong.
        pilot.submit("Doe de mislukking in dit venster", mode: .act)
        await wait(20) { pilot.live.failure != nil }
        result(pilot.live.failure != nil, "a failure to look at", pilot.live.failure?.reason ?? "-")
        out("done")
        exit(0)
    }
}
