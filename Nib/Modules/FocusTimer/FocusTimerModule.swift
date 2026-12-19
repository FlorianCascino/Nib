import KeyboardShortcuts
import SwiftUI

extension KeyboardShortcuts.Name {
    /// Start, pause or resume the focus timer. Unset by default.
    static let focusTimerToggle = Self("focusTimerToggle")
}

/// Pomodoro-style focus timer.
@MainActor
@Observable
final class FocusTimerModule: AssistantModule {
    let id = "focusTimer"
    let title = "Focus"
    let systemImage = "timer"

    let settings = TimerSettings()
    private(set) var controller: FocusTimerController?
    @ObservationIgnored private var context: ModuleContext?

    func start(context: ModuleContext) {
        self.context = context
        controller = FocusTimerController(settings: settings, events: context.events,
                                          permissions: context.permissions,
                                          modelContext: context.modelContainer.mainContext)
        context.hotkeys.register(.focusTimerToggle) { [weak self] in self?.controller?.toggle() }
    }

    func stop() {
        controller?.stop()
        controller?.invalidate()
        controller = nil
        context?.hotkeys.unregister(.focusTimerToggle)
    }

    var panelView: AnyView {
        AnyView(Group {
            if let controller {
                TimerTabView(controller: controller)
            }
        })
    }

    var settingsView: AnyView {
        AnyView(TimerSettingsView(settings: settings, controller: controller))
    }

    /// mm:ss next to the mascot while a session runs or is paused.
    var menuBarAccessory: AnyView? {
        guard settings.showInMenuBar, let controller, !controller.isIdle else { return nil }
        return AnyView(
            Text(FocusTimerController.format(controller.remaining))
                .font(NibFont.menuBarDigits)
                .monospacedDigit()
                .accessibilityLabel("\(controller.phase == .focus ? "Focus" : "Break"), \(FocusTimerController.format(controller.remaining)) left")
        )
    }
}
