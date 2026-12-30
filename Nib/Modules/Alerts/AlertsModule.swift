import AppKit
import SwiftUI
import UserNotifications

/// Something that finished or needs you.
struct NibAlert: Identifiable, Equatable {
    enum Kind: String { case done, attention }

    let id = UUID()
    var date = Date.now
    var source: String
    var kind: Kind
    var title: String
    var detail: String?
    var seen = false
    /// The app it came from, when Nib knows it.
    var origin: NoticeOrigin?

    var sourceName: String {
        switch source {
        case "claude": "Claude Code"
        case "codex": "Codex"
        case "groundup": "GroundUp"
        default: source
        }
    }
}

/// Tells you when Claude Code, Codex, a script or a process you watch finishes or needs
/// you: a line under the notch, a dot until you look, and optionally a macOS notification.
/// Coming by is enough: alerts that were there while Nib was open are gone when it closes.
@MainActor
@Observable
final class AlertsModule: AssistantModule {
    let id = "alerts"
    let title = "Alerts"
    let systemImage = "bell"

    static let notifyDoneKey = "alerts.systemNotificationForDone"
    static let notifyAttentionKey = "alerts.systemNotificationForAttention"
    static let maxAlerts = 40
    static let webAppsKey = "alerts.webApps"

    private(set) var alerts: [NibAlert] = []
    private(set) var watched: [ProcessList.Entry] = []
    private(set) var claudeState: HookInstaller.State = .notInstalled
    private(set) var codexState: HookInstaller.State = .notInstalled
    var lastError: String?
    /// Web apps whose AI work Nib follows (Solaria, Figma Make, ...).
    var webApps: [WatchedWebApp] {
        didSet {
            if let data = try? JSONEncoder().encode(webApps) { UserDefaults.standard.set(data, forKey: Self.webAppsKey) }
        }
    }

    /// One app of the list, by who it is and not by its place. After it was removed, reading
    /// gives what it last was and writing does nothing.
    func binding(for app: WatchedWebApp) -> Binding<WatchedWebApp> {
        Binding(get: { [weak self] in self?.webApps.first { $0.id == app.id } ?? app },
                set: { [weak self] new in
                    guard let self, let index = webApps.firstIndex(where: { $0.id == app.id }), webApps[index] != new else { return }
                    webApps[index] = new
                })
    }

    func remove(webApp id: UUID) {
        webApps.removeAll { $0.id == id }
    }

    var notifyDone: Bool {
        didSet { UserDefaults.standard.set(notifyDone, forKey: Self.notifyDoneKey) }
    }
    var notifyAttention: Bool {
        didSet { UserDefaults.standard.set(notifyAttention, forKey: Self.notifyAttentionKey) }
    }

    @ObservationIgnored private var context: ModuleContext?
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var subscription: EventSubscription?
    @ObservationIgnored private let bannerResponder = AlertBannerResponder()
    /// The app each watched process runs in, looked up while it's still there.
    @ObservationIgnored private var hosts: [Int32: NoticeOrigin] = [:]
    @ObservationIgnored private var sources: [Int32: DispatchSourceProcess] = [:]
    @ObservationIgnored private var webLoop: Task<Void, Never>?
    @ObservationIgnored private var trackers: [String: ActivityTracker] = [:]
    /// Alerts that were waiting when you opened Nib.
    @ObservationIgnored private var visited: Set<UUID> = []

    init() {
        let defaults = UserDefaults.standard
        notifyDone = defaults.object(forKey: Self.notifyDoneKey) as? Bool ?? false
        notifyAttention = defaults.object(forKey: Self.notifyAttentionKey) as? Bool ?? true
        webApps = defaults.data(forKey: Self.webAppsKey)
            .flatMap { try? JSONDecoder().decode([WatchedWebApp].self, from: $0) } ?? WatchedWebApp.defaults
    }

