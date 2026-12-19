import Foundation
import Observation

/// Owns the app-wide objects: shared services and the module registry.
@MainActor
@Observable
final class AppModel {
    let events = EventBus()
    let permissions = PermissionService()
    let frontmost = FrontmostAppMonitor()
    let hotkeys: HotkeyService
    let paste: PasteService
    let toasts = ToastCenter()
    let mascot: MascotController
    let registry: ModuleRegistry

    @ObservationIgnored private var subscriptions: [EventSubscription] = []
    @ObservationIgnored private let idleMonitor: IdleMonitor
    @ObservationIgnored private(set) lazy var onboarding = OnboardingWindowController(model: self)

    init() {
        hotkeys = HotkeyService(frontmost: frontmost)
        paste = PasteService(permissions: permissions, events: events, frontmost: frontmost)
        mascot = MascotController(events: events)
        idleMonitor = IdleMonitor(events: events)
        registry = ModuleRegistry(modules: [
            DemoModule(),
        ])
    }

    var context: ModuleContext {
        ModuleContext(events: events, hotkeys: hotkeys, paste: paste,
                      permissions: permissions, frontmost: frontmost)
    }

    func start() {
        subscriptions.append(events.subscribe { [weak self] event in
            if case .actionFailed(let reason) = event {
                self?.toasts.show(reason, style: .error)
            }
        })
        registry.startAll(context: context)
        idleMonitor.start()
        onboarding.showIfNeeded()
    }

    func showOnboarding() {
        onboarding.show()
    }

    func stop() {
        idleMonitor.stop()
        registry.stopAll()
        subscriptions.forEach { $0.cancel() }
        subscriptions.removeAll()
    }

    #if DEBUG
    /// Debug menu: pastes "hello" into the app that was in front before Nib's panel.
    func debugTestPaste() {
        Task { await paste.paste(.text("hello")) }
    }

    /// Debug menu: fire an event so its mascot animation can be checked.
    func debugFire(_ event: AppEvent) {
        events.post(event)
    }
    #endif
}
