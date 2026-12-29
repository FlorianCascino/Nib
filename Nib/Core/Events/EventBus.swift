import Foundation

nonisolated enum TimerKind: String, Codable, Sendable, CaseIterable {
    case focus
    case shortBreak
    case longBreak

    var isBreak: Bool { self != .focus }
}

/// macOS memory pressure, as in Activity Monitor's graph.
nonisolated enum MemoryPressureLevel: Int, Comparable, Sendable, CaseIterable {
    case normal = 0
    case warning = 1
    case critical = 2

    /// From `kern.memorystatus_vm_pressure_level` (1 normal, 2 warning, 4 critical).
    init(sysctlValue: Int) {
        switch sysctlValue {
        case 4...: self = .critical
        case 2, 3: self = .warning
        default: self = .normal
        }
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    var title: String {
        switch self {
        case .normal: "Normal"
        case .warning: "Elevated"
        case .critical: "Critical"
        }
    }
}

/// App-wide signals. The mascot listens to all of them; modules post and listen
/// without knowing about each other.
enum AppEvent: Equatable, Sendable {
    case copied(sourceApp: String?)
    case pasted
    case timerStarted
    case timerPaused
    case timerStopped
    case timerFinished(kind: TimerKind)
    case breakStarted
    case actionFailed(reason: String)
    case userIdle
    case userActive
    case memoryPressureChanged(MemoryPressureLevel)
    /// Something is working in the background (Claude Code writing, a watched process).
    case activityChanged(source: String, active: Bool)
    /// Something needs the user: a permission prompt, a question, an approval.
    case needsAttention(title: String, detail: String?, notice: Notice? = nil)
    /// Something the user waits for has finished.
    case taskFinished(title: String, detail: String?, notice: Notice? = nil)
    /// You removed a notification, or opened the app it came from, at the notch.
    case noticeRemoved(id: UUID)
    case noticeOpened(id: UUID)
    /// What the Pilot section hears or does right now, shown under the notch. Nil ends it.
    case pilot(PilotLine?)
    /// Nib is out on the screen, so the notch shows no second one.
    case mascotAway(Bool)
    /// Nib's panel opened or closed, with Nib in it.
    case panelShown(Bool)
    /// Murmur has the words, and the summary when it makes one, of a new recording.
    case recordingFinished(title: String, notes: String)
    /// The notes of a meeting, for Pilot to take the action points out of.
    case actionPoints(title: String, notes: String)
    /// A local model did something for Pilot, and how fast it was.
    case modelRan(name: String, speed: ModelSpeed)
    /// Pilot asks another section to do something. The section answers at once in the reply.
    case asked(NibRequest, NibReply)
}

/// One line under the notch while you talk to Nib.
struct PilotLine: Equatable, Sendable {
    var text: String
    var detail: String?
    var tone: StatusTone
}

/// Returned by `EventBus.subscribe`. Call `cancel()` to stop receiving events.
@MainActor
final class EventSubscription {
    private var onCancel: (() -> Void)?

    init(onCancel: @escaping () -> Void) { self.onCancel = onCancel }

    func cancel() {
        onCancel?()
        onCancel = nil
    }
}

/// A tiny synchronous pub/sub hub on the main actor.
@MainActor
final class EventBus {
    private var handlers: [(id: UUID, handler: (AppEvent) -> Void)] = []
    private var continuations: [UUID: AsyncStream<AppEvent>.Continuation] = [:]

    /// Delivers `event` to every subscriber, in subscription order.
    func post(_ event: AppEvent) {
        let current = handlers
        for entry in current where handlers.contains(where: { $0.id == entry.id }) {
            entry.handler(event)
        }
        for continuation in continuations.values {
            continuation.yield(event)
        }
    }

    func subscribe(_ handler: @escaping (AppEvent) -> Void) -> EventSubscription {
        let id = UUID()
        handlers.append((id, handler))
        return EventSubscription { [weak self] in
            self?.handlers.removeAll { $0.id == id }
        }
    }

    /// Events as an async stream, for code that prefers `for await`.
    func stream() -> AsyncStream<AppEvent> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<AppEvent>.makeStream(bufferingPolicy: .bufferingNewest(32))
        continuations[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in self?.continuations[id] = nil }
        }
        return stream
    }

    var subscriberCount: Int { handlers.count + continuations.count }
}
