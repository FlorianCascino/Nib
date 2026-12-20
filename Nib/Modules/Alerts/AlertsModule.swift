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

    private(set) var alerts: [NibAlert] = []
    private(set) var watched: [ProcessList.Entry] = []
    private(set) var claudeState: HookInstaller.State = .notInstalled
    private(set) var codexState: HookInstaller.State = .notInstalled
    var lastError: String?

    var notifyDone: Bool {
        didSet { UserDefaults.standard.set(notifyDone, forKey: Self.notifyDoneKey) }
    }
    var notifyAttention: Bool {
        didSet { UserDefaults.standard.set(notifyAttention, forKey: Self.notifyAttentionKey) }
    }

    @ObservationIgnored private var context: ModuleContext?
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var sources: [Int32: DispatchSourceProcess] = [:]

    init() {
        let defaults = UserDefaults.standard
        notifyDone = defaults.object(forKey: Self.notifyDoneKey) as? Bool ?? false
        notifyAttention = defaults.object(forKey: Self.notifyAttentionKey) as? Bool ?? true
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
    }

    func stop() {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
        for pid in Array(sources.keys) { unwatch(pid: pid) }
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

    var preferredPanelHeight: CGFloat { 230 }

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
