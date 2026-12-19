import Foundation
import Observation

/// Owns the app-wide objects: module registry and shared services.
@MainActor
@Observable
final class AppModel {
    let registry: ModuleRegistry
    let toasts = ToastCenter()

    init() {
        registry = ModuleRegistry(modules: [
            DemoModule(),
        ])
    }

    func start() {
        registry.startAll(context: ModuleContext())
    }

    func stop() {
        registry.stopAll()
    }
}
