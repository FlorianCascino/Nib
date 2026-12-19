import Foundation

nonisolated struct TimerConfig: Equatable, Sendable {
    var focus: TimeInterval = 25 * 60
    var shortBreak: TimeInterval = 5 * 60
    var longBreak: TimeInterval = 15 * 60
    /// A long break comes after this many completed focus sessions.
    var longBreakEvery = 4
    var autoStartBreaks = true
    var autoStartFocus = false

    func duration(of kind: TimerKind) -> TimeInterval {
        switch kind {
        case .focus: focus
        case .shortBreak: shortBreak
        case .longBreak: longBreak
        }
    }
}

/// The focus timer as a pure state machine: idle → running ⇄ paused → (finished) → next phase.
/// Uses absolute end dates, never tick counting, so it survives sleep and closed panels.
nonisolated struct TimerEngine: Equatable, Sendable {
    enum Status: Equatable, Sendable {
        case idle
        case running(end: Date)
        case paused(remaining: TimeInterval)
    }

    struct Session: Equatable, Sendable {
        var kind: TimerKind
        var start: Date
        var end: Date
        var completed: Bool
        var label: String
    }

    enum Output: Equatable, Sendable {
        case started(TimerKind)
        case paused(TimerKind)
        case resumed(TimerKind)
        case finished(Session)
        case stopped(Session)
    }

    var config: TimerConfig
    var label = ""
    /// Current phase when running or paused; the next phase when idle.
    private(set) var phase: TimerKind = .focus
    private(set) var status: Status = .idle
    /// Completed focus sessions in the current cycle (reset after a long break).
    private(set) var completedInCycle = 0
    private(set) var sessionStart: Date?
    /// Planned length of the current session.
    private(set) var duration: TimeInterval = 0

    init(config: TimerConfig = TimerConfig()) {
        self.config = config
    }

    var isRunning: Bool { if case .running = status { true } else { false } }
    var isPaused: Bool { if case .paused = status { true } else { false } }
    var isIdle: Bool { status == .idle }

    func remaining(at now: Date) -> TimeInterval {
        switch status {
        case .idle: config.duration(of: phase)
        case .running(let end): max(0, end.timeIntervalSince(now))
        case .paused(let remaining): remaining
        }
    }

    /// 0 at the start of a session, 1 at the end.
    func progress(at now: Date) -> Double {
        guard duration > 0, !isIdle else { return 0 }
        return min(1, max(0, 1 - remaining(at: now) / duration))
    }

    // MARK: Transitions

    /// Starts `kind` (default: the current/next phase), optionally with a custom duration.
    @discardableResult
    mutating func start(_ kind: TimerKind? = nil, duration custom: TimeInterval? = nil, now: Date) -> [Output] {
        if isPaused, kind == nil, custom == nil { return resume(now: now) }
        var outputs: [Output] = []
        if !isIdle { outputs += stop(now: now) }
        phase = kind ?? phase
        duration = max(1, custom ?? config.duration(of: phase))
        sessionStart = now
        status = .running(end: now.addingTimeInterval(duration))
        return outputs + [.started(phase)]
    }

    @discardableResult
    mutating func pause(now: Date) -> [Output] {
        guard case .running(let end) = status else { return [] }
        status = .paused(remaining: max(0, end.timeIntervalSince(now)))
        return [.paused(phase)]
    }

    @discardableResult
    mutating func resume(now: Date) -> [Output] {
        guard case .paused(let remaining) = status else { return [] }
        status = .running(end: now.addingTimeInterval(remaining))
        return [.resumed(phase)]
    }

    /// Ends the session without completing it and goes back to idle, ready for a focus session.
    @discardableResult
    mutating func stop(now: Date) -> [Output] {
        guard !isIdle else { return [] }
        let session = currentSession(end: now, completed: false)
        status = .idle
        sessionStart = nil
        phase = .focus
        return [.stopped(session)]
    }

    /// Ends the session without completing it and moves to the next phase.
    @discardableResult
    mutating func skip(now: Date) -> [Output] {
        if isIdle {
            phase = nextPhase(afterCompleting: false)
            return []
        }
        let session = currentSession(end: now, completed: false)
        return [.stopped(session)] + advance(completed: false, now: now)
    }

    /// Call regularly (and on wake). Completes the session once its end date has passed.
    @discardableResult
    mutating func tick(now: Date) -> [Output] {
        guard case .running(let end) = status, now >= end else { return [] }
        let session = currentSession(end: end, completed: true)
        return [.finished(session)] + advance(completed: true, now: now)
    }

    // MARK: Private

    private func currentSession(end: Date, completed: Bool) -> Session {
        Session(kind: phase, start: sessionStart ?? end, end: end, completed: completed, label: label)
    }

    private func nextPhase(afterCompleting completed: Bool) -> TimerKind {
        guard phase == .focus else { return .focus }
        let count = completedInCycle + (completed ? 1 : 0)
        return count >= max(config.longBreakEvery, 1) ? .longBreak : .shortBreak
    }

    private mutating func advance(completed: Bool, now: Date) -> [Output] {
        let next = nextPhase(afterCompleting: completed)
        if phase == .focus, completed { completedInCycle += 1 }
        if phase == .longBreak { completedInCycle = 0 }
        phase = next
        status = .idle
        sessionStart = nil
        let autoStart = next.isBreak ? config.autoStartBreaks : config.autoStartFocus
        return autoStart ? start(next, now: now) : []
    }
}
