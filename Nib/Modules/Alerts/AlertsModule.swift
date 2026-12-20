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
}

/// Tells you when Claude Code, Codex, a script or a process you watch finishes or needs
/// you: a line under the notch, a dot until you look, and optionally a macOS notification.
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
    /// Names of the web apps working right now.
    private(set) var workingWebApps: [String] = []

    var notifyDone: Bool {
        didSet { UserDefaults.standard.set(notifyDone, forKey: Self.notifyDoneKey) }
    }
    var notifyAttention: Bool {
        didSet { UserDefaults.standard.set(notifyAttention, forKey: Self.notifyAttentionKey) }
    }

    @ObservationIgnored private var context: ModuleContext?
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var sources: [Int32: DispatchSourceProcess] = [:]
    @ObservationIgnored private var webLoop: Task<Void, Never>?
    @ObservationIgnored private var trackers: [String: ActivityTracker] = [:]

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
        for pid in Array(sources.keys) { unwatch(pid: pid) }
        webLoop?.cancel()
        webLoop = nil
        context = nil
    }

    // MARK: Alerts

    var unseenCount: Int { alerts.filter { !$0.seen }.count }

    private func receive(_ info: [String: String]) {
        let kind = NibAlert.Kind(rawValue: info[NibMessage.Key.event] ?? "") ?? .done
        post(NibAlert(source: info[NibMessage.Key.source] ?? "script", kind: kind,
                      title: info[NibMessage.Key.title] ?? "Done", detail: info[NibMessage.Key.detail]))
    }

    func post(_ alert: NibAlert) {
        alerts.insert(alert, at: 0)
        if alerts.count > Self.maxAlerts { alerts.removeLast(alerts.count - Self.maxAlerts) }
        switch alert.kind {
        case .attention: context?.events.post(.needsAttention(title: alert.title, detail: alert.detail))
        case .done: context?.events.post(.taskFinished(title: alert.title, detail: alert.detail))
        }
        let wantsBanner = alert.kind == .attention ? notifyAttention : notifyDone
        if wantsBanner { sendSystemNotification(alert) }
    }

    func markAllSeen() {
        guard alerts.contains(where: { !$0.seen }) else { return }
        for index in alerts.indices { alerts[index].seen = true }
    }

    func clear() {
        alerts.removeAll()
    }

    private func sendSystemNotification(_ alert: NibAlert) {
        guard PermissionService.canUseNotifications, context?.permissions.notificationsAllowed == true else { return }
        let content = UNMutableNotificationContent()
        content.title = alert.title
        if let detail = alert.detail { content.body = detail }
        content.sound = alert.kind == .attention ? .default : nil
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
        context?.events.post(.activityChanged(source: "process.\(process.pid)", active: true))
        // It may have ended between listing and watching.
        if kill(process.pid, 0) != 0, errno == ESRCH { processExited(process) }
    }

    func unwatch(pid: Int32) {
        sources.removeValue(forKey: pid)?.cancel()
        watched.removeAll { $0.pid == pid }
        context?.events.post(.activityChanged(source: "process.\(pid)", active: false))
    }

    private func processExited(_ process: ProcessList.Entry) {
        guard sources[process.pid] != nil else { return }
        unwatch(pid: process.pid)
        post(NibAlert(source: "process", kind: .done, title: "\(process.name) has finished", detail: nil))
    }

    // MARK: Web apps

    /// Reads the matching browser windows off the main thread and turns "text kept
    /// changing, then stood still" into an alert.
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
        var seen: [String: (app: WatchedWebApp, fingerprint: Int, focused: Bool)] = [:]
        for (app, page) in pages {
            let key = "\(app.id)-\(page.pid)"
            let previous = seen[key]
            seen[key] = (app, (previous?.fingerprint ?? 0) ^ page.fingerprint, (previous?.focused ?? false) || page.isFocused)
        }
        let now = Date.now
        for (key, entry) in seen {
            var tracker = trackers[key] ?? ActivityTracker()
            let event = tracker.observe(entry.fingerprint, at: now)
            trackers[key] = tracker
            switch event {
            case .started:
                if !workingWebApps.contains(entry.app.name) { workingWebApps.append(entry.app.name) }
            case .finished(let seconds):
                workingWebApps.removeAll { $0 == entry.app.name }
                // You were looking at it: no need to tell you.
                guard !entry.focused else { break }
                post(NibAlert(source: "web", kind: .done, title: "\(entry.app.name) is done",
                              detail: seconds >= 5 ? "Worked \(Self.duration(seconds))" : nil))
            case nil:
                break
            }
        }
        // Closed tabs and windows.
        for key in trackers.keys where seen[key] == nil {
            trackers.removeValue(forKey: key)
        }
        let live = Set(trackers.compactMap { key, tracker in
            tracker.isWorking ? seen[key]?.app.name : nil
        })
        workingWebApps.removeAll { !live.contains($0) }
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
        if !workingWebApps.isEmpty {
            items.append(NotchStatus(id: "alerts.web", tone: .busy,
                                     label: "\(workingWebApps.joined(separator: ", ")) working",
                                     pulses: true, moduleID: id, activity: .working))
        }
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
