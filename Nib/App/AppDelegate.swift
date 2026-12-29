import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var notch: NotchController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // No Dock icon even if LSUIElement is ignored.
        NSApp.setActivationPolicy(.accessory)
        // Unit tests run inside the app: don't start watchers, hotkeys or onboarding there.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        model.start()
        let notch = NotchController(model: model)
        notch.start()
        self.notch = notch
        if CommandLine.arguments.contains("--pilot-probe") { Task { await PilotProbe.run(model) } } // TEMPORARY
    }

    func applicationWillTerminate(_ notification: Notification) {
        notch?.stop()
        model.stop()
    }
}
