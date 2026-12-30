import Foundation
import Observation

/// Holds every module in display order, persists which ones are enabled,
/// and starts/stops them.
@MainActor
@Observable
final class ModuleRegistry {
    let modules: [any AssistantModule]
    private(set) var enabledIDs: Set<String>
    /// Hidden modules you opened from the overview. They run without being turned on.
    private(set) var borrowedIDs: Set<String> = []

    /// Ids of running modules, in the order they were started.
    @ObservationIgnored private(set) var runningIDs: [String] = []
    @ObservationIgnored private var context: ModuleContext?
    @ObservationIgnored private let defaults: UserDefaults

    init(modules: [any AssistantModule], defaults: UserDefaults = .standard) {
        self.modules = modules
        self.defaults = defaults
        var enabled = Set<String>()
        for module in modules {
            let stored = defaults.object(forKey: Self.enabledKey(module.id)) as? Bool
            if stored ?? module.isEnabledByDefault {
                enabled.insert(module.id)
            }
        }
        self.enabledIDs = enabled
    }

    nonisolated static func enabledKey(_ id: String) -> String { "module.\(id).enabled" }

    var enabledModules: [any AssistantModule] {
        modules.filter { enabledIDs.contains($0.id) }
    }

    /// The modules that aren't in the section bar. The overview still offers them.
    var hiddenModules: [any AssistantModule] {
        modules.filter { !enabledIDs.contains($0.id) }
    }

    /// The modules with a page in Settings: those in the bar, and those that also work without it.
    var modulesWithSettings: [any AssistantModule] {
        modules.filter { enabledIDs.contains($0.id) || $0.worksInBackground }
    }

    /// Hidden modules still doing something you started, so the notch can show it.
    var busyHiddenModules: [any AssistantModule] {
        modules.filter { borrowedIDs.contains($0.id) && $0.isBusy }
    }

    /// Whether the module can show its section now.
    func isUsable(_ id: String) -> Bool { enabledIDs.contains(id) || borrowedIDs.contains(id) }

    /// Runs a hidden module for now, without turning it on in Settings.
    func borrow(_ id: String) {
        guard !enabledIDs.contains(id), let module = module(withID: id), let context else { return }
        borrowedIDs.insert(id)
        start(module, context: context)
    }

    /// Stops the borrowed modules that have nothing going on. Called when the panel closes.
    func returnBorrowed() {
        for id in borrowedIDs {
            guard let module = module(withID: id), !module.isBusy else { continue }
            borrowedIDs.remove(id)
            if !module.worksInBackground { stop(module) }
        }
    }

    func module(withID id: String) -> (any AssistantModule)? {
        modules.first { $0.id == id }
    }

    func isEnabled(_ id: String) -> Bool { enabledIDs.contains(id) }

    func setEnabled(_ enabled: Bool, for id: String) {
        guard let module = module(withID: id) else { return }
        defaults.set(enabled, forKey: Self.enabledKey(id))
        borrowedIDs.remove(id)
        if enabled {
            enabledIDs.insert(id)
            if let context { start(module, context: context) }
        } else {
            enabledIDs.remove(id)
            if !module.worksInBackground { stop(module) }
        }
    }

    /// Starts every enabled module and those that work in the background, in registration order.
    func startAll(context: ModuleContext) {
        self.context = context
        for module in modulesWithSettings {
            start(module, context: context)
        }
    }

    /// Stops every running module, in reverse start order.
    func stopAll() {
        for id in runningIDs.reversed() {
            module(withID: id)?.stop()
        }
        runningIDs.removeAll()
        borrowedIDs.removeAll()
    }

    private func start(_ module: any AssistantModule, context: ModuleContext) {
        guard !runningIDs.contains(module.id) else { return }
        module.start(context: context)
        runningIDs.append(module.id)
    }

    private func stop(_ module: any AssistantModule) {
        guard let index = runningIDs.firstIndex(of: module.id) else { return }
        module.stop()
        runningIDs.remove(at: index)
    }
}
