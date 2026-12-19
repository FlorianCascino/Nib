import AppKit
import Observation

/// Tracks the frontmost application, and the last app that wasn't Nib
/// (where pastes should go after Nib's own panel was in front).
@MainActor
@Observable
final class FrontmostAppMonitor {
    private(set) var frontmost: NSRunningApplication?
    /// The most recent frontmost app other than Nib itself.
    private(set) var lastExternalApp: NSRunningApplication?

    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var listeners: [UUID: (NSRunningApplication?) -> Void] = [:]

    var frontmostBundleID: String? { frontmost?.bundleIdentifier }

    init(workspace: NSWorkspace = .shared) {
        update(workspace.frontmostApplication)
        observer = workspace.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let pid = app?.processIdentifier
            MainActor.assumeIsolated {
                let running = pid.flatMap { NSRunningApplication(processIdentifier: $0) }
                self?.update(running)
            }
        }
    }

    /// Called on every app switch with the new frontmost app.
    func addListener(_ listener: @escaping (NSRunningApplication?) -> Void) -> EventSubscription {
        let id = UUID()
        listeners[id] = listener
        return EventSubscription { [weak self] in self?.listeners[id] = nil }
    }

    private func update(_ app: NSRunningApplication?) {
        frontmost = app
        if let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            lastExternalApp = app
        }
        for listener in listeners.values { listener(app) }
    }
}