    func start(context: ModuleContext) {
        self.context = context
        refreshHookStates()
        observer = DistributedNotificationCenter.default().addObserver(
            forName: NibMessage.notificationName, object: nil, queue: .main
        ) { [weak self] notification in
            let info = notification.userInfo as? [String: String] ?? [:]
            MainActor.assumeIsolated { self?.receive(info) }
        }
        subscription = context.events.subscribe { [weak self] event in
            switch event {
            case .noticeRemoved(let id): self?.remove(id)
            case .noticeOpened(let id): self?.markSeen(id)
            case .panelShown(true): self?.visitStarted()
            case .panelShown(false): self?.visitEnded()
            case .asked(let request, let reply): self?.answer(request, reply)
            default: break
            }
        }
        bannerResponder.install { [weak self] id, choice in
            switch choice {
            case .open: self?.open(id)
            case .remove: self?.remove(id)
            }
        }
        webLoop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.checkWebApps()
                try? await Task.sleep(for: .seconds(3), tolerance: .milliseconds(500))
            }
        }
    }

    func stop() {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
        subscription?.cancel()
        subscription = nil
        for pid in Array(sources.keys) { unwatch(pid: pid) }
        webLoop?.cancel()
        webLoop = nil
        context = nil
    }

    /// Watching a process only works while the module runs.
    var isBusy: Bool { !watched.isEmpty }

    // MARK: Alerts

    var unseenCount: Int { alerts.filter { !$0.seen }.count }

    private func receive(_ info: [String: String]) {
        let kind = NibAlert.Kind(rawValue: info[NibMessage.Key.event] ?? "") ?? .done
        let source = info[NibMessage.Key.source] ?? "script"
        post(NibAlert(source: source, kind: kind,
                      title: info[NibMessage.Key.title] ?? "Done", detail: info[NibMessage.Key.detail],
                      origin: NoticeOrigin.forMessage(source: source, bundleID: info[NibMessage.Key.app])))
    }

    func post(_ alert: NibAlert) {
        alerts.insert(alert, at: 0)
        if alerts.count > Self.maxAlerts { alerts.removeLast(alerts.count - Self.maxAlerts) }
        let notice = Notice(id: alert.id, origin: alert.origin, source: alert.sourceName)
        switch alert.kind {
        case .attention: context?.events.post(.needsAttention(title: alert.title, detail: alert.detail, notice: notice))
        case .done: context?.events.post(.taskFinished(title: alert.title, detail: alert.detail, notice: notice))
        }
        let wantsBanner = alert.kind == .attention ? notifyAttention : notifyDone
        if wantsBanner { sendSystemNotification(alert) }
    }

    /// Asked in Pilot: what came in, or the app one came from.
    private func answer(_ request: NibRequest, _ reply: NibReply) {
        switch request {
        case .alerts:
            guard !alerts.isEmpty else { return reply.answer("Geen meldingen.", "No alerts.") }
            let lines = alerts.prefix(6).map { "\($0.title)" + ($0.detail.map { ": \($0)" } ?? "") + ", " + $0.date.formatted(.relative(presentation: .named)) }
            reply.answer(lines.joined(separator: "\n") + (alerts.count > 6 ? "\n… +\(alerts.count - 6)" : ""))
            markAllSeen()
        case .openAlert(let words):
            let found = alerts.filter { NibRequest.names(words, $0.sourceName, $0.title, $0.detail, $0.origin?.name) }
            guard let alert = found.first(where: { $0.kind == .attention }) ?? found.first else { return reply.answer("Er is geen melding" + (words.isEmpty ? "" : " over “\(words.joined(separator: " "))”"), "There is no alert" + (words.isEmpty ? "" : " about “\(words.joined(separator: " "))”"), isGood: false) }
            guard let origin = alert.origin else { return reply.answer("\(alert.title). Nib weet niet uit welke app dit komt.", "\(alert.title). Nib doesn't know which app this is from.", isGood: false) }
            open(alert.id)
            reply.answer("\(origin.name) geopend", "Opened \(origin.name)")
        default: break
        }
    }

    private func visitStarted() { visited.formUnion(alerts.map(\.id)) }

    /// Clears what you came by for. An alert that arrived during the visit keeps its dot,
    /// unless you had the Alerts section open.
    private func visitEnded() {
        let gone = alerts.filter { $0.seen || visited.contains($0.id) }.map(\.id)
        visited.removeAll()
        guard !gone.isEmpty else { return }
        alerts.removeAll { gone.contains($0.id) }
        AlertBannerResponder.withdraw(gone)
    }

    func markAllSeen() {
        guard alerts.contains(where: { !$0.seen }) else { return }
        for index in alerts.indices { alerts[index].seen = true }
    }

    func clear() {
        let ids = alerts.map(\.id)
        alerts.removeAll()
        AlertBannerResponder.withdraw(ids)
    }

    /// Removes one alert, here and in macOS's Notification Centre.
    func remove(_ id: UUID) {
        alerts.removeAll { $0.id == id }
        AlertBannerResponder.withdraw([id])
    }

    /// Opens the app the alert came from.
    func open(_ id: UUID) {
        guard let alert = alerts.first(where: { $0.id == id }) else { return }
        markSeen(id)
        guard let origin = alert.origin else { return }
        origin.open()
        NotificationCenter.default.post(name: .nibClosePanel, object: nil)
    }

    private func markSeen(_ id: UUID) {
        guard let index = alerts.firstIndex(where: { $0.id == id }) else { return }
        alerts[index].seen = true
        AlertBannerResponder.withdraw([id])
    }

    private func sendSystemNotification(_ alert: NibAlert) {
        guard PermissionService.canUseNotifications, context?.permissions.notificationsAllowed == true else { return }
        let content = UNMutableNotificationContent()
        content.title = alert.title
        if let detail = alert.detail { content.body = detail }
        content.sound = alert.kind == .attention ? .default : nil
        content.categoryIdentifier = AlertBannerResponder.category(canOpen: alert.origin != nil)
        let request = UNNotificationRequest(identifier: alert.id.uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }

    // MARK: Watching processes

    func watch(_ process: ProcessList.Entry) {
        guard sources[process.pid] == nil else { return }
        let source = DispatchSource.makeProcessSource(identifier: process.pid, eventMask: .exit, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.processExited(process) }
        }
        source.resume()
        sources[process.pid] = source
        watched.append(process)
        hosts[process.pid] = ProcessList.hostApp(of: process.pid).map(NoticeOrigin.app(at:))
        context?.events.post(.activityChanged(source: "process.\(process.pid)", active: true))
        // It may have ended between listing and watching.
        if kill(process.pid, 0) != 0, errno == ESRCH { processExited(process) }
    }

    func unwatch(pid: Int32) {
        sources.removeValue(forKey: pid)?.cancel()
        watched.removeAll { $0.pid == pid }
        hosts.removeValue(forKey: pid)
        context?.events.post(.activityChanged(source: "process.\(pid)", active: false))
    }

    private func processExited(_ process: ProcessList.Entry) {
        guard sources[process.pid] != nil else { return }
        let origin = hosts[process.pid]
        unwatch(pid: process.pid)
        post(NibAlert(source: "process", kind: .done, title: "\(process.name) has finished", detail: nil, origin: origin))
    }

    // MARK: Web apps

    /// Reads the matching browser windows off the main thread and posts an alert when the
    /// whole run is over. Nothing shows while it works.
    private func checkWebApps() async {
        let apps = webApps.filter(\.isOn)
        guard !apps.isEmpty, AXIsProcessTrusted() else { return }
        let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let targets = NSWorkspace.shared.runningApplications.compactMap { app -> WebPageReader.Target? in
            let name = app.localizedName ?? ""
            let isBrowser = app.bundleIdentifier.map(WebPageReader.browserIDs.contains) ?? false
            let named = apps.contains { watched in watched.terms.contains { name.lowercased().contains($0) } }
            guard isBrowser || named, app.processIdentifier != getpid() else { return nil }
            return WebPageReader.Target(pid: app.processIdentifier, name: name,
                                        isFrontmost: app.processIdentifier == frontmost)
        }
        guard !targets.isEmpty else { return }
        let pages = await Self.read(targets, apps)

        // One fingerprint per web app and browser.
        var seen: [String: (app: WatchedWebApp, fingerprint: Int, showsStop: Bool, focused: Bool, pid: pid_t, title: String)] = [:]
        for (app, page) in pages {
            let key = "\(app.id)-\(page.pid)"
            let previous = seen[key]
            seen[key] = (app, (previous?.fingerprint ?? 0) ^ page.fingerprint, (previous?.showsStop ?? false) || page.showsStop,
                         (previous?.focused ?? false) || page.isFocused, page.pid, page.title)
        }
        let now = Date.now
        let handsOn = IdleMonitor.secondsSinceLastAction() < 5
        for (key, entry) in seen {
            var tracker = trackers[key] ?? ActivityTracker()
            let event = tracker.observe(entry.fingerprint, showsStop: entry.showsStop,
                                        byPerson: entry.focused && handsOn, at: now)
            trackers[key] = tracker
            guard case .finished(let seconds) = event else { continue }
            // You are looking at it: no need to tell you. A window left in front while you
            // are away from the Mac doesn't count as looking.
            if entry.focused, IdleMonitor.secondsSinceLastInput() < 60 { continue }
            post(NibAlert(source: entry.app.name, kind: .done, title: "\(entry.app.name) is done",
                          detail: seconds >= 5 ? "Worked \(Self.duration(seconds))" : nil,
                          origin: Self.browser(pid: entry.pid, title: entry.title)))
        }
        // Another tab in front hides the page, so a run is kept for when it comes back.
        trackers = trackers.filter { !$0.value.isForgotten(at: now) }
    }

    private static func browser(pid: pid_t, title: String) -> NoticeOrigin? {
        guard let app = NSRunningApplication(processIdentifier: pid), let url = app.bundleURL else { return nil }
        return NoticeOrigin(name: app.localizedName ?? url.deletingPathExtension().lastPathComponent,
                            place: .window(app: url, pid: pid, title: title))
    }

    @concurrent
    private nonisolated static func read(_ targets: [WebPageReader.Target], _ apps: [WatchedWebApp]) async -> [(WatchedWebApp, WebPageReader.Page)] {
        WebPageReader.pages(in: targets, matching: apps)
    }

    nonisolated static func duration(_ seconds: Int) -> String {
        seconds < 60 ? "\(seconds) s" : "\(seconds / 60) min \(seconds % 60) s"
    }

    // MARK: Claude Code and Codex

    func refreshHookStates() {
        claudeState = HookInstaller.claudeState()
        codexState = HookInstaller.codexState()
    }

    func perform(_ action: () throws -> Void) {
        do {
            try action()
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
        refreshHookStates()
    }

    // MARK: AssistantModule

    var panelView: AnyView { AnyView(AlertsView(module: self)) }
    var settingsView: AnyView { AnyView(AlertsSettingsView(module: self)) }

    var notchStatus: [NotchStatus] {
        var items: [NotchStatus] = []
        if !watched.isEmpty {
            let names = watched.map(\.name).joined(separator: ", ")
            items.append(NotchStatus(id: "alerts.watching", tone: .busy, label: "Watching \(names)",
                                     pulses: true, moduleID: id))
        }
        let unseen = alerts.filter { !$0.seen }
        if let attention = unseen.first(where: { $0.kind == .attention }) {
            items.append(NotchStatus(id: "alerts.attention", tone: .attention, label: attention.title,
                                     pulses: true, moduleID: id))
        } else if let done = unseen.first {
            items.append(NotchStatus(id: "alerts.done", tone: .good, label: done.title, moduleID: id))
        }
        return items
    }
}
