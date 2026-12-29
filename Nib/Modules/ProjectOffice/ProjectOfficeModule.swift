import AppKit
import SwiftUI

/// Project Office in Nib: turn its background server on and off, and see what needs you
/// (approvals, running workflows) while doing other work. Managing projects stays in the
/// browser.
@MainActor
@Observable
final class ProjectOfficeModule: AssistantModule {
    let id = "projectOffice"
    let title = "Project Office"
    let systemImage = "briefcase"

    static let startAtLaunchKey = "projectOffice.startAtLaunch"

    enum ServerState: Equatable {
        case notFound(String)
        case off
        case starting
        case stopping
        case running
    }

    private(set) var service: ProjectOfficeService?
    private(set) var state: ServerState = .off
    private(set) var overview: ProjectOfficeOverview?
    var lastError: String?
    /// Waiting steps a decision is being sent for.
    private(set) var deciding: Set<String> = []
    /// True while the section is on screen: poll faster.
    var isVisible = false {
        didSet { if isVisible && !oldValue { Task { await refresh() } } }
    }

    var startAtLaunch: Bool {
        didSet { UserDefaults.standard.set(startAtLaunch, forKey: Self.startAtLaunchKey) }
    }

    @ObservationIgnored private var events: EventBus?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var subscription: EventSubscription?
    @ObservationIgnored private var tracker = ProjectOfficeTracker()
    @ObservationIgnored private var wasWorking = false
    @ObservationIgnored private var actionsRunning = 0

    init() {
        startAtLaunch = UserDefaults.standard.bool(forKey: Self.startAtLaunchKey)
    }

    var baseURL: URL? { overview?.url ?? service?.url }
    var isRunning: Bool { state == .running }
    var hasActiveRun: Bool { overview?.projects.contains(where: \.isActive) ?? false }

    func start(context: ModuleContext) {
        events = context.events
        subscription = context.events.subscribe { [weak self] event in
            if case .asked(let request, let reply) = event { self?.answer(request, reply) }
        }
        loop = Task { [weak self] in
            await self?.refresh()
            if let self, self.startAtLaunch, self.state == .off { await self.startServer() }
            while !Task.isCancelled {
                let fast = (self?.isVisible ?? false) || (self?.actionsRunning ?? 0) > 0
                try? await Task.sleep(for: .seconds(fast ? 3 : 12), tolerance: .seconds(1))
                await self?.refresh()
            }
        }
    }

    /// Leaves the server running: it's Project Office's own background service.
    func stop() {
        loop?.cancel()
        loop = nil
        subscription?.cancel()
        subscription = nil
        if wasWorking {
            wasWorking = false
            events?.post(.activityChanged(source: "projectOffice", active: false))
        }
    }

    // MARK: Polling

    func refresh() async {
        switch ProjectOfficeService.read() {
        case .missing:
            service = nil
            setState(.notFound("Open the Project Office app once, so Nib can find it."))
            return
        case .damaged:
            service = nil
            setState(.notFound("Project Office's service.json can't be read. Open the Project Office app once to write it again."))
            return
        case .found(let found):
            if found != service { service = found }
        }
        guard let service else { return }
        guard await ProjectOfficeClient.isHealthy(service.url) else {
            if state != .starting && state != .stopping { setState(.off) }
            if overview != nil { overview = nil }
            updateActivity()
            return
        }
        if state != .stopping { setState(.running) }
        do {
            let fresh = try await ProjectOfficeClient.overview(service.url)
            if fresh != overview { overview = fresh }
            let origin = NoticeOrigin(name: "Project Office", place: .page(service.url))
            for notice in tracker.update(with: fresh) {
                switch notice {
                case .waiting(let title, let detail): events?.post(.needsAttention(title: title, detail: detail, notice: Notice(origin: origin)))
                case .finished(let title, let detail): events?.post(.taskFinished(title: title, detail: detail, notice: Notice(origin: origin)))
                }
            }
        } catch {
            lastError = error.localizedDescription
        }
        updateActivity()
    }

    private func setState(_ new: ServerState) {
        if state != new { state = new }
    }

    private func updateActivity() {
        let working = overview.flatMap { ProjectOfficeNotch.working(in: $0) } != nil
        guard working != wasWorking else { return }
        wasWorking = working
        events?.post(.activityChanged(source: "projectOffice", active: working))
    }

    // MARK: Server

    func startServer() async {
        guard let service else { return }
        actionsRunning += 1
        defer { actionsRunning -= 1 }
        setState(.starting)
        let result = await ProjectOfficeClient.run("start", service: service)
        lastError = result.error
        setState(result.running ? .running : .off)
        await refresh()
    }

