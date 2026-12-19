import SwiftUI

/// A self-contained feature of Nib (clipboard, app shortcuts, focus timer, later Murmur).
///
/// Modules never import each other. They talk only through `EventBus` and the shared
/// services handed to them in `ModuleContext`. Whether a module is enabled is owned and
/// persisted by `ModuleRegistry`.
@MainActor
protocol AssistantModule: AnyObject {
    /// Stable identifier, e.g. "clipboard". Used as the persistence key, so never change it.
    var id: String { get }
    var title: String { get }
    /// SF Symbol for the panel tab and the settings sidebar.
    var systemImage: String { get }
    /// Whether the module is on when the user has never toggled it.
    var isEnabledByDefault: Bool { get }

    /// Register hotkeys, start watchers. Called once when the module becomes enabled.
    func start(context: ModuleContext)
    /// Tear everything down. Called when the module is disabled or the app quits.
    func stop()

    /// The module's tab in the menu bar panel.
    var panelView: AnyView { get }
    /// The module's page in Settings.
    var settingsView: AnyView { get }
    /// Optional view shown next to the mascot in the menu bar (e.g. the timer's mm:ss).
    var menuBarAccessory: AnyView? { get }
}

extension AssistantModule {
    var isEnabledByDefault: Bool { true }
    var menuBarAccessory: AnyView? { nil }
}
