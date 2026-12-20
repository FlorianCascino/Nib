import AppKit
import SwiftUI

/// llama.cpp inside Nib: whether the server runs, which models are loaded, load and unload.
///
/// "Show in Nib" on: the Llama app's menu bar item goes away. Nib quits the Llama app
/// when it starts and runs the same server as a background service (`llama service`), so
/// models keep working for Murmur and everything else. Off: Nib stops that service and
/// opens the Llama app again, with its own menu bar item and look.
@MainActor
@Observable
final class LlamaModule: AssistantModule {
    let id = "llama"
    let title = "Llama"
    let systemImage = "server.rack"

    static let hostKey = "llama.showInNib"

    private(set) var serverURL: URL?
    private(set) var models: [LlamaModel] = []
    private(set) var isReachable = false
    private(set) var busyModels: Set<String> = []
    private(set) var isStartingService = false
    var lastError: String?
    /// True while the section is on screen: poll faster.
    var isVisible = false {
        didSet { if isVisible && !oldValue { Task { await refresh() } } }
    }

    var showInNib: Bool {
        didSet {
            guard showInNib != oldValue else { return }
            UserDefaults.standard.set(showInNib, forKey: Self.hostKey)
            Task { await applyHosting() }
        }
    }

    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var launchObserver: NSObjectProtocol?
    @ObservationIgnored private var subscription: EventSubscription?
    private var pressure: MemoryPressureLevel = .normal

    init() {
        showInNib = UserDefaults.standard.object(forKey: Self.hostKey) as? Bool ?? true
    }

