import AppKit

/// Waits for one click of yours, to learn where something is. The click itself goes to the
/// app as always.
@MainActor
final class ClickCatcher {
    struct Thing: Equatable {
        var label: String
        var kind: ElementKind
        var appName: String
        var bundleID: String?
    }

    private var monitor: Any?
    private var answer: CheckedContinuation<Thing?, Never>?
    private var limit: Task<Void, Never>?

    /// What was clicked; nil after Esc, half a minute, or a click on something without a name.
    func next() async -> Thing? {
        finish(nil)
        return await withCheckedContinuation { continuation in
            answer = continuation
            monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                MainActor.assumeIsolated { self?.saw(event) }
            }
            limit = Task { [weak self] in
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled else { return }
                self?.finish(nil)
            }
        }
    }

    func cancel() { finish(nil) }

    private func saw(_ event: NSEvent) {
        guard let click = event.cgEvent, click.getIntegerValueField(.eventSourceUserData) != InputDriver.signature else { return }
        guard let found = ScreenReader.thing(at: click.location), let app = NSRunningApplication(processIdentifier: found.pid), !SafetyGate.isPrivate(app.bundleIdentifier) else { return finish(nil) }
        finish(Thing(label: found.label, kind: found.kind, appName: app.localizedName ?? "", bundleID: app.bundleIdentifier))
    }

    private func finish(_ thing: Thing?) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        limit?.cancel()
        let waiting = answer
        answer = nil
        waiting?.resume(returning: thing)
    }
}
