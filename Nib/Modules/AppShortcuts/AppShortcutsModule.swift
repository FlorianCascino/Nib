import SwiftUI

/// Shortcuts that only fire inside a given app (PowerPoint, Word, Excel, or any other).
@MainActor
@Observable
final class AppShortcutsModule: AssistantModule {
    let id = "appShortcuts"
    let title = "App Shortcuts"
    let systemImage = "command"

    let store: ProfileStore
    @ObservationIgnored private var context: ModuleContext?
    @ObservationIgnored private var runner: ShortcutRunner?
    @ObservationIgnored private var registered: [KeyboardShortcuts.Name] = []

    init(store: ProfileStore = ProfileStore(presets: { OfficePresets.load() })) {
        self.store = store
    }

    func start(context: ModuleContext) {
        self.context = context
        runner = ShortcutRunner(paste: context.paste, events: context.events, permissions: context.permissions)
        store.onChange = { [weak self] in self?.registerAll() }
        registerAll()
    }

    func stop() {
        unregisterAll()
        store.onChange = {}
        runner = nil
        context = nil
    }

    /// Re-registers every enabled binding as an app-scoped shortcut.
    func registerAll() {
        guard let context else { return }
        unregisterAll()
        for profile in store.profiles where profile.isEnabled {
            for binding in profile.bindings where binding.isEnabled {
                let name = binding.shortcutName
                let action = binding.action
                context.hotkeys.registerAppScoped(name, bundleID: profile.bundleID) { [weak self] in
                    guard let self else { return }
                    self.runner?.run(action, in: self.context?.frontmost.frontmost)
                }
                registered.append(name)
            }
        }
    }

    private func unregisterAll() {
        for name in registered { context?.hotkeys.unregister(name) }
        registered.removeAll()
    }

    /// Runs an action now (the editor's "Try" button), in the app's running instance.
    func test(_ action: ShortcutAction, bundleID: String) {
        let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
        runner?.run(action, in: app)
    }

    var preferredPanelHeight: CGFloat { 280 }

    var panelView: AnyView {
        AnyView(AppShortcutsTabView(module: self))
    }

    var settingsView: AnyView {
        AnyView(AppShortcutsSettingsView(module: self))
    }
}
