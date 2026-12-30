import AppKit
import SwiftUI

/// "Test Pilot": looks at everything a task needs and says in words what is missing or slow.
@MainActor
@Observable
final class PilotCheckup {
    struct Row: Identifiable, Equatable {
        var title: String
        var text: String
        var tone: StatusTone
        var id: String { title }
    }

    private(set) var rows: [Row] = []
    private(set) var isRunning = false

    func run(_ module: PilotModule) async {
        guard !isRunning, let permissions = module.permissions else { return }
        isRunning = true
        defer { isRunning = false }
        rows = []
        permissions.refresh()

        let mayPress = permissions.checkAccessibility()
        add("Pressing and typing", mayPress ? "Nib may use your apps" : "Allow Nib under Accessibility in System Settings", mayPress)
        switch permissions.microphoneStatus {
        case .authorized: add("Microphone", "Nib may listen while you hold a key", true)
        case .notDetermined: add("Microphone", "macOS asks the first time you hold a key", true)
        default: add("Microphone", "Allow Nib under Microphone in System Settings", false)
        }
        let language = await SpeechListener.state(of: module.settings.locale)
        add("Speech", language == .ready ? "\(module.settings.languageName) is on this Mac" : "\(module.settings.languageName) isn't on this Mac yet: get it below", language == .ready)

        if module.settings.speech != .system {
            let isReady = await module.speech.isReady(module.settings.speech)
            await module.speech.refresh()
            let choice = module.speech.choices.first { $0.engine == module.settings.speech }
            if isReady { add("Writing down", "\(choice?.name ?? "The chosen model") is loaded", true) }
            else if case .missing(let why)? = choice?.state { add("Writing down", why, false) }
            else { add("Writing down", choice.map { "\($0.name) loads when you start talking. Until then macOS does it." } ?? "The chosen model isn't there, so macOS does it", choice != nil) }
        }

        if mayPress, let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.apple.finder" }) {
            let start = ContinuousClock.now
            let reading = await ScreenReader.read(ScreenReader.Target(app))
            let time = Self.seconds(since: start)
            add("Reading a screen", "The Finder's \(reading.snapshot.elements.count) things in \(TaskPace.seconds(time))", time < 1)
        }

        do {
            let engine = try await module.reasoner.engine(for: module.settings.thinker, .heavy)
            guard case .llama(let model) = engine else {
                add("Model", "Apple's built-in model: fine for one or two steps. For real tasks, get one of the models below.", false)
                return
            }
            let start = ContinuousClock.now
            let speed = try await module.reasoner.measure(engine)
            let total = Self.seconds(since: start)
            if !model.isLoaded { add("Loading", "\(model.shortName) was ready after \(TaskPace.seconds(max(total - speed.readTime - speed.writeTime, 0)))", true) }
            // What a next step usually takes: some 300 tokens to read and 30 to write.
            let step = 300 * speed.readTime / Double(max(speed.read, 1)) + 30 * speed.writeTime / Double(max(speed.written, 1))
            let pace = TaskPace(model: speed).speed ?? "gave no numbers"
            add("Model", "\(model.shortName) \(pace). A step takes it about \(TaskPace.seconds(step))\(step < 1.5 ? "." : step < 4 ? ", which you will notice." : ". That is slow: a lighter model below helps.")", step < 4)
        } catch {
            add("Model", error.localizedDescription, false)
        }
    }

    private func add(_ title: String, _ text: String, _ isGood: Bool) { rows.append(Row(title: title, text: text, tone: isGood ? .good : .attention)) }

    private static func seconds(since start: ContinuousClock.Instant) -> Double {
        let time = (ContinuousClock.now - start).components
        return Double(time.seconds) + Double(time.attoseconds) / 1e18
    }
}

struct PilotCheckupSection: View {
    let module: PilotModule
    @State private var checkup = PilotCheckup()

    var body: some View {
        Section("Does everything work?") {
            HStack {
                Text("Checks permissions, speech and how fast your model is.").foregroundStyle(.secondary)
                Spacer()
                if checkup.isRunning { ProgressView().controlSize(.small) }
                Button("Test Pilot") { Task { await checkup.run(module) } }.disabled(checkup.isRunning || module.live.isRunning)
            }
            ForEach(checkup.rows) { row in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: row.tone == .good ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(row.tone.color)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.title)
                        Text(row.text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}
