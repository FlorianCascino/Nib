import Foundation
import SwiftData

/// Shared services handed to every module when it starts.
struct ModuleContext {
    let events: EventBus
    let hotkeys: HotkeyService
    let paste: PasteService
    let permissions: PermissionService
    let frontmost: FrontmostAppMonitor
    let modelContainer: ModelContainer
}

extension ModuleContext {
    /// A fresh set of services with an in-memory store, for unit tests and previews.
    static func testing() throws -> ModuleContext {
        let events = EventBus()
        let permissions = PermissionService()
        let frontmost = FrontmostAppMonitor()
        return ModuleContext(
            events: events,
            hotkeys: HotkeyService(frontmost: frontmost),
            paste: PasteService(permissions: permissions, events: events, frontmost: frontmost),
            permissions: permissions,
            frontmost: frontmost,
            modelContainer: try Persistence.makeContainer(models: AppModel.models, inMemory: true)
        )
    }
}
