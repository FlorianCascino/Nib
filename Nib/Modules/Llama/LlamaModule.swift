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
    let title = "Local models"
    let systemImage = "cpu"

    static let hostKey = "llama.showInNib"

    private(set) var serverURL: URL?
    private(set) var models: [LlamaModel] = []
    private(set) var isReachable = false
    private(set) var busyModels: Set<String> = []
    private(set) var isStartingService = false
    /// A speech model running outside llama.cpp (Murmur's NeMo-Speech accurate pass).
    private(set) var speech: SpeechModelRun?
    var lastError: String?
    /// True while the section is on screen: poll faster.
    var isVisible = false {
        didSet { if isVisible && !oldValue { Task { await refresh() } } }
    }

    @ObservationIgnored private var isApplying = false

    var showInNib: Bool {
        didSet {
            guard showInNib != oldValue else { return }
            gaveUp = false
            quitTimes.removeAll()
            UserDefaults.standard.set(showInNib, forKey: Self.hostKey)
            Task { await applyHosting() }
        }
    }

    /// The model whose connection details are unfolded in the section.
    var expandedModel: String?
    /// True while the Llama app is open for its Settings: Nib leaves it alone until it quits.
    private(set) var isAppHeldOpen = false

    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var launchObserver: NSObjectProtocol?
    @ObservationIgnored private var quitObserver: NSObjectProtocol?
    /// When Nib quit the Llama app, to notice it coming back again and again.
    @ObservationIgnored private var quitTimes: [Date] = []
    /// Set after the app kept coming back: Nib stops fighting it until you flip the switch.
    private(set) var gaveUp = false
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
        quitObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                guard bundleID == LlamaServer.appBundleID, let self, self.isAppHeldOpen else { return }
                // Settings closed with the app: take the server back.
                self.isAppHeldOpen = false
                Task { await self.startService() }
            }
        }
        loop = Task { [weak self] in
            await self?.applyHosting()
            while !Task.isCancelled {
                // The app may have been opened while Nib missed the launch (login items,
                // a relaunch by the app itself): check every round, not only on launch.
                if let self, self.showInNib, self.isAppRunning, !self.isAppHeldOpen, !self.gaveUp {
                    await self.applyHosting()
                }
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
        if let quitObserver { NSWorkspace.shared.notificationCenter.removeObserver(quitObserver) }
        subscription?.cancel()
    }

    // MARK: Server

    func refresh() async {
        let speechNow = await SpeechServer.running()
        if speechNow != speech { speech = speechNow }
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
        guard !isAppHeldOpen, !isApplying else { return }
        isApplying = true
        defer { isApplying = false }
        if showInNib {
            guard hasCommandLineTool, !gaveUp else { return } // Can't run it without the app; leave it be.
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: LlamaServer.appBundleID)
            guard !apps.isEmpty else { return }
            // Coming back three times within two minutes: something keeps starting it
            // (a login item, or the service itself). Stop, say so, and leave it running.
            let now = Date.now
            quitTimes = quitTimes.filter { now.timeIntervalSince($0) < 120 } + [now]
            if quitTimes.count > 3 {
                gaveUp = true
                lastError = "The Llama app keeps coming back after Nib quits it, so Nib leaves it in the menu bar for now. Check that Llama isn't a login item (System Settings › General › Login Items), then switch Show in Nib off and on."
                return
            }
            apps.forEach { $0.terminate() }
            // A menu bar app may refuse a polite quit; after 4 s it's asked firmly. Its
            // server is restarted as the background service right after.
            for _ in 0..<8 where isAppRunning { try? await Task.sleep(for: .milliseconds(500)) }
            if isAppRunning {
                NSRunningApplication.runningApplications(withBundleIdentifier: LlamaServer.appBundleID)
                    .forEach { $0.forceTerminate() }
            }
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

    /// The chat page llama.cpp serves, in the default browser.
    func openChat() {
        guard let serverURL else { return }
        NSWorkspace.shared.open(serverURL)
    }

    /// Opens the Llama app's Settings. The app needs to run for that, so Nib lets it run
    /// (its menu bar item is back meanwhile) and takes over again when you quit it.
    func openSettings() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: LlamaServer.appBundleID) else {
            lastError = "The Llama app isn't installed, so there are no Llama settings to open."
            return
        }
        isAppHeldOpen = true
        NotificationCenter.default.post(name: .nibClosePanel, object: nil)
        Task {
            if !isAppRunning, hasCommandLineTool, isReachable {
                // One server at a time: the app starts its own.
                _ = try? await LlamaServer.service("stop")
            }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            guard let app = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration) else { return }
            try? await Task.sleep(for: .seconds(1.2))
            app.activate()
            Self.pressCommandComma(pid: app.processIdentifier)
        }
    }

    /// ⌘, to the app: the standard Settings shortcut.
    private static func pressCommandComma(pid: pid_t) {
        let comma: CGKeyCode = 0x2B
        for keyDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: comma, keyDown: keyDown) else { continue }
            event.flags = .maskCommand
            event.postToPid(pid)
        }
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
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

    /// Runs the model with another context size from now on: writes it in llama.cpp's
    /// preset file and reloads the model when it's loaded.
    func setContext(_ context: Int, for model: LlamaModel) async {
        guard let serverURL else { return }
        guard let file = await Task.detached(operation: { LlamaPresets.runningPresetFile() }).value else {
            lastError = "This llama.cpp runs without a preset file, so the context size can only be changed in the Llama app's model settings."
            return
        }
        busyModels.insert(model.id)
        defer { busyModels.remove(model.id) }
        do {
            try LlamaPresets.setContext(context, for: model.id, in: file)
            if model.status == "loaded" {
                try await LlamaServer.unloadAndWait(model.id, at: serverURL)
                try await LlamaServer.load(model.id, at: serverURL)
            }
            lastError = nil
        } catch {
            lastError = "Couldn't change the context size: \(error.localizedDescription)"
        }
        await refresh()
        if let updated = models.first(where: { $0.id == model.id }), updated.status == "loaded",
           let now = updated.currentContext, now != context {
            lastError = "Saved \(context / 1024)k for \(model.shortName); llama.cpp still runs it at \(now / 1024)k. It applies after the service restarts."
        }
    }

    /// Removes a downloaded model from disk (through llama.cpp, which knows its files).
    func delete(_ model: LlamaModel) async {
        guard let serverURL else { return }
        busyModels.insert(model.id)
        defer { busyModels.remove(model.id) }
        do {
            if model.status == "loaded" { try await LlamaServer.unloadAndWait(model.id, at: serverURL) }
            try await LlamaServer.delete(model.id, at: serverURL)
            if expandedModel == model.id { expandedModel = nil }
            lastError = nil
        } catch {
            lastError = "Couldn't delete \(model.shortName): \(error.localizedDescription)"
        }
        await refresh()
    }

    func openHuggingFace(_ model: LlamaModel) {
        guard let url = model.huggingFaceURL else { return }
        NSWorkspace.shared.open(url)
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
        if let speech, !speech.isReady {
            return [NotchStatus(id: "llama.loading", tone: .busy, label: "Loading \(speech.name)…",
                                pulses: true, moduleID: id, activity: .working)]
        }
        let names = (isReachable ? loadedModels.map(\.shortName) : []) + (speech.map { [$0.name] } ?? [])
        guard !names.isEmpty else { return [] }
        let tone: StatusTone = switch pressure {
        case .normal: .good
        case .warning: .attention
        case .critical: .critical
        }
        let memory = pressure == .normal ? "" : ". Memory pressure \(pressure.title.lowercased())"
        return [NotchStatus(id: "llama.loaded", tone: tone, label: "\(names.count == 1 ? "Model running" : "Models running"): \(names.joined(separator: ", "))\(memory)",
                            moduleID: id, activity: .serving)]
    }
}

