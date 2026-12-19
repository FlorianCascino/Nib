import Foundation
import SwiftUI
import Testing
@testable import Nib

@MainActor
final class RecordingModule: AssistantModule {
    let id: String
    let title: String
    let systemImage = "circle"
    let isEnabledByDefault: Bool
    private let log: Log

    final class Log { var entries: [String] = [] }

    init(id: String, enabledByDefault: Bool = true, log: Log) {
        self.id = id
        self.title = id
        self.isEnabledByDefault = enabledByDefault
        self.log = log
    }

    func start(context: ModuleContext) { log.entries.append("start \(id)") }
    func stop() { log.entries.append("stop \(id)") }
    var panelView: AnyView { AnyView(EmptyView()) }
    var settingsView: AnyView { AnyView(EmptyView()) }
}

@MainActor
@Suite struct ModuleRegistryTests {
    let defaults: UserDefaults

    init() {
        let suite = "nib.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite) ?? .standard
    }

    @Test func startsInOrderAndStopsInReverse() throws {
        let log = RecordingModule.Log()
        let registry = ModuleRegistry(modules: [
            RecordingModule(id: "a", log: log),
            RecordingModule(id: "b", log: log),
            RecordingModule(id: "c", log: log),
        ], defaults: defaults)

        registry.startAll(context: try .testing())
        registry.stopAll()

        #expect(log.entries == ["start a", "start b", "start c", "stop c", "stop b", "stop a"])
    }

    @Test func disabledByDefaultModuleIsNotStarted() throws {
        let log = RecordingModule.Log()
        let registry = ModuleRegistry(modules: [
            RecordingModule(id: "a", log: log),
            RecordingModule(id: "b", enabledByDefault: false, log: log),
        ], defaults: defaults)

        registry.startAll(context: try .testing())

        #expect(log.entries == ["start a"])
        #expect(registry.enabledModules.map(\.id) == ["a"])
    }

    @Test func togglingStartsStopsAndPersists() throws {
        let log = RecordingModule.Log()
        let registry = ModuleRegistry(modules: [RecordingModule(id: "a", log: log)], defaults: defaults)
        registry.startAll(context: try .testing())

        registry.setEnabled(false, for: "a")
        #expect(log.entries == ["start a", "stop a"])
        #expect(!registry.isEnabled("a"))

        let relaunched = ModuleRegistry(modules: [RecordingModule(id: "a", log: log)], defaults: defaults)
        #expect(!relaunched.isEnabled("a"))

        registry.setEnabled(true, for: "a")
        #expect(log.entries.last == "start a")
        #expect(registry.runningIDs == ["a"])
    }

    @Test func togglingTwiceDoesNotDoubleStart() throws {
        let log = RecordingModule.Log()
        let registry = ModuleRegistry(modules: [RecordingModule(id: "a", log: log)], defaults: defaults)
        registry.startAll(context: try .testing())
        registry.setEnabled(true, for: "a")
        #expect(log.entries == ["start a"])
    }
}
