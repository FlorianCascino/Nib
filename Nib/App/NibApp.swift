import SwiftUI

@main
struct NibApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            PanelView()
        } label: {
            Image(systemName: "drop.fill")
                .accessibilityLabel("Nib")
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
        }
    }
}
