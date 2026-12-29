import CoreGraphics
import Foundation

/// Posts `.userIdle` after 10 minutes without input and `.userActive` when input returns.
/// Polls slowly (every 30 s while active, every 5 s while idle).
@MainActor
final class IdleMonitor {
    private let events: EventBus
    private let threshold: TimeInterval
    private var task: Task<Void, Never>?
    private(set) var isIdle = false

    init(events: EventBus, threshold: TimeInterval = 600) {
        self.events = events
        self.threshold = threshold
    }

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.check()
                try? await Task.sleep(for: .seconds(self.isIdle ? 5 : 30))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    private func check() {
        let idleFor = Self.secondsSinceLastInput()
        if !isIdle, idleFor >= threshold {
            isIdle = true
            events.post(.userIdle)
        } else if isIdle, idleFor < threshold {
            isIdle = false
            events.post(.userActive)
        }
    }

    nonisolated static func secondsSinceLastInput() -> TimeInterval {
        seconds(since: [.keyDown, .mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel, .flagsChanged])
    }

    /// Like `secondsSinceLastInput`, without just moving the pointer.
    nonisolated static func secondsSinceLastAction() -> TimeInterval {
        seconds(since: [.keyDown, .leftMouseDown, .scrollWheel])
    }

    private nonisolated static func seconds(since types: [CGEventType]) -> TimeInterval {
        types
            .map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }
            .min() ?? 0
    }
}
