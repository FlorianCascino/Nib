import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu bar only: no Dock icon even if LSUIElement is ignored (e.g. when run from Xcode).
        NSApp.setActivationPolicy(.accessory)
        // Unit tests run inside the app: don't start watchers, hotkeys or onboarding there.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        model.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.stop()
    }
}