    var hasCommandLineTool: Bool { LlamaServer.binary() != nil }
    var isAppRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: LlamaServer.appBundleID).isEmpty }
    var isAppInstalled: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: LlamaServer.appBundleID) != nil }
    var loadedModels: [LlamaModel] { models.filter { $0.status == "loaded" } }

    func start(context: ModuleContext) {
        subscription = context.events.subscribe { [weak self] event in
            if case .memoryPressureChanged(let level) = event { self?.pressure = level }
        }
        launchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                guard bundleID == LlamaServer.appBundleID else { return }
                Task { await self?.applyHosting() }
            }
        }
        loop = Task { [weak self] in
            await self?.applyHosting()
            while !Task.isCancelled {
                await self?.refresh()
                let fast = (self?.isVisible ?? false) || !(self?.busyModels.isEmpty ?? true)
                    || (self?.models.contains(where: \.isLoading) ?? false)
                try? await Task.sleep(for: .seconds(fast ? 3 : 12), tolerance: .seconds(1))
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        if let launchObserver { NSWorkspace.shared.notificationCenter.removeObserver(launchObserver) }
        subscription?.cancel()
    }

    // MARK: Server

    func refresh() async {
        if let probe = await LlamaServer.probe() {
            serverURL = probe.url
            if models != probe.models { models = probe.models }
            isReachable = true
        } else {
            isReachable = false
            if !models.isEmpty { models = [] }
        }
    }

    /// Moves llama.cpp into Nib (quit the app, run the service) or back to its own app.
    func applyHosting() async {
        if showInNib {
            guard hasCommandLineTool else { return } // Can't run it without the app; leave it be.
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: LlamaServer.appBundleID)
            guard !apps.isEmpty else { return }
            apps.forEach { $0.terminate() }
            // Let the app's own server shut down before the service takes the port.
            try? await Task.sleep(for: .seconds(2))
            await startService()
        } else {
            if hasCommandLineTool, isReachable, !isAppRunning {
                _ = try? await LlamaServer.service("stop")
            }
            openApp()
        }
    }

    func startService() async {
        guard !isStartingService else { return }
        if showInNib, hasCommandLineTool {
            isStartingService = true
            do {
                _ = try await LlamaServer.service("start")
                lastError = nil
            } catch {
                lastError = "Couldn't start the llama service (\(error.localizedDescription)), so Nib opened the Llama app instead."
                openApp()
            }
            isStartingService = false
        } else {
            openApp()
        }
        try? await Task.sleep(for: .seconds(1))
        await refresh()
    }

    func stopServer() async {
        if isAppRunning {
            NSRunningApplication.runningApplications(withBundleIdentifier: LlamaServer.appBundleID).forEach { $0.terminate() }
        } else {
            _ = try? await LlamaServer.service("stop")
        }
        try? await Task.sleep(for: .seconds(1))
        await refresh()
    }

    func openApp() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: LlamaServer.appBundleID) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    func toggle(_ model: LlamaModel) async {
        guard let serverURL else { return }
        busyModels.insert(model.id)
        defer { busyModels.remove(model.id) }
        do {
            if model.status == "loaded" {
                try await LlamaServer.unload(model.id, at: serverURL)
            } else {
                try await LlamaServer.load(model.id, at: serverURL)
            }
            lastError = nil
        } catch {
            lastError = "llama.cpp didn't accept that. See ~/.config/llama.cpp/service.log."
        }
        await refresh()
    }

    // MARK: AssistantModule

    var panelView: AnyView { AnyView(LlamaView(module: self)) }

    var settingsView: AnyView {
        AnyView(Form {
            Section {
                Toggle("Show llama.cpp in Nib instead of its own menu bar item", isOn: Binding(
                    get: { self.showInNib }, set: { self.showInNib = $0 }))
                Text("On: Nib quits the Llama app when it starts and runs the same server in the background with `llama service`, so your models keep working. Off: Nib stops that service and opens the Llama app again.")
                    .font(.caption).foregroundStyle(.secondary)
                if !hasCommandLineTool {
                    Text("The llama command wasn't found (looked in ~/.llama-app, /opt/homebrew/bin and /usr/local/bin), so the Llama app stays as it is.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
        }.formStyle(.grouped))
    }

    var notchStatus: [NotchStatus] {
        if let loading = models.first(where: \.isLoading) {
            return [NotchStatus(id: "llama.loading", tone: .busy, label: "Loading \(loading.shortName)…",
                                pulses: true, moduleID: id, activity: .working)]
        }
        guard isReachable, !loadedModels.isEmpty else { return [] }
        let tone: StatusTone = switch pressure {
        case .normal: .good
        case .warning: .attention
        case .critical: .critical
        }
        let names = loadedModels.map(\.shortName).joined(separator: ", ")
        let memory = pressure == .normal ? "" : ". Memory pressure \(pressure.title.lowercased())"
        return [NotchStatus(id: "llama.loaded", tone: tone, label: "Model loaded: \(names)\(memory)",
                            moduleID: id, activity: .serving)]
    }
}

struct LlamaView: View {
    let module: LlamaModule

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            header
            if let error = module.lastError {
                Text(error).font(.caption).foregroundStyle(.orange)
            }
            if module.isReachable {
                if module.models.isEmpty {
                    Text("The server lists no models. Add GGUF models in the Llama app.")
                        .font(.caption).foregroundStyle(.white.opacity(0.5))
                } else {
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(module.models.sorted { ($0.isLoaded ? 0 : 1, $0.shortName) < ($1.isLoaded ? 0 : 1, $1.shortName) }) { model in
                                row(model)
                            }
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("llama.cpp isn't running.").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    Text(module.showInNib && module.hasCommandLineTool
                         ? "Start runs it in the background, without a menu bar item."
                         : "Start opens the Llama app.")
                        .font(.caption).foregroundStyle(.white.opacity(0.55))
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, Spacing.l)
        .padding(.top, Spacing.xs)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { module.isVisible = true }
        .onDisappear { module.isVisible = false }
    }

    private var header: some View {
        HStack(spacing: Spacing.s) {
            Circle()
                .fill(module.isReachable ? StatusTone.good.color : Color.white.opacity(0.25))
                .frame(width: 8, height: 8)
            Text(module.isReachable ? "Running at \(module.serverURL?.host() ?? ""):\(module.serverURL?.port.map(String.init) ?? "")" : "Stopped")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
            Spacer()
            Toggle("Show in Nib", isOn: Binding(get: { module.showInNib }, set: { module.showInNib = $0 }))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.6))
                .help("Off: the Llama app comes back to the menu bar with its own look.")
            Button(module.isReachable ? "Stop" : (module.isStartingService ? "Starting…" : "Start")) {
                Task { module.isReachable ? await module.stopServer() : await module.startService() }
            }
            .buttonStyle(.glass)
            .controlSize(.small)
            .disabled(module.isStartingService)
        }
    }

    private func row(_ model: LlamaModel) -> some View {
        let busy = module.busyModels.contains(model.id) || model.isLoading
        return HStack(spacing: Spacing.s) {
            Circle()
                .fill(model.status == "loaded" ? StatusTone.good.color : (busy ? StatusTone.busy.color : Color.white.opacity(0.2)))
                .frame(width: 7, height: 7)
            Text(model.shortName).lineLimit(1).foregroundStyle(.white.opacity(0.9))
                .help(model.id)
            if model.failed {
                Text("failed to load").foregroundStyle(.orange)
            }
            Spacer(minLength: 0)
            if model.status != nil {
                Button(busy ? (model.status == "loaded" ? "Unloading…" : "Loading…") : (model.status == "loaded" ? "Unload" : "Load")) {
                    Task { await module.toggle(model) }
                }
                .buttonStyle(.plain)
                .foregroundStyle(model.status == "loaded" ? Color.white.opacity(0.6) : NibColor.lilac)
                .disabled(busy)
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, Spacing.s)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: Radius.row).fill(Color.white.opacity(model.status == "loaded" ? 0.09 : 0.04)))
    }
}
