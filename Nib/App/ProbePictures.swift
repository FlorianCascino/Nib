import AppKit
import SwiftUI

// TEMPORARY: pictures of the Pilot section with made-up content. Never on main.
@MainActor
enum ProbePictures {
    static func run(_ model: AppModel, _ notch: NotchController) async {
        func say(_ text: String) { FileHandle.standardOutput.write(Data((text + "\n").utf8)) }
        func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func picture(_ name: String, _ view: NSView?, crop: NSRect? = nil) {
            guard let view else { say("NOVIEW \(name)"); return }
            view.layoutSubtreeIfNeeded()
            let size = view.bounds.size
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
            rep.size = size
            view.cacheDisplay(in: view.bounds, to: rep)
            guard let data = rep.representation(using: .png, properties: [:]) else { return }
            say("PICTURE \(name) \(Int(size.width))x\(Int(size.height))")
            say(data.base64EncodedString(options: [.lineLength76Characters, .endLineWithLineFeed]))
            say("END \(name)")
        }
        func notchView() -> NSView? { NSApp.windows.first { $0 is NSPanel && $0.isVisible && $0.frame.width > 500 }?.contentView }
        guard let pilot = model.registry.module(withID: "pilot") as? PilotModule else { say("NOPILOT"); return }
        await wait(1500)
        let mode = ProcessInfo.processInfo.environment["NIB_PICTURES"] ?? ""
        if mode == "old" || mode == "new" {
            await webApps(model, old: mode == "old", say: say, wait: wait)
            say("SURVIVED \(mode)")
            exit(0)
        }
        if mode == "listen" { await listen(say: say, wait: wait); exit(0) }
        if mode == "numbers" { await numbers(pilot, say: say, wait: wait); exit(0) }
        pilot.settings.language = "nl-NL"
        func steps(_ texts: [String]) -> [StepRecord] { texts.map { StepRecord(text: $0, state: .done, duration: 1.4) } }
        notch.open(section: "pilot")
        await wait(1200)
        picture("empty", notchView())
        pilot.store.add(PilotEntry(date: .now.addingTimeInterval(-90_000), spoken: "Vat deze pagina samen", result: "De pagina beschrijft drie nieuwe functies van Figma Make: prototypes uit een schets, varianten naast elkaar en een gedeelde bibliotheek, met de prijs per plan.", tone: .good, steps: steps(["Read the page"]), duration: 9))
        pilot.store.add(PilotEntry(date: .now.addingTimeInterval(-3600), spoken: "Stuur Anna de offerte", result: "I can't find “Anna” in Outlook", tone: .attention))
        pilot.store.add(PilotEntry(date: .now.addingTimeInterval(-1800), spoken: "Laat de nummers staan", result: "De nummers blijven staan", tone: .good))
        pilot.store.add(PilotEntry(date: .now.addingTimeInterval(-600), spoken: "Exporteer deze handleiding als pdf", result: "De handleiding is geëxporteerd als PDF", tone: .good, steps: steps(["Opened the menu Bestand", "Chose “Exporteer als pdf”", "Pressed Bewaar"]), duration: 24, engine: "Holo4-27B"))
        await wait(600)
        picture("now", notchView())
        pilot.waiting.add(ScheduledCommand(date: .now.addingTimeInterval(7200), spoken: "Klik om half vier op het vinkje", commands: [.showNumbers], bundleID: nil, appName: "Teams"))
        if let when = WhenPhrase("Als Murmur klaar is, zet de actiepunten in Herinneringen") { pilot.waiting.add(WhenOrder(spoken: "Als Murmur klaar is, zet de actiepunten in Herinneringen", happening: when.happening, everyTime: when.everyTime, commands: [.task(when.task)])) }
        await wait(500)
        picture("waiting", notchView())
        pilot.live.begin(TaskRequest(text: "Zet de afspraak uit deze mail in mijn agenda"))
        for step in steps(["Read the mail from Jeroen", "Found Thursday 14:30, one hour", "Opened Calendar"]) { pilot.live.update(step) }
        pilot.live.phase = .thinking
        await wait(600)
        picture("running", notchView())
        pilot.live.question = .init(text: "Invite Jeroen too?", kind: .yesNo)
        await wait(500)
        picture("question", notchView())
        pilot.live.question = .init(text: "Which calendar?", kind: .open)
        await wait(500)
        picture("open", notchView())
        pilot.live.end()
        pilot.live.failure = .init(request: TaskRequest(text: "Stuur Anna de offerte"), reason: "I can't find “Anna” in Outlook", step: "Search for Anna", better: nil)
        await wait(500)
        picture("failure", notchView())
        pilot.live.failure = nil
        for page in [PilotPanelView.Page.history, .routines, .phrases] {
            let view = NSHostingView(rootView: PilotPanelView(module: pilot, page: page).nibAccent().frame(width: 640, height: 330).background(.black).environment(\.colorScheme, .dark))
            let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 640, height: 330), styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = view
            window.orderFrontRegardless()
            await wait(700)
            picture("\(page)", view)
            window.orderOut(nil)
        }
        say("PHASE before \(notch.phase)")
        notch.returnToScene()
        await wait(900)
        say("PHASE after \(notch.phase)")
        picture("scene", notchView())
        notch.close()
        let settings = NSHostingView(rootView: PilotSettingsView(module: pilot, settings: pilot.settings).frame(width: 640, height: 1900))
        let window = NSWindow(contentRect: NSRect(x: 50, y: 50, width: 640, height: 1900), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = settings
        window.orderFrontRegardless()
        await wait(1500)
        picture("settings", settings)
        say("ALLDONE")
        exit(0)
    }

