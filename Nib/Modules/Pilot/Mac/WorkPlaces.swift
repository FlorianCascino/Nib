import AppKit

/// Word, PowerPoint, Excel and Figma as places to work in: opens them and gives the hands
/// that fit.
@MainActor
final class WorkPlaces {
    let figma = FigmaBridge()
    private var quits: Any?

    /// What Nib did last in a document, to take it back.
    struct Trace {
        var app: WorkApp
        /// How many steps ⌘Z needs in Word and PowerPoint at least, and what was in the
        /// document before the first.
        var steps: Int
        var before: String?
        /// Excel forgets what others did: the sheets as they were.
        var sheets: [String] = []
        var date = Date.now
    }
    var trace: Trace?

    init() {
        quits = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                if id == WorkApp.figma.bundleID { self?.figma.close() }
                if let app = WorkApp(bundleID: id), self?.trace?.app == app { self?.trace = nil }
            }
        }
    }

    static func running(_ app: WorkApp) -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier?.lowercased() == app.bundleID.lowercased() }
    }

    static func isInstalled(_ app: WorkApp) -> Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) != nil }

    /// Brings the app to the front, or starts it and waits until it is ready.
    private func open(_ app: WorkApp, _ paste: PasteService) async throws -> NSRunningApplication {
        if let running = Self.running(app) {
            running.unhide()
            if NSWorkspace.shared.frontmostApplication != running { await paste.activate(running) }
            return running
        }
        guard let place = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) else { throw OfficeScript.Problem(text: "\(app.name) isn’t on this Mac") }
        let started = try await NSWorkspace.shared.openApplication(at: place, configuration: NSWorkspace.OpenConfiguration())
        for _ in 0..<150 where !started.isFinishedLaunching { try? await Task.sleep(for: .milliseconds(200)) }
        // Its first window, and the sign-in behind it, take a moment more.
        try? await Task.sleep(for: .seconds(1.5))
        return started
    }

    /// Ready to read and change the document in front, or a new one.
    func hands(_ app: WorkApp, isNew: Bool, paste: PasteService, ask: @escaping (String) async -> Bool) async throws -> any WorkHands {
        let running = try await open(app, paste)
        guard app.isOffice else {
            try await figma.connect(running)
            try await figma.begin()
            return FigmaHands(figma, ask: ask)
        }
        let hands = OfficeHands(app, ask: ask)
        try await hands.begin(isNew: isNew)
        return hands
    }

    /// Remembers what was done, to take it back.
    func finish(_ hands: any WorkHands) async {
        if let hands = hands as? OfficeHands, let now = hands.trace { trace = now }
        if let hands = hands as? FigmaHands, let now = await hands.finish() { trace = now }
    }

    /// Takes back what Nib did last there. False when there is nothing to take back.
    func undo(_ press: () async -> Void) async throws -> Bool {
        guard let last = trace else { return false }
        trace = nil
        switch last.app {
        case .word, .powerpoint: try await OfficeScript.undo(last.app, steps: last.steps, to: last.before)
        case .excel:
            guard !last.sheets.isEmpty else { throw OfficeScript.Problem(text: "Excel doesn’t remember what Nib did, so this can’t be taken back") }
            for sheet in last.sheets.reversed() { try await OfficeScript.restore(sheet) }
        case .figma: await press()
        }
        return true
    }
}

/// The page in front in Figma or FigJam, through Nib's plugin.
@MainActor
final class FigmaHands: WorkHands {
    private let bridge: FigmaBridge
    private var hasChanged = false
    private let ask: (String) async -> Bool

    init(_ bridge: FigmaBridge, ask: @escaping (String) async -> Bool) {
        self.bridge = bridge
        self.ask = ask
    }

    func read() async throws -> WorkPage { try await bridge.read() }
    func perform(_ order: WorkOrder) async -> WorkReply {
        let reply = await bridge.perform([order]).first ?? .bad("Figma gave no answer")
        if reply.isGood, order.changes { hasChanged = true }
        return reply
    }

    func confirm(_ question: String) async -> Bool { await ask(question) }

    func finish() async -> WorkPlaces.Trace? {
        guard hasChanged else { return nil }
        await bridge.end()
        return WorkPlaces.Trace(app: .figma, steps: 1)
    }
}
