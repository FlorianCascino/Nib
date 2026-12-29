import AppKit
import ApplicationServices

/// Where a notification came from, so "Open" can take you there.
struct NoticeOrigin: Equatable, Sendable {
    nonisolated enum Place: Equatable, Sendable {
        /// An app on this Mac, by its location.
        case app(URL)
        /// One window of a running app, e.g. the browser window with Figma Make in it.
        case window(app: URL, pid: pid_t, title: String)
        /// A page in the default browser.
        case page(URL)
    }

    /// What the button says after "Open".
    var name: String
    var place: Place

    func open() {
        switch place {
        case .page(let url):
            NSWorkspace.shared.open(url)
        case .app(let url):
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        case .window(let url, let pid, let title):
            Self.raiseWindow(titled: title, pid: pid)
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    // MARK: Finding the app

    static func app(at url: URL) -> NoticeOrigin {
        NoticeOrigin(name: url.deletingPathExtension().lastPathComponent, place: .app(url))
    }

    static func app(bundleID: String) -> NoticeOrigin? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map(app(at:))
    }

    /// The app a message came from: the one it names, else the best guess for its source.
    static func forMessage(source: String, bundleID: String?) -> NoticeOrigin? {
        if let bundleID, let origin = app(bundleID: bundleID) { return origin }
        switch source {
        case "groundup":
            return app(bundleID: "nl.groundup.app")
        case "claude", "codex":
            // Started somewhere without an app above it (tmux, for one): the terminal that's open.
            let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
            return terminalIDs.first(where: running.contains).flatMap(app(bundleID:))
        default:
            return nil
        }
    }

    private static let terminalIDs = [
        "com.mitchellh.ghostty", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.apple.Terminal",
    ]

    private static func raiseWindow(titled title: String, pid: pid_t) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &raw) == .success,
              let windows = raw as? [AXUIElement] else { return }
        for window in windows {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &value) == .success,
                  value as? String == title else { continue }
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
            return
        }
    }
}

/// What a notification carries besides its text: enough to remove it or open its app.
struct Notice: Equatable, Sendable {
    var id = UUID()
    var origin: NoticeOrigin?
    /// Who it is from: "Claude Code", "Codex".
    var source: String?
}
