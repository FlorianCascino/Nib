import Foundation
import Observation

/// Holds every module in display order, persists which ones are enabled,
/// and starts/stops them.
@MainActor
@Observable
final class ModuleRegistry {
    let modules: [any AssistantModule]
    private(set) var enabledIDs: Set<String>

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

    func module(withID id: String) -> (any AssistantModule)? {
        modules.first { $0.id == id }
    }

    func isEnabled(_ id: String) -> Bool { enabledIDs.contains(id) }

    func setEnabled(_ enabled: Bool, for id: String) {
        guard let module = module(withID: id) else { return }
        defaults.set(enabled, forKey: Self.enabledKey(id))
        if enabled {
            enabledIDs.insert(id)
            if let context { start(module, context: context) }
        } else {
            enabledIDs.remove(id)
            stop(module)
        }
    }

    /// Starts every enabled module, in registration order.
    func startAll(context: ModuleContext) {
        self.context = context
        for module in modules where enabledIDs.contains(module.id) {
            start(module, context: context)
        }
    }

    /// Stops every running module, in reverse start order.
    func stopAll() {
        for id in runningIDs.reversed() {
            module(withID: id)?.stop()
        }
        runningIDs.removeAll()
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
