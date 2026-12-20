import SwiftUI

/// Entry point. `Nib --notify …` runs as a tiny command-line tool that hands a message to
/// the running Nib (used by Claude Code and Codex hooks) and exits; anything else
/// starts the app.
@main
enum NibMain {
    static func main() {
        if let status = NibCommandLine.runIfRequested(CommandLine.arguments) {
            exit(status)
        }
        NibApp.main()
    }
}

/// Nib lives at the notch (see `NotchController`); the only SwiftUI scene is Settings.
struct NibApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            SettingsView()
                .environment(appDelegate.model)
                .modelContainer(appDelegate.model.modelContainer)
        }
    }
}
