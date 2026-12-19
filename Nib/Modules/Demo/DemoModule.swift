import SwiftUI

/// Throwaway module proving the module system works. Removed in T8.
@MainActor
final class DemoModule: AssistantModule {
    let id = "demo"
    let title = "Demo"
    let systemImage = "sparkles"

    private(set) var isRunning = false

    func start(context: ModuleContext) { isRunning = true }
    func stop() { isRunning = false }

    var panelView: AnyView {
        AnyView(Text("Demo module tab").frame(maxWidth: .infinity, maxHeight: .infinity))
    }

    var settingsView: AnyView {
        AnyView(Form { Text("Demo module settings") }.formStyle(.grouped))
    }
}
