import AppKit
import Observation
import SwiftData
import UserNotifications

/// Runs the `TimerEngine` in real time: ticks once a second only while running,
/// re-checks on wake, saves sessions, notifies and posts events for the mascot.
@MainActor
@Observable
final class FocusTimerController {
    private(set) var engine: TimerEngine
    /// Refreshed every second while running; drives the countdown views.
    private(set) var now = Date.now

    let settings: TimerSettings
    @ObservationIgnored private let events: EventBus
    @ObservationIgnored private let permissions: PermissionService
    @ObservationIgnored private let modelContext: ModelContext?
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?

    init(settings: TimerSettings, events: EventBus, permissions: PermissionService, modelContext: ModelContext?) {
        self.settings = settings
        self.events = events
        self.permissions = permissions
        self.modelContext = modelContext
        self.engine = TimerEngine(config: settings.config)
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func invalidate() {
        tickTask?.cancel()
        tickTask = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
    }

    // MARK: State for views

    var remaining: TimeInterval { engine.remaining(at: now) }
    var progress: Double { engine.progress(at: now) }
    var phase: TimerKind { engine.phase }
    var isRunning: Bool { engine.isRunning }
    var isPaused: Bool { engine.isPaused }
    var isIdle: Bool { engine.isIdle }
    var completedInCycle: Int { engine.completedInCycle }

    var label: String {
        get { engine.label }
        set { engine.label = newValue }
    }

    static func format(_ interval: TimeInterval) -> String {
        let total = Int(interval.rounded(.up))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    // MARK: Controls

    func start(_ kind: TimerKind? = nil, minutes: Int? = nil) {
        refreshConfig()
        now = .now
        apply(engine.start(kind, duration: minutes.map { TimeInterval($0 * 60) }, now: now))
    }

    func pause() { now = .now; apply(engine.pause(now: now)) }
    func resume() { now = .now; apply(engine.resume(now: now)) }
    func skip() { refreshConfig(); now = .now; apply(engine.skip(now: now)) }
    func stop() { now = .now; apply(engine.stop(now: now)) }

    /// Global shortcut: start, pause or resume.
    func toggle() {
        if isRunning { pause() } else if isPaused { resume() } else { start() }
    }

    /// Applies changed durations to the next session (and to an idle display).
    func refreshConfig() {
        engine.config = settings.config
    }

    // MARK: Ticking

    private func tick() {
        now = .now
        apply(engine.tick(now: now))
    }

    private func updateTicking() {
        if engine.isRunning {
            guard tickTask == nil else { return }
            tickTask = Task { [weak self] in
                while !Task.isCancelled {
                    // Wake on whole seconds of the countdown so the display steps evenly.
                    let fraction = Date.now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
                    try? await Task.sleep(for: .seconds(max(0.05, 1 - fraction)), tolerance: .milliseconds(50))
                    guard let self, !Task.isCancelled else { return }
                    self.tick()
                    if !self.engine.isRunning { break }
                }
                self?.tickTask = nil
            }
        } else {
            tickTask?.cancel()
            tickTask = nil
        }
    }

    private func apply(_ outputs: [TimerEngine.Output]) {
        for output in outputs {
            switch output {
            case .started(let kind), .resumed(let kind):
                events.post(kind.isBreak ? .breakStarted : .timerStarted)
            case .paused:
                events.post(.timerPaused)
            case .finished(let session):
                record(session)
                notify(finished: session)
                events.post(.timerFinished(kind: session.kind))
            case .stopped(let session):
                if session.end.timeIntervalSince(session.start) >= 60 { record(session) }
                events.post(.timerStopped)
            }
        }
        updateTicking()
    }

    private func record(_ session: TimerEngine.Session) {
        guard let modelContext else { return }
        modelContext.insert(FocusSession(session))
        try? modelContext.save()
    }

    private func notify(finished session: TimerEngine.Session) {
        if settings.playSound {
            NSSound(named: session.kind == .focus ? "Glass" : "Tink")?.play()
        }
        guard PermissionService.canUseNotifications, permissions.notificationsAllowed else { return }
        let content = UNMutableNotificationContent()
        switch session.kind {
        case .focus:
            content.title = "Focus session done"
            content.body = session.label.isEmpty ? "Time for a break." : "“\(session.label)”: time for a break."
        case .shortBreak, .longBreak:
            content.title = "Break's over"
            content.body = "Ready for the next focus session?"
        }
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