    /// The real listener on a recording: German stands in for Dutch.
    private static func listen(say: @escaping (String) -> Void, wait: (Int) async -> Void) async {
        let german = Locale(identifier: "de_DE"), english = Locale(identifier: "en_US")
        for locale in [german, english] {
            do { try await SpeechListener.download(locale) } catch { say("DOWNLOAD \(error)") }
            say("LANGUAGE \(locale.identifier) \(await SpeechListener.state(of: locale))")
        }
        for handsFree in [false, true] {
            let listener = SpeechListener()
            listener.expects = .text
            let began = ContinuousClock.now
            do {
                try await listener.start(locale: german, second: english, hints: ["Homepage"], handsFree: handsFree, records: true) { update in
                    say("HEARD \(handsFree ? "handsfree" : "held") \(ContinuousClock.now - began) \(update.isPhraseDone ? "DONE" : "") \(update.text)")
                }
            } catch { say("START \(error)"); return }
            await wait(5000)
            if !handsFree { say("CUT \(await listener.cut())") }
            await wait(9000)
            say("FINISH \(await listener.finish())")
        }
        say("LISTENED")
    }

    /// Numbers that stay, on a real window.
    private static func numbers(_ pilot: PilotModule, say: (String) -> Void, wait: (Int) async -> Void) async {
        func shot(_ name: String) {
            let path = "/tmp/\(name).jpg", p = Process()
            p.executableURL = URL(filePath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-t", "jpg", path]
            try? p.run(); p.waitUntilExit()
            guard let image = NSImage(contentsOfFile: path), let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.5]) else { say("NOSHOT"); return }
            say("PICTURE \(name) screen"); say(data.base64EncodedString(options: [.lineLength76Characters, .endLineWithLineFeed])); say("END \(name)")
        }
        func open(_ path: String) { NSWorkspace.shared.open(URL(filePath: path)) }
        func state(_ name: String) {
            let marks = pilot.runner?.overlay.standing ?? []
            say("NUMBERS \(name) on \(pilot.runner?.numbers.isOn ?? false) count \(marks.count) \(marks.prefix(6).map { "\($0.number)" }.joined(separator: ",")) last \(pilot.store.entries.first?.spoken ?? "-") -> \(pilot.store.entries.first?.result ?? "-")")
        }
        say("TRUSTED \(AXIsProcessTrusted())")
        open("/Applications/Utilities")
        await wait(4000)
        pilot.submit("laat de nummers staan", mode: .act)
        await wait(4000); state("shown"); shot("n1")
        open("/System/Library")
        await wait(4000); state("other folder"); shot("n2")
        pilot.submit("nummer 3", mode: .act)
        await wait(3500); state("after a click"); shot("n3")
        pilot.submit("nummers weg", mode: .act)
        await wait(1500); state("gone")
        say("COUNTED")
    }

    /// Add a web app, type in its field and remove it while the field has the keyboard.
    private static func webApps(_ model: AppModel, old: Bool, say: (String) -> Void, wait: (Int) async -> Void) async {
        guard let alerts = model.registry.module(withID: "alerts") as? AlertsModule else { say("NOALERTS"); return }
        let view: NSView = old ? NSHostingView(rootView: OldWebApps(module: alerts)) : NSHostingView(rootView: AlertsSettingsView(module: alerts))
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 640, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        await wait(800)
        for round in 1...3 {
            let app = WatchedWebApp(name: "New app", match: "")
            alerts.webApps.append(app)
            await wait(600)
            func fields(_ v: NSView) -> [NSTextField] { (v as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? v.subviews.flatMap(fields) }
            let all = fields(view)
            say("ROUND \(round) fields \(all.count) apps \(alerts.webApps.count)")
            if let last = all.last {
                window.makeFirstResponder(last)
                await wait(200)
                (window.firstResponder as? NSText)?.insertText("example.com")
                await wait(300)
            }
            say("REMOVE \(round)")
            if old { NotificationCenter.default.post(name: Notification.Name("probe.remove"), object: nil) } else { alerts.remove(webApp: app.id) }
            await wait(800)
        }
    }
}

private struct OldWebApps: View {
    @Bindable var module: AlertsModule
    var body: some View {
        Form {
            Section("Web apps") {
                ForEach($module.webApps) { $app in
                    HStack {
                        Toggle(isOn: $app.isOn) {}.labelsHidden()
                        TextField("Name", text: $app.name).frame(width: 120)
                        TextField("Address or title contains", text: $app.match)
                        // The old button's closure, to the letter.
                        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("probe.remove"))) { _ in
                            if app.id == module.webApps.last?.id { module.webApps.removeAll { $0.id == app.id } }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
