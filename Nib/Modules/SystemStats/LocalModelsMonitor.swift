import AppKit
import Foundation

/// Watches the local models on this Mac without touching them: what llama.cpp (the Llama
/// app) has loaded, and the speech model Murmur runs with NeMo-Speech. Loading and
/// unloading happens in the Llama app.
@MainActor
@Observable
final class LocalModelsMonitor {
    private(set) var serverURL: URL?
    private(set) var models: [LlamaModel] = []
    private(set) var isReachable = false
    private(set) var speech: SpeechModelRun?
    /// True while the Server room is on screen: look more often.
    var isVisible = false {
        didSet { if isVisible && !oldValue { Task { await refresh() } } }
    }

    @ObservationIgnored private var loop: Task<Void, Never>?

    /// How fast each model was the last time Pilot used it, by its short name.
    private(set) var speeds: [String: ModelSpeed] = [:]
    func ran(_ name: String, _ speed: ModelSpeed) { speeds[name] = speed }

    static let migratedKey = "serverRoom.llamaAppHandedBack"

    var runningModels: [LlamaModel] {
        guard isReachable else { return [] }
        return models.filter(\.isRunning)
            .sorted { ($0.isLoaded ? 0 : 1, $0.shortName) < ($1.isLoaded ? 0 : 1, $1.shortName) }
    }

    var isLlamaAppInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: LlamaServer.appBundleID) != nil
    }

    func start() {
        handBackToLlamaApp()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                let fast = (self?.isVisible ?? false) || (self?.models.contains(where: \.isLoading) ?? false)
                    || (self?.speech.map { !$0.isReady } ?? false)
                try? await Task.sleep(for: .seconds(fast ? 3 : 12), tolerance: .seconds(1))
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    func refresh() async {
        let speechNow = await SpeechServer.running()
        if speechNow != speech { speech = speechNow }
        if let probe = await LlamaServer.probe() {
            if serverURL != probe.url { serverURL = probe.url }
            if models != probe.models { models = probe.models }
            if !isReachable { isReachable = true }
        } else {
            if isReachable { isReachable = false }
            if !models.isEmpty { models = [] }
        }
    }

    func openLlamaApp() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: LlamaServer.appBundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        NotificationCenter.default.post(name: .nibClosePanel, object: nil)
    }

    /// Nib used to quit the Llama app and run llama.cpp itself. Models are loaded in the
    /// Llama app again now, so the first time, Nib opens it once if it isn't running.
    private func handBackToLlamaApp() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.migratedKey) else { return }
        defaults.set(true, forKey: Self.migratedKey)
        let wasHosted = defaults.object(forKey: "llama.showInNib") as? Bool ?? true
        guard wasHosted, isLlamaAppInstalled,
              NSRunningApplication.runningApplications(withBundleIdentifier: LlamaServer.appBundleID).isEmpty,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: LlamaServer.appBundleID) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }
}
