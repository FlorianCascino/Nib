import AppKit

/// Notices when the person uses the mouse or keyboard during a task, so Nib lets go and
/// waits. Only watches while a task runs, and never looks at which keys.
@MainActor
final class PersonWatch {
    private var monitors: [Any] = []
    private var lastSign: ContinuousClock.Instant?
    private var moved: CGFloat = 0

    /// This long without a sign and Nib goes on.
    static let patience: Duration = .milliseconds(1400)
    /// A nudge of the desk isn't a decision.
    static let nudge: CGFloat = 60

    func start() {
        guard monitors.isEmpty else { return }
        lastSign = nil
        moved = 0
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .rightMouseDown, .leftMouseDragged, .scrollWheel, .keyDown]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.saw(event) }
        }) { monitors.append(monitor) }
        // Typing in Nib's own panel, for the next task or an answer, counts as well.
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.saw(event) }
            return event
        }) { monitors.append(monitor) }
    }

    func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
    }

    private func saw(_ event: NSEvent) {
        guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != InputDriver.signature else { return }
        if event.type == .mouseMoved {
            if let last = lastSign, ContinuousClock.now - last > .seconds(1) { moved = 0 }
            moved += hypot(event.deltaX, event.deltaY)
            guard moved > Self.nudge else { return }
        }
        lastSign = .now
    }

    var isBusy: Bool { lastSign.map { ContinuousClock.now - $0 < Self.patience } ?? false }
}
