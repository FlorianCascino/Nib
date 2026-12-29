import AppKit

/// Temporary: tries the writing orders on a real Mac, in real apps.
@MainActor
enum WritingProbe {
    static func start(_ model: AppModel) {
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
}
