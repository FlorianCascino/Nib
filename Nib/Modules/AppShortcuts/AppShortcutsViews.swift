import SwiftUI

struct AppShortcutsTabView: View {
    let module: AppShortcutsModule
    var body: some View { Text("App shortcuts arrive in T12.").foregroundStyle(.secondary) }
}

struct AppShortcutsSettingsView: View {
    let module: AppShortcutsModule
    var body: some View { Text("App shortcuts editor arrives in T12.").foregroundStyle(.secondary) }
}
