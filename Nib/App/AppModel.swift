import Foundation
import Observation
import SwiftData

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
    let updater = Updater()
    let modelContainer: ModelContainer
    let mascot: MascotController
    let registry: ModuleRegistry

    @ObservationIgnored private var subscriptions: [EventSubscription] = []
    @ObservationIgnored private let idleMonitor: IdleMonitor
    @ObservationIgnored private var onboarding: OnboardingWindowController?
    @ObservationIgnored private var settingsWindow: SettingsWindowController?

    /// Every SwiftData model in the app.
    static let models: [any PersistentModel.Type] = [
        ClipItem.self,
        SnippetFolder.self,
        Snippet.self,
        FocusSession.self,
    ]

    @ObservationIgnored private var storeError: Error?

    init() {
        do {
            modelContainer = try Persistence.makeContainer(models: Self.models)
        } catch {
            storeError = error
            do {
                modelContainer = try Persistence.makeContainer(models: Self.models, inMemory: true)
            } catch {
                fatalError("Could not create even an in-memory store: \(error)")
            }
        }
        hotkeys = HotkeyService(frontmost: frontmost)
        paste = PasteService(permissions: permissions, events: events, frontmost: frontmost)
        mascot = MascotController(events: events)
        idleMonitor = IdleMonitor(events: events)
        registry = ModuleRegistry(modules: [
            ClipboardModule(),
            PilotModule(),
            AppShortcutsModule(),
            FocusTimerModule(),
            SystemStatsModule(),
            MurmurModule(),
            ProjectOfficeModule(),
            ClaudeUsageModule(),
            AlertsModule(),
            KeepAwakeModule(),
        ])
    }

    var context: ModuleContext {
        ModuleContext(events: events, hotkeys: hotkeys, paste: paste,
                      permissions: permissions, frontmost: frontmost, modelContainer: modelContainer)
    }

    func start() {
        subscriptions.append(events.subscribe { [weak self] event in
            if case .actionFailed(let reason) = event {
                self?.toasts.show(reason, style: .error)
            }
        })
        registry.startAll(context: context)
        updater.start()
        idleMonitor.start()
        WritingProbe.start(self)
        if let storeError {
            toasts.show("Couldn't open the history store, using a temporary one: \(storeError.localizedDescription)", style: .error, duration: .seconds(8))
        }
        let onboarding = OnboardingWindowController(model: self)
        self.onboarding = onboarding
        onboarding.showIfNeeded()
    }

    func showOnboarding() {
        let controller = onboarding ?? OnboardingWindowController(model: self)
        onboarding = controller
        controller.show()
    }

    func openSettings() {
        let controller = settingsWindow ?? SettingsWindowController(model: self)
        settingsWindow = controller
        controller.show()
    }

    func stop() {
        updater.stop()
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
