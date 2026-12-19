import AppKit
import KeyboardShortcuts

/// Thin wrapper over KeyboardShortcuts.
///
/// Global shortcuts fire everywhere. App-scoped shortcuts are only registered while
/// their app is frontmost, so the same keys can do different things in different apps
/// and stay untouched everywhere else.
@MainActor
final class HotkeyService {
    private let frontmost: FrontmostAppMonitor
    /// App-scoped names and the bundle id they belong to.
    private var appScoped: [KeyboardShortcuts.Name: String] = [:]
    private var subscription: EventSubscription?

    init(frontmost: FrontmostAppMonitor) {
        self.frontmost = frontmost
        subscription = frontmost.addListener { [weak self] app in
            self?.applyScope(frontmostBundleID: app?.bundleIdentifier)
        }
    }

    /// Registers a global shortcut. Replaces any earlier handler for `name`.
    func register(_ name: KeyboardShortcuts.Name, action: @escaping () -> Void) {
        KeyboardShortcuts.removeHandler(for: name)
        KeyboardShortcuts.onKeyDown(for: name, action: action)
        KeyboardShortcuts.enable(name)
    }

    /// Registers a shortcut that only fires while the app with `bundleID` is frontmost.
    func registerAppScoped(_ name: KeyboardShortcuts.Name, bundleID: String, action: @escaping () -> Void) {
        appScoped[name] = bundleID
        KeyboardShortcuts.removeHandler(for: name)
        KeyboardShortcuts.onKeyDown(for: name, action: action)
        applyScope(frontmostBundleID: frontmost.frontmostBundleID)
    }

    func unregister(_ name: KeyboardShortcuts.Name) {
        appScoped[name] = nil
        KeyboardShortcuts.removeHandler(for: name)
    }

    /// Turns all app-scoped shortcuts of `bundleID` on or off.
    func setActive(_ active: Bool, forBundleID bundleID: String) {
        let names = appScoped.filter { $0.value == bundleID }.map(\.key)
        if active {
            KeyboardShortcuts.enable(names)
        } else {
            KeyboardShortcuts.disable(names)
        }
    }

    /// Pauses every shortcut, e.g. while a recorder is capturing keys.
    func setAllPaused(_ paused: Bool) {
        KeyboardShortcuts.isEnabled = !paused
    }

    private func applyScope(frontmostBundleID: String?) {
        // Disable first so two apps' bindings on the same keys never collide.
        let inactive = appScoped.filter { $0.value != frontmostBundleID }.map(\.key)
        let active = appScoped.filter { $0.value == frontmostBundleID }.map(\.key)
        KeyboardShortcuts.disable(inactive)
        KeyboardShortcuts.enable(active)
    }
}
