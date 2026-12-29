import AppKit
import SwiftUI

/// Murmur inside Nib: record, see the live lines and what's being transcribed, open
/// recordings. Murmur keeps running as its own app; with "Show in Nib" on it hides its
/// menu bar item while Nib runs, and shows it again when this is off or Nib quits.
@MainActor
@Observable
final class MurmurModule: AssistantModule {
    let id = "murmur"
    let title = "Murmur"
    let systemImage = "waveform"

    static let hostKey = "murmur.showInNib"

    private(set) var state = MurmurBridge.State()
    private(set) var isRunning = false
    /// When Murmur last answered; an older Murmur without the bridge never does.
    private(set) var lastHeard: Date?
    /// Why taking the action points of a recording didn't work.
    private(set) var pointsNote: String?

    var showInNib: Bool {
        didSet {
            guard showInNib != oldValue else { return }
            UserDefaults.standard.set(showInNib, forKey: Self.hostKey)
            sendHosting()
        }
    }

    @ObservationIgnored private var events: EventBus?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var wasActive = false
    @ObservationIgnored private var subscription: EventSubscription?

    init() {
        showInNib = UserDefaults.standard.object(forKey: Self.hostKey) as? Bool ?? true
    }

    var isInstalled: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: MurmurBridge.bundleID) != nil }
    var speaksToNib: Bool { lastHeard != nil }

    func start(context: ModuleContext) {
        events = context.events
        isRunning = Self.murmurIsRunning()
        let distributed = DistributedNotificationCenter.default()
        observers.append(distributed.addObserver(forName: MurmurBridge.stateName, object: nil, queue: .main) { [weak self] note in
            let info = note.userInfo as? [String: String] ?? [:]
            MainActor.assumeIsolated { self?.receive(info) }
        })
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                let launched = note.name == NSWorkspace.didLaunchApplicationNotification
                MainActor.assumeIsolated {
                    guard bundleID == MurmurBridge.bundleID, let self else { return }
                    self.isRunning = launched
                    if launched {
                        // Give Murmur a moment to start listening.
                        Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            self.sendHosting()
                            self.send("ping")
                        }
                    } else {
                        self.state = MurmurBridge.State()
                        self.updateActivity()
                    }
                }
            })
        }
        subscription = context.events.subscribe { [weak self] event in
            if case .asked(let request, let reply) = event { self?.answer(request, reply) }
        }
        sendHosting()
        send("ping")
    }

    /// Asked by voice.
    private func answer(_ request: NibRequest, _ reply: NibReply) {
        switch request {
        case .record, .stopRecording:
            guard isInstalled else { return reply.answer("Murmur isn't on this Mac", isGood: false) }
            guard isRunning, speaksToNib else {
                launch()
                return reply.answer("Murmur is starting. Ask again in a moment.", isGood: false)
            }
            let wants = request == .record
            guard state.isRecording != wants else { return reply.answer(wants ? "Murmur is recording already" : "Murmur isn't recording", isGood: false) }
            send(wants ? "start" : "stop")
            reply.answer(wants ? "Murmur is recording" : "Recording stopped")
        case .actionPoints:
            guard let newest = state.recent.first else { return reply.answer("Er is nog geen opname in Murmur.", "There is no recording in Murmur yet.", isGood: false) }
            guard let notes = MurmurNotes.read(newest.id) else { return reply.answer("Van “\(newest.title)” is geen verslag gevonden.", "No notes were found for “\(newest.title)”.", isGood: false) }
            let points = notes.openPoints
            guard !points.isEmpty else { return reply.answer("In “\(notes.title)” staan geen actiepunten.", "There are no action points in “\(notes.title)”.") }
            reply.answer("\(notes.title):\n" + points.map { "• \($0)" }.joined(separator: "\n"))
            events?.post(.actionPoints(title: notes.title, notes: notes.text))
        default: break
        }
    }

    func stop() {
        subscription?.cancel()
        subscription = nil
        let distributed = DistributedNotificationCenter.default()
        for observer in observers {
            distributed.removeObserver(observer)
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        observers.removeAll()
        if wasActive { events?.post(.activityChanged(source: "murmur", active: false)) }
    }

    private static func murmurIsRunning() -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: MurmurBridge.bundleID).isEmpty
    }

    private func receive(_ info: [String: String]) {
        lastHeard = .now
        isRunning = true
        let fresh = MurmurBridge.parse(info)
        let done = MurmurBridge.finished(before: state, now: fresh)
        if fresh != state { state = fresh }
        if let done {
            // Murmur writes the file just before it tells.
            Task { [events] in
                try? await Task.sleep(for: .seconds(1))
                let notes = MurmurNotes.read(done.id)
                events?.post(.recordingFinished(title: notes?.title ?? done.title, notes: notes?.text ?? ""))
            }
        }
        updateActivity()
    }

    private func updateActivity() {
        let active = state.isRecording || !state.busy.isEmpty
        guard active != wasActive else { return }
        wasActive = active
        events?.post(.activityChanged(source: "murmur", active: active))
    }

    /// Hands the action points of a recording to Pilot, to go through one by one.
    func takeOver(_ recording: MurmurBridge.Recent) {
        guard let notes = MurmurNotes.read(recording.id), !notes.openPoints.isEmpty else {
            pointsNote = "No action points in “\(recording.title)”"
            return
        }
        pointsNote = "\(notes.openPoints.count) action points are in Pilot now"
        events?.post(.actionPoints(title: notes.title, notes: notes.text))
    }

    // MARK: Commands

    func send(_ action: String, _ extra: [String: String] = [:]) {
        var info = extra
        info["action"] = action
        DistributedNotificationCenter.default().postNotificationName(
            MurmurBridge.commandName, object: nil, userInfo: info, deliverImmediately: true)
    }

    private func sendHosting() {
        send("hosted", ["value": showInNib ? "1" : "0"])
    }

    func toggleRecording() {
        guard isRunning else {
            launch()
            return
        }
        send(state.isRecording ? "stop" : "start")
    }

    /// Changes one of Murmur's recording choices; shown at once, confirmed by Murmur's next state.
    func set(_ key: String, _ value: String) {
        switch key {
        case "mode": state.mode = value
        case "accurate": state.accurate = value == "1"
        case "template": state.template = value
        case "summaryModel": state.summaryModel = value
        case "audioModel": state.audioModel = value
        default: break
        }
        send("set", ["key": key, "value": value])
    }

    func openLibrary(_ recordingID: String? = nil) {
        if let recordingID {
            send("open", ["id": recordingID])
        } else {
            send("library")
        }
        NotificationCenter.default.post(name: .nibClosePanel, object: nil)
    }

    func launch() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: MurmurBridge.bundleID) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    // MARK: AssistantModule

    var panelView: AnyView { AnyView(MurmurView(module: self)) }

    var settingsView: AnyView {
        AnyView(Form {
            Section {
                Toggle("Show Murmur in Nib instead of its own menu bar item", isOn: Binding(
                    get: { self.showInNib }, set: { self.showInNib = $0 }))
                Text("Murmur keeps running as its own app with its library window. While this is on and Nib runs, Murmur hides its menu bar item and you record from the notch. Turn it off to get Murmur's own menu bar panel back.")
                    .font(.caption).foregroundStyle(.secondary)
                if isRunning && !speaksToNib {
                    Text("This Murmur is too old to talk to Nib. Install the latest Murmur build.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
        }.formStyle(.grouped))
    }

    var notchStatus: [NotchStatus] {
        if state.isRecording {
            let elapsed = state.startedAt.map { Self.clock(Date.now.timeIntervalSince($0)) }
            return [NotchStatus(id: "murmur.recording", tone: .live,
                                label: "Recording\(elapsed.map { " · \($0)" } ?? "")",
                                pulses: true, moduleID: id, activity: .recording)]
        }
        if let busy = state.busy.first {
            return [NotchStatus(id: "murmur.busy", tone: .busy,
                                label: "\(busy.title): \(busy.progress.isEmpty ? "processing" : busy.progress)",
                                pulses: true, moduleID: id, activity: .working)]
        }
        return []
    }

    nonisolated static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, total % 3600 / 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
    }
}

struct MurmurView: View {
    let module: MurmurModule

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            topBar
            if !module.isInstalled {
                SectionNote(text: "Install Murmur in Applications to record from here.", isWarning: false)
                Spacer(minLength: 0)
            } else {
                HStack(alignment: .top, spacing: Spacing.l) {
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        recorder
                        if module.state.isRecording { live } else { lists }
                    }
                    .frame(width: 250, alignment: .topLeading)
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        if module.state.hasOptions, !module.state.isRecording { options }
                        if module.state.isRecording, !module.state.status.isEmpty {
                            Text(module.state.status).font(.caption).foregroundStyle(.white.opacity(0.5)).lineLimit(3)
                        }
                        if !module.state.hasOptions, module.isRunning {
                            Text("Update Murmur to change its recording options here.")
                                .font(.caption).foregroundStyle(.white.opacity(0.5))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                Spacer(minLength: 0)
            }
        }
        .sectionPadding()
        .onAppear { if module.isRunning { module.send("ping") } }
    }

    // MARK: Recorder

    private var recorder: some View {
        let recording = module.state.isRecording
        return HStack(spacing: Spacing.m) {
            Button { module.toggleRecording() } label: {
                ZStack {
                    Circle().fill(Color.white.opacity(0.06)).frame(width: 52, height: 52)
                    Circle()
                        .stroke(StatusTone.live.color.opacity(0.35 + module.state.level * 0.65), lineWidth: 2 + module.state.level * 5)
                        .frame(width: 52, height: 52)
                        .animation(.easeOut(duration: 0.2), value: module.state.level)
                    if recording {
                        RoundedRectangle(cornerRadius: 4).fill(StatusTone.live.color).frame(width: 18, height: 18)
                    } else {
                        Circle().fill(Color(red: 0.86, green: 0.33, blue: 0.33)).frame(width: 22, height: 22)
                    }
                }
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(recording ? "Stop recording" : "Record")
            VStack(alignment: .leading, spacing: 2) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(recording ? MurmurModule.clock(context.date.timeIntervalSince(module.state.startedAt ?? context.date)) : "Murmur")
                        .font(.system(size: recording ? 18 : 14, weight: .semibold, design: recording ? .rounded : .default))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                }
                Text(caption).font(.caption).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            }
        }
    }

    private var caption: String {
        if module.state.isRecording { return "Recording, click to stop" }
        if !module.isRunning { return "Click to open Murmur and record" }
        return module.state.mode == "room" ? "Click to record a meeting in the room" : "Click to record a call"
    }

    // MARK: Options (same as Murmur's own panel)

    private var options: some View {
        let state = module.state
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                modeChip("call", "Call", "headphones")
                modeChip("room", "In the room", "person.3.fill")
            }
            if !state.modeDetail.isEmpty {
                Text(state.modeDetail).font(.system(size: 10)).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
            }
            VStack(spacing: 0) {
                row("Accurate pass") {
                    Toggle("", isOn: Binding(get: { module.state.accurate }, set: { module.set("accurate", $0 ? "1" : "0") }))
                        .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                        .help("After the meeting, re-transcribe with your audio model for better text and speakers")
                }
                row("Template") {
                    menu(selection: state.template, options: state.templates, key: "template")
                }
                if state.models.isEmpty {
                    row("Models") {
                        Button("Connect to llama.cpp") { module.send("models") }
                            .buttonStyle(.plain).foregroundStyle(NibColor.lilac)
                    }
                } else {
                    row("Summary") {
                        menu(selection: state.summaryModel,
                             options: [MurmurBridge.Option(id: MurmurBridge.noSummary, name: "No summary")] + state.models,
                             key: "summaryModel")
                            .help("No summary: recordings are only transcribed")
                    }
                    if state.accurate {
                        row("Audio") {
                            menu(selection: state.audioModel, options: state.models.filter(\.acceptsAudio), key: "audioModel")
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: Radius.card).fill(Color.white.opacity(0.05)))
        }
        .font(.system(size: 12))
    }

    private func modeChip(_ mode: String, _ title: String, _ symbol: String) -> some View {
        let isOn = module.state.mode == mode
        return Button { module.set("mode", mode) } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                Text(title).font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(isOn ? Color.white : Color.white.opacity(0.55))
            .frame(maxWidth: .infinity)
            .frame(height: 26)
            .background(Capsule().fill(isOn ? NibColor.lilacShade : Color.white.opacity(0.06)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: Spacing.s) {
            Text(title).foregroundStyle(.white.opacity(0.55)).fixedSize()
            Spacer(minLength: Spacing.s)
            content()
        }
        .frame(height: 28)
    }

    private func menu(selection: String, options: [MurmurBridge.Option], key: String) -> some View {
        let current = options.first { $0.id == selection }
        return Menu {
            ForEach(options) { option in
                Button {
                    module.set(key, option.id)
                } label: {
                    if option.id == selection { Label(option.name, systemImage: "checkmark") } else { Text(option.name) }
                }
            }
        } label: {
            HStack(spacing: 5) {
                if current?.isLoaded == true { Circle().fill(StatusTone.good.color).frame(width: 6, height: 6) }
                Text(current?.name ?? "Choose…").lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.08)))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(maxWidth: 200, alignment: .trailing)
    }

    // MARK: Lists

    private var live: some View {
        VStack(alignment: .leading, spacing: 6) {
            if module.state.liveLines.isEmpty {
                Text("Words appear here a few seconds after someone speaks.")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
            }
            ForEach(Array(module.state.liveLines.enumerated()), id: \.offset) { _, line in
                Text(line).font(.system(size: 12)).foregroundStyle(.white.opacity(0.85)).lineLimit(2)
            }
        }
    }

    @ViewBuilder
    private var lists: some View {
        if !module.state.busy.isEmpty {
            ForEach(module.state.busy) { item in
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text(item.title).lineLimit(1).foregroundStyle(.white.opacity(0.85))
                    Spacer(minLength: 0)
                    Text(item.progress).lineLimit(1).foregroundStyle(.white.opacity(0.5))
                }
                .font(.system(size: 12))
            }
        }
        if !module.state.recent.isEmpty {
            Text("Recent").font(.caption).foregroundStyle(.white.opacity(0.55)).padding(.top, 2)
            ForEach(module.state.recent.prefix(3)) { item in
                HStack(spacing: 4) {
                    Button { module.openLibrary(item.id) } label: {
                        HStack {
                            Text(item.title).lineLimit(1).foregroundStyle(.white.opacity(0.85))
                            Spacer(minLength: 0)
                            Text(item.duration).monospacedDigit().foregroundStyle(.white.opacity(0.5))
                        }
                        .font(.system(size: 12))
                        .padding(.horizontal, Spacing.s)
                        .frame(height: 24)
                        .background(RoundedRectangle(cornerRadius: Radius.row).fill(Color.white.opacity(0.05)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    SectionIconButton(systemImage: "checklist", help: "Give the action points to Pilot, to go through one by one") { module.takeOver(item) }
                }
            }
            if let note = module.pointsNote { Text(note).font(.caption).foregroundStyle(.white.opacity(0.55)) }
        }
    }

    // MARK: Top bar (same buttons as Murmur's panel, in the place every section has them)

    private var topBar: some View {
        let recording = module.state.isRecording
        return SectionTopBar {
            if !module.isInstalled {
                SectionState(text: "Murmur isn't installed")
            } else if !module.isRunning {
                SectionState(text: "Murmur isn't running")
            } else if recording {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    SectionState(text: "Recording", tone: .live,
                                 detail: MurmurModule.clock(context.date.timeIntervalSince(module.state.startedAt ?? context.date)))
                }
            } else {
                SectionState(text: "Ready", tone: .good,
                             detail: module.state.busy.isEmpty ? nil : "\(module.state.busy.count) processing")
            }
        } actions: {
            if module.isRunning {
                tool("waveform.badge.plus", "Upload an audio file to transcribe and summarize", "upload")
                tool("captions.bubble", "Live transcript window", "live")
                tool("text.magnifyingglass", "Search all meetings", "search")
                tool("gearshape", "Murmur settings", "settings")
                tool("power", "Quit Murmur", "quit")
                SectionButton(title: "Library", systemImage: "square.stack") { module.openLibrary() }
                SectionButton(title: recording ? "Stop" : "Record",
                              systemImage: recording ? "stop.fill" : "record.circle",
                              prominent: true) { module.toggleRecording() }
            } else if module.isInstalled {
                SectionButton(title: "Open Murmur", systemImage: "play.fill", prominent: true) { module.launch() }
            }
        }
    }

    private func tool(_ symbol: String, _ help: String, _ action: String) -> some View {
        SectionIconButton(systemImage: symbol, help: help) {
            if action != "quit" { NotificationCenter.default.post(name: .nibClosePanel, object: nil) }
            module.send(action)
        }
    }
}
