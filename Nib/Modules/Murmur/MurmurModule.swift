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
        sendHosting()
        send("ping")
    }

    func stop() {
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
        if fresh != state { state = fresh }
        updateActivity()
    }

    private func updateActivity() {
        let active = state.isRecording || !state.busy.isEmpty
        guard active != wasActive else { return }
        wasActive = active
        events?.post(.activityChanged(source: "murmur", active: active))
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

    var preferredPanelHeight: CGFloat { 236 }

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
            if !module.isInstalled {
                Text("Murmur isn't installed in Applications.")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                Spacer(minLength: 0)
            } else {
                HStack(alignment: .top, spacing: Spacing.m) {
                    recorder.frame(width: 230)
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        if module.state.isRecording { live } else { lists }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        }
        .padding(.horizontal, Spacing.m)
        .padding(.top, Spacing.xs)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { if module.isRunning { module.send("ping") } }
    }

    private var recorder: some View {
        let recording = module.state.isRecording
        return VStack(spacing: Spacing.s) {
            Button { module.toggleRecording() } label: {
                ZStack {
                    Circle().fill(Color.white.opacity(0.06)).frame(width: 74, height: 74)
                    Circle()
                        .stroke(StatusTone.live.color.opacity(0.35 + module.state.level * 0.65), lineWidth: 2 + module.state.level * 6)
                        .frame(width: 74, height: 74)
                        .animation(.easeOut(duration: 0.2), value: module.state.level)
                    if recording {
                        RoundedRectangle(cornerRadius: 5).fill(StatusTone.live.color).frame(width: 24, height: 24)
                    } else {
                        Circle().fill(StatusTone.live.color).frame(width: 30, height: 30)
                    }
                }
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(recording ? "Stop recording" : "Record")
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(recording ? MurmurModule.clock(context.date.timeIntervalSince(module.state.startedAt ?? context.date))
                     : (module.isRunning ? "Record" : "Open Murmur and record"))
                    .font(.system(size: recording ? 18 : 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(recording ? 1 : 0.7))
            }
            if !module.state.status.isEmpty {
                Text(module.state.status).font(.caption).foregroundStyle(.white.opacity(0.5)).lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: Spacing.m) {
                Button("Library") { module.openLibrary() }
                    .buttonStyle(.plain).font(.caption).foregroundStyle(NibColor.lilac)
                    .disabled(!module.isRunning)
                Toggle("Show in Nib", isOn: Binding(get: { module.showInNib }, set: { module.showInNib = $0 }))
                    .toggleStyle(.switch).controlSize(.mini).font(.caption)
                    .foregroundStyle(.white.opacity(0.6))
                    .help("Off: Murmur's own menu bar item comes back.")
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var live: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Live").font(.caption).foregroundStyle(.white.opacity(0.55))
            if module.state.liveLines.isEmpty {
                Text("Listening…").font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
            }
            ForEach(Array(module.state.liveLines.enumerated()), id: \.offset) { _, line in
                Text(line).font(.system(size: 12)).foregroundStyle(.white.opacity(0.85)).lineLimit(2)
            }
        }
    }

    @ViewBuilder
    private var lists: some View {
        if !module.state.busy.isEmpty {
            Text("Working on").font(.caption).foregroundStyle(.white.opacity(0.55))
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
            Text("Recent").font(.caption).foregroundStyle(.white.opacity(0.55))
            ForEach(module.state.recent) { item in
                Button { module.openLibrary(item.id) } label: {
                    HStack {
                        Text(item.title).lineLimit(1).foregroundStyle(.white.opacity(0.85))
                        Spacer(minLength: 0)
                        Text(item.duration).monospacedDigit().foregroundStyle(.white.opacity(0.5))
                    }
                    .font(.system(size: 12))
                    .padding(.horizontal, Spacing.s)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: Radius.row).fill(Color.white.opacity(0.05)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        } else if module.state.busy.isEmpty {
            Text(module.isRunning ? (module.speaksToNib ? "No recordings yet." : "Waiting for Murmur… An older Murmur can't talk to Nib; install the latest build.")
                 : "Murmur isn't running. Record starts it.")
                .font(.caption).foregroundStyle(.white.opacity(0.5))
        }
    }
}
