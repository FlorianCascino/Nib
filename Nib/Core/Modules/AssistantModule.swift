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

    /// The module's section in the notch panel.
    var panelView: AnyView { get }
    /// The module's page in Settings.
    var settingsView: AnyView { get }
    /// Status dots or short text beside the closed notch (e.g. the timer's mm:ss).
    var notchStatus: [NotchStatus] { get }
    /// Something you started is still going (a timer, keep awake). A hidden module that you
    /// opened from the overview keeps running for as long as this is true.
    var isBusy: Bool { get }
    /// The section shows its own statuses, and that a local model is loaded, itself. The
    /// panel then leaves them out of the row above it.
    var showsOwnStatus: Bool { get }
    /// Turning the module off only takes its section out of the bar. Its watchers and
    /// shortcuts go on, and its page in Settings stays.
    var worksInBackground: Bool { get }
}

extension AssistantModule {
    var isEnabledByDefault: Bool { true }
    var notchStatus: [NotchStatus] { [] }
    var isBusy: Bool { false }
    var showsOwnStatus: Bool { false }
    var worksInBackground: Bool { false }
}
