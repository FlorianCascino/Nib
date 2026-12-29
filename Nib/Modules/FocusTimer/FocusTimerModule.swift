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
    @ObservationIgnored private var subscription: EventSubscription?

    func start(context: ModuleContext) {
        self.context = context
        controller = FocusTimerController(settings: settings, events: context.events,
                                          permissions: context.permissions,
                                          modelContext: context.modelContainer.mainContext)
        context.hotkeys.register(.focusTimerToggle) { [weak self] in self?.controller?.toggle() }
        subscription = context.events.subscribe { [weak self] event in
            if case .asked(let request, let reply) = event { self?.answer(request, reply) }
        }
    }

    /// Asked by voice.
    private func answer(_ request: NibRequest, _ reply: NibReply) {
        guard let controller else { return }
        func left() -> String { FocusTimerController.format(controller.remaining) }
        switch request {
        case .focus(let minutes):
            controller.start(.focus, minutes: minutes)
            reply.answer("Focus, \(left())")
        case .rest(let minutes):
            controller.start(.shortBreak, minutes: minutes)
            reply.answer("Break, \(left())")
        case .pauseTimer:
            guard controller.isRunning else { return reply.answer("The timer isn't running", isGood: false) }
            controller.pause()
            reply.answer("Paused at \(left())")
        case .resumeTimer:
            guard controller.isPaused else { return reply.answer("The timer isn't paused", isGood: false) }
            controller.resume()
            reply.answer("On again, \(left()) left")
        case .stopTimer:
            guard !controller.isIdle else { return reply.answer("The timer isn't running", isGood: false) }
            controller.stop()
            reply.answer("Timer stopped")
        default: break
        }
    }

    func stop() {
        subscription?.cancel()
        subscription = nil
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

    var isBusy: Bool { controller.map { !$0.isIdle } ?? false }

    /// mm:ss beside the notch while a session runs or is paused.
    var notchStatus: [NotchStatus] {
        guard settings.showInMenuBar, let controller, !controller.isIdle else { return [] }
        let time = FocusTimerController.format(controller.remaining)
        let isFocus = controller.phase == .focus
        return [NotchStatus(id: "focusTimer.remaining",
                            tone: isFocus ? .busy : .good,
                            label: "\(isFocus ? "Focus" : "Break"), \(time) left",
                            text: time,
                            moduleID: id)]
    }
}
