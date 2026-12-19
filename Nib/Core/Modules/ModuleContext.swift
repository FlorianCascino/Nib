import Foundation

/// Shared services handed to every module when it starts.
struct ModuleContext {
}

extension ModuleContext {
    /// A context for unit tests and previews.
    static func testing() -> ModuleContext { ModuleContext() }
}