struct LlamaView: View {
    let module: LlamaModule

    @State private var hoveredModel: String?
    @State private var modelToDelete: LlamaModel?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            topBar
            if let error = module.lastError {
                SectionNote(text: error)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if let speech = module.speech { speechRow(speech) }
                    if module.isReachable {
                        if module.models.isEmpty {
                            SectionNote(text: "llama.cpp lists no models. Add GGUF models in the Llama app.", isWarning: false)
                        }
                        ForEach(module.models.sorted { ($0.isLoaded ? 0 : 1, $0.shortName) < ($1.isLoaded ? 0 : 1, $1.shortName) }) { model in
                            row(model)
                        }
                    } else {
                        SectionNote(text: stoppedHint, isWarning: false)
                            .padding(.top, module.speech == nil ? 0 : 6)
                    }
                }
            }
            .scrollIndicators(.never)
        }
        .sectionPadding()
        .animation(.easeOut(duration: 0.18), value: module.expandedModel)
        .confirmationDialog("Delete \(modelToDelete?.shortName ?? "model")?",
                            isPresented: Binding(get: { modelToDelete != nil }, set: { if !$0 { modelToDelete = nil } })) {
            Button("Delete", role: .destructive) {
                if let model = modelToDelete { Task { await module.delete(model) } }
                modelToDelete = nil
            }
        } message: {
            Text("Its files are removed from this Mac\(modelToDelete?.diskBytes.map { " (\(ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)))" } ?? ""). You can download it again later in the Llama app.")
        }
        .onAppear { module.isVisible = true }
        .onDisappear { module.isVisible = false }
    }

    private var stoppedHint: String {
        if module.isAppHeldOpen { return "llama.cpp: the Llama app is open for its settings. Quit it and Nib takes over again." }
        return module.showInNib && module.hasCommandLineTool
            ? "llama.cpp isn't running. Start runs it in the background, without a menu bar item."
            : "llama.cpp isn't running. Start opens the Llama app."
    }

    /// Left: llama.cpp's address with a copy button. Right: Open chat, the Llama app's
    /// settings, and Start/Stop as the main action. "Show in Nib" lives in Nib's Settings.
    private var topBar: some View {
        SectionTopBar {
            if module.isReachable, let url = module.serverURL {
                SectionState(text: "localhost:\(url.port.map(String.init) ?? "")", tone: .good)
                CopyButton(help: "Copy \(url.absoluteString)") { module.copy(url.absoluteString) }
            } else {
                SectionState(text: "llama.cpp stopped")
            }
        } actions: {
            if module.isReachable {
                SectionButton(title: "Open chat") { module.openChat() }
                    .help("Opens the llama.cpp chat in your browser")
            }
            SectionButton(title: "Llama Settings") { module.openSettings() }
                .help("Opens the Llama app's settings. Nib takes over again when you quit the app.")
            SectionButton(title: module.isReachable ? "Stop" : (module.isStartingService ? "Starting…" : "Start"),
                          systemImage: module.isReachable ? "stop.fill" : "play.fill",
                          prominent: !module.isReachable) {
                Task { module.isReachable ? await module.stopServer() : await module.startService() }
            }
            .disabled(module.isStartingService || module.isAppHeldOpen)
        }
    }

    /// A speech model Murmur runs outside llama.cpp (NeMo-Speech.cpp). Murmur starts and
    /// stops it, so there's nothing to click here.
    private func speechRow(_ speech: SpeechModelRun) -> some View {
        HStack(spacing: Spacing.s) {
            Circle()
                .fill(speech.isReady ? StatusTone.good.color : StatusTone.busy.color)
                .frame(width: 7, height: 7)
            Text(speech.name).lineLimit(1).foregroundStyle(.white.opacity(0.9))
            Text(["NeMo-Speech for Murmur", speech.footprint.map { ByteCountFormatter.string(fromByteCount: Int64(clamping: $0), countStyle: .memory) }]
                    .compactMap { $0 }.joined(separator: " · "))
                .foregroundStyle(.white.opacity(0.35)).lineLimit(1)
            Spacer(minLength: 0)
            Text(speech.isReady ? "Running" : "Loading…")
                .foregroundStyle(speech.isReady ? Color.white.opacity(0.6) : StatusTone.busy.color)
        }
        .font(.system(size: 12))
        .frame(height: 28)
        .padding(.horizontal, Spacing.s)
        .background(RoundedRectangle(cornerRadius: Radius.row).fill(Color.white.opacity(0.08)))
        .help("Murmur runs this model for its accurate pass and stops it when it's done.")
        .accessibilityElement(children: .combine)
    }

    private func row(_ model: LlamaModel) -> some View {
        let busy = module.busyModels.contains(model.id) || model.isLoading
        let expanded = module.expandedModel == model.id
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Spacing.s) {
                Circle()
                    .fill(model.status == "loaded" ? StatusTone.good.color : (busy ? StatusTone.busy.color : Color.white.opacity(0.2)))
                    .frame(width: 7, height: 7)
                Text(model.shortName).lineLimit(1).foregroundStyle(.white.opacity(0.9))
                    .help(model.id)
                if model.huggingFaceURL != nil, hoveredModel == model.id || expanded {
                    Button { module.openHuggingFace(model) } label: {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9, weight: .bold))
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(NibColor.lilac)
                    .help("Open on Hugging Face")
                    .accessibilityLabel("Open \(model.shortName) on Hugging Face")
                    .transition(.opacity)
                }
                if let facts = facts(model) {
                    Text(facts).foregroundStyle(.white.opacity(0.35)).lineLimit(1)
                }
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
                Button {
                    module.expandedModel = expanded ? nil : model.id
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(expanded ? 0.9 : 0.5))
                .help("How to connect to this model")
                .accessibilityLabel(expanded ? "Hide connection details" : "Show connection details")
            }
            .frame(height: 28)
            if expanded, let server = module.serverURL {
                VStack(alignment: .leading, spacing: 3) {
                    if model.status != nil { contextRow(model, busy: busy) }
                    detail("Model ID", model.id)
                    detail("API base", LlamaServer.apiBase(for: server))
                    detail("Chat endpoint", LlamaServer.chatEndpoint(for: server))
                    HStack(spacing: Spacing.s) {
                        Text("OpenAI-compatible: use the API base with this model ID.")
                            .foregroundStyle(.white.opacity(0.4))
                        Spacer(minLength: 0)
                        Button("Copy curl example") {
                            module.copy(LlamaServer.curlExample(model: model.id, server: server))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(NibColor.lilac)
                    }
                    .font(.system(size: 11))
                    .padding(.top, 2)
                    if model.status != nil {
                        HStack {
                            Spacer(minLength: 0)
                            Button(role: .destructive) { modelToDelete = model } label: {
                                Label("Delete\(model.diskBytes.map { " · \(ByteCountFormatter.string(fromByteCount: $0, countStyle: .file))" } ?? "")",
                                      systemImage: "trash")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Color.red.opacity(0.85))
                            }
                            .buttonStyle(.plain)
                            .disabled(busy)
                            .help("Removes the model's files from this Mac")
                        }
                        .padding(.top, 4)
                    }
                }
                .padding(.leading, 15)
                .padding(.bottom, 8)
                .transition(.opacity)
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, Spacing.s)
        .background(RoundedRectangle(cornerRadius: Radius.row).fill(Color.white.opacity(model.status == "loaded" || expanded ? 0.08 : 0.035)))
        .onHover { hovering in
            if hovering { hoveredModel = model.id } else if hoveredModel == model.id { hoveredModel = nil }
        }
        .animation(.easeOut(duration: 0.12), value: hoveredModel == model.id)
    }

    /// Context length with the memory it takes, like the Llama app's model menu.
    private func contextRow(_ model: LlamaModel, busy: Bool) -> some View {
        HStack(spacing: Spacing.s) {
            Text("Context")
                .foregroundStyle(.white.opacity(0.45))
                .frame(width: 88, alignment: .leading)
            Menu {
                ForEach(model.contextChoices, id: \.self) { context in
                    Button {
                        Task { await module.setContext(context, for: model) }
                    } label: {
                        let title = contextTitle(context, model)
                        if context == model.currentContext { Label(title, systemImage: "checkmark") } else { Text(title) }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(model.currentContext.map { contextTitle($0, model) } ?? "Default")
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, 8)
                .frame(height: 20)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.08)))
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(busy)
            .help(model.status == "loaded" ? "Reloads the model with this context size" : "Used the next time the model loads")
            Spacer(minLength: 0)
        }
        .font(.system(size: 11))
        .frame(height: 22)
    }

    /// "32k · 14.2 GB" (the estimate needs the router's memory measurement).
    private func contextTitle(_ context: Int, _ model: LlamaModel) -> String {
        let size = context >= 1024 ? "\(context / 1024)k" : "\(context)"
        guard let memory = model.memory else { return size }
        return "\(size) · \(ByteCountFormatter.string(fromByteCount: memory.estimate(context: context), countStyle: .memory))"
    }

    /// One line of connection info, copied with a click.
    private func detail(_ title: String, _ value: String) -> some View {
        HStack(spacing: Spacing.s) {
            Text(title)
                .foregroundStyle(.white.opacity(0.45))
                .frame(width: 88, alignment: .leading)
            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer(minLength: 0)
            CopyButton(help: "Copy \(title.lowercased())") { module.copy(value) }
        }
        .font(.system(size: 11))
        .frame(height: 20)
    }

    /// "8B · 4.9 GB · 128k ctx" when the server says.
    private func facts(_ model: LlamaModel) -> String? {
        var parts: [String] = []
        if let parameters = model.parameters, parameters > 0 {
            parts.append(String(format: parameters >= 1_000_000_000 ? "%.0fB" : "%.0fM",
                                Double(parameters) / (parameters >= 1_000_000_000 ? 1e9 : 1e6)))
        }
        if let size = model.sizeBytes, size > 0 { parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)) }
        if let context = model.contextLength, context > 0 { parts.append("\(context / 1024)k ctx") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// A small copy icon that turns into a check for a moment after a click.
private struct CopyButton: View {
    let help: String
    let action: () -> Void

    @State private var copied = false

    var body: some View {
        Button {
            action()
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.2))
                copied = false
            }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(copied ? StatusTone.good.color : Color.white.opacity(0.5))
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}