    func stopServer() async {
        guard let service else { return }
        actionsRunning += 1
        defer { actionsRunning -= 1 }
        setState(.stopping)
        let result = await ProjectOfficeClient.run("stop", service: service)
        lastError = result.error
        setState(.off)
        await refresh()
    }

    func openInBrowser(_ url: URL? = nil) {
        guard let target = url ?? baseURL else { return }
        NSWorkspace.shared.open(target)
        NotificationCenter.default.post(name: .nibClosePanel, object: nil)
    }

    func showLog() {
        guard let log = service?.log else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: log)])
    }

    // MARK: Approvals

    /// Asked in Pilot. A decision always waits for a yes that names it.
    private func answer(_ request: NibRequest, _ reply: NibReply) {
        guard request.section == "Project Office" else { return }
        guard isRunning, let waiting = overview?.waiting else { return reply.answer("Project Office draait niet.", "Project Office isn't running.", isGood: false) }
        func name(_ item: ProjectOfficeWaiting) -> String { "\(item.projectName): \(item.title)" }
        switch request {
        case .decisions:
            guard !waiting.isEmpty else { return reply.answer("Er wacht niets op een besluit.", "Nothing is waiting for a decision.") }
            reply.answer(waiting.prefix(6).map { name($0) + ($0.note.map { ". \($0.prefix(160))" } ?? "") }.joined(separator: "\n") + (waiting.count > 6 ? "\n… +\(waiting.count - 6)" : ""))
        case .decide(let approve, let words):
            let found = waiting.filter { NibRequest.names(words, $0.projectName, $0.title, $0.note) }
            guard let item = found.first else { return reply.answer("Zo'n besluit wacht er niet.", "There is no decision like that waiting.", isGood: false) }
            guard found.count == 1 else { return reply.answer("Er wachten er meer. Welke? " + found.prefix(4).map(name).joined(separator: "; "), "There is more than one. Which? " + found.prefix(4).map(name).joined(separator: "; "), isGood: false) }
            let isDutch = reply.isDutch
            reply.ask(isDutch ? "\(approve ? "Goedkeuren" : "Afwijzen"): “\(name(item))”?" : "\(approve ? "Approve" : "Reject") “\(name(item))”?") { [weak self] in
                guard let self else { return (isDutch ? "Niet gedaan" : "Not done", false) }
                await self.decide(item, approved: approve)
                if let error = self.lastError { return (error, false) }
                return (isDutch ? "\(approve ? "Goedgekeurd" : "Afgewezen"): \(name(item))" : "\(approve ? "Approved" : "Rejected"): \(name(item))", true)
            }
        default: break
        }
    }

    func decide(_ waiting: ProjectOfficeWaiting, approved: Bool, note: String = "") async {
        guard let base = baseURL, !deciding.contains(waiting.id) else { return }
        deciding.insert(waiting.id)
        actionsRunning += 1
        defer {
            deciding.remove(waiting.id)
            actionsRunning -= 1
        }
        do {
            try await ProjectOfficeClient.decide(waiting, approved: approved, note: note, base: base)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
        await refresh()
    }

    // MARK: Library

    func search(_ query: String) async throws -> [ProjectOfficeCapability] {
        guard let base = baseURL else { return [] }
        return try await ProjectOfficeClient.search(query, base: base)
    }

    var favoriteIDs: Set<String> { Set(overview?.favorites.map(\.id) ?? []) }

    func setFavorite(_ capability: ProjectOfficeCapability, on: Bool) async {
        guard let base = baseURL else { return }
        do {
            _ = try await ProjectOfficeClient.setFavorite(capability.id, on: on, base: base)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
        await refresh()
    }

    /// Copies the item's full text, ready to paste into any AI chat.
    func copyText(_ capability: ProjectOfficeCapability) async -> Bool {
        guard let base = baseURL, let textUrl = capability.textUrl else {
            lastError = "\(capability.name) has no text to copy."
            return false
        }
        do {
            let text = try await ProjectOfficeClient.text(textUrl, base: base)
            copy(text)
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: AssistantModule

    var panelView: AnyView { AnyView(ProjectOfficeView(module: self)) }
    var settingsView: AnyView { AnyView(ProjectOfficeSettingsView(module: self)) }

    var notchStatus: [NotchStatus] {
        guard isRunning, let status = ProjectOfficeNotch.status(for: overview) else { return [] }
        return [status]
    }
}
