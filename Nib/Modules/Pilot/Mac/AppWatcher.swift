import AppKit
import ApplicationServices

/// Listens to what an app itself tells about its windows, so a task knows sooner that a page
/// is done. Not every app does; then nothing is heard and the task looks for itself.
@MainActor
final class AppWatcher {
    private var observer: AXObserver?
    private var pid: pid_t = 0
    private var lastNews: ContinuousClock.Instant?

    private static let news = [
        kAXFocusedUIElementChangedNotification, kAXFocusedWindowChangedNotification, kAXWindowCreatedNotification, kAXTitleChangedNotification, kAXValueChangedNotification,
        kAXSelectedChildrenChangedNotification, kAXUIElementDestroyedNotification, kAXLayoutChangedNotification, "AXLoadComplete",
    ]

    func watch(_ pid: pid_t) {
        guard pid != self.pid else { return }
        stop()
        self.pid = pid
        var made: AXObserver?
        guard AXObserverCreate(pid, appNews, &made) == .success, let made else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        let me = Unmanaged.passUnretained(self).toOpaque()
        for name in Self.news { AXObserverAddNotification(made, app, name as CFString, me) }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(made), .defaultMode)
        observer = made
    }

    func stop() {
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode) }
        observer = nil
        pid = 0
        lastNews = nil
    }

    fileprivate func heard() { lastNews = .now }

    /// It told of a change a moment ago, and nothing since.
    func isQuiet(_ pid: pid_t) -> Bool {
        guard pid == self.pid, let lastNews else { return false }
        let since = ContinuousClock.now - lastNews
        return since > .milliseconds(200) && since < .seconds(3)
    }
}

/// Called on the main run loop, where the source was added.
nonisolated private func appNews(_ observer: AXObserver, _ element: AXUIElement, _ name: CFString, _ watcher: UnsafeMutableRawPointer?) {
    guard let watcher else { return }
    let address = UInt(bitPattern: watcher)
    MainActor.assumeIsolated {
        guard let pointer = UnsafeRawPointer(bitPattern: address) else { return }
        Unmanaged<AppWatcher>.fromOpaque(pointer).takeUnretainedValue().heard()
    }
}
